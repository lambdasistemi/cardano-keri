{-# LANGUAGE LambdaCase #-}
{-# LANGUAGE OverloadedStrings #-}
{-# LANGUAGE RankNTypes #-}

{- |
Module      : Cardano.KERI.Deployment.Registry.Derivation
Description : The deployment of a registry, derived from its state token and the chain

A role that did not deploy a registry names it as Singular names one, by its state token, and reads the rest from public chain state by asset, as
Singular's reader does: the registry's locator (its datum gives the seed and the application the token's name opens), the application's configuration
record (from the locator's transaction, at the application's address, its datum gives the application parameters), the state output the state token is in now (the genesis state before any fold, the folded one after), the terms the release fixes, and the
published scripts by the hash of the script each carries; the reference inputs of the transaction that created the registry are read for nothing
else. The release identity and the reference record are built in memory, the same values the two files held.

Everything is read through 'DerivationAccess', so that the same derivation runs over the live provider and over recorded answers, and a refusal is
a value produced by what the chain says, before any transaction is built or sent.
-}
module Cardano.KERI.Deployment.Registry.Derivation (
    DerivationAccess (..),
    DerivationRefusal (..),
    blueprintFilePlaceholder,
    renderDerivationRefusal,
    deriveDeployment,
    providerDerivationAccess,
) where

import Cardano.Crypto.Hash (hashFromBytes, hashToBytes)
import Cardano.KERI.AID.Application (ApplicationParameters (..), RegistryIdentity (..), configurationCheckpoint, configurationRecord)
import Cardano.KERI.AID.Release (ReleaseIdentity)
import Cardano.KERI.Deployment.AdvanceAttestationScripts (AdvanceAttestation (..))
import Cardano.KERI.Deployment.Registry (
    AttestedRegistry (..),
    RegistryScripts (..),
    RegistryTerms (..),
    deriveAttestedRegistryScripts,
    registryApplicationPolicy,
 )
import Cardano.KERI.Deployment.Registry.Deploy (releaseIdentityOf)
import Cardano.KERI.Deployment.Registry.Files (ReferenceRecord (..), ScriptReference (..))
import Cardano.KERI.Deployment.Registry.ProviderRuntime (latestSessionOf)
import Cardano.KERI.Deployment.Registry.SessionReads (ProviderUnreadable (..), providerOutage, readWords)
import Cardano.KERI.Deployment.Registry.Transaction.Types (configurationTokenName, locatorTokenName, outputReferenceOf, stateTokenNameOfInput)
import Cardano.KERI.Deployment.ReleaseTerms (releaseCheckpointTerms, releaseMinimumAda, releaseTerminationCarrier)
import Cardano.KERI.Deployment.Script (Blueprint, CheckpointTerms (..), Observers (..), ScriptArtifact (..))
import Cardano.Ledger.Address (Addr (..))
import Cardano.Ledger.Api.Tx.Out (TxOut, addrTxOutL, referenceScriptTxOutL, valueTxOutL)
import Cardano.Ledger.BaseTypes (StrictMaybe (..), TxIx (..))
import Cardano.Ledger.Conway (ConwayEra)
import Cardano.Ledger.Core (hashScript)
import Cardano.Ledger.Credential (Credential (..), StakeReference (..))
import Cardano.Ledger.Hashes (ScriptHash (..), extractHash)
import Cardano.Ledger.Mary.Value (AssetName (..), MaryValue (..), MultiAsset (..), PolicyID (..))
import Cardano.Ledger.TxIn (TxId (..), TxIn (..))
import Control.Exception (Exception (..), throwIO)
import Control.Monad (guard)
import Data.ByteString (ByteString)
import Data.ByteString.Short qualified as SBS
import Data.List (sortOn)
import Data.Map.Strict (Map)
import Data.Map.Strict qualified as Map
import Data.Maybe (isJust, listToMaybe)
import Data.Text qualified as T
import Data.Word (Word32)
import Lens.Micro ((^.))
import Numeric.Natural (Natural)
import Singular.CLI.Inspect qualified as Inspect
import Singular.Reader qualified as Reader
import Singular.Registry.ContractTable qualified as Table
import Singular.Registry.Evidence (Evidenced (..), NoWitness)
import Singular.Registry.LedgerProvider (AcquireFailure (..), Asset, LedgerProvider, OutputQuery (..), ReadFailure (..), Session (..))
import Singular.Registry.TrieState qualified as Trie
import Singular.Registry.TxBuilder.Internal (scriptHashBytes)
import Singular.State.Assemble (inlineDatumOf)
import Singular.State.Records (decodeLocatorDatum)

-- | What the derivation asks the chain, each question one public read: the live outputs that hold an asset, and the live outputs that carry a reference script.
data DerivationAccess = DerivationAccess
    { daHolding :: Asset -> IO [(TxIn, TxOut ConwayEra)]
    , daCarrying :: ScriptHash -> IO [(TxIn, TxOut ConwayEra)]
    }

-- | Why a registry's deployment cannot be derived, before anything is built.
data DerivationRefusal
    = -- | the chain does not resolve the token: no locator or no configuration record
      RegistryUnresolved String
    | -- | the registry is not of the generation of the blueprint: the checkpoint validator the blueprint, the terms and the seed give (first: the blueprint's own reason when it cannot build a registry with the chain's witness fault bound, the second) is not the one the configuration record names (third)
      RegistryPredatesAttestation (Either String ByteString) (Maybe Natural) ByteString
    | {- | what the chain shows is not a registry of this application: the locator does not open the token's name, or records another application than
      the blueprint and the configuration record give, or the configuration record is not from the locator's transaction or not at the application's address
      -}
      RegistryRefused String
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
            <> either (\why -> "derives no checkpoint validator for a registry whose witness fault bound is F = " <> maybe "none" show bound <> " (the chain's configuration record): " <> why) (\validator -> "derives checkpoint validator " <> hex validator) derived
            <> " while the registry's configuration record names checkpoint validator "
            <> hex expected
            <> ". Either that blueprint is not the one this registry was deployed with (pass the matching one with --blueprint), or the registry was deployed by another release, which this version does not act on. Nothing was built or sent."
    RegistryRefused why -> "registry-refused: " <> why
    ReferenceMissing why -> "reference-missing: " <> why

{- | The release identity and the reference record of the registry the token names, from the blueprint and what the chain says. The chain is read
by asset, in the order Singular's reader reads it: the locator, then the configuration record (it must come from the locator's transaction and sit
at the application's address), then the state output that holds the state token, then the scripts published for the registry.
-}
deriveDeployment :: DerivationAccess -> Blueprint -> Asset -> IO (Either DerivationRefusal (ReleaseIdentity, ReferenceRecord))
deriveDeployment access blueprint (PolicyID statePolicyHash, AssetName tokenName) = do
    locators <- daHolding access (PolicyID statePolicyHash, AssetName (SBS.toShort (locatorTokenName registry)))
    case locators of
        [] -> pure (Left (RegistryUnresolved "no output holds the registry's locator"))
        _ : _ : _ -> pure (Left (RegistryUnresolved "more than one output holds the registry's locator"))
        [(TxIn genesisId _, locator)] -> case recognizedLocator locator of
            Nothing -> pure (Left (RegistryUnresolved "the output that holds the locator is not a locator: it is not the state script's, unstaked, holding only the locator token, with a locator datum"))
            Just (seed, application)
                | stateTokenNameOfInput seed application /= SBS.fromShort tokenName ->
                    pure (Left (RegistryRefused "the locator's seed and application do not open the token's name"))
                | foreignApplication application ->
                    pure (Left (RegistryRefused "the locator records another application than the one the blueprint derives for this registry: a registry of another application of the same state script"))
                | otherwise -> do
                    configurations <- daHolding access (applicationPolicy application, AssetName (SBS.toShort (configurationTokenName registry)))
                    case configurations of
                        [] -> pure (Left (RegistryUnresolved "no output holds the registry's configuration token"))
                        _ : _ : _ -> pure (Left (RegistryUnresolved "more than one output holds the registry's configuration token"))
                        [(TxIn configurationTx (TxIx configurationIx), configuration)]
                            | configurationTx /= genesisId ->
                                pure (Left (RegistryRefused "the configuration record is not from the transaction that created the locator"))
                            | not (placedAt application configuration) ->
                                pure (Left (RegistryRefused "the configuration record is not at the application's address, unstaked"))
                            | otherwise -> case (inlineDatumOf configuration >>= configurationRecord, inlineDatumOf configuration >>= configurationCheckpoint) of
                                (Just parameters, Just checkpoint) -> do
                                    states <- daHolding access (PolicyID statePolicyHash, AssetName tokenName)
                                    case states of
                                        [] -> pure (Left (RegistryUnresolved "no output holds the registry's state token"))
                                        _ : _ : _ -> pure (Left (RegistryUnresolved "more than one output holds the registry's state token"))
                                        [(stateRef, state)]
                                            | Nothing <- Reader.recognizeReaderState (stateIdentity application) registryTrie (stateRef, state) ->
                                                pure (Left (RegistryRefused "the output that holds the state token is not a state Singular's reader recognises: the state script's address, unstaked, the state token alone, an inline root"))
                                            | otherwise -> derived genesisId stateRef (outputReferenceOf seed) application (fromIntegral configurationIx) parameters checkpoint
                                _ -> pure (Left (RegistryUnresolved "the output that holds the configuration token carries no configuration record"))
  where
    registry = RegistryIdentity (scriptHashBytes statePolicyHash) (SBS.fromShort tokenName)

    -- the locator as the state script holds it: its address, no stake credential, only its token and a locator datum
    recognizedLocator out = do
        guard (paymentScript out == Just (scriptHashBytes statePolicyHash) && stakeless out)
        guard (heldAssets out == Map.singleton (PolicyID statePolicyHash) (Map.singleton (AssetName (SBS.toShort (locatorTokenName registry))) 1))
        inlineDatumOf out >>= decodeLocatorDatum
    applicationPolicy bytes = PolicyID (maybe (error "an application policy is 28 bytes") ScriptHash (hashFromBytes bytes))
    -- the application policies the blueprint derives for the registry a seed opens: the application depends on the terms only through whether the registry is
    -- protected, so both are derived, each on its own (a blueprint without the joint-witness validators still gives the application), and a locator
    -- naming none of those that derive is of another application (Singular's reader refuses it before it reads a configuration)
    foreignApplication application =
        case [known | bound <- [Nothing, Just 0], Right known <- [registryApplicationPolicy (termsOf (ApplicationParameters 0 0 0 0, bound)) blueprint]] of
            [] -> False
            known -> application `notElem` known
    -- the state output is read as Singular's reader reads it: where the registry stands now, not where its genesis put it
    registryTrie = Trie.RegistryIdentity (Trie.StatePolicyId (scriptHashBytes statePolicyHash)) (AssetName tokenName)
    stateIdentity application =
        Table.ApplicationIdentity
            { Table.appliedStatePolicy = scriptHashBytes statePolicyHash
            , Table.applicationPolicy = application
            , Table.applicationScript = application
            , Table.singularReleases = []
            , Table.applicationReleases = []
            }
    -- the record is at the application's own address, as the Aiken validator requires of a configuration record
    placedAt application out = paymentScript out == Just application && stakeless out

    derived genesisId stateRef seed application configurationIx parameters checkpoint = do
        let terms = termsOf parameters
            scripts = fmap attestedFor (attestedOf terms seed)
        case scripts of
            -- a blueprint that cannot build the registry the chain shows (its configuration record names a witness fault bound): it lacks the validators of a
            -- joint-witness registry. That is the same fact as a checkpoint validator that differs, not an
            -- unresolved token, and the reason given is the blueprint's own
            Left why
                | isJust (registryMaxEquivocators terms) ->
                    pure (Left (RegistryPredatesAttestation (Left why) (registryMaxEquivocators terms) checkpoint))
            Left why -> pure (Left (RegistryUnresolved ("the scripts of the registry cannot be derived: " <> why)))
            Right (registryScripts, policies)
                | scriptsStateHash registryScripts /= scriptHashBytes statePolicyHash ->
                    pure (Left (RegistryRefused "the registry's state policy is not the state script of the release the blueprint carries"))
                | scriptHashBytes (artifactScriptHash (scriptsApplication registryScripts)) /= application ->
                    pure (Left (RegistryRefused "the locator records another application than the blueprint and the configuration record give"))
                | scriptHashBytes (artifactScriptHash (scriptsCheckpoint registryScripts)) /= checkpoint ->
                    pure (Left (RegistryPredatesAttestation (Right (scriptHashBytes (artifactScriptHash (scriptsCheckpoint registryScripts)))) (registryMaxEquivocators terms) checkpoint))
                | otherwise -> do
                    found <- discover registryScripts policies
                    pure $ fmap (build terms registryScripts policies genesisId stateRef configurationIx) found

    termsOf (parameters, bound) =
        RegistryTerms
            { registryCheckpointTerms = releaseCheckpointTerms 0
            , registryParameters = parameters
            , registryMaxEquivocators = bound
            , registryMinimumAda = releaseMinimumAda
            , registryTerminationCarrier = releaseTerminationCarrier
            }
    attestedOf terms seed = deriveAttestedRegistryScripts terms seed blueprint
    attestedFor a = (attestedScripts a, Just (attestedPolicies a))

    -- every published script of the deployment, by the hash of the script each output carries
    discover scripts policies = do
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
                    <> [("claim policy", artifactScriptHash (scriptsClaim scripts))]
        carried <- traverse (\(role, hash) -> (,) role . fmap fst . listToMaybe . sort' . filter (carries hash . snd) <$> daCarrying access hash) wanted
        pure $ case [role | (role, Nothing) <- carried] of
            missing : _ -> Left (ReferenceMissing ("the published script of the " <> missing <> " is not found among the outputs that carry it"))
            [] -> Right (Map.fromList [(role, ref) | (role, Just ref) <- carried])
    sort' = sortOn fst
    carries hash out = case out ^. referenceScriptTxOutL of
        SJust script -> hashScript script == hash
        SNothing -> False

    build terms scripts policies genesisId stateRef configurationIx found =
        ( releaseIdentityOf terms scripts
        , ReferenceRecord
            { recordNetwork = termsNetwork (registryCheckpointTerms terms)
            , recordApplication = published "application" (artifactScriptHash (scriptsApplication scripts))
            , recordState = ScriptReference (outputReferenceOf (found Map.! "state")) (scriptsStateHash scripts)
            , recordAttestation = published "booking attestation" (artifactScriptHash (scriptsAttestation scripts))
            , recordHashProof = published "hash proof" (artifactScriptHash (observerHashProof (scriptsObservers scripts)))
            , recordChunkCertificate = published "chunk certificate" . artifactScriptHash <$> observerChunkCertificate (scriptsObservers scripts)
            , recordCheckpoint = published "checkpoint validator" (artifactScriptHash (scriptsCheckpoint scripts))
            , recordFactPolicy = published "fact policy" . artifactScriptHash . attestationFact <$> policies
            , recordChangePolicy = published "change policy" . artifactScriptHash . attestationChange <$> policies
            , recordClaimPolicy = Just (published "claim policy" (artifactScriptHash (scriptsClaim scripts)))
            , recordConfiguration = outputReferenceOf (TxIn genesisId (TxIx (fromInteger configurationIx)))
            , recordRegistryState = outputReferenceOf stateRef
            , recordGenesis = hashToBytes (extractHash (unTxId genesisId))
            }
        )
      where
        published role hash = ScriptReference (outputReferenceOf (found Map.! role)) (scriptHashBytes hash)

-- | The script credential of the output's payment address.
paymentScript :: TxOut ConwayEra -> Maybe ByteString
paymentScript out = case out ^. addrTxOutL of
    Addr _ (ScriptHashObj hash) _ -> Just (scriptHashBytes hash)
    _ -> Nothing

-- | The output's address has no stake credential.
stakeless :: TxOut ConwayEra -> Bool
stakeless out = case out ^. addrTxOutL of
    Addr _ _ StakeRefNull -> True
    _ -> False

-- | What the output holds besides its lovelace.
heldAssets :: TxOut ConwayEra -> Map PolicyID (Map AssetName Integer)
heldAssets out = case out ^. valueTxOutL of
    MaryValue _ (MultiAsset assets) -> assets

{- | The derivation's reads over a ledger provider: Singular's mint record and its outputs-carrying-a-script query through a
session of the latest chain state, a transaction through the provider's client, and the outputs under references through the runtime's own read. A
failed read is a failure of the run, not an answer of the chain.
-}
providerDerivationAccess :: Word32 -> LedgerProvider NoWitness IO -> DerivationAccess
providerDerivationAccess magic provider =
    DerivationAccess
        { daHolding = \asset -> filter (holds asset . snd) <$> inSession (\session -> outputs session (HoldingAsset asset))
        , daCarrying = \hash -> inSession (\session -> outputs session (CarryingReferenceScript hash))
        }
  where
    -- what the provider answers is kept only if it holds the asset asked for
    holds (policy, name) out = Map.findWithDefault 0 name (Map.findWithDefault Map.empty policy (heldAssets out)) > 0
    inSession :: (Session NoWitness IO -> IO (Either ReadFailure (Evidenced NoWitness a))) -> IO a
    inSession read' =
        latestSessionOf provider magic read' >>= \case
            Left failure -> unreadable failure
            Right (Left failure) -> unreadable failure
            Right (Right evidenced) -> pure (value evidenced)

-- | The bytes as lowercase hexadecimal text, as Singular renders them.
hex :: ByteString -> String
hex = T.unpack . Inspect.hex

{- | The provider could not be read, said as it always was: as a user error, and as the derivation's statement of an outage ('ProviderUnreadable', the same words) when the cause is the
provider's backend, so that the command that ran the derivation can say that the provider is unavailable. A read the provider refused as unavailable is said in words.
-}
unreadable :: (Exception e) => e -> IO a
unreadable failure = case providerOutage (toException failure) of
    Just said -> throwIO (ProviderUnreadable ("the provider could not be read: " <> spoken said))
    Nothing -> ioError (userError ("the provider could not be read: " <> show failure))
  where
    -- an unavailable read, as it comes raw or inside the failure of an acquisition
    spoken said = case (fromException (toException failure), fromException (toException failure)) of
        (Just unanswered@ProviderUnavailable{}, _) -> readWords unanswered
        (_, Just (AcquisitionReadFailure unanswered@ProviderUnavailable{})) -> readWords unanswered
        _ -> said
