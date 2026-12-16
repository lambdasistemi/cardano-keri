{- |
Module      : Cardano.KERI.CLI.Backend.ConfigSpec
Description : The settings of @ckeri status@ and @ckeri checkpoint@: the identifier and the provider address
-}
module Cardano.KERI.CLI.Backend.ConfigSpec (spec) where

import Cardano.KERI.CLI.Backend (ReadSettings (..), readSettingsParser)
import Cardano.KERI.CLI.SharedSettings (retiredKeyOfFile)
import Control.Monad (forM_)
import Data.List (isInfixOf)
import Data.List.NonEmpty (NonEmpty)
import Data.Maybe (isNothing)
import Data.Text qualified as T
import OptEnvConf.Args qualified as OptArgs
import OptEnvConf.Capability qualified as OptCapability
import OptEnvConf.EnvMap qualified as OptEnv
import OptEnvConf.Error (ParseError)
import OptEnvConf.Run qualified as OptRun
import Singular.CLI.Command (CLIError (..))
import System.FilePath ((</>))
import System.IO.Temp (withSystemTempDirectory)
import Test.Hspec (Spec, describe, expectationFailure, it, shouldBe, shouldSatisfy)

spec :: Spec
spec = describe "readSettingsParser" $ do
    it "parses --aid and --koios-url from argv" $ do
        parsed <-
            parseSettings
                ["--aid", aidText, "--koios-url", "https://argv.example/api/v1"]
                []
        parsed `shouldBe` ReadSettings (T.pack aidText) "https://argv.example/api/v1"

    it "parses CKERI_AID from the environment, and the provider from the line alone" $ do
        parsed <- parseSettings ["--koios-url", "https://argv.example/api/v1"] [("CKERI_AID", aidText)]
        parsed `shouldBe` ReadSettings (T.pack aidText) "https://argv.example/api/v1"

    it "does not read the provider from CKERI_KOIOS_URL: the shared settings give it as the flag, and the name itself is refused before the line is read" $ do
        result <- runSettings ["--aid", aidText] [("CKERI_KOIOS_URL", "https://env.example/api/v1")]
        result `shouldSatisfy` either (const True) (const False)

    it "refuses a line without the provider: the shared settings give it, and ckeri has no default of its own" $ do
        result <- runSettings ["--aid", aidText] []
        result `shouldSatisfy` either (const True) (const False)

    it "refuses each retired key of the configuration file by name, with the shared setting that replaces it, at the top and under status and checkpoint, beside a file that is accepted" $
        withSystemTempDirectory "ckeri-config" $ \directory -> do
            let file = directory </> "ckeri.yaml"
                keys =
                    [ ("koios-url", "CWT_KOIOS_URL")
                    , ("koios-token-file", "CWT_KOIOS_TOKEN_FILE")
                    , ("network-magic", "CWT_NETWORK_MAGIC")
                    , ("network-time", "CWT_NETWORK_TIME")
                    , ("vault", "CWT_SIGNING_KEY_VAULT")
                    , ("wallet-skey", "CWT_SIGNING_KEY")
                    ]
                -- every spelling YAML has for the same key: a block key at the top and under a section, a quoted key, a flow mapping, a key in a list of mappings, and the key beside a kept one
                shapes =
                    [ (<> ": x\n")
                    , \key -> "status:\n  " <> key <> ": x\n"
                    , \key -> "checkpoint:\n  " <> key <> ": x\n"
                    , \key -> "\"" <> key <> "\": x\n"
                    , \key -> "status: {\"" <> key <> "\": \"https://old.invalid\"}\n"
                    , \key -> "status: {" <> key <> ": x, aid: y}\n"
                    , \key -> "'" <> key <> "': x\n"
                    , \key -> "status:\n  - aid: y\n  - " <> key <> ": x\n"
                    , \key -> "aid: y\nstatus:\n  aid: z\n  " <> key <> ": x\n"
                    ]
            writeFile file "status:\n  aid: x\n"
            retiredKeyOfFile file >>= (`shouldSatisfy` isNothing)
            -- a retired name that is a value, a comment or part of a longer key is no key
            writeFile file "status:\n  aid: koios-url # network-magic\n  \"my-vault\": x\n  vaults: y\n"
            retiredKeyOfFile file >>= (`shouldSatisfy` isNothing)
            forM_ shapes $ \shape -> forM_ keys $ \(key, replacement) -> do
                writeFile file (shape key)
                retiredKeyOfFile file >>= \case
                    Just (ConfigRefused said) -> (key, said) `shouldSatisfy` (\(_, text) -> (" names " <> key <> ",") `isInfixOf` text && replacement `isInfixOf` text)
                    other -> expectationFailure ("the configuration key " <> key <> " was not refused by name: " <> show other)
            retiredKeyOfFile (directory </> "absent.yaml") >>= (`shouldSatisfy` isNothing)

    it "refuses a line without an identifier" $ do
        result <- runSettings [] []
        result `shouldSatisfy` either (const True) (const False)

    it "refuses the first deployment's backend flags, which no command reads any more" $
        mapM_
            ( \flag -> do
                result <- runSettings ["--aid", aidText, flag, "x"] []
                result `shouldSatisfy` either (const True) (const False)
            )
            ["--backend", "--endpoint", "--store", "--manifest", "--board-manifest", "--koios-token"]

aidText :: String
aidText = "EAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA"

parseSettings :: [String] -> [(String, String)] -> IO ReadSettings
parseSettings args environment = do
    result <- runSettings args environment
    case result of
        Left errors -> do
            expectationFailure (show errors)
            error "ConfigSpec: unreachable after parser failure"
        Right settings -> pure settings

runSettings :: [String] -> [(String, String)] -> IO (Either (NonEmpty ParseError) ReadSettings)
runSettings args environment =
    OptRun.runParserOn
        OptCapability.allCapabilities
        Nothing
        readSettingsParser
        (OptArgs.parseArgs args)
        (OptEnv.parse environment)
        Nothing
