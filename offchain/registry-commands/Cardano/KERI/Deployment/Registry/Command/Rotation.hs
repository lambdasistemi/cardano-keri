{-# LANGUAGE LambdaCase #-}
{-# LANGUAGE OverloadedStrings #-}

{- |
Module      : Cardano.KERI.Deployment.Registry.Command.Rotation
Description : What the commands that move a checkpoint by a rotation share

@ckeri registry advance@ and @ckeri registry lift@ are given the same things, run the same way up to their write, and
say a stopped spend alike. What differs is which move they plan and what their receipts report.
-}
module Cardano.KERI.Deployment.Registry.Command.Rotation (
    RegistryAdvanceSettings (..),
    runByRotation,
    rotationEventFields,
    refusalStopClass,
    transactionStopClass,
    renderRefused,
    renderTransactionStop,
    knownNothingSpent,
) where

import Cardano.KERI.Deployment.Registry.Advance (
    AdvanceEvent (..),
    AdvanceRefusal (..),
    AdvanceRequest (..),
    WriterMissing (..),
    renderWriterMissing,
 )
import Cardano.KERI.Deployment.Registry.Chain (
    Boundary (..),
    RegistryRuntime,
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
    renderRefusal,
    renderSubmitFailure,
    renderTxIn,
    reportingRebuilds,
    resolveRegistryFor,
    zeroSpend,
 )
import Cardano.KERI.Deployment.Registry.KeySource (refuseTakenBundleOf)
import Cardano.KERI.Deployment.Registry.Provider (evidence, inProviderWords)
import Cardano.KERI.Deployment.Registry.ProviderRuntime (latestSessionOf)
import Cardano.KERI.Deployment.Registry.Readback (writerOf)
import Cardano.KERI.Deployment.Registry.SessionReads (acquireWords, providerOutage)
import Cardano.KERI.Deployment.Registry.Write (preflight, refuse)
import Cardano.KERI.Deployment.TransactionRuntime (renderTransactionId)
import Control.Exception (IOException, toException, try)
import Control.Tracer (Tracer)
import Data.Aeson (Value)
import Data.ByteString qualified as BS
import Data.Maybe (isJust)
import Data.Text (Text)
import Data.Text qualified as T
import Data.Text.Encoding qualified as TE
import Singular.CLI.FlagGroup (Signer (..))
import Singular.CLI.Receipt (OutcomeClass (..))
import Singular.CLI.Trace (Trace, TraceRequest)
import Singular.Registry.LedgerProvider (Asset)
import Singular.Registry.ProviderSettings (ProviderSettings (..))
import System.IO (hPutStrLn, stderr)

-- | Everything @ckeri registry advance@ is given, and @ckeri registry lift@ too.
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

{- | Run a command of the group @registry@ that moves a checkpoint by a rotation: the signer, the blueprint, the
registry and the export are read before anything of the chain is asked, and the body is given the request those make,
over Singular's write. The writer of the producing transaction is read from the provider's public history through the
session of the same instance.
-}
runByRotation ::
    RegistryResolver ->
    RegistryWriter ->
    String ->
    RegistryAdvanceSettings ->
    Tracer IO Trace ->
    (RegistryRuntime -> AdvanceRequest -> IO [(Text, Value)]) ->
    IO Value
runByRotation resolver writer verb settings tracer move = do
    let named = T.pack verb
        command = "registry " <> named
    (opened, blueprint, identity, record, export, deployment) <- preflight $ do
        refuseTakenBundleOf (raSigner settings)
        hPutStrLn stderr "ckeri: not for mainnet"
        opened <- openSignerFor verb (raProvider settings) (raSigner settings)
        primary <- loadPrimaryBlueprint (raBlueprint settings) >>= orRefuse
        (identity, record) <- resolveRegistryFor tracer resolver verb (raBlueprint settings) (raProvider settings) primary (raRegistry settings) >>= orRefuse
        export <-
            try @IOException (BS.readFile (raRotationExport settings)) >>= \case
                Left failure -> refuse ("rotation-export-invalid: " <> raRotationExport settings <> ": " <> show failure)
                Right stream -> pure stream
        deployment <- either (refuse . ("deployment-refused: " <>) . renderRefusal) pure (deriveRecordedDeployment primary identity record)
        pure (opened, primary, identity, record, export, deployment)
    let identifier = TE.encodeUtf8 (raAid settings)
    reportingRebuilds writer tracer command opened (raProvider settings) (raConfirmTimeout settings) (raRegistry settings) $ \_ ledger runtime payer ->
        move
            runtime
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

{- | What the shared run reports as it happens, as fields of the command's receipt: each is a label and the value it
names, kept apart as they were made. The command's name labels its transaction and fee. The handoff to the node is only
said.
-}
rotationEventFields :: Text -> AdvanceEvent -> [(Text, Text)]
rotationEventFields verb = \case
    AdvanceSpending{eventSpent = spent, eventSequence = live, eventNextSequence = next} ->
        [ ("checkpoint-spent", T.pack (renderTxIn spent))
        , ("sequence", T.pack (show live <> " -> " <> show next))
        ]
    AdvanceSubmitting{} -> []
    AdvanceSettled{eventTransaction = txId, eventSuccessor = successor, eventFee = fee} ->
        [ (verb <> "-transaction", renderTransactionId txId)
        , ("checkpoint-output", T.pack (renderTxIn successor))
        , (verb <> "-fee", T.pack (show fee))
        ]

{- | The class a refusal of the shared run ends in: node-unavailable when the history that names the writer of the
checkpoint could not be read, a client refusal otherwise. 'Nothing' is a refusal of the command's own.
-}
refusalStopClass :: Maybe AdvanceRefusal -> OutcomeClass
refusalStopClass = \case
    Just (WriterEvidenceMissing _ (WriterProviderDown _)) -> NodeUnavailable
    _ -> ClientRefusal

{- | The class a stopped spend ends in: node-unavailable when the node was down and the transaction had not been sent.
The spend is one transaction: a down provider with a transaction already handed over is one of the failures that carry
the attempt.
-}
transactionStopClass :: SubmitError -> OutcomeClass
transactionStopClass = \case
    NodeDown _ -> NodeUnavailable
    _ -> ClientRefusal

{- | What is said of a refusal made before anything was built, in the command's words for it, with the refusal of the
shared run where it is one. The last line says what is left on the chain. The second argument is said after the verb,
for a reason that names no checkpoint of its own; it is empty where the reason does, or where the checkpoint is live.
-}
renderRefused :: String -> String -> String -> String -> Maybe AdvanceRefusal -> [String]
renderRefused verb over left said = \case
    -- a provider that could not be read refused nothing, and the command refused nothing: it stopped
    Just (WriterEvidenceMissing _ down@WriterProviderDown{}) ->
        ["ckeri: registry " <> verb <> over <> " stopped, " <> renderWriterMissing down, zeroSpend, left]
    -- the deployment's refusal, in the words the other commands give it
    Just (DeploymentRefused refusal) -> refusedSaying ("deployment-refused: " <> renderRefusal refusal)
    _ -> refusedSaying said
  where
    refusedSaying told = ["ckeri: registry " <> verb <> over <> " " <> phrase Command <> ": " <> told, zeroSpend, left]

{- | What is said of a spend that did not settle, worded for the provider as the other commands word theirs: what is
marked as another's words is kept.
-}
renderTransactionStop :: String -> String -> String -> SubmitError -> [String]
renderTransactionStop verb over left = map inProviderWords . transactionStopLines verb over left

-- | The lines of a stopped spend, before they are worded for the provider.
transactionStopLines :: String -> String -> String -> SubmitError -> [String]
transactionStopLines verb over left = \case
    EvaluationFailed message ->
        [ "ckeri: registry " <> verb <> over <> " stopped, " <> phrase NodeEvaluation <> ": the node's evaluation refused the " <> verb <> ": " <> evidence message
        , zeroSpend
        , left
        ]
    failure@(SettledReportInterrupted _ message) ->
        ["ckeri: registry " <> verb <> over <> " settled; the command was cut short after that: " <> evidence message] <> failureRow verb failure
    failure ->
        renderSubmitFailure ("registry " <> verb <> over) verb False failure <> [zeroSpend | knownNothingSpent failure]

-- | Whether nothing of the command reached the node: it was refused, failed before signing or was signed and never handed over.
knownNothingSpent :: SubmitError -> Bool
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
