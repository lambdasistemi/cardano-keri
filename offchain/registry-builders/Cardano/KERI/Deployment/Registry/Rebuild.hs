{-# LANGUAGE LambdaCase #-}
{-# LANGUAGE OverloadedStrings #-}
{-# LANGUAGE ScopedTypeVariables #-}

{- |
Module      : Cardano.KERI.Deployment.Registry.Rebuild
Description : A body whose validity window closed is built again from the tip, at most twice

A write that signs in the run hands each body it builds to Singular's submit core, which ends the wait for a body whose
validity window closed, with no block taking it, as a typed failure ('WaitFailure' of the session confirmation, with the time
the window was seen to close). Singular words that end as: not on the chain, nothing spent by it. Such a body can never
land, so the step that built it runs again from its start: the tip, the wallet and the window are read afresh, and the body
that results is handed in its place. A body is rebuilt at most twice; a third closed window ends the run as it does without
this module. A run that only stages its bodies hands none over and never reaches this.
-}
module Cardano.KERI.Deployment.Registry.Rebuild (
    rebuildLimit,
    ClosedWindowEnd (..),
    endOf,
    Inclusion (..),
    inclusionOf,
    shownOffChain,
    keepsInputs,
    Decision (..),
    decide,
    closedWindowOf,
    rebuildingExpired,
    rebuildingStep,
    renderRebuilt,
    rebuiltValue,
    rebuildsField,
) where

import Cardano.KERI.Deployment.Registry.Chain (Rebuilt (..), RegistryRuntime (..), WriteStopped (..))
import Cardano.KERI.Deployment.TransactionRuntime (renderTransactionId, transactionId)
import Cardano.Ledger.Address (Addr (..))
import Cardano.Ledger.Allegra.Scripts (ValidityInterval (..))
import Cardano.Ledger.Api.Tx (bodyTxL, txIdTx)
import Cardano.Ledger.Api.Tx.Body (collateralInputsTxBodyL, inputsTxBodyL, vldtTxBodyL)
import Cardano.Ledger.Api.Tx.Out (TxOut, addrTxOutL)
import Cardano.Ledger.BaseTypes (StrictMaybe (..), TxIx (..))
import Cardano.Ledger.Conway (ConwayEra)
import Cardano.Ledger.Credential (Credential (..))
import Cardano.Ledger.TxIn (TxIn (..))
import Cardano.Node.Client.Ledger (ConwayTx)
import Cardano.Node.Client.Provider (SlotNo (..))
import Control.Exception (Exception (..), SomeAsyncException, SomeException, catch, fromException, throwIO, toException, try)
import Control.Monad (forM_, unless, when)
import Data.Aeson (Value (..), object, (.=))
import Data.IORef (newIORef, readIORef, writeIORef)
import Data.Map.Strict (Map)
import Data.Map.Strict qualified as Map
import Data.Maybe (isJust, isNothing)
import Data.Set (Set)
import Data.Set qualified as Set
import Data.Text (Text)
import Data.Text qualified as T
import Lens.Micro ((^.))
import Singular.Registry.WaitTypes (WaitFailure (..), WaitStage (..))

-- | How many times one body is rebuilt: the third closed window ends the run.
rebuildLimit :: Int
rebuildLimit = 2

-- | What the end of a step makes of a failure: the step runs again, or the failure stands.
data Decision = Rebuild | Stop
    deriving stock (Eq, Show)

{- | The typed failure of a body whose validity window closed with no block taking it, when a failure is that, whether Singular's write let it out as it
is or this program's write path carried it as the stop of a write. Every other wait that gave up, and every other failure, may have left the body on the chain.
-}
closedWindowOf :: SomeException -> Maybe WaitFailure
closedWindowOf failure = case fromException failure of
    Just (WriteStopped inner) -> closedWindowOf inner
    Nothing -> case fromException failure of
        Just waited
            | waitStage waited == SessionConfirmationWait && isJust (waitClosedAt waited) -> Just waited
        _ -> Nothing

-- | Rebuild a body that has been rebuilt this many times when its window closed again; stop at the limit and at any other failure.
decide :: Int -> SomeException -> Decision
decide rebuilt failure
    | isJust (closedWindowOf failure) && rebuilt < rebuildLimit = Rebuild
    | otherwise = Stop

{- | The end of a step whose body's validity window closed and which was not rebuilt: the limit was reached, or the body could not be shown to be off the chain, or its inputs
are no longer all unspent. It is thrown in place of the failure of the wait, and carries that failure and what the fresh view of the chain showed, so that the words that end the run
say only what was established.
-}
data ClosedWindowEnd = ClosedWindowEnd
    { closedWaited :: !WaitFailure
    -- ^ the wait that ended with the window closed
    , closedShownOffChain :: !Bool
    {- ^ whether a fresh view shows the body is not on the chain: an input it spends is still unspent and its first output is not live. False when
    an input is spent, when the view could not be read, and when a body built again failed in a way that leaves the expired one's fate open
    -}
    , closedAgain :: !(Maybe String)
    -- ^ what a body built again stopped on before the run ended on the expired one, when that is how it ended
    }
    deriving stock (Show)

instance Exception ClosedWindowEnd

-- | The end of a step that closed its window, when a failure is that.
endOf :: SomeException -> Maybe ClosedWindowEnd
endOf failure = case fromException failure of
    Just (WriteStopped inner) -> endOf inner
    Nothing -> fromException failure

-- | What one view shows about whether a transaction is on its chain.
data Inclusion
    = -- | its first output is live
      OnChain
    | -- | these inputs it spends are live: it is not on the chain
      OffChain [TxIn]
    | -- | neither its first output nor any input it spends is live
      Undetermined
    deriving stock (Eq, Show)

-- | The inclusion of a transaction, given the outputs live at a view, its first output and the inputs it spends.
inclusionOf :: Set TxIn -> TxIn -> [TxIn] -> Inclusion
inclusionOf live out0 spent
    | out0 `Set.member` live = OnChain
    | otherwise = case filter (`Set.member` live) spent of
        [] -> Undetermined
        found -> OffChain found

-- | Whether a view of the chain shows a body off it: some input it spends is unspent and its first output is not.
shownOffChain :: Inclusion -> Bool
shownOffChain = \case
    OffChain _ -> True
    _ -> False

-- | Whether a view shows a body off the chain with every input it spends still unspent, so that a body built again can spend the same ones.
keepsInputs :: Set TxIn -> Inclusion -> Bool
keepsInputs spent = \case
    OffChain found -> Set.fromList found == spent
    _ -> False

{- | Run a step that hands one body to the write path of the command, and run it again from its start when the window of that body closed (see 'decide'). The step is given the runtime
to use, which reports the rebuild as the rebuilt body is about to be handed over. A body is built again only when a fresh view shows it off the chain with every input it spends
unspent ('keepsInputs'), and the body built again is given the wallet outputs of the one it replaces and no others, so that it spends the same inputs and a body that lands late
cannot be followed by a second one that also lands. A staged run is left as it is.

A step hands one body or fails. The view that showed the expired body off the chain may have been behind the chain, so a step run again that fails before it hands a body over,
or whose body fails while the expired one shows on the chain, ends on the expired body as one that may be on the chain: what the second run met (an input gone, funds short)
may be what the expired body did when it landed, and says nothing of nothing having been spent.
-}
rebuildingExpired :: RegistryRuntime -> Text -> (RegistryRuntime -> IO a) -> IO a
rebuildingExpired = rebuilding (const Nothing)

-- | 'rebuildingExpired' for a step that answers its own failure as a value, which is kept when the run ends on the expired body instead.
rebuildingStep :: (Show failure) => RegistryRuntime -> Text -> (RegistryRuntime -> IO (Either failure a)) -> IO (Either failure a)
rebuildingStep = rebuilding (either (Just . show) (const Nothing))

-- | 'rebuildingExpired', told how to read the failure a step answers as a value.
rebuilding :: (a -> Maybe String) -> RegistryRuntime -> Text -> (RegistryRuntime -> IO a) -> IO a
rebuilding answered rt step run
    | rtStaged rt = run rt
    | otherwise = attempt rt 0 Nothing
  where
    attempt base done gone = do
        lastHanded <- newIORef Nothing
        said <- newIORef (isNothing gone)
        let replacing expired waited tx =
                Rebuilt
                    { rebuiltStep = step
                    , rebuiltCount = done
                    , rebuiltExpired = waitTxId waited
                    , rebuiltSent = transactionId tx
                    , rebuiltClosedAtMs = waitClosedAt waited
                    , rebuiltExpiredBefore = upperOf expired
                    , rebuiltSentBefore = upperOf tx
                    , rebuiltFailed = False
                    }
            handing name tx = do
                -- a body built again spends what the expired one spent, or it is not handed: one that shared no input with it could land beside it
                forM_ gone $ \(expired, waited) ->
                    unless (tx'inputs tx == tx'inputs expired) $ throwIO (ClosedWindowEnd waited True Nothing)
                writeIORef lastHanded (Just tx)
                alreadySaid <- readIORef said
                unless alreadySaid $
                    forM_ gone $ \(expired, waited) -> do
                        writeIORef said True
                        rtRebuilt rt (replacing expired waited tx)
                rtSettle rt name tx `catch` \(failure :: SomeException) -> do
                    forM_ gone $ \(expired, waited) ->
                        unless (cancels failure || isJust (closedWindowOf failure)) $ do
                            view <- standing rt expired
                            when (fmap fst view == Just OnChain) $ throwIO (ClosedWindowEnd waited False (Just (displayException failure)))
                            rtRebuilt rt (replacing expired waited tx){rebuiltFailed = True}
                    throwIO failure
        outcome <- try (run base{rtSettle = handing})
        handed <- readIORef lastHanded
        forM_ gone $ \(_, waited) ->
            when (isNothing handed && leavesOpen outcome) $
                -- carried as a stop of the write path, so that the handlers of the step do not take it for a failed call of the node
                throwIO (WriteStopped (toException (ClosedWindowEnd waited False (either (Just . show) answered outcome))))
        case outcome of
            Right result -> pure result
            Left (failure :: SomeException) -> case closedWindowOf failure of
                Nothing -> throwIO failure
                Just waited ->
                    readIORef lastHanded >>= \case
                        Nothing -> throwIO failure
                        Just expired -> do
                            view <- standing rt expired
                            let inclusion = fst <$> view
                                spent = tx'inputs expired
                            if decide done failure == Rebuild && maybe False (keepsInputs spent) inclusion
                                then attempt (pinned expired (maybe Map.empty snd view) base) (done + 1) (Just (expired, waited))
                                else throwIO (asStoppedBy failure (ClosedWindowEnd waited (maybe False shownOffChain inclusion) Nothing))

-- | Whether a step that handed nothing over leaves the expired body's fate unsaid: not when it was cancelled, and not when it already ended on a closed window.
leavesOpen :: Either SomeException a -> Bool
leavesOpen = either (\failure -> not (cancels failure) && isNothing (endOf failure)) (const True)

-- | Whether a failure is the process or the thread being stopped.
cancels :: SomeException -> Bool
cancels failure = isJust (fromException failure :: Maybe SomeAsyncException)

-- | The end of a step carried as its failure was: a stop of the write path stays one, so that the handlers of the step let it pass untouched as they did the failure.
asStoppedBy :: SomeException -> ClosedWindowEnd -> SomeException
asStoppedBy failure end = case fromException failure of
    Just (WriteStopped _) -> toException (WriteStopped (toException end))
    Nothing -> toException end

-- | The inputs a body spends.
tx'inputs :: ConwayTx -> Set TxIn
tx'inputs tx = tx ^. bodyTxL . inputsTxBodyL

{- | What a fresh view of the chain shows of a body: the classification of its first output and the inputs it spends ('inclusionOf'), and the outputs that are live of them. Nothing
when the view could not be read.
-}
standing :: RegistryRuntime -> ConwayTx -> IO (Maybe (Inclusion, Map TxIn (TxOut ConwayEra)))
standing rt tx = do
    let spent = tx'inputs tx
        out0 = TxIn (txIdTx tx) (TxIx 0)
    try (rtOutputs rt (Set.insert out0 spent)) >>= \case
        Right live -> pure (Just (inclusionOf (Map.keysSet live) out0 (Set.toList spent), live))
        Left (failure :: SomeException)
            | cancels failure -> throwIO failure
            | otherwise -> pure Nothing

{- | The runtime that answers a read of the wallet with the outputs the expired body spent or put up as collateral, and the rest of what the node holds as it is: the wallet is
every address the expired body spent from that a key controls. A larger output that arrived since is not chosen.
-}
pinned :: ConwayTx -> Map TxIn (TxOut ConwayEra) -> RegistryRuntime -> RegistryRuntime
pinned expired live rt = rt{rtUtxosAt = \address -> filter (keeps address) <$> rtUtxosAt rt address}
  where
    allowed = tx'inputs expired <> (expired ^. bodyTxL . collateralInputsTxBodyL)
    wallets = Set.fromList [address | out <- Map.elems live, let address = out ^. addrTxOutL, controlledByKey address]
    controlledByKey = \case
        Addr _ (KeyHashObj _) _ -> True
        _ -> False
    keeps address (ref, _) = not (address `Set.member` wallets) || ref `Set.member` allowed

-- | The slot a body is valid before (the exclusive upper bound of its validity interval), when it has one.
upperOf :: ConwayTx -> Maybe Integer
upperOf tx = case invalidHereafter (tx ^. bodyTxL . vldtTxBodyL) of
    SJust (SlotNo upper) -> Just (toInteger upper)
    SNothing -> Nothing

-- | The line a rebuild makes at the terminal: the step, the window that closed, the body and the new window.
renderRebuilt :: Rebuilt -> String
renderRebuilt r =
    "ckeri: "
        <> T.unpack (rebuiltStep r)
        <> ": the validity window of "
        <> T.unpack (renderTransactionId (rebuiltExpired r))
        <> " closed"
        <> maybe "" (\slot -> " (it was valid before slot " <> show slot <> ")") (rebuiltExpiredBefore r)
        <> " with nothing of it on the chain; rebuilt from the tip ("
        <> show (rebuiltCount r)
        <> " of "
        <> show rebuildLimit
        <> ") as "
        <> T.unpack (renderTransactionId (rebuiltSent r))
        <> maybe "" (\slot -> ", valid before slot " <> show slot) (rebuiltSentBefore r)

-- | One rebuild as a receipt value.
rebuiltValue :: Rebuilt -> Value
rebuiltValue r =
    object $
        [ "step" .= rebuiltStep r
        , "count" .= rebuiltCount r
        , "expired" .= renderTransactionId (rebuiltExpired r)
        , "sent" .= renderTransactionId (rebuiltSent r)
        ]
            <> ["closed-at-ms" .= ms | Just ms <- [rebuiltClosedAtMs r]]
            <> ["expired-valid-before-slot" .= slot | Just slot <- [rebuiltExpiredBefore r]]
            <> ["sent-valid-before-slot" .= slot | Just slot <- [rebuiltSentBefore r]]

-- | The receipt field that names the rebuilds of a run, none when nothing was rebuilt: a run with no closed window has the receipt it always had.
rebuildsField :: [Rebuilt] -> [(Text, Value)]
rebuildsField = \case
    [] -> []
    rebuilt -> [("rebuilds", Array (foldMap (pure . rebuiltValue) rebuilt))]
