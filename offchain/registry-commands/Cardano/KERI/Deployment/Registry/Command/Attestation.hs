{-# LANGUAGE LambdaCase #-}
{-# LANGUAGE OverloadedStrings #-}

{- |
Module      : Cardano.KERI.Deployment.Registry.Command.Attestation
Description : @ckeri attestation publish@, @mint@, @read@ and @burn@ (#731)

The settings, the bodies and the rendering of the four commands of the freshness attestation. They are written like the registry commands: a registry is
named by its state token, the signer and the provider are Singular's, every spend leaves through Singular's submit core (signed in the run, or staged in a
bundle for an external signer), and the one output of a command that spends is Singular's receipt. @read@ spends nothing: it reads the registry's checkpoint and
the attestations of it through the ledger provider, and prints what it finds, line by line, as @ckeri checkpoint@ does.
-}
module Cardano.KERI.Deployment.Registry.Command.Attestation (
    AttestationPublishSettings (..),
    AttestationMintSettings (..),
    AttestationReadSettings (..),
    AttestationBurnSettings (..),
    runAttestationPublish,
    runAttestationPublishWith,
    runAttestationMint,
    runAttestationMintWith,
    runAttestationBurn,
    runAttestationBurnWith,
    runAttestationRead,
    runAttestationReadWith,
    renderAttestationFailure,
    renderObserved,
) where

import Cardano.KERI.AID.Freshness (Attestation (..), Keys (..), PresentedAttestation (..))
import Cardano.KERI.AID.Migration.Types (canonicalCborData)
import Cardano.KERI.Deployment.Koios.RegistryRuntime (KoiosAccess (..))
import Cardano.KERI.Deployment.Registry.Attestation (
    AttestationFailure (..),
    AttestationRefusal (..),
    BurnRequest (..),
    Burnt (..),
    MintRequest (..),
    Minted (..),
    Observed (..),
    PublishRequest (..),
    Published (..),
    Reported (..),
    burnHeld,
    mintFromReplies,
    publishPolicy,
    readAttestations,
    renderAttestationRefusal,
 )
import Cardano.KERI.Deployment.Registry.Chain (Boundary (..), SubmitError (..), deriveRecordedDeployment)
import Cardano.KERI.Deployment.Registry.Command.Common (
    RegistryResolver,
    RegistryWriter,
    hex,
    loadPrimaryBlueprint,
    openSignerFor,
    orRefuse,
    phrase,
    productionResolver,
    productionWriter,
    renderRefusal,
    renderSubmitFailure,
    renderTxIn,
    resolveRegistryFor,
    zeroSpend,
 )
import Cardano.KERI.Deployment.Registry.Command.Read (KoiosReadOpener, openRegistryKoiosRead)
import Cardano.KERI.Deployment.Registry.Files (
    AttestationPolicyRecord,
    FilesError (..),
    checkFileWritable,
    readAttestationPolicyRecord,
    writeAttestationPolicyRecord,
 )
import Cardano.KERI.Deployment.Registry.KeySource (OpenedSigner, refuseTakenBundleOf)
import Cardano.KERI.Deployment.Registry.Provider (evidence, koiosAccessOf)
import Cardano.KERI.Deployment.Registry.Readback (Acquirer (..))
import Cardano.KERI.Deployment.Registry.Transaction.Attestation (contextOfDeployment, deriveFreshnessPolicy)
import Cardano.KERI.Deployment.Registry.Transaction.Types (RegistryDeployment, seedOf)
import Cardano.KERI.Deployment.Registry.Write (finishCommand, preflight, refuse, refusedWithPlanned, textFields)
import Cardano.KERI.Deployment.Script (Blueprint, ScriptArtifact (..), scriptHashBytes)
import Cardano.KERI.Deployment.TransactionRuntime (renderTransactionId)
import Control.Exception (IOException, try)
import Data.ByteArray.Encoding (Base (Base16), convertFromBase)
import Data.ByteString (ByteString)
import Data.ByteString qualified as BS
import Data.ByteString.Char8 qualified as B8
import Data.Text (Text)
import Data.Text qualified as T
import Data.Text.Encoding qualified as TE
import KERI.CESR (Primitive (..), parsePrimitive)
import Singular.CLI.FlagGroup (Signer (..))
import Singular.CLI.Receipt (OutcomeClass (..))
import Singular.CLI.Trace (TraceRequest)
import Singular.Registry.Evidence (Evidenced (..))
import Singular.Registry.LedgerProvider (Asset, Session (..), TipObservation (..))
import Singular.Registry.ProviderSettings (ProviderSettings (..))
import System.Exit (exitFailure)
import System.IO (hPutStrLn, stderr)

-- | Everything @ckeri attestation publish@ is given.
data AttestationPublishSettings = AttestationPublishSettings
    { apBlueprint :: !FilePath
    , apProvider :: !ProviderSettings
    , apSigner :: !Signer
    , apConfirmTimeout :: !(Maybe Int)
    , apTrace :: !TraceRequest
    , apRegistry :: !Asset
    , apReferenceOut :: !FilePath
    }
    deriving stock (Show, Eq)

-- | Everything @ckeri attestation mint@ is given.
data AttestationMintSettings = AttestationMintSettings
    { amBlueprint :: !FilePath
    , amProvider :: !ProviderSettings
    , amSigner :: !Signer
    , amConfirmTimeout :: !(Maybe Int)
    , amTrace :: !TraceRequest
    , amRegistry :: !Asset
    , amAid :: !Text
    , amReplies :: !FilePath
    , amReference :: !FilePath
    }
    deriving stock (Show, Eq)

-- | Everything @ckeri attestation read@ is given: no signer, nothing is spent.
data AttestationReadSettings = AttestationReadSettings
    { arBlueprint :: !FilePath
    , arProvider :: !ProviderSettings
    , arTrace :: !TraceRequest
    , arRegistry :: !Asset
    , arAid :: !Text
    }
    deriving stock (Show, Eq)

-- | Everything @ckeri attestation burn@ is given.
data AttestationBurnSettings = AttestationBurnSettings
    { abBlueprint :: !FilePath
    , abProvider :: !ProviderSettings
    , abSigner :: !Signer
    , abConfirmTimeout :: !(Maybe Int)
    , abTrace :: !TraceRequest
    , abRegistry :: !Asset
    , abTokenName :: !Text
    , abReference :: !FilePath
    }
    deriving stock (Show, Eq)

-- ---------------------------------------------------------------------
-- Publish
-- ---------------------------------------------------------------------

{- | Publish the attestation policy as a reference script, through Singular's write path, whichever way it is signed. The policy is applied to the two
constants of the registry the token names, so any registry of a release (the earlier ones too) gives the same policy id; the file named by
@--attestation-reference-out@ is written, and not replaced, once the transaction is built: its identity is the same whether it is signed in the run or
staged, so the record names the output the signed transaction will hold. A transaction that never reaches the chain leaves a record of an output that is not
there, which the commands that read it refuse by name before they build.
-}
runAttestationPublish :: AttestationPublishSettings -> IO ()
runAttestationPublish = runAttestationPublishWith productionResolver productionWriter

-- | The publish command over the resolver and the write it is given: the packaged command is this with the production ones.
runAttestationPublishWith :: RegistryResolver -> RegistryWriter -> AttestationPublishSettings -> IO ()
runAttestationPublishWith resolver writer settings = finishCommand (apTrace settings) "attestation publish" $ \tracer -> do
    (opened, blueprint, deployment) <- preflight $ do
        refuseTakenBundleOf (apSigner settings)
        hPutStrLn stderr "ckeri: not for mainnet"
        opened <- openSignerFor "publish" (apProvider settings) (apSigner settings)
        primary <- loadPrimaryBlueprint (apBlueprint settings) >>= orRefuse
        written <- checkFileWritable (apReferenceOut settings)
        either (refuse . renderFilesError) pure written
        deployment <- deploymentOf resolver "publish" (apBlueprint settings) (apProvider settings) opened primary (apRegistry settings)
        pure (opened, primary, deployment)
    writer tracer "attestation publish" opened (apProvider settings) (apConfirmTimeout settings) (apRegistry settings) $ \staged _ runtime payer -> do
        outcome <- publishPolicy runtime (\_ -> pure ()) PublishRequest{publishBlueprint = blueprint, publishDeployment = deployment, publishPayer = payer}
        case outcome of
            Left failure -> refusedWithPlanned (stopClass failure) [] (unlines (renderAttestationFailure "attestation publish" "publish" failure)) []
            Right published -> do
                recorded <- writeAttestationPolicyRecord (apReferenceOut settings) (publishedRecord published)
                case recorded of
                    -- only what was observed: the file that could not be written and the state the publication was seen in on this route
                    Left failure -> refusedWithPlanned ClientRefusal [] (unlines [renderFilesError failure, "the record was not written", observedState staged published]) (publishedFields published)
                    Right () -> pure (publishedFields published <> textFields [("attestation-reference", T.pack (apReferenceOut settings))])
  where
    -- a run that only stages leaves the transaction for its signer; a run that signs has seen it settle
    observedState staged published
        | staged = "the publication " <> renderTxIn (publishedReference published) <> " was built and left for the signer: this command signed and sent nothing of it"
        | otherwise = "the publication settled as " <> renderTxIn (publishedReference published)
    publishedFields published =
        textFields
            [ ("publish-transaction", renderTransactionId (publishedTransaction published))
            , ("policy-id", T.pack (hex (publishedPolicy published)))
            , ("reference-output", T.pack (renderTxIn (publishedReference published)))
            , ("reference-script-bytes", T.pack (show (publishedProgramBytes published)))
            , ("publish-fee", T.pack (show (publishedFee published)))
            ]

-- ---------------------------------------------------------------------
-- Mint
-- ---------------------------------------------------------------------

{- | Mint the attestation of the replies of an identifier's witnesses, through Singular's write path. The replies are a file of keripy's own CESR stream; nothing
is fetched. They are judged with the policy's own rules at the last valid instant of the transaction before it is built, so a refusal names the Lean's clause and
nothing is spent.
-}
runAttestationMint :: AttestationMintSettings -> IO ()
runAttestationMint = runAttestationMintWith productionResolver productionWriter

-- | The mint command over the resolver and the write it is given: the packaged command is this with the production ones.
runAttestationMintWith :: RegistryResolver -> RegistryWriter -> AttestationMintSettings -> IO ()
runAttestationMintWith resolver writer settings = finishCommand (amTrace settings) "attestation mint" $ \tracer -> do
    (opened, blueprint, deployment, record, aid, replies) <- preflight $ do
        refuseTakenBundleOf (amSigner settings)
        hPutStrLn stderr "ckeri: not for mainnet"
        opened <- openSignerFor "mint" (amProvider settings) (amSigner settings)
        primary <- loadPrimaryBlueprint (amBlueprint settings) >>= orRefuse
        aid <- identifierOf (amAid settings) >>= orRefuse
        record <- readRecord (amReference settings)
        replies <-
            try @IOException (BS.readFile (amReplies settings)) >>= \case
                Left failure -> refuse ("replies-unreadable: " <> amReplies settings <> ": " <> show failure)
                Right stream -> pure stream
        deployment <- deploymentOf resolver "mint" (amBlueprint settings) (amProvider settings) opened primary (amRegistry settings)
        pure (opened, primary, deployment, record, aid, replies)
    writer tracer "attestation mint" opened (amProvider settings) (amConfirmTimeout settings) (amRegistry settings) $ \_ _ runtime payer -> do
        outcome <-
            mintFromReplies
                runtime
                (\_ -> pure ())
                MintRequest{mintBlueprint = blueprint, mintDeployment = deployment, mintRecord = record, mintAid = aid, mintReplies = replies, mintPayer = payer}
        case outcome of
            Left failure -> refusedWithPlanned (stopClass failure) [] (unlines (renderAttestationFailure "attestation mint" "mint" failure)) []
            Right minted ->
                pure . textFields $
                    [ ("mint-transaction", renderTransactionId (mintedTransaction minted))
                    , ("attestation-name", T.pack (hex (mintedName minted)))
                    , ("attestation-output", T.pack (renderTxIn (mintedOutput minted)))
                    , ("mint-fee", T.pack (show (mintedFee minted)))
                    , ("attestation-replies", T.pack (show (mintedReplies minted)))
                    , ("attested-at", T.pack (show (atAttestedAt (paAttestation (mintedFacts minted)))))
                    , ("valid-until-ms", T.pack (show (mintedUpperMs minted)))
                    ]

-- ---------------------------------------------------------------------
-- Burn
-- ---------------------------------------------------------------------

{- | Burn an attestation the signer's wallet holds, through Singular's write path: the unit of the name is burnt and the output that holds it is spent. A unit the
wallet does not hold is refused by name before anything is built.
-}
runAttestationBurn :: AttestationBurnSettings -> IO ()
runAttestationBurn = runAttestationBurnWith productionResolver productionWriter

-- | The burn command over the resolver and the write it is given: the packaged command is this with the production ones.
runAttestationBurnWith :: RegistryResolver -> RegistryWriter -> AttestationBurnSettings -> IO ()
runAttestationBurnWith resolver writer settings = finishCommand (abTrace settings) "attestation burn" $ \tracer -> do
    (opened, blueprint, deployment, record, name) <- preflight $ do
        refuseTakenBundleOf (abSigner settings)
        hPutStrLn stderr "ckeri: not for mainnet"
        opened <- openSignerFor "burn" (abProvider settings) (abSigner settings)
        primary <- loadPrimaryBlueprint (abBlueprint settings) >>= orRefuse
        name <- tokenNameOf (abTokenName settings) >>= orRefuse
        record <- readRecord (abReference settings)
        deployment <- deploymentOf resolver "burn" (abBlueprint settings) (abProvider settings) opened primary (abRegistry settings)
        pure (opened, primary, deployment, record, name)
    writer tracer "attestation burn" opened (abProvider settings) (abConfirmTimeout settings) (abRegistry settings) $ \_ _ runtime payer -> do
        outcome <-
            burnHeld
                runtime
                (\_ -> pure ())
                BurnRequest{burnBlueprint = blueprint, burnDeployment = deployment, burnRecord = record, burnName = name, burnPayer = payer}
        case outcome of
            Left failure -> refusedWithPlanned (stopClass failure) [] (unlines (renderAttestationFailure "attestation burn" "burn" failure)) []
            Right burnt ->
                pure . textFields $
                    [ ("burn-transaction", renderTransactionId (burntTransaction burnt))
                    , ("attestation-name", T.pack (hex name))
                    , ("burn-fee", T.pack (show (burntFee burnt)))
                    ]

-- ---------------------------------------------------------------------
-- Read
-- ---------------------------------------------------------------------

{- | Read the attestations of an identifier's checkpoint through the ledger provider, and print what is found: the checkpoint, and for each attestation its facts,
its attested time and age, the number of replies, and whether it names the checkpoint's current state, which is the consumer library's own check of it. Nothing
is signed or spent.
-}
runAttestationRead :: AttestationReadSettings -> IO ()
runAttestationRead = runAttestationReadWith productionResolver openRegistryKoiosRead

-- | The read command over the resolver and the opener of the provider it is given: the packaged command is this with the production ones.
runAttestationReadWith :: RegistryResolver -> KoiosReadOpener -> AttestationReadSettings -> IO ()
runAttestationReadWith resolver open settings = do
    aid <- identifierOf (arAid settings) >>= either dieZero pure
    primary <- loadPrimaryBlueprint (arBlueprint settings) >>= either dieZero pure
    let provider = arProvider settings
        access =
            KoiosAccess
                { koiosUrl = T.pack (providerUrl provider)
                , koiosTokenFile = providerTokenFile provider
                , koiosNetworkMagic = fromIntegral (providerMagic provider)
                , koiosFundingAddress = ""
                , koiosSigningKey = SignerKeyFile ""
                , koiosNetworkTime = providerTimeDirectory provider
                }
    (identity, registryRecord) <- resolveRegistryFor resolver "attestation read" (arBlueprint settings) access primary (arRegistry settings) >>= either dieZero pure
    deployment <- either (dieZero . ("deployment-refused: " <>) . renderRefusal) pure (deriveRecordedDeployment primary identity registryRecord)
    let context = contextOfDeployment deployment
    artifact <- either (dieZero . ("policy-not-derived: " <>)) pure (deriveFreshnessPolicy primary context)
    let policy = scriptHashBytes (artifactScriptHash artifact)
    open access $ \(Acquirer acquire) ->
        acquire
            ( \session ->
                tipObservation session >>= \case
                    Left failure -> pure (Left ("tip-not-read: " <> show failure))
                    Right Evidenced{value = tip} ->
                        either (Left . renderAttestationRefusal) Right
                            <$> readAttestations
                                (fmap (fmap (\Evidenced{value = held} -> held)) . outputs session)
                                (pure (fromIntegral (observedBlockTime tip) * 1000))
                                context
                                (seedOf deployment)
                                aid
                                policy
            )
            >>= \case
                Left failure -> dieZero ("provider-not-acquired: " <> show failure)
                Right (Left failure) -> dieZero failure
                Right (Right observed) -> mapM_ putStrLn (renderObserved (providerUrl provider) (arAid settings) policy observed)

-- | What a read prints: the registry's side, then each attestation, one fact to a line.
renderObserved :: String -> Text -> ByteString -> Observed -> [String]
renderObserved url aid policy observed =
    [ "source: " <> url
    , "identifier: " <> T.unpack aid
    , "policy-id: " <> hex policy
    , "checkpoint-output: " <> renderTxIn (observedCheckpoint observed)
    , "checkpoint-sequence: " <> show (observedSequence observed)
    , "attestations: " <> show (length (observedReports observed))
    ]
        <> concatMap report (observedReports observed)
  where
    -- a key or an event digest is the text KERI spells it as; anything that is not printable text is shown as hexadecimal and never as raw bytes, which a terminal would take for itself
    spelled bytes
        | not (BS.null bytes) && BS.all (\byte -> byte > 0x20 && byte < 0x7f) bytes = B8.unpack bytes
        | otherwise = "0x" <> hex bytes
    report Reported{reportedName = name, reportedOutput = output, reportedFacts = PresentedAttestation{paAttestation = a}, reportedAgeMs = age, reportedNamesState = names} =
        [ "attestation: " <> hex name
        , "attestation-output: " <> renderTxIn output
        , "attestation-sequence: " <> show (atS a)
        , "attestation-digest: " <> spelled (atD a)
        , "attestation-establishment: " <> show (atEe a)
        , "attestation-keys: " <> unwords (map spelled (keyDigests (atK a)))
        , "attestation-keys-threshold: " <> hex (canonicalCborData (keyThreshold (atK a)))
        , "attestation-next-keys: " <> unwords (map hex (keyDigests (atN a)))
        , "attestation-next-keys-threshold: " <> hex (canonicalCborData (keyThreshold (atN a)))
        , "attestation-attested-at: " <> show (atAttestedAt a)
        , "attestation-age: " <> show age
        , "attestation-replies: " <> show (atCount a)
        , "attestation-names-current-state: " <> (if names then "yes" else "no")
        ]

-- ---------------------------------------------------------------------
-- What the commands share
-- ---------------------------------------------------------------------

-- | The deployment of the registry the token names, resolved as the other commands resolve it: refused by name, with nothing spent, when it cannot be.
deploymentOf :: RegistryResolver -> String -> FilePath -> ProviderSettings -> OpenedSigner -> Blueprint -> Asset -> IO RegistryDeployment
deploymentOf resolver operation blueprintPath provider opened primary token = do
    (identity, record) <- resolveRegistryFor resolver operation blueprintPath (koiosAccessOf provider opened) primary token >>= orRefuse
    either (refuse . ("deployment-refused: " <>) . renderRefusal) pure (deriveRecordedDeployment primary identity record)

-- | The record of a publication a command is told to read: refused by name, with nothing spent, when it cannot be read.
readRecord :: FilePath -> IO AttestationPolicyRecord
readRecord path =
    readAttestationPolicyRecord path >>= \case
        Left failure -> refuse (renderFilesError failure)
        Right record -> pure record

-- | The identifier exactly as signed: one complete qualified B, D or E identifier.
identifierOf :: Text -> IO (Either String ByteString)
identifierOf aid = pure $ case parsePrimitive (TE.encodeUtf8 aid) of
    Right (Ed25519PublicKey _, rest) | B8.null rest -> Right (TE.encodeUtf8 aid)
    Right (SelfAddressing _, rest) | B8.null rest -> Right (TE.encodeUtf8 aid)
    _ -> Left "aid-invalid: the identifier must be one complete qualified B, D or E identifier, as it was signed"

-- | The name of a token as the lowercase hexadecimal the commands print: thirty-two bytes.
tokenNameOf :: Text -> IO (Either String ByteString)
tokenNameOf spelled = pure $ case convertFromBase Base16 (TE.encodeUtf8 spelled) of
    Right bytes | BS.length bytes == 32 -> Right bytes
    _ -> Left ("token-name-invalid: " <> T.unpack spelled <> " is not the 64 hexadecimal digits of an attestation's name")

-- | Stop a read by name with nothing spent: its refusal is a line on standard error and the status is 1.
dieZero :: String -> IO a
dieZero message = hPutStrLn stderr ("ckeri: " <> message) >> hPutStrLn stderr zeroSpend >> exitFailure

{- | The class a stopped command ends in: node-unavailable when the provider was down and nothing had been sent, a client refusal otherwise. Each of these
commands is one transaction: a down provider with a transaction already handed over is one of the failures that carry the attempt.
-}
stopClass :: AttestationFailure -> OutcomeClass
stopClass = \case
    AttestationTransaction (NodeDown _) -> NodeUnavailable
    _ -> ClientRefusal

-- | What a stopped command tells the person running it, in the words every registry command uses for the same causes.
renderAttestationFailure :: String -> String -> AttestationFailure -> [String]
renderAttestationFailure command kind = \case
    AttestationRefused refusal
        | builtNothing refusal -> ["ckeri: " <> command <> " " <> phrase Command <> ": " <> renderAttestationRefusal refusal, zeroSpend]
        | otherwise -> ["ckeri: " <> command <> " stopped after its transaction was built: " <> renderAttestationRefusal refusal]
    AttestationTransaction failure -> renderSubmitFailure command kind False failure <> [zeroSpend | nothingSpent failure]
  where
    -- every refusal but one is made before a transaction exists; the exception is a transaction this run built and found wanting, of which nothing is said but that it exists
    builtNothing = \case
        NoReferenceOutput _ -> False
        _ -> True
    -- nothing of this command reached the node: it was refused, failed before signing or was signed and never handed over
    nothingSpent = \case
        BuildRefused _ -> True
        EvaluationFailed _ -> True
        PurposesDiffer _ -> True
        BudgetExceeded _ _ -> True
        SigningRefused _ -> True
        NodeFailed _ -> True
        NodeDown _ -> True
        NotHandedOver _ _ -> True
        _ -> False

renderFilesError :: FilesError -> String
renderFilesError = \case
    FileExists path -> "file-exists: " <> path <> " is already there; it is not overwritten"
    DirectoryMissing path -> "directory-missing: " <> path
    DirectoryNotWritable path -> "directory-not-writable: " <> path
    NotAFile path -> "not-a-file: " <> path
    FileIo path message -> "file-error: " <> path <> ": " <> evidence message
    RecordFileInvalid path why -> "attestation-reference-invalid: " <> path <> ": " <> show why
    other -> "files: " <> show other
