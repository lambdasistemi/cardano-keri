{-# LANGUAGE LambdaCase #-}
{-# LANGUAGE OverloadedStrings #-}
{-# LANGUAGE RankNTypes #-}

{- |
Module      : Cardano.KERI.Deployment.Registry.Derivation
Description : The deployment of a registry, derived from its state token and the chain

A role that did not deploy a registry names it as Singular names one, by its state token, and reads the rest from public chain state: the
creating transaction of the token (Singular's mint record, the spent inputs of which hold the seed the token's name was made from), that
transaction's body (its reference inputs are the template, the application and the state script; its outputs hold the registry state and the
configuration record, whose datum gives the application parameters), the terms the release fixes, and the other published scripts by the hash of
the script each carries. The release identity and the reference record are built in memory, the same values the two files held.

Everything is read through 'DerivationAccess', so that the same derivation runs over the live provider and over recorded answers, and a refusal is
a value produced by what the chain says, before any transaction is built or sent.
-}
module Cardano.KERI.Deployment.Registry.Derivation (
    DerivationAccess (..),
    DerivationRefusal (..),
    blueprintFilePlaceholder,
    renderDerivationRefusal,
    deriveDeployment,
    koiosDerivationAccess,
) where

import Cardano.Crypto.Hash (hashToBytes)
import Cardano.KERI.AID.Application (configurationRecord)
import Cardano.KERI.AID.Application.StateTemplate (stateTemplate)
import Cardano.KERI.AID.Release (ReleaseIdentity)
import Cardano.KERI.Deployment.AdvanceAttestationScripts (AdvanceAttestation (..))
import Cardano.KERI.Deployment.Koios.RegistryRuntime (KoiosOpened (..))
import Cardano.KERI.Deployment.Koios.Runtime (ProviderUnreadable (..), providerOutage)
import Cardano.KERI.Deployment.Registry (
    AttestedRegistry (..),
    RegistryScripts (..),
    RegistryTerms (..),
    deriveAttestedRegistryScripts,
    deriveRegistryScripts,
 )
import Cardano.KERI.Deployment.Registry.Chain (RegistryRuntime (..))
import Cardano.KERI.Deployment.Registry.Deploy (releaseIdentityOf)
import Cardano.KERI.Deployment.Registry.Files (ReferenceRecord (..), ScriptReference (..))
import Cardano.KERI.Deployment.Registry.Transaction.Types (outputReferenceOf, stateTokenNameOfInput)
import Cardano.KERI.Deployment.ReleaseTerms (releaseCheckpointTerms, releaseMinimumAda, releaseTerminationCarrier)
import Cardano.KERI.Deployment.Script (Blueprint, CheckpointTerms (..), Observers (..), ScriptArtifact (..), blueprintIsAttested)
import Cardano.Ledger.Api.Tx.Out (TxOut, referenceScriptTxOutL)
import Cardano.Ledger.BaseTypes (StrictMaybe (..), TxIx (..))
import Cardano.Ledger.Conway (ConwayEra)
import Cardano.Ledger.Core (hashScript)
import Cardano.Ledger.Hashes (ScriptHash, extractHash)
import Cardano.Ledger.Mary.Value (AssetName (..), PolicyID (..))
import Cardano.Ledger.TxIn (TxId (..), TxIn (..))
import Control.Exception (Exception, throwIO, toException)
import Data.ByteString (ByteString)
import Data.ByteString.Short qualified as SBS
import Data.Functor ((<&>))
import Data.List (find, sortOn)
import Data.Map.Strict (Map)
import Data.Map.Strict qualified as Map
import Data.Maybe (isJust, listToMaybe)
import Data.Set qualified as Set
import Data.Text qualified as T
import Lens.Micro ((^.))
import Numeric.Natural (Natural)
import PlutusCore.Data (Data (..))
import Singular.CLI.Inspect qualified as Inspect
import Singular.Registry.Evidence (Evidenced (..), NoWitness)
import Singular.Registry.LedgerProvider (Asset, HistoricalTransaction (..), HistoryBlock (..), HistoryRange (..), HistoryStream (..), MintRecord (..), OutputQuery (..), ReadFailure, Session (..))
import Singular.Registry.TxBuilder.Internal (scriptHashBytes)
import Singular.State.Assemble (inlineDatumOf)

{- | What the derivation asks the chain, each question one public read through a session: Singular's mint record of an asset, the creating transaction of
an asset in the first block of its history, the live outputs under references, and the live outputs that carry a reference script.
-}
data DerivationAccess = DerivationAccess
    { daMintRecord :: Asset -> IO (Maybe MintRecord)
    , daCreation :: Asset -> TxId -> IO (Maybe HistoricalTransaction)
    -- ^ the transaction of this identifier in the first block of the history of the asset, with the outputs it created and the outputs it referenced
    , daOutputs :: [TxIn] -> IO (Map TxIn (TxOut ConwayEra))
    , daCarrying :: ScriptHash -> IO [(TxIn, TxOut ConwayEra)]
    }

-- | Why a registry's deployment cannot be derived, before anything is built.
data DerivationRefusal
    = -- | the chain does not resolve the token: no mint record, no input that made its name, no creating transaction or no configuration record
      RegistryUnresolved String
    | -- | the registry is not of the generation of the blueprint: the state policy the blueprint, the terms and the seed give (first: the blueprint's own reason when it cannot build a registry with the chain's witness fault bound, the second) is not the token's (third)
      RegistryPredatesAttestation (Either String ByteString) (Maybe Natural) ByteString
    | -- | a published output of the deployment is not found, or is not the script it must be
      ReferenceMissing String
    deriving stock (Eq, Show)

-- | Where the refusal names the blueprint file: the derivation holds a blueprint, not the path it came from, so the command that read the file fills this in.
blueprintFilePlaceholder :: String
blueprintFilePlaceholder = "<blueprint-file>"

renderDerivationRefusal :: DerivationRefusal -> String
renderDerivationRefusal = \case
    RegistryUnresolved why -> "registry-unresolved: " <> why
    RegistryPredatesAttestation derived bound expected ->
        "registry-predates-attestation: the blueprint given with --blueprint ("
            <> blueprintFilePlaceholder
            <> ") "
            <> either (\why -> "derives no state policy for a registry whose witness fault bound is F = " <> maybe "none" show bound <> " (the chain's configuration record): " <> why) (\policy -> "derives state policy " <> hex policy) derived
            <> " while the token's state policy is "
            <> hex expected
            <> ". Either that blueprint is not the one this registry was deployed with (pass the matching one with --blueprint), or the registry was deployed by another release, which this version does not act on. Nothing was built or sent."
    ReferenceMissing why -> "reference-missing: " <> why

-- | The release identity and the reference record of the registry the token names, from the blueprint and what the chain says.
deriveDeployment :: DerivationAccess -> Blueprint -> Asset -> IO (Either DerivationRefusal (ReleaseIdentity, ReferenceRecord))
deriveDeployment access blueprint token@(PolicyID statePolicyHash, AssetName tokenName) = do
    minted <- daMintRecord access token
    case minted of
        Nothing -> pure (Left (RegistryUnresolved "the chain holds no mint record of the state token"))
        Just record -> case [input | input <- mintSpentInputs record, stateTokenNameOfInput input == SBS.fromShort tokenName] of
            [] -> pure (Left (RegistryUnresolved "no input of the transaction that minted the token is the seed its name was made from"))
            seedInput : _ -> do
                created <- daCreation access token (mintTransaction record)
                case created of
                    Nothing -> pure (Left (RegistryUnresolved "the chain holds no transaction that minted the token"))
                    Just genesis -> from genesis (mintTransaction record) seedInput
  where
    from genesis genesisId seedInput =
        case listToMaybe [(toInteger index, parameters) | (TxIn _ (TxIx index), out) <- sortOn (\(TxIn _ ix, _) -> ix) (createdOutputs genesis), Just datum <- [inlineDatumOf out], Just parameters <- [configurationRecord datum]] of
            Nothing -> pure (Left (RegistryUnresolved "the creating transaction holds no configuration record"))
            Just (configurationIx, parameters) ->
                derived genesis genesisId (outputReferenceOf seedInput) configurationIx parameters

    derived genesis genesisId seed configurationIx parameters = do
        let terms = termsOf parameters
            scripts = if blueprintIsAttested blueprint then fmap attestedFor (attestedOf terms seed) else fmap (,Nothing) (plain terms seed)
        case scripts of
            -- a blueprint that cannot build the registry the chain shows (its configuration record names a witness fault bound): the deployed generation has no joint-witness
            -- registry to build, and the pinned historical attested generation lacks the validators of one. That is the same fact as a state policy that differs, not an
            -- unresolved token, and the reason given is the blueprint's own
            Left why
                | isJust (registryMaxEquivocators terms) ->
                    pure (Left (RegistryPredatesAttestation (Left why) (registryMaxEquivocators terms) (scriptHashBytes statePolicyHash)))
            Left why -> pure (Left (RegistryUnresolved ("the scripts of the registry cannot be derived: " <> why)))
            Right (registryScripts, policies)
                | scriptsStateHash registryScripts /= scriptHashBytes statePolicyHash ->
                    pure (Left (RegistryPredatesAttestation (Right (scriptsStateHash registryScripts)) (registryMaxEquivocators terms) (scriptHashBytes statePolicyHash)))
                | otherwise -> do
                    found <- discover genesis registryScripts policies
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

    -- every published output of the deployment: the template among the outputs the creating transaction referenced and that are still live (it carries no
    -- script, so no script-hash query can name it), the other scripts by the hash of the script each carries
    discover genesis scripts policies = do
        let observers = scriptsObservers scripts
            wanted =
                [ ("application", artifactScriptHash (scriptsApplication scripts))
                , ("booking attestation", artifactScriptHash (scriptsAttestation scripts))
                , ("hash proof", artifactScriptHash (observerHashProof observers))
                , ("checkpoint validator", artifactScriptHash (scriptsCheckpoint scripts))
                , ("state", statePolicyHash)
                ]
                    <> [("chunk certificate", artifactScriptHash certificate) | Just certificate <- [observerChunkCertificate (scriptsObservers scripts)]]
                    <> [("fact policy", artifactScriptHash (attestationFact attested)) | Just attested <- [policies]]
                    <> [("change policy", artifactScriptHash (attestationChange attested)) | Just attested <- [policies]]
            candidates = [ref | (ref, out) <- referenceOutputs genesis, inlineDatumOf out == Just (B (scriptsTemplate scripts))]
        live <- daOutputs access candidates
        -- the live output at the reference must carry the template too: the output the history names is the creating transaction's view, the live one is the chain's
        let templateOutput = fst <$> Map.lookupMin (Map.filter ((== Just (B (scriptsTemplate scripts))) . inlineDatumOf) live)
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
            , recordChunkCertificate = published "chunk certificate" . artifactScriptHash <$> observerChunkCertificate (scriptsObservers scripts)
            , recordCheckpoint = published "checkpoint validator" (artifactScriptHash (scriptsCheckpoint scripts))
            , recordFactPolicy = published "fact policy" . artifactScriptHash . attestationFact <$> policies
            , recordChangePolicy = published "change policy" . artifactScriptHash . attestationChange <$> policies
            , recordConfiguration = outputReferenceOf (TxIn genesisId (TxIx (fromInteger configurationIx)))
            , recordRegistryState = outputReferenceOf (TxIn genesisId (TxIx 0))
            , recordGenesis = hashToBytes (extractHash (unTxId genesisId))
            }
        )
      where
        published role hash = ScriptReference (outputReferenceOf (found Map.! role)) (scriptHashBytes hash)

{- | The derivation's reads over the live provider of an opened instance, every one through a session of the latest chain state: Singular's mint record,
the first block of the history of the state token (the creating transaction, with the outputs it created and referenced), the outputs under references
through the runtime's own read, and Singular's outputs-carrying-a-script query. A failed read, the history's too, is a failure of the run, not an answer of
the chain.
-}
koiosDerivationAccess :: KoiosOpened -> DerivationAccess
koiosDerivationAccess opened =
    DerivationAccess
        { daMintRecord = \asset -> inSession (`mintRecord` asset)
        , daCreation = creationIn opened
        , daOutputs = rtOutputs (openedRuntime opened) . Set.fromList
        , daCarrying = \hash -> inSession (\session -> outputs session (CarryingReferenceScript hash))
        }
  where
    inSession :: (Session NoWitness IO -> IO (Either ReadFailure (Evidenced NoWitness a))) -> IO a
    inSession read' =
        openedAcquire opened read' >>= \case
            Left failure -> unreadable failure
            Right (Left failure) -> unreadable failure
            Right (Right evidenced) -> pure (value evidenced)

-- | The bytes as lowercase hexadecimal text, as Singular renders them.
hex :: ByteString -> String
hex = T.unpack . Inspect.hex

{- | The provider could not be read, said as it always was: as a user error, and as the derivation's statement of an outage ('ProviderUnreadable', the same words) when the cause is the
provider's backend, so that the command that ran the derivation can say that the provider is unavailable.
-}
unreadable :: (Exception e) => e -> IO a
unreadable failure = case providerOutage (toException failure) of
    Just said -> throwIO (ProviderUnreadable ("the provider could not be read: " <> said))
    Nothing -> ioError (userError ("the provider could not be read: " <> show failure))

{- | The transaction of this identifier among the first block of the history of the asset: one block is consumed, not the stream. The history that cannot be
started or read, or whose first block cannot be read, stops the run.
-}
creationIn :: KoiosOpened -> Asset -> TxId -> IO (Maybe HistoricalTransaction)
creationIn opened asset creating =
    openedAcquire opened firstBlock >>= \case
        Left failure -> unreadable failure
        Right (Left failure) -> unreadable failure
        Right (Right found) -> pure found
  where
    firstBlock session =
        history session asset (HistoryRange Nothing Nothing) >>= \case
            Left failure -> pure (Left failure)
            Right stream ->
                nextBlock stream <&> \case
                    Left failure -> Left failure
                    Right Nothing -> Right Nothing
                    Right (Just (block, _)) -> Right (find ((== creating) . historicalId) (blockTransactions block))
