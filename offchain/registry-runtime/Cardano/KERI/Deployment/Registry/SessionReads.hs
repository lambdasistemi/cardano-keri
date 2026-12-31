{-# LANGUAGE LambdaCase #-}
{-# LANGUAGE RankNTypes #-}

{- |
Module      : Cardano.KERI.Deployment.Registry.SessionReads
Description : The read side of the registry runtime: every read through a session of the provider

The reads of a registry runtime over a session of the latest chain state: the outputs at an address,
the outputs under exact references (one read of each), the protocol parameters, one observation of
the chain's time, and the evaluation of a transaction. Every read is the session's: the provider it
is a session of decides what answers it and how it fails. Nothing here submits, signs or waits for a transaction.
-}
module Cardano.KERI.Deployment.Registry.SessionReads (
    SessionReads (..),
    SessionFailure (..),
    ProviderUnreadable (..),
    providerDown,
    providerOutage,
    readWords,
    readSaying,
    acquireSaying,
    failureWords,
    historyWords,
    historyWordsWith,
    quotedText,
    printable,
    acquireWords,
    spelledOutput,
    sessionReads,
    overlayReads,
    Acquire,
    chainedOver,
    checkingAddresses,
    served,
) where

import Cardano.KERI.Deployment.Registry.Chain (Observation (..))
import Cardano.KERI.Deployment.TransactionRuntime (renderTransactionId)
import Cardano.Ledger.Address (Addr)
import Cardano.Ledger.Api.Tx (bodyTxL, txIdTx)
import Cardano.Ledger.Api.Tx.Body (inputsTxBodyL, outputsTxBodyL)
import Cardano.Ledger.Api.Tx.Out (TxOut, addrTxOutL)
import Cardano.Ledger.BaseTypes (TxIx (..))
import Cardano.Ledger.Conway (ConwayEra)
import Cardano.Ledger.Core (PParams)
import Cardano.Ledger.TxIn (TxId, TxIn (..))
import Cardano.Node.Client.Ledger (ConwayTx)
import Cardano.Node.Client.Provider (EvaluateTxResult)
import Control.Exception (Exception (..), SomeException, fromException, throwIO)
import Control.Monad (when, (>=>))
import Data.Char (isPrint, showLitChar)
import Data.Foldable (toList)
import Data.List (intercalate)
import Data.Map.Strict (Map)
import Data.Map.Strict qualified as Map
import Data.Maybe (isJust)
import Data.Set (Set)
import Data.Set qualified as Set
import Data.Text qualified as T
import Lens.Micro ((^.))
import Singular.Registry.ChainedView (StagedTransaction (..), chainedSession)
import Singular.Registry.Evidence (Evidenced (..), NoWitness)
import Singular.Registry.LedgerProvider (AcquireFailure (..), HistoryFailure (..), Network (..), OutputQuery (..), ReadFailure (..), Session (..), TipObservation (..))
import Singular.Registry.LocalEvaluation (EvaluationFailure (..))
import Singular.Registry.NetworkTime (NetworkTimeFailure (..))
import Singular.Registry.SessionServices (ServiceFailure (..), evaluateTx, observedHorizon, slotStart)
import Singular.Registry.Wallet (bech32Address)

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
    , readForeseen :: [ConwayTx] -> ConwayTx -> IO (EvaluateTxResult ConwayEra)
    -- ^ the same, as if the transactions given, none of them sent, had landed in the order given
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

instance Exception SessionFailure where
    displayException = sessionWords

-- | A failure of a session of this library, said without the names of the program.
sessionWords :: SessionFailure -> String
sessionWords = \case
    TipTimeDisagrees block slot -> "the tip's block time (" <> show block <> ") and the start of its slot in the network time held (" <> show slot <> ") disagree, in milliseconds"
    OutputAtAnotherAddress ref address -> "the provider shows the output " <> spelledOutput ref <> " at " <> bech32Address address <> ", which is not the address asked"
    NetworkTimeRefused why -> readWords (NetworkTimeRefusal why)
    EvaluationRefused failure ->
        "the transaction cannot be evaluated: " <> case failure of
            MissingEvaluationInputs refs -> "the provider shows no output " <> intercalate ", " (map spelledOutput (toList refs))
            ConflictingEvaluationInput ref -> "the provider shows conflicting outputs for " <> spelledOutput ref
    ProviderNotAcquired acquired -> "no session of the chain was given: " <> acquireSaying acquired
    ProviderReadFailed read' -> readSaying read'

{- | What a failed read says where a command prints it: 'readWords', except that a text the provider's library wrote is announced and quoted
by 'quotedText', so that it cannot be taken for words of this program or write a line of its own.
-}
readSaying :: ReadFailure -> String
readSaying = \case
    BackendReadFailure why -> quotedText why
    failure -> readWords failure

-- | 'acquireWords', with a failed read said as 'readSaying' says it.
acquireSaying :: AcquireFailure -> String
acquireSaying = \case
    AcquisitionReadFailure failure -> readSaying failure
    failure -> acquireWords failure

{- | A failure that reached a command, in words: those of this library for its sessions and for Singular's failures of a read, of an acquisition
and of a history, and what the failure shows for any other.
-}
failureWords :: SomeException -> String
failureWords failure
    | Just session <- fromException failure = sessionWords session
    | Just read' <- fromException failure = readSaying read'
    | Just acquired <- fromException failure = acquireSaying acquired
    | Just history <- fromException failure = historyWords history
    | otherwise = show failure

{- | The provider could not be used, said in the words the derivation of a registry has always said it in: a read or the acquisition of a session failed at the
provider's backend. It is raised for that cause only; any other failure of a read keeps its own.
-}
newtype ProviderUnreadable = ProviderUnreadable String

instance Show ProviderUnreadable where
    show (ProviderUnreadable why) = "user error (" <> why <> ")"

instance Exception ProviderUnreadable

{- | Whether the failure of a call is the provider being unreachable, failing at its backend or unable to give the session asked for, and the words that say it: Singular's own backend failure of a read, of
the acquisition of a session or of a history, as it comes raw or through the failures of the sessions of this library, and the derivation's statement of it. A provider that gives a read as unavailable is down, and the words are 'readWords': what the failure may be, without what the service said. Every other failure of a call, the chain's own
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
    said = Just (failureWords failure)
    backendRead = \case
        BackendReadFailure _ -> said
        unanswered@ProviderUnavailable{} -> Just (readWords unanswered)
        _ -> Nothing
    backendAcquire = \case
        AcquisitionReadFailure read' -> backendRead read'
        WrongNetwork{} -> said
        PointNotSupported{} -> said

{- | What a failed read says. The words a service sent are kept out where the failure keeps them out. A read the provider gives as unavailable may be one it did not answer, one
it failed or one it refused, a key or a limit among the causes: which of these it was is not given, so all are said and none as what happened.
-}
readWords :: ReadFailure -> String
readWords = \case
    BackendReadFailure why -> T.unpack why
    ProviderUnavailable kept ->
        "the provider did not answer, failed, or refused the request (a wrong or expired key, or a request limit), and ckeri is not told which: \
        \check the address, the key and the service; anything it said is "
            <> show kept
    ReleasedSession _ -> "the session of the provider ended"
    MissingOutput ref -> "the provider shows no output " <> spelledOutput ref
    ConflictingOutput ref -> "the provider shows conflicting outputs for " <> spelledOutput ref
    NetworkTimeRefusal why -> "the network time was refused: " <> timeWords why
  where
    timeWords = \case
        UnknownTimeNetwork magic -> "no time data is held for network magic " <> show magic
        WrongTimeNetwork{} -> "the time data is of another network"
        TimeSourceMismatch why -> unusable (printable (T.unpack why))
        InvalidTimeGenesis why -> unusable (printable (T.unpack why))
        InvalidEraHistory why -> unusable (printable (T.unpack why))
        MissingTimeHorizon -> unusable "it gives no end of what it covers"
        TimePastHorizon{} -> outside
        SlotPastHorizon{} -> outside
        TimeBeforeHistory{} -> outside
        EraBeyondPinned{} -> outside
        WindowPastLedgerHorizon{} -> noTimeLeft
        WindowTooShort{} -> noTimeLeft
        HorizonWaitTimedOut{} -> "the chain's time does not reach far enough yet"
    unusable why = "the time data cannot be used: " <> why
    outside = "what was asked is outside what the time data covers"
    noTimeLeft = "no usable time is left between the chain's present and the end of what was asked"

{- | What a failed read of a history says to a command that reads. A text the provider's library wrote about a read, about its walk or about a
transaction is the only trace of what went wrong, so it is kept: it follows a sentence that is complete without it, quoted by 'quotedText'.
A failure of the provider's backend inside a history is always such a text, and whether the provider refused or was down is not said.
-}
historyWords :: HistoryFailure -> String
historyWords = historyWordsWith $ \case
    BackendReadFailure why -> "the history could not be read; " <> quotedText why
    failure -> readWords failure

-- | 'historyWords' with the words of a read that failed inside the history as given.
historyWordsWith :: (ReadFailure -> String) -> HistoryFailure -> String
historyWordsWith ofRead = \case
    HistoryReadFailure failure -> ofRead failure
    HistoryMaterialMismatch txId why -> "what was given for the transaction " <> named txId <> " does not match it; " <> quotedText why
    HistoryTransactionUnavailable txId -> "the provider does not supply the transaction " <> named txId
    HistoryWalkRefused why -> "the walk of the token's history was refused; " <> quotedText why
  where
    named :: TxId -> String
    named = T.unpack . renderTransactionId

-- | A text the provider's library wrote, quoted and announced as the history reader's.
quotedText :: T.Text -> String
quotedText text = "the history reader said: \"" <> printable (T.unpack text) <> "\""

{- | A text of another party as part of one printed line: a character that does not print, a line break or a terminal's control character among
them, is written as its escape.
-}
printable :: String -> String
printable = concatMap (\c -> if isPrint c then [c] else showLitChar c "")

-- | What a session that was not acquired says.
acquireWords :: AcquireFailure -> String
acquireWords = \case
    AcquisitionReadFailure failure -> readWords failure
    WrongNetwork (Network served') (Network asked) -> "it serves network " <> show served' <> ", not " <> show asked
    PointNotSupported _ -> "it does not serve the point asked for"

-- | An output as a person reads it: the transaction id, @#@ and the output's index.
spelledOutput :: TxIn -> String
spelledOutput (TxIn txId (TxIx index)) = T.unpack (renderTransactionId txId) <> "#" <> show index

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
        , readEvaluation = evaluatedOver acquire'
        , readForeseen = \kept -> evaluatedOver (chainedOver (pure (map unsent kept)) acquire')
        }
  where
    evaluatedOver :: Acquire -> ConwayTx -> IO (EvaluateTxResult ConwayEra)
    evaluatedOver reached tx = reached (\session -> served (evaluateTx session tx))

{- | A transaction built and not sent, as Singular's chained view takes it. The view answers output reads from the body alone; the resolved inputs
it also records serve only the walk of a token's history, which no evaluation reads.
-}
unsent :: ConwayTx -> StagedTransaction
unsent body = StagedTransaction{stagedBody = body, stagedSpentOutputs = [], stagedReferenceOutputs = []}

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
