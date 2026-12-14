{-# LANGUAGE LambdaCase #-}
{-# LANGUAGE OverloadedStrings #-}

{- |
Module      : Cardano.KERI.Deployment.Registry.Command.Attestation
Description : @ckeri attestation publish@, @mint@, @read@ and @burn@ (#731)

The settings, the bodies and the rendering of the four commands of the freshness attestation. They are written like the registry commands: a registry is
named by its state token, the signer and the provider are Singular's, every spend leaves through Singular's submit core (signed in the run, or staged in a
bundle for an external signer), and the one output of a command that spends is Singular's receipt.
-}
module Cardano.KERI.Deployment.Registry.Command.Attestation (
    AttestationPublishSettings (..),
    runAttestationPublish,
    runAttestationPublishWith,
    renderPublishFailure,
) where

import Cardano.KERI.Deployment.Registry.Attestation (
    PublishFailure (..),
    PublishRequest (..),
    Published (..),
    publishPolicy,
    renderPublishRefusal,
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
import Cardano.KERI.Deployment.Registry.Files (FilesError (..), checkFileWritable, writeAttestationPolicyRecord)
import Cardano.KERI.Deployment.Registry.KeySource (refuseTakenBundleOf)
import Cardano.KERI.Deployment.Registry.Provider (evidence, koiosAccessOf)
import Cardano.KERI.Deployment.Registry.Write (finishCommand, preflight, refuse, refusedWithPlanned, textFields)
import Cardano.KERI.Deployment.TransactionRuntime (renderTransactionId)
import Data.Text qualified as T
import Singular.CLI.FlagGroup (Signer (..))
import Singular.CLI.Receipt (OutcomeClass (..))
import Singular.CLI.Trace (TraceRequest)
import Singular.Registry.LedgerProvider (Asset)
import Singular.Registry.ProviderSettings (ProviderSettings (..))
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
        (identity, record) <- resolveRegistryFor resolver "publish" (apBlueprint settings) (koiosAccessOf (apProvider settings) opened) primary (apRegistry settings) >>= orRefuse
        deployment <- either (refuse . ("deployment-refused: " <>) . renderRefusal) pure (deriveRecordedDeployment primary identity record)
        pure (opened, primary, deployment)
    writer tracer "attestation publish" opened (apProvider settings) (apConfirmTimeout settings) (apRegistry settings) $ \_ _ runtime payer -> do
        outcome <- publishPolicy runtime (\_ -> pure ()) PublishRequest{publishBlueprint = blueprint, publishDeployment = deployment, publishPayer = payer}
        case outcome of
            Left failure -> refusedWithPlanned (publishStopClass failure) [] (unlines (renderPublishFailure failure)) []
            Right published -> do
                recorded <- writeAttestationPolicyRecord (apReferenceOut settings) (publishedRecord published)
                either (\failure -> refusedWithPlanned ClientRefusal [] (unlines (renderFilesError failure : recordNote published)) (publishedFields published)) (const (pure ())) recorded
                pure (publishedFields published <> textFields [("attestation-reference", T.pack (apReferenceOut settings))])
  where
    recordNote published = ["the publication was handed over: " <> renderTxIn (publishedReference published) <> " carries the policy " <> hex (publishedPolicy published)]
    publishedFields published =
        textFields
            [ ("publish-transaction", renderTransactionId (publishedTransaction published))
            , ("policy-id", T.pack (hex (publishedPolicy published)))
            , ("reference-output", T.pack (renderTxIn (publishedReference published)))
            , ("reference-script-bytes", T.pack (show (publishedProgramBytes published)))
            , ("publish-fee", T.pack (show (publishedFee published)))
            ]

{- | The class a stopped publication ends in: node-unavailable when the provider was down and nothing had been sent, a client refusal otherwise. The publication is
one transaction: a down provider with a transaction already handed over is one of the failures that carry the attempt.
-}
publishStopClass :: PublishFailure -> OutcomeClass
publishStopClass = \case
    PublishTransaction (NodeDown _) -> NodeUnavailable
    _ -> ClientRefusal

renderPublishFailure :: PublishFailure -> [String]
renderPublishFailure = \case
    PublishRefused refusal -> ["ckeri: attestation publish " <> phrase Command <> ": " <> renderPublishRefusal refusal, zeroSpend]
    PublishTransaction failure -> renderSubmitFailure "attestation publish" "publish" False failure <> [zeroSpend | nothingSpent failure]
  where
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
