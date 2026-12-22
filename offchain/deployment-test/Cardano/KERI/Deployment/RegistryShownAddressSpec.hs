{-# LANGUAGE LambdaCase #-}
{-# LANGUAGE OverloadedStrings #-}

{- |
Module      : Cardano.KERI.Deployment.RegistryShownAddressSpec
Description : What ckeri prints of the provider's address holds nothing secret

An address may carry a user, a password, a token in its query and a fragment. Of it @ckeri@ prints the scheme, the host, the port
and the path: in the @source:@ line of an answer and in a refusal. An address that cannot be read as one is refused without being
repeated. That an address with nothing to hide prints as it was given is pinned by the examples of
"Cardano.KERI.Deployment.RegistryReadbackCommandSpec".
-}
module Cardano.KERI.Deployment.RegistryShownAddressSpec (spec) where

import Cardano.KERI.CLI (parseInstructionsFor, runInstructions)
import Cardano.KERI.Deployment.KelFixtures (Made (..))
import Cardano.KERI.Deployment.Registry.Command.Attestation (AttestationReadSettings (..), runAttestationReadWith)
import Cardano.KERI.Deployment.Registry.Command.Common (loadPrimaryBlueprint, productionResolver, resolveRegistryFor)
import Cardano.KERI.Deployment.Registry.Command.Read (ProviderReadOpener)
import Cardano.KERI.Deployment.RegistryAttestationCommandsSpec (Registered (..), readerOver, registered)
import Cardano.KERI.Deployment.RegistryReadbackCommandSpec (runWith, stub, withFiles)
import Cardano.KERI.Deployment.RegistryReadbackSpec (honest, providerOf, worldOf)
import Cardano.KERI.Deployment.RegistryTokenFixture (worldResolver, worldToken)
import Cardano.KERI.Deployment.RegistryUnreadSpec (refusing)
import Cardano.KERI.TestSupport.Capture (capturing)
import Control.Exception (try)
import Control.Monad (forM_)
import Control.Tracer (nullTracer)
import Data.ByteString qualified as BS
import Data.Either (fromLeft)
import Data.List (isInfixOf)
import Data.Text qualified as T
import Data.Text.Encoding qualified as T
import Singular.CLI.Trace (noTraceRequest)
import Singular.Registry.Evidence (Evidenced (..))
import Singular.Registry.LedgerProvider (Session (..), TipObservation (..))
import Singular.Registry.ProviderSettings (ProviderSettings (..))
import Singular.Registry.StateToken (parseStateToken)
import System.Environment (getEnv)
import System.Exit (ExitCode (..))
import System.IO (stderr, stdout)
import Test.Hspec (Spec, describe, it, shouldBe, shouldSatisfy)

spec :: Spec
spec = describe "what ckeri prints of the provider's address" $ do
    describe "is its scheme, host, port and path in the source line" $ do
        forM_ ["checkpoint", "status"] $ \command -> do
            it (command <> ", of a checkpoint that is found") $ do
                w <- worldOf "reference:I01"
                sourceOf =<< withFiles w (\(resolver, arguments) -> runWith (stub (honest w)) resolver (readOf command arguments))
            it (command <> ", of an identifier that has none") $ do
                w <- worldOf "reference:I01"
                sourceOf =<< withFiles w (\(resolver, arguments) -> runWith (stub (providerOf [] (const (Right [])))) resolver (readOf command arguments))
        it "attestation read" $ do
            r <- registered
            blueprint <- getEnv "KERI_ATTESTED_BLUEPRINT"
            let settings =
                    AttestationReadSettings
                        { arBlueprint = blueprint
                        , arProvider = (providerAt secretAddress){providerMagic = 42}
                        , arTrace = noTraceRequest
                        , arRegistry = worldToken (rgWorld r)
                        , arAid = T.decodeUtf8 (madeAid (rgMade r))
                        }
                chain =
                    (providerOf [] (const (Right [])))
                        { outputs = fmap (fmap (`Evidenced` Nothing)) . readerOver (rgWorld r)
                        , tipObservation = pure (Right (Evidenced (TipObservation 10_000 (BS.replicate 32 0xaa) 1 1_700_000_000) Nothing))
                        }
            sourceOf =<< captured (runAttestationReadWith (worldResolver (rgWorld r)) (stub chain :: ProviderReadOpener) settings)

    describe "keeps what is not secret of each form an address takes" $
        forM_ forms $ \(form, given, shown) ->
            it form $ do
                w <- worldOf "reference:I01"
                (outcome, out, err) <- withFiles w $ \(resolver, arguments) ->
                    runWith (stub (providerOf [] (const (Right [])))) resolver (["status", "--aid", aid] <> replacing given arguments)
                outcome `shouldBe` ExitSuccess
                take 1 (lines out) `shouldBe` ["source: " <> shown]
                holdsNoSecret (out <> err)

    -- the client takes a method before the address, which a strict parser of addresses cannot read
    it "takes an address the client takes and a strict parser cannot read, and names the setting in place of it" $
        refusing $ \port -> do
            blueprint <- getEnv "KERI_ATTESTED_BLUEPRINT"
            let given = "GET http://alice:s3cretpass@127.0.0.1:" <> show port <> "/api"
                args = ["status", "--aid", aid, "--koios-url", given, "--network-magic", "1", "--state-token", stateToken, "--blueprint", blueprint]
            instructions <- parseInstructionsFor args >>= either (fail . show) pure
            ran <- captured (runInstructions instructions)
            ran `shouldBe` (ExitFailure 12, "", "ckeri: the checkpoint could not be read from the provider at the value of --koios-url; this command sent nothing and can be run again\n")

    describe "is nothing of an address that cannot be read as one, and the refusal names where it is set" $ do
        -- the address holds the word "token", so a sentence from which the token file's name was taken out no longer holds the address as written
        forM_ [["checkpoint"], ["status"], ["attestation", "read"]] $ \command ->
            forM_ [("", []), (", with a token file whose name the address holds", ["--koios-token-file", "token"])] $ \(which, flags) ->
                it (unwords command <> which) $ do
                    blueprint <- getEnv "KERI_ATTESTED_BLUEPRINT"
                    let args = command <> ["--aid", aid, "--koios-url", unreadableAddress, "--network-magic", "1", "--state-token", stateToken, "--blueprint", blueprint] <> flags
                    instructions <- parseInstructionsFor args >>= either (fail . show) pure
                    (outcome, out, err) <- captured (runInstructions instructions)
                    outcome `shouldBe` ExitFailure 1
                    refusedWithoutRepeating (out <> err)
        it "every command that resolves the registry first: register, fold, advance, return, overlay, rules-package" $ do
            blueprint <- getEnv "KERI_ATTESTED_BLUEPRINT"
            primary <- loadPrimaryBlueprint blueprint >>= either fail pure
            token <- either (fail . T.unpack) pure (parseStateToken (T.pack stateToken))
            forM_ [Nothing, Just "token"] $ \tokenFile -> do
                resolved <- resolveRegistryFor nullTracer productionResolver "fold" blueprint (providerAt unreadableAddress){providerTokenFile = tokenFile} primary token
                either refusedWithoutRepeating (const (fail "the address was accepted")) resolved
  where
    readOf command arguments = [command, "--aid", aid] <> replacing secretAddress arguments
    replacing address = \case
        "--koios-url" : _ : rest -> "--koios-url" : address : rest
        argument : rest -> argument : replacing address rest
        [] -> []
    sourceOf (outcome, out, err) = do
        outcome `shouldBe` ExitSuccess
        take 1 (lines out) `shouldBe` ["source: http://provider.invalid:8443/api/v1"]
        holdsNoSecret (out <> err)
    refusedWithoutRepeating said = do
        said `shouldSatisfy` ("provider-not-built" `isInfixOf`)
        said `shouldSatisfy` ("--koios-url" `isInfixOf`)
        said `shouldSatisfy` (not . ("provider.invalid" `isInfixOf`))
        holdsNoSecret said
    holdsNoSecret said = forM_ secrets $ \secret -> (secret, secret `isInfixOf` said) `shouldBe` (secret, False)
    secrets = ["alice", "al%40ce", "s3cretpass", "t0kenvalue", "fr4gment"]
    forms =
        [ ("an @ in the path, nothing to hide", "http://provider.invalid/a@b", "http://provider.invalid/a@b")
        , ("a %40 in the user", "http://al%40ce:s3cretpass@provider.invalid/api", "http://provider.invalid/api")
        , ("a %40 in the path", "http://alice:s3cretpass@provider.invalid/a%40b", "http://provider.invalid/a%40b")
        , ("a scheme in capitals", "HTTP://alice:s3cretpass@provider.invalid/api?token=t0kenvalue", "HTTP://provider.invalid/api")
        , ("an IPv6 host in brackets", "http://alice:s3cretpass@[::1]:8443/api?token=t0kenvalue", "http://[::1]:8443/api")
        , ("a method before the address, which a strict parser cannot read", "GET http://alice:s3cretpass@provider.invalid/api", "the value of --koios-url")
        ]
    secretAddress = "http://alice:s3cretpass@provider.invalid:8443/api/v1?token=t0kenvalue#fr4gment"
    unreadableAddress = "ftp://alice:s3cretpass@provider.invalid/api?token=t0kenvalue"
    aid = "DKx2eNz1Wnq8AkCuLVA5IaAWze0OncYRfoF3LQG5H-PZ"
    stateToken = replicate 56 'a' <> "." <> replicate 64 'b'
    providerAt url = ProviderSettings{providerUrl = url, providerMagic = 1, providerTokenFile = Nothing, providerTimeDirectory = Nothing}
    captured action = do
        ((outcome, out), err) <-
            capturing stderr . capturing stdout $
                fromLeft ExitSuccess <$> (try action :: IO (Either ExitCode ()))
        pure (outcome, out, err)
