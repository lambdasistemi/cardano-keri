{-# LANGUAGE LambdaCase #-}
{-# LANGUAGE OverloadedStrings #-}

{- |
Module      : Cardano.KERI.CLI.ReadSettingsSpec
Description : checkpoint and status read the same settings as the registry commands (#661)

The five registry commands read their standing settings in Singular's order: the flag on the line, then the @SINGULAR_*@ variable, then the flat JSON
file (@--config@, @SINGULAR_CONFIG@, or @singular.json@ in the working directory); the blueprint then falls back to @CKERI_BLUEPRINT@. These examples hold
@ckeri checkpoint@ and @ckeri status@ to the same reading, through 'parseInstructionsFor', the one entry the shipped command reads a line with, and to the
same file: one @singular.json@ serves every command, whatever key one of them does not take.

Each example is a line that otherwise parses; the file and the sources are the only difference between a line that is read and one that is not. The old
YAML file and its @CKERI_*@ variables are not retired: an example holds that they still work beside the new file.
-}
module Cardano.KERI.CLI.ReadSettingsSpec (spec) where

import Cardano.KERI.CLI (Instructions (..), parseInstructionsFor, registryRefusalLines)
import Cardano.KERI.CLI.Backend (BackendCommonSettings (..), BackendSettings (..), CheckpointSettings (..))
import Cardano.KERI.Deployment.RegistryBookingCommand (RegistryReadFlags (..))
import Control.Exception (bracket)
import Data.List (isInfixOf)
import Data.Text qualified as T
import OptEnvConf.Error (ParseError (..), ParseErrorMessage (..))
import System.Directory (withCurrentDirectory)
import System.Environment (lookupEnv, setEnv, unsetEnv)
import System.FilePath ((</>))
import System.IO.Temp (withSystemTempDirectory)
import Test.Hspec

policyHex, nameHex, otherNameHex, thirdNameHex :: String
policyHex = concat (replicate 28 "aa")
nameHex = concat (replicate 32 "bb")
otherNameHex = concat (replicate 32 "cc")
thirdNameHex = concat (replicate 32 "dd")

fileToken, lineToken, variableToken :: String
fileToken = policyHex <> "." <> nameHex
lineToken = policyHex <> "." <> otherNameHex
variableToken = policyHex <> "." <> thirdNameHex

aid :: String
aid = "EK2yEfOqPealBis14Qsz0SryEboxaAu9CG24ttSxUKW9"

-- | The settings every command of the demo shares, as the person writes them once.
sharedFile :: String
sharedFile =
    "{\"koios-url\": \"http://koios.invalid/api/v1\", \"network-magic\": 42, \"network-time\": \"time-dir\", \"state-token\": \""
        <> fileToken
        <> "\", \"blueprint\": \"plutus.json\", \"vault\": \"controller.vault\"}"

-- | Every variable the examples are about is taken away around a reading, and the ones given are set, then all are given back.
isolated :: [(String, Maybe String)] -> IO a -> IO a
isolated given action = foldr one action ([(n, maybe Nothing id (lookup n given)) | n <- ambient] <> [g | g@(n, _) <- given, n `notElem` ambient])
  where
    ambient =
        [ "SINGULAR_STATE_TOKEN"
        , "SINGULAR_BLUEPRINT"
        , "SINGULAR_KOIOS_URL"
        , "SINGULAR_NETWORK_MAGIC"
        , "SINGULAR_NETWORK_TIME"
        , "SINGULAR_CONFIG"
        , "SINGULAR_REGISTRY"
        , "SINGULAR_KOIOS_TOKEN_FILE"
        , "CKERI_BLUEPRINT"
        , "CKERI_KOIOS_URL"
        , "CKERI_CONFIG_FILE"
        ]
    one (name, value) rest =
        bracket (lookupEnv name) (maybe (unsetEnv name) (setEnv name)) $ \_ -> maybe (unsetEnv name) (setEnv name) value >> rest

-- | What a reading of a line made, in a folder holding the file given (or none).
type Reading = Either [String] (BackendCommonSettings, RegistryReadFlags)

reading :: [(String, Maybe String)] -> Maybe String -> [String] -> IO Reading
reading variables file args = withSystemTempDirectory "read-settings" $ \directory -> do
    mapM_ (\text -> writeFile (directory </> "singular.json") text) file
    withCurrentDirectory directory $ isolated variables $ parseInstructionsFor args >>= \case
        Right (Checkpoint (CheckpointSettings _ common) flags) -> pure (Right (common, flags))
        Right (Status settings flags) -> pure (Right (statusCommon settings, flags))
        Right _ -> pure (Left ["another command"])
        Left errors -> pure (Left (concat [lines text | ParseError _ (ParseErrorCheckFailed _ text) <- foldr (:) [] errors] <> registryRefusalLines errors))
  where
    statusCommon s =
        BackendCommonSettings
            { commonBackendExplicit = backendExplicit s
            , commonBackendEndpointUrl = backendEndpointUrl s
            , commonBackendStorePath = backendStorePath s
            , commonBackendManifest = backendManifest s
            , commonBackendBoardManifest = backendBoardManifest s
            , commonBackendKoiosUrl = backendKoiosUrl s
            , commonBackendKoiosToken = backendKoiosToken s
            }

-- | The one command each example is run for.
commands :: [(String, [String])]
commands = [("checkpoint", ["checkpoint", "--aid", aid]), ("status", ["status", "--aid", aid])]

spec :: Spec
spec = describe "#661 checkpoint and status read the settings the registry commands read" $ do
    mapM_ perCommand commands
    describe "one file serves every command" $ do
        it "is accepted by the registry commands as it is by checkpoint and status, whatever key one of them does not take" $ do
            readingAny [] (Just sharedFile) ["registry", "fold", "--pending", "aa#1"] >>= \case
                Right "RegistryFold" -> pure ()
                other -> expectationFailure ("the registry command did not read the shared file: " <> show other)
            mapM_ (\(_, line) -> reading [] (Just sharedFile) line >>= either (expectationFailure . unlines) (const (pure ()))) commands
        it "is refused by the registry commands when it names a passphrase, the refusal the read commands must give too" $ do
            readingAny [] (Just "{\"koios-url\": \"http://koios.invalid/api/v1\", \"passphrase\": \"x\"}") ["registry", "fold", "--pending", "aa#1"] >>= \case
                Left why -> unlines why `shouldSatisfy` isInfixOf "passphrase"
                other -> expectationFailure ("the registry command accepted a file that names a passphrase: " <> show other)

perCommand :: (String, [String]) -> Spec
perCommand (name, line) = describe ("ckeri " <> name) $ do
    it "takes the provider, the network, the registry and the blueprint from singular.json in the working directory, with only --aid on the line" $ do
        reading [] (Just sharedFile) line >>= \case
            Right (common, flags) -> do
                commonBackendKoiosUrl common `shouldBe` "http://koios.invalid/api/v1"
                rrStateToken flags `shouldBe` Just fileToken
                rrBlueprint flags `shouldBe` Just "plutus.json"
                rrNetworkMagic flags `shouldBe` Just 42
                rrNetworkTime flags `shouldBe` Just "time-dir"
            Left why -> expectationFailure (unlines why)

    it "takes them from the file --config names, and from SINGULAR_CONFIG, wherever it is" $ do
        withSystemTempDirectory "elsewhere" $ \directory -> do
            let named = directory </> "settings.json"
            writeFile named sharedFile
            forM' [line <> ["--config", named], line] $ \args -> do
                reading [("SINGULAR_CONFIG", Just named)] Nothing args >>= \case
                    Right (_, flags) -> rrStateToken flags `shouldBe` Just fileToken
                    Left why -> expectationFailure (unlines why)

    it "gives the line its flag over the variable and the variable over the file" $ do
        reading [("SINGULAR_STATE_TOKEN", Just variableToken)] (Just sharedFile) (line <> ["--state-token", lineToken]) >>= \case
            Right (_, flags) -> rrStateToken flags `shouldBe` Just lineToken
            Left why -> expectationFailure (unlines why)
        reading [("SINGULAR_STATE_TOKEN", Just variableToken)] (Just sharedFile) line >>= \case
            Right (_, flags) -> rrStateToken flags `shouldBe` Just variableToken
            Left why -> expectationFailure (unlines why)

    it "takes the blueprint from CKERI_BLUEPRINT when nothing else names one, and from the file over it" $ do
        let withoutBlueprint = "{\"koios-url\": \"http://koios.invalid/api/v1\", \"network-magic\": 42, \"state-token\": \"" <> fileToken <> "\"}"
        reading [("CKERI_BLUEPRINT", Just "from-the-shell.json")] (Just withoutBlueprint) line >>= \case
            Right (_, flags) -> rrBlueprint flags `shouldBe` Just "from-the-shell.json"
            Left why -> expectationFailure (unlines why)
        reading [("CKERI_BLUEPRINT", Just "from-the-shell.json")] (Just sharedFile) line >>= \case
            Right (_, flags) -> rrBlueprint flags `shouldBe` Just "plutus.json"
            Left why -> expectationFailure (unlines why)

    it "refuses a file that names a passphrase, by name, as the registry commands do" $ do
        reading [] (Just "{\"koios-url\": \"http://koios.invalid/api/v1\", \"passphrase\": \"x\"}") line >>= \case
            Left why -> unlines why `shouldSatisfy` isInfixOf "passphrase"
            Right _ -> expectationFailure "a file that names a passphrase was accepted"

    it "refuses a file that is not JSON, naming the file" $ do
        reading [] (Just "koios-url: nothing") line >>= \case
            Left why -> unlines why `shouldSatisfy` isInfixOf "singular.json"
            Right _ -> expectationFailure "a file that is not JSON was accepted"

    it "still takes the old YAML file and its CKERI_ variables, beside the new file" $ do
        withSystemTempDirectory "yaml" $ \directory -> do
            let yaml = directory </> "ckeri.yaml"
                onlyRegistry = "{\"state-token\": \"" <> fileToken <> "\", \"blueprint\": \"plutus.json\", \"network-magic\": 42}"
            writeFile yaml (name <> ":\n  koios-url: http://yaml.invalid/api/v1\n")
            reading [] (Just onlyRegistry) (["--config-file", yaml] <> line) >>= \case
                Right (common, flags) -> do
                    T.unpack (commonBackendKoiosUrl common) `shouldBe` "http://yaml.invalid/api/v1"
                    rrStateToken flags `shouldBe` Just fileToken
                Left why -> expectationFailure (unlines why)
            reading [("CKERI_KOIOS_URL", Just "http://variable.invalid/api/v1")] (Just onlyRegistry) line >>= \case
                Right (common, flags) -> do
                    T.unpack (commonBackendKoiosUrl common) `shouldBe` "http://variable.invalid/api/v1"
                    rrStateToken flags `shouldBe` Just fileToken
                Left why -> expectationFailure (unlines why)
  where
    forM' xs f = mapM_ f xs

-- | The command a line of any command reads to, by name, or the refusal it prints.
readingAny :: [(String, Maybe String)] -> Maybe String -> [String] -> IO (Either [String] String)
readingAny variables file args = withSystemTempDirectory "read-settings-any" $ \directory -> do
    mapM_ (\text -> writeFile (directory </> "singular.json") text) file
    withCurrentDirectory directory $ isolated variables $ parseInstructionsFor args >>= \case
        Right (RegistryFold _) -> pure (Right "RegistryFold")
        Right _ -> pure (Right "another command")
        Left errors -> pure (Left (registryRefusalLines errors))
