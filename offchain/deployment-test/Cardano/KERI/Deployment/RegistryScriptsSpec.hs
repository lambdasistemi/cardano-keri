{-# LANGUAGE OverloadedStrings #-}

{- |
Module      : Cardano.KERI.Deployment.RegistryScriptsSpec
Description : one set of terms feeds the checkpoint validator and the application

The checkpoint validator and the application each carry the deposit, the
freeze bond, the premium and the network. Nothing on chain binds the two, so
the derivation takes them once. The expected applications below spell the
numbers out from the Aiken connected scenario (a deposit of 1,000,000,000, a
freeze bond of 5,000,000, a premium of 2,000,000, 5,000,000 of minimum ADA) and
apply the compiled programs from them directly.
-}
module Cardano.KERI.Deployment.RegistryScriptsSpec (spec) where

import Cardano.KERI.AID.Application (
    ApplicationParameters (..),
    OutputReference (..),
    RegistryIdentity (..),
    stateScriptHash,
    stateTokenName,
 )
import Cardano.KERI.AID.Release (releaseClaimTerms)
import Cardano.KERI.Deployment.AdvanceAttestationScripts (AdvanceAttestation (..))
import Cardano.KERI.Deployment.Registry (
    AttestedRegistry (..),
    RegistryScripts (..),
    RegistryTerms (..),
    deriveAttestedRegistryScripts,
    registryCreationPolicy,
    registryInitialFloor,
    registryMinimumDeposit,
 )
import Cardano.KERI.Deployment.RegistryTestSupport (registryScriptsOf)
import Cardano.KERI.Deployment.Script (
    Blueprint (..),
    CheckpointTerms (..),
    Observers (..),
    ScriptArtifact (..),
    Validator (..),
    applyCheckpointParams,
    applyDataArgs,
    loadBlueprint,
    observerArtifacts,
    requireValidator,
 )
import Cardano.KERI.Deployment.Script qualified as Script
import Data.Aeson qualified as Aeson
import Data.Aeson.KeyMap qualified as KeyMap
import Data.Aeson.Types qualified as Aeson
import Data.ByteArray.Encoding (Base (Base16), convertToBase)
import Data.ByteString qualified as BS
import Data.ByteString.Short qualified as SBS
import Data.Either (fromLeft, fromRight, isLeft, isRight)
import Data.Text (Text)
import Data.Text qualified as T
import Data.Text.Encoding qualified as T
import PlutusCore.Data (Data (..))
import Singular.Registry.TxBuilder.Internal (scriptHashBytes)
import System.Environment (getEnv)
import Test.Hspec (Spec, describe, it, shouldBe, shouldNotBe, shouldSatisfy)

-- | The numbers of the Aiken connected scenario.
connectedTerms :: RegistryTerms
connectedTerms =
    RegistryTerms
        { registryCheckpointTerms =
            CheckpointTerms
                { termsNetwork = 0
                , termsDeposit = 1_000_000_000
                , termsFreezeBond = 5_000_000
                , termsPremium = 2_000_000
                , termsClaim = releaseClaimTerms
                }
        , registryParameters =
            ApplicationParameters
                { registrationCost = 2
                , minimumTip = 1
                , processTime = 5
                , bookingWidth = 1
                }
        , registryMinimumAda = 5_000_000
        , registryMaxEquivocators = Nothing
        , registryTerminationCarrier = 1_000_000
        }

seedOf :: Integer -> OutputReference
seedOf = OutputReference (BS.replicate 32 0x77)

derivedAttestedWith :: RegistryTerms -> OutputReference -> IO AttestedRegistry
derivedAttestedWith terms seed = do
    path <- getEnv "KERI_ATTESTED_BLUEPRINT"
    blueprint <- loadBlueprint path >>= either fail pure
    either fail pure (deriveAttestedRegistryScripts terms seed blueprint)

derivedWith :: RegistryTerms -> OutputReference -> IO RegistryScripts
derivedWith terms seed = do
    path <- getEnv "KERI_ATTESTED_BLUEPRINT"
    blueprint <- loadBlueprint path >>= either fail pure
    either fail pure (registryScriptsOf terms seed blueprint)

-- | A compiled program of the blueprint, by title.
programOf :: Text -> IO (Script.Validator, SBS.ShortByteString)
programOf title = do
    path <- getEnv "KERI_ATTESTED_BLUEPRINT"
    blueprint <- loadBlueprint path >>= either fail pure
    either fail pure (requireValidator blueprint title title)

withDeposit :: Integer -> RegistryTerms -> RegistryTerms
withDeposit deposit terms =
    terms{registryCheckpointTerms = (registryCheckpointTerms terms){termsDeposit = deposit}}

withBond :: Integer -> RegistryTerms -> RegistryTerms
withBond bond terms =
    terms{registryCheckpointTerms = (registryCheckpointTerms terms){termsFreezeBond = bond}}

withPremium :: Integer -> RegistryTerms -> RegistryTerms
withPremium premium terms =
    terms{registryCheckpointTerms = (registryCheckpointTerms terms){termsPremium = premium}}

withNetwork :: Integer -> RegistryTerms -> RegistryTerms
withNetwork network terms =
    terms{registryCheckpointTerms = (registryCheckpointTerms terms){termsNetwork = network}}

withMinimumAda :: Integer -> RegistryTerms -> RegistryTerms
withMinimumAda minimumAda terms = terms{registryMinimumAda = minimumAda}

withCarrier :: Integer -> RegistryTerms -> RegistryTerms
withCarrier carrier terms = terms{registryTerminationCarrier = carrier}

spec :: Spec
spec = describe "a registry's scripts" $ do
    it "the floors are the connected scenario's: the booking floor and the fold's floor" $ do
        registryMinimumDeposit connectedTerms `shouldBe` 1_010_000_000
        registryInitialFloor connectedTerms `shouldBe` 1_012_000_000
    it "the application carries the floors and the checkpoint the amounts, as written out" $ do
        attested <- derivedAttestedWith connectedTerms (seedOf 0)
        let scripts = attestedScripts attested
        (_, applicationProgram) <- programOf "keri_application.keri_application.mint"
        (_, checkpointProgram) <- programOf "checkpoint_register.checkpoint_register.spend"
        let observers = scriptsObservers scripts
            hashOf = scriptHashBytes . artifactScriptHash
        artifactProgram (scriptsApplication scripts)
            `shouldBe` applyDataArgs
                [ B stateScriptHash
                , B (hashOf (scriptsAttestation scripts))
                , I 1_010_000_000
                , I 1_012_000_000
                , I 0
                , I 5_000_000
                , I 1_000_000
                ]
                applicationProgram
        artifactProgram (scriptsCheckpoint scripts)
            `shouldBe` applyDataArgs
                ( applyCheckpointParams
                    (scriptsRegistry scripts)
                    (hashOf (attestationChange (attestedPolicies attested)))
                    (hashOf (observerEnforcement observers))
                    (hashOf (observerEntitlement observers))
                    0
                    1_000_000_000
                    5_000_000
                    2_000_000
                    (hashOf (scriptsApplication scripts))
                    releaseClaimTerms
                    (hashOf (scriptsClaim scripts))
                )
                checkpointProgram
    it "the booking attestation policy is the hash-proof policy and the deposit, as written out" $ do
        scripts <- derivedWith connectedTerms (seedOf 0)
        (_, attestationProgram) <- programOf "booking_attestation.booking_attestation.mint"
        let observers = scriptsObservers scripts
            hashOf = scriptHashBytes . artifactScriptHash
        artifactProgram (scriptsAttestation scripts)
            `shouldBe` applyDataArgs
                [B (hashOf (observerHashProof observers)), I 1_000_000_000]
                attestationProgram
    it "the application is applied to the hash of that policy, and a substitute policy is another application" $ do
        base <- derivedWith connectedTerms (seedOf 0)
        other <- derivedWith (withDeposit 900_000_000 connectedTerms) (seedOf 0)
        (_, applicationProgram) <- programOf "keri_application.keri_application.mint"
        let hashOf = scriptHashBytes . artifactScriptHash
            applicationWith attestation =
                applyDataArgs
                    [ B stateScriptHash
                    , B attestation
                    , I 1_010_000_000
                    , I 1_012_000_000
                    , I 0
                    , I 5_000_000
                    , I 1_000_000
                    ]
                    applicationProgram
            attestationOf = hashOf . scriptsAttestation
        artifactProgram (scriptsApplication base)
            `shouldBe` applicationWith (attestationOf base)
        -- the application of the other deposit's attestation policy is not this application
        applicationWith (attestationOf other)
            `shouldNotBe` artifactProgram (scriptsApplication base)
        attestationOf base `shouldNotBe` attestationOf other
        -- the policy the application is applied to is not the registration observer
        attestationOf base
            `shouldNotBe` hashOf (observerLifecycle (scriptsObservers base))
    it "the new release still requires the policy, and lists it beside the observers" $ do
        scripts <- derivedWith connectedTerms (seedOf 0)
        path <- getEnv "KERI_ATTESTED_BLUEPRINT"
        current <- loadBlueprint path >>= either fail pure
        let legacy =
                current
                    { validators =
                        filter
                            (not . T.isPrefixOf "booking_attestation." . vTitle)
                            (validators current)
                    }
        fromLeft "derived" (registryScriptsOf connectedTerms (seedOf 0) legacy)
            `shouldBe` "booking-attestation compiled code not found in production blueprint"
        artifactName (scriptsAttestation scripts) `shouldBe` "booking-attestation"
        ("booking-attestation" `elem` map artifactName (observerArtifacts (scriptsObservers scripts)))
            `shouldBe` False
    it "the registration observer carries the same deposit" $ do
        base <- derivedWith connectedTerms (seedOf 0)
        other <- derivedWith (withDeposit 900_000_000 connectedTerms) (seedOf 0)
        artifactScriptHash (observerLifecycle (scriptsObservers base))
            `shouldNotBe` artifactScriptHash (observerLifecycle (scriptsObservers other))
    it "one changed amount moves the application and the checkpoint validator together" $ do
        base <- derivedWith connectedTerms (seedOf 0)
        bond <- derivedWith (withBond 6_000_000 connectedTerms) (seedOf 0)
        artifactScriptHash (scriptsApplication base)
            `shouldNotBe` artifactScriptHash (scriptsApplication bond)
        artifactScriptHash (scriptsCheckpoint base)
            `shouldNotBe` artifactScriptHash (scriptsCheckpoint bond)
        registryInitialFloor (withBond 6_000_000 connectedTerms) `shouldBe` 1_013_000_000
    it "terms the validator or the observer would refuse for every transaction are refused" $ do
        path <- getEnv "KERI_ATTESTED_BLUEPRINT"
        blueprint <- loadBlueprint path >>= either fail pure
        let derive = registryScriptsOf
            refusal terms =
                either Just (const Nothing) (derive terms (seedOf 0) blueprint)
            depositRefusal = Just "the registration deposit is below its floor: the observer refuses every registration"
            bondRefusal = Just "the freeze bond is below its floor: the checkpoint validator refuses every spend"
            premiumRefusal = Just "the premium is negative: the checkpoint validator refuses every spend"
            networkRefusal = Just "the network is not a nibble of an address header: no refund address can match"
            minimumAdaRefusal = Just "the application's minimum ADA is not the checkpoint validator's: no pending output could match it"
            carrierRefusal = Just "the termination carrier and the tip exceed the minimum ADA: a booking would leave the booker a negative premium"
        refusal (withDeposit 4_999_999 connectedTerms) `shouldBe` depositRefusal
        refusal (withBond 4_999_999 connectedTerms) `shouldBe` bondRefusal
        refusal (withDeposit 5_000_000 (withBond 5_000_000 connectedTerms)) `shouldBe` Nothing
        refusal (withPremium (-1) connectedTerms) `shouldBe` premiumRefusal
        refusal (withPremium 0 connectedTerms) `shouldBe` Nothing
        refusal (withNetwork 16 connectedTerms) `shouldBe` networkRefusal
        refusal (withNetwork (-1) connectedTerms) `shouldBe` networkRefusal
        refusal (withNetwork 15 connectedTerms) `shouldBe` Nothing
        refusal (withMinimumAda 5_000_001 connectedTerms) `shouldBe` minimumAdaRefusal
        refusal (withMinimumAda 4_999_999 connectedTerms) `shouldBe` minimumAdaRefusal
        -- the carrier and the tip (1) fit in the minimum ADA (5_000_000) up to the boundary
        refusal (withCarrier 5_000_000 connectedTerms) `shouldBe` carrierRefusal
        refusal (withCarrier 4_999_999 connectedTerms) `shouldBe` Nothing
        refusal (withCarrier (-1) connectedTerms) `shouldBe` carrierRefusal
    it "the registry is named by the seed, and the checkpoint validator follows it" $ do
        first <- derivedWith connectedTerms (seedOf 0)
        second <- derivedWith connectedTerms (seedOf 1)
        registryName (scriptsRegistry first) `shouldNotBe` registryName (scriptsRegistry second)
        registryStatePolicy (scriptsRegistry first)
            `shouldBe` registryStatePolicy (scriptsRegistry second)
        artifactScriptHash (scriptsCheckpoint first)
            `shouldNotBe` artifactScriptHash (scriptsCheckpoint second)
    it "the release constant is the hash Singular's own identity file records for its parameterless state script, and the blueprint's state validator names it" $ do
        identityPath <- getEnv "KERI_SINGULAR_SCRIPT_IDENTITY"
        identity <- either fail pure . Aeson.eitherDecodeStrict =<< BS.readFile identityPath
        let hashes = [hash | Aeson.Object entry <- fromRight [] (Aeson.parseEither (Aeson..: "validators") (identity :: Aeson.Object)), Aeson.String title <- maybe [] pure (KeyMap.lookup "title" entry), title == "singular_state.singular_state.spend", Aeson.String hash <- maybe [] pure (KeyMap.lookup "hash" entry)]
        hashes `shouldBe` [T.decodeUtf8 (convertToBase Base16 stateScriptHash)]
        blueprint <- getEnv "KERI_ATTESTED_BLUEPRINT" >>= loadBlueprint >>= either fail pure
        [vHash v | v <- validators blueprint, vTitle v == "singular_state.singular_state.spend"] `shouldBe` hashes
    it "the registry's state policy is the one constant of the Singular release, whatever the application" $ do
        scripts <- derivedWith connectedTerms (seedOf 0)
        other <- derivedWith (withDeposit 900_000_000 connectedTerms) (seedOf 0)
        registryStatePolicy (scriptsRegistry scripts) `shouldBe` stateScriptHash
        scriptsStateHash scripts `shouldBe` stateScriptHash
        scriptHashBytes (artifactScriptHash (scriptsApplication scripts))
            `shouldNotBe` scriptHashBytes (artifactScriptHash (scriptsApplication other))
        registryStatePolicy (scriptsRegistry other) `shouldBe` stateScriptHash
    it "the registry's name is opened by the seed and the application's own policy" $ do
        scripts <- derivedWith connectedTerms (seedOf 0)
        registryName (scriptsRegistry scripts)
            `shouldBe` stateTokenName (seedOf 0) (scriptHashBytes (artifactScriptHash (scriptsApplication scripts)))
    it "a blueprint whose state script is not the release's is refused, and so is one that carries none" $ do
        path <- getEnv "KERI_ATTESTED_BLUEPRINT"
        blueprint <- loadBlueprint path >>= either fail pure
        let titled = (== "singular_state.singular_state.spend") . vTitle
            altered v = v{vCompiledCode = fmap (T.map (\c -> if c == '0' then '1' else '0')) (vCompiledCode v)}
            withState f = blueprint{validators = map (\v -> if titled v then f v else v) (validators blueprint)}
        registryScriptsOf connectedTerms (seedOf 0) blueprint `shouldSatisfy` isRight
        registryScriptsOf connectedTerms (seedOf 0) (withState altered) `shouldSatisfy` isLeft
        registryScriptsOf connectedTerms (seedOf 0) blueprint{validators = filter (not . titled) (validators blueprint)}
            `shouldSatisfy` isLeft
    it "the creation policy is derived from the release alone: the state script's one constant, whatever the seed and the terms" $ do
        path <- getEnv "KERI_ATTESTED_BLUEPRINT"
        blueprint <- loadBlueprint path >>= either fail pure
        first <- derivedWith connectedTerms (seedOf 0)
        second <- derivedWith connectedTerms (seedOf 1)
        let created terms = registryCreationPolicy terms blueprint
        created connectedTerms `shouldBe` Right (registryStatePolicy (scriptsRegistry first))
        created connectedTerms `shouldBe` Right (registryStatePolicy (scriptsRegistry second))
        created (withBond 6_000_000 connectedTerms) `shouldBe` created connectedTerms
        created (withDeposit 4_999_999 connectedTerms) `shouldBe` Left "the registration deposit is below its floor: the observer refuses every registration"
