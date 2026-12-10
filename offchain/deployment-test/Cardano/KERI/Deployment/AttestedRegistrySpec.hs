{-# LANGUAGE OverloadedStrings #-}

{- |
Module      : Cardano.KERI.Deployment.AttestedRegistrySpec
Description : the registry of the attested generation, derived beside the deployed generation's

Each generation of the registry has the identities its own compiled scripts give: the
deployed generation's from its committed blueprint (@KERI_CHECKPOINT_BLUEPRINT@), the
attested generation's, with the reader inside its booking attestation and application and
the two policies that mint the change attestation the checkpoint requires, from the current
source build (@KERI_HISTORICAL_ATTESTED_BLUEPRINT@). These examples derive both over the same terms and
seed and pin what each generation's identities are: the hash and the applied program size of
every script, and the policy identifiers. A blueprint of the other generation is refused.
-}
module Cardano.KERI.Deployment.AttestedRegistrySpec (spec) where

import Cardano.KERI.AID.Application (
    ApplicationParameters (..),
    OutputReference (..),
    RegistryIdentity (..),
 )
import Cardano.KERI.AID.Application.StateTemplate (stateTemplate)
import Cardano.KERI.AID.Release (ReleaseIdentity (..))
import Cardano.KERI.Deployment.AdvanceAttestationScripts (
    AdvanceAttestation (..),
    deriveAdvanceAttestation,
    deriveAttestedCheckpoint,
 )
import Cardano.KERI.Deployment.Registry (
    AttestedRegistry (..),
    RegistryScripts (..),
    RegistryTerms (..),
    deriveAttestedRegistryScripts,
    deriveRegistryScripts,
 )
import Cardano.KERI.Deployment.Registry.Chain (termsOfIdentity)
import Cardano.KERI.Deployment.Registry.Deploy (releaseIdentityOf)
import Cardano.KERI.Deployment.Script (Blueprint, CheckpointTerms (..), Observers (..), ScriptArtifact (..), loadBlueprint, scriptHashText)
import Data.ByteArray.Encoding (Base (Base16), convertToBase)
import Data.ByteString (ByteString)
import Data.ByteString qualified as BS
import Data.ByteString.Char8 qualified as BC
import Data.ByteString.Short qualified as SBS
import Data.Either (isLeft)
import Data.Text (Text)
import Data.Text qualified as T
import Singular.Registry.TxBuilder.Internal (scriptHashBytes)
import System.Environment (getEnv)
import Test.Hspec (Spec, describe, it, shouldBe, shouldNotBe, shouldSatisfy)

terms :: RegistryTerms
terms =
    RegistryTerms
        { registryCheckpointTerms =
            CheckpointTerms
                { termsNetwork = 0
                , termsDeposit = 1_000_000_000
                , termsFreezeBond = 5_000_000
                , termsPremium = 2_000_000
                }
        , registryParameters =
            ApplicationParameters
                { registrationCost = 2
                , minimumTip = 1
                , processTime = 5
                , bookingWidth = 1
                }
        , registryMinimumAda = 2_000_000
        , registryMaxEquivocators = Nothing
        , registryTerminationCarrier = 1_000_000
        }

seed :: Word -> OutputReference
seed n = OutputReference (BS.replicate 32 0x77) (fromIntegral n)

blueprints :: IO (Blueprint, Blueprint)
blueprints = do
    deployed <- getEnv "KERI_CHECKPOINT_BLUEPRINT" >>= loadBlueprint >>= either fail pure
    attested <- getEnv "KERI_HISTORICAL_ATTESTED_BLUEPRINT" >>= loadBlueprint >>= either fail pure
    pure (deployed, attested)

derive :: Word -> IO (RegistryScripts, AttestedRegistry)
derive n = do
    (deployed, attested) <- blueprints
    old <- either fail pure (deriveRegistryScripts stateTemplate terms (seed n) deployed)
    new <- either fail pure (deriveAttestedRegistryScripts stateTemplate terms (seed n) attested)
    pure (old, new)

hashOf :: ScriptArtifact -> Text
hashOf = scriptHashText . artifactScriptHash

hexOf :: ByteString -> String
hexOf = BC.unpack . convertToBase Base16

-- | The identities of a derived registry: the hash and the applied program size of each script it holds, by name.
identities :: RegistryScripts -> [(Text, Text, Int)]
identities scripts =
    [ ("booking attestation", hashOf (scriptsAttestation scripts), size (scriptsAttestation scripts))
    , ("application", hashOf (scriptsApplication scripts), size (scriptsApplication scripts))
    , ("state", T.pack (hexOf (scriptsStateHash scripts)), SBS.length (scriptsStateProgram scripts))
    , ("checkpoint", hashOf (scriptsCheckpoint scripts), size (scriptsCheckpoint scripts))
    ]
        <> [ (name, hashOf artifact, size artifact)
           | (name, artifact) <-
                [ ("hash proof", observerHashProof observers)
                , ("lifecycle observer", observerLifecycle observers)
                , ("advance observer", observerAdvance observers)
                , ("enforcement observer", observerEnforcement observers)
                , ("entitlement observer", observerEntitlement observers)
                ]
           ]
  where
    observers = scriptsObservers scripts

size :: ScriptArtifact -> Int
size = SBS.length . artifactProgram

spec :: Spec
spec = describe "the registry of the attested generation" $ do
    it "derives both protected mint policies for a joint-witness release identity" $ do
        (historical, archived) <- blueprints
        current <- getEnv "KERI_ATTESTED_BLUEPRINT" >>= loadBlueprint >>= either fail pure
        (_, ordinary) <- derive 0
        let identity = (releaseIdentityOf terms (attestedScripts ordinary)){riMaxEquivocators = Just 1}
            protectedTerms = termsOfIdentity identity
        deriveAttestedRegistryScripts stateTemplate protectedTerms (seed 0) archived `shouldSatisfy` isLeft
        protected <- either fail pure (deriveAttestedRegistryScripts stateTemplate protectedTerms (seed 0) current)
        artifactBlueprintTitle (scriptsAttestation (attestedScripts protected))
            `shouldBe` "booking_attestation.witnessed_booking.mint"
        artifactBlueprintTitle (attestationChange (attestedPolicies protected))
            `shouldBe` "advance_attestation.joint_advance.mint"
        riMaxEquivocators (releaseIdentityOf protectedTerms (attestedScripts protected)) `shouldBe` Just 1
        deriveRegistryScripts stateTemplate protectedTerms (seed 0) historical `shouldSatisfy` isLeft
    it "derives, for each generation, the identities recorded for it: nothing is asked to equal the other generation's" $ do
        (old, new) <- derive 0
        identities old
            `shouldBe` [ ("booking attestation", "58854d37463e29fedf5990994f5e5e988770948d9cd1ca0e53e971ea", 9_261)
                       , ("application", "ef613f113b7d89aaa0fc62b172f1c5569d7bd3d38bf735a36403a941", 10_856)
                       , ("state", "8a3f009a2f710f3a8335f46038f4f7ded286c7ea4ec1a8582eed500f", 7_786)
                       , ("checkpoint", "738dc75d29890a795d427e08bbedd1e166bd98b5f39e5d01c5fc70fe", 8_957)
                       , ("hash proof", "2f4f20ad4e4362ce8e18848c7a69515a0de5a5efe561cc4ebcdd5221", 8_732)
                       , ("lifecycle observer", "ae83b475c9644bac95cb41445635a3e9350ac6e25cf42d7127a01369", 7_689)
                       , ("advance observer", "dfc594bd657b02450e5be5fb35216fffaa93d187fed89d5fed9ca68e", 15_710)
                       , ("enforcement observer", "6e1bc4ed70db78bc93104c3f59b019d9da0d251c73c70cce38f80388", 6_571)
                       , ("entitlement observer", "96c6390c733790db2c45e58ce318c4bb310efbc957703feca58057bd", 4_401)
                       ]
        identities (attestedScripts new)
            `shouldBe` [ ("booking attestation", "48c774eb99ff22839f1412252cb5a8ef972e7167f4d27f4d9964361b", 16_110)
                       , ("application", "8420ecc9cf2b899cb2c3c09f8fbb6e7cf6a3652205604057731d01bb", 11_099)
                       , ("state", "ce5c96938447a57944bba0361e8b588e6eb49f13a3a4186cd2bca031", 7_786)
                       , ("checkpoint", "18380204de0386c075857d884d69a48100ba921b4c839ceae6e4d293", 10_453)
                       , ("hash proof", "de76cf33cb192804ab782f38dc507957bc5a8ea9223c816812bbd027", 9_079)
                       , ("lifecycle observer", "626af8849a0176ebb1fd2237620731cd07e3714b6a902d44636b14c4", 14_049)
                       , ("advance observer", "c802e0b69cddbf28c4aa87bc479c112cea47edab7ca45d1cfa9daf96", 22_026)
                       , ("enforcement observer", "734d993b8a1e5cda7de04c1b2bc0310937299383336573ac6a550033", 12_842)
                       , ("entitlement observer", "686c4a4c74b0ed4c268fabbdb8c93066e872dd2cd225c942af40f9c8", 4_527)
                       ]
        -- the registry's name follows from the terms and the seed, so it is the same; its state policy follows from the application,
        -- so it is each generation's own
        (hexOf (registryName (scriptsRegistry old)), hexOf (registryName (scriptsRegistry (attestedScripts new)))) `shouldBe` ("0fdc979b0ee8d588a1f66290f9fa8a75fb783b35f176f061f2c6fea5a79f1753", "0fdc979b0ee8d588a1f66290f9fa8a75fb783b35f176f061f2c6fea5a79f1753")
    it "refuses a blueprint of the other generation, in each direction" $ do
        (deployed, attested) <- blueprints
        deriveAttestedRegistryScripts stateTemplate terms (seed 0) deployed `shouldSatisfy` isLeft
        deriveRegistryScripts stateTemplate terms (seed 0) attested `shouldSatisfy` isLeft
    it "derives its checkpoint and its two policies by the derivations of the policies" $ do
        (_, attested) <- blueprints
        (_, new) <- derive 0
        policies <- either fail pure (deriveAdvanceAttestation attested)
        attestedPolicies new `shouldBe` policies
        checkpoint <-
            either
                fail
                pure
                ( deriveAttestedCheckpoint
                    (registryCheckpointTerms terms)
                    (scriptsRegistry (attestedScripts new))
                    (scriptHashBytes (artifactScriptHash (scriptsApplication (attestedScripts new))))
                    policies
                    (scriptsObservers (attestedScripts new))
                    attested
                )
        scriptsCheckpoint (attestedScripts new) `shouldBe` checkpoint
    it "depends on the seed in its checkpoint validator only, as the deployed generation does" $ do
        (_, a) <- derive 0
        (_, b) <- derive 1
        attestedPolicies a `shouldBe` attestedPolicies b
        scriptsApplication (attestedScripts a) `shouldBe` scriptsApplication (attestedScripts b)
        scriptsStateHash (attestedScripts a) `shouldBe` scriptsStateHash (attestedScripts b)
        hashOf (scriptsCheckpoint (attestedScripts a)) `shouldNotBe` hashOf (scriptsCheckpoint (attestedScripts b))
    it "is refused over the blueprint of the deployed generation, which carries no change policy" $ do
        (deployed, _) <- blueprints
        deriveAttestedRegistryScripts stateTemplate terms (seed 0) deployed `shouldSatisfy` isLeft
    it "has the policy identifiers and applied program sizes recorded for it" $ do
        (old, new) <- derive 0
        let policies = attestedPolicies new
            scripts = attestedScripts new
        -- the two policies depend on the version and on each other only: the identifiers do not move with the registry
        (hashOf (attestationFact policies), hashOf (attestationChange policies))
            `shouldBe` ("af4e57a8c1e04310655ecb3129aab7e1b4dd099da5a2793bd312f248", "ae83620fe6249918d8d8b6ea3e1f23d048bd403dc2ef7e3da4e6bf57")
        (size (attestationFact policies), size (attestationChange policies), size (scriptsCheckpoint scripts))
            `shouldBe` (11_461, 13_869, 10_453)
        size (scriptsCheckpoint old) `shouldBe` 8_957
        hashOf (scriptsCheckpoint scripts) `shouldBe` "18380204de0386c075857d884d69a48100ba921b4c839ceae6e4d293"
        hashOf (scriptsApplication scripts) `shouldBe` "8420ecc9cf2b899cb2c3c09f8fbb6e7cf6a3652205604057731d01bb"
        -- the deployed generation's checkpoint over the same terms and seed, for the record: it is not the attested one
        hashOf (scriptsCheckpoint old) `shouldBe` "738dc75d29890a795d427e08bbedd1e166bd98b5f39e5d01c5fc70fe"
