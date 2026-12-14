{-# LANGUAGE NumericUnderscores #-}

-- | Prints the identities of the registry the devnet journey creates, one
-- @label|value@ row each, in the labels of the identities page.
--
-- The terms are the journey's own ('devnetTerms', the module the journey
-- imports). The scripts are the library's derivation
-- ('deriveAttestedRegistryScripts') over the blueprint built from the
-- repository's sources and the state script of the pinned Singular release,
-- derived for two reference seeds: the program stops with an error unless the
-- application and the state script are the same for both and the checkpoint
-- validator is not, so the statement that only the checkpoint validator depends
-- on the seed is derived, not declared. Run through
-- @scripts/registry-identities.sh@.
module Main (main) where

import Cardano.KERI.AID.Application (
    ApplicationParameters (..),
    OutputReference (..),
    RegistryIdentity (..),
 )
import Cardano.KERI.AID.E2E.DevnetTerms (devnetTerms)
import Cardano.KERI.Deployment.AdvanceAttestationScripts (AdvanceAttestation (..))
import Cardano.KERI.Deployment.Registry (
    AttestedRegistry (..),
    RegistryScripts (..),
    RegistryTerms (..),
    deriveAttestedRegistryScripts,
 )
import Cardano.KERI.Deployment.Registry.Transaction.Attestation (AttestationContext (..), deriveFreshnessPolicy)
import Cardano.KERI.Deployment.Script (
    CheckpointTerms (..),
    ScriptArtifact (..),
    loadBlueprint,
    scriptHashBytes,
 )
import Control.Monad (unless)
import Data.ByteArray.Encoding (Base (Base16), convertToBase)
import Data.ByteString (ByteString)
import Data.ByteString qualified as BS
import Data.ByteString.Char8 qualified as BC
import Data.ByteString.Short qualified as SBS
import System.Environment (getArgs)

hexOf :: ByteString -> String
hexOf = BC.unpack . convertToBase Base16

row :: String -> String -> IO ()
row label value = putStrLn (label <> "|" <> value)

main :: IO ()
main = do
    [blueprintPath] <- getArgs
    blueprint <- loadBlueprint blueprintPath >>= either fail pure
    let derive seed =
            either fail pure (deriveAttestedRegistryScripts devnetTerms seed blueprint)
    first <- derive (OutputReference (BS.replicate 32 0) 0)
    second <- derive (OutputReference (BS.replicate 32 1) 1)
    let scripts = attestedScripts first
        policies = attestedPolicies first
        application = scriptsApplication scripts
        attestation = scriptsAttestation scripts
        checkpoint = scriptsCheckpoint scripts
        hashOf = scriptHashBytes . artifactScriptHash
        checkpointTerms = registryCheckpointTerms devnetTerms
        parameters = registryParameters devnetTerms
    unless
        ( hashOf application == hashOf (scriptsApplication (attestedScripts second))
            && scriptsStateHash scripts == scriptsStateHash (attestedScripts second)
        )
        $ fail "the application or the state script depends on the seed"
    unless (hashOf checkpoint /= hashOf (scriptsCheckpoint (attestedScripts second))) $
        fail "the checkpoint validator does not depend on the seed"
    -- the freshness attestation policy is applied to the two release constants only: the state script and the application, which no seed changes
    let freshness scripts' = either fail pure (deriveFreshnessPolicy blueprint (AttestationContext (scriptsStateHash scripts') (hashOf (scriptsApplication scripts'))))
    freshnessPolicy <- freshness scripts
    freshnessSecond <- freshness (attestedScripts second)
    unless (hashOf freshnessPolicy == hashOf freshnessSecond) $
        fail "the freshness attestation policy depends on the seed"
    row "Network discriminator" (show (termsNetwork checkpointTerms))
    row "Registration deposit (lovelace)" (show (termsDeposit checkpointTerms))
    row "Freeze bond (lovelace)" (show (termsFreezeBond checkpointTerms))
    row "Premium (lovelace)" (show (termsPremium checkpointTerms))
    row "Registration cost (lovelace)" (show (registrationCost parameters))
    row "Minimum tip (lovelace)" (show (minimumTip parameters))
    row "Processing time (milliseconds)" (show (processTime parameters))
    row "Booking width (milliseconds)" (show (bookingWidth parameters))
    row "Checkpoint minimum ADA (lovelace)" (show (registryMinimumAda devnetTerms))
    row "Termination request carrier (lovelace)" (show (registryTerminationCarrier devnetTerms))
    row "Booking attestation policy hash" (hexOf (hashOf attestation))
    row "Booking attestation program bytes" (show (SBS.length (artifactProgram attestation)))
    row "Application script hash" (hexOf (hashOf application))
    row "Application program bytes" (show (SBS.length (artifactProgram application)))
    row "State script hash" (hexOf (scriptsStateHash scripts))
    row "State script program bytes" (show (SBS.length (scriptsStateProgram scripts)))
    row "Application and state script across two seeds" "the same"
    row "Fact policy hash" (hexOf (hashOf (attestationFact policies)))
    row "Fact policy program bytes" (show (SBS.length (artifactProgram (attestationFact policies))))
    row "Change policy hash" (hexOf (hashOf (attestationChange policies)))
    row "Change policy program bytes" (show (SBS.length (artifactProgram (attestationChange policies))))
    row "Freshness attestation policy hash" (hexOf (hashOf freshnessPolicy))
    row "Freshness attestation policy program bytes" (show (SBS.length (artifactProgram freshnessPolicy)))
    row "Checkpoint validator script hash" (hexOf (hashOf checkpoint))
    row "Checkpoint validator program bytes" (show (SBS.length (artifactProgram checkpoint)))
    row "Reference registry name" (hexOf (registryName (scriptsRegistry scripts)))
