{-# LANGUAGE OverloadedStrings #-}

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
    worldDerivedResolver,
    holdsAsset,
    releaseWorld,
    releaseWorldWith,
) where

import Cardano.Crypto.Hash (hashFromBytes)
import Cardano.KERI.Deployment.Registry (RegistryTerms (..))
import Cardano.KERI.Deployment.RegistryDeploySpec (testTerms)
import Cardano.KERI.Deployment.ReleaseTerms (releaseCheckpointTerms, releaseMinimumAda, releaseTerminationCarrier)
import Cardano.KERI.Deployment.Script (CheckpointTerms, loadBlueprint)
import Cardano.Ledger.Conway (ConwayEra)
import Cardano.Ledger.TxIn (TxIn (..))
import Numeric.Natural (Natural)
import System.Environment (getEnv)

import Cardano.KERI.Deployment.Registry.Command.Common (RegistryResolver, resolverOverAccess)
import Cardano.KERI.Deployment.Registry.Deploy (Deployed (..))
import Cardano.KERI.Deployment.Registry.Derivation (DerivationAccess (..))
import Cardano.KERI.Deployment.Registry.Files (ReferenceRecord)
import Cardano.KERI.Deployment.Registry.Write (registryToken)
import Cardano.KERI.Deployment.RegistryBookingChain (World (..), accepted, newWorldWith)
import Cardano.Ledger.Api.Tx (bodyTxL, txIdTx)
import Cardano.Ledger.Api.Tx.Body (inputsTxBodyL, outputsTxBodyL)
import Cardano.Ledger.Api.Tx.Out (TxOut, referenceScriptTxOutL, valueTxOutL)
import Cardano.Ledger.BaseTypes (StrictMaybe (..), TxIx (..))
import Cardano.Ledger.Core (hashScript)
import Cardano.Ledger.Hashes (ScriptHash (..))
import Cardano.Ledger.Mary.Value (AssetName (..), MaryValue (..), MultiAsset (..), PolicyID (..))
import Data.ByteString qualified as BS
import Data.ByteString.Short qualified as SBS
import Data.Foldable (toList)
import Data.Map.Strict qualified as Map
import Data.Maybe (fromMaybe)
import Data.Set qualified as Set
import Lens.Micro ((^.))
import Singular.Registry.LedgerProvider (Asset)
import Test.Hspec (expectationFailure)

-- | The state token of the registry the world deployed.
worldToken :: World -> Asset
worldToken world = either error id (registryToken (deployedIdentity (worldDeployed world)))

{- | The deployment the world's registry has, returned for its own token only: a token that names another registry is refused, so that an example also
shows that the token the command was given is the one it resolved.
-}
worldResolver :: World -> RegistryResolver
worldResolver world _settings _ledger _blueprint token
    | token == worldToken world = pure (Right (deployedIdentity (worldDeployed world), deployedRecord (worldDeployed world)))
    | otherwise = pure (Left "registry-unresolved: the registry the command names is not the world's")

{- | The same, with the record the chain gives the command altered by a function: the examples whose subject is how a command selects among the scripts a record
names hand it a record that pairs wrongly with the blueprint.
-}
worldResolverWith :: (ReferenceRecord -> ReferenceRecord) -> World -> RegistryResolver
worldResolverWith alter world _settings _ledger _blueprint token
    | token == worldToken world = pure (Right (deployedIdentity (worldDeployed world), alter (deployedRecord (worldDeployed world))))
    | otherwise = pure (Left "registry-unresolved: the registry the command names is not the world's")

-- | A resolver that fails the example when it is called, with the reason the example gives.
trapResolver :: String -> RegistryResolver
trapResolver reason _settings _ledger _blueprint _token = expectationFailure reason >> pure (Left reason)

-- | A registry token that names no registry of any world: for the examples that end before the registry is resolved, and whose resolver is a trap.
trapToken :: Asset
trapToken =
    ( PolicyID (ScriptHash (fromMaybe (error "the trap token's policy") (hashFromBytes (BS.replicate 28 0xaa))))
    , AssetName (SBS.toShort "trap")
    )

{- | What the chain of the world would answer to the derivation, from the transactions it accepted: the live outputs (created and not yet spent) that
hold an asset, and the live outputs that carry a reference script. A recorded answer of the whole deployment, for the real derivation.
-}
worldDerivationAccess :: World -> IO DerivationAccess
worldDerivationAccess world = do
    transactions <- accepted world
    let inputsOf tx = toList (tx ^. bodyTxL . inputsTxBodyL)
        outputsOf tx = [(TxIn (txIdTx tx) (TxIx (fromIntegral ix)), out) | (ix, out) <- zip [0 :: Int ..] (toList (tx ^. bodyTxL . outputsTxBodyL))]
        spent = Set.fromList (concatMap inputsOf transactions)
        live = Map.withoutKeys (Map.fromList (concatMap outputsOf transactions)) spent
    pure
        DerivationAccess
            { daHolding = \asset -> pure [(reference, out) | (reference, out) <- Map.toList live, holdsAsset asset out]
            , daCarrying = \hash ->
                pure [(reference, out) | (reference, out) <- Map.toList live, SJust script <- [out ^. referenceScriptTxOutL], hashScript script == hash]
            }

-- | Whether an output holds a unit of the asset.
holdsAsset :: Asset -> TxOut ConwayEra -> Bool
holdsAsset (policy, name) out =
    let MaryValue _ (MultiAsset assets) = out ^. valueTxOutL
     in maybe False (> 0) (Map.lookup policy assets >>= Map.lookup name)

-- | The resolver the commands have in production, over what the world's chain answers: the real derivation, not a stand-in that names the registry.
worldDerivedResolver :: World -> IO RegistryResolver
worldDerivedResolver world = resolverOverAccess <$> worldDerivationAccess world

{- | A registry deployed on the mock chain with the terms the deploy command can give it: the release fixes the checkpoint amounts, the minimum ADA and the
termination carrier, and only the application parameters and the bound F are the deployer's. The derivation reads exactly these. The blueprint is the file
the environment variable names.
-}
releaseWorld :: Maybe Natural -> String -> IO World
releaseWorld = releaseWorldWith id

-- | The same registry with the release's checkpoint terms altered by a function: a registry deployed with other terms than the release's.
releaseWorldWith :: (CheckpointTerms -> CheckpointTerms) -> Maybe Natural -> String -> IO World
releaseWorldWith alter bound variable = do
    blueprint <- getEnv variable >>= loadBlueprint >>= either fail pure
    newWorldWith
        testTerms
            { registryCheckpointTerms = alter (releaseCheckpointTerms 0)
            , registryMinimumAda = releaseMinimumAda
            , registryTerminationCarrier = releaseTerminationCarrier
            , registryMaxEquivocators = bound
            }
        blueprint
        1_000
