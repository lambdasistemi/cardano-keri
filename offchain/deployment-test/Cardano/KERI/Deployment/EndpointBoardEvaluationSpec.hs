{-# LANGUAGE NumericUnderscores #-}
{-# LANGUAGE OverloadedStrings #-}

{- |
Module      : Cardano.KERI.Deployment.EndpointBoardEvaluationSpec
Description : The endpoint-board transactions the builders write, evaluated by the ledger

"Cardano.KERI.Deployment.EndpointBoardTransactionSpec" builds the post, the update and the retire over a
stand-in evaluator and a script that never runs. These examples build the same three transactions over the
board validator applied to the frozen predecessor policy, with a datum signed for that applied policy, and
hand each to the ledger's own script evaluator. The accepted transaction stands beside refused neighbours that
differ from it by one thing, each refused at a named purpose.
-}
module Cardano.KERI.Deployment.EndpointBoardEvaluationSpec (spec) where

import Cardano.KERI.AID.E2E.Datum (mkInlineDatum)
import Cardano.KERI.Deployment.EndpointBoard (AuthorizedBoardDatum, BoardEntry (..), authorizedBoardDatumData)
import Cardano.KERI.Deployment.EndpointBoardManifest (frozenEndpointBoardPolicyId)
import Cardano.KERI.Deployment.EndpointBoardTransaction (
    BoardConfig (..),
    BoardRetirePlan (..),
    ResolvedBoardTarget (..),
    mkAuthorizedBoardPostPlan,
    mkAuthorizedBoardUpdatePlan,
    runAuthorizedBoardPostTransaction,
    runAuthorizedBoardUpdateTransaction,
    runBoardRetireTransaction,
 )
import Cardano.KERI.Deployment.EndpointBoardTransactionSpec (authorizedEntry, authorizedWitness, boardReference, changeAddr, fundingAddr, fundingInputs, hexText, nonceInput, nonceTxIn, ownerBytes, referenceTxOut, refundAddr, renderAddr, renderTxIn, signedDatum, standInRuntime, txIdText, txInNonce)
import Cardano.KERI.Deployment.LedgerEvaluation (
    Purpose (..),
    accepts,
    evaluated,
    mintOf,
    negative,
    onPolicy,
    parameters,
    withMint,
 )
import Cardano.KERI.Deployment.Registration (plutusDataJson)
import Cardano.KERI.Deployment.Script (
    artifactProgram,
    computeScriptHash,
    deriveBoardScript,
    loadBlueprint,
    mkCageScript,
    scriptHashText,
 )
import Cardano.KERI.Deployment.TransactionRuntime (TransactionRuntime)
import Cardano.Ledger.Address (Addr (..))
import Cardano.Ledger.Api.Tx (bodyTxL, txIdTx)
import Cardano.Ledger.Api.Tx.Body (inputsTxBodyL, outputsTxBodyL, reqSignerHashesTxBodyL)
import Cardano.Ledger.Api.Tx.Out (TxOut, addrTxOutL, coinTxOutL, datumTxOutL)
import Cardano.Ledger.BaseTypes (Network (Testnet), TxIx (..))
import Cardano.Ledger.Coin (Coin (..))
import Cardano.Ledger.Conway (ConwayEra)
import Cardano.Ledger.Core (Script)
import Cardano.Ledger.Credential (Credential (ScriptHashObj), StakeReference (StakeRefNull))
import Cardano.Ledger.Hashes (ScriptHash)
import Cardano.Ledger.Mary.Value (PolicyID (..))
import Cardano.Ledger.TxIn (TxIn (..))
import Cardano.Node.Client.Ledger (ConwayTx)
import Data.ByteArray.Encoding (Base (Base16), convertFromBase)
import Data.ByteString (ByteString)
import Data.ByteString qualified as BS
import Data.Foldable (toList)
import Data.IORef (newIORef, readIORef)
import Data.Map.Strict (Map)
import Data.Map.Strict qualified as Map
import Data.Set qualified as Set
import Data.Text.Encoding qualified as TE
import Lens.Micro ((%~), (&), (.~), (^.))
import PlutusCore.Data (Data (..))
import System.Environment (getEnv)
import Test.Hspec (Spec, describe, it, shouldBe, shouldSatisfy)

-- | The board validator applied to the frozen predecessor policy, as the target release deploys it.
data Board = Board
    { boardScript :: !(Script ConwayEra)
    , boardHash :: !ScriptHash
    , boardPolicyBytes :: !ByteString
    }

realBoard :: IO Board
realBoard = do
    path <- getEnv "KERI_CHECKPOINT_BLUEPRINT"
    blueprint <- loadBlueprint path >>= either fail pure
    predecessor <- either fail pure (convertFromBase Base16 (TE.encodeUtf8 frozenEndpointBoardPolicyId) :: Either String ByteString)
    artifact <- either fail pure (deriveBoardScript predecessor blueprint)
    let program = artifactProgram artifact
        hash = computeScriptHash program
    policyBytes <- either fail pure (convertFromBase Base16 (TE.encodeUtf8 (scriptHashText hash)) :: Either String ByteString)
    pure Board{boardScript = mkCageScript program, boardHash = hash, boardPolicyBytes = policyBytes}

boardAddress :: Board -> Addr
boardAddress board = Addr Testnet (ScriptHashObj (boardHash board)) StakeRefNull

target :: Board -> ResolvedBoardTarget
target board =
    ResolvedBoardTarget
        { resolvedTargetPolicyId = scriptHashText (boardHash board)
        , resolvedTargetAddress = renderAddr (boardAddress board)
        , resolvedTargetReference = renderTxIn boardReference
        }

-- | What the three builders run against: the applied board script published by reference, and the wallet's outputs.
configOf :: Board -> TransactionRuntime IO -> BoardConfig
configOf board runtime =
    BoardConfig
        { boardRuntime = runtime
        , boardReferenceUtxos = [(boardReference, referenceTxOut (boardScript board))]
        , boardFundingAddress = fundingAddr
        , boardChangeAddress = changeAddr
        }

-- | The transaction a builder signs, taken from the runtime that records it.
signedBy :: (BoardConfig -> IO (Either e r)) -> Board -> IO ConwayTx
signedBy run board = do
    calls <- newIORef []
    signed <- newIORef Nothing
    runtime <- standInRuntime calls signed
    result <- run (configOf board runtime)
    either (const (fail "the builder refused")) (const (pure ())) result
    readIORef signed >>= maybe (fail "the transaction was never signed") pure

-- | The first post's datum, signed for the applied policy and the nonce it names.
postedDatum :: Board -> AuthorizedBoardDatum
postedDatum board = signedDatum (boardPolicyBytes board) (txInNonce nonceTxIn) ownerBytes

-- | What the ledger resolves the post against.
postChain :: Board -> Map TxIn (TxOut ConwayEra)
postChain board = Map.fromList ([(boardReference, referenceTxOut (boardScript board)), nonceInput] <> fundingInputs)

-- | What the update and the retire resolve against: the record the post left, with the wallet's outputs and the script.
recordChain :: Board -> (TxIn, TxOut ConwayEra) -> Map TxIn (TxOut ConwayEra)
recordChain board record = Map.fromList ([(boardReference, referenceTxOut (boardScript board)), record] <> fundingInputs)

-- | The record the post leaves: the marker output the builder wrote, held as the chain holds it.
recordOf :: Board -> ConwayTx -> IO (TxIn, TxOut ConwayEra)
recordOf board post =
    case [ (TxIn (txIdTx post) (TxIx (fromIntegral ix)), out)
         | (ix, out) <- zip [0 :: Int ..] (toList (post ^. bodyTxL . outputsTxBodyL))
         , out ^. addrTxOutL == boardAddress board
         ] of
        [record] -> pure record
        other -> fail ("expected one marker output, got " <> show (length other))

spec :: Spec
spec = describe "#559 the endpoint-board transactions, evaluated by the ledger" $ do
    describe "post" $ do
        it "is accepted by the board's mint, which consumes the nonce the witness signed" $ do
            board <- realBoard
            params <- parameters
            tx <- postOf board
            let answers = evaluated params (postChain board) tx
            Map.size answers `shouldBe` 1
            answers `shouldSatisfy` accepts
        it "is refused by the board's mint when it mints two markers" $ do
            board <- realBoard
            params <- parameters
            tx <- postOf board
            negative
                params
                (postChain board)
                tx
                (withMint (onPolicy (PolicyID (boardHash board)) (Map.map (* 2))))
                mintOf
                [Minting (PolicyID (boardHash board))]
                []
        it "is refused by the board's mint when it does not consume the nonce" $ do
            board <- realBoard
            params <- parameters
            tx <- postOf board
            negative
                params
                (postChain board)
                tx
                (\t -> t & bodyTxL . inputsTxBodyL %~ Set.delete nonceTxIn)
                (\t -> t ^. bodyTxL . inputsTxBodyL)
                [Minting (PolicyID (boardHash board))]
                []
    describe "update, of the record the post left" $ do
        it "is accepted by the board's spend of the record, signed for the out-ref it spends" $ do
            (board, record) <- posted
            params <- parameters
            tx <- updateOf board record
            let answers = evaluated params (recordChain board record) tx
            Map.size answers `shouldBe` 1
            answers `shouldSatisfy` accepts
        it "is refused by the board's spend when the owner is not a required signer" $ do
            (board, record) <- posted
            params <- parameters
            tx <- updateOf board record
            negative
                params
                (recordChain board record)
                tx
                (\t -> t & bodyTxL . reqSignerHashesTxBodyL .~ mempty)
                (\t -> t ^. bodyTxL . reqSignerHashesTxBodyL)
                [SpendingOf (fst record)]
                []
        it "is refused by the board's spend when the successor is signed for the nonce of the post, not the out-ref spent" $ do
            (board, record) <- posted
            params <- parameters
            tx <- updateOf board record
            let stale = mkInlineDatum (authorizedBoardDatumData (postedDatum board))
            negative
                params
                (recordChain board record)
                tx
                (\t -> t & bodyTxL . outputsTxBodyL %~ fmap (\out -> if out ^. addrTxOutL == boardAddress board then out & datumTxOutL .~ stale else out))
                (\t -> map (^. datumTxOutL) (toList (t ^. bodyTxL . outputsTxBodyL)))
                [SpendingOf (fst record)]
                []
    describe "retire, of the record the post left" $ do
        it "is accepted by the board's spend of the record and its mint of the burn" $ do
            (board, record) <- posted
            params <- parameters
            tx <- retireOf board record
            let answers = evaluated params (recordChain board record) tx
            Map.size answers `shouldBe` 2
            answers `shouldSatisfy` accepts
        it "is refused by the board's spend when the refund is one lovelace short" $ do
            (board, record) <- posted
            params <- parameters
            tx <- retireOf board record
            negative
                params
                (recordChain board record)
                tx
                (\t -> t & bodyTxL . outputsTxBodyL %~ fmap (\out -> if out ^. addrTxOutL == refundAddr then out & coinTxOutL %~ (\(Coin c) -> Coin (c - 1)) else out))
                (\t -> map (^. coinTxOutL) (toList (t ^. bodyTxL . outputsTxBodyL)))
                [SpendingOf (fst record)]
                []
        it "is refused by the board's spend when the refund goes to another address" $ do
            (board, record) <- posted
            params <- parameters
            tx <- retireOf board record
            negative
                params
                (recordChain board record)
                tx
                (\t -> t & bodyTxL . outputsTxBodyL %~ fmap (\out -> if out ^. addrTxOutL == refundAddr then out & addrTxOutL .~ changeAddr else out))
                (\t -> map (^. addrTxOutL) (toList (t ^. bodyTxL . outputsTxBodyL)))
                [SpendingOf (fst record)]
                []
  where
    posted = do
        board <- realBoard
        post <- postOf board
        record <- recordOf board post
        pure (board, record)
    postOf board =
        case mkAuthorizedBoardPostPlan (target board) (renderAddr fundingAddr) 2_000_000 nonceTxIn (postedDatum board) of
            Left err -> fail (show err)
            Right plan -> signedBy (\config -> runAuthorizedBoardPostTransaction config plan nonceInput fundingInputs) board
    -- the deposit the record holds is what the post wrote, which is at least the minimum its datum needs
    depositOf record = let Coin c = snd record ^. coinTxOutL in c
    updateOf board record =
        case mkAuthorizedBoardUpdatePlan
            (target board)
            (renderAddr fundingAddr)
            authorizedEntry{boardTxId = txIdText (fst record), boardIndex = txIndexOf (fst record), boardLovelace = depositOf record}
            (signedDatum (boardPolicyBytes board) (txInNonce (fst record)) ownerBytes) of
            Left err -> fail (show err)
            Right plan -> signedBy (\config -> runAuthorizedBoardUpdateTransaction config plan fundingInputs record) board
    retireOf board record =
        signedBy
            ( \config ->
                runBoardRetireTransaction
                    config
                    BoardRetirePlan
                        { boardRetirePolicy = scriptHashText (boardHash board)
                        , boardRetireReference = renderTxIn boardReference
                        , boardRetireSpentReference = renderTxIn (fst record)
                        , boardRetireAssetName = hexText authorizedWitness
                        , boardRetireOwnerKeyHash = hexText ownerBytes
                        , boardRetireRefundAddress = renderAddr refundAddr
                        , boardRetireRefundLovelace = depositOf record
                        , boardRetireRefundOutput = "retired-cardano-cli-rendering"
                        , boardRetireSpendRedeemer = plutusDataJson (Constr 1 [refundAddressData])
                        , boardRetireMintRedeemer = plutusDataJson (Constr 1 [])
                        }
                    fundingInputs
                    record
            )
            board
    -- the refund address as the validator reads it: a payment key credential and no stake part
    refundAddressData = Constr 0 [Constr 0 [B (BS.replicate 27 0 <> BS.singleton 3)], Constr 1 []]
    txIndexOf (TxIn _ (TxIx ix)) = fromIntegral ix
