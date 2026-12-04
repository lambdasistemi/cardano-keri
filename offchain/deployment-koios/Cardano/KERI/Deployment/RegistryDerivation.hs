{-# LANGUAGE LambdaCase #-}
{-# LANGUAGE OverloadedStrings #-}

{- |
Module      : Cardano.KERI.Deployment.RegistryDerivation
Description : The deployment of a registry, derived from its state token and the chain

A role that did not deploy a registry names it as Singular names one, by its state token, and reads the rest from public chain state: the
creating transaction of the token (Singular's mint record, the spent inputs of which hold the seed the token's name was made from), that
transaction's body (its reference inputs are the template, the application and the state script; its outputs hold the registry state and the
configuration record, whose datum gives the application parameters), the terms the release fixes, and the other published scripts by the hash of
the script each carries. The release identity and the reference record are built in memory, the same values the two files held.

Everything is read through 'DerivationAccess', so that the same derivation runs over the live provider and over recorded answers, and a refusal is
a value produced by what the chain says, before any transaction is built or sent.
-}
module Cardano.KERI.Deployment.RegistryDerivation (
    DerivationAccess (..),
    DerivationRefusal (..),
    renderDerivationRefusal,
    deriveDeployment,
) where

import Cardano.Crypto.Hash (hashToBytes)
import Cardano.KERI.AID.Application (configurationRecord, stateTokenName)
import Cardano.KERI.AID.Application.StateTemplate (stateTemplate)
import Cardano.KERI.AID.E2E.Datum (rawInlineData)
import Cardano.KERI.AID.Release (ReleaseIdentity)
import Cardano.KERI.Deployment.AdvanceAttestationScripts (AdvanceAttestation (..))
import Cardano.KERI.Deployment.Registry (
    AttestedRegistry (..),
    RegistryScripts (..),
    RegistryTerms (..),
    deriveAttestedRegistryScripts,
    deriveRegistryScripts,
 )
import Cardano.KERI.Deployment.RegistryDeploy (releaseIdentityOf)
import Cardano.KERI.Deployment.RegistryFiles (ReferenceRecord (..), ScriptReference (..))
import Cardano.KERI.Deployment.RegistryTransactions (outputReferenceOf)
import Cardano.KERI.Deployment.ReleaseTerms (releaseCheckpointTerms, releaseMinimumAda, releaseTerminationCarrier)
import Cardano.KERI.Deployment.Script (Blueprint, CheckpointTerms (..), Observers (..), ScriptArtifact (..), blueprintIsAttested, scriptHashBytes)
import Cardano.Ledger.Api.Tx (bodyTxL)
import Cardano.Ledger.Api.Tx.Body (outputsTxBodyL, referenceInputsTxBodyL)
import Cardano.Ledger.Api.Tx.Out (TxOut, referenceScriptTxOutL)
import Cardano.Ledger.BaseTypes (StrictMaybe (..), TxIx (..))
import Cardano.Ledger.Conway (ConwayEra)
import Cardano.Ledger.Core (hashScript)
import Cardano.Ledger.Hashes (ScriptHash, extractHash)
import Cardano.Ledger.Mary.Value (AssetName (..), PolicyID (..))
import Cardano.Ledger.TxIn (TxId (..), TxIn (..))
import Cardano.Node.Client.Ledger (ConwayTx)
import Data.ByteString.Short qualified as SBS
import Data.Foldable (toList)
import Data.List (find, sortOn)
import Data.Map.Strict (Map)
import Data.Map.Strict qualified as Map
import Data.Maybe (listToMaybe)
import Lens.Micro ((^.))
import PlutusCore.Data (Data (..))
import Singular.Registry.LedgerProvider (Asset, MintRecord (..))

{- | What the derivation asks the chain, each question one public read: Singular's mint record of an asset, a transaction by its identifier
(Singular's Koios client), the live outputs under references, and the live outputs that carry a reference script.
-}
data DerivationAccess = DerivationAccess
    { daMintRecord :: Asset -> IO (Maybe MintRecord)
    , daTransaction :: TxId -> IO (Maybe ConwayTx)
    , daOutputs :: [TxIn] -> IO (Map TxIn (TxOut ConwayEra))
    , daCarrying :: ScriptHash -> IO [(TxIn, TxOut ConwayEra)]
    }

-- | Why a registry's deployment cannot be derived, before anything is built.
data DerivationRefusal
    = -- | the chain does not resolve the token: no mint record, no input that made its name, no creating transaction or no configuration record
      RegistryUnresolved String
    | -- | the registry is not of the generation of the blueprint: the state policy the terms and the seed give is not the token's
      RegistryPredatesAttestation String
    | -- | a published output of the deployment is not found, or is not the script it must be
      ReferenceMissing String
    deriving stock (Eq, Show)

renderDerivationRefusal :: DerivationRefusal -> String
renderDerivationRefusal = \case
    RegistryUnresolved why -> "registry-unresolved: " <> why
    RegistryPredatesAttestation why ->
        "registry-predates-attestation: " <> why <> "; this version cannot build transactions for it, and the registry must be deployed again with this version"
    ReferenceMissing why -> "reference-missing: " <> why

-- | The release identity and the reference record of the registry the token names, from the blueprint and what the chain says.
deriveDeployment :: DerivationAccess -> Blueprint -> Asset -> IO (Either DerivationRefusal (ReleaseIdentity, ReferenceRecord))
deriveDeployment access blueprint token@(PolicyID statePolicyHash, AssetName tokenName) = do
    minted <- daMintRecord access token
    case minted of
        Nothing -> pure (Left (RegistryUnresolved "the chain holds no mint record of the state token"))
        Just record -> case [input | input <- mintSpentInputs record, stateTokenName (outputReferenceOf input) == SBS.fromShort tokenName] of
            [] -> pure (Left (RegistryUnresolved "no input of the transaction that minted the token is the seed its name was made from"))
            seedInput : _ -> do
                created <- daTransaction access (mintTransaction record)
                case created of
                    Nothing -> pure (Left (RegistryUnresolved "the chain holds no transaction that minted the token"))
                    Just genesis -> from genesis (mintTransaction record) seedInput
  where
    from genesis genesisId seedInput =
        case listToMaybe [(index, parameters) | (index, out) <- zip [0 :: Integer ..] (toList (genesis ^. bodyTxL . outputsTxBodyL)), Just datum <- [rawInlineData out], Just parameters <- [configurationRecord datum]] of
            Nothing -> pure (Left (RegistryUnresolved "the creating transaction holds no configuration record"))
            Just (configurationIx, parameters) ->
                derived genesis genesisId (outputReferenceOf seedInput) configurationIx parameters

    derived genesis genesisId seed configurationIx parameters = do
        let terms = termsOf parameters
            scripts = if blueprintIsAttested blueprint then fmap attestedFor (attestedOf terms seed) else fmap (\s -> (s, Nothing)) (plain terms seed)
        case scripts of
            Left why -> pure (Left (RegistryUnresolved ("the scripts of the registry cannot be derived: " <> why)))
            Right (registryScripts, policies)
                | scriptsStateHash registryScripts /= scriptHashBytes statePolicyHash ->
                    pure (Left (RegistryPredatesAttestation "the state policy these terms and this seed give is not the state policy of the token"))
                | otherwise -> do
                    refs <- daOutputs access (toList (genesis ^. bodyTxL . referenceInputsTxBodyL))
                    found <- discover registryScripts policies refs
                    pure $ fmap (build terms registryScripts policies genesisId configurationIx) found

    termsOf (parameters, bound) =
        RegistryTerms
            { registryCheckpointTerms = releaseCheckpointTerms 0
            , registryParameters = parameters
            , registryMaxEquivocators = bound
            , registryMinimumAda = releaseMinimumAda
            , registryTerminationCarrier = releaseTerminationCarrier
            }
    plain terms seed = deriveRegistryScripts stateTemplate terms seed blueprint
    attestedOf terms seed = deriveAttestedRegistryScripts stateTemplate terms seed blueprint
    attestedFor a = (attestedScripts a, Just (attestedPolicies a))

    -- every published output of the deployment: the template among the creating transaction's reference inputs (it carries no script, so no
    -- script-hash query can name it), the other scripts by the hash of the script each carries
    discover scripts policies refs = do
        let observers = scriptsObservers scripts
            wanted =
                [ ("application", artifactScriptHash (scriptsApplication scripts))
                , ("booking attestation", artifactScriptHash (scriptsAttestation scripts))
                , ("hash proof", artifactScriptHash (observerHashProof observers))
                , ("checkpoint validator", artifactScriptHash (scriptsCheckpoint scripts))
                , ("state", statePolicyHash)
                ]
                    <> [("fact policy", artifactScriptHash (attestationFact attested)) | Just attested <- [policies]]
                    <> [("change policy", artifactScriptHash (attestationChange attested)) | Just attested <- [policies]]
            templateOutput = fst <$> find (\(_, out) -> rawInlineData out == Just (B (scriptsTemplate scripts))) (Map.toList refs)
        carried <- traverse (\(role, hash) -> (,) role . fmap fst . listToMaybe . sort' . filter (carries hash . snd) <$> daCarrying access hash) wanted
        pure $ case (templateOutput, [role | (role, Nothing) <- carried]) of
            (Nothing, _) -> Left (ReferenceMissing "the template: no reference input of the creating transaction holds the state template as its datum")
            (_, missing : _) -> Left (ReferenceMissing ("the published script of the " <> missing <> " is not found among the outputs that carry it"))
            (Just template, []) -> Right (template, Map.fromList [(role, ref) | (role, Just ref) <- carried])
    sort' = sortOn fst
    carries hash out = case out ^. referenceScriptTxOutL of
        SJust script -> hashScript script == hash
        SNothing -> False

    build terms scripts policies genesisId configurationIx (template, found) =
        ( releaseIdentityOf terms scripts
        , ReferenceRecord
            { recordNetwork = termsNetwork (registryCheckpointTerms terms)
            , recordTemplate = outputReferenceOf template
            , recordApplication = published "application" (artifactScriptHash (scriptsApplication scripts))
            , recordState = ScriptReference (outputReferenceOf (found Map.! "state")) (scriptsStateHash scripts)
            , recordAttestation = published "booking attestation" (artifactScriptHash (scriptsAttestation scripts))
            , recordHashProof = published "hash proof" (artifactScriptHash (observerHashProof (scriptsObservers scripts)))
            , recordCheckpoint = published "checkpoint validator" (artifactScriptHash (scriptsCheckpoint scripts))
            , recordFactPolicy = (\attested -> published "fact policy" (artifactScriptHash (attestationFact attested))) <$> policies
            , recordChangePolicy = (\attested -> published "change policy" (artifactScriptHash (attestationChange attested))) <$> policies
            , recordConfiguration = outputReferenceOf (TxIn genesisId (TxIx (fromInteger configurationIx)))
            , recordRegistryState = outputReferenceOf (TxIn genesisId (TxIx 0))
            , recordGenesis = hashToBytes (extractHash (unTxId genesisId))
            }
        )
      where
        published role hash = ScriptReference (outputReferenceOf (found Map.! role)) (scriptHashBytes hash)
