{-# LANGUAGE ApplicativeDo #-}
{-# LANGUAGE LambdaCase #-}
{-# LANGUAGE OverloadedStrings #-}
{-# LANGUAGE ScopedTypeVariables #-}

{- |
Module      : Cardano.KERI.Deployment.Registry.Command.Return
Description : @ckeri registry return@ returns an unfolded request

The settings, the body and the rendering of @ckeri registry return@.
-}
module Cardano.KERI.Deployment.Registry.Command.Return (
    RegistryReturnSettings (..),
    runRegistryReturn,
    runRegistryReturnWith,
    renderReturnStopped,
    returnEventFields,
) where

import Cardano.KERI.Deployment.Registry.Chain (
    Attempt (..),
    AttemptStatus (..),
    Boundary (..),
    Refusal (..),
    SubmitError (..),
 )
import Cardano.KERI.Deployment.Registry.Command.Common (
    RegistryResolver,
    RegistryWriter,
    attemptRow,
    attemptRows,
    loadPrimaryBlueprint,
    openSignerFor,
    orRefuse,
    parseRequestReference,
    phrase,
    productionResolver,
    productionWriter,
    refusalFields,
    renderAddress,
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
import Cardano.KERI.Deployment.Registry.Return (
    ReturnCause (..),
    ReturnEvent (..),
    ReturnInput (..),
    ReturnStopped (..),
    returnBookedRequest,
 )
import Cardano.KERI.Deployment.Registry.Transaction.Types (ValidityPlan (..))
import Cardano.KERI.Deployment.Registry.Write (finishCommand, preflight, refuse, refusedWithPlanned, stopClass, textFields)
import Cardano.KERI.Deployment.TransactionRuntime (renderTransactionId)
import Cardano.Node.Client.Provider (SlotNo (..))
import Data.IORef (modifyIORef', newIORef, readIORef)
import Data.Text (Text)
import Data.Text qualified as T
import Singular.CLI.FlagGroup (Signer (..))
import Singular.CLI.Receipt (OutcomeClass (..))
import Singular.CLI.Trace (TraceRequest)
import Singular.Registry.LedgerProvider (Asset)
import Singular.Registry.ProviderSettings (ProviderSettings (..))
import System.IO (hPutStrLn, stderr)

-- | Everything @ckeri registry return@ is given: the blueprint, the provider, the request and who pays.
data RegistryReturnSettings = RegistryReturnSettings
    { rnBlueprint :: !FilePath
    , rnProvider :: !ProviderSettings
    , rnSigner :: !Signer
    , rnConfirmTimeout :: !(Maybe Int)
    , rnTrace :: !TraceRequest
    , rnRegistry :: !Asset
    , rnRequest :: !Text
    }
    deriving stock (Show, Eq)

{- | Return a booked request through Singular's write path: what the request's own datum and output say is paid to the refund address it names,
whoever runs the command; the one output is Singular's receipt.
-}
runRegistryReturn :: RegistryReturnSettings -> IO ()
runRegistryReturn = runRegistryReturnWith productionResolver productionWriter

-- | The return command over the resolver and the write it is given: the packaged command is this with the production ones.
runRegistryReturnWith :: RegistryResolver -> RegistryWriter -> RegistryReturnSettings -> IO ()
runRegistryReturnWith resolver writer settings = finishCommand (rnTrace settings) "registry return" $ \tracer -> do
    (opened, blueprint, identity, record, request) <- preflight $ do
        refuseTakenBundleOf (rnSigner settings)
        hPutStrLn stderr "ckeri: not for mainnet"
        opened <- openSignerFor "return" (rnProvider settings) (rnSigner settings)
        primary <- loadPrimaryBlueprint (rnBlueprint settings) >>= orRefuse
        (identity, record) <- resolveRegistryFor tracer resolver "return" (rnBlueprint settings) (rnProvider settings) primary (rnRegistry settings) >>= orRefuse
        request <- either refuse pure (parseRequestReference (T.unpack (rnRequest settings)))
        pure (opened, primary, identity, record, request)
    reportingRebuilds writer tracer "registry return" opened (rnProvider settings) (rnConfirmTimeout settings) (rnRegistry settings) $ \staged _ runtime payer -> do
        reported <- newIORef []
        outcome <-
            returnBookedRequest
                runtime
                (\event -> modifyIORef' reported (<> returnEventFields event))
                ReturnInput
                    { returnBlueprint = blueprint
                    , returnIdentity = identity
                    , returnRecord = record
                    , returnRequestOutput = request
                    , returnPayerAddress = payer
                    }
        fields <- textFields <$> readIORef reported
        case outcome of
            Right _ -> pure fields
            Left stopped ->
                let readings = textFields (concatMap refusalFields (returnRefusal stopped))
                 in refusedWithPlanned (returnStopClass staged stopped) (map fst readings) (unlines (renderReturnStopped stopped)) (fields <> readings)

-- | What a return reports as it happens, as the fields of its receipt: each is a label and the value it names, kept apart as they were made. The handoff to the node is only said.
returnEventFields :: ReturnEvent -> [(Text, Text)]
returnEventFields = \case
    ReturnPlanned{plannedRequest = request, plannedRefundAddress = refundTo, plannedRefundLovelace = refund, plannedTipLovelace = tip, plannedPlan = plan, plannedDeadline = deadline} ->
        let slots (SlotNo n) = show n
         in [ ("return-request", T.pack (renderTxIn request))
            , ("refund-address", T.pack (renderAddress refundTo))
            , ("refund-lovelace", T.pack (show refund))
            , ("tip-lovelace", T.pack (show tip))
            , ("validity-interval-slots", T.pack (slots (lowerSlot plan) <> ".." <> slots (upperSlot plan)))
            , ("validity-interval-ms", T.pack (show (lowerPosixMs plan) <> ".." <> show (upperPosixMs plan)))
            , ("deadline-ms", T.pack (show deadline))
            ]
    ReturnHandingOff{} -> []
    ReturnSettled{settledTransaction = txId, settledRefundOutput = refundOutput, settledFee = fee} ->
        [ ("return-transaction", renderTransactionId txId)
        , ("refund-output", T.pack (renderTxIn refundOutput))
        , ("return-fee", T.pack (show fee))
        ]

-- | The refusal a return stopped on, when it stopped on one.
returnRefusal :: ReturnStopped -> Maybe Refusal
returnRefusal stopped = case returnCause stopped of
    ReturnRefused refusal -> Just refusal
    _ -> Nothing

{- | The class a stopped return ends in: node-unavailable when the provider was down and the transaction had not been sent (a settled attempt of a run that is not staged
is a send), a client refusal otherwise.
-}
returnStopClass :: Bool -> ReturnStopped -> OutcomeClass
returnStopClass staged stopped = case returnCause stopped of
    ReturnNodeDown _ -> stopClass sent True
    ReturnTransaction (NodeDown _) -> stopClass sent True
    _ -> ClientRefusal
  where
    sent = not staged && settled (returnAttempt stopped)
    settled = \case
        Just (Attempt _ (SettledOnChain _)) -> True
        _ -> False

{- | What a return that stopped tells the person running it: why, how far its transaction got,
and that nothing is retried.
-}
renderReturnStopped :: ReturnStopped -> [String]
renderReturnStopped stopped = map inProviderWords (body <> [zeroSpend | nothingSpent])
  where
    attempt = returnAttempt stopped
    -- nothing left the command: no transaction was signed, or it was signed and never handed over
    nothingSpent = all (\(Attempt _ status) -> status == NotHandedToNode) attempt
    notRetried = [retried | Just _ <- [attempt]]
    retried = "not retried: no other transaction is built, signed or sent by this command; the handoff report counts the attempts that sent the same signed bytes again"
    body
        | Just settled@(Attempt _ (SettledOnChain _)) <- attempt =
            ["ckeri: registry return settled; the command was cut short after that: " <> evidence causeText]
                <> attemptRows "return" settled
                <> notRetried
        | otherwise = case returnCause stopped of
            ReturnRefused refusal ->
                ["ckeri: registry return " <> phrase Command <> ": " <> renderRefusal refusal] <> waitHint refusal
            ReturnNodeFailed message ->
                nodeStop message
            ReturnNodeDown message ->
                nodeStop message
            ReturnReportFailed message ->
                ["ckeri: registry return stopped, the report could not be written: " <> evidence message]
                    <> maybe [] (\held -> [attemptRow "return" held]) attempt
                    <> notRetried
            ReturnTransaction failure ->
                renderSubmitFailure "registry return" "return" False failure <> notRetried
    nodeStop message =
        ["ckeri: registry return stopped, the node could not be read: " <> evidence message]
            <> maybe [] (\held -> [attemptRow "return" held]) attempt
            <> notRetried
    causeText = case returnCause stopped of
        ReturnNodeFailed message -> message
        ReturnNodeDown message -> message
        ReturnReportFailed message -> message
        ReturnTransaction (SettledReportInterrupted _ message) -> message
        other -> show other
    -- nothing was spent: running the command again after the next block is possible
    waitHint = \case
        NoReturnSlotYet{} -> ["the command can be run again after the next block"]
        _ -> []
