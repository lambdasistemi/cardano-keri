{-# LANGUAGE ApplicativeDo #-}
{-# LANGUAGE LambdaCase #-}
{-# LANGUAGE OverloadedStrings #-}
{-# LANGUAGE ScopedTypeVariables #-}

{- |
Module      : Cardano.KERI.Deployment.Registry.Command.Advance
Description : @ckeri registry advance@ advances a checkpoint

The settings, the bodies and the rendering of @ckeri registry advance@.
-}
module Cardano.KERI.Deployment.Registry.Command.Advance (
    RegistryAdvanceSettings (..),
    runRegistryAdvance,
    runRegistryAdvanceWith,
    renderAdvanceFailure,
    advanceEventFields,
) where

import Cardano.KERI.Deployment.Registry.Advance (
    AdvanceEvent (..),
    AdvanceFailure (..),
    AdvanceRefusal (..),
    AdvanceRequest (..),
    WriterMissing (..),
    advanceRegistration,
    renderAdvanceRefusal,
    renderWriterMissing,
 )
import Cardano.KERI.Deployment.Registry.Chain (
    Boundary (..),
    SubmitError (..),
    deriveRecordedDeployment,
 )
import Cardano.KERI.Deployment.Registry.Command.Common (
    RegistryResolver,
    RegistryWriter,
    failureRow,
    loadPrimaryBlueprint,
    openSignerFor,
    orRefuse,
    phrase,
    productionResolver,
    productionWriter,
    renderRefusal,
    renderSubmitFailure,
    renderTxIn,
    reportingRebuilds,
    resolveRegistryFor,
    zeroSpend,
 )
import Cardano.KERI.Deployment.Registry.KeySource (refuseTakenBundleOf)
import Cardano.KERI.Deployment.Registry.Provider (
    evidence,
    inProviderWords,
 )
import Cardano.KERI.Deployment.Registry.ProviderRuntime (latestSessionOf)
import Cardano.KERI.Deployment.Registry.Readback (writerOf)
import Cardano.KERI.Deployment.Registry.SessionReads (acquireWords, providerOutage)
import Cardano.KERI.Deployment.Registry.Write (finishCommand, preflight, refuse, refusedWithPlanned, textFields)
import Cardano.KERI.Deployment.TransactionRuntime (renderTransactionId)
import Control.Exception (IOException, toException, try)
import Data.ByteString qualified as BS
import Data.IORef (modifyIORef', newIORef, readIORef)
import Data.Maybe (isJust)
import Data.Text (Text)
import Data.Text qualified as T
import Data.Text.Encoding qualified as TE
import Singular.CLI.FlagGroup (Signer (..))
import Singular.CLI.Receipt (OutcomeClass (..))
import Singular.CLI.Trace (TraceRequest)
import Singular.Registry.LedgerProvider (Asset)
import Singular.Registry.ProviderSettings (ProviderSettings (..))
import System.IO (hPutStrLn, stderr)

-- | Everything @ckeri registry advance@ is given.
data RegistryAdvanceSettings = RegistryAdvanceSettings
    { raBlueprint :: !FilePath
    , raProvider :: !ProviderSettings
    , raSigner :: !Signer
    , raConfirmTimeout :: !(Maybe Int)
    , raTrace :: !TraceRequest
    , raRegistry :: !Asset
    , raAid :: !Text
    , raRotationExport :: !FilePath
    }
    deriving stock (Show, Eq)

{- | Advance a registered key through Singular's write path; the writer of the producing transaction is read from the provider's public history
through the session of the same instance. The one output is Singular's receipt.
-}
runRegistryAdvance :: RegistryAdvanceSettings -> IO ()
runRegistryAdvance = runRegistryAdvanceWith productionResolver productionWriter

-- | The advance command over the resolver and the write it is given: the packaged command is this with the production ones.
runRegistryAdvanceWith :: RegistryResolver -> RegistryWriter -> RegistryAdvanceSettings -> IO ()
runRegistryAdvanceWith resolver writer settings = finishCommand (raTrace settings) "registry advance" $ \tracer -> do
    (opened, blueprint, identity, record, export, deployment) <- preflight $ do
        refuseTakenBundleOf (raSigner settings)
        hPutStrLn stderr "ckeri: not for mainnet"
        opened <- openSignerFor "advance" (raProvider settings) (raSigner settings)
        primary <- loadPrimaryBlueprint (raBlueprint settings) >>= orRefuse
        (identity, record) <- resolveRegistryFor tracer resolver "advance" (raBlueprint settings) (raProvider settings) primary (raRegistry settings) >>= orRefuse
        export <-
            try @IOException (BS.readFile (raRotationExport settings)) >>= \case
                Left failure -> refuse ("rotation-export-invalid: " <> raRotationExport settings <> ": " <> show failure)
                Right stream -> pure stream
        deployment <- either (refuse . ("deployment-refused: " <>) . renderRefusal) pure (deriveRecordedDeployment primary identity record)
        pure (opened, primary, identity, record, export, deployment)
    let identifier = TE.encodeUtf8 (raAid settings)
    reportingRebuilds writer tracer "registry advance" opened (raProvider settings) (raConfirmTimeout settings) (raRegistry settings) $ \_ ledger runtime payer -> do
        reported <- newIORef []
        outcome <-
            advanceRegistration
                runtime
                (\event -> modifyIORef' reported (<> advanceEventFields event))
                AdvanceRequest
                    { advanceBlueprint = blueprint
                    , advanceIdentity = identity
                    , advanceRecord = record
                    , advanceAid = raAid settings
                    , advanceExport = export
                    , advanceWriter = \ref ->
                        latestSessionOf ledger (providerMagic (raProvider settings)) (\acquired -> writerOf deployment acquired identifier ref) >>= \case
                            Left failure
                                | isJust (providerOutage (toException failure)) -> pure (Left (WriterProviderDown (NoProducingTransaction (acquireWords failure))))
                                | otherwise -> pure (Left (NoProducingTransaction ("the provider refused a session for the history: " <> acquireWords failure)))
                            Right found -> pure found
                    , advancePayer = payer
                    , advancePayee = Nothing
                    }
        fields <- textFields <$> readIORef reported
        case outcome of
            Right _ -> pure fields
            Left failure -> refusedWithPlanned (advanceStopClass failure) [] (unlines (renderAdvanceFailure failure)) fields

-- | What an advance reports as it happens, as the fields of its receipt: each is a label and the value it names, kept apart as they were made. The handoff to the node is only said.
advanceEventFields :: AdvanceEvent -> [(Text, Text)]
advanceEventFields = \case
    AdvanceSpending{eventSpent = spent, eventSequence = live, eventNextSequence = next} ->
        [ ("checkpoint-spent", T.pack (renderTxIn spent))
        , ("sequence", T.pack (show live <> " -> " <> show next))
        ]
    AdvanceSubmitting{} -> []
    AdvanceSettled{eventTransaction = txId, eventSuccessor = successor, eventFee = fee} ->
        [ ("advance-transaction", renderTransactionId txId)
        , ("checkpoint-output", T.pack (renderTxIn successor))
        , ("advance-fee", T.pack (show fee))
        ]

{- | The class a stopped advance ends in: node-unavailable when the provider was down (in a read of the node, or in the history that names the writer of the checkpoint)
and the advance had not been sent, a client refusal otherwise. The advance is one transaction: a down provider with a transaction already handed over is not a stop of
this kind, it is one of the failures that carry the attempt.
-}
advanceStopClass :: AdvanceFailure -> OutcomeClass
advanceStopClass = \case
    AdvanceTransaction (NodeDown _) -> NodeUnavailable
    AdvanceRefused (WriterEvidenceMissing _ (WriterProviderDown _)) -> NodeUnavailable
    _ -> ClientRefusal

renderAdvanceFailure :: AdvanceFailure -> [String]
renderAdvanceFailure = \case
    -- a transaction's stop is worded for the provider, as the other commands word theirs: what is marked as another's words is kept
    failure@AdvanceTransaction{} -> map inProviderWords (advanceStopLines failure)
    failure -> advanceStopLines failure

-- | The lines of a stopped advance, before they are worded for the provider.
advanceStopLines :: AdvanceFailure -> [String]
advanceStopLines = \case
    -- a provider that could not be read refused nothing, and the advance refused nothing: it stopped
    AdvanceRefused (WriterEvidenceMissing _ down@WriterProviderDown{}) ->
        ["ckeri: registry advance stopped, " <> renderWriterMissing down, zeroSpend, "the live checkpoint output is where it was"]
    -- the deployment's refusal, in the words the other commands give it
    AdvanceRefused (DeploymentRefused refusal) ->
        ["ckeri: registry advance " <> phrase Command <> ": deployment-refused: " <> renderRefusal refusal, zeroSpend, "the live checkpoint output is where it was"]
    AdvanceRefused refusal ->
        ["ckeri: registry advance " <> phrase Command <> ": " <> renderAdvanceRefusal refusal, zeroSpend, "the live checkpoint output is where it was"]
    AdvanceTransaction (EvaluationFailed message) ->
        [ "ckeri: registry advance stopped, " <> phrase NodeEvaluation <> ": the node's evaluation refused the advance: " <> evidence message
        , zeroSpend
        , "the live checkpoint output is where it was"
        ]
    AdvanceTransaction failure@(SettledReportInterrupted _ message) ->
        ["ckeri: registry advance settled; the command was cut short after that: " <> evidence message] <> failureRow "advance" failure
    AdvanceTransaction failure ->
        renderSubmitFailure "registry advance" "advance" False failure <> [zeroSpend | knownNothingSpent failure]
  where
    -- nothing of this command reached the node: it was refused, failed before signing or was signed and never handed over
    knownNothingSpent = \case
        BuildRefused _ -> True
        EvaluationFailed _ -> True
        PurposesDiffer _ -> True
        BudgetExceeded _ _ -> True
        UnitsUnderDeclared _ -> True
        SigningRefused _ -> True
        NodeFailed _ -> True
        NodeDown _ -> True
        NotHandedOver _ _ -> True
        _ -> False
