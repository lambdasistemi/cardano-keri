{- |
Module      : Cardano.KERI.CLI.Backend.ConfigSpec
Description : The settings of @ckeri status@ and @ckeri checkpoint@: the identifier and the provider address
-}
module Cardano.KERI.CLI.Backend.ConfigSpec (spec) where

import Cardano.KERI.CLI.Backend (ReadSettings (..), readSettingsParser)
import Data.List.NonEmpty (NonEmpty)
import Data.Text qualified as T
import OptEnvConf.Args qualified as OptArgs
import OptEnvConf.Capability qualified as OptCapability
import OptEnvConf.EnvMap qualified as OptEnv
import OptEnvConf.Error (ParseError)
import OptEnvConf.Run qualified as OptRun
import Test.Hspec (Spec, describe, expectationFailure, it, shouldBe, shouldSatisfy)

spec :: Spec
spec = describe "readSettingsParser" $ do
    it "parses --aid and --koios-url from argv" $ do
        parsed <-
            parseSettings
                ["--aid", aidText, "--koios-url", "https://argv.example/api/v1"]
                []
        parsed `shouldBe` ReadSettings (T.pack aidText) "https://argv.example/api/v1"

    it "parses CKERI_AID and CKERI_KOIOS_URL from the environment" $ do
        parsed <-
            parseSettings
                []
                [("CKERI_AID", aidText), ("CKERI_KOIOS_URL", "https://env.example/api/v1")]
        parsed `shouldBe` ReadSettings (T.pack aidText) "https://env.example/api/v1"

    it "an argv --koios-url overrides the environment's (option precedence)" $ do
        parsed <-
            parseSettings
                ["--aid", aidText, "--koios-url", "https://argv.example"]
                [("CKERI_KOIOS_URL", "https://env.example")]
        readKoiosUrl parsed `shouldBe` "https://argv.example"

    it "defaults the Koios URL when none is given" $ do
        parsed <- parseSettings ["--aid", aidText] []
        readKoiosUrl parsed `shouldBe` "https://preprod.koios.rest/api/v1"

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
