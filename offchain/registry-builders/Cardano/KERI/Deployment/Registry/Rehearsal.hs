{-# LANGUAGE LambdaCase #-}

{- |
Module      : Cardano.KERI.Deployment.Registry.Rehearsal
Description : A chain of transactions built and evaluated before any of them is sent

A command that sends several transactions, each spending or reading what an
earlier one makes, learns whether the last of them can be sent by building the
whole chain first. The rehearsal is the command's own runtime with nothing
leaving it: a transaction is kept instead of signed and sent, and the reads and
the evaluation that follow answer as if those kept had landed, as Singular's
chained view answers them.
-}
module Cardano.KERI.Deployment.Registry.Rehearsal (
    rehearsal,
) where

import Cardano.KERI.Deployment.Registry.Chain (RegistryRuntime (..))
import Cardano.KERI.Deployment.TransactionRuntime (TransactionRuntime (..))
import Cardano.Node.Client.Ledger (ConwayTx)
import Data.IORef (IORef, atomicModifyIORef', readIORef)
import Data.Map.Strict qualified as Map
import Data.Set qualified as Set
import Singular.Registry.ChainedView (StagedTransaction (..), chainedAnswer)
import Singular.Registry.LedgerProvider (OutputQuery (..))

{- | The runtime of a rehearsal of this one, keeping the transactions that would
leave in the reference given, oldest first. It signs nothing, sends nothing and
stages nothing.
-}
rehearsal :: IORef [ConwayTx] -> RegistryRuntime -> RegistryRuntime
rehearsal kept rt =
    rt
        { rtUtxosAt = \address -> over (AtAddress address) (rtUtxosAt rt address)
        , rtOutputs = \references ->
            Map.fromList . concat
                <$> mapM
                    (\reference -> over (AtTxIn reference) (Map.toList <$> rtOutputs rt (Set.singleton reference)))
                    (Set.toAscList references)
        , rtTransactions =
            transactions
                { trEvaluate = \tx -> readIORef kept >>= \held -> trForesee transactions held tx
                , trSign = pure . Right
                , trSubmit = \_ -> fail "a rehearsal sends nothing"
                , trObserve = \_ -> fail "a rehearsal sends nothing"
                }
        , rtSettle = \_ tx -> atomicModifyIORef' kept (\held -> (held <> [tx], tx))
        , rtRebuilt = \_ -> pure ()
        }
  where
    transactions = rtTransactions rt
    -- what the chain would answer to the query once the kept transactions had landed; a reference one of them spends is not there
    over query chain = do
        held <- readIORef kept
        chainedAnswer (map unsent held) query (\_ -> Right <$> chain) >>= \case
            Right found -> pure found
            Left _ -> pure []
    unsent body = StagedTransaction{stagedBody = body, stagedSpentOutputs = [], stagedReferenceOutputs = []}
