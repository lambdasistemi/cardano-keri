{-# LANGUAGE ApplicativeDo #-}
{-# LANGUAGE LambdaCase #-}
{-# LANGUAGE OverloadedStrings #-}
{-# LANGUAGE ScopedTypeVariables #-}

{- |
Module      : Cardano.KERI.Deployment.Registry.Command.Fold
Description : @ckeri registry fold@ folds a booked request into the registry

The settings, the bodies and the rendering of @ckeri registry fold@.
-}
module Cardano.KERI.Deployment.Registry.Command.Fold (
    RegistryFoldSettings (..),
    runRegistryFold,
    runRegistryFoldWith,
    runRegistryFoldOver,
    printFoldEvent,
    renderFoldStopped,
    renderNamedStop,
) where

import Cardano.KERI.Deployment.Koios.RegistryRuntime (KoiosOpened (..))
import Cardano.KERI.Deployment.Registry.Chain (
    Attempt (..),
    AttemptStatus (..),
    Boundary (..),
    Refusal (..),
    SubmitError (..),
    feeOf,
 )
import Cardano.KERI.Deployment.Registry.Command.Common (
    RegistryResolver,
    RegistryWriter,
    attemptRows,
    dieZero,
    hex,
    loadPrimaryBlueprint,
    openSignerFor,
    parseRequestReference,
    phrase,
    productionResolver,
    productionWriter,
    renderRefusal,
    renderSubmitFailure,
    renderTxIn,
    resolveRegistryFor,
    zeroSpend,
 )
import Cardano.KERI.Deployment.Registry.Fold (FoldCause (..), FoldEvent (..), FoldStopped (..))
import Cardano.KERI.Deployment.Registry.FoldNamed (
    FoldedRequest (..),
    NamedFoldDone (..),
    NamedFoldInput (..),
    NamedFoldStop (..),
    foldNamed,
 )
import Cardano.KERI.Deployment.Registry.KeySource (refuseTakenBundleOf)
import Cardano.KERI.Deployment.Registry.Provider (
    Counterpart (..),
    Openers (..),
    forCounterpart,
    koiosAccessOf,
    transliterateReports,
 )
import Cardano.KERI.Deployment.TransactionRuntime (renderTransactionId, transactionId)
import Cardano.Ledger.Api.Tx (bodyTxL)
import Cardano.Ledger.Api.Tx.Body (outputsTxBodyL)
import Cardano.Ledger.BaseTypes (TxIx (..))
import Cardano.Ledger.TxIn (TxIn (..))
import Control.Monad (forM_, when)
import Data.Aeson (Value, object, toJSON, (.=))
import Data.Foldable (toList)
import Data.IORef (newIORef, readIORef, writeIORef)
import Data.Text (Text)
import Data.Text qualified as T
import Lens.Micro ((^.))
import Singular.CLI.Failure (failWithFields)
import Singular.CLI.FlagGroup (Signer (..))
import Singular.CLI.Receipt (OutcomeClass (..))
import Singular.Registry.LedgerProvider (Asset)
import Singular.Registry.ProviderSettings (ProviderSettings (..))
import System.Exit (exitFailure)
import System.IO (Handle, hFlush, hPutStrLn, stderr, stdout)

-- | Everything @ckeri registry fold@ is given: the booked requests it folds, named with @--pending@; none named, Singular discovers them on the chain.
data RegistryFoldSettings = RegistryFoldSettings
    { rfBlueprint :: !FilePath
    , rfProvider :: !ProviderSettings
    , rfSigner :: !Signer
    , rfConfirmTimeout :: !(Maybe Int)
    , rfRegistry :: !Asset
    , rfPending :: ![Text]
    }
    deriving stock (Show, Eq)

{- | Fold the booked requests through Singular's write path, those named with @--pending@ or, when none is named, those Singular's discovery finds on the chain; the registry's state is rebuilt from the public history of
its state token and never supplied. The one output is Singular's receipt: the fold's transaction, its fee, the checkpoint outputs it delivered and
what it left.
-}
runRegistryFold :: RegistryFoldSettings -> IO ()
runRegistryFold = runRegistryFoldWith productionResolver productionWriter

-- | The fold command over the resolver and the write it is given: the packaged command is this with the production ones.
runRegistryFoldWith :: RegistryResolver -> RegistryWriter -> RegistryFoldSettings -> IO ()
runRegistryFoldWith resolver writer settings = do
    refuseTakenBundleOf "registry fold" (rfSigner settings)
    hPutStrLn stderr "ckeri: not for mainnet"
    pendings <- either dieZero pure (traverse (parseRequestReference . T.unpack) (rfPending settings))
    opened <- openSignerFor "fold" (rfProvider settings) (rfSigner settings)
    primary <- loadPrimaryBlueprint (rfBlueprint settings)
    (identity, record) <- resolveRegistryFor resolver "fold" (rfBlueprint settings) (koiosAccessOf (rfProvider settings) opened) primary (rfRegistry settings)
    let blueprint = primary
    writer "registry fold" opened (rfProvider settings) (rfConfirmTimeout settings) (rfRegistry settings) $ \koios runtime payer -> do
        outcome <-
            foldNamed
                koios{openedRuntime = runtime}
                (\_ -> pure ())
                NamedFoldInput
                    { namedBlueprint = blueprint
                    , namedIdentity = identity
                    , namedRecord = record
                    , namedPending = pendings
                    , namedPayer = payer
                    }
        case outcome of
            Left stop -> failWithFields ClientRefusal (unlines (renderNamedStop stop)) []
            Right done -> pure (namedDoneFields done)

-- | What a settled fold says as a receipt's fields: the transaction, what it paid, what it folded (the outputs of the fold are named, the checkpoint among them), what it skipped and what it left.
namedDoneFields :: NamedFoldDone -> [(Text, Value)]
namedDoneFields done =
    [ ("registry-state", toJSON ("rebuilt from the public history of its state token" :: String))
    , ("fold-transaction", toJSON (T.unpack (renderTransactionId (transactionId tx))))
    , ("fold-fee", toJSON (show (feeOf tx)))
    , ("left", toJSON (show (doneLeft done)))
    , ("folded", toJSON [object ["output" .= renderTxIn (foldedRef folded), "kind" .= foldedKind folded, "key" .= hex (foldedKeyBytes folded)] | folded <- doneFolded done])
    , ("skipped", toJSON [object ["output" .= renderTxIn ref, "reason" .= reason] | (ref, reason) <- doneSkipped done])
    ]
        <> [("fold-outputs", toJSON [renderTxIn (TxIn (transactionId tx) (TxIx index)) | (index, _) <- zip [0 ..] (toList (tx ^. bodyTxL . outputsTxBodyL))])]
  where
    tx = doneTransaction done

{- | Fold the booked requests, named with @--pending@ or discovered on the chain, over the openers given: the Koios one is the one used. The
registry's state is rebuilt from the public history of its state token and never supplied.
-}
runRegistryFoldOver :: (String -> IO ()) -> RegistryResolver -> Openers -> RegistryFoldSettings -> IO ()
runRegistryFoldOver errLine resolver openers settings = do
    refuseTakenBundleOf "registry fold" (rfSigner settings)
    transliterateReports
    hPutStrLn stderr "ckeri: not for mainnet"
    runFoldFromHistory errLine resolver openers settings

-- | Print what a fold reports as it happens, to a handle, each line flushed when written.
printFoldEvent :: Handle -> FoldEvent -> IO ()
printFoldEvent out = \case
    SnapshotChecked{eventRoot = root} -> do
        hPutStrLn out ("snapshot-root: " <> hex root)
        hFlush out
    FoldHandingOff{eventTransaction = txId} -> do
        hPutStrLn out ("handing fold " <> T.unpack (renderTransactionId txId) <> " to the node")
        hFlush out
    FoldSettled{eventTransaction = txId, eventHolding = holding, eventFee = fee} -> do
        hPutStrLn out ("fold-transaction: " <> T.unpack (renderTransactionId txId))
        hPutStrLn out ("checkpoint-output: " <> renderTxIn holding)
        hPutStrLn out ("fold-fee: " <> show fee)
        hFlush out

{- | What a fold that stopped tells the person running it: why, how far the transaction it signed
got, the registry state the node last confirmed, and that nothing is retried.
-}
renderFoldStopped :: FoldStopped -> [String]
renderFoldStopped stopped = map (forCounterpart TheNode) (renderFoldBody stopped <> [zeroSpend | null (stoppedFoldAttempt stopped)])

renderFoldBody :: FoldStopped -> [String]
renderFoldBody stopped
    | Just (Attempt _ (SettledOnChain _)) <- stoppedFoldAttempt stopped =
        [ "ckeri: registry fold settled; the command was cut short after that: " <> causeText
        ]
            <> details
    | otherwise =
        case stoppedCause stopped of
            FoldRefused refusal
                | landedNothing
                , isWindowRow refusal ->
                    ["ckeri: registry fold " <> phrase Command <> " at the window check: " <> renderRefusal refusal] <> waitHint refusal
                | landedNothing ->
                    ["ckeri: registry fold " <> phrase Command <> ", before any window check: " <> renderRefusal refusal]
            FoldRefused refusal -> ["ckeri: registry fold stopped, " <> phrase Command <> ": " <> renderRefusal refusal] <> details
            FoldNodeFailed message
                | Just _ <- stoppedFoldAttempt stopped -> [foldHandoffStage message] <> details
                | otherwise ->
                    ["ckeri: registry fold stopped, the node could not be read: " <> message]
            FoldTransaction failure
                | HandoffUnconfirmed _ message <- failure
                , Just _ <- stoppedFoldAttempt stopped ->
                    [foldHandoffStage message] <> details
                | otherwise ->
                    renderSubmitFailure "registry fold" "fold" False failure <> details
  where
    landedNothing = null (stoppedFoldAttempt stopped)
    isWindowRow = \case
        DeadlineReached{} -> True
        TimeEvidenceConflicts{} -> True
        NoFoldSlotRemains{} -> True
        NoIntervalYet{} -> True
        _ -> False
    -- nothing was spent: running the command again after the next block is possible
    waitHint = \case
        NoIntervalYet{} -> ["the command can be run again after the next block"]
        _ -> []
    causeText = case stoppedCause stopped of
        FoldNodeFailed message -> message
        other -> show other
    foldHandoffStage message =
        "ckeri: registry fold stopped at the handoff of the fold to the node: " <> message
    details =
        concat [attemptRows "fold" attempt | Just attempt <- [stoppedFoldAttempt stopped]]
            <> [ "node-confirmed-state: " <> renderTxIn ref <> maybe "" ((" root " <>) . hex) root
               | Just (ref, root) <- [stoppedConfirmed stopped]
               ]
            <> ["not retried: no transaction is sent again by this command"]

{- | The fold on a provider that serves public history: the registry's state is rebuilt from that
history, never supplied; the booked requests named with @--pending@, or found by Singular's discovery when none is named, are read and authenticated from their
public outputs; the batch, its validity window and its balance are public Singular's. A provider
that cannot give the whole history stops the command before anything is signed.
-}
runFoldFromHistory :: (String -> IO ()) -> RegistryResolver -> Openers -> RegistryFoldSettings -> IO ()
runFoldFromHistory errLine resolver openers settings = do
    pendings <- either dieZero pure (traverse (parseRequestReference . T.unpack) (rfPending settings))
    opened <- openSignerFor "fold" (rfProvider settings) (rfSigner settings)
    primary <- loadPrimaryBlueprint (rfBlueprint settings)
    (identity, record) <- resolveRegistryFor resolver "fold" (rfBlueprint settings) (koiosAccessOf (rfProvider settings) opened) primary (rfRegistry settings)
    let blueprint = primary
    putStrLn ("registry-state: rebuilt from the public history of its state token; requests " <> (if null pendings then "found by Singular's discovery on the chain" else "named: " <> show (length pendings)))
    hFlush stdout
    announced <- newIORef Nothing
    openersKoiosFold openers (koiosAccessOf (rfProvider settings) opened) $ \session payer -> do
        outcome <-
            foldNamed
                session
                (announceAttempt announced)
                NamedFoldInput
                    { namedBlueprint = blueprint
                    , namedIdentity = identity
                    , namedRecord = record
                    , namedPending = pendings
                    , namedPayer = payer
                    }
        case outcome of
            Left stop -> do
                mapM_ errLine (renderNamedStop stop)
                exitFailure
            Right done -> printNamedDone done
  where
    -- a signed transaction is announced to the person running the command once, before it is handed over
    announceAttempt announced = \case
        Attempt txId NotHandedToNode -> do
            before <- readIORef announced
            when (before /= Just txId) $ do
                writeIORef announced (Just txId)
                putStrLn ("handing fold " <> T.unpack (renderTransactionId txId) <> " to the provider")
                hFlush stdout
        _ -> pure ()

-- | What a settled fold says: the transaction, what it paid, what it folded, and what it left.
printNamedDone :: NamedFoldDone -> IO ()
printNamedDone done = do
    let tx = doneTransaction done
    putStrLn ("fold-transaction: " <> T.unpack (renderTransactionId (transactionId tx)))
    putStrLn ("fold-fee: " <> show (feeOf tx))
    forM_ (doneFolded done) $ \folded ->
        putStrLn ("folded: " <> renderTxIn (foldedRef folded) <> " " <> foldedKind folded <> " key " <> hex (foldedKeyBytes folded))
    forM_ (doneSkipped done) $ \(ref, reason) ->
        putStrLn ("skipped: " <> renderTxIn ref <> " " <> reason)
    putStrLn ("left: " <> show (doneLeft done))
    hFlush stdout

{- | What a fold that stopped tells the person running it: why, how far the transaction it signed
got, and that nothing is retried.
-}
renderNamedStop :: NamedFoldStop -> [String]
renderNamedStop =
    map (forCounterpart TheProvider) . \case
        NamedFilesRefused refusal ->
            ["ckeri: registry fold " <> phrase Command <> ", before anything was read of the registry: " <> renderRefusal refusal, zeroSpend]
        NamedReadFailed message ->
            ["ckeri: registry fold stopped, the node could not be read: " <> message, zeroSpend]
        NamedNotAcquired message ->
            ["ckeri: registry fold stopped, the chain could not be read as one session: " <> message, zeroSpend]
        NamedFoldRefused reason observed ->
            ["ckeri: registry fold refused before anything was submitted: " <> reason]
                <> [ "skipped: " <> renderTxIn ref <> " " <> why
                   | (ref, why) <- maybe [] fst observed
                   ]
                <> ["left: " <> show left | Just (_, left) <- [observed]]
                <> [zeroSpend]
        NamedTransaction failure attempt ->
            renderSubmitFailure "registry fold" "fold" False failure
                <> concat [attemptRows "fold" a | Just a <- [attempt]]
                <> ["not retried: no transaction is sent again by this command"]
                <> [zeroSpend | null attempt]
