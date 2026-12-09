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
    runRegistryReturnOver,
    printReturnEvent,
    renderReturnStopped,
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
    dieZero,
    loadPrimaryBlueprint,
    openSignerFor,
    parseRequestReference,
    phrase,
    productionResolver,
    productionWriter,
    renderAddress,
    renderRefusal,
    renderSubmitFailure,
    renderTxIn,
    resolveRegistryFor,
    zeroSpend,
 )
import Cardano.KERI.Deployment.Registry.KeySource (refuseTakenBundleOf)
import Cardano.KERI.Deployment.Registry.Provider (
    Counterpart (..),
    Openers (..),
    evidence,
    forCounterpart,
    koiosAccessOf,
    transliterateReports,
    withKoios,
 )
import Cardano.KERI.Deployment.Registry.Return (
    ReturnCause (..),
    ReturnEvent (..),
    ReturnInput (..),
    ReturnStopped (..),
    returnBookedRequest,
 )
import Cardano.KERI.Deployment.Registry.Transaction.Types (ValidityPlan (..))
import Cardano.KERI.Deployment.Registry.Write (fieldsOfLines, refusedWithPlanned)
import Cardano.KERI.Deployment.TransactionRuntime (renderTransactionId)
import Cardano.Node.Client.Provider (SlotNo (..))
import Data.IORef (modifyIORef', newIORef, readIORef)
import Data.Text (Text)
import Data.Text qualified as T
import Singular.CLI.FlagGroup (Signer (..))
import Singular.Registry.LedgerProvider (Asset)
import Singular.Registry.ProviderSettings (ProviderSettings (..))
import System.Exit (exitFailure)
import System.IO (Handle, hFlush, hPutStrLn, stderr, stdout)

-- | Everything @ckeri registry return@ is given: the files, the provider, the request and who pays.
data RegistryReturnSettings = RegistryReturnSettings
    { rnBlueprint :: !FilePath
    , rnProvider :: !ProviderSettings
    , rnSigner :: !Signer
    , rnConfirmTimeout :: !(Maybe Int)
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
runRegistryReturnWith resolver writer settings = do
    refuseTakenBundleOf "registry return" (rnSigner settings)
    hPutStrLn stderr "ckeri: not for mainnet"
    opened <- openSignerFor "return" (rnProvider settings) (rnSigner settings)
    primary <- loadPrimaryBlueprint (rnBlueprint settings)
    (identity, record) <- resolveRegistryFor resolver "return" (rnBlueprint settings) (koiosAccessOf (rnProvider settings) opened) primary (rnRegistry settings)
    let blueprint = primary
    request <- either dieZero pure (parseRequestReference (T.unpack (rnRequest settings)))
    writer "registry return" opened (rnProvider settings) (rnConfirmTimeout settings) (rnRegistry settings) $ \_ runtime payer -> do
        reported <- newIORef []
        outcome <-
            returnBookedRequest
                runtime
                (\event -> modifyIORef' reported (<> returnEventLines TheProvider event))
                ReturnInput
                    { returnBlueprint = blueprint
                    , returnIdentity = identity
                    , returnRecord = record
                    , returnRequestOutput = request
                    , returnPayerAddress = payer
                    }
        fields <- fieldsOfLines <$> readIORef reported
        case outcome of
            Right _ -> pure fields
            Left stopped -> refusedWithPlanned [] (unlines (renderReturnStoppedFor TheProvider stopped)) fields

{- | Return a booked request over the openers given: the Koios one is the one used. What the request's own
datum and output say is paid to the refund address it names, whoever runs the command.
-}
runRegistryReturnOver :: (String -> IO ()) -> RegistryResolver -> Openers -> RegistryReturnSettings -> IO ()
runRegistryReturnOver errLine resolver openers settings = do
    refuseTakenBundleOf "registry return" (rnSigner settings)
    transliterateReports
    hPutStrLn stderr "ckeri: not for mainnet"
    let counterpart = TheProvider
    opened <- openSignerFor "return" (rnProvider settings) (rnSigner settings)
    primary <- loadPrimaryBlueprint (rnBlueprint settings)
    (identity, record) <- resolveRegistryFor resolver "return" (rnBlueprint settings) (koiosAccessOf (rnProvider settings) opened) primary (rnRegistry settings)
    let blueprint = primary
    request <- either dieZero pure (parseRequestReference (T.unpack (rnRequest settings)))
    withKoios openers (rnProvider settings) opened $ \(runtime, payer) -> do
        outcome <-
            returnBookedRequest
                runtime
                (printReturnEventFor counterpart stdout)
                ReturnInput
                    { returnBlueprint = blueprint
                    , returnIdentity = identity
                    , returnRecord = record
                    , returnRequestOutput = request
                    , returnPayerAddress = payer
                    }
        case outcome of
            Left stopped -> do
                mapM_ errLine (renderReturnStoppedFor counterpart stopped)
                exitFailure
            Right _ -> pure ()

-- | Print what a return reports as it happens, to a handle, each line flushed when written.
printReturnEvent :: Handle -> ReturnEvent -> IO ()
printReturnEvent = printReturnEventFor TheNode

-- | The same, as it reads for the other end of the chain.
printReturnEventFor :: Counterpart -> Handle -> ReturnEvent -> IO ()
printReturnEventFor counterpart out event = mapM_ (hPutStrLn out) (returnEventLines counterpart event) >> hFlush out

-- | What a return reports as it happens, line by line.
returnEventLines :: Counterpart -> ReturnEvent -> [String]
returnEventLines counterpart = \case
    ReturnPlanned{plannedRequest = request, plannedRefundAddress = refundTo, plannedRefundLovelace = refund, plannedTipLovelace = tip, plannedPlan = plan, plannedDeadline = deadline} ->
        let slots (SlotNo n) = show n
         in [ "return-request: " <> renderTxIn request
            , "refund-address: " <> renderAddress refundTo
            , "refund-lovelace: " <> show refund
            , "tip-lovelace: " <> show tip
            , "validity-interval-slots: " <> slots (lowerSlot plan) <> ".." <> slots (upperSlot plan)
            , "validity-interval-ms: " <> show (lowerPosixMs plan) <> ".." <> show (upperPosixMs plan)
            , "deadline-ms: " <> show deadline
            ]
    ReturnHandingOff{handingOffTransaction = txId} ->
        [forCounterpart counterpart ("handing return " <> T.unpack (renderTransactionId txId) <> " to the node")]
    ReturnSettled{settledTransaction = txId, settledRefundOutput = refundOutput, settledFee = fee} ->
        [ "return-transaction: " <> T.unpack (renderTransactionId txId)
        , "refund-output: " <> renderTxIn refundOutput
        , "return-fee: " <> show fee
        ]

{- | What a return that stopped tells the person running it: why, how far its transaction got,
and that nothing is retried.
-}
renderReturnStopped :: ReturnStopped -> [String]
renderReturnStopped = renderReturnStoppedFor TheNode

-- | The same, as it reads for the other end of the chain: on Koios the handoff may have sent the same signed bytes again, so nothing is said of sending nothing again.
renderReturnStoppedFor :: Counterpart -> ReturnStopped -> [String]
renderReturnStoppedFor counterpart stopped = map (forCounterpart counterpart) (body <> [zeroSpend | nothingSpent])
  where
    attempt = returnAttempt stopped
    -- nothing left the command: no transaction was signed, or it was signed and never handed over
    nothingSpent = all (\(Attempt _ status) -> status == NotHandedToNode) attempt
    notRetried = [retried | Just _ <- [attempt]]
    retried = case counterpart of
        TheNode -> "not retried: no transaction is sent again by this command"
        TheProvider -> "not retried: no other transaction is built, signed or sent by this command; the handoff report counts the attempts that sent the same signed bytes again"
    body
        | Just settled@(Attempt _ (SettledOnChain _)) <- attempt =
            ["ckeri: registry return settled; the command was cut short after that: " <> evidence causeText]
                <> attemptRows "return" settled
                <> notRetried
        | otherwise = case returnCause stopped of
            ReturnRefused refusal ->
                ["ckeri: registry return " <> phrase Command <> ": " <> renderRefusal refusal] <> waitHint refusal
            ReturnNodeFailed message ->
                ["ckeri: registry return stopped, the node could not be read: " <> evidence message]
                    <> maybe [] (\held -> [attemptRow "return" held]) attempt
                    <> notRetried
            ReturnReportFailed message ->
                ["ckeri: registry return stopped, the report could not be written: " <> evidence message]
                    <> maybe [] (\held -> [attemptRow "return" held]) attempt
                    <> notRetried
            ReturnTransaction failure ->
                renderSubmitFailure "registry return" "return" False failure <> notRetried
    causeText = case returnCause stopped of
        ReturnNodeFailed message -> message
        ReturnReportFailed message -> message
        ReturnTransaction (SettledReportInterrupted _ message) -> message
        other -> show other
    -- nothing was spent: running the command again after the next block is possible
    waitHint = \case
        NoReturnSlotYet{} -> ["the command can be run again after the next block"]
        _ -> []
