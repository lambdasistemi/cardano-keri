{-# LANGUAGE LambdaCase #-}
{-# LANGUAGE RankNTypes #-}

{- |
Module      : Cardano.KERI.Deployment.Koios.Runtime
Description : The read side of the registry runtime: every read through a session of the provider

The reads of a registry runtime over a session of the latest chain state: the outputs at an address,
the outputs under exact references (one read of each), the protocol parameters, one observation of
the chain's time, and the evaluation of a transaction. Every read is the session's: the provider it
is a session of decides what answers it and how it fails. Nothing here submits, signs or waits for a transaction.
-}
module Cardano.KERI.Deployment.Koios.Runtime (
    SessionReads (..),
    SessionFailure (..),
    ProviderUnreadable (..),
    providerDown,
    providerOutage,
    sessionReads,
    overlayReads,
    wholeAnswers,
    Acquire,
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
import Cardano.Ledger.TxIn (TxIn (..))
import Cardano.Node.Client.Ledger (ConwayTx)
import Cardano.Node.Client.Provider (EvaluateTxResult)
import Control.Exception (Exception, SomeException, fromException, throwIO)
import Control.Monad (when, (>=>))
import Data.Aeson (Value (..), decodeStrict')
import Data.Char (isDigit)
import Data.Foldable (toList)
import Data.Map.Strict (Map)
import Data.Map.Strict qualified as Map
import Data.Maybe (isJust, listToMaybe)
import Data.Set (Set)
import Data.Set qualified as Set
import Data.Text qualified as T
import Lens.Micro ((^.))
import Singular.Provider.Koios.Client qualified as Client
import Singular.Registry.ChainedView (StagedTransaction, chainedSession)
import Singular.Registry.Evidence (Evidenced (..), NoWitness)
import Singular.Registry.LedgerProvider (AcquireFailure (..), HistoryFailure (..), OutputQuery (..), ReadFailure (..), Session (..), TipObservation (..))
import Singular.Registry.LocalEvaluation (EvaluationFailure)
import Singular.Registry.NetworkTime (NetworkTimeFailure)
import Singular.Registry.SessionServices (ServiceFailure (..), evaluateTx, observedHorizon, slotStart)

-- | The reads of a runtime over a session.
data SessionReads = SessionReads
    { readUtxosAt :: Addr -> IO [(TxIn, TxOut ConwayEra)]
    -- ^ every output the provider holds at an address
    , readOutputs :: Set TxIn -> IO (Map TxIn (TxOut ConwayEra))
    -- ^ the outputs the provider holds unspent under these references
    , readProtocolParameters :: IO (PParams ConwayEra)
    , readObservation :: IO Observation
    -- ^ the tip, the clock and the horizon, each read once
    , readEvaluation :: ConwayTx -> IO (EvaluateTxResult ConwayEra)
    -- ^ the units of every script purpose of a transaction, from facts read here
    }

-- | Why a read stopped, in Singular's terms where Singular decided it.
data SessionFailure
    = -- | the tip's block time and the start of the tip's slot in the pinned network time, in milliseconds
      TipTimeDisagrees !Integer !Integer
    | -- | an output the answer holds is at another address than the one asked: the output and the address it is at
      OutputAtAnotherAddress !TxIn !Addr
    | -- | the pinned network time refuses
      NetworkTimeRefused !NetworkTimeFailure
    | -- | the evaluation cannot start: an input is missing or conflicts
      EvaluationRefused !EvaluationFailure
    | -- | a session of the latest chain state could not be acquired
      ProviderNotAcquired !AcquireFailure
    | -- | a read of the session stopped with the failure Singular names
      ProviderReadFailed !ReadFailure
    deriving stock (Eq, Show)

instance Exception SessionFailure

{- | The provider could not be used, said in the words the derivation of a registry has always said it in: a read or the acquisition of a session failed at the
provider's backend. It is raised for that cause only; any other failure of a read keeps its own.
-}
newtype ProviderUnreadable = ProviderUnreadable String

instance Show ProviderUnreadable where
    show (ProviderUnreadable why) = "user error (" <> why <> ")"

instance Exception ProviderUnreadable

{- | Whether the failure of a call is the provider being unreachable, failing at its backend or unable to give the session asked for, and the words that say it: Singular's own backend failure of a read, of
the acquisition of a session or of a history, as it comes raw or through the failures of the sessions of this library, and the derivation's statement of it. A read
the provider refused because of its request limit says so in plain words; every other failure is said as it is shown. Every other failure of a call, the chain's own
answers among them (an output that is not there, a conflicting output, a time that disagrees), is not the provider being down. The acquisition of a session that fails
because the network differs from the one asked for, or because the provider does not support the point asked for, is the provider not giving the session: it is down
for the command that asked, whatever the reason.
-}
providerOutage :: SomeException -> Maybe String
providerOutage failure
    | Just sessionFailure <- fromException failure = case sessionFailure of
        ProviderReadFailed read' -> backendRead read'
        ProviderNotAcquired acquired -> backendAcquire acquired
        _ -> Nothing
    | Just read' <- fromException failure = backendRead read'
    | Just acquired <- fromException failure = backendAcquire acquired
    | Just history <- fromException failure = case history of
        HistoryReadFailure read' -> backendRead read'
        _ -> Nothing
    | Just (ProviderUnreadable _) <- fromException failure = said
    | otherwise = Nothing
  where
    said = Just (show failure)
    backendRead = \case
        BackendReadFailure reason
            | requestLimited reason -> Just "the provider refused the read because of its request limit"
            | otherwise -> said
        _ -> Nothing
    backendAcquire = \case
        AcquisitionReadFailure read' -> backendRead read'
        WrongNetwork{} -> said
        PointNotSupported{} -> said

{- | Whether the text of a backend failure is the client's failure whose reason is the request limit. Singular's provider hands a failed read over as text, the one rendering of the failure
('Client.publicFailure': the call, the attempts and the reason), so the text is read as that rendering: it states the call and the attempts, and its reason is the
rendering of the request limit, with or without the seconds the service asked to wait, and nothing else; a text that only quotes those words is not it.
-}
requestLimited :: T.Text -> Bool
requestLimited reason = case T.breakOn " reason=" reason of
    (stated, rest)
        | ["ClientFailure", call, attempts] <- T.words stated
        , "call=" `T.isPrefixOf` call
        , Just count <- T.stripPrefix "attempts=" attempts
        , not (T.null count) && T.all isDigit count ->
            limited (T.drop (T.length " reason=") rest)
    _ -> False
  where
    limited said = said == Client.publicReason (Client.RateLimited Nothing) || maybe False (\seconds -> said == Client.publicReason (Client.RateLimited (Just seconds))) (waitOf said)
    waitOf said =
        T.stripPrefix (Client.publicReason (Client.RateLimited Nothing) <> " ") said >>= \digits -> case reads (T.unpack digits) of
            [(seconds, "")] -> Just seconds
            _ -> Nothing

-- | Whether the failure of a call is the provider being down: 'providerOutage' says it.
providerDown :: SomeException -> Bool
providerDown = isJust . providerOutage

{- | The reads over the way to a session of the latest chain state, and a reading of the machine's clock in POSIX milliseconds. Every read is the
session's: the outputs at an address, the outputs under exact references, the protocol parameters, the observation and the evaluation of a
transaction.
-}
sessionReads :: Acquire -> IO Integer -> SessionReads
sessionReads acquire' clock =
    SessionReads
        { readUtxosAt = outputsAt acquire'
        , readOutputs = outputsOf acquire'
        , readProtocolParameters = acquire' (fact . protocolParameters)
        , readObservation = observe acquire' clock
        , readEvaluation = \tx -> acquire' (\session -> served (evaluateTx session tx))
        }

{- | The exact-reference read of a staged run: what the provider holds under the references, with the transactions the run has staged and not
sent laid over it. A staged transaction's outputs are readable by reference and the outputs its inputs spend are not. The other reads of a staged run
are the session's, which is chained over the same transactions.
-}
overlayReads :: IO [ConwayTx] -> SessionReads -> SessionReads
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

{- | The outputs under exact references: one read of each, in one session, in the order of the references. A reference the session names as missing is
absent from the answer (a spent output and one that never existed are not told apart, and neither is an output the provider names for a transaction that
lacks it); every other failure of a read stops the whole read.
-}
outputsOf :: Acquire -> Set TxIn -> IO (Map TxIn (TxOut ConwayEra))
outputsOf acquire' wanted
    | Set.null wanted = pure Map.empty
    | otherwise = acquire' $ \session -> Map.fromList . concat <$> traverse (live session) (Set.toAscList wanted)
  where
    live session reference =
        outputs session (AtTxIn reference) >>= \case
            Left (MissingOutput _) -> pure []
            Left failure -> throwIO (ProviderReadFailed failure)
            Right found -> pure (value found)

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
        let providerStart = toInteger (observedBlockTime tip) * 1_000
        when (providerStart /= start - start `mod` 1_000) (throwIO (TipTimeDisagrees providerStart start))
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
chainedOver stagedNow acquire' body = acquire' (chainedSession stagedNow >=> body)
