{-# LANGUAGE OverloadedStrings #-}

{- |
Module      : Cardano.KERI.Deployment.RegistryDeployEvaluationSpec
Description : The genesis the deploy builder writes, evaluated by the ledger

"Cardano.KERI.Deployment.RegistryDeploySpec" runs the deployment over a chain that checks balance and runs
no script. These examples hand the genesis transaction ('createConfiguration': the state token into an empty
state, the locator token into the locator, the configuration token into the configuration record) to the ledger's
own script evaluator, over the registry's real applied programs, the two scripts it reads and the seed it spends. The accepted transaction stands beside
refused neighbours that differ from it by one thing, each refused at a named purpose.
-}
module Cardano.KERI.Deployment.RegistryDeployEvaluationSpec (spec) where

import Cardano.Crypto.Hash (hashFromBytes)
import Cardano.KERI.AID.Application (Action (..), OutputReference (..), RegistryIdentity (..), SpendAction (..), actionData, outputReferenceData, spendActionData)
import Cardano.KERI.AID.Checkpoint.Datum (blake2b_256)
import Cardano.KERI.AID.Migration.Types (canonicalCborData)
import Cardano.KERI.Deployment.LedgerEvaluation (
    Purpose (..),
    accepts,
    evaluated,
    mintOf,
    negative,
    onPolicy,
    parameters,
    purposeOf,
    refusedAt,
    withMint,
 )
import Cardano.KERI.Deployment.Registry.Transaction.Types (Payer (..), RegistryDeployment, applicationPolicyId, locatorTokenName, registryOf, seedOf, statePolicyId)
import Cardano.KERI.Deployment.RegistryBookingChain (registryRootOf)
import Cardano.KERI.Deployment.RegistryBookingShapeSpec (genesisOf)
import Cardano.KERI.Deployment.RegistryTransactionsSpec (attestedDeployment, outputAt, producedBy, walletOf)
import Cardano.Ledger.Address (Addr (..))
import Cardano.Ledger.Alonzo.Scripts (AsIx (..))
import Cardano.Ledger.Alonzo.TxWits (Redeemers (..))
import Cardano.Ledger.Api.Tx (bodyTxL, mkBasicTx, witsTxL)
import Cardano.Ledger.Api.Tx.Body (inputsTxBodyL, mintTxBodyL, mkBasicTxBody, outputsTxBodyL, referenceInputsTxBodyL)
import Cardano.Ledger.Api.Tx.Out (TxOut, addrTxOutL, datumTxOutL, valueTxOutL)
import Cardano.Ledger.Api.Tx.Wits (rdmrsTxWitsL)
import Cardano.Ledger.Conway (ConwayEra)
import Cardano.Ledger.Conway.Scripts (ConwayPlutusPurpose (..))
import Cardano.Ledger.Credential (Credential (..), StakeReference (..))
import Cardano.Ledger.Hashes (ScriptHash (..))
import Cardano.Ledger.Mary.Value (AssetName (..), MaryValue (..), MultiAsset (..), PolicyID)
import Cardano.Ledger.Plutus.Data qualified as Ledger
import Cardano.Ledger.Plutus.ExUnits (ExUnits (..))
import Cardano.Ledger.TxIn (TxIn)
import Cardano.Node.Client.Ledger (ConwayTx)
import Control.Monad (forM_)
import Data.ByteString (ByteString)
import Data.ByteString qualified as BS
import Data.ByteString.Short qualified as SBS
import Data.Foldable (toList)
import Data.Map.Strict (Map)
import Data.Map.Strict qualified as Map
import Data.Maybe (fromMaybe)
import Data.Sequence.Strict qualified as StrictSeq
import Data.Set qualified as Set
import Lens.Micro ((%~), (&), (.~), (^.))
import PlutusCore.Data (Data (..))
import PlutusCore.Data qualified as Plutus
import Singular.Registry.TxBuilder.Internal (mkInlineDatum)
import Singular.State.Records (stateDatum)
import Test.Hspec (Spec, describe, it, shouldBe, shouldSatisfy)

-- | The registry, its genesis, and what the ledger resolves the genesis against: the two scripts, the seed and the wallet's outputs.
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
            (\t -> t & bodyTxL . outputsTxBodyL %~ onFirst (datumTxOutL .~ mkInlineDatum (stateDatum (registryRootOf [BS.replicate 32 0x77] []))))
            (\t -> map (^. datumTxOutL) (toList (t ^. bodyTxL . outputsTxBodyL)))
            [Minting (statePolicyId registry)]
            [Minting (applicationPolicyId registry)]
    it "is refused by the application (and by the state policy, which reads the configuration token by its name) when the configuration token is named for another registry" $ do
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
            []
    describe "the state name opens the seed and the application (design E)" $ do
        let refusedByState edit observe = do
                (registry, tx, chain, _) <- genesis
                params <- parameters
                negative params chain tx (edit registry) (observe registry) [Minting (statePolicyId registry)] []
        it "is refused by the state policy when the redeemer opens the name with another seed" $
            refusedByState
                (\registry -> withGenesisArguments registry (\(_, application) -> (OutputReference (BS.replicate 32 0x5a) 0, application)))
                genesisArguments
        it "is refused by the state policy when the redeemer opens the name with another application" $
            refusedByState
                (\registry -> withGenesisArguments registry (\(seed, _) -> (seed, BS.replicate 28 0x5b)))
                genesisArguments
        it "is refused by the state policy when the state token carries the name of the seed alone, as the earlier design named it" $ do
            (registry, tx, chain, _) <- genesis
            params <- parameters
            let seedAlone = AssetName (SBS.toShort (blake2b_256 (canonicalCborData (Constr 0 [outputReferenceData (seedOf registry)]))))
                stateName = AssetName (SBS.toShort (registryName (registryOf registry)))
            negative
                params
                chain
                tx
                (renamingToken (statePolicyId registry) stateName seedAlone)
                (\t -> (mintOf t, map (^. valueTxOutL) (toList (t ^. bodyTxL . outputsTxBodyL))))
                [Minting (statePolicyId registry)]
                []
    describe "the locator of the registry is minted with the state token (design E)" $ do
        it "is refused by the state policy when no locator is minted" $ do
            (registry, tx, chain, _) <- genesis
            params <- parameters
            let locator = AssetName (SBS.toShort (locatorTokenName (registryOf registry)))
            negative
                params
                chain
                tx
                (withoutToken (statePolicyId registry) locator)
                (\t -> (mintOf t, map (^. valueTxOutL) (toList (t ^. bodyTxL . outputsTxBodyL))))
                [Minting (statePolicyId registry)]
                []
        it "is refused by the state policy when the locator output carries a stake credential" $ do
            (registry, tx, chain, _) <- genesis
            params <- parameters
            negative
                params
                chain
                tx
                (\t -> t & bodyTxL . outputsTxBodyL %~ onNth 1 (stakedWith (BS.replicate 28 0x0c)))
                (\t -> map (^. addrTxOutL) (toList (t ^. bodyTxL . outputsTxBodyL)))
                [Minting (statePolicyId registry)]
                []
    describe "the configuration record (design E)" $ do
        it "is refused by the application when the genesis mints two configuration tokens for one creation (configuration-minted-once: the mint accounting)" $ do
            (registry, tx, chain, _) <- genesis
            params <- parameters
            negative
                params
                chain
                tx
                (withMint (onPolicy (applicationPolicyId registry) (Map.map (* 2))))
                mintOf
                [Minting (applicationPolicyId registry)]
                []
        it "is refused by the application when the genesis creates the configuration twice for one registry, two valid records of one token each, the accounting satisfied (configuration-minted-once: the quantity guard)" $ do
            (registry, tx, chain, _) <- genesis
            params <- parameters
            negative
                params
                chain
                tx
                (withTwoCreations registry)
                (\t -> (mintOf t, length (t ^. bodyTxL . outputsTxBodyL)))
                [Minting (applicationPolicyId registry)]
                []
        it "is refused by the application when the record has a stake credential (configuration-record-unstaked)" $ do
            (registry, tx, chain, _) <- genesis
            params <- parameters
            negative
                params
                chain
                tx
                (\t -> t & bodyTxL . outputsTxBodyL %~ onNth 2 (stakedWith (BS.replicate 28 0x0d)))
                (\t -> map (^. addrTxOutL) (toList (t ^. bodyTxL . outputsTxBodyL)))
                [Minting (applicationPolicyId registry)]
                []
        describe "is never spent, whatever the redeemer (configuration-record-unspendable)"
            $ forM_
                [ ("a fold of a registration", spendActionData (FoldRegistration 0))
                , ("a return", spendActionData ReturnRegistration)
                , ("a fold of a termination", spendActionData (FoldTermination (RegistryIdentity (BS.replicate 28 1) (BS.replicate 32 2)) "key"))
                , ("a redeemer of no action", Plutus.List [])
                , ("a redeemer of an unknown constructor", Constr 9 [])
                ]
            $ \(name, redeemer) ->
                it ("by " <> name) $ do
                    (_, genesisTx, applicationRef) <- genesisParts
                    params <- parameters
                    let (record, _) = outputAt genesisTx 2
                        tx =
                            mkBasicTx
                                ( mkBasicTxBody
                                    & inputsTxBodyL .~ Set.singleton record
                                    & referenceInputsTxBodyL .~ Set.singleton (fst applicationRef)
                                )
                                & witsTxL . rdmrsTxWitsL .~ Redeemers (Map.singleton (ConwaySpending (AsIx 0)) (Ledger.Data redeemer, ExUnits 1_000_000 1_000_000_000))
                        known = Map.fromList (applicationRef : producedBy genesisTx)
                    -- the application's spend ran and failed; without its script the same spend is a failure of the set-up, so the refusal is the script's
                    refusedAt tx (evaluated params known tx) (SpendingOf record) `shouldBe` True
                    refusedAt tx (evaluated params (Map.delete (fst applicationRef) known) tx) (SpendingOf record) `shouldBe` False

-- | The registry, its genesis and the output that publishes the application's script.
genesisParts :: IO (RegistryDeployment, ConwayTx, (TxIn, TxOut ConwayEra))
genesisParts = do
    registry <- attestedDeployment
    (tx, readOutputs, _) <- genesisOf registry (walletOf 0x10)
    case readOutputs of
        application : _ -> pure (registry, tx, application)
        [] -> fail "the genesis reads no script"

{- | The genesis with the configuration record created a second time for the same registry: a copy of the record in a further output, one token more
minted, and one more creation action naming that output, so that the mint accounting (the quantity minted is the number of births) is satisfied and
the quantity guard of the creation is the refusal.
-}
withTwoCreations :: RegistryDeployment -> ConwayTx -> ConwayTx
withTwoCreations registry tx =
    tx
        & bodyTxL . outputsTxBodyL %~ (\outputs -> outputs <> StrictSeq.fromList (take 1 (drop 2 (toList outputs))))
        & bodyTxL . mintTxBodyL %~ (\(MultiAsset assets) -> MultiAsset (onPolicy (applicationPolicyId registry) (Map.map (* 2)) assets))
        & witsTxL . rdmrsTxWitsL .~ Redeemers (Map.adjust replace purpose declared)
  where
    Redeemers declared = tx ^. witsTxL . rdmrsTxWitsL
    purpose = purposeOf tx (Minting (applicationPolicyId registry))
    created = fromIntegral (length (tx ^. bodyTxL . outputsTxBodyL))
    replace (_, units) =
        ( Ledger.Data (List [actionData (CreateConfiguration (seedOf registry) 2), actionData (CreateConfiguration (seedOf registry) created)])
        , units
        )

-- | The purpose of the state policy's mint in a genesis.
stateMintPurpose :: RegistryDeployment -> ConwayTx -> ConwayPlutusPurpose AsIx ConwayEra
stateMintPurpose registry tx = purposeOf tx (Minting (statePolicyId registry))

-- | The seed and the application the genesis redeemer of the state policy names.
genesisArguments :: RegistryDeployment -> ConwayTx -> Maybe (OutputReference, ByteString)
genesisArguments registry tx = do
    let Redeemers declared = tx ^. witsTxL . rdmrsTxWitsL
    (datum, _) <- Map.lookup (stateMintPurpose registry tx) declared
    case Ledger.getPlutusData datum of
        Constr 0 [Constr 0 [B transaction, I index], B application] -> Just (OutputReference transaction index, application)
        _ -> Nothing

-- | The genesis with the seed and the application of the state policy's redeemer replaced.
withGenesisArguments :: RegistryDeployment -> ((OutputReference, ByteString) -> (OutputReference, ByteString)) -> ConwayTx -> ConwayTx
withGenesisArguments registry edit tx = tx & witsTxL . rdmrsTxWitsL .~ Redeemers (Map.adjust replace (stateMintPurpose registry tx) declared)
  where
    Redeemers declared = tx ^. witsTxL . rdmrsTxWitsL
    replace (datum, units) = case genesisArguments registry tx of
        Just arguments -> let (seed, application) = edit arguments in (Ledger.Data (Constr 0 [outputReferenceData seed, B application]), units)
        Nothing -> (datum, units)

-- | A token renamed in the mint and in every output that holds it.
renamingToken :: PolicyID -> AssetName -> AssetName -> ConwayTx -> ConwayTx
renamingToken policy from to tx = tx & bodyTxL . mintTxBodyL %~ renameIn & bodyTxL . outputsTxBodyL %~ fmap (valueTxOutL %~ renameValue)
  where
    renameIn (MultiAsset assets) = MultiAsset (Map.adjust (\names -> maybe names (\q -> Map.insert to q (Map.delete from names)) (Map.lookup from names)) policy assets)
    renameValue (MaryValue coin assets) = MaryValue coin (renameIn assets)

-- | A token removed from the mint and from every output.
withoutToken :: PolicyID -> AssetName -> ConwayTx -> ConwayTx
withoutToken policy name tx = tx & bodyTxL . mintTxBodyL %~ dropIn & bodyTxL . outputsTxBodyL %~ fmap (valueTxOutL %~ dropValue)
  where
    dropIn (MultiAsset assets) = MultiAsset (Map.filter (not . Map.null) (Map.adjust (Map.delete name) policy assets))
    dropValue (MaryValue coin assets) = MaryValue coin (dropIn assets)

-- | An output given a stake credential.
stakedWith :: ByteString -> TxOut ConwayEra -> TxOut ConwayEra
stakedWith hash out = case out ^. addrTxOutL of
    Addr network payment _ -> out & addrTxOutL .~ Addr network payment (StakeRefBase (ScriptHashObj (ScriptHash (fromMaybe (error "28 bytes") (hashFromBytes hash)))))
    other -> out & addrTxOutL .~ other

-- | An edit of the n-th of a sequence.
onNth :: Int -> (a -> a) -> StrictSeq.StrictSeq a -> StrictSeq.StrictSeq a
onNth n edit = StrictSeq.fromList . zipWith (\i x -> if i == n then edit x else x) [0 ..] . toList

-- | An edit of the first of a sequence.
onFirst :: (a -> a) -> StrictSeq.StrictSeq a -> StrictSeq.StrictSeq a
onFirst edit outputs = case toList outputs of
    first : rest -> StrictSeq.fromList (edit first : rest)
    [] -> outputs
