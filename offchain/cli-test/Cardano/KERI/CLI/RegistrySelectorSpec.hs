{-# LANGUAGE LambdaCase #-}
{-# LANGUAGE OverloadedStrings #-}

{- |
Module      : Cardano.KERI.CLI.RegistrySelectorSpec
Description : The four commands that act on a registry name it as Singular's commands do (#621, A-131)

Register, advance, fold and return take the registry as its state token with the network (`--state-token POLICY.NAME`), or as its address
(`--registry ADDRESS`, which holds the token and the network), from the line, the environment (`SINGULAR_STATE_TOKEN`) or the configuration file, in
Singular's own precedence and in Singular's own words. Each example runs on a line that otherwise parses, so that the one thing it is about is the only
reason it is refused, and each refusal has its accepted companion.
-}
module Cardano.KERI.CLI.RegistrySelectorSpec (spec) where

import Cardano.KERI.CLI (Instructions (..), parseInstructionsFor, registryRefusalLines)
import Cardano.KERI.Deployment.Registry.Command.Fold (RegistryFoldSettings (..))
import Cardano.KERI.Deployment.Registry.Command.Line (readRegistryLineIn)
import Control.Exception (bracket)
import Data.List (isInfixOf)
import Data.Text qualified as T
import Singular.CLI.Command (renderCLIError)
import Singular.Registry.Address (renderRegistryAddress)
import Singular.Registry.ProviderSettings (ProviderSettings (..))
import Singular.Registry.StateToken (parseStateToken)
import System.Environment (lookupEnv, setEnv, unsetEnv)
import System.IO.Temp (withSystemTempDirectory)
import Test.Hspec

policyHex, nameHex, otherNameHex :: String
policyHex = concat (replicate 28 "aa")
nameHex = concat (replicate 32 "bb")
otherNameHex = concat (replicate 32 "cc")

tokenText, otherTokenText :: String
tokenText = policyHex <> "." <> nameHex
otherTokenText = policyHex <> "." <> otherNameHex

-- | The address of the registry the token names, on a network.
addressOn :: Integer -> String -> String
addressOn magic spelling = case parseStateToken (T.pack spelling) of
    Right token | Just address <- renderRegistryAddress (fromIntegral magic) token -> T.unpack address
    _ -> error "the token or its address does not render"

-- | The rest of a fold line: the signer, the provider's URL and the blueprint and request the verb needs; the network is given or left to the registry.
rest :: [String]
rest = ["--signing-key", "payment.skey", "--koios-url", "http://koios.invalid", "--blueprint", "plutus.json", "--pending", "aa#1"]

fold :: [String] -> [String]
fold extra = ["registry", "fold"] <> rest <> extra

-- | A line, with the ambient registry sources taken away around the reading.
isolated :: IO a -> IO a
isolated = withVariable "SINGULAR_STATE_TOKEN" Nothing

withVariable :: String -> Maybe String -> IO a -> IO a
withVariable name value action =
    bracket (lookupEnv name) (maybe (unsetEnv name) (setEnv name)) $ \_ -> maybe (unsetEnv name) (setEnv name) value >> action

parsedFold :: [String] -> IO (Either [String] RegistryFoldSettings)
parsedFold args =
    isolated (parseInstructionsFor args) >>= \case
        Right (RegistryFold settings) -> pure (Right settings)
        Right _ -> pure (Left ["another command"])
        Left errors -> pure (Left (registryRefusalLines errors))

refusedWith :: [String] -> IO String
refusedWith args = either unlines (const "accepted") <$> parsedFold args

spec :: Spec
spec = describe "#621 the registry of register, advance, fold and return, named as Singular's commands name it" $ do
    let token = either (error . T.unpack) id (parseStateToken (T.pack tokenText))
        address = addressOn 42 tokenText
    describe "the state token" $ do
        it "is read with the network, as the settings carry it (the typed positive)" $
            parsedFold (fold ["--state-token", tokenText, "--network-magic", "42"]) >>= \case
                Right settings -> (rfRegistry settings, providerMagic (rfProvider settings)) `shouldBe` (token, 42)
                Left why -> expectationFailure (unlines why)
        it "is refused when it is not POLICY.NAME in hex, beside the line that parses" $ do
            refusedWith (fold ["--state-token", "abc", "--network-magic", "42"]) >>= (`shouldSatisfy` isInfixOf "a state token is POLICY.NAME, each part in hex")
            refusedWith (fold ["--state-token", policyHex <> "." <> "bbbb", "--network-magic", "42"]) >>= (`shouldSatisfy` isInfixOf "the name is 2 bytes, not 32")
    describe "the address" $ do
        it "gives the token; the network is the shared network setting, which the address is checked against" $
            parsedFold (fold ["--registry", address, "--network-magic", "42"]) >>= \case
                Right settings -> (rfRegistry settings, providerMagic (rfProvider settings)) `shouldBe` (token, 42)
                Left why -> expectationFailure (unlines why)
        it "is accepted beside the token and the network it holds (the companion)" $
            parsedFold (fold ["--registry", address, "--state-token", tokenText, "--network-magic", "42"]) >>= (`shouldSatisfy` either (const False) (const True))
        it "is refused beside a token it does not hold, in Singular's words" $
            refusedWith (fold ["--registry", address, "--state-token", otherTokenText, "--network-magic", "42"]) >>= (`shouldSatisfy` (\m -> "--state-token names" `isInfixOf` m && "the address given to --registry holds" `isInfixOf` m))
        it "is refused beside another network, in Singular's words" $
            refusedWith (fold ["--registry", address, "--network-magic", "1"]) >>= (`shouldSatisfy` isInfixOf "the address given to --registry is on the network")
        it "is refused when it is not an address, beside the line that parses" $
            refusedWith (fold ["--registry", "addr_bad", "--network-magic", "42"]) >>= (`shouldSatisfy` isInfixOf "--registry is not an address")
    describe "neither" $
        it "is refused as Singular's own missing --state-token, with the rest of the line intact" $
            refusedWith (fold ["--network-magic", "42"]) >>= (`shouldSatisfy` (\m -> "missing --state-token" `isInfixOf` m && "Usage: ckeri registry fold" `isInfixOf` m))
    describe "the sources" $ do
        it "takes the token from SINGULAR_STATE_TOKEN alone" $
            withVariable "SINGULAR_STATE_TOKEN" (Just tokenText) (parseInstructionsFor (fold ["--network-magic", "42"])) >>= \case
                Right (RegistryFold settings) -> rfRegistry settings `shouldBe` token
                other -> expectationFailure ("not accepted: " <> either (unlines . registryRefusalLines) (const "another command") other)
        it "takes the token from the configuration file alone" $
            withSystemTempDirectory "registry-selector" $ \directory -> do
                let file = directory <> "/singular.json"
                writeFile file ("{\"state-token\": \"" <> tokenText <> "\"}")
                isolated (parseInstructionsFor (fold ["--network-magic", "42", "--config", file])) >>= \case
                    Right (RegistryFold settings) -> rfRegistry settings `shouldBe` token
                    other -> expectationFailure ("not accepted: " <> either (unlines . registryRefusalLines) (const "another command") other)
        it "is refused when the variable names another token than the line, as Singular refuses a disagreement" $
            withVariable "SINGULAR_STATE_TOKEN" (Just otherTokenText) (parseInstructionsFor (fold ["--state-token", tokenText, "--network-magic", "42"])) >>= \case
                Right (RegistryFold settings) -> rfRegistry settings `shouldBe` token
                other -> expectationFailure ("the line did not win over the variable: " <> either (unlines . registryRefusalLines) (const "another command") other)
    describe "an empty network time directory (A-135)" $ do
        it "is refused by name when the option is given empty, beside the line that parses" $ do
            refusedWith (fold ["--state-token", tokenText, "--network-magic", "42", "--network-time", ""]) >>= (`shouldSatisfy` ("--network-time needs a nonempty value" `isInfixOf`))
            parsedFold (fold ["--state-token", tokenText, "--network-magic", "42", "--network-time", "network-time-directory"]) >>= (`shouldSatisfy` either (const False) (const True))
        it "is read from CWT_NETWORK_TIME when the variable names a directory (the library takes an exported empty variable for no setting)" $ do
            let line = fold ["--state-token", tokenText, "--network-magic", "42"]
            readRegistryLineIn [("CWT_NETWORK_TIME", "network-time-directory")] line >>= \case
                Left other -> expectationFailure ("a named directory was refused: " <> show other)
                Right _ -> pure ()
        it "is refused by name when the key of the configuration file is given, which is a wallet setting now" $
            withSystemTempDirectory "network-time-config" $ \directory -> do
                let file = directory <> "/network-time.json"
                writeFile file "{\"network-time\":\"named\"}"
                readRegistryLineIn [] (fold ["--state-token", tokenText, "--network-magic", "42", "--config", file]) >>= \case
                    Left refusal -> renderCLIError refusal `shouldSatisfy` (\said -> "network-time" `isInfixOf` said && "CWT_NETWORK_TIME" `isInfixOf` said)
                    Right _ -> expectationFailure "the network-time key was accepted"
    describe "the retired inputs" $
        mapM_
            ( \flag ->
                it ("refuses " <> flag <> " by name, beside the line that parses") $ do
                    parsedFold (fold ["--state-token", tokenText, "--network-magic", "42"]) >>= (`shouldSatisfy` either (const False) (const True))
                    refusedWith (fold ["--state-token", tokenText, "--network-magic", "42", flag, "x"]) >>= (`shouldSatisfy` isInfixOf (flag <> " is not a flag ckeri reads"))
            )
            ["--release-identity", "--reference-record"]
