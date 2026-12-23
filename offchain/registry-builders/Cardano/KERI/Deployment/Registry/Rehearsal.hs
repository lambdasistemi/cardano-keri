{-# LANGUAGE LambdaCase #-}

{- |
Module      : Cardano.KERI.Deployment.Registry.Rehearsal
Description : A chain of transactions built and checked before any of them is sent

A command that sends several transactions, each spending or reading what an
earlier one makes, learns whether the last of them can be sent by building the
whole chain first. The rehearsal is the command's own runtime with nothing
leaving it: a transaction is kept instead of signed and sent, and the reads and
the evaluation that follow answer as if those kept had landed, as Singular's
chained view answers them.

The builders are the ones the command sends with and are not told of the
rehearsal, so a chain that can be sent is sent as it was. Each finished
transaction is looked at where it would leave: what the node would refuse it
for, although its scripts pass, stops the rehearsal there ('Unsendable').
-}
module Cardano.KERI.Deployment.Registry.Rehearsal (
    rehearsal,
    RehearsalStop (..),
    Unsendable (..),
    unsendable,
    signatureRoom,
) where

import Cardano.KERI.Deployment.Registry.Chain (RegistryRuntime (..), tryNode)
import Cardano.KERI.Deployment.TransactionRuntime (TransactionRuntime (..))
import Cardano.Ledger.Alonzo.Rules (AlonzoUtxoPredFailure (..), validateOutputTooBigUTxO)
import Cardano.Ledger.Api.Tx (bodyTxL)
import Cardano.Ledger.Api.Tx.Body (collateralReturnTxBodyL, inputsTxBodyL, outputsTxBodyL, referenceInputsTxBodyL)
import Cardano.Ledger.Api.Tx.Out (TxOut, coinTxOutL, getMinCoinTxOut)
import Cardano.Ledger.Coin (unCoin)
import Cardano.Ledger.Conway (ConwayEra)
import Cardano.Ledger.Conway.PParams (ppMaxRefScriptSizePerTxG)
import Cardano.Ledger.Conway.UTxO (txNonDistinctRefScriptsSize)
import Cardano.Ledger.Core (PParams, ppMaxTxSizeL, sizeTxF)
import Cardano.Ledger.State (UTxO (..))
import Cardano.Ledger.TxIn (TxIn)
import Cardano.Node.Client.Ledger (ConwayTx)
import Control.Exception (Exception, SomeException, throwIO)
import Data.Bifoldable (bifoldMap)
import Data.Foldable (toList)
import Data.IORef (IORef, atomicModifyIORef', readIORef)
import Data.List.NonEmpty (NonEmpty (..))
import Data.Map.Strict (Map)
import Data.Map.Strict qualified as Map
import Data.Maybe (listToMaybe)
import Data.Set qualified as Set
import Lens.Micro ((^.))
import Singular.Registry.ChainedView (StagedTransaction (..), chainedAnswer)
import Singular.Registry.LedgerProvider (OutputQuery (..))

-- | Why the node would refuse a transaction as it would leave, although its scripts pass.
data Unsendable
    = -- | an output holds less lovelace than the ledger's least for it: its index, what it holds and that least
      OutputUnderMinimum !Int !Integer !Integer
    | -- | the value of an output is larger than the largest an output may hold: its index, its size in bytes and that largest
      OutputValueTooLarge !Int !Integer !Integer
    | -- | the transaction with its signature is over the largest size a transaction may have: that size and the limit
      SizeOverLimit !Integer !Integer
    | -- | the reference scripts of the outputs it spends or reads are over the largest total one transaction may name: their size and that limit
      ReferenceScriptsOverLimit !Integer !Integer
    deriving stock (Eq, Show)

-- | Why a rehearsal ends at a transaction that would leave.
data RehearsalStop
    = -- | the node would refuse the transaction
      StoppedUnsendable !Unsendable
    | -- | the outputs it spends or reads could not be read
      StoppedUnread !SomeException
    deriving stock (Show)

instance Exception RehearsalStop

{- | The first thing the node would refuse a finished, unsigned transaction for that the evaluation of its scripts does not look at, under
the parameters given and with the outputs it spends and reads: the ledger's two rules on an output, asked of the ledger's own functions on
every output and on the return of the collateral, the size once signed, and the total size of its reference scripts.
-}
unsendable :: PParams ConwayEra -> Map TxIn (TxOut ConwayEra) -> ConwayTx -> Maybe Unsendable
unsendable parameters resolved tx = listToMaybe (concat (zipWith ofOutput [0 ..] outputs) <> ofSize <> ofScripts)
  where
    outputs = toList (tx ^. bodyTxL . outputsTxBodyL) <> toList (tx ^. bodyTxL . collateralReturnTxBodyL)
    ofOutput index out =
        let holds = out ^. coinTxOutL
            least = getMinCoinTxOut parameters out
         in [OutputUnderMinimum index (unCoin holds) (unCoin least) | holds < least]
                <> [ OutputValueTooLarge index (toInteger size) (toInteger largest)
                   | OutputTooBigUTxO ((size, largest, _) :| _) <- bifoldMap toList (const []) (validateOutputTooBigUTxO parameters [out])
                   ]
    signedSize = fromIntegral (tx ^. sizeTxF) + signatureRoom
    largestSize = fromIntegral (parameters ^. ppMaxTxSizeL)
    ofSize = [SizeOverLimit signedSize largestSize | signedSize > largestSize]
    scripts = fromIntegral (txNonDistinctRefScriptsSize (UTxO resolved) tx)
    largestScripts = fromIntegral (parameters ^. ppMaxRefScriptSizePerTxG)
    ofScripts = [ReferenceScriptsOverLimit scripts largestScripts | scripts > largestScripts]

{- | What one signature of the payer adds to a transaction: the key of the witness set's entry (1 byte), the tag of a set (3), the headers of
the list and of the pair (2), the verification key (34) and the signature (66).
-}
signatureRoom :: Integer
signatureRoom = 106

{- | The runtime of a rehearsal of this one under the protocol parameters given, keeping the transactions that would leave in the reference
given, oldest first. It signs nothing, sends nothing and stages nothing. A transaction that would leave and is 'unsendable' ends it with a
'RehearsalStop', as does a failure to read what that transaction spends.
-}
rehearsal :: PParams ConwayEra -> IORef [ConwayTx] -> RegistryRuntime -> RegistryRuntime
rehearsal parameters kept rt = rehearsed
  where
    rehearsed =
        rt
            { rtUtxosAt = \address -> over (AtAddress address) (rtUtxosAt rt address)
            , rtOutputs = \references ->
                Map.fromList . concat
                    <$> mapM
                        (\reference -> over (AtTxIn reference) (Map.toList <$> rtOutputs rt (Set.singleton reference)))
                        (Set.toAscList references)
            , rtTransactions =
                transactions
                    { trQueryProtocolParams = pure parameters
                    , trEvaluate = \tx -> readIORef kept >>= \held -> trForesee transactions held tx
                    , trSign = pure . Right
                    , trSubmit = \_ -> fail "a rehearsal sends nothing"
                    , trObserve = \_ -> fail "a rehearsal sends nothing"
                    }
            , rtSettle = \_ tx -> do
                resolved <- tryNode (rtOutputs rehearsed (tx ^. bodyTxL . inputsTxBodyL <> tx ^. bodyTxL . referenceInputsTxBodyL)) >>= either (throwIO . StoppedUnread) pure
                mapM_ (throwIO . StoppedUnsendable) (unsendable parameters resolved tx)
                atomicModifyIORef' kept (\held -> (held <> [tx], tx))
            , rtRebuilt = \_ -> pure ()
            }
    transactions = rtTransactions rt
    -- what the chain would answer to the query once the kept transactions had landed; a reference one of them spends is not there
    over query chain = do
        held <- readIORef kept
        chainedAnswer (map unsent held) query (\_ -> Right <$> chain) >>= \case
            Right found -> pure found
            Left _ -> pure []
    unsent body = StagedTransaction{stagedBody = body, stagedSpentOutputs = [], stagedReferenceOutputs = []}
