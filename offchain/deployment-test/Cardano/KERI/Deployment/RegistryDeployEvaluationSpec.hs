{-# LANGUAGE OverloadedStrings #-}

{- |
Module      : Cardano.KERI.Deployment.RegistryDeployEvaluationSpec
Description : The genesis the deploy builder writes, evaluated by the ledger

"Cardano.KERI.Deployment.RegistryDeploySpec" runs the deployment over a chain that checks balance and runs
no script. These examples hand the genesis transaction ('createConfiguration': the state token into an empty
state, the configuration token into the configuration record) to the ledger's own script evaluator, over the
registry's real applied programs, the template and the seed it spends. The accepted transaction stands beside
refused neighbours that differ from it by one thing, each refused at a named purpose.
-}
module Cardano.KERI.Deployment.RegistryDeployEvaluationSpec (spec) where

import Cardano.KERI.AID.Application (stateDatumData)
import Cardano.KERI.AID.E2E.Datum (mkInlineDatum)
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
import Cardano.KERI.Deployment.Registry.Transaction.Fold (registryRootOf)
import Cardano.KERI.Deployment.Registry.Transaction.Types (Payer (..), RegistryDeployment, applicationPolicyId, statePolicyId)
import Cardano.KERI.Deployment.RegistryBookingShapeSpec (genesisOf)
import Cardano.KERI.Deployment.RegistryTransactionsSpec (attestedDeployment, walletOf)
import Cardano.Ledger.Api.Tx (bodyTxL)
import Cardano.Ledger.Api.Tx.Body (inputsTxBodyL, outputsTxBodyL)
import Cardano.Ledger.Api.Tx.Out (TxOut, datumTxOutL)
import Cardano.Ledger.Conway (ConwayEra)
import Cardano.Ledger.Mary.Value (AssetName (..))
import Cardano.Ledger.TxIn (TxIn)
import Cardano.Node.Client.Ledger (ConwayTx)
import Data.ByteString qualified as BS
import Data.ByteString.Short qualified as SBS
import Data.Foldable (toList)
import Data.Map.Strict (Map)
import Data.Map.Strict qualified as Map
import Data.Sequence.Strict qualified as StrictSeq
import Data.Set qualified as Set
import Lens.Micro ((%~), (&), (.~), (^.))
import Test.Hspec (Spec, describe, it, shouldBe, shouldSatisfy)

-- | The registry, its genesis, and what the ledger resolves the genesis against: the template, the two scripts, the seed and the wallet's outputs.
genesis :: IO (RegistryDeployment, ConwayTx, Map TxIn (TxOut ConwayEra), TxIn)
genesis = do
    registry <- attestedDeployment
    let owner = walletOf 0x10
    (tx, readOutputs, seedOut) <- genesisOf registry owner
    pure (registry, tx, Map.fromList (readOutputs <> [seedOut] <> payerFunds owner), fst seedOut)

spec :: Spec
spec = describe "#559 the genesis of a registry, evaluated by the ledger" $ do
    it "is accepted by the state policy and by the application's mint of the configuration token" $ do
        (_, tx, chain, _) <- genesis
        params <- parameters
        let answers = evaluated params chain tx
        Map.size answers `shouldBe` 2
        answers `shouldSatisfy` accepts
    it "is refused by the state policy when it mints two state tokens" $ do
        (registry, tx, chain, _) <- genesis
        params <- parameters
        negative
            params
            chain
            tx
            (withMint (onPolicy (statePolicyId registry) (Map.map (* 2))))
            mintOf
            [Minting (statePolicyId registry)]
            []
    it "is refused by the state policy when it does not spend the seed" $ do
        (registry, tx, chain, seed) <- genesis
        params <- parameters
        negative
            params
            chain
            tx
            (\t -> t & bodyTxL . inputsTxBodyL %~ Set.delete seed)
            (\t -> t ^. bodyTxL . inputsTxBodyL)
            [Minting (statePolicyId registry)]
            []
    it "is refused by the state policy when the state it creates holds a key: a well-formed state datum with a non-empty root" $ do
        (registry, tx, chain, _) <- genesis
        params <- parameters
        negative
            params
            chain
            tx
            (\t -> t & bodyTxL . outputsTxBodyL %~ onFirst (datumTxOutL .~ mkInlineDatum (stateDatumData (registryRootOf [BS.replicate 32 0x77] []))))
            (\t -> map (^. datumTxOutL) (toList (t ^. bodyTxL . outputsTxBodyL)))
            [Minting (statePolicyId registry)]
            [Minting (applicationPolicyId registry)]
    it "is refused by the application when the configuration token is named for another registry" $ do
        (registry, tx, chain, _) <- genesis
        params <- parameters
        let flipName (AssetName name) = AssetName (SBS.pack (map (+ 1) (SBS.unpack name)))
        negative
            params
            chain
            tx
            (withMint (onPolicy (applicationPolicyId registry) (Map.mapKeys flipName)))
            mintOf
            [Minting (applicationPolicyId registry)]
            [Minting (statePolicyId registry)]

-- | An edit of the first of a sequence.
onFirst :: (a -> a) -> StrictSeq.StrictSeq a -> StrictSeq.StrictSeq a
onFirst edit outputs = case toList outputs of
    first : rest -> StrictSeq.fromList (edit first : rest)
    [] -> outputs
