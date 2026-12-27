{-# LANGUAGE LambdaCase #-}
{-# LANGUAGE OverloadedStrings #-}

{- |
Module      : Cardano.KERI.Deployment.RegistryShownAddressSpec
Description : What ckeri prints of the provider's address holds nothing secret

An address may carry a user, a password, a token in its query and a fragment. Of it @ckeri@ prints the scheme, the host, the port
and the path: in the @source:@ line of an answer and in a refusal. A text that is no http or https address is refused as a wrong
setting, without being repeated. That an address with nothing to hide prints as it was given is pinned by the examples of
"Cardano.KERI.Deployment.RegistryReadbackCommandSpec".
-}
module Cardano.KERI.Deployment.RegistryShownAddressSpec (spec) where

import Cardano.KERI.CLI (parseInstructionsFor, registryRefusalOutcome)
import Cardano.KERI.Deployment.KelFixtures (Made (..))
import Cardano.KERI.Deployment.Registry.Command.Attestation (AttestationReadSettings (..), runAttestationReadWith)
import Cardano.KERI.Deployment.Registry.Command.Common (productionResolver)
import Cardano.KERI.Deployment.Registry.Command.Read (ProviderReadOpener, RegistryReadFlags (..), openRegistryProviderRead, runRegistryReadbackOver)
import Cardano.KERI.Deployment.RegistryAttestationCommandsSpec (Registered (..), readerOver, registered)
import Cardano.KERI.Deployment.RegistryReadbackCommandSpec (runWith, stub, withFiles)
import Cardano.KERI.Deployment.RegistryReadbackSpec (honest, providerOf, worldOf)
import Cardano.KERI.Deployment.RegistryTestSupport (addressOf)
import Cardano.KERI.Deployment.RegistryTokenFixture (worldResolver, worldToken)
import Cardano.KERI.TestSupport.Capture (capturing)
import Control.Exception (try)
import Control.Monad (forM_)
import Data.ByteString qualified as BS
import Data.Either (fromLeft)
import Data.List (isInfixOf)
import Data.Text qualified as Text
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
                sourceOf ExitSuccess =<< withFiles w (\(resolver, arguments) -> runWith (stub (honest w)) resolver (readOf command arguments))
            it (command <> ", of an identifier that has none") $ do
                w <- worldOf "reference:I01"
                -- the provider shows nothing, so the status is not decided: status 17, and the source line all the same
                sourceOf (ExitFailure 17) =<< withFiles w (\(resolver, arguments) -> runWith (stub (providerOf [] (const (Right [])))) resolver (readOf command arguments))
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
            sourceOf ExitSuccess =<< captured (runAttestationReadWith (worldResolver (rgWorld r)) (stub chain :: ProviderReadOpener) settings)

    describe "keeps what is not secret of each form an address takes" $
        forM_ forms $ \(form, given, shown) ->
            it form $ do
                w <- worldOf "reference:I01"
                (outcome, out, err) <- withFiles w $ \(resolver, arguments) ->
                    runWith (stub (providerOf [] (const (Right [])))) resolver (["status", "--aid", aid] <> replacing given arguments)
                outcome `shouldBe` ExitFailure 17
                take 1 (lines out) `shouldBe` ["source: " <> shown]
                holdsNoSecret (out <> err)

    describe "is nothing of a text that is no http or https address: a wrong setting, status 2, before anything is read" $ do
        forM_ refused $ \(form, given) -> do
            it ("every command that reads the chain, " <> form) $ do
                blueprint <- getEnv "KERI_ATTESTED_BLUEPRINT"
                -- the addresses hold the word "token", so a sentence from which the token file's name was taken out would no longer hold the address as written
                forM_ (lineRead <> [command <> ["--koios-token-file", "token"] | command <- reads']) $ \command -> do
                    let args = command <> ["--koios-url", given, "--network-magic", "1", "--state-token", stateToken, "--blueprint", blueprint]
                    parsed <- parseInstructionsFor args
                    case parsed of
                        Right _ -> fail ("the address was accepted by " <> unwords command)
                        Left errors -> do
                            let (status, printed) = registryRefusalOutcome errors
                            status `shouldBe` ExitFailure 2
                            take 1 printed `shouldBe` ["ckeri: --koios-url is not an http or https address"]
                            holdsNoSecret (unlines printed)
                            unlines printed `shouldSatisfy` (not . ("provider.invalid" `isInfixOf`))
            it ("the read of checkpoint and status called with such an address, " <> form) $ do
                blueprint <- getEnv "KERI_ATTESTED_BLUEPRINT"
                token <- either (fail . show) pure (parseStateToken (Text.pack stateToken))
                let flags = RegistryReadFlags (Just stateToken) Nothing (Just blueprint) (Just 1) Nothing Nothing Nothing
                ran <- captured (runRegistryReadbackOver productionResolver openRegistryProviderRead flags token blueprint (Text.pack given) (Text.pack aid))
                ran `shouldBe` (ExitFailure 2, "", "ckeri: --koios-url is not an http or https address\nnothing was submitted; nothing was spent\n")
  where
    readOf command arguments = [command, "--aid", aid] <> replacing secretAddress arguments
    replacing address = \case
        "--koios-url" : _ : rest -> "--koios-url" : address : rest
        argument : rest -> argument : replacing address rest
        [] -> []
    sourceOf expected (outcome, out, err) = do
        outcome `shouldBe` expected
        take 1 (lines out) `shouldBe` ["source: http://provider.invalid:8443/api/v1"]
        holdsNoSecret (out <> err)
    holdsNoSecret said = forM_ secrets $ \secret -> (secret, secret `isInfixOf` said) `shouldBe` (secret, False)
    secrets = ["alice", "al%40ce", "s3cretpass", "t0kenvalue", "fr4gment"]
    forms =
        [ ("a %40 in the user", "http://al%40ce:s3cretpass@provider.invalid/api", "http://provider.invalid/api")
        , ("a %40 in the path", "http://alice:s3cretpass@provider.invalid/a%40b", "http://provider.invalid/a%40b")
        , ("a scheme in capitals", "HTTP://alice:s3cretpass@provider.invalid/api?token=t0kenvalue", "HTTP://provider.invalid/api")
        , ("an IPv6 host in brackets", "http://alice:s3cretpass@[::1]:8443/api?token=t0kenvalue", "http://[::1]:8443/api")
        , ("a space in the path beside a secret, shown as it was written", "http://alice:s3cretpass@provider.invalid/a b", "http://provider.invalid/a b")
        ]
    refused =
        [ ("another scheme", "ftp://alice:s3cretpass@provider.invalid/api?token=t0kenvalue")
        , ("a method before the address", "GET http://alice:s3cretpass@provider.invalid/api?token=t0kenvalue")
        , ("an @ after the host", "http://alice:s3cretpass@provider.invalid/token/a@b")
        ]
    reads' = [["checkpoint", "--aid", aid], ["status", "--aid", aid]]
    lineRead =
        reads'
            <> [["attestation", "read", "--aid", aid]]
            <> [ ["registry", verb, "--signing-key", "payment.skey"] <> own
               | (verb, own) <-
                    [ ("register", ["--kli-export", "export.json"])
                    , ("fold", [])
                    , ("advance", ["--aid", aid, "--rotation-export", "export.json"])
                    , ("return", ["--request", replicate 64 'a' <> "#0"])
                    ]
               ]
            <> [["registry", "overlay", "--overlay-out", "overlay.json"], ["registry", "rules-package", "--rules", "rules", "--package-out", "package"]]
    secretAddress = "http://alice:s3cretpass@provider.invalid:8443/api/v1?token=t0kenvalue#fr4gment"
    aid = "DKx2eNz1Wnq8AkCuLVA5IaAWze0OncYRfoF3LQG5H-PZ"
    stateToken = replicate 56 'a' <> "." <> replicate 64 'b'
    providerAt url = ProviderSettings{providerUrl = addressOf url, providerMagic = 1, providerTokenFile = Nothing, providerTimeDirectory = Nothing}
    captured action = do
        ((outcome, out), err) <-
            capturing stderr . capturing stdout $
                fromLeft ExitSuccess <$> (try action :: IO (Either ExitCode ()))
        pure (outcome, out, err)
