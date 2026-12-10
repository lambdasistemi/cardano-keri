{-# LANGUAGE OverloadedStrings #-}
{-# LANGUAGE TypeApplications #-}

{- |
Module      : Cardano.KERI.Deployment.RegistryTokenFixture
Description : The registry a spec's world deployed, named by its state token, and the resolvers a spec hands the commands' entry points.

A command names a registry by its state token and reads its deployment from the chain. A spec's world deployed one registry: its token names it, the
resolver of the world returns that deployment for that token only (a token that names any other registry is refused), and a trap resolver fails the example
when it is called, for the examples whose claim is that the command ended before the registry was resolved.
-}
module Cardano.KERI.Deployment.RegistryTokenFixture (
    worldToken,
    worldResolver,
    worldResolverWith,
    trapResolver,
    trapToken,
    worldDerivationAccess,
    historicalIn,
    worldDerivedResolver,
    recordedAnswers,
    releaseWorld,
) where

import Cardano.Crypto.Hash (hashFromBytes, hashToBytes)
import Cardano.KERI.Deployment.Registry (RegistryTerms (..))
import Cardano.KERI.Deployment.RegistryDeploySpec (testTerms)
import Cardano.KERI.Deployment.ReleaseTerms (releaseCheckpointTerms, releaseMinimumAda, releaseTerminationCarrier)
import Cardano.KERI.Deployment.Script (loadBlueprint)
import Cardano.Ledger.Binary (serialize')
import Cardano.Ledger.Conway (ConwayEra)
import Cardano.Ledger.TxIn (TxId (..), TxIn (..))
import Data.Aeson (Value, object, (.=))
import Data.ByteArray.Encoding (Base (Base16), convertToBase)
import Data.Text (Text)
import Data.Text.Encoding qualified as TE
import Numeric.Natural (Natural)
import System.Environment (getEnv)

import Cardano.KERI.Deployment.Registry.Command.Common (RegistryResolver, resolverOverAccess)
import Cardano.KERI.Deployment.Registry.Deploy (Deployed (..))
import Cardano.KERI.Deployment.Registry.Derivation (DerivationAccess (..))
import Cardano.KERI.Deployment.Registry.Files (ReferenceRecord)
import Cardano.KERI.Deployment.Registry.Write (registryToken)
import Cardano.KERI.Deployment.RegistryBookingChain (World (..), accepted, newWorldWith)
import Cardano.Ledger.Api.Tx (bodyTxL, txIdTx)
import Cardano.Ledger.Api.Tx.Body (inputsTxBodyL, mintTxBodyL, outputsTxBodyL, referenceInputsTxBodyL)
import Cardano.Ledger.Api.Tx.Out (referenceScriptTxOutL)
import Cardano.Ledger.BaseTypes (StrictMaybe (..), TxIx (..))
import Cardano.Ledger.Core (eraProtVerHigh, hashScript)
import Cardano.Ledger.Hashes (ScriptHash (..), extractHash)
import Cardano.Ledger.Mary.Value (AssetName (..), MultiAsset (..), PolicyID (..))
import Cardano.Node.Client.Ledger (ConwayTx)
import Data.ByteString qualified as BS
import Data.ByteString.Short qualified as SBS
import Data.Foldable (toList)
import Data.Map.Strict qualified as Map
import Data.Maybe (fromMaybe, listToMaybe)
import Data.Set qualified as Set
import Lens.Micro ((^.))
import Singular.Registry.LedgerProvider (Asset, HistoricalTransaction (..), MintRecord (..))
import Test.Hspec (expectationFailure)

-- | The state token of the registry the world deployed.
worldToken :: World -> Asset
worldToken world = either error id (registryToken (deployedIdentity (worldDeployed world)))

{- | The deployment the world's registry has, returned for its own token only: a token that names another registry is refused, so that an example also
shows that the token the command was given is the one it resolved.
-}
worldResolver :: World -> RegistryResolver
worldResolver world _access _blueprint token
    | token == worldToken world = pure (Right (deployedIdentity (worldDeployed world), deployedRecord (worldDeployed world)))
    | otherwise = pure (Left "registry-unresolved: the registry the command names is not the world's")

{- | The same, with the record the chain gives the command altered by a function: the examples whose subject is how a command selects among the scripts a record
names hand it a record that pairs wrongly with the blueprint.
-}
worldResolverWith :: (ReferenceRecord -> ReferenceRecord) -> World -> RegistryResolver
worldResolverWith alter world _access _blueprint token
    | token == worldToken world = pure (Right (deployedIdentity (worldDeployed world), alter (deployedRecord (worldDeployed world))))
    | otherwise = pure (Left "registry-unresolved: the registry the command names is not the world's")

-- | A resolver that fails the example when it is called, with the reason the example gives.
trapResolver :: String -> RegistryResolver
trapResolver reason _access _blueprint _token = expectationFailure reason >> pure (Left reason)

-- | A registry token that names no registry of any world: for the examples that end before the registry is resolved, and whose resolver is a trap.
trapToken :: Asset
trapToken =
    ( PolicyID (ScriptHash (fromMaybe (error "the trap token's policy") (hashFromBytes (BS.replicate 28 0xaa))))
    , AssetName (SBS.toShort "trap")
    )

{- | What the chain of the world would answer to the derivation, from the transactions it accepted: the mint record of the state token (the transaction that
minted it and the outputs that transaction spent), the creating transaction as the history of the token gives it, the live outputs (created and not yet spent) under references, and the
live outputs that carry a reference script. A recorded answer of the whole deployment, for the real derivation.
-}
worldDerivationAccess :: World -> IO DerivationAccess
worldDerivationAccess world = do
    transactions <- accepted world
    let inputsOf tx = toList (tx ^. bodyTxL . inputsTxBodyL)
        outputsOf tx = [(TxIn (txIdTx tx) (TxIx (fromIntegral ix)), out) | (ix, out) <- zip [0 :: Int ..] (toList (tx ^. bodyTxL . outputsTxBodyL))]
        spent = Set.fromList (concatMap inputsOf transactions)
        live = Map.withoutKeys (Map.fromList (concatMap outputsOf transactions)) spent
        mintedBy (policy, name) tx = case Map.lookup policy (let MultiAsset m = tx ^. bodyTxL . mintTxBodyL in m) >>= Map.lookup name of
            Just quantity | quantity > 0 -> Just quantity
            _ -> Nothing
    pure
        DerivationAccess
            { daMintRecord = \asset ->
                pure (listToMaybe [MintRecord (txIdTx tx) (inputsOf tx) quantity | tx <- transactions, Just quantity <- [mintedBy asset tx]])
            , daCreation = \_ txId -> pure (historicalIn transactions <$> listToMaybe [tx | tx <- transactions, txIdTx tx == txId])
            , daOutputs = pure . Map.restrictKeys live . Set.fromList
            , daCarrying = \hash ->
                pure [(reference, out) | (reference, out) <- Map.toList live, SJust script <- [out ^. referenceScriptTxOutL], hashScript script == hash]
            }

-- | The resolver the commands have in production, over what the world's chain answers: the real derivation, not a stand-in that names the registry.
worldDerivedResolver :: World -> IO RegistryResolver
worldDerivedResolver world = resolverOverAccess <$> worldDerivationAccess world

{- | What the chain answers to the three reads that tell which generation the registry of a world is of, in Koios's own wire form: @asset_info@ of the
state token (the transaction that minted it and its supply), @tx_info@ of that transaction (the outputs it spent) and @tx_cbor@ (its bytes). The
address is the one every spent output is given: the derivation reads no address.
-}
recordedAnswers :: World -> Text -> IO Value
recordedAnswers world address = do
    access <- worldDerivationAccess world
    let (PolicyID (ScriptHash policy), AssetName name) = worldToken world
    record <- maybe (fail "the world's chain holds no mint record of its registry's token") pure =<< daMintRecord access (worldToken world)
    transactions <- accepted world
    tx <- maybe (fail "the world's chain holds no transaction that minted the token") pure (listToMaybe [t | t <- transactions, txIdTx t == mintTransaction record])
    let hex bytes = TE.decodeUtf8 (convertToBase Base16 (bytes :: BS.ByteString))
        idHex = hex . hashToBytes . extractHash . (\(TxId h) -> h)
        txHex = idHex (mintTransaction record)
        spent =
            [ object ["tx_hash" .= idHex txid, "tx_index" .= (fromIntegral ix :: Integer), "payment_addr" .= object ["bech32" .= address], "value" .= ("1000000" :: Text)]
            | TxIn txid (TxIx ix) <- mintSpentInputs record
            ]
    pure . object $
        [ "asset_info" .= [object ["policy_id" .= hex (hashToBytes policy), "asset_name" .= hex (SBS.fromShort name), "minting_tx_hash" .= txHex, "total_supply" .= show (mintSupply record)]]
        , "tx_info" .= [object ["tx_hash" .= txHex, "block_height" .= (1 :: Integer), "inputs" .= spent, "outputs" .= ([] :: [Value])]]
        , "tx_cbor" .= [object ["tx_hash" .= txHex, "cbor" .= hex (serialize' (eraProtVerHigh @ConwayEra) tx)]]
        ]

{- | A registry deployed on the mock chain with the terms the deploy command can give it: the release fixes the checkpoint amounts, the minimum ADA and the
termination carrier, and only the application parameters and the bound F are the deployer's. The derivation reads exactly these. The blueprint is the file
the environment variable names.
-}
releaseWorld :: Maybe Natural -> String -> IO World
releaseWorld bound variable = do
    blueprint <- getEnv variable >>= loadBlueprint >>= either fail pure
    newWorldWith
        testTerms
            { registryCheckpointTerms = releaseCheckpointTerms 0
            , registryMinimumAda = releaseMinimumAda
            , registryTerminationCarrier = releaseTerminationCarrier
            , registryMaxEquivocators = bound
            }
        blueprint
        1_000

{- | A transaction of the chain as its history gives it: the outputs it created, and the outputs its inputs and its reference inputs named, each as the chain
held it when it was made (spent or not), resolved among the outputs the transactions of the chain created.
-}
historicalIn :: [ConwayTx] -> ConwayTx -> HistoricalTransaction
historicalIn transactions tx =
    HistoricalTransaction
        { historicalId = txIdTx tx
        , historicalCbor = serialize' (eraProtVerHigh @ConwayEra) tx
        , historicalTx = tx
        , spentOutputs = resolved (toList (tx ^. bodyTxL . inputsTxBodyL))
        , referenceOutputs = resolved (toList (tx ^. bodyTxL . referenceInputsTxBodyL))
        , createdOutputs = outputsOfTx tx
        , scriptValid = True
        }
  where
    made = Map.fromList (concatMap outputsOfTx transactions)
    resolved refs = [(ref, out) | ref <- refs, Just out <- [Map.lookup ref made]]
    outputsOfTx t = [(TxIn (txIdTx t) (TxIx (fromIntegral ix)), out) | (ix, out) <- zip [0 :: Int ..] (toList (t ^. bodyTxL . outputsTxBodyL))]
