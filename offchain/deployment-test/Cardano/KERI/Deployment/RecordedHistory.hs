{-# LANGUAGE LambdaCase #-}
{-# LANGUAGE OverloadedStrings #-}
{-# LANGUAGE TypeApplications #-}

{- |
Module      : Cardano.KERI.Deployment.RecordedHistory
Description : The transactions a chain accepted, served as the path of a token

A ledger-provider session whose only answer is the path of a token. It is
made from the transactions a test chain accepted, each resolved against the
outputs live before it, so the replay reads what a provider's path read gives
it: complete transaction bytes, the
outputs they spent and created, and their validity. Every other read refuses
by name: a replay that asked for more than the history would say so.

This is a component fixture. It establishes what the replay and its caller do
with those bytes; it is not the connected journey.
-}
module Cardano.KERI.Deployment.RecordedHistory (
    recordedSteps,
    recordedSession,
    archiveOf,
    failingSession,
    refusing,
    countingPaths,
    deliveringRegardless,
    outputsSession,
    singularIdentityOf,
    touchesToken,
    withFoldRedeemer,
    withMintRedeemer,
    terminatingFold,
) where

import Cardano.KERI.AID.Application (RegistryIdentity (..))
import Cardano.Ledger.Alonzo.Scripts (AsIx (..))
import Cardano.Ledger.Alonzo.Tx (IsValid (..))
import Cardano.Ledger.Alonzo.TxWits (Redeemers (..))
import Cardano.Ledger.Api.Scripts.Data (getPlutusData)
import Cardano.Ledger.Api.Scripts.Data qualified as Ledger
import Cardano.Ledger.Api.Tx (bodyTxL, isValidTxL, mkBasicTx, txIdTx, witsTxL)
import Cardano.Ledger.Api.Tx.Body (inputsTxBodyL, mintTxBodyL, mkBasicTxBody, outputsTxBodyL, referenceInputsTxBodyL)
import Cardano.Ledger.Api.Tx.Out (TxOut, addrTxOutL, datumTxOutL, valueTxOutL)
import Cardano.Ledger.Api.Tx.Wits (rdmrsTxWitsL)
import Cardano.Ledger.BaseTypes (TxIx (..))
import Cardano.Ledger.Binary (serialize)
import Cardano.Ledger.Conway (ConwayEra)
import Cardano.Ledger.Conway.Scripts (ConwayPlutusPurpose (..))
import Cardano.Ledger.Core (eraProtVerHigh)
import Cardano.Ledger.Mary.Value (AssetName (..), MaryValue (..), MultiAsset (..))
import Cardano.Ledger.Plutus.ExUnits (ExUnits (..))
import Cardano.Ledger.TxIn (TxId, TxIn (..))
import Cardano.Node.Client.Ledger (ConwayTx)
import Control.Tracer (nullTracer)
import Data.ByteString (ByteString)
import Data.ByteString.Lazy qualified as BL
import Data.ByteString.Short qualified as SBS
import Data.Foldable (toList)
import Data.IORef (modifyIORef', newIORef, readIORef)
import Data.List.NonEmpty qualified as NE
import Data.Map.Strict (Map)
import Data.Map.Strict qualified as Map
import Data.Sequence.Strict qualified as StrictSeq
import Data.Set qualified as Set
import Data.Text (Text)
import Lens.Micro ((&), (.~), (^.))
import PlutusCore.Data qualified as PLC
import Singular.Registry.Evidence (Evidenced (..), NoWitness, SessionBinding (..), SessionId (..))
import Singular.Registry.LedgerProvider
import Singular.Registry.TrieState qualified as Singular
import Singular.Registry.TxBuilder.Internal (mkInlineDatum)
import Singular.State.Records (Change (..), decodeFoldRedeemer, foldRedeemer, stateDatum)

-- | The registry as Singular names it.
singularIdentityOf :: RegistryIdentity -> Singular.RegistryIdentity
singularIdentityOf (RegistryIdentity policy name) =
    Singular.RegistryIdentity (Singular.StatePolicyId policy) (AssetName (SBS.toShort name))

{- | One record per transaction, in the order given, each transaction resolved against the
outputs live before it (the first argument is what was live at the start). An input that
nothing resolves is left out of the record, as a provider does for funding it does not know.
-}
recordedSteps :: Map TxIn (TxOut ConwayEra) -> [ConwayTx] -> [HistoricalTransaction]
recordedSteps start = go start []
  where
    go :: Map TxIn (TxOut ConwayEra) -> [HistoricalTransaction] -> [ConwayTx] -> [HistoricalTransaction]
    go _ done [] = reverse done
    go live done (tx : rest) =
        let txid = txIdTx tx
            inputs = tx ^. bodyTxL . inputsTxBodyL
            resolved ins = [(i, out) | i <- Set.toList ins, Just out <- [Map.lookup i live]]
            created =
                zipWith
                    (\ix out -> (TxIn txid (TxIx ix), out))
                    [0 ..]
                    (toList (tx ^. bodyTxL . outputsTxBodyL))
            record =
                HistoricalTransaction
                    { historicalId = txid
                    , historicalCbor = BL.toStrict (serialize (eraProtVerHigh @ConwayEra) tx)
                    , historicalTx = tx
                    , spentOutputs = resolved inputs
                    , referenceOutputs = resolved (tx ^. bodyTxL . referenceInputsTxBodyL)
                    , createdOutputs = created
                    , scriptValid = tx ^. isValidTxL == IsValid True
                    }
            live' = foldr (uncurry Map.insert) (foldr Map.delete live (Set.toList inputs)) created
         in go live' (record : done) rest

-- | A session whose path read answers as the provider does: the steps that touch the token, from its mint or from the newest checkpoint asked for that is on the path, and nothing else; a token that no live output holds (a burned one) is refused, as the provider refuses to start its walk.
recordedSession :: [HistoricalTransaction] -> Session NoWitness IO
recordedSession steps =
    refusing{tokenPath = pathRead, transactions = archiveOf steps}
  where
    pathRead asset checkpoints
        | liveHolders asset steps = pure (Right (pathOf checkpoints (filter (touches asset) steps)))
        | otherwise = pure (Left (HistoryWalkRefused "no live output holds the token"))

{- | What the archive of a provider answers for ids: each transaction of the steps by its exact id, and an id
the steps do not hold as not held, as the archive does.
-}
archiveOf :: [HistoricalTransaction] -> NE.NonEmpty TxId -> IO (Either HistoryFailure (NE.NonEmpty TransactionLookup))
archiveOf steps asked = pure (Right (NE.map lookupOne asked))
  where
    lookupOne made = case [step | step <- steps, historicalId step == made] of
        step : _ ->
            HeldByArchive
                ArchivedTransaction
                    { archivedId = made
                    , archivedCbor = historicalCbor step
                    , archivedTx = historicalTx step
                    , archivedScriptValid = scriptValid step
                    }
        [] -> NotHeldByArchive made

-- | Whether an output the steps create holds the asset and no step spends it.
liveHolders :: Asset -> [HistoricalTransaction] -> Bool
liveHolders asset steps = any (\(ref, out) -> holdsAsset asset out && ref `Set.notMember` spent) created
  where
    created = concatMap createdOutputs steps
    spent = Set.fromList (concatMap (map fst . spentOutputs) steps)

-- | The path a provider gives: the steps after the newest checkpoint that is on it, or all of them when the walk reaches the mint.
pathOf :: [TxIn] -> [HistoricalTransaction] -> TokenPath
pathOf checkpoints steps = case [(at, cp) | cp <- checkpoints, Just at <- [position cp]] of
    [] -> TokenPath{pathEnd = MintReached, pathSteps = steps}
    met -> let (at, cp) = maximum met in TokenPath{pathEnd = CheckpointMet cp, pathSteps = drop at steps}
  where
    position cp = case [i | (i, step) <- zip [0 ..] steps, cp `elem` map fst (spentOutputs step)] of
        i : _ -> Just i
        [] | not (null steps), cp `elem` map fst (createdOutputs (last steps)) -> Just (length steps)
        [] -> Nothing

-- | A session whose path read fails, as the provider's would.
failingSession :: Text -> Session NoWitness IO
failingSession why =
    refusing{tokenPath = \_ _ -> pure (Left (HistoryReadFailure (BackendReadFailure why)))}

refusing :: Session NoWitness IO
refusing =
    Session
        { sessionNetwork = Network 42
        , servedNetwork = refused "served network"
        , sessionId = SessionId "recorded-history"
        , sessionBinding = Unbound
        , sessionTracer = nullTracer
        , sessionEvaluated = \_ -> pure ()
        , outputs = \_ -> refused "outputs"
        , protocolParameters = refused "protocol parameters"
        , tipObservation = refused "tip"
        , networkTime = refused "network time"
        , scriptRegistered = \_ -> refused "script registration"
        , mintRecord = \_ -> refused "mint record"
        , tokenPath = \_ _ -> pure (Left (HistoryReadFailure (BackendReadFailure "the recorded session serves no path")))
        , inclusion = \_ -> refused "inclusion"
        , transactions = \_ -> pure (Left (HistoryReadFailure (BackendReadFailure "the recorded session serves no transactions by id")))
        , referencedOutputs = \_ -> refused "referenced outputs"
        }
  where
    refused what = pure (Left (BackendReadFailure ("the recorded session serves no " <> what)))

-- | Whether a recorded block's transaction spends, references, creates, mints or burns the asset.
touches :: Asset -> HistoricalTransaction -> Bool
touches (policy, name) record = involved
  where
    involved =
        any (holds . snd) (spentOutputs record <> referenceOutputs record <> createdOutputs record)
            || minted (historicalTx record ^. bodyTxL . mintTxBodyL)
    holds = holdsAsset (policy, name)
    minted (MultiAsset assets) =
        maybe False ((/= 0) . Map.findWithDefault 0 name) (Map.lookup policy assets)

-- | Whether an output holds some of the asset.
holdsAsset :: Asset -> TxOut ConwayEra -> Bool
holdsAsset (policy, name) out =
    let MaryValue _ (MultiAsset assets) = out ^. valueTxOutL
     in maybe False ((> 0) . Map.findWithDefault 0 name) (Map.lookup policy assets)

-- | Whether a transaction touches the asset: spends, creates or mints it.
touchesToken :: Asset -> ConwayTx -> Bool
touchesToken asset tx = any (touches asset) (recordedSteps Map.empty [tx])

{- | The same transaction with the changes of its fold redeemer replaced. Only the witness set
changes, so the transaction keeps its identity and its bytes stay consistent with it.
-}
withFoldRedeemer :: ([Change] -> [Change]) -> ConwayTx -> ConwayTx
withFoldRedeemer edit tx = tx & witsTxL . rdmrsTxWitsL .~ Redeemers (Map.map change declared)
  where
    Redeemers declared = tx ^. witsTxL . rdmrsTxWitsL
    change (datum, units) = case decodeFoldRedeemer (getPlutusData datum) of
        Just (seed, application, changes) -> (Ledger.Data (foldRedeemer seed application (edit changes)), units)
        Nothing -> (datum, units)

-- | The transaction with the data of each of its minting redeemers replaced, or the redeemer left out where none is given.
withMintRedeemer :: Maybe PLC.Data -> ConwayTx -> ConwayTx
withMintRedeemer replacement tx = tx & witsTxL . rdmrsTxWitsL .~ Redeemers (Map.mapMaybeWithKey change declared)
  where
    Redeemers declared = tx ^. witsTxL . rdmrsTxWitsL
    change purpose kept@(_, units) = case purpose of
        ConwayMinting _ -> fmap (\datum -> (Ledger.Data datum, units)) replacement
        _ -> Just kept

{- | A fold that terminates a key: it spends the state output, carries the fold redeemer with one
Terminate change, and writes the state output again with the given root. Built in test code to give
the replay a genuine active-to-terminal edge; it is not the installed fold and no script runs on it.
-}
terminatingFold ::
    -- | the seed that names the registry
    TxIn ->
    -- | the application that opens its name
    ByteString ->
    -- | the state output it spends, and what it holds
    (TxIn, TxOut ConwayEra) ->
    -- | the request the termination consumes
    TxIn ->
    -- | the key
    ByteString ->
    -- | the root after the termination
    ByteString ->
    ConwayTx
terminatingFold seed application (stateIn, stateOut) request key root =
    mkBasicTx
        ( mkBasicTxBody
            & inputsTxBodyL .~ Set.singleton stateIn
            & outputsTxBodyL .~ StrictSeq.fromList [stateOut & datumTxOutL .~ inline]
        )
        & witsTxL . rdmrsTxWitsL
            .~ Redeemers
                ( Map.singleton
                    (ConwaySpending (AsIx 0))
                    (Ledger.Data (foldRedeemer seed application [Terminate request key []]), ExUnits 0 0)
                )
  where
    inline = mkInlineDatum (stateDatum root)

{- | The session with a count of the path reads it was asked for, so a caller that stopped
before reading a path can be told from one that read it.
-}
countingPaths :: Session NoWitness IO -> IO (Session NoWitness IO, IO Int)
countingPaths session = do
    reads' <- newIORef 0
    let counted asset checkpoints = modifyIORef' reads' (+ 1) >> tokenPath session asset checkpoints
    pure (session{tokenPath = counted}, readIORef reads')

{- | A session that serves the given steps whatever token is asked for, and counts the steps it
delivers: the material of one registry handed to a replay that asks for another's.
-}
deliveringRegardless :: [HistoricalTransaction] -> IO (Session NoWitness IO, IO Int)
deliveringRegardless steps = do
    delivered <- newIORef 0
    pure (refusing{tokenPath = \_ _ -> modifyIORef' delivered (+ length steps) >> pure (Right TokenPath{pathEnd = MintReached, pathSteps = steps}), transactions = archiveOf steps}, readIORef delivered)

{- | A session that answers output queries from the outputs it is given, as a provider answers them
from its live set: by policy, by asset, by address and by reference. Nothing else is served.
-}
outputsSession :: Map TxIn (TxOut ConwayEra) -> Session NoWitness IO
outputsSession live = refusing{outputs = \query -> pure (Right (Evidenced (select query) Nothing))}
  where
    select = \case
        HoldingPolicy policy -> [held | held@(_, out) <- Map.toList live, holdsUnder policy out]
        HoldingAsset (policy, name) -> [held | held@(_, out) <- Map.toList live, holdsAsset (policy, name) out]
        AtAddress address -> [held | held@(_, out) <- Map.toList live, out ^. addrTxOutL == address]
        AtTxIn ref -> [held | held@(r, _) <- Map.toList live, r == ref]
        AnyOf queries -> dedupe (concatMap select (NE.toList queries))
        AllOf queries -> case map select (NE.toList queries) of
            [] -> []
            first' : rest -> [held | held <- first', all (held `elem`) rest]
        CarryingReferenceScript _ -> []
    holdsUnder policy out = let MaryValue _ (MultiAsset assets) = out ^. valueTxOutL in Map.member policy assets
    dedupe = Map.toList . Map.fromList
