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
    runRegistryAdvanceOver,
    renderAdvanceFailure,
) where

import Cardano.KERI.Deployment.Koios.RegistryRuntime (KoiosOpened (..))
import Cardano.KERI.Deployment.Registry.Advance (
    AdvanceEvent (..),
    AdvanceFailure (..),
    AdvanceRequest (..),
    WriterMissing (..),
    advanceRegistration,
    renderAdvanceRefusal,
 )
import Cardano.KERI.Deployment.Registry.Chain (
    Boundary (..),
    SubmitError (..),
    deriveRecordedDeployment,
 )
import Cardano.KERI.Deployment.Registry.Command.Common (
    RegistryResolver,
    RegistryWriter,
    dieZero,
    failureRow,
    loadPrimaryBlueprint,
    openSignerFor,
    phrase,
    productionResolver,
    productionWriter,
    renderRefusal,
    renderSubmitFailure,
    renderTxIn,
    resolveRegistryFor,
    zeroSpend,
 )
import Cardano.KERI.Deployment.Registry.KeySource (refuseTakenBundleOf)
import Cardano.KERI.Deployment.Registry.Provider (
    Openers (..),
    evidence,
    koiosAccessOf,
    transliterateReports,
 )
import Cardano.KERI.Deployment.Registry.Readback (writerOf)
import Cardano.KERI.Deployment.Registry.Write (fieldsOfLines, refusedWithPlanned)
import Cardano.KERI.Deployment.TransactionRuntime (renderTransactionId)
import Control.Exception (IOException, try)
import Data.ByteString qualified as BS
import Data.IORef (modifyIORef', newIORef, readIORef)
import Data.Text (Text)
import Data.Text qualified as T
import Data.Text.Encoding qualified as TE
import Singular.CLI.FlagGroup (Signer (..))
import Singular.Registry.LedgerProvider (Asset)
import Singular.Registry.ProviderSettings (ProviderSettings (..))
import System.Exit (exitFailure)
import System.IO (hFlush, hPutStrLn, stderr, stdout)

-- | Everything @ckeri registry advance@ is given.
data RegistryAdvanceSettings = RegistryAdvanceSettings
    { raBlueprint :: !FilePath
    , raProvider :: !ProviderSettings
    , raSigner :: !Signer
    , raConfirmTimeout :: !(Maybe Int)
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
runRegistryAdvanceWith resolver writer settings = do
    refuseTakenBundleOf "registry advance" (raSigner settings)
    hPutStrLn stderr "ckeri: not for mainnet"
    opened <- openSignerFor "advance" (raProvider settings) (raSigner settings)
    primary <- loadPrimaryBlueprint (raBlueprint settings)
    (identity, record) <- resolveRegistryFor resolver "advance" (raBlueprint settings) (koiosAccessOf (raProvider settings) opened) primary (raRegistry settings)
    let blueprint = primary
    export <-
        try @IOException (BS.readFile (raRotationExport settings)) >>= \case
            Left failure -> dieZero ("rotation-export-invalid: " <> raRotationExport settings <> ": " <> show failure)
            Right stream -> pure stream
    deployment <- either (dieZero . ("deployment-refused: " <>) . renderRefusal) pure (deriveRecordedDeployment blueprint identity record)
    let identifier = TE.encodeUtf8 (raAid settings)
    writer "registry advance" opened (raProvider settings) (raConfirmTimeout settings) (raRegistry settings) $ \koios runtime payer -> do
        reported <- newIORef []
        outcome <-
            advanceRegistration
                runtime
                (\event -> modifyIORef' reported (<> advanceEventLines event))
                AdvanceRequest
                    { advanceBlueprint = blueprint
                    , advanceIdentity = identity
                    , advanceRecord = record
                    , advanceAid = raAid settings
                    , advanceExport = export
                    , advanceWriter = \ref ->
                        openedAcquire koios (\acquired -> writerOf deployment acquired identifier ref) >>= \case
                            Left failure -> pure (Left (NoProducingTransaction ("the provider could not be read: " <> show failure)))
                            Right found -> pure found
                    , advancePayer = payer
                    , advancePayee = Nothing
                    }
        fields <- fieldsOfLines <$> readIORef reported
        case outcome of
            Right _ -> pure fields
            Left failure -> refusedWithPlanned [] (unlines (renderAdvanceFailure failure)) fields

{- | Advance the live checkpoint of an identifier by its signed rotation, over the Koios opener given. The
rotation is checked against the live checkpoint before anything is built.
-}
runRegistryAdvanceOver :: (String -> IO ()) -> RegistryResolver -> Openers -> RegistryAdvanceSettings -> IO ()
runRegistryAdvanceOver errLine resolver openers settings = do
    refuseTakenBundleOf "registry advance" (raSigner settings)
    transliterateReports
    hPutStrLn stderr "ckeri: not for mainnet"
    opened <- openSignerFor "advance" (raProvider settings) (raSigner settings)
    primary <- loadPrimaryBlueprint (raBlueprint settings)
    (identity, record) <- resolveRegistryFor resolver "advance" (raBlueprint settings) (koiosAccessOf (raProvider settings) opened) primary (raRegistry settings)
    let blueprint = primary
    export <-
        try @IOException (BS.readFile (raRotationExport settings)) >>= \case
            Left failure -> dieZero ("rotation-export-invalid: " <> raRotationExport settings <> ": " <> show failure)
            Right stream -> pure stream
    let identifier = TE.encodeUtf8 (raAid settings)
        go runtime payer writer = do
            outcome <-
                advanceRegistration
                    runtime
                    printAdvanceEvent
                    AdvanceRequest
                        { advanceBlueprint = blueprint
                        , advanceIdentity = identity
                        , advanceRecord = record
                        , advanceAid = raAid settings
                        , advanceExport = export
                        , advanceWriter = writer
                        , advancePayer = payer
                        , advancePayee = Nothing
                        }
            case outcome of
                Right _ -> pure ()
                Left failure -> do
                    mapM_ errLine (renderAdvanceFailure failure)
                    exitFailure
    deployment <- either (dieZero . ("deployment-refused: " <>) . renderRefusal) pure (deriveRecordedDeployment blueprint identity record)
    openersKoiosFold openers (koiosAccessOf (raProvider settings) opened) $ \session payer ->
        go
            (openedRuntime session)
            payer
            ( \ref ->
                openedAcquire session (\acquired -> writerOf deployment acquired identifier ref) >>= \case
                    Left failure -> pure (Left (NoProducingTransaction ("the provider could not be read: " <> show failure)))
                    Right found -> pure found
            )

printAdvanceEvent :: AdvanceEvent -> IO ()
printAdvanceEvent event = mapM_ putStrLn (advanceEventLines event) >> hFlush stdout

-- | What an advance reports as it happens, line by line.
advanceEventLines :: AdvanceEvent -> [String]
advanceEventLines = \case
    AdvanceSpending{eventSpent = spent, eventSequence = live, eventNextSequence = next} ->
        [ "checkpoint-spent: " <> renderTxIn spent
        , "sequence: " <> show live <> " -> " <> show next
        ]
    AdvanceSubmitting{eventTransaction = txId} ->
        ["handing advance " <> T.unpack (renderTransactionId txId) <> " to the node"]
    AdvanceSettled{eventTransaction = txId, eventSuccessor = successor, eventFee = fee} ->
        [ "advance-transaction: " <> T.unpack (renderTransactionId txId)
        , "checkpoint-output: " <> renderTxIn successor
        , "advance-fee: " <> show fee
        ]

renderAdvanceFailure :: AdvanceFailure -> [String]
renderAdvanceFailure = \case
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
        SigningRefused _ -> True
        NodeFailed _ -> True
        NotHandedOver _ _ -> True
        _ -> False
