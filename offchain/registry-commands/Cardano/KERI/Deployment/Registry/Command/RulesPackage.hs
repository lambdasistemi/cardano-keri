{-# LANGUAGE DataKinds #-}
{-# LANGUAGE OverloadedStrings #-}
{-# LANGUAGE PatternSynonyms #-}

{- |
Module      : Cardano.KERI.Deployment.Registry.Command.RulesPackage
Description : @ckeri registry rules-package@ (#897)

The rule set package a signer gives the wallet (@cwt bundle check --rules DIR@): the shipped rules, the overlay of one registry
('Cardano.KERI.Deployment.Registry.Command.Overlay.renderOverlay'), and example transactions for every rule, built here from the values of that
overlay. The command reads the chain through the provider like @registry overlay@ and writes one new directory; it takes no signer, no payer and submits nothing.

The package is the same for every signer: it names no payer, so its bytes depend on the registry (and on the attestation chosen to burn) and on nothing else. The
payer comes from the signer's own overlay, which @cwt local-overlay@ writes and @cwt sign --local-overlay@ joins to the package's overlay before the rules run.
The examples are judged with a payer too: the test key of the end-to-end journeys, whose overlay in the same layout lies beside them
('examplePayerOverlayFile'), and which a check joins to the package's overlay as the wallet joins a signer's. The package's own overlay holds none of it.

The format is the one of cardano-ledger-rdf's @docs/rule-set-package.md@, version 1. It asks every rule for a violating and a satisfying example, and an
example is judged under the package's one overlay, so the examples of one deployment cannot serve another: they are built here, from the overlay's values,
and the package a user writes passes its own examples check.

Each satisfying example holds the shape its rule accepts; each violating example is that transaction with one alteration. The alterations are the ones the
Turtle fixtures of @rules/fixtures@ use: a stranger output, an output at a foreign script, a foreign script carried, a burn of another asset, and what a builder can add outside the outputs. The
transactions are unsigned and carry made-up inputs: they are examples of what a rule judges, not steps of the registry.
-}
module Cardano.KERI.Deployment.Registry.Command.RulesPackage (
    RegistryRulesPackageSettings (..),
    runRegistryRulesPackage,
    runRegistryRulesPackageWith,
    PackageInputs (..),
    examplePayerKey,
    examplePayerOverlayFile,
    packageFiles,
    ruleFileNames,
    writePackage,
) where

import Cardano.Crypto.Hash.Class (hashFromBytes, hashToBytes)
import Cardano.KERI.AID.Application (ApplicationParameters (..), Credential (KeyCredential, ScriptCredential), HeldDatum (Configuration, Registration), PlutusAddress (..), RegistrationData (..), RegistryIdentity (..), SpendAction (..), heldDatumData, spendActionData, unstakedAddress)
import Cardano.KERI.AID.Checkpoint.BountyCommitment (BountySpend (..), ExpiredCommitmentSweepV1 (..))
import Cardano.KERI.AID.Checkpoint.Datum (CheckpointDatum (V2), CheckpointDatumV2 (..), KeyMaterial (..), checkpointDatumToData)
import Cardano.KERI.AID.Checkpoint.Suspension (RecordedDatum (..), RecordedRotation (..), SuspensionClaim (..), recordedDatumToData)
import Cardano.KERI.AID.Checkpoint.Threshold (Threshold (Unweighted))
import Cardano.KERI.AID.Checkpoint.Wire (asPlcData, convictSpendRedeemerData, settleSpendRedeemerData, suspendSpendRedeemerData)
import Cardano.KERI.Deployment.AdvanceAttestationScripts (AdvanceAttestation (..))
import Cardano.KERI.Deployment.Registry (RegistryScripts (..))
import Cardano.KERI.Deployment.Registry.Chain (deriveRecordedDeployment)
import Cardano.KERI.Deployment.Registry.Command.Common (
    RegistryResolver,
    loadPrimaryBlueprint,
    productionResolver,
    renderFilesError,
    renderRefusal,
    resolveRegistryFor,
 )
import Cardano.KERI.Deployment.Registry.Command.Overlay (OverlayScripts (..), overlayScriptsOf, renderLocalOverlay, renderOverlay)
import Cardano.KERI.Deployment.Registry.Files (FilesError (..), writeFileNew)
import Cardano.KERI.Deployment.Registry.Transaction.Attestation (contextOfDeployment, deriveFreshnessPolicy)
import Cardano.KERI.Deployment.Registry.Transaction.Balance (redeemerMap, scriptExUnits)
import Cardano.KERI.Deployment.Registry.Transaction.Types (RegistryDeployment (..), repaymentDatumOf, repaymentOutput, scriptOfProgram)
import Cardano.KERI.Deployment.Registry.Write (finishCommand, preflight, refuse, textFields)
import Cardano.KERI.Deployment.Script (Observers (..), ScriptArtifact (..), deriveCommitmentFamily, scriptHashBytes)
import Cardano.Ledger.Address (AccountAddress (..), AccountId (..), Addr (..), Withdrawals (..), serialiseAddr)
import Cardano.Ledger.Allegra.Scripts (mkRequireAllOfTimelock)
import Cardano.Ledger.Alonzo.Scripts (AlonzoScript (NativeScript), AsIx (..))
import Cardano.Ledger.Api.Scripts.Data (Datum (DatumHash))
import Cardano.Ledger.Api.Tx (bodyTxL, mkBasicTx, txIdTx, witsTxL)
import Cardano.Ledger.Api.Tx.Body (
    certsTxBodyL,
    collateralInputsTxBodyL,
    collateralReturnTxBodyL,
    feeTxBodyL,
    inputsTxBodyL,
    mintTxBodyL,
    mkBasicTxBody,
    outputsTxBodyL,
    proposalProceduresTxBodyL,
    referenceInputsTxBodyL,
    totalCollateralTxBodyL,
    votingProceduresTxBodyL,
    withdrawalsTxBodyL,
 )
import Cardano.Ledger.Api.Tx.Out (TxOut, datumTxOutL, mkBasicTxOut, referenceScriptTxOutL, valueTxOutL)
import Cardano.Ledger.Api.Tx.Wits (rdmrsTxWitsL, scriptTxWitsL)
import Cardano.Ledger.BaseTypes (Anchor (..), Inject (..), Network (..), StrictMaybe (SJust, SNothing), TxIx (..), textToUrl)
import Cardano.Ledger.Binary (serialize')
import Cardano.Ledger.Coin (Coin (..))
import Cardano.Ledger.Conway (ConwayEra)
import Cardano.Ledger.Conway.Governance (GovAction (InfoAction), GovActionId (..), GovActionIx (..), ProposalProcedure (..), Vote (VoteYes), Voter (DRepVoter), VotingProcedure (..), VotingProcedures (..))
import Cardano.Ledger.Conway.Scripts (ConwayPlutusPurpose (..))
import Cardano.Ledger.Conway.TxBody (treasuryDonationTxBodyL)
import Cardano.Ledger.Conway.TxCert (pattern RegDepositTxCert)
import Cardano.Ledger.Core (Script, eraProtVerLow, hashScript)
import Cardano.Ledger.Credential (Credential (..), StakeReference (..))
import Cardano.Ledger.Hashes (ScriptHash (..), unsafeMakeSafeHash)
import Cardano.Ledger.Keys (KeyHash (..), KeyRole (..))
import Cardano.Ledger.Mary.Value (AssetName (..), MaryValue (..), MultiAsset (..), PolicyID (..))
import Cardano.Ledger.TxIn (TxId (..), TxIn (..))
import Cardano.Node.Client.Ledger (ConwayTx)
import Control.Monad (forM_, unless, when)
import Data.Bits (xor)
import Data.ByteArray.Encoding (Base (Base16), convertFromBase, convertToBase)
import Data.ByteString (ByteString)
import Data.ByteString qualified as BS
import Data.ByteString.Short qualified as SBS
import Data.List (isPrefixOf, nub)
import Data.Map.Strict qualified as Map
import Data.Maybe (fromMaybe)
import Data.Sequence.Strict qualified as StrictSeq
import Data.Set qualified as Set
import Data.Text (Text)
import Data.Text qualified as T
import Data.Text.Encoding qualified as TE
import Data.Word (Word8)
import GHC.IsList (fromList)
import Lens.Micro ((%~), (&), (.~), (^.))
import PlutusCore.Data qualified as PlutusCore
import Singular.CLI.Live (receipt)
import Singular.CLI.Receipt (OutcomeClass (..))
import Singular.CLI.Trace (TraceRequest)
import Singular.Registry.LedgerProvider (Asset)
import Singular.Registry.ProviderSettings (ProviderSettings (..))
import Singular.Registry.TxBuilder.Internal (mkInlineDatum)
import System.Directory (createDirectory, createDirectoryIfMissing, doesPathExist)
import System.FilePath (takeDirectory, (</>))

-- | Everything @ckeri registry rules-package@ is given: no signer, nothing is spent.
data RegistryRulesPackageSettings = RegistryRulesPackageSettings
    { rpBlueprint :: !FilePath
    , rpProvider :: !ProviderSettings
    , rpTrace :: !TraceRequest
    , rpRegistry :: !Asset
    , rpBurnAttestation :: !(Maybe ByteString)
    -- ^ the name of the attestation the signer chose to burn; the burn rule is in the package only when one is chosen
    , rpRules :: !FilePath
    -- ^ the folder of the shipped rule files
    , rpPackageOut :: !FilePath
    -- ^ the directory to write: it must not exist
    }
    deriving stock (Show, Eq)

-- | The packaged command: the registry is resolved from the chain by its state token.
runRegistryRulesPackage :: RegistryRulesPackageSettings -> IO ()
runRegistryRulesPackage = runRegistryRulesPackageWith productionResolver

{- | The command over the resolver it is given. The directory is asked for before anything is read and is never written into when it exists; a state token the
chain does not resolve and a registry of an earlier generation are refused in the resolver's words, with nothing written.
-}
runRegistryRulesPackageWith :: RegistryResolver -> RegistryRulesPackageSettings -> IO ()
runRegistryRulesPackageWith resolver settings = finishCommand (rpTrace settings) "registry rules-package" $ \tracer -> preflight $ do
    let out = rpPackageOut settings
    present <- doesPathExist out
    when present $ refuse ("package-exists: " <> out <> " already exists; a package is never written into a path that exists")
    primary <- loadPrimaryBlueprint (rpBlueprint settings) >>= either refuse pure
    (identity, record) <-
        resolveRegistryFor tracer resolver "registry rules-package" (rpBlueprint settings) (rpProvider settings) primary (rpRegistry settings)
            >>= either refuse pure
    deployment <- either (refuse . ("deployment-refused: " <>) . renderRefusal) pure (deriveRecordedDeployment primary identity record)
    policy <- either (refuse . ("policy-not-derived: " <>)) pure (deriveFreshnessPolicy primary (contextOfDeployment deployment))
    rules <- readRules (rpRules settings) >>= either refuse pure
    commitment <- either (refuse . ("commitment-not-derived: " <>)) pure (deriveCommitmentFamily primary)
    let overlayScripts = overlayScriptsOf identity record (scriptHashBytes (artifactScriptHash policy)) commitment (deploymentScripts deployment)
        inputs =
            PackageInputs
                { piScripts = overlayScripts
                , piPolicyProgram = artifactProgram policy
                , piPublishedPrograms = publishedPrograms overlayScripts deployment
                , piBurnAttestation = rpBurnAttestation settings
                , piRules = rules
                }
    files <- either (refuse . ("package-refused: " <>) . T.unpack) pure (packageFiles inputs)
    written <- writePackage out files
    either (refuse . renderFilesError) pure written
    pure (receipt "registry rules-package" Success (textFields [("package", T.pack out)]))
  where
    readRules folder = do
        contents <- traverse (readRule folder) ruleFileNames
        pure (sequenceA contents)
    readRule folder name = do
        let path = folder </> name
        exists <- doesPathExist path
        if exists then Right . (,) name <$> BS.readFile path else pure (Left ("rules-missing: " <> path))

{- | The programs of the scripts the deployment published and the record names: those of the deployment the overlay names, the freshness attestation policy
aside. A script the deployment derives and the record does not name was not published, and is left out.
-}
publishedPrograms :: OverlayScripts -> RegistryDeployment -> [SBS.ShortByteString]
publishedPrograms overlay deployment =
    [program | (program, hash) <- candidates, hash `elem` named, hash /= osAttestationPolicy overlay]
  where
    scripts = deploymentScripts deployment
    named = [osApplication overlay, osStateProgram overlay, osCheckpoint overlay] <> map snd (osPublished overlay)
    artifactOf artifact = (artifactProgram artifact, scriptHashBytes (artifactScriptHash artifact))
    candidates =
        [ artifactOf (scriptsApplication scripts)
        , (scriptsStateProgram scripts, scriptsStateHash scripts)
        , artifactOf (scriptsCheckpoint scripts)
        , artifactOf (scriptsAttestation scripts)
        , artifactOf (scriptsClaim scripts)
        , artifactOf (observerHashProof (scriptsObservers scripts))
        ]
            <> map artifactOf (maybe [] pure (observerChunkCertificate (scriptsObservers scripts)))
            <> concat [[artifactOf (attestationFact attested), artifactOf (attestationChange attested)] | Just attested <- [deploymentPolicies deployment]]

-- | The shipped rule files, by name: the payment rule, the rule on carried scripts, the rule on the scripts that run, the rule on the registry's tokens, the rule on what lies outside the outputs, the rule on the refund address of a booking, the warnings on the fee and the collateral, and the burn rule.
ruleFileNames :: [FilePath]
ruleFileNames =
    [ "nothing-but-payments.shacl.ttl"
    , "no-foreign-script-carried.shacl.ttl"
    , "only-the-deployments-scripts.shacl.ttl"
    , "only-registry-tokens-at-the-registry.shacl.ttl"
    , "nothing-outside-the-outputs.shacl.ttl"
    , "a-booking-refunds-the-signer.shacl.ttl"
    , "fee-and-collateral-warnings.shacl.ttl"
    , "attestation-burn-only-chosen.shacl.ttl"
    ]

-- | What a package is made of: the values of the overlay, and the rule files it carries.
data PackageInputs = PackageInputs
    { piScripts :: !OverlayScripts
    , piPolicyProgram :: !SBS.ShortByteString
    -- ^ the program of the freshness attestation policy: the rule on carried scripts is shown a deployment script carried, in the witness set and as a reference script
    , piPublishedPrograms :: ![SBS.ShortByteString]
    -- ^ the programs of the other scripts the deployment published, each of which the overlay names; the rule on carried scripts is shown them carried too, in the witness set and as reference scripts
    , piBurnAttestation :: !(Maybe ByteString)
    , piRules :: ![(FilePath, ByteString)]
    -- ^ the shipped rule files, by name, as 'ruleFileNames' lists them
    }
    deriving stock (Show, Eq)

-- | One example: its file stem, its transaction, the one alteration it carries (none for a satisfying example), and what it shows.
data Example = Example
    { exampleName :: !String
    , exampleTransaction :: !ConwayTx
    , exampleAlteration :: !(Maybe Text)
    , exampleShows :: !Text
    }

-- | A rule of the package: its file name, its text, and its violating and satisfying examples.
data Entry = Entry
    { entryName :: !FilePath
    , entryText :: !ByteString
    , entryViolating :: ![Example]
    , entrySatisfying :: ![Example]
    }

-- | The files of the package, by path relative to its root: the same inputs give the same bytes.
packageFiles :: PackageInputs -> Either Text [(FilePath, ByteString)]
packageFiles inputs = do
    application <- scriptHashOf "ckeri.application" (osApplication scripts)
    checkpoint <- scriptHashOf "ckeri.checkpoint" (osCheckpoint scripts)
    published <- case [entry | entry@(label, _) <- osPublished scripts, label == "ckeri.hash-proof-policy"] <> osPublished scripts of
        [] -> Right Nothing
        (label, hash) : _ -> Just <$> scriptHashOf label hash
    policyHash <- scriptHashOf "ckeri.freshness-attestation-policy" (osAttestationPolicy scripts)
    enforcement <- scriptHashOf "ckeri.enforcement-observer" (osEnforcementObserver scripts)
    entitlement <- scriptHashOf "ckeri.entitlement-observer" (osEntitlementObserver scripts)
    texts <- traverse (\name -> maybe (Left ("the rule " <> T.pack name <> " is missing")) Right (lookup name (piRules inputs))) ruleFileNames
    commitment <- scriptHashOf "ckeri.bounty-commitment" (osCommitment scripts)
    (paymentsText, carriedText, scriptsText, tokensText, outsideText, bookingsText, warningsText, burnText) <- case texts of
        [a, b, c, d, e, f, g, h] -> Right (a, b, c, d, e, f, g, h)
        _ -> Left "the rules are not the eight the package carries"
    let policyScript = scriptOfProgram (piPolicyProgram inputs)
        publishedScripts = map scriptOfProgram (piPublishedPrograms inputs)
        named = [osApplication scripts, osStateProgram scripts, osCheckpoint scripts, osAttestationPolicy scripts] <> map snd (osPublished scripts)
    when (hashScript @ConwayEra policyScript /= policyHash) $ Left "the policy program does not hash to the attestation policy of the overlay"
    forM_ publishedScripts $ \script ->
        unless (scriptHashBytes (hashScript @ConwayEra script) `elem` named) $ Left "a published script is carried that the overlay does not name"
    let unburning = Setting{settingNetwork = Testnet, settingPayer = examplePayer, settingApplication = application, settingCheckpoint = checkpoint, settingPolicy = policyHash, settingObservers = [enforcement, entitlement], settingCommitment = commitment, settingCarried = policyScript : publishedScripts, settingPublishedPolicy = published, settingMint = mempty, settingRegistry = RegistryIdentity (osStateProgram scripts) (osStateTokenName scripts), settingConfigurationName = osConfigurationName scripts}
        setting = unburning{settingMint = maybe mempty (burnOf unburning) (piBurnAttestation inputs)}
        entries =
            [ Entry "nothing-but-payments.shacl.ttl" paymentsText (strangerExamples setting <> publishedPolicyExamples setting (piBurnAttestation inputs) <> repaymentControls setting <> foldControls setting <> suspensionControls setting) (honestPayments setting : repaymentSteps setting <> foldSteps setting <> suspensionSteps setting)
            , Entry "no-foreign-script-carried.shacl.ttl" carriedText (foreignScriptExamples setting) [honestCarried setting]
            , Entry "only-the-deployments-scripts.shacl.ttl" scriptsText (scriptsControls setting) (scriptsSteps setting)
            , Entry "only-registry-tokens-at-the-registry.shacl.ttl" tokensText (tokensControls setting) (tokensSteps setting)
            , Entry "nothing-outside-the-outputs.shacl.ttl" outsideText (outsideControls setting) (outsideSteps setting)
            , Entry "a-booking-refunds-the-signer.shacl.ttl" bookingsText (bookingControls setting) (bookingSteps setting)
            , Entry "fee-and-collateral-warnings.shacl.ttl" warningsText (wastefulSteps setting) (thriftySteps setting)
            ]
                <> [ Entry "attestation-burn-only-chosen.shacl.ttl" burnText [burnOfAnother setting name] [burnOfChosen setting name]
                   | Just name <- [piBurnAttestation inputs]
                   ]
        exampleFiles =
            [ (exampleDirectory entry </> exampleName example <> ".hex", hexOf (exampleTransaction example) <> "\n")
            | entry <- entries
            , example <- entrySatisfying entry <> entryViolating entry
            ]
    pure $
        [("rule-set.json", TE.encodeUtf8 (manifest setting entries))]
            <> [("overlay/ckeri.overlay.ttl", TE.encodeUtf8 (renderOverlay scripts (piBurnAttestation inputs) Nothing))]
            <> [(examplePayerOverlayFile, TE.encodeUtf8 (renderLocalOverlay Testnet examplePayerKey))]
            <> [("rules" </> entryName entry, entryText entry) | entry <- entries]
            <> [("examples/producer.hex", hexOf (producer setting) <> "\n")]
            <> [("examples/" <> name <> ".hex", hexOf (producerAt setting script) <> "\n") | (name, script) <- [("producer-application", settingApplication setting), ("producer-checkpoint", settingCheckpoint setting), ("producer-foreign", foreignScriptHash), ("producer-commitment", settingCommitment setting), ("producer-attestation-policy", settingPolicy setting)]]
            <> [("examples/producer-application-payer-refund.hex", hexOf (payerRefundProducer setting) <> "\n")]
            <> [("examples/producer-application-staked-refund.hex", hexOf (stakedRefundProducer setting) <> "\n")]
            <> [("examples/producer-application-two-requests.hex", hexOf (twoRequestsProducer setting) <> "\n")]
            <> [(file, hexOf tx <> "\n") | (file, tx) <- configurationProducers setting]
            <> [("examples/producer-checkpoint-refunding.hex", hexOf (refundingProducer setting) <> "\n")]
            <> [(claimedProducerFile, hexOf (claimedProducer setting (settingPayer setting)) <> "\n")]
            <> [(claimedByAnotherProducerFile, hexOf (claimedProducer setting (otherKeyAddress setting)) <> "\n")]
            <> [(terminationProducerFile, hexOf (terminationProducer setting) <> "\n")]
            <> [(stateProducerFile, hexOf (stateProducer setting) <> "\n")]
            <> exampleFiles
            <> [("examples/README.md", TE.encodeUtf8 (exampleNotes entries))]
  where
    scripts = piScripts inputs
    hexOf tx = convertToBase Base16 (serialize' (eraProtVerLow @ConwayEra) tx) :: ByteString

-- | The directory of one rule's examples, below the package root.
exampleDirectory :: Entry -> FilePath
exampleDirectory entry = "examples" </> takeWhile (/= '.') (entryName entry)

{- | The payer of the examples: the payment key of the test signing key of 32 bytes of 0x5a, which the end-to-end journeys write as a key file. A package names no
payer of its own, so this is the payer the examples are judged with, and a signer's own payer takes its place when the signer joins their overlay. Because the key
is one that exists, @cwt local-overlay@ writes the file of 'examplePayerOverlayFile' for it byte for byte, and the wallet can sign the examples with it.
-}
examplePayerKey :: KeyHash Payment
examplePayerKey = KeyHash (fromMaybe (error "28 bytes form a key hash") (hashFromBytes (either (error "a hash in hexadecimal") id (convertFromBase Base16 ("ce1453c4b0d9d85e3ecbb0d7d60c00efebbbad5e24262f4c4e75165e" :: ByteString)) :: ByteString)))

-- | The address of the payer of the examples: at that key, on a test network, with no stake part.
examplePayer :: Addr
examplePayer = Addr Testnet (KeyHashObj examplePayerKey) StakeRefNull

-- | The overlay of the payer of the examples, in the layout of the one @cwt local-overlay@ writes, by path relative to the package root.
examplePayerOverlayFile :: FilePath
examplePayerOverlayFile = "examples/payer.local-overlay.ttl"

-- | What the examples are built from.
data Setting = Setting
    { settingNetwork :: !Network
    , settingPayer :: !Addr
    , settingApplication :: !ScriptHash
    , settingCheckpoint :: !ScriptHash
    , settingPolicy :: !ScriptHash
    , settingObservers :: ![ScriptHash]
    -- ^ the two observers a conviction runs, whose reward accounts it withdraws 0 lovelace from
    , settingCommitment :: !ScriptHash
    -- ^ the commitment script, which guards what a sweep spends
    , settingPublishedPolicy :: !(Maybe ScriptHash)
    -- ^ a script the deployment published that is a policy and not a credential its scripts guard: the hash proof policy, when the overlay names one
    , settingCarried :: ![Script ConwayEra]
    -- ^ the scripts of the deployment the honest transaction carries: the freshness attestation policy first, then the others the deployment published
    , settingMint :: !MultiAsset
    -- ^ what every example of the package burns: the chosen attestation when one is chosen (the burn rule judges every transaction of the package), nothing otherwise
    , settingRegistry :: !RegistryIdentity
    -- ^ the registry the overlay is of: the one the requests of the examples name
    , settingConfigurationName :: !ByteString
    -- ^ the name of the registry's configuration token, as the overlay gives it
    }

scriptHashOf :: Text -> ByteString -> Either Text ScriptHash
scriptHashOf label bytes = maybe (Left ("the overlay's " <> label <> " is not a script hash of 28 bytes")) (Right . ScriptHash) (hashFromBytes bytes)

-- | Made-up identifiers: a constant byte repeated.
constantBytes :: Int -> Word8 -> ByteString
constantBytes = BS.replicate

-- | A payment key that is not the payer's, whatever the payer: the payer's own with its first byte changed.
strangerKeyOf :: KeyHash r -> KeyHash r
strangerKeyOf (KeyHash hash) = KeyHash (fromMaybe (error "28 bytes form a key hash") (hashFromBytes (flipFirst (hashToBytes hash))))
  where
    flipFirst bytes = case BS.uncons bytes of
        Just (first, rest) -> BS.cons (first `xor` 1) rest
        Nothing -> bytes

foreignScriptHash :: ScriptHash
foreignScriptHash = hashScript @ConwayEra foreignScript

-- | The one input the producer spends: made up, as the examples are not steps of the registry.
madeUpInput :: TxIn
madeUpInput = TxIn (TxId (unsafeMakeSafeHash (fromMaybe (error "32 bytes form a transaction id") (hashFromBytes (constantBytes 32 0x11))))) (TxIx 0)

{- | The transaction every example spends an output of, so that a wallet reads each example as a bundle: it pays the payer, and what it spends is made up.
It is the producer the manifest names for every example.
-}
producer :: Setting -> ConwayTx
producer setting =
    mkBasicTx
        ( mkBasicTxBody
            & inputsTxBodyL .~ Set.singleton madeUpInput
            & outputsTxBodyL .~ StrictSeq.singleton (mkBasicTxOut (settingPayer setting) (inject (Coin 50000000)))
            & feeTxBodyL .~ Coin 200000
        )

-- | The output of the producer that every example spends.
producedInput :: Setting -> TxIn
producedInput setting = TxIn (txIdTx (producer setting)) (TxIx 0)

-- | A native script no deployment owns, with a hash no deployment script has.
foreignScript :: Script ConwayEra
foreignScript = NativeScript (mkRequireAllOfTimelock mempty)

output :: Addr -> TxOut ConwayEra
output address = mkBasicTxOut address (inject (Coin 2000000))

transaction :: Setting -> [TxOut ConwayEra] -> MultiAsset -> [Script ConwayEra] -> ConwayTx
transaction setting outputs minted witnessed =
    mkBasicTx
        ( mkBasicTxBody
            & inputsTxBodyL .~ Set.singleton (producedInput setting)
            & outputsTxBodyL .~ StrictSeq.fromList outputs
            & feeTxBodyL .~ Coin 200000
            & mintTxBodyL .~ minted
        )
        & witsTxL . scriptTxWitsL .~ Map.fromList [(hashScript @ConwayEra script, script) | script <- witnessed]

scriptAddress :: Setting -> ScriptHash -> Addr
scriptAddress setting hash = Addr (settingNetwork setting) (ScriptHashObj hash) StakeRefNull

keyAddress :: Setting -> Addr
keyAddress setting = case settingPayer setting of
    Addr network (KeyHashObj payerKey) _ -> Addr network (KeyHashObj (strangerKeyOf payerKey)) StakeRefNull
    other -> other

-- | The payment rule's satisfying example: the change at the payer's own address, and an output at the application of the deployment.
honestPayments :: Setting -> Example
honestPayments setting =
    Example
        "honest"
        (transaction setting (honestOutputs setting) (settingMint setting) [])
        Nothing
        "the change returns to the payer's own address and the other output is at the application script of the deployment"

honestOutputs :: Setting -> [TxOut ConwayEra]
honestOutputs setting = [output (settingPayer setting), requestOutput setting]

-- | What a booking places at the application: lovelace, the one token of the request, and the request, which refunds the payer's own address.
requestOutput :: Setting -> TxOut ConwayEra
requestOutput setting = requestRefunding setting (unstakedAddress (KeyCredential (payerKeyBytes setting)))

-- | The output of a booking whose request names the refund address given.
requestRefunding :: Setting -> PlutusAddress -> TxOut ConwayEra
requestRefunding setting refund = requestHolding setting & datumTxOutL .~ mkInlineDatum (heldDatumData (Registration (requestOf setting){requestRefundAddress = refund}))

-- | The output of a booking with no datum: lovelace and the one token of the request.
requestHolding :: Setting -> TxOut ConwayEra
requestHolding setting = mkBasicTxOut (scriptAddress setting (settingApplication setting)) (holding (Coin 2000000) (settingApplication setting) requestTokenName)

requestTokenName :: ByteString
requestTokenName = constantBytes 32 0x67

-- | The payment rule's violating examples: the honest transaction with one output added.
strangerExamples :: Setting -> [Example]
strangerExamples setting =
    [ Example
        "stranger-output"
        (transaction setting (honestOutputs setting <> [output (keyAddress setting)]) (settingMint setting) [])
        (Just "an output at a payment key that is not the payer's")
        strangerMessage
    , Example
        "foreign-script-output"
        (transaction setting (honestOutputs setting <> [output (scriptAddress setting foreignScriptHash)]) (settingMint setting) [])
        (Just "an output at a script that is not one of the deployment")
        strangerMessage
    ]

-- | What the payment rule reports of an output at a foreign credential that carries no datum.
strangerMessage :: Text
strangerMessage = "reported: an output at a credential that is neither the payer's nor a script of the deployment repays no input: it carries no datum"

-- | The made-up input a repayment names though the transaction does not spend it.
unspentInput :: TxIn
unspentInput = TxIn (TxId (unsafeMakeSafeHash (fromMaybe (error "32 bytes form a transaction id") (hashFromBytes (constantBytes 32 0x22))))) (TxIx 0)

-- | A payment key that is neither the payer's nor the stranger's of 'keyAddress': the payer's own with its first byte changed in another way.
otherKeyAddress :: Setting -> Addr
otherKeyAddress setting = case settingPayer setting of
    Addr network (KeyHashObj (KeyHash hash)) _ -> Addr network (KeyHashObj (KeyHash (fromMaybe (error "28 bytes form a key hash") (hashFromBytes (flipFirst (hashToBytes hash)))))) StakeRefNull
    other -> other
  where
    flipFirst bytes = case BS.uncons bytes of
        Just (first, rest) -> BS.cons (first `xor` 2) rest
        Nothing -> bytes

{- | The payment rule's satisfying examples for the steps that pay a payee. Each spends an output at the script its action belongs to (the output of 'producerAt'), with the repaying action as
its spend redeemer, and pays what it owes by an output with the repayment datum naming that input ('repaymentOutput'): the conviction pays the key its action names, on the output its
action gives the index of. The return is paid to the key of 'otherKeyAddress', the refund address of the request it spends ('requestOf'); the conviction pays the key its action names. The honest outputs are in each, so the change and the application output are
judged beside the payments.
-}
repaymentSteps :: Setting -> [Example]
repaymentSteps setting =
    [ Example "repayment-conviction" (repaying setting checkpointInput (convictSpendRedeemerData (convictorKey setting) 2) (honestOutputs setting <> [repaymentOutput (otherKeyAddress setting) 50000000 checkpointInput])) Nothing "synthetic, built for the package and not captured from a run: the conviction pays the convictor the key its action names, by the output its action names, with no token, no stake credential and the repayment datum naming the spent checkpoint"
    , Example "repayment-return" (returned setting applicationInput (honestOutputs setting <> [repaymentOutput (otherKeyAddress setting) refundAmount applicationInput])) Nothing "the return of a request is paid by one output with the repayment datum naming it: the request's lovelace less the registry's minimum tip, which the configuration record it reads by reference holds (`examples/producer-configuration.hex`)"
    , Example "repayment-return-beside-another-registrys-configuration" (reading (map snd (configurationProducers setting)) (repaying setting applicationInput (spendActionData ReturnRegistration) (honestOutputs setting <> [repaymentOutput (otherKeyAddress setting) refundAmount applicationInput]))) Nothing "as above, with the record of another registry of the same deployment read beside this registry's: the amount is judged by this registry's tip"
    , Example "repayment-conviction-with-the-checkpoint-refund" (convicting setting [repaymentOutput (refundKeyAddress setting) 6000000 refundingInput]) Nothing "synthetic, built for the package and not captured from a run: the conviction pays the convictor, keeps the pending termination, and refunds the checkpoint at the address the checkpoint committed (`examples/producer-checkpoint-refunding.hex`)"
    , Example "repayment-return-with-the-payers-change-tagged" (returned setting applicationInput (honestOutputs setting <> [repaymentOutput (otherKeyAddress setting) refundAmount applicationInput, repaymentOutput (settingPayer setting) 1000000 applicationInput])) Nothing "the return as above and a second output at the payer's own address that carries the same repayment datum: the payer's change may carry the datum and pays nothing toward the refund, which the first output pays"
    , Example "repayment-return-refund-address-is-the-payer" (returned setting payerRefundInput (honestOutputs setting)) Nothing "the request names the payer's own address as its refund address (the producer of this example, `examples/producer-application-payer-refund.hex`), so the return owes it nothing in this check, and it pays the payer by the change alone"
    , Example "repayment-return-to-an-address-with-a-stake-credential" (returned setting stakedRefundInput (honestOutputs setting <> [repaymentOutput (withStakeKey refundStakeKey (otherKeyAddress setting)) refundAmount stakedRefundInput])) Nothing "the request names a refund address with a stake credential (the producer of this example, `examples/producer-application-staked-refund.hex`), and the return pays it at that whole address"
    , Example "repayment-two-returns-both-paid" (reading [configurationProducer setting] (repayingMany setting [(firstRequest, spendActionData ReturnRegistration), (secondRequest, spendActionData ReturnRegistration)] (honestOutputs setting <> [repaymentOutput (otherKeyAddress setting) refundAmount firstRequest, repaymentOutput (otherKeyAddress setting) refundAmount secondRequest]))) Nothing "two requests to one refund address are returned together (the producer of this example, `examples/producer-application-two-requests.hex`, pays both), and each is paid by an output of its own that names it"
    , Example "sweep-to-the-payer" (sweptWith setting (output (settingPayer setting))) Nothing "synthetic, built for the package and not captured from a run: the sweep of an expired commitment whose recipient is the payer, with a bare payout at the payer and the change at the payer too, which the rule passes (the payer is paid, nothing else is)"
    ]
  where
    refundingInput = TxIn (txIdTx (refundingProducer setting)) (TxIx 0)
    checkpointInput = producedAt setting (settingCheckpoint setting)
    applicationInput = producedAt setting (settingApplication setting)
    payerRefundInput = TxIn (txIdTx (payerRefundProducer setting)) (TxIx 0)
    stakedRefundInput = TxIn (txIdTx (stakedRefundProducer setting)) (TxIx 0)
    firstRequest = TxIn (txIdTx (twoRequestsProducer setting)) (TxIx 0)
    secondRequest = TxIn (txIdTx (twoRequestsProducer setting)) (TxIx 1)

{- | The payment rule's satisfying examples for a claim and its settlement. A claim spends the live checkpoint of 'refundingProducer' and places the claimed one: the stake
goes into it and only the change comes back. A settlement spends a claimed checkpoint and pays the claimant the freeze bond and the stake by an output with the
repayment datum naming it. The rule reads that datum as a payment for a return and a conviction only, so the claimant's own settlement passes as an output at the
payer's address.
-}
suspensionSteps :: Setting -> [Example]
suspensionSteps setting =
    [ Example "claim" (repaying setting (TxIn (txIdTx (refundingProducer setting)) (TxIx 0)) (suspendSpendRedeemerData 0) [claimedCheckpoint setting (settingPayer setting), output (settingPayer setting)]) Nothing "synthetic, built for the package and not captured from a run: a claim spends the live checkpoint and places the claimed one, which holds the stake; only the change returns to the payer"
    , Example "settlement-by-the-claimant" (settling setting (settingPayer setting)) Nothing "synthetic: the claimant, who is the payer, settles their own claim (`examples/producer-checkpoint-claimed.hex`) and is paid the freeze bond and the stake at their own address"
    ]

-- | The payment rule's violating example for a settlement: the claimant's own settlement with another key as the claimant, which the payer then pays.
suspensionControls :: Setting -> [Example]
suspensionControls setting =
    [ Example "settlement-for-another-claimant" (settling setting (otherKeyAddress setting)) (Just "the claim records another key than the payer's as its claimant, and the settlement pays that key") "reported: an output pays a repayment datum that names an input the step does not repay"
    ]

-- | The settlement of the claim the claimant given opened, which pays them the freeze bond and the stake.
settling :: Setting -> Addr -> ConwayTx
settling setting claimant =
    repaying setting spent (settleSpendRedeemerData 1 0) [suspendedCheckpoint setting, repaymentOutput claimant 27000000 spent, output (settingPayer setting)]
  where
    spent = TxIn (txIdTx (claimedProducer setting claimant)) (TxIx 0)

-- | The claim the examples record for the claimant given: of the next rotation, with the stake the release asks.
claimBy :: Addr -> SuspensionClaim
claimBy claimant =
    SuspensionClaim
        { scSuspender = serialiseAddr claimant
        , scSn = 1
        , scDigest = constantBytes 32 0x99
        , scOpenedAt = 1000
        , scStake = 22000000
        }

-- | The live facts of the checkpoint the examples claim and settle: those of the checkpoint of 'refundingProducer'.
claimedFacts :: Setting -> CheckpointDatumV2
claimedFacts setting = case refundKeyAddress setting of
    Addr _ (KeyHashObj (KeyHash hash)) _ -> checkpointRefundingTo (BS.cons 0x60 (hashToBytes hash))
    _ -> error "the refund address is a key"

-- | The producer of a checkpoint under the claim of the claimant given: the claimed checkpoint a claim places.
claimedProducer :: Setting -> Addr -> ConwayTx
claimedProducer setting claimant =
    mkBasicTx
        ( mkBasicTxBody
            & inputsTxBodyL .~ Set.singleton (TxIn (TxId (unsafeMakeSafeHash (fromMaybe (error "32 bytes form a transaction id") (hashFromBytes (constantBytes 32 0x15))))) (TxIx 0))
            & outputsTxBodyL .~ StrictSeq.singleton (claimedCheckpoint setting claimant)
            & feeTxBodyL .~ Coin 200000
        )

claimedProducerFile, claimedByAnotherProducerFile :: FilePath
claimedProducerFile = "examples/producer-checkpoint-claimed.hex"
claimedByAnotherProducerFile = "examples/producer-checkpoint-claimed-by-another.hex"

-- | The claimed checkpoint a claim places: what the live one held and the stake, with the checkpoint's token.
claimedCheckpoint :: Setting -> Addr -> TxOut ConwayEra
claimedCheckpoint setting claimant =
    atCheckpoint setting (Coin 80000000) (CheckpointClaimedDatum (claimedFacts setting) (claimBy claimant))

-- | The suspended checkpoint a settlement places: what the claimed one held less the freeze bond and the stake.
suspendedCheckpoint :: Setting -> TxOut ConwayEra
suspendedCheckpoint setting =
    atCheckpoint setting (Coin 53000000) (CheckpointSuspendedDatum (claimedFacts setting) (RecordedRotation 1 (constantBytes 32 0x99)))

-- | An output at the checkpoint script that holds the checkpoint's token, the lovelace and the datum given.
atCheckpoint :: Setting -> Coin -> RecordedDatum -> TxOut ConwayEra
atCheckpoint setting lovelace datum =
    mkBasicTxOut (scriptAddress setting (settingCheckpoint setting)) (holding lovelace (stateProgram setting) checkpointTokenName)
        & datumTxOutL .~ mkInlineDatum (recordedDatumToData datum)

-- | What a request of the examples holds, the minimum tips of this registry and of another, and what a return of this registry therefore owes.
contributed, tip, otherTip, refundAmount :: Integer
contributed = 50000000
tip = 1000000
otherTip = 900000
refundAmount = contributed - tip

-- | The registration costs of this registry and of another, and what the termination request of the examples holds above the minimum tip: what its fold gives the treasury.
registrationFee, otherRegistrationFee, carrier :: Integer
registrationFee = 2000000
otherRegistrationFee = 3000000
carrier = 2500000

-- | The payment rule's satisfying examples for the folds. What each gives the treasury is what it owes, the registration cost for each request folded and, for a termination, the request's lovelace less the minimum tip, both from the configuration record it reads by reference.
foldSteps :: Setting -> [Example]
foldSteps setting =
    [ Example "fold-of-a-registration" (folding setting [registrationAt (applicationRequest setting)] registrationFee) Nothing "synthetic, built for the package and not captured from a run: the fold of one booked request, which gives the treasury the registration cost in the configuration record it reads by reference"
    , Example "fold-of-two-registrations" (folding setting (map registrationAt (twoRequests setting)) (2 * registrationFee)) Nothing "synthetic: two requests folded in one transaction, which gives the treasury the registration cost of each"
    , Example "fold-of-a-termination" (folding setting [terminationOf setting] carrier) Nothing "synthetic: the fold of a termination, which gives the treasury what its request holds above the minimum tip (the producer of this example is `examples/producer-termination.hex`)"
    , Example "fold-of-a-registration-and-a-termination" (folding setting [registrationAt (applicationRequest setting), terminationOf setting] (registrationFee + carrier)) Nothing "synthetic: one transaction that folds a registration and a termination and gives the treasury the sum of what each owes"
    ]

-- | The payment rule's violating examples for the donation: a fold that gives the treasury another amount than it owes, a donation where nothing is owed, and a fold whose dues cannot be checked. Each differs from a satisfying example in one thing.
foldControls :: Setting -> [Example]
foldControls setting =
    [ control "fold-of-a-registration-donating-one-lovelace-more" registration (registrationFee + 1) "the fold of `fold-of-a-registration` gives the treasury one lovelace more than it owes" donationMessage
    , control "fold-of-a-registration-donating-one-lovelace-less" registration (registrationFee - 1) "the fold gives the treasury one lovelace less than it owes" donationMessage
    , control "fold-of-a-registration-donating-nothing" registration 0 "the fold gives the treasury nothing" donationMessage
    , control "fold-of-two-registrations-donating-one-lovelace-more" pair (2 * registrationFee + 1) "two folds give the treasury one lovelace more than the two costs" donationMessage
    , control "fold-of-two-registrations-donating-one-lovelace-less" pair (2 * registrationFee - 1) "two folds give the treasury one lovelace less than the two costs" donationMessage
    , control "fold-of-two-registrations-donating-the-cost-of-one" pair registrationFee "two folds give the treasury the cost of one" donationMessage
    , control "fold-of-a-termination-donating-one-lovelace-more" termination (carrier + 1) "the fold of a termination gives the treasury one lovelace more than the request holds above the tip" donationMessage
    , control "fold-of-a-termination-donating-one-lovelace-less" termination (carrier - 1) "the fold of a termination gives the treasury one lovelace less than it owes" donationMessage
    , Example "fold-of-a-registration-without-this-registrys-configuration" (reading [snd (otherConfigurationProducer setting)] (folding setting registration registrationFee)) (Just "the only configuration record read is another registry's, so what is owed cannot be read") "reported: what the step owes the treasury cannot be checked"
    , Example "donation-on-a-step-that-owes-none" (donating 5000000 (transaction setting (honestOutputs setting) (settingMint setting) [])) (Just "the honest transaction with a treasury donation, which no step of it owes") noneMessage
    , Example "donation-on-a-return" (donating 5000000 (returned setting (applicationRequest setting) (honestOutputs setting <> [repaymentOutput (otherKeyAddress setting) refundAmount (applicationRequest setting)]))) (Just "the return of `repayment-return` with a treasury donation, which a return owes none") noneMessage
    ]
  where
    registration = [registrationAt (applicationRequest setting)]
    pair = map registrationAt (twoRequests setting)
    termination = [terminationOf setting]
    control name spends given alteration = Example name (folding setting spends given) (Just alteration)
    donationMessage = "reported: the treasury donation is not what the step owes"
    noneMessage = "reported: the treasury donation is not what the step owes, and the step owes nothing"

-- | A fold of the requests given, each with its action, which reads this registry's configuration record and gives the treasury the lovelace given.
folding :: Setting -> [(TxIn, PlutusCore.Data)] -> Integer -> ConwayTx
folding setting spends given = donating given (reading [configurationProducer setting] (repayingMany setting spends (honestOutputs setting)))

donating :: Integer -> ConwayTx -> ConwayTx
donating given = bodyTxL . treasuryDonationTxBodyL .~ Coin given

registrationAt :: TxIn -> (TxIn, PlutusCore.Data)
registrationAt request = (request, spendActionData (FoldRegistration 0))

applicationRequest :: Setting -> TxIn
applicationRequest setting = producedAt setting (settingApplication setting)

twoRequests :: Setting -> [TxIn]
twoRequests setting = [TxIn (txIdTx (twoRequestsProducer setting)) (TxIx index) | index <- [0, 1]]

terminationOf :: Setting -> (TxIn, PlutusCore.Data)
terminationOf setting = (terminationRequest setting, spendActionData (FoldTermination (settingRegistry setting) (constantBytes 32 0x22)))

terminationRequest :: Setting -> TxIn
terminationRequest setting = TxIn (txIdTx (terminationProducer setting)) (TxIx 0)

terminationProducerFile :: FilePath
terminationProducerFile = "examples/producer-termination.hex"

-- | The producer of the termination request of the examples: an output at the application script holding the minimum tip and the carrier.
terminationProducer :: Setting -> ConwayTx
terminationProducer setting =
    mkBasicTx
        ( mkBasicTxBody
            & inputsTxBodyL .~ Set.singleton (TxIn (TxId (unsafeMakeSafeHash (fromMaybe (error "32 bytes form a transaction id") (hashFromBytes (constantBytes 32 0x15))))) (TxIx 0))
            & outputsTxBodyL .~ StrictSeq.singleton (mkBasicTxOut (scriptAddress setting (settingApplication setting)) (inject (Coin (tip + carrier))))
            & feeTxBodyL .~ Coin 200000
        )

-- | A transaction that reads, by reference, the first output of each transaction given.
reading :: [ConwayTx] -> ConwayTx -> ConwayTx
reading producers tx = tx & bodyTxL . referenceInputsTxBodyL .~ Set.fromList [TxIn (txIdTx read') (TxIx 0) | read' <- producers]

-- | The return of the request at the input given, which reads this registry's configuration record.
returned :: Setting -> TxIn -> [TxOut ConwayEra] -> ConwayTx
returned setting spent = reading [configurationProducer setting] . repaying setting spent (spendActionData ReturnRegistration)

{- | The producers of the two configuration records, by the file of each: this registry's, and the one of another registry of the same deployment. A record is at the
application script, holds its registry's configuration token and nothing else but lovelace, and its datum is the parameters and the checkpoint credential.
-}
configurationProducers :: Setting -> [(FilePath, ConwayTx)]
configurationProducers setting = [("examples/producer-configuration.hex", configurationProducer setting), otherConfigurationProducer setting]

configurationProducer :: Setting -> ConwayTx
configurationProducer setting = recordProducer setting 0x12 (settingConfigurationName setting) registrationFee tip

otherConfigurationProducer :: Setting -> (FilePath, ConwayTx)
otherConfigurationProducer setting = ("examples/producer-configuration-of-another-registry.hex", recordProducer setting 0x13 (BS.map (`xor` 1) (settingConfigurationName setting)) otherRegistrationFee otherTip)

recordProducer :: Setting -> Word8 -> ByteString -> Integer -> Integer -> ConwayTx
recordProducer setting made name costOf minimumTipOf =
    mkBasicTx
        ( mkBasicTxBody
            & inputsTxBodyL .~ Set.singleton (TxIn (TxId (unsafeMakeSafeHash (fromMaybe (error "32 bytes form a transaction id") (hashFromBytes (constantBytes 32 made))))) (TxIx 0))
            & outputsTxBodyL .~ StrictSeq.singleton (mkBasicTxOut (scriptAddress setting (settingApplication setting)) (holding (Coin 3000000) (settingApplication setting) name) & datumTxOutL .~ mkInlineDatum (heldDatumData record))
            & feeTxBodyL .~ Coin 200000
        )
  where
    ScriptHash checkpointDigest = settingCheckpoint setting
    record = Configuration (ApplicationParameters costOf minimumTipOf 90000 5000) (ScriptCredential (hashToBytes checkpointDigest))

-- | Lovelace and one token of the policy.
holding :: Coin -> ScriptHash -> ByteString -> MaryValue
holding coin policy name = MaryValue coin (MultiAsset (Map.singleton (PolicyID policy) (Map.singleton (AssetName (SBS.toShort name)) 1)))

-- | The address a checkpoint of the examples committed for its refund: a key that is neither the payer's nor the convictor's.
refundKeyAddress :: Setting -> Addr
refundKeyAddress setting = case settingPayer setting of
    Addr network (KeyHashObj (KeyHash hash)) _ -> Addr network (KeyHashObj (KeyHash (fromMaybe (error "28 bytes form a key hash") (hashFromBytes (flipFirst (hashToBytes hash)))))) StakeRefNull
    other -> other
  where
    flipFirst bytes = case BS.uncons bytes of
        Just (first, rest) -> BS.cons (first `xor` 4) rest
        Nothing -> bytes

-- | A checkpoint that owes a refund when it is convicted: it holds the convicted checkpoint's lovelace, the convictor's payment and 6 ada of refund, with its token.
refundingProducer :: Setting -> ConwayTx
refundingProducer setting =
    mkBasicTx
        ( mkBasicTxBody
            & inputsTxBodyL .~ Set.singleton (TxIn (TxId (unsafeMakeSafeHash (fromMaybe (error "32 bytes form a transaction id") (hashFromBytes (constantBytes 32 0x14))))) (TxIx 0))
            & outputsTxBodyL .~ StrictSeq.singleton (mkBasicTxOut (scriptAddress setting (settingCheckpoint setting)) (holding (Coin 58000000) (stateProgram setting) checkpointTokenName) & datumTxOutL .~ mkInlineDatum (checkpointDatumToData (V2 committed)))
            & feeTxBodyL .~ Coin 200000
        )
  where
    committed = checkpointRefundingTo (BS.cons 0x60 (keyBytes (refundKeyAddress setting)))
    keyBytes = \case
        Addr _ (KeyHashObj (KeyHash hash)) _ -> hashToBytes hash
        _ -> error "the refund address is a key"

-- | The policy of the registry's own tokens, the checkpoints' among them: the state program.
stateProgram :: Setting -> ScriptHash
stateProgram setting = ScriptHash (fromMaybe (error "the state policy is 28 bytes") (hashFromBytes (registryStatePolicy (settingRegistry setting))))

checkpointTokenName :: ByteString
checkpointTokenName = constantBytes 32 0x66

-- | A conviction of the refunding checkpoint: the convictor's payment at the index the action names, the convicted output at the checkpoint script, and the outputs given.
convicting :: Setting -> [TxOut ConwayEra] -> ConwayTx
convicting setting refunds =
    repaying
        setting
        spent
        (convictSpendRedeemerData (convictorKey setting) 2)
        (honestOutputs setting <> [repaymentOutput (otherKeyAddress setting) 50000000 spent, mkBasicTxOut (scriptAddress setting (settingCheckpoint setting)) (holding (Coin 2000000) (stateProgram setting) checkpointTokenName)] <> refunds)
  where
    spent = TxIn (txIdTx (refundingProducer setting)) (TxIx 0)

{- | The sweep of an expired commitment, as the commitment program takes it (@BountySpend@, constructor 1 holding the recipient and the index of the output that pays it): the recipient is the payer and the payout
is the first output, the change the second. The commitment is spent at the commitment script the overlay names.
-}
sweptWith :: Setting -> TxOut ConwayEra -> ConwayTx
sweptWith setting payout = repaying setting (producedAt setting (settingCommitment setting)) (asPlcData (Sweep (ExpiredCommitmentSweepV1 (payerKeyBytes setting) 0))) [payout, output (settingPayer setting)]

-- | The payment key of the payer.
payerKeyBytes :: Setting -> ByteString
payerKeyBytes setting = case settingPayer setting of
    Addr _ (KeyHashObj (KeyHash hash)) _ -> hashToBytes hash
    _ -> error "the payer is at a payment key"

{- | The payment rule's violating examples for the repayment datum: the return or the conviction with one payment altered, one control for each way a payment is refused. The valid payment is in
each beside the altered one, so that what is reported is the altered one and nothing else.
-}
repaymentControls :: Setting -> [Example]
repaymentControls setting =
    [ controlWith "repayment-names-an-input-that-is-not-repaid" applicationInput (spendActionData (FoldRegistration 0)) (repaymentOutput (otherKeyAddress setting) 5000000 applicationInput) "the repayment datum names an input the transaction spends and the step does not repay (the redeemer of that input is another action)" wrongInputMessage
    , control "repayment-names-an-input-it-does-not-spend" (repaymentOutput (otherKeyAddress setting) 5000000 unspentInput) "the repayment datum names an input the transaction does not spend" wrongInputMessage
    , control "repayment-other-datum" (repaymentOutput (otherKeyAddress setting) 5000000 applicationInput & datumTxOutL .~ mkInlineDatum (PlutusCore.Constr 2 [PlutusCore.I 0])) "the datum is not the repayment datum" "reported: an output at a credential that is neither the payer's nor a script of the deployment carries a datum that is not the repayment datum"
    , control "repayment-no-datum" (mkBasicTxOut (otherKeyAddress setting) (inject (Coin 5000000))) "the payment carries no datum" strangerMessage
    , control "repayment-with-a-token" (mkBasicTxOut (otherKeyAddress setting) (MaryValue (Coin 5000000) (MultiAsset (Map.singleton (PolicyID foreignScriptHash) (Map.singleton (AssetName (SBS.toShort "token")) 1)))) & datumTxOutL .~ mkInlineDatum (repaymentDatumOf applicationInput)) "the payment carries a token" "reported: a payment carries a token or a stake reference"
    , control "repayment-with-a-stake-credential" (mkBasicTxOut (stakedAddress setting) (inject (Coin 5000000)) & datumTxOutL .~ mkInlineDatum (repaymentDatumOf applicationInput)) "the payment is at an address with a stake credential" "reported: a payment carries a token or a stake reference"
    , Example "repayment-action-at-another-script" (repaying setting foreignInput (spendActionData ReturnRegistration) (honestOutputs setting <> [repaymentOutput (otherKeyAddress setting) 9000000 foreignInput])) (Just "the redeemer of constructor 1 is on an input at another script than the application's, so it is not the return action") wrongInputMessage
    , Example "repayment-to-another-key" (convictionPaidTo (keyAddress setting)) (Just "the payment to the convictor is made to another key than the one the conviction's action names") owedMessage
    , Example "repayment-to-the-payer" (convictionPaidTo (settingPayer setting)) (Just "the payment to the convictor is made to the payer's own address, which no exemption of the payer's own outputs discharges") owedMessage
    , Example "repayment-to-the-application" (convictionPaidTo (scriptAddress setting (settingApplication setting))) (Just "the payment to the convictor is made to the application script of the deployment, which no exemption of the deployment's scripts discharges") owedMessage
    , Example "repayment-to-a-script-of-the-key" (convictionPaidTo (scriptAddress setting (ScriptHash (fromMaybe (error "28 bytes form a script hash") (hashFromBytes (convictorKey setting)))))) (Just "the payment to the convictor is made to a script credential of the same 28 bytes as the key the action names, which is not the key's address") owedMessage
    , Example "repayment-return-to-another-address" (returned setting applicationInput (honestOutputs setting <> [repaymentOutput (keyAddress setting) refundAmount applicationInput])) (Just "the return is paid to a key that is not the refund address the request names (field 3 of its datum)") refundMessage
    , Example "repayment-return-only-refund-to-the-payer" (returned setting applicationInput (honestOutputs setting <> [repaymentOutput (settingPayer setting) refundAmount applicationInput])) (Just "the only output that carries the repayment datum is at the payer's own address, the change, and none is at the refund address the request names (field 3 of its datum)") refundMissingMessage
    , stakedReturn "repayment-return-without-the-stake-credential-it-owes" (otherKeyAddress setting) "the request names a refund address with a stake credential and the return pays the same key at the address without it"
    , stakedReturn "repayment-return-with-another-stake-credential" (withStakeKey (constantBytes 28 0x44) (otherKeyAddress setting)) "the request names a refund address with a stake credential and the return pays the same key at the address with another one, whose owner takes the staking rewards"
    , Example "repayment-two-returns-the-second-unpaid" (reading [configurationProducer setting] (repayingMany setting [(firstRequest, spendActionData ReturnRegistration), (secondRequest, spendActionData ReturnRegistration)] (honestOutputs setting <> [repaymentOutput (otherKeyAddress setting) refundAmount firstRequest]))) (Just "two requests to one refund address are returned together and the only output at that address names the first request, so the second is not paid (the producer of this example is `examples/producer-application-two-requests.hex`)") refundMissingMessage
    , Example "repayment-conviction-payer-extra-field" (convictingThePayer (payerOutput (extraFieldDatum checkpointInput))) (Just "the convictor is the payer and the payment to the convictor is at the payer's own address, with the repayment datum and one more field") notRepaymentMessage
    , Example "repayment-conviction-payer-with-a-token" (convictingThePayer tokenPayment) (Just "the convictor is the payer and the payment to the convictor at the payer's own address carries a token") "reported: a payment carries a token or a stake reference"
    , Example "repayment-conviction-index-past-the-outputs" (repaying setting checkpointInput (convictSpendRedeemerData (convictorKey setting) 9) (honestOutputs setting <> [repaymentOutput (otherKeyAddress setting) 50000000 checkpointInput])) (Just "the payout index of the conviction's action names no output of the transaction") "reported: the payment to the convictor is missing"
    , Example "repayment-conviction-key-of-27-bytes" (repaying setting checkpointInput (convictSpendRedeemerData (BS.take 27 (convictorKey setting)) 2) (honestOutputs setting <> [repaymentOutput (otherKeyAddress setting) 50000000 checkpointInput])) (Just "the key of the conviction's action has 27 bytes, so no output can be at it") owedMessage
    , Example "repayment-return-short-by-one-lovelace" (returned setting applicationInput (honestOutputs setting <> [repaymentOutput (otherKeyAddress setting) (refundAmount - 1) applicationInput])) (Just "the refund is one lovelace less than the request's lovelace less the registry's minimum tip") "reported: a return does not pay its refund address exactly what it owes"
    , Example "repayment-return-with-another-registrys-configuration" (reading [snd (otherConfigurationProducer setting)] (repaying setting applicationInput (spendActionData ReturnRegistration) (honestOutputs setting <> [repaymentOutput (otherKeyAddress setting) (contributed - otherTip) applicationInput]))) (Just "the only configuration record read is another registry's, and the refund is what its tip would leave: two changes, which show why that tip is wrong") "reported: the amount of a return's refund cannot be checked"
    , Example "repayment-return-without-this-registrys-configuration" (reading [snd (otherConfigurationProducer setting)] (repaying setting applicationInput (spendActionData ReturnRegistration) (honestOutputs setting <> [repaymentOutput (otherKeyAddress setting) refundAmount applicationInput]))) (Just "of the two records of `repayment-return-beside-another-registrys-configuration` only the other registry's is read; the refund is the same") "reported: the amount of a return's refund cannot be checked"
    , Example "repayment-conviction-checkpoint-refund-to-another-key" (convicting setting [repaymentOutput (keyAddress setting) 6000000 refundingInput]) (Just "the checkpoint refund is paid to another address than the one the checkpoint committed") "reported: the checkpoint refund of a conviction is not at the refund address the checkpoint committed"
    , Example "repayment-conviction-without-the-checkpoint-refund" (convicting setting []) (Just "a refund is owed and no output pays it at the address the checkpoint committed") "reported: the checkpoint refund of a conviction is missing"
    , Example "sweep-to-a-stranger" (sweptWith setting (output (keyAddress setting))) (Just "synthetic, as the sweep of the payer: the payout of the sweep is a bare output at a key that is not the recipient's") strangerMessage
    ]
  where
    wrongInputMessage = "reported: an output pays a repayment datum that names an input the step does not repay"
    owedMessage = "reported: the payment to the convictor is not at the convictor's key"
    refundMessage = "reported: an output pays a return to an address the request does not name"
    refundMissingMessage = "reported: a return is not paid at the refund address its request names"
    notRepaymentMessage = "reported: the payment to the convictor is not the repayment its conviction owes"
    convictingThePayer payout = repaying setting checkpointInput (convictSpendRedeemerData (payerKeyBytes setting) 2) (honestOutputs setting <> [payout])
    payerOutput datum = mkBasicTxOut (settingPayer setting) (inject (Coin 50000000)) & datumTxOutL .~ mkInlineDatum datum
    tokenPayment = payerOutput (repaymentDatumOf checkpointInput) & valueTxOutL .~ MaryValue (Coin 50000000) (MultiAsset (Map.singleton (PolicyID foreignScriptHash) (Map.singleton (AssetName (SBS.toShort "token")) 1)))
    extraFieldDatum spent = case repaymentDatumOf spent of
        PlutusCore.Constr 3 fields -> PlutusCore.Constr 3 (fields <> [PlutusCore.I 0])
        other -> error ("the repayment datum is a constructor 3: " <> show other)
    convictionPaidTo address = repaying setting checkpointInput (convictSpendRedeemerData (convictorKey setting) 2) (honestOutputs setting <> [repaymentOutput address 50000000 checkpointInput])
    applicationInput = producedAt setting (settingApplication setting)
    checkpointInput = producedAt setting (settingCheckpoint setting)
    foreignInput = producedAt setting foreignScriptHash
    refundingInput = TxIn (txIdTx (refundingProducer setting)) (TxIx 0)
    stakedRefundInput = TxIn (txIdTx (stakedRefundProducer setting)) (TxIx 0)
    stakedReturn name paidAt alteration = Example name (returned setting stakedRefundInput (honestOutputs setting <> [repaymentOutput paidAt refundAmount stakedRefundInput])) (Just alteration) refundMessage
    firstRequest = TxIn (txIdTx (twoRequestsProducer setting)) (TxIx 0)
    secondRequest = TxIn (txIdTx (twoRequestsProducer setting)) (TxIx 1)
    control name = controlWith name applicationInput (spendActionData ReturnRegistration)
    controlWith name spent action altered alteration =
        Example name (configurationOfAReturn (repaying setting spent action (honestOutputs setting <> [repaymentOutput (otherKeyAddress setting) refundAmount spent, altered]))) (Just alteration)
      where
        configurationOfAReturn = if action == spendActionData ReturnRegistration then reading [configurationProducer setting] else id

-- | The key a conviction pays: the key of the second address.
convictorKey :: Setting -> ByteString
convictorKey setting = case otherKeyAddress setting of
    Addr _ (KeyHashObj (KeyHash hash)) _ -> hashToBytes hash
    _ -> error "the other address is a key"

-- | A transaction that pays the output a repaying example spends, at the script given: a made-up input of its own, so that each script has its own transaction.
producerAt :: Setting -> ScriptHash -> ConwayTx
producerAt setting script = producerWith setting script (heldDatum setting script)

{- | The producer of the return whose request names the payer's own address as its refund address: the producer of the application script, with that request.
Its transaction is another than the one of 'producerAt' because its output holds another datum.
-}
payerRefundProducer :: Setting -> ConwayTx
payerRefundProducer setting =
    producerWith setting (settingApplication setting) (Just (heldDatumData (Registration (requestOf setting){requestRefundAddress = unstakedAddress (KeyCredential (payerKeyBytes setting))})))

-- | The producer of the return whose request names a refund address with a stake credential: the key of 'otherKeyAddress' with the stake key 'refundStakeKey'.
stakedRefundProducer :: Setting -> ConwayTx
stakedRefundProducer setting =
    producerWith setting (settingApplication setting) (Just (heldDatumData (Registration (requestOf setting){requestRefundAddress = PlutusAddress (KeyCredential (convictorKey setting)) (Just (KeyCredential refundStakeKey))})))

-- | The stake key of the refund address of 'stakedRefundProducer'.
refundStakeKey :: ByteString
refundStakeKey = constantBytes 28 0x33

-- | An address with the stake key given in place of its stake part.
withStakeKey :: ByteString -> Addr -> Addr
withStakeKey stakeKey address = case address of
    Addr network payment _ -> Addr network payment (StakeRefBase (KeyHashObj (KeyHash (fromMaybe (error "28 bytes form a key hash") (hashFromBytes stakeKey)))))
    other -> other

-- | The producer of two requests to one refund address: the producer of the application script with the request at two outputs, which the return of both spends together.
twoRequestsProducer :: Setting -> ConwayTx
twoRequestsProducer setting = producerOutputs setting (settingApplication setting) 2 (heldDatum setting (settingApplication setting))

-- | A transaction that pays one output at the script given, holding the datum given (none for a bare output).
producerWith :: Setting -> ScriptHash -> Maybe PlutusCore.Data -> ConwayTx
producerWith setting script = producerOutputs setting script 1

-- | A transaction that pays the given number of outputs at the script given, each holding the datum given (none for a bare output).
producerOutputs :: Setting -> ScriptHash -> Int -> Maybe PlutusCore.Data -> ConwayTx
producerOutputs setting script@(ScriptHash scriptDigest) count heldDatumOf =
    mkBasicTx
        ( mkBasicTxBody
            & inputsTxBodyL .~ Set.singleton (TxIn (TxId (unsafeMakeSafeHash (fromMaybe (error "32 bytes form a transaction id") (hashFromBytes (hashToBytes scriptDigest <> BS.replicate 4 0x33))))) (TxIx 0))
            & outputsTxBodyL .~ StrictSeq.fromList (replicate count (maybe id (\datum -> datumTxOutL .~ mkInlineDatum datum) heldDatumOf (mkBasicTxOut (scriptAddress setting script) (inject (Coin 50000000)))))
            & feeTxBodyL .~ Coin 200000
        )

{- | The datum of the output of 'producerAt': the booked request at the application script and the live checkpoint at the checkpoint script, as the validators of the deployment hold them, and none
at another script. The refund address of the request is the key of 'otherKeyAddress', where the return of 'repaymentSteps' pays; the other fields are fixed values. The checkpoint refunds to the
payer's own key: its refund address is the ledger bytes of the address (the header byte of an enterprise address of a key, then the hash).
-}
heldDatum :: Setting -> ScriptHash -> Maybe PlutusCore.Data
heldDatum setting script
    | script == settingApplication setting = Just (heldDatumData (Registration (requestOf setting)))
    | script == settingCheckpoint setting = Just (checkpointDatumToData (V2 (checkpointRefundingTo (BS.cons 0x60 (payerKeyBytes setting)))))
    | otherwise = Nothing

requestOf :: Setting -> RegistrationData
requestOf setting =
    RegistrationData
        { requestRegistry = settingRegistry setting
        , requestKey = constantBytes 32 0x22
        , requestController = constantBytes 28 0x44
        , requestRefundAddress = unstakedAddress (KeyCredential (convictorKey setting))
        , requestHoldingAddress = unstakedAddress (ScriptCredential (constantBytes 28 0x55))
        , requestInitialDatum = PlutusCore.Constr 0 []
        , requestDeposit = 5000000
        , requestBookedAt = 0
        , requestProcessDeadline = 1000
        , requestReclaimEnd = 2000
        }

-- | A live checkpoint whose refund is owed to the address bytes given.
checkpointRefundingTo :: ByteString -> CheckpointDatumV2
checkpointRefundingTo refundTo =
    CheckpointLive
        { lvAid = constantBytes 32 0x66
        , lvSn = 0
        , lvEpoch = 0
        , lvPoisoned = False
        , lvFrozen = False
        , lvBornAt = 0
        , lvRefundTo = refundTo
        , lvToppedUp = False
        , lvKeys = KeyMaterial{kmCurKeys = [constantBytes 32 0x77], kmCurThreshold = Unweighted 1, kmNextKeys = [constantBytes 32 0x88], kmNextThreshold = Unweighted 1, kmWitnesses = [], kmToad = 0}
        }

-- | The output of 'producerAt' the script given.
producedAt :: Setting -> ScriptHash -> TxIn
producedAt setting script = TxIn (txIdTx (producerAt setting script)) (TxIx 0)

-- | A transaction that spends the output given with the spend redeemer given, the action of the step, and pays the outputs.
repaying :: Setting -> TxIn -> PlutusCore.Data -> [TxOut ConwayEra] -> ConwayTx
repaying setting spent action = repayingMany setting [(spent, action)]

-- | A transaction that spends the outputs given, each with the spend redeemer given (at the position of its input in the ledger order of the inputs), and pays the outputs.
repayingMany :: Setting -> [(TxIn, PlutusCore.Data)] -> [TxOut ConwayEra] -> ConwayTx
repayingMany setting spends outputs =
    mkBasicTx
        ( mkBasicTxBody
            & inputsTxBodyL .~ inputs
            & outputsTxBodyL .~ StrictSeq.fromList outputs
            & feeTxBodyL .~ Coin 200000
            & mintTxBodyL .~ settingMint setting
        )
        & witsTxL . rdmrsTxWitsL .~ redeemerMap Map.empty [(ConwaySpending (AsIx (fromIntegral (Set.findIndex spent inputs))), action, scriptExUnits) | (spent, action) <- spends]
  where
    inputs = Set.fromList (map fst spends)

-- | The stranger's address with a stake credential: the key of the stranger as the stake credential too.
stakedAddress :: Setting -> Addr
stakedAddress = withStakeKey (constantBytes 28 0x33) . keyAddress

{- | The payment rule's violating examples for an output at a policy the deployment published: the policy runs, but no output of the deployment is paid to it. With a burn
chosen, the example is the honest burn with one output at that policy added, a burn whose change is partly diverted; without one, it is the honest transaction with
the one output added.
-}
publishedPolicyExamples :: Setting -> Maybe ByteString -> [Example]
publishedPolicyExamples setting burn = case settingPublishedPolicy setting of
    Nothing -> []
    Just hash ->
        Example
            "output-at-a-published-policy"
            (transaction setting (honestOutputs setting <> [output (scriptAddress setting hash)]) (settingMint setting) [])
            (Just "an output at the script address of a policy the deployment published")
            strangerMessage
            : [ Example
                    "burn-with-change-at-a-published-policy"
                    (transaction setting [output (settingPayer setting), output (scriptAddress setting hash)] (burnOf setting name) [])
                    (Just "a correct burn with an output at the script address of a policy the deployment published")
                    strangerMessage
              | Just name <- [burn]
              ]

{- | The rule on carried scripts' satisfying example: the honest outputs, with the attestation policy of the deployment carried in the witness set and
attached to the application's output as a reference script.
-}
honestCarried :: Setting -> Example
honestCarried setting =
    Example
        "honest"
        (carrying setting [])
        Nothing
        "the only scripts carried are the scripts of the deployment (the attestation policy and the others it published), in the witness set and as reference scripts"

-- | The honest outputs, carrying the policy, with the scripts and reference scripts of the alteration added.
carrying :: Setting -> [(Script ConwayEra, Bool)] -> ConwayTx
carrying setting added =
    transaction
        setting
        ( [output (settingPayer setting), attachedTo (requestOutput setting) (take 1 carried)]
            <> [attached script (output (settingPayer setting)) | script <- drop 1 carried]
            <> [attached script (output (settingPayer setting)) | (script, True) <- added]
        )
        (settingMint setting)
        (carried <> [script | (script, False) <- added])
  where
    carried = settingCarried setting
    attached script out = out & referenceScriptTxOutL .~ SJust script
    attachedTo = foldr attached

foreignScriptExamples :: Setting -> [Example]
foreignScriptExamples setting =
    [ Example
        "foreign-script-in-the-witness-set"
        (carrying setting [(foreignScript, False)])
        (Just "a script that is not one of the deployment, in the witness set")
        "reported: a script in the witness set is not one of the deployment"
    , Example
        "foreign-reference-script"
        (carrying setting [(foreignScript, True)])
        (Just "a script that is not one of the deployment, attached to an output as a reference script")
        "reported: a reference script on an output is not one of the deployment"
    ]

{- | The satisfying examples of the rule on the scripts that run: the return of a request, which spends at the application, and the sweep of a commitment, which spends at the commitment script. Neither
carries a script: a script that runs is found on an output the transaction spends or reads.
-}
scriptsSteps :: Setting -> [Example]
scriptsSteps setting =
    [ Example "return-of-a-request" (returned setting requested (honestOutputs setting <> [repaymentOutput (otherKeyAddress setting) refundAmount requested])) Nothing "the return spends an output guarded by the application script of the deployment"
    , Example "sweep-of-a-commitment" (sweptWith setting (mkBasicTxOut (settingPayer setting) (inject (Coin 3000000)))) Nothing "synthetic: the sweep spends an output guarded by the commitment script, which the overlay names"
    ]
  where
    requested = applicationRequest setting

{- | The violating examples of the rule on the scripts that run. None carries a script, so the rule on carried scripts passes each: in a transaction of the chain the script comes by reference, from an
output the transaction spends or reads.
-}
scriptsControls :: Setting -> [Example]
scriptsControls setting =
    [ Example "burn-under-a-foreign-policy" (transaction setting (honestOutputs setting) (settingMint setting <> MultiAsset (Map.singleton (PolicyID foreignScriptHash) (Map.singleton (AssetName (SBS.toShort "token")) (-10)))) []) (Just "ten tokens are burnt under a policy that is not one of the deployment's, and the script is not carried") "reported: the transaction mints or burns a token under a policy that is not one of the deployment's"
    , spendingAt "output-spent-at-a-foreign-script" foreignScriptHash "an output guarded by a script that is not one of the deployment's is spent, and the script is not carried"
    , spendingAt "output-spent-at-a-policy-of-the-deployment" (settingPolicy setting) "an output is spent at the script address of a policy of the deployment, which guards no output"
    ]
  where
    spendingAt name script alteration = Example name (repaying setting (producedAt setting script) (PlutusCore.I 0) (honestOutputs setting)) (Just alteration) "reported: the transaction spends an output guarded by a script that is not one of the deployment's"

-- | The transaction that placed the registry's state the examples of the state spend: 3 ada and the registry's own token at the state program.
stateProducer :: Setting -> ConwayTx
stateProducer setting =
    mkBasicTx
        ( mkBasicTxBody
            & inputsTxBodyL .~ Set.singleton madeUpInput
            & outputsTxBodyL .~ StrictSeq.singleton (stateOutput setting 3000000)
            & feeTxBodyL .~ Coin 200000
        )

stateProducerFile :: FilePath
stateProducerFile = "examples/producer-state.hex"

-- | The registry's state holding the lovelace given: at the state program, with the registry's own token.
stateOutput :: Setting -> Integer -> TxOut ConwayEra
stateOutput setting lovelace = mkBasicTxOut (scriptAddress setting (stateProgram setting)) (holding (Coin lovelace) (stateProgram setting) (registryName (settingRegistry setting)))

-- | A transaction that spends the registry's state and places the next one, holding the lovelace given.
followingState :: Setting -> Integer -> ConwayTx
followingState setting lovelace = repaying setting (TxIn (txIdTx (stateProducer setting)) (TxIx 0)) (PlutusCore.I 0) [output (settingPayer setting), stateOutput setting lovelace]

{- | The satisfying examples of the rule on the registry's tokens: the request a booking places at the application, with its token, the checkpoint a conviction keeps at the checkpoint script, with
the checkpoint's, and the registry's state, which keeps its ada.
-}
tokensSteps :: Setting -> [Example]
tokensSteps setting =
    [ Example "request-with-its-token" (honestTransaction setting) Nothing "the output at the application holds a token of the application"
    , Example "conviction-keeping-the-checkpoint-with-its-token" (convictionWithdrawing setting [(observer, Coin 0) | observer <- observerAccounts setting]) Nothing "synthetic: the output at the checkpoint script holds the checkpoint's token, of the state program"
    , Example "state-keeping-its-ada" (followingState setting 3000000) Nothing "synthetic: the registry's state holds the 3 ada of the one it follows"
    ]

{- | The violating examples of the rule on the registry's tokens: the honest transaction with one more output at a script of the registry, or with one more token in the request, and the registry's state
with another amount of ada.
-}
tokensControls :: Setting -> [Example]
tokensControls setting =
    [ placing "ada-alone-at-the-application" [output (scriptAddress setting (settingApplication setting))] "an output at the application with ada and no token is added" noToken
    , placing "ada-alone-at-the-checkpoint" [output (scriptAddress setting (settingCheckpoint setting))] "an output at the checkpoint script with ada and no token is added" noToken
    , placing "another-token-at-the-application" [mkBasicTxOut (scriptAddress setting (settingApplication setting)) (holding (Coin 2000000) foreignScriptHash "token")] "an output at the application with a token that is not of the registry is added" "reported twice: the output holds no token of the registry, and it holds another one"
    , Example "another-token-beside-the-requests-own" (transaction setting [output (settingPayer setting), requestOutput setting & valueTxOutL %~ (<> holding (Coin 0) foreignScriptHash "token")] (settingMint setting) []) (Just "the request holds a token that is not of the registry beside its own") "reported: the output holds a token that is not of the registry"
    , Example "state-with-one-lovelace-more" (followingState setting 3000001) (Just "the registry's state holds one lovelace more than the one it follows") changed
    , Example "state-with-one-lovelace-less" (followingState setting 2999999) (Just "the registry's state holds one lovelace less than the one it follows") changed
    ]
  where
    placing name added alteration = Example name (transaction setting (honestOutputs setting <> added) (settingMint setting) []) (Just alteration)
    noToken = "reported: the output holds no token of the registry"
    changed = "reported: the registry's state does not hold the ada it held before"

-- | The satisfying examples of the rule on the refund address of a booking: one request, two in one transaction, each refunding the payer's own address, and the output of a termination, which has no datum.
bookingSteps :: Setting -> [Example]
bookingSteps setting =
    [ Example "booking-that-refunds-the-payer" (honestTransaction setting) Nothing "the refund address in the datum of the request is the payer's own address"
    , Example "two-bookings-that-refund-the-payer" (booking setting [requestOutput setting, requestOutput setting]) Nothing "each of the two requests names the payer's own address"
    , Example "booking-of-a-termination" (booking setting [requestHolding setting]) Nothing "the output a termination's booking places at the application has no datum and names no refund address"
    ]

{- | The violating examples of the rule on the refund address of a booking: the honest booking with another refund address in the datum of its request, at another key, at a script of the payer's bytes,
with a stranger's staking key; the same in the second of two requests; and a request that carries only the hash of its datum.
-}
bookingControls :: Setting -> [Example]
bookingControls setting =
    [ refunding "booking-that-refunds-another-key" (unstakedAddress (KeyCredential (convictorKey setting))) "the request names a payment key that is not the payer's" notYours
    , refunding "booking-that-refunds-a-script" (unstakedAddress (ScriptCredential (payerKeyBytes setting))) "the request names a script with the bytes of the payer's key" notYours
    , refunding "booking-that-refunds-the-payers-key-with-another-staking-key" (PlutusAddress (KeyCredential (payerKeyBytes setting)) (Just (KeyCredential refundStakeKey))) "the request names the payer's payment key with a staking key that the payer's address does not have" notYours
    , Example "two-bookings-the-second-refunds-another-key" (booking setting [requestOutput setting, requestRefunding setting (unstakedAddress (KeyCredential (convictorKey setting)))]) (Just "the second of two requests names a payment key that is not the payer's") "reported once, for the second request: it refunds an address that is not the payer's"
    , Example "booking-whose-request-is-only-a-hash" (booking setting [requestHolding setting & datumTxOutL .~ DatumHash hashed]) (Just "the output of the request carries the hash of its datum and not the datum") "reported: the datum of an output at the application is not given, so its refund address cannot be checked"
    ]
  where
    refunding name refund alteration = Example name (booking setting [requestRefunding setting refund]) (Just alteration)
    hashed = unsafeMakeSafeHash (fromMaybe (error "32 bytes form a datum hash") (hashFromBytes (constantBytes 32 0x44)))
    notYours = "reported: the booking refunds an address that is not the payer's"

-- | The honest transaction with the given outputs in place of its request.
booking :: Setting -> [TxOut ConwayEra] -> ConwayTx
booking setting requests = transaction setting (output (settingPayer setting) : requests) (settingMint setting) []

{- | The satisfying examples of the rule on what lies outside the outputs: a step with collateral that comes back to the payer, the same step with collateral and no return, and the conviction,
the one step that withdraws: 0 lovelace from the account of each of its two observers.
-}
outsideSteps :: Setting -> [Example]
outsideSteps setting =
    [ Example "honest" (withCollateral setting (settingPayer setting) (honestTransaction setting)) Nothing "the payer puts up the collateral and what comes back of it comes back to the payer's own address; there is no certificate, proposal, vote or withdrawal"
    , Example "collateral-with-no-return" (collateralOnly setting (honestTransaction setting)) Nothing "the payer puts up the collateral and nothing comes back of it: the rule passes it, and if a script fails the chain keeps the whole collateral"
    , Example "conviction-with-its-two-empty-withdrawals" (convictionWithdrawing setting [(observer, Coin 0) | observer <- observerAccounts setting]) Nothing "synthetic: the conviction of a checkpoint withdraws 0 lovelace from the account of each of its two observers, which is how its validator makes them run"
    ]

{- | The violating examples of the rule on what lies outside the outputs. Each is one of the transactions of 'outsideSteps' with one thing added or changed. The controls of the list of what a
step needs are the last four of the withdrawals: the conviction's own two in another step, one lovelace more, a third account, and a key's account.
-}
outsideControls :: Setting -> [Example]
outsideControls setting =
    [ control "staking-certificate" (honest & bodyTxL . certsTxBodyL .~ StrictSeq.singleton (RegDepositTxCert strangerStake (Coin 2000000))) "the registration of a staking key that is not the payer's, with its deposit, is added" "reported: the deposit is paid from the payer's money and whoever holds that key collects it"
    , control "governance-proposal" (honest & bodyTxL . proposalProceduresTxBodyL .~ fromList [proposal]) "a proposal whose deposit returns to an account that is not the payer's is added" "reported: the deposit is paid from the payer's money and is paid back to that account"
    , control "governance-vote" (honest & bodyTxL . votingProceduresTxBodyL .~ vote) "a vote is added" "reported: no step of ckeri votes"
    , control "withdrawal-from-a-key-account" (withdrawingFrom setting [(AccountId strangerStake, Coin 3000000)] honest) "a withdrawal of a reward from a key's account is added" "reported: no step but the conviction withdraws, and the conviction withdraws nothing from such an account"
    , control "the-withdrawals-of-a-conviction-in-another-step" (withdrawingFrom setting empties honest) "the two empty withdrawals of a conviction are added to a transaction that is not one" "reported: only the conviction needs them"
    , control "conviction-withdrawing-one-lovelace" (convictionWithdrawing setting (drop 1 empties <> [(account, Coin 1) | (account, _) <- take 1 empties])) "one of the two withdrawals of the conviction is of 1 lovelace" "reported: the two withdrawals a conviction needs are of 0 lovelace"
    , control "conviction-with-a-third-withdrawal" (convictionWithdrawing setting (empties <> [(AccountId (ScriptHashObj foreignScriptHash), Coin 0)])) "an empty withdrawal at a third script is added to the conviction" "reported: the account is not one of the two observers"
    , control "collateral-return-to-another-key" (withCollateral setting (keyAddress setting) plain) "what comes back of the payer's collateral comes back to another key" "reported: if a script fails, somebody else keeps that money"
    , control "collateral-return-with-another-stake-credential" (withCollateral setting (stakedPayer strangerStake) plain) "what comes back of the collateral comes back to the payer's key with a stake credential that is not the payer's" "reported: the whole address must be the one that paid"
    , control "collateral-return-that-nobody-paid" (honest & bodyTxL . collateralInputsTxBodyL .~ Set.empty) "the collateral is taken off and its return to the payer stays" "reported: nobody paid it, so it cannot come back to whoever paid"
    ]
  where
    control name transacted alteration = Example name transacted (Just alteration)
    plain = honestTransaction setting
    honest = withCollateral setting (settingPayer setting) plain
    empties = [(observer, Coin 0) | observer <- observerAccounts setting]
    strangerStake = KeyHashObj (KeyHash (fromMaybe (error "28 bytes form a key hash") (hashFromBytes (constantBytes 28 0x33))))
    stakedPayer stake = case settingPayer setting of
        Addr network payment _ -> Addr network payment (StakeRefBase stake)
        other -> other
    anchor = Anchor (fromMaybe (error "a web address") (textToUrl 64 "https://example.invalid")) (unsafeMakeSafeHash (fromMaybe (error "32 bytes form a hash") (hashFromBytes (constantBytes 32 0x44))))
    proposal = ProposalProcedure{pProcDeposit = Coin 100000000000, pProcReturnAddr = AccountAddress (settingNetwork setting) (AccountId strangerStake), pProcGovAction = InfoAction, pProcAnchor = anchor}
    vote = VotingProcedures (Map.singleton (DRepVoter (KeyHashObj (KeyHash (fromMaybe (error "28 bytes form a key hash") (hashFromBytes (constantBytes 28 0x33)))))) (Map.singleton (GovActionId (txIdTx (producer setting)) (GovActionIx 0)) (VotingProcedure VoteYes SNothing)))

{- | The examples of the two warnings that report nothing: the honest step, and the two amounts themselves, 10 ada of fee and 15 ada of collateral at risk, above which the signer is
warned.
-}
thriftySteps :: Setting -> [Example]
thriftySteps setting =
    [ Example "honest" honest Nothing "the fee is 0.2 ada, and 5 of the 50 ada of collateral are lost if a script fails"
    , Example "fee-of-ten-ada" (honest & bodyTxL . feeTxBodyL .~ Coin 10000000) Nothing "the fee is 10 ada, the amount above which the signer is warned"
    , Example "fifteen-ada-of-collateral-at-risk" (withCollateralLosing (Coin 15000000) setting (settingPayer setting) (honestTransaction setting)) Nothing "15 ada of the collateral are lost if a script fails, the amount above which the signer is warned"
    ]
  where
    honest = withCollateral setting (settingPayer setting) (honestTransaction setting)

{- | The examples of the two warnings that are reported. The manifest lists them with the violating ones, which is where an example that a rule reports belongs; the wallet shows a warning and
signs all the same.
-}
wastefulSteps :: Setting -> [Example]
wastefulSteps setting =
    [ warned "fee-above-ten-ada" (withCollateral setting payer plain & bodyTxL . feeTxBodyL .~ Coin 10000001) "the fee is one lovelace more than 10 ada" "warned: the network keeps the fee"
    , warned "collateral-at-risk-above-fifteen-ada" (withCollateralLosing (Coin 15000001) setting payer plain) "one lovelace more than 15 ada of the collateral is lost if a script fails" "warned: the network keeps it"
    , warned "collateral-with-no-return" (collateralOnly setting plain) "nothing comes back of the 50 ada of collateral, and the transaction declares no total" "warned: the network keeps all of it if a script fails"
    , warned "collateral-with-a-return-and-no-total" (withCollateralLosing (Coin 40000000) setting payer plain & bodyTxL . totalCollateralTxBodyL .~ SNothing) "10 of the 50 ada of collateral come back, and the transaction declares no total" "warned: the 40 ada are counted from the output the collateral spends"
    ]
  where
    warned name transacted alteration = Example name transacted (Just alteration)
    payer = settingPayer setting
    plain = honestTransaction setting

-- | The payment rule's satisfying transaction, to which the examples of the rule on what lies outside the outputs add.
honestTransaction :: Setting -> ConwayTx
honestTransaction setting = transaction setting (honestOutputs setting) (settingMint setting) []

-- | The reward accounts of the two observers.
observerAccounts :: Setting -> [AccountId]
observerAccounts setting = map (AccountId . ScriptHashObj) (settingObservers setting)

-- | The transaction with the output that pays the payer as its collateral, and nothing that comes back of it.
collateralOnly :: Setting -> ConwayTx -> ConwayTx
collateralOnly setting tx = tx & bodyTxL . collateralInputsTxBodyL .~ Set.singleton (producedInput setting)

-- | The transaction with that collateral, of which all but 5 ada comes back to the address given.
withCollateral :: Setting -> Addr -> ConwayTx -> ConwayTx
withCollateral = withCollateralLosing (Coin 5000000)

-- | The transaction with that collateral, of which all but the amount given comes back to the address given.
withCollateralLosing :: Coin -> Setting -> Addr -> ConwayTx -> ConwayTx
withCollateralLosing (Coin lost) setting address tx =
    collateralOnly setting tx
        & bodyTxL . collateralReturnTxBodyL .~ SJust (mkBasicTxOut address (inject (Coin (50000000 - lost))))
        & bodyTxL . totalCollateralTxBodyL .~ SJust (Coin lost)

-- | The transaction with the withdrawals given and no others.
withdrawingFrom :: Setting -> [(AccountId, Coin)] -> ConwayTx -> ConwayTx
withdrawingFrom setting rewards tx = tx & bodyTxL . withdrawalsTxBodyL .~ Withdrawals (Map.fromList [(AccountAddress (settingNetwork setting) account, amount) | (account, amount) <- rewards])

-- | The conviction that refunds the checkpoint, with collateral that comes back to the payer and the withdrawals given.
convictionWithdrawing :: Setting -> [(AccountId, Coin)] -> ConwayTx
convictionWithdrawing setting rewards =
    withdrawingFrom setting rewards (withCollateral setting (settingPayer setting) (convicting setting [repaymentOutput (refundKeyAddress setting) 6000000 (TxIn (txIdTx (refundingProducer setting)) (TxIx 0))]))

-- | The burn rule's satisfying example: the chosen attestation burnt, one of it, and nothing else.
burnOfChosen :: Setting -> ByteString -> Example
burnOfChosen setting name =
    Example "honest" (transaction setting [output (settingPayer setting)] (burnOf setting name) []) Nothing "the chosen attestation is burnt with quantity -1 and no other asset is burnt"

-- | The burn rule's violating example: the same burn of another asset of the policy.
burnOfAnother :: Setting -> ByteString -> Example
burnOfAnother setting name =
    Example
        "burn-of-another-asset"
        (transaction setting [output (settingPayer setting)] (burnOf setting (another name)) [])
        (Just "an attestation other than the chosen one is burnt")
        "reported: the chosen attestation is not burnt with quantity -1, and an asset other than the chosen attestation is burnt"
  where
    another bytes = case BS.uncons bytes of
        Nothing -> BS.singleton 0x01
        Just (first, rest) -> BS.cons (first `xor` 0x01) rest

burnOf :: Setting -> ByteString -> MultiAsset
burnOf setting name = MultiAsset (Map.singleton (PolicyID (settingPolicy setting)) (Map.singleton (AssetName (SBS.toShort name)) (-1)))

-- | The manifest: the format's keys, in the order its documentation gives them.
manifest :: Setting -> [Entry] -> Text
manifest setting entries =
    T.unlines $
        [ "{"
        , "  \"format\": 1,"
        , "  \"name\": \"ckeri-signer-rules\","
        , "  \"version\": \"1\","
        , "  \"vocabulary\": {"
        , "    \"iri\": \"https://lambdasistemi.github.io/cardano-ledger-rdf/vocab/cardano/transactions\","
        , "    \"version\": \"0.1.0-phaseA\""
        , "  },"
        , "  \"evidence\": [\"overlay\"],"
        , "  \"overlay\": \"overlay/ckeri.overlay.ttl\","
        , "  \"rules\": ["
        ]
            <> joinWith "," (map rule entries)
            <> ["  ]", "}"]
  where
    rule entry =
        [ "    {"
        , "      \"file\": \"rules/" <> T.pack (entryName entry) <> "\","
        , "      \"examples\": {"
        , "        \"violating\": " <> list entry (entryViolating entry) <> ","
        , "        \"satisfying\": " <> list entry (entrySatisfying entry)
        , "      }"
        , "    }"
        ]
    list entry examples = "[" <> T.intercalate ", " ["{\"transaction\": \"" <> T.pack (exampleDirectory entry </> exampleName example <> ".hex") <> "\", \"producers\": [" <> T.intercalate ", " ["\"" <> T.pack producerFile <> "\"" | producerFile <- producersOf example] <> "]}" | example <- examples] <> "]"
    -- the producer of what the example spends, of each configuration record it reads by reference, and of the collateral it puts up
    producersOf example =
        nub $
            producerOf example
                : [file | (file, tx) <- configurationProducers setting, Set.member (TxIn (txIdTx tx) (TxIx 0)) (exampleTransaction example ^. bodyTxL . referenceInputsTxBodyL)]
                    <> ["examples/producer.hex" | Set.member (producedInput setting) (exampleTransaction example ^. bodyTxL . collateralInputsTxBodyL)]
                    <> [terminationProducerFile | Set.member (terminationRequest setting) (exampleTransaction example ^. bodyTxL . inputsTxBodyL)]

-- | Lines of several items, the separator after every item but the last.
joinWith :: Text -> [[Text]] -> [Text]
joinWith separator items = concat (zipWith terminate [1 :: Int ..] items)
  where
    terminate i item
        | i == length items = item
        | otherwise = init item <> [last item <> separator]

-- | The note beside the examples: how each was made and the one alteration of each violating one.
exampleNotes :: [Entry] -> Text
exampleNotes entries =
    T.unlines $
        [ "# Examples"
        , ""
        , "Every transaction here is unsigned and spends the one output of `examples/producer.hex`, a transaction that pays the payer and spends a made-up input. The examples that repay an input (the names that begin with `repayment`) spend instead an output of a transaction that pays the script their action belongs to (`examples/producer-application.hex`, `examples/producer-application-payer-refund.hex` (the same, for a request whose refund address is the payer's), `examples/producer-application-staked-refund.hex` (the same, for a request whose refund address has a stake credential), `examples/producer-application-two-requests.hex` (the same, with the request at two outputs, both of which the examples of two returns to one refund address spend, each with a spend redeemer of its own), `examples/producer-checkpoint.hex`, or `examples/producer-foreign.hex`, a script the deployment does not name), with the spend redeemer of the repaying action; that output holds the datum the script holds in a deployment (a booked request at the application script, whose refund address the return of the step pays, a live checkpoint at the checkpoint script); the sweeps of an expired commitment (the names that begin with `sweep`) spend one at the commitment script of the deployment (`examples/producer-commitment.hex`), with the commitment program's sweep redeemer; the examples of the rule on the scripts that run spend one at the script each is about. The claim and the settlements (the names that begin with `claim` or `settlement`) are synthetic: the claim spends the live checkpoint of `examples/producer-checkpoint-refunding.hex`, and each settlement a claimed one, of `examples/producer-checkpoint-claimed.hex` for the payer as claimant and of `examples/producer-checkpoint-claimed-by-another.hex` for another key. The examples of the registry's state (the names that begin with `state`) are synthetic: each spends the state of `examples/producer-state.hex` and places the next one, with no datum. `repayment-conviction` and the two `sweep` examples are synthetic: built by the command for this package from the action of the step, not captured from a run, because the conviction and the sweep as the end-to-end harness builds them are reported on purpose (the co-signer's deposit refund of the conviction, the harness funding wallet's change of the sweep). The refund of a return is read from the datum of the request the return spends, which the producer of an example carries, and its amount from the minimum tip in the configuration record the return reads by reference (`examples/producer-configuration.hex`; `examples/producer-configuration-of-another-registry.hex` is the record of a second registry); the manifest names those producers too. The folds (the names that begin with `fold`) are synthetic too: each spends booked requests at the application script with a fold action, or the termination request of `examples/producer-termination.hex`, reads the configuration record, and gives the treasury an amount; what a fold owes is the registration cost of that record for each registration and, for a termination, the request's lovelace less the minimum tip. The checkpoint refund of a conviction is read from the datum of the spent checkpoint (`Live.refund_to`, the ledger bytes of an address), which `examples/producer-checkpoint-refunding.hex` carries for a checkpoint that owes one."
        , "`ckeri registry rules-package` builds them from the overlay of this package: the deployment's scripts and the chosen attestation, and a payer of their own: the test key of the end-to-end journeys,"
        , "which `payer.local-overlay.ttl` names in the layout `cwt local-overlay` writes. The overlay of the package names no payer. A check joins `payer.local-overlay.ttl`"
        , "to the overlay of the package, as `cwt sign --local-overlay` joins a signer's own, before it judges an example."
        , "A satisfying example holds the shape its rule accepts; a violating example breaks it by the alteration named below. The examples of the amount of a return and of the checkpoint refund of a conviction come in pairs that differ in that one thing: `repayment-return` and `repayment-return-short-by-one-lovelace`; `repayment-return-beside-another-registrys-configuration` and `repayment-return-without-this-registrys-configuration`; `repayment-conviction-with-the-checkpoint-refund` and each of `repayment-conviction-checkpoint-refund-to-another-key` and `repayment-conviction-without-the-checkpoint-refund`. `repayment-return-with-another-registrys-configuration` differs from `repayment-return` in two things, the record read and the amount. To check an example"
        , "with the wallet, put it in a bundle of version 2 with the producers the manifest names for it and sign it with `cwt sign --local-overlay`, or check it with `cwt bundle check --local-overlay` (cwt 0.13.1 or later), which join the local overlay."
        , ""
        ]
            <> ( if any ((== "attestation-burn-only-chosen.shacl.ttl") . entryName) entries
                    then ["The burn rule judges every transaction of this package, so every example burns the chosen attestation once, except `examples/attestation-burn-only-chosen/burn-of-another-asset.hex`, which burns another one.", ""]
                    else []
               )
            <> [ "| file | rule | verdict | alteration | what it shows |"
               , "|---|---|---|---|---|"
               ]
            <> [ "| `"
                    <> T.pack (exampleDirectory entry </> exampleName example <> ".hex")
                    <> "` | `"
                    <> T.pack (entryName entry)
                    <> "` | "
                    <> verdict
                    <> " | "
                    <> fromMaybe "none" (exampleAlteration example)
                    <> " | "
                    <> exampleShows example
                    <> " |"
               | entry <- entries
               , (verdict, example) <- [("satisfying", e) | e <- entrySatisfying entry] <> [("violating", e) | e <- entryViolating entry]
               ]

-- | Write the files into a directory that does not exist yet; none is ever overwritten.
writePackage :: FilePath -> [(FilePath, ByteString)] -> IO (Either FilesError ())
writePackage out files = do
    createDirectory out
    go files
  where
    go [] = pure (Right ())
    go ((path, contents) : rest) = do
        let target = out </> path
        createDirectoryIfMissing True (takeDirectory target)
        written <- writeFileNew target contents
        case written of
            Left failure -> pure (Left failure)
            Right () -> go rest

{- | The producer the manifest names for an example: the transaction that pays the output it spends. The examples of the payment rule that repay an input spend an output at the script
their action belongs to; every other example spends the output that pays the payer.
-}
producerOf :: Example -> FilePath
producerOf example = case exampleName example of
    "repayment-conviction-with-the-checkpoint-refund" -> "examples/producer-checkpoint-refunding.hex"
    "repayment-conviction-checkpoint-refund-to-another-key" -> "examples/producer-checkpoint-refunding.hex"
    "repayment-conviction-without-the-checkpoint-refund" -> "examples/producer-checkpoint-refunding.hex"
    "repayment-to-another-key" -> "examples/producer-checkpoint.hex"
    "repayment-to-the-payer" -> "examples/producer-checkpoint.hex"
    "repayment-to-the-application" -> "examples/producer-checkpoint.hex"
    "repayment-to-a-script-of-the-key" -> "examples/producer-checkpoint.hex"
    "repayment-action-at-another-script" -> "examples/producer-foreign.hex"
    "repayment-return-refund-address-is-the-payer" -> "examples/producer-application-payer-refund.hex"
    "repayment-return-to-an-address-with-a-stake-credential" -> "examples/producer-application-staked-refund.hex"
    "repayment-return-without-the-stake-credential-it-owes" -> "examples/producer-application-staked-refund.hex"
    "repayment-return-with-another-stake-credential" -> "examples/producer-application-staked-refund.hex"
    "repayment-two-returns-both-paid" -> "examples/producer-application-two-requests.hex"
    "repayment-two-returns-the-second-unpaid" -> "examples/producer-application-two-requests.hex"
    "claim" -> "examples/producer-checkpoint-refunding.hex"
    "settlement-by-the-claimant" -> claimedProducerFile
    "settlement-for-another-claimant" -> claimedByAnotherProducerFile
    "sweep-to-the-payer" -> "examples/producer-commitment.hex"
    "sweep-to-a-stranger" -> "examples/producer-commitment.hex"
    "sweep-of-a-commitment" -> "examples/producer-commitment.hex"
    "return-of-a-request" -> "examples/producer-application.hex"
    "output-spent-at-a-foreign-script" -> "examples/producer-foreign.hex"
    "output-spent-at-a-policy-of-the-deployment" -> "examples/producer-attestation-policy.hex"
    "donation-on-a-return" -> "examples/producer-application.hex"
    "conviction-keeping-the-checkpoint-with-its-token" -> "examples/producer-checkpoint-refunding.hex"
    "state-keeping-its-ada" -> stateProducerFile
    "state-with-one-lovelace-more" -> stateProducerFile
    "state-with-one-lovelace-less" -> stateProducerFile
    "conviction-with-its-two-empty-withdrawals" -> "examples/producer-checkpoint-refunding.hex"
    "conviction-withdrawing-one-lovelace" -> "examples/producer-checkpoint-refunding.hex"
    "conviction-with-a-third-withdrawal" -> "examples/producer-checkpoint-refunding.hex"
    name
        | "fold-of-two-registrations" `isPrefixOf` name -> "examples/producer-application-two-requests.hex"
        | "fold-of-a-termination" `isPrefixOf` name -> terminationProducerFile
        | "fold-of-a-registration" `isPrefixOf` name -> "examples/producer-application.hex"
        | "repayment-conviction" `isPrefixOf` name -> "examples/producer-checkpoint.hex"
        | "repayment-" `isPrefixOf` name -> "examples/producer-application.hex"
        | otherwise -> "examples/producer.hex"
