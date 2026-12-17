{-# LANGUAGE OverloadedStrings #-}

{- |
Module      : Cardano.KERI.Deployment.RegistryOverlayCommandSpec
Description : @ckeri registry overlay@ run whole: the file it writes and what it refuses (#749)

The command is run as the packaged one is, from the line a person types to the file on disk, over a registry the mock chain deployed and in a directory of
its own. A line is read by the reader the program uses and dispatched by the program's own dispatcher, with the resolver handed in.

The hashes the file must name are obtained from their producers at run time, none is written here: the application, the state program and the checkpoint
validator from the release identity of the deployed registry, and the freshness attestation policy from the record @ckeri attestation publish@ writes for
that registry.
-}
module Cardano.KERI.Deployment.RegistryOverlayCommandSpec (spec) where

import Cardano.KERI.AID.Consumer (Release (..))
import Cardano.KERI.AID.Release (ReleaseIdentity (..))
import Cardano.KERI.CLI (parseInstructionsFor, registryRefusalOutcome, runInstructionsWith)
import Cardano.KERI.Deployment.Registry.Command.Attestation (runAttestationPublishWith)
import Cardano.KERI.Deployment.Registry.Command.Common (RegistryResolver, hex)
import Cardano.KERI.Deployment.Registry.Deploy (Deployed (..))
import Cardano.KERI.Deployment.Registry.Derivation (DerivationRefusal (..), renderDerivationRefusal)
import Cardano.KERI.Deployment.Registry.Files (AttestationPolicyRecord (..), readAttestationPolicyRecord)
import Cardano.KERI.Deployment.RegistryAttestationCommandSpec (openerOver, publishSettings)
import Cardano.KERI.Deployment.RegistryBookingChain
import Cardano.KERI.Deployment.RegistryDeploySpec (walletAddress)
import Cardano.KERI.Deployment.RegistryTestSupport (receiptField, scriptedWriter, testKeyFile)
import Cardano.KERI.Deployment.RegistryTokenFixture (trapResolver, trapToken, worldResolver, worldToken)
import Cardano.KERI.TestSupport.Capture (runCaptured)
import Control.Monad (forM_)
import Data.ByteString qualified as BS
import Data.List (isInfixOf)
import Singular.CLI.FlagGroup (Signer (..))
import Singular.Provider.Koios.Wire (assetNameHex, policyHex)
import Singular.Registry.LedgerProvider (Asset)
import System.Directory (listDirectory)
import System.Environment (getEnv)
import System.Exit (ExitCode (..))
import System.FilePath ((</>))
import System.IO.Temp (withSystemTempDirectory)
import Test.Hspec

zeroLine :: String
zeroLine = "nothing was submitted; nothing was spent"

-- | The name of a freshness attestation, as a signer gives it: thirty-two bytes.
chosen :: String
chosen = concat (replicate 32 "5a")

tokenText :: Asset -> String
tokenText (policy, name) = show' (policyHex policy) <> "." <> show' (assetNameHex name)
  where
    show' = filter (/= '"') . show

-- | The line a signer types, without the burn and the output.
overlayLine :: String -> Asset -> [String]
overlayLine blueprint token =
    ["registry", "overlay", "--blueprint", blueprint, "--state-token", tokenText token, "--koios-url", "http://koios.invalid", "--network-magic", "42"]

{- | Read the line with the program's reader and run it with the program's dispatcher, over the resolver given and no provider: the exit, what was printed
and what was printed as an error. A line the reader refuses ends as the program ends it.
-}
runLine :: RegistryResolver -> [String] -> IO (ExitCode, String, String)
runLine resolver args =
    parseInstructionsFor args >>= \case
        Left errors -> let (code, said) = registryRefusalOutcome errors in pure (code, "", unlines said)
        Right instructions -> runCaptured (runInstructionsWith unreached resolver instructions)
  where
    unreached _ _ = fail "the overlay command reached the provider it has no use for"

-- | The entities of an overlay, in the order written: the label, the kind of identifier and its bytes.
entitiesOf :: String -> [(String, String, String)]
entitiesOf text = zip3 (quotedAfter "rdfs:label ") (quotedAfter "cardano:leafType ") (quotedAfter "cardano:bytesHex ")
  where
    quotedAfter key = [takeWhile (/= '"') (drop 1 (dropWhile (/= '"') written)) | written <- lines text, key `isInfixOf` written]

-- | The deployment's own hashes, in the order of the overlay, from the registry the world deployed and the record its publication writes.
deploymentHashes :: World -> FilePath -> IO [(String, String, String)]
deploymentHashes world work = do
    let identity = deployedIdentity (worldDeployed world)
        release = riRelease identity
        recordPath = work </> "attestation-reference.json"
    settings <- publishSettings world (SignerKeyFile testKeyFile) recordPath
    opener <- openerOver world walletAddress
    (code, _, err) <- runCaptured (runAttestationPublishWith (worldResolver world) (scriptedWriter opener) settings)
    (code, err) `shouldSatisfy` ((== ExitSuccess) . fst)
    record <- readAttestationPolicyRecord recordPath >>= either (fail . show) pure
    pure
        [ ("ckeri.application", "PaymentScript", hex (rlApplicationPolicy release))
        , ("ckeri.state-program", "PaymentScript", hex (rlStateProgram release))
        , ("ckeri.checkpoint", "PaymentScript", hex (riCheckpointValidator identity))
        , ("ckeri.freshness-attestation-policy", "PaymentScript", hex (attestationPolicy record))
        ]

spec :: Spec
spec = describe "#749 ckeri registry overlay, run whole" $ around_ withinOneMinute $ do
    it "names the registry's deployed scripts by the hashes of that deployment, and writes the one file" $ do
        world <- newAttestedWorld 1_000
        blueprint <- getEnv "KERI_ATTESTED_BLUEPRINT"
        withSystemTempDirectory "overlay-command" $ \work -> do
            expected <- deploymentHashes world work
            let out = work </> "out"
            earlier <- listDirectory work
            (code, _, err) <- runLine (worldResolver world) (overlayLine blueprint (worldToken world) <> ["--overlay-out", out])
            (code, err) `shouldSatisfy` ((== ExitSuccess) . fst)
            written <- readFile out
            entitiesOf written `shouldBe` expected
            listDirectory work >>= (`shouldMatchList` ("out" : earlier))
            -- every entity has an identifier of its own for cq-rdf to read
            length (filter ("cardano:hasIdentifier " `isInfixOf`) (lines written)) `shouldBe` length expected
    it "names the chosen attestation as the asset of the freshness attestation policy, after the scripts" $ do
        world <- newAttestedWorld 1_000
        blueprint <- getEnv "KERI_ATTESTED_BLUEPRINT"
        withSystemTempDirectory "overlay-command" $ \work -> do
            expected <- deploymentHashes world work
            let out = work </> "out"
                policy = last [bytes | (_, _, bytes) <- expected]
            (code, _, err) <- runLine (worldResolver world) (overlayLine blueprint (worldToken world) <> ["--burn-attestation", chosen, "--overlay-out", out])
            (code, err) `shouldSatisfy` ((== ExitSuccess) . fst)
            written <- readFile out
            entitiesOf written `shouldBe` expected <> [("signer.burn-attestation", "AssetClass", policy <> chosen)]
    it "refuses a state token the chain does not resolve, with nothing spent and nothing written" $ do
        world <- newAttestedWorld 1_000
        blueprint <- getEnv "KERI_ATTESTED_BLUEPRINT"
        withSystemTempDirectory "overlay-command" $ \work -> do
            (code, out, err) <- runLine (worldResolver world) (overlayLine blueprint trapToken <> ["--overlay-out", work </> "out"])
            code `shouldBe` ExitFailure 1
            receiptField "reason" out `shouldSatisfy` maybe False ("registry-unresolved" `isInfixOf`)
            receiptField "spend" out `shouldBe` Just zeroLine
            listDirectory work `shouldReturn` []
            err `shouldNotContain` "Usage:"
    it "refuses a registry of an earlier generation in the words of its derivation, naming the blueprint given" $ do
        world <- newAttestedWorld 1_000
        blueprint <- getEnv "KERI_ATTESTED_BLUEPRINT"
        let earlier = renderDerivationRefusal (RegistryPredatesAttestation (Right (BS.replicate 28 0x11)) Nothing (BS.replicate 28 0x22))
            resolver _ _ _ = pure (Left earlier)
        withSystemTempDirectory "overlay-command" $ \work -> do
            (code, out, _) <- runLine resolver (overlayLine blueprint (worldToken world) <> ["--overlay-out", work </> "out"])
            code `shouldBe` ExitFailure 1
            let reason = receiptField "reason" out
            reason `shouldSatisfy` maybe False ("registry-predates-attestation" `isInfixOf`)
            reason `shouldSatisfy` maybe False (blueprint `isInfixOf`)
            receiptField "spend" out `shouldBe` Just zeroLine
            listDirectory work `shouldReturn` []
    it "refuses an output file that is already there, before the registry is resolved, and leaves it as it was" $ do
        world <- newAttestedWorld 1_000
        blueprint <- getEnv "KERI_ATTESTED_BLUEPRINT"
        withSystemTempDirectory "overlay-command" $ \work -> do
            let path = work </> "out"
            writeFile path "someone else's file"
            (code, out, _) <- runLine (trapResolver "the registry was resolved for a file that cannot be written") (overlayLine blueprint (worldToken world) <> ["--overlay-out", path])
            code `shouldBe` ExitFailure 1
            receiptField "reason" out `shouldSatisfy` maybe False (("file-exists: " <> path) `isInfixOf`)
            receiptField "spend" out `shouldBe` Just zeroLine
            readFile path `shouldReturn` "someone else's file"
    it "refuses a burn token name that is not 64 hexadecimal digits when the line is read, with nothing resolved and nothing written" $ do
        world <- newAttestedWorld 1_000
        blueprint <- getEnv "KERI_ATTESTED_BLUEPRINT"
        withSystemTempDirectory "overlay-command" $ \work ->
            forM_ ["", "zz" <> drop 2 chosen, drop 1 chosen, chosen <> "5a", drop 2 chosen] $ \name -> do
                (code, _, err) <-
                    runLine
                        (trapResolver "the registry was resolved for a token name that is no token name")
                        (overlayLine blueprint (worldToken world) <> ["--burn-attestation", name, "--overlay-out", work </> "out"])
                (name, code) `shouldBe` (name, ExitFailure 2)
                err `shouldContain` "ckeri: --burn-attestation "
                err `shouldContain` "Try 'ckeri registry overlay --help'."
                listDirectory work `shouldReturn` []
