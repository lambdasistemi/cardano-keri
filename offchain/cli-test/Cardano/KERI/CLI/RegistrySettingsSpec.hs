{-# LANGUAGE OverloadedStrings #-}

{- |
Module      : Cardano.KERI.CLI.RegistrySettingsSpec
Description : The settings of each registry command from the line the shared reader read (#621)

Each of the six commands takes its own flags beside Singular's signer and provider flags. A line the reader accepts
gives the command's settings, with the defaults the command has always had; a required flag that is missing is
refused as the reader refuses a missing flag, and a number that is no number is refused naming its flag. The
production entry 'parseInstructionsFor' carries the same settings into 'Instructions'.
-}
module Cardano.KERI.CLI.RegistrySettingsSpec (spec) where

import Cardano.KERI.CLI (Instructions (..), parseInstructionsFor, registryRefusalLines)
import Cardano.KERI.Deployment.Registry.Command.Advance (RegistryAdvanceSettings (..))
import Cardano.KERI.Deployment.Registry.Command.Claim (RegistryClaimSettings (..))
import Cardano.KERI.Deployment.Registry.Command.Deploy (RegistryDeploySettings (..))
import Cardano.KERI.Deployment.Registry.Command.Fold (RegistryFoldSettings (..))
import Cardano.KERI.Deployment.Registry.Command.Line (RegistryRequest (..), RegistrySettings (..), readRegistryLineIn, readRegistryRequestIn, registrySettingsOf)
import Cardano.KERI.Deployment.Registry.Command.Register (RegistryRegisterSettings (..))
import Cardano.KERI.Deployment.Registry.Command.Return (RegistryReturnSettings (..))
import Cardano.KERI.Deployment.Registry.Command.Settle (RegistrySettleSettings (..))
import Cardano.KERI.Deployment.Registry.Command.Use (RegistryUseSettings (..))
import Control.Monad (forM_)
import Data.Either (fromLeft)
import Data.List (isInfixOf, isPrefixOf, tails)
import Data.Maybe (fromJust, isJust)
import Singular.CLI.FlagGroup (Signer (..))
import Singular.CLI.Trace (noTraceRequest)
import Singular.Registry.ProviderAddress (providerAddress)
import Singular.Registry.ProviderSettings (ProviderSettings (..))
import System.FilePath ((</>))
import System.IO.Temp (withSystemTempDirectory)
import Test.Hspec

provider :: ProviderSettings
provider = ProviderSettings{providerUrl = fromJust (providerAddress "http://koios.invalid"), providerMagic = 42, providerTokenFile = Nothing, providerTimeDirectory = Nothing}

signedBy :: [String]
signedBy = ["--signing-key", "payment.skey", "--koios-url", "http://koios.invalid", "--network-magic", "42", "--blueprint", "plutus.json"]

files :: [String]
files = ["--state-token", "aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa.bbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbb"]

deployFlags :: [String]
deployFlags = ["--registration-cost", "1000000", "--minimum-tip", "500000", "--process-time", "90000", "--booking-width", "5000", "--max-equivocators", "1"]

-- | The help page of a registry command says each of these, however it wraps them.
helpSays :: String -> [String] -> IO ()
helpSays verb sentences =
    parsed ["registry", verb, "--help"] >>= \case
        Right (RegistryHelp page) ->
            forM_ sentences $ \sentence -> unwords (words page) `shouldSatisfy` isInfixOf (unwords (words sentence))
        _ -> expectationFailure "not a help page"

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
                            , rdSettingsFile = "singular.json"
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
        it "takes --yes, which answers the question before a second booking, and no other command takes it" $ do
            let line verb extra = ["registry", verb] <> signedBy <> files <> extra
                export = ["--kli-export", "inception.cesr"]
            forM_ [([], False), (["--yes"], True)] $ \(extra, confirmed) ->
                parsed (line "register" (export <> extra)) >>= \case
                    Right (RegistryRegister s) -> rgYes s `shouldBe` confirmed
                    other -> expectationFailure ("not a register: " <> fromLeft "another command" other)
            refused (line "fold" ["--yes"]) >>= (`shouldSatisfy` any (isInfixOf "--yes"))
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
    describe "registry lift" $ do
        it "gives the identifier and the rotation export, and refuses either missing" $ do
            let line extra = ["registry", "lift"] <> signedBy <> files <> extra
            parsed (line ["--aid", "Dexample", "--rotation-export", "rotation.cesr"]) >>= \case
                Right (RegistryLift s) -> (raAid s, raRotationExport s) `shouldBe` ("Dexample", "rotation.cesr")
                _ -> expectationFailure "not a lift"
            refused (line ["--rotation-export", "rotation.cesr"]) >>= (`shouldSatisfy` startingWith "ckeri: missing --aid")
            refused (line ["--aid", "Dexample"]) >>= (`shouldSatisfy` startingWith "ckeri: missing --rotation-export")
        it "has a help page that says what it does, what each option is, and an example" $
            helpSays
                "lift"
                [ "Lift a suspension with the rotation it was settled on, once that rotation has its receipts."
                , "No other rotation can. The checkpoint moves to it and can be relied on again. The wallet that sends it"
                , "puts the freeze bond (5 ADA on a release registry) back into the checkpoint, and is paid the premium when the checkpoint's pool holds it. Anyone can do it, at any time."
                , "the identifier whose checkpoint is suspended"
                , "a KERI export that holds the rotation and its witnesses' receipts"
                , "ckeri registry lift --aid \"$AID\" --rotation-export rotation.cesr --signing-key-vault alice.vault"
                ]
    describe "registry claim" $ do
        let line verb extra = ["registry", verb] <> signedBy <> files <> ["--aid", "Dexample", "--rotation-export", "rotation.cesr"] <> extra
        it "takes the identifier and the rotation export, and refuses either missing" $ do
            refused (line "claim" []) `shouldReturn` Nothing
            refused (["registry", "claim"] <> signedBy <> files <> ["--rotation-export", "rotation.cesr"]) >>= (`shouldSatisfy` startingWith "ckeri: missing --aid")
            refused (["registry", "claim"] <> signedBy <> files <> ["--aid", "Dexample"]) >>= (`shouldSatisfy` startingWith "ckeri: missing --rotation-export")
        it "gives the settings of the command, and --yes among them" $ do
            forM_ [([], False), (["--yes"], True)] $ \(extra, confirmed) ->
                parsed (line "claim" extra) >>= \case
                    Right (RegistryClaim s) -> (rcYes s, raAid (rcRotation s), raRotationExport (rcRotation s)) `shouldBe` (confirmed, "Dexample", "rotation.cesr")
                    other -> expectationFailure ("not a claim: " <> fromLeft "another command" other)
        it "takes --yes, which no command that has no question takes" $ do
            refused (line "claim" ["--yes"]) `shouldReturn` Nothing
            forM_ ["advance", "lift"] $ \verb ->
                refused (line verb ["--yes"]) >>= (`shouldSatisfy` any (isInfixOf "--yes"))
        it "has a help page that says what it locks, who is paid, what refutes it, and an example" $
            helpSays
                "claim"
                [ "Open a claim on a checkpoint: a later rotation exists that the registry cannot follow."
                , "It locks the registry's stake (22 ADA on a release registry). If nobody refutes the claim in the registry's window (7 days), anyone can settle it: the checkpoint is suspended, and you are paid the stake and the checkpoint's freeze bond (5 ADA)."
                , "If somebody refutes it you lose the stake. From this moment nobody should rely on the checkpoint's keys. While your claim is open, ckeri registry advance can refute it."
                , "the identifier whose checkpoint is claimed"
                , "your KERI export, with the rotation; its receipts are not needed"
                , "open the claim without the question"
                , "ckeri registry claim --aid \"$AID\" --rotation-export rotation.cesr --signing-key-vault alice.vault"
                ]
        it "leaves the help of --yes of register as it is" $
            helpSays "register" ["Book although a booking is already pending for the identifier, without being asked"]
    describe "registry settle" $ do
        let line extra = ["registry", "settle"] <> signedBy <> files <> ["--aid", "Dexample"] <> extra
        it "takes the identifier, and refuses it missing" $ do
            refused (line []) `shouldReturn` Nothing
            refused (["registry", "settle"] <> signedBy <> files) >>= (`shouldSatisfy` startingWith "ckeri: missing --aid")
        it "gives the settings of the command" $
            parsed (line []) >>= \case
                Right (RegistrySettle s) -> rsAid s `shouldBe` "Dexample"
                other -> expectationFailure ("not a settlement: " <> fromLeft "another command" other)
        it "takes neither --yes nor an export: it asks no question and reads none" $
            forM_ [("--yes", []), ("--rotation-export", ["rotation.cesr"])] $ \(flag, value) ->
                refused (line (flag : value)) >>= (`shouldSatisfy` any (isInfixOf flag))
        it "has a help page that says who is paid, what it costs, what it does too early, and an example" $
            helpSays
                "settle"
                [ "Settle a claim that nobody refuted in time. The checkpoint is suspended. Anyone can send it and pays only the fee; the stake and the freeze bond go to the claimant, not to you. Before the time has come it says how long is left and sends nothing. Under the rules package of ckeri registry rules-package it passes only when the claimant signs it."
                , "the identifier whose claim is settled"
                , "ckeri registry settle --aid \"$AID\" --signing-key-vault alice.vault"
                ]
    describe "what the help of registry advance says of a claim" $
        it "says that an open claim is refuted, who is paid, and what to use on a suspended checkpoint" $
            helpSays
                "advance"
                ["If a claim is open on the checkpoint, an accepted advance refutes it, and the wallet that sends it is paid part of the claim's stake. On a suspended checkpoint use ckeri registry lift."]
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
    describe "#912 registry use, which records a registry's state token" $ do
        let token = "aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa.bbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbb"
            line extra = ["registry", "use", "--state-token", token] <> extra
            use environment args =
                readRegistryRequestIn environment args >>= \case
                    Right (RunUse s) -> pure (ruSettingsFile s, ruReplace s)
                    other -> fail ("not registry use: " <> show (either (const "refused") (const "another command") other :: String))
        it "takes the state token and nothing of a chain or a signer, and reads no settings file to get there" $ do
            use [] (line []) `shouldReturn` ("singular.json", False)
            use [] (line ["--replace"]) `shouldReturn` ("singular.json", True)
            use [] (line ["--config", "absent/settings.json"]) `shouldReturn` ("absent/settings.json", False)
        it "writes the file SINGULAR_CONFIG names, and --config over it" $ do
            use [("SINGULAR_CONFIG", "named.json")] (line []) `shouldReturn` ("named.json", False)
            use [("SINGULAR_CONFIG", "named.json")] (line ["--config", "typed.json"]) `shouldReturn` ("typed.json", False)
        it "needs the state token on the line, and refuses what it does not read" $ do
            missing <- refused ["registry", "use"]
            missing `shouldSatisfy` startingWith "ckeri: missing --state-token"
            -- this command reads its line alone, so the refusal offers no variable and no settings file in its place
            missing `shouldSatisfy` maybe False (\said -> not (any (`isInfixOf` said) ["SINGULAR_STATE_TOKEN", "config file"]))
            refused ["registry", "use", "--state-token", "nothing"] >>= (`shouldSatisfy` startingWith "ckeri: --state-token")
            forM_ [("--koios-url", "http://koios.invalid"), ("--signing-key", "k"), ("--trace", "how")] $ \(flag, value) ->
                refused (line [flag, value]) >>= (`shouldSatisfy` startingWith ("ckeri: " <> flag))
        it "no other command takes --replace" $
            refused (["registry", "deploy"] <> signedBy <> deployFlags <> ["--replace"]) >>= (`shouldSatisfy` startingWith "ckeri: --replace")
        it "has its help page, with one example" $
            parsed ["registry", "use", "--help"] >>= \case
                Right (RegistryHelp page) -> do
                    page `shouldSatisfy` isInfixOf "Usage: ckeri registry use"
                    page `shouldSatisfy` isInfixOf "ckeri registry use --state-token POLICY.NAME"
                    page `shouldSatisfy` (not . isInfixOf "--koios-url")
                _ -> expectationFailure "not a help page"
        it "the deploy records into the settings file a command would read" $ do
            let deploy environment extra =
                    readRegistryLineIn environment (["registry", "deploy"] <> signedBy <> deployFlags <> extra) >>= \case
                        Right read' | Right (DeploySettingsOf s) <- registrySettingsOf read' -> pure (rdSettingsFile s)
                        _ -> fail "not a deploy"
            deploy [] [] `shouldReturn` "singular.json"
            withSystemTempDirectory "registry-use-settings" $ \directory -> do
                let named = directory </> "named.json"
                    typed = directory </> "typed.json"
                writeFile named "{}"
                writeFile typed "{}"
                deploy [("SINGULAR_CONFIG", named)] [] `shouldReturn` named
                deploy [("SINGULAR_CONFIG", named)] ["--config", typed] `shouldReturn` typed
    describe "the production entry" $
        it "reads a registry line through the reader and any other line through opt-env-conf, and refuses an unknown registry word" $ do
            refused ["registry", "bogus"] >>= (`shouldSatisfy` isJust)
            refused (["registry", "return"] <> signedBy <> files <> ["--request", "cc#3", "--signing-key-file", "k"])
                >>= (`shouldSatisfy` startingWith "ckeri: --signing-key-file is not a flag ckeri reads")
  where
    startingWith prefix = \case
        Just text -> take (length (prefix :: String)) text == prefix
        Nothing -> False
