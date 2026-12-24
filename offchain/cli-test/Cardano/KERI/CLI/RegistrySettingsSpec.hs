{-# LANGUAGE OverloadedStrings #-}

{- |
Module      : Cardano.KERI.CLI.RegistrySettingsSpec
Description : The settings of each registry command from the line the shared reader read (#621)

Each of the five commands takes its own flags beside Singular's signer and provider flags. A line the reader accepts
gives the command's settings, with the defaults the command has always had; a required flag that is missing is
refused as the reader refuses a missing flag, and a number that is no number is refused naming its flag. The
production entry 'parseInstructionsFor' carries the same settings into 'Instructions'.
-}
module Cardano.KERI.CLI.RegistrySettingsSpec (spec) where

import Cardano.KERI.CLI (Instructions (..), parseInstructionsFor, registryRefusalLines)
import Cardano.KERI.Deployment.Registry.Command.Advance (RegistryAdvanceSettings (..))
import Cardano.KERI.Deployment.Registry.Command.Deploy (RegistryDeploySettings (..))
import Cardano.KERI.Deployment.Registry.Command.Fold (RegistryFoldSettings (..))
import Cardano.KERI.Deployment.Registry.Command.Register (RegistryRegisterSettings (..))
import Cardano.KERI.Deployment.Registry.Command.Return (RegistryReturnSettings (..))
import Control.Monad (forM_)
import Data.Either (fromLeft)
import Data.List (isInfixOf, isPrefixOf, tails)
import Data.Maybe (fromJust, isJust)
import Singular.CLI.FlagGroup (Signer (..))
import Singular.CLI.Trace (noTraceRequest)
import Singular.Registry.ProviderAddress (providerAddress)
import Singular.Registry.ProviderSettings (ProviderSettings (..))
import Test.Hspec

provider :: ProviderSettings
provider = ProviderSettings{providerUrl = fromJust (providerAddress "http://koios.invalid"), providerMagic = 42, providerTokenFile = Nothing, providerTimeDirectory = Nothing}

signedBy :: [String]
signedBy = ["--signing-key", "payment.skey", "--koios-url", "http://koios.invalid", "--network-magic", "42", "--blueprint", "plutus.json"]

files :: [String]
files = ["--state-token", "aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa.bbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbb"]

deployFlags :: [String]
deployFlags = ["--registration-cost", "1000000", "--minimum-tip", "500000", "--process-time", "90000", "--booking-width", "5000", "--max-equivocators", "1"]

parsed :: [String] -> IO (Either String Instructions)
parsed args = either (Left . unlines . registryRefusalLines) Right <$> parseInstructionsFor args

-- | The refusal text of a line the shared entry refuses, or Nothing if it accepts it.
refused :: [String] -> IO (Maybe String)
refused args = either (Just . unlines . registryRefusalLines) (const Nothing) <$> parseInstructionsFor args

spec :: Spec
spec = describe "#621 the settings of each registry command, from the line the shared reader read" $ do
    describe "registry deploy" $ do
        it "gives its settings, with no output file unless one is named, and takes the release's amounts from the release" $
            parsed (["registry", "deploy"] <> signedBy <> deployFlags) >>= \case
                Right (RegistryDeploy s) -> do
                    s
                        `shouldBe` RegistryDeploySettings
                            { rdBlueprint = "plutus.json"
                            , rdProvider = provider
                            , rdSigner = SignerKeyFile "payment.skey"
                            , rdConfirmTimeout = Nothing
                            , rdTrace = noTraceRequest
                            , rdReferenceLovelace = Nothing
                            , rdReleaseIdentityOut = Nothing
                            , rdReferenceRecordOut = Nothing
                            , rdRegistrationCost = 1_000_000
                            , rdMinimumTip = 500_000
                            , rdProcessTime = 90_000
                            , rdBookingWidth = 5_000
                            , rdMaxEquivocators = 1
                            }
                other -> expectationFailure ("not a deploy: " <> fromLeft "another command" other)
        it "reads the output paths and the reference lovelace it is given" $
            parsed (["registry", "deploy"] <> signedBy <> deployFlags <> ["--release-identity-out", "a.json", "--reference-record-out", "b.json", "--reference-lovelace", "7000000"]) >>= \case
                Right (RegistryDeploy s) -> (rdReleaseIdentityOut s, rdReferenceRecordOut s, rdReferenceLovelace s) `shouldBe` (Just "a.json", Just "b.json", Just 7_000_000)
                _ -> expectationFailure "not a deploy"
        it "says on its help page, for each of the two output options, what happens without it: no file is written" $
            parsed ["registry", "deploy", "--help"] >>= \case
                Right (RegistryHelp page) -> do
                    let flat = unwords (words page)
                        -- the page says what a flag does just above its "option: FLAG METAVAR" line, so the words of a flag are the tail of the text before the marker that comes before its own
                        marker = "option: " :: String
                        pieces :: String -> [String]
                        pieces text = case [rest | rest <- tails text, marker `isPrefixOf` rest] of
                            [] -> [text]
                            found : _ -> take (length text - length found) text : pieces (drop (length marker) found)
                        described flag = case break ((flag <> " ") `isPrefixOf`) (pieces flat) of
                            (earlier, _ : _) | not (null earlier) -> unwords (drop 2 (words (last earlier)))
                            _ -> ""
                    forM_ ["--release-identity-out", "--reference-record-out"] $ \flag ->
                        (flag, "no file is written" `isInfixOf` described flag) `shouldBe` (flag, True)
                other -> expectationFailure ("not a help page: " <> fromLeft "another instruction" other)
        it "refuses a missing term and a term that is no number, naming the flag" $ do
            refused (["registry", "deploy"] <> signedBy <> drop 2 deployFlags) >>= (`shouldSatisfy` startingWith "ckeri: missing --registration-cost")
            refused (["registry", "deploy"] <> signedBy <> ["--registration-cost", "x"] <> drop 2 deployFlags)
                >>= (`shouldSatisfy` startingWith "ckeri: --registration-cost is not a non-negative integer")
    describe "registry register" $ do
        it "gives its settings; the deposit is optional" $ do
            let line extra = ["registry", "register"] <> signedBy <> files <> ["--kli-export", "inception.cesr"] <> extra
            parsed (line []) >>= \case
                Right (RegistryRegister s) -> (rgKliExport s, rgDeposit s, rgSigner s, rgProvider s) `shouldBe` ("inception.cesr", Nothing, SignerKeyFile "payment.skey", provider)
                _ -> expectationFailure "not a register"
            parsed (line ["--deposit", "77"]) >>= \case
                Right (RegistryRegister s) -> rgDeposit s `shouldBe` Just 77
                _ -> expectationFailure "not a register"
        it "refuses a missing export, naming the flag" $
            refused (["registry", "register"] <> signedBy <> files) >>= (`shouldSatisfy` startingWith "ckeri: missing --kli-export")
    describe "registry advance" $
        it "gives the identifier and the rotation export, and refuses either missing" $ do
            let line extra = ["registry", "advance"] <> signedBy <> files <> extra
            parsed (line ["--aid", "Dexample", "--rotation-export", "rotation.cesr"]) >>= \case
                Right (RegistryAdvance s) -> (raAid s, raRotationExport s) `shouldBe` ("Dexample", "rotation.cesr")
                _ -> expectationFailure "not an advance"
            refused (line ["--rotation-export", "rotation.cesr"]) >>= (`shouldSatisfy` startingWith "ckeri: missing --aid")
            refused (line ["--aid", "Dexample"]) >>= (`shouldSatisfy` startingWith "ckeri: missing --rotation-export")
    describe "registry fold" $
        it "collects every --pending in the order given, and none is an empty list: the fold then discovers the booked requests" $ do
            let line extra = ["registry", "fold"] <> signedBy <> files <> extra
            parsed (line ["--pending", "aa#1", "--pending", "bb#2"]) >>= \case
                Right (RegistryFold s) -> rfPending s `shouldBe` ["aa#1", "bb#2"]
                _ -> expectationFailure "not a fold"
            parsed (line []) >>= \case
                Right (RegistryFold s) -> rfPending s `shouldBe` []
                _ -> expectationFailure "not a fold"
    describe "registry return" $
        it "gives the request, and refuses it missing" $ do
            let line extra = ["registry", "return"] <> signedBy <> files <> extra
            parsed (line ["--request", "cc#3"]) >>= \case
                Right (RegistryReturn s) -> rnRequest s `shouldBe` "cc#3"
                _ -> expectationFailure "not a return"
            refused (line []) >>= (`shouldSatisfy` startingWith "ckeri: missing --request")
    describe "the production entry" $
        it "reads a registry line through the reader and any other line through opt-env-conf, and refuses an unknown registry word" $ do
            refused ["registry", "bogus"] >>= (`shouldSatisfy` isJust)
            refused (["registry", "return"] <> signedBy <> files <> ["--request", "cc#3", "--signing-key-file", "k"])
                >>= (`shouldSatisfy` startingWith "ckeri: --signing-key-file is not a flag ckeri reads")
  where
    startingWith prefix = \case
        Just text -> take (length (prefix :: String)) text == prefix
        Nothing -> False
