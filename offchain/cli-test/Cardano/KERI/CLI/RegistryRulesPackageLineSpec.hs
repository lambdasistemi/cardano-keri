{-# LANGUAGE LambdaCase #-}

{- |
Module      : Cardano.KERI.CLI.RegistryRulesPackageLineSpec
Description : The command line of @ckeri registry rules-package@ (#897), read by Singular's own reader

@ckeri registry rules-package@ is a command of the registry group that spends nothing: it is read as the other registry commands are, takes the provider and
names its registry by the state token or the address, takes the address the signer pays from, the folder of the rule files and the folder it writes, and takes no
signer.

Written from the lines a person types: nothing here constructs a type the command will have, so the examples execute the reader and fail while it does not
know the verb.
-}
module Cardano.KERI.CLI.RegistryRulesPackageLineSpec (spec) where

import Cardano.KERI.Deployment.Registry.Command.Line
import Control.Monad (forM_)
import Data.List (isInfixOf)
import Data.Maybe (listToMaybe)
import Paths_cardano_keri (getDataFileName)
import System.Exit (ExitCode (..))
import Test.Hspec

stateToken :: String
stateToken = "aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa.bbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbb"

provider :: [String]
provider = ["--koios-url", "http://koios.invalid", "--network-magic", "42"]

burnName :: String
burnName = concat (replicate 32 "5a")

payerEnterprise, payerScript :: String
payerEnterprise = "addr_test1vzyg8ndhzscnk7krsfrvrhvddlplsp8320qlr3x28ptphgqlxnx9d"
payerScript = "addr_test1wzyg8ndhzscnk7krsfrvrhvddlplsp8320qlr3x28ptphgqkw0xjd"

-- | A complete line, with further flags.
package :: [String] -> [String]
package extra =
    ["registry", "rules-package", "--blueprint", "b", "--state-token", stateToken, "--payer", payerEnterprise, "--rules", "rules", "--package-out", "package"]
        <> extra
        <> provider

-- | The first refusal line, behind the program name, or Nothing if the line is accepted: the line is read, then the settings of its command, as the program reads them.
firstLine :: [String] -> Maybe String
firstLine args = either (listToMaybe . refusalLines args) (const Nothing) (readRegistryLine args >>= registrySettingsOf)

refusalOf :: [String] -> Maybe (ExitCode, [String])
refusalOf args = either (Just . refusalOutcome args) (const Nothing) (readRegistryLine args >>= registrySettingsOf)

-- | A line with the flag named left out.
without :: String -> [String] -> [String]
without flag = go
  where
    go = \case
        (name : _ : rest) | name == flag -> go rest
        (x : rest) -> x : go rest
        [] -> []

spec :: Spec
spec = describe "#897 registry rules-package is read by Singular's reader" $ do
    it "is read with the provider, the registry, the payer, the rule files and the folder it writes, and takes no signer" $ do
        firstLine (package []) `shouldBe` Nothing
        fmap (null . lineSigner) (readRegistryLine (package [])) `shouldBe` Right True
    it "takes the chosen attestation as the 64 hexadecimal digits of its name, or none" $
        firstLine (package ["--burn-attestation", burnName]) `shouldBe` Nothing
    it "refuses a burn token name that is not 64 hexadecimal digits, with the usage and the hint, exit 2" $
        forM_ ["", drop 2 burnName, burnName <> "5a"] $ \name -> case refusalOf (package ["--burn-attestation", name]) of
            Nothing -> expectationFailure ("accepted: " <> show name)
            Just (code, printed) -> do
                code `shouldBe` ExitFailure 2
                printed `shouldSatisfy` any ("Usage: ckeri registry rules-package" `isInfixOf`)
                last printed `shouldBe` "Try 'ckeri registry rules-package --help'."
    it "names the payer: a package for no payer judges no payment" $
        firstLine (without "--payer" (package [])) `shouldBe` Just "ckeri: missing --payer"
    it "refuses a payer that is not at a payment key, with the usage and the hint, exit 2" $
        forM_ ["", "not-an-address", payerScript] $ \address -> case refusalOf (without "--payer" (package []) <> ["--payer", address]) of
            Nothing -> expectationFailure ("accepted: " <> show address)
            Just (code, _) -> code `shouldBe` ExitFailure 2
    it "names the folder it writes" $
        firstLine (without "--package-out" (package [])) `shouldBe` Just "ckeri: missing --package-out"
    it "names the folder of the rule files, which no environment supplies when the reader is given none" $
        firstLine (without "--rules" (package [])) `shouldBe` Just "ckeri: missing --rules"
    it "names the registry" $
        firstLine (without "--state-token" (package [])) `shouldSatisfy` maybe False ("missing --state-token" `isInfixOf`)
    it "refuses every signer flag by name" $
        forM_ [("--signing-key", "k"), ("--signing-key-vault", "v"), ("--vault-identity", "i"), ("--wallet-address", payerEnterprise), ("--bundle", "b"), ("--passphrase-fd", "3")] $ \(flag, value) ->
            firstLine (package [flag, value]) `shouldBe` Just ("ckeri: " <> flag <> " is not accepted by registry rules-package")
    it "refuses the flags of the other commands by name" $
        forM_ ["--kli-export", "--deposit", "--aid", "--request", "--attestation-reference", "--token-name", "--overlay-out"] $ \flag ->
            firstLine (package [flag, "x"]) `shouldBe` Just ("ckeri: " <> flag <> " is not accepted by registry rules-package")
    it "is refused for the main network before anything is read" $
        firstLine ["registry", "rules-package", "--blueprint", "b", "--state-token", stateToken, "--payer", payerEnterprise, "--rules", "r", "--package-out", "o", "--koios-url", "http://koios.invalid", "--network-magic", "764824073"]
            `shouldSatisfy` maybe False ("mainnet is not supported" `isInfixOf`)
    it "offers a help page with the flags it takes and no signer" $
        readRegistryRequestIn [] ["registry", "rules-package", "--help"] >>= \case
            Right (AskedHelp page) -> do
                forM_ ["ckeri registry rules-package", "--package-out", "--rules", "--payer", "--burn-attestation", "--state-token", "--koios-url"] $ \text ->
                    page `shouldSatisfy` (text `isInfixOf`)
                page `shouldSatisfy` (not . ("--signing-key" `isInfixOf`))
            other -> expectationFailure ("the line did not read to a page: " <> either renderRefusal show other)
    it "ends a refusal with the usage and the hint the shared renderer prints, bound to the golden file" $ do
        golden <- readFile =<< getDataFileName "cli-test/golden/refusal-tail-rules-package.txt"
        fmap (unlines . drop 1 . snd) (refusalOf (package ["--bogus", "1"])) `shouldBe` Just golden
