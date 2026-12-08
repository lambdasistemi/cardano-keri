{-# LANGUAGE LambdaCase #-}
{-# LANGUAGE RankNTypes #-}

{- |
Module      : Cardano.KERI.Deployment.Koios.Runtime
Description : The read side of the Koios instance of 'RegistryRuntime'

The reads of a registry runtime over Koios: the outputs at an address, the
outputs under exact references, the protocol parameters, one observation of
the chain's time, and the evaluation of a transaction. Every call goes through
Singular's Koios client, which pages and decodes an answer whole or stops with
one named failure; time and evaluation use Singular's network time and local
evaluation. Nothing here submits, signs or waits for a transaction.
-}
module Cardano.KERI.Deployment.Koios.Runtime (
    KoiosReads (..),
    KoiosFailure (..),
    koiosReads,
    overlayReads,
    wholeAnswers,
    Acquire,
    tipSlotOver,
    chainedOver,
    checkingAddresses,
) where

import Cardano.KERI.Deployment.Registry.Chain (Observation (..))
import Cardano.Ledger.Address (Addr)
import Cardano.Ledger.Api.Tx (bodyTxL, txIdTx)
import Cardano.Ledger.Api.Tx.Body (inputsTxBodyL, outputsTxBodyL)
import Cardano.Ledger.Api.Tx.Out (TxOut, addrTxOutL)
import Cardano.Ledger.BaseTypes (TxIx (..))
import Cardano.Ledger.Conway (ConwayEra)
import Cardano.Ledger.Core (PParams)
import Cardano.Ledger.TxIn (TxId, TxIn (..))
import Cardano.Node.Client.Ledger (ConwayTx)
import Cardano.Node.Client.Provider (EvaluateTxResult, SlotNo)
import Control.Exception (Exception, throwIO)
import Control.Monad (forM_, unless, when)
import Data.Aeson (Value (..), decodeStrict')
import Data.Containers.ListUtils (nubOrd)
import Data.Foldable (toList)
import Data.List.NonEmpty qualified as NE
import Data.Map.Strict (Map)
import Data.Map.Strict qualified as Map
import Data.Maybe (listToMaybe)
import Data.Set (Set)
import Data.Set qualified as Set
import Data.Text qualified as T
import Lens.Micro ((^.))
import Singular.Provider.Koios.Client (ClientFailure, Koios (..))
import Singular.Provider.Koios.Client qualified as Client
import Singular.Provider.Koios.Wire qualified as Wire
import Singular.Registry.ChainedView (StagedTransaction, chainedSession)
import Singular.Registry.Evidence (Evidenced (..), NoWitness)
import Singular.Registry.LedgerProvider (AcquireFailure, OutputQuery (..), ReadFailure, Session (..), TipObservation (..))
import Singular.Registry.LocalEvaluation (EvaluationFailure)
import Singular.Registry.NetworkTime (NetworkTimeFailure)
import Singular.Registry.SessionServices (ServiceFailure (..), evaluateTx, observedHorizon, slotStart)

-- | The reads of a runtime over Koios.
data KoiosReads = KoiosReads
    { readUtxosAt :: Addr -> IO [(TxIn, TxOut ConwayEra)]
    -- ^ every output Koios holds at an address
    , readOutputs :: Set TxIn -> IO (Map TxIn (TxOut ConwayEra))
    -- ^ the outputs Koios holds unspent under these references
    , readProtocolParameters :: IO (PParams ConwayEra)
    , readObservation :: IO Observation
    -- ^ the tip, the clock and the horizon, each read once
    , readEvaluation :: ConwayTx -> IO (EvaluateTxResult ConwayEra)
    -- ^ the units of every script purpose of a transaction, from facts read here
    }

-- | Why a read stopped, in Singular's terms where Singular decided it.
data KoiosFailure
    = -- | a call of the client stopped, with its class
      KoiosCallFailed !ClientFailure
    | -- | Koios names an unspent reference and its transaction has no such output
      OutputMissingFromTransaction !TxIn
    | -- | the tip's block time and the start of the tip's slot in the pinned network time, in milliseconds
      TipTimeDisagrees !Integer !Integer
    | -- | an output the answer holds is at another address than the one asked: the output and the address it is at
      OutputAtAnotherAddress !TxIn !Addr
    | -- | the spent-or-not answer states one reference both spent and unspent
      ContradictorySpentStatus !TxIn
    | -- | the spent-or-not answer names a reference that was not asked
      UnaskedReference !TxIn
    | -- | the answer for a transaction holds an output of another one: the transaction asked and the output
      OutputOfAnotherTransaction !TxId !TxIn
    | -- | the pinned network time refuses
      NetworkTimeRefused !NetworkTimeFailure
    | -- | the evaluation cannot start: an input is missing or conflicts
      EvaluationRefused !EvaluationFailure
    | -- | a session of the latest chain state could not be acquired
      ProviderNotAcquired !AcquireFailure
    | -- | a read of the session stopped with the failure Singular names
      ProviderReadFailed !ReadFailure
    deriving stock (Eq, Show)

instance Exception KoiosFailure

{- | The reads over a client and the way to a session of the latest chain state, and a reading of the machine's clock in POSIX milliseconds. The
outputs at an address, the protocol parameters, the observation and the evaluation of a transaction are the session's; the outputs under exact
references are the client's own.
-}
koiosReads :: Koios IO -> Acquire -> IO Integer -> KoiosReads
koiosReads given acquire' clock =
    KoiosReads
        { readUtxosAt = outputsAt acquire'
        , readOutputs = outputsUnder client
        , readProtocolParameters = acquire' (fact . protocolParameters)
        , readObservation = observe acquire' clock
        , readEvaluation = \tx -> acquire' (\session -> served (evaluateTx session tx))
        }
  where
    client = given{Client.koiosTransport = wholeAnswers (Client.koiosTransport given)}

{- | The exact-reference read of a staged run: what the provider holds under the references, with the transactions the run has staged and not
sent laid over it. A staged transaction's outputs are readable by reference and the outputs its inputs spend are not. The other reads of a staged run
are the session's, which is chained over the same transactions.
-}
overlayReads :: IO [ConwayTx] -> KoiosReads -> KoiosReads
overlayReads staged base =
    base
        { readOutputs = \references -> do
            txs <- staged
            let (made, spent) = laid txs
                fromRun = Map.restrictKeys made references `Map.withoutKeys` spent
            chain <- readOutputs base (references `Set.difference` Map.keysSet made)
            pure (Map.union fromRun (chain `Map.withoutKeys` spent))
        }
  where
    -- the outputs the staged transactions make and the references their inputs spend
    laid txs =
        ( Map.fromList
            [ (TxIn (txIdTx tx) (TxIx index), out)
            | tx <- txs
            , (index, out) <- zip [0 ..] (toList (tx ^. bodyTxL . outputsTxBodyL))
            ]
        , Set.fromList [ref | tx <- txs, ref <- toList (tx ^. bodyTxL . inputsTxBodyL)]
        )

answered :: IO (Either ClientFailure a) -> IO a
answered call = call >>= either (throwIO . KoiosCallFailed) pure

{- | An unpaged answer that signals it is partial is refused. The client checks
the range of every page it asks for and no more, so a partial answer to a call it
does not page would pass as a whole one. Signals: the status 206; a range that
starts after the first row; a range that ends before the rows the answer holds,
or after them; a total the answer states and does not hold. The refusal is the
client's own for an answer cut off. A range that states no total is an ordinary
complete answer.
-}
wholeAnswers :: Client.Transport IO -> Client.Transport IO
wholeAnswers transport = Client.Transport $ \raw -> do
    exchanged <- Client.exchange transport raw
    pure $ case Client.exchangeResult exchanged of
        Right answer
            | not (any ((== "offset") . fst) (Client.rawQuery raw))
            , Just why <- partialBecause answer ->
                exchanged{Client.exchangeResult = Left (Client.BodyCutOff why)}
        _ -> exchanged

partialBecause :: Client.Answer -> Maybe T.Text
partialBecause answer = listToMaybe (status <> start <> end <> total)
  where
    status = ["the service answers 206, partial content" | Client.answerStatus answer == 206]
    (spanText, totalText) =
        maybe ("", "") (fmap (T.drop 1) . T.breakOn "/") (lookup "content-range" (Client.answerHeaders answer))
    bounds = case T.breakOn "-" spanText of
        (from, dash) | not (T.null dash) -> (,) <$> number from <*> number (T.drop 1 dash)
        _ -> Nothing
    held = case decodeStrict' (Client.answerBody answer) of
        Just (Array rows) -> Just (toInteger (length rows))
        _ -> Nothing
    start = ["the range starts at row " <> shown from | Just (from, _) <- [bounds], from /= 0]
    end =
        [ "the range ends at row " <> shown to <> " and the answer holds " <> shown n <> " rows"
        | Just (from, to) <- [bounds]
        , Just n <- [held]
        , to - from + 1 /= n
        ]
    total =
        [ "the answer states " <> shown stated <> " rows and holds " <> shown n
        | Just stated <- [number totalText]
        , Just n <- [held]
        , stated /= n
        ]
    number text = case reads (T.unpack (T.strip text)) of
        [(n, "")] -> Just (n :: Integer)
        _ -> Nothing
    shown = T.pack . show

{- | Every output at an address, as the session answers: sorted by output reference. The answer is the session's own: the check that every output is at
the address asked is made where the provider answers ('checkingAddresses'), so it sees every row, including one an earlier staged transaction spends.
-}
outputsAt :: Acquire -> Addr -> IO [(TxIn, TxOut ConwayEra)]
outputsAt acquire' address = acquire' (\session -> fact (outputs session (AtAddress address)))

{- | A session whose answer to an address query is refused by name when it holds an output at another address than the one asked: the outputs are the
ones the caller will spend from. Applied to the provider's session, under any view laid over it.
-}
checkingAddresses :: Session NoWitness IO -> Session NoWitness IO
checkingAddresses session =
    session
        { outputs = \query -> do
            reply <- outputs session query
            case (query, reply) of
                (AtAddress address, Right found) ->
                    case [(reference, output ^. addrTxOutL) | (reference, output) <- value found, output ^. addrTxOutL /= address] of
                        (reference, elsewhere) : _ -> throwIO (OutputAtAnotherAddress reference elsewhere)
                        [] -> pure ()
                _ -> pure ()
            pure reply
        }

{- | The outputs under references, whole or refused. One call says which are
unspent, one more gives the outputs of the transactions that made them. A row
for a reference that was not asked, a reference stated both spent and unspent,
an output the answer for a transaction does not place in that transaction and an
unspent reference with no output all refuse the read.
-}
outputsUnder :: Koios IO -> Set TxIn -> IO (Map TxIn (TxOut ConwayEra))
outputsUnder client wanted = case NE.nonEmpty (Set.toAscList wanted) of
    Nothing -> pure Map.empty
    Just references -> do
        rows <- answered (Client.utxoInfo client references)
        forM_ rows $ \row ->
            unless (Wire.utxoInfoReference row `Set.member` wanted) $
                throwIO (UnaskedReference (Wire.utxoInfoReference row))
        let statuses = Map.fromListWith (<>) [(Wire.utxoInfoReference row, [Wire.utxoInfoSpent row]) | row <- rows]
        forM_ (Map.toAscList statuses) $ \(reference, stated) ->
            when (or stated && not (and stated)) $
                throwIO (ContradictorySpentStatus reference)
        let unspent = Map.keys (Map.filter (not . or) statuses)
        case NE.nonEmpty (nubOrd [producer | TxIn producer _ <- unspent]) of
            Nothing -> pure Map.empty
            Just producers -> do
                transactions <- answered (Client.txInfo client (NE.toList producers))
                forM_ transactions $ \transaction ->
                    forM_ (Wire.txInfoOutputs transaction) $ \(reference@(TxIn producer _), _) ->
                        when (producer /= Wire.txInfoId transaction) $
                            throwIO (OutputOfAnotherTransaction (Wire.txInfoId transaction) reference)
                let made = Map.fromList (concatMap Wire.txInfoOutputs transactions)
                Map.fromList
                    <$> traverse
                        ( \reference -> case Map.lookup reference made of
                            Just output -> pure (reference, output)
                            Nothing -> throwIO (OutputMissingFromTransaction reference)
                        )
                        unspent

{- | One observation: the machine's clock is read first and once, then one session of the latest chain state gives the
tip, every slot start and the horizon, the last two from the session's pinned network time. The tip's block time, which a
provider states in whole seconds, must be the second the start of its slot falls in there: the slot's start itself where
slots last whole seconds, and the whole second before it where they are shorter. A slot lasts until the next one starts, so
its length is its own at an era boundary too. The horizon is the last slot the ledger converts: the network time's horizon
is the first it does not.
-}
observe :: Acquire -> IO Integer -> IO Observation
observe acquire' clock = do
    now <- clock
    acquire' $ \session -> do
        tip <- fact (tipObservation session)
        let slot = observedSlot tip
        start <- served (slotStart session slot)
        next <- served (slotStart session (slot + 1))
        let koiosStart = toInteger (observedBlockTime tip) * 1_000
        when (koiosStart /= start - start `mod` 1_000) (throwIO (TipTimeDisagrees koiosStart start))
        horizon <- served (observedHorizon session slot)
        pure
            Observation
                { obsTipSlot = slot
                , obsTipStartMs = start
                , obsSlotLengthMs = next - start
                , obsClockMs = now
                , obsHorizonSlot = horizon - 1
                }

-- | A session of the latest chain state, for the length of the action; one that cannot be acquired stops the read.
type Acquire = forall a. (Session NoWitness IO -> IO a) -> IO a

-- | What the session states, or the failure it names.
fact :: IO (Either ReadFailure (Evidenced NoWitness a)) -> IO a
fact = (>>= either (throwIO . ProviderReadFailed) (pure . value))

-- | The slot of the tip of the latest chain state.
tipSlotOver :: Acquire -> IO SlotNo
tipSlotOver acquire' = acquire' (fmap observedSlot . fact . tipObservation)

-- | What a service of the session states, or the failure it names, as the failure of the read.
served :: IO (Either ServiceFailure a) -> IO a
served read' =
    read' >>= \case
        Left (ServiceTimeFailure failure) -> throwIO (NetworkTimeRefused failure)
        Left (ServiceReadFailure failure) -> throwIO (ProviderReadFailed failure)
        Left (ServiceEvaluationFailure failure) -> throwIO (EvaluationRefused failure)
        Right value' -> pure value'

{- | The way to a session with the transactions a staged run holds laid over it: a read of an output one of them spends is the chain's answer to a spent
reference, and the outputs they make are read as if they were on the chain. Singular's own staged run records the transactions it holds.
-}
chainedOver :: IO [StagedTransaction] -> Acquire -> Acquire
chainedOver stagedNow acquire' body = acquire' (\session -> chainedSession stagedNow session >>= body)
