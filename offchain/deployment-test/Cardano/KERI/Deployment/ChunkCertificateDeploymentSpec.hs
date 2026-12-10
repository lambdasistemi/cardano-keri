{- |
Module      : Cardano.KERI.Deployment.ChunkCertificateDeploymentSpec
Description : The chunk-certificate policy is derived beside the premint, and the premint is applied to it

A premint of an event over 1,024 bytes accepts a claimed chunk value only with a certificate under the certificate policy, so the
premint is applied to that policy's hash. The blueprint of the deployed generation holds neither the policy nor the parameter, and
derives as it always did.
-}
module Cardano.KERI.Deployment.ChunkCertificateDeploymentSpec (spec) where

import Cardano.KERI.Deployment.Script (
    Observers,
    ScriptArtifact (..),
    deployedCheckpointTerms,
    deriveObserverScripts,
    extractCompiledCodeExact,
    loadBlueprint,
    observerChunkCertificate,
    observerHashProof,
    scriptHashBytes,
 )
import Cardano.KERI.Deployment.ScriptArityFixture (appliedArguments)
import PlutusCore.Data (Data (..))
import System.Environment (getEnv)
import Test.Hspec (Spec, describe, it, shouldBe, shouldNotBe)

deriveFrom :: String -> IO (Observers, FilePath)
deriveFrom variable = do
    path <- getEnv variable
    blueprint <- loadBlueprint path >>= either fail pure
    observers <- either fail pure (deriveObserverScripts deployedCheckpointTerms blueprint)
    pure (observers, path)

premintArguments :: String -> Observers -> IO [Data]
premintArguments variable observers = do
    path <- getEnv variable
    blueprint <- loadBlueprint path >>= either fail pure
    raw <-
        maybe
            (fail "hash_proof.hash_proof.mint not in the blueprint")
            pure
            (extractCompiledCodeExact "hash_proof.hash_proof.mint" blueprint)
    either fail pure (appliedArguments raw (artifactProgram (observerHashProof observers)))

spec :: Spec
spec = describe "the chunk-certificate policy in the deployment" $ do
    it "is derived from the current blueprint as a minting policy" $ do
        (observers, _) <- deriveFrom "KERI_ATTESTED_BLUEPRINT"
        certificate <- maybe (fail "no chunk-certificate artifact") pure (observerChunkCertificate observers)
        artifactName certificate `shouldBe` "chunk-certificate"
        artifactRole certificate `shouldBe` "minting-policy"
        artifactBlueprintTitle certificate `shouldBe` "chunk_certificate.chunk_certificate.mint"
    it "is the one argument the premint is applied to" $ do
        (observers, _) <- deriveFrom "KERI_ATTESTED_BLUEPRINT"
        certificate <- maybe (fail "no chunk-certificate artifact") pure (observerChunkCertificate observers)
        arguments <- premintArguments "KERI_ATTESTED_BLUEPRINT" observers
        arguments `shouldBe` [B (scriptHashBytes (artifactScriptHash certificate))]
    it "leaves the deployed generation's premint parameter-free and derives no certificate policy" $ do
        (observers, _) <- deriveFrom "KERI_CHECKPOINT_BLUEPRINT"
        fmap artifactName (observerChunkCertificate observers) `shouldBe` Nothing
        arguments <- premintArguments "KERI_CHECKPOINT_BLUEPRINT" observers
        arguments `shouldBe` []
    it "gives the current premint another identity than the deployed generation's" $ do
        (current, _) <- deriveFrom "KERI_ATTESTED_BLUEPRINT"
        (deployed, _) <- deriveFrom "KERI_CHECKPOINT_BLUEPRINT"
        artifactScriptHash (observerHashProof current)
            `shouldNotBe` artifactScriptHash (observerHashProof deployed)
