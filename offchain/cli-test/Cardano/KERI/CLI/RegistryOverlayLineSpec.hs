{-# LANGUAGE LambdaCase #-}

{- |
Module      : Cardano.KERI.CLI.RegistryOverlayLineSpec
Description : The command line of @ckeri registry overlay@ (#749), read by Singular's own reader

@ckeri registry overlay@ is a command of the registry group that spends nothing: it is read as the other registry commands are, takes the provider and
names its registry by the state token or the address, takes the file it writes and optionally the attestation a signer chose to burn, and takes no signer.

Written from the lines a person types: nothing here constructs a type the command will have, so the examples execute the reader and fail while it does not
know the verb.
-}
module Cardano.KERI.CLI.RegistryOverlayLineSpec (spec) where

import Cardano.KERI.Deployment.Registry.Command.Line
import Control.Monad (forM_)
import Data.List (isInfixOf, isPrefixOf)
import Data.Maybe (listToMaybe)
import Paths_cardano_keri (getDataFileName)
import Singular.Registry.ProviderSettings (ProviderSettings (..))
import System.Exit (ExitCode (..))
import Test.Hspec

stateToken :: String
stateToken = "aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa.bbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbb"

provider :: [String]
provider = ["--koios-url", "http://koios.invalid", "--network-magic", "42"]

burnName :: String
burnName = concat (replicate 32 "5a")

-- | A complete line, with further flags.
overlay :: [String] -> [String]
overlay extra = ["registry", "overlay", "--blueprint", "b", "--state-token", stateToken, "--overlay-out", "overlay.ttl"] <> extra <> provider

-- | The first refusal line, behind the program name, or Nothing if the line is accepted: the line is read, then the settings of its command, as the program reads them.
firstLine :: [String] -> Maybe String
firstLine args = either (listToMaybe . refusalLines args) (const Nothing) (readRegistryLine args >>= registrySettingsOf)

refusalOf :: [String] -> Maybe (ExitCode, [String])
refusalOf args = either (Just . refusalOutcome args) (const Nothing) (readRegistryLine args >>= registrySettingsOf)

-- | A key address, which is a payer, a base address (with a stake credential) and a script address, which are refused: the reader of an address that Singular shares reads neither.
payerEnterprise, payerBase, payerScript, payerMainnet :: String
payerEnterprise = "addr_test1vzyg8ndhzscnk7krsfrvrhvddlplsp8320qlr3x28ptphgqlxnx9d"
payerBase = "addr_test1qzyg8ndhzscnk7krsfrvrhvddlplsp8320qlr3x28ptphgy5jvc4ekfwkhvvgvzwv7m7z6hrd4sax3gzd9r90qg69j8q8mlcsz"
payerScript = "addr_test1wzyg8ndhzscnk7krsfrvrhvddlplsp8320qlr3x28ptphgqkw0xjd"
payerMainnet = "addr1vx2fxv2umyhttkxyxp8x0dlpdt3k6cwng5pxj3jhsydzers66hrl8"

spec :: Spec
spec = describe "#749 registry overlay is read by Singular's reader" $ do
    it "is read with the provider, the registry and the file it writes, and takes no signer" $ do
        firstLine (overlay []) `shouldBe` Nothing
        fmap (providerMagic . lineProvider) (readRegistryLine (overlay [])) `shouldBe` Right 42
        fmap (null . lineSigner) (readRegistryLine (overlay [])) `shouldBe` Right True
    it "takes the chosen attestation as the 64 hexadecimal digits of its name, or none" $
        firstLine (overlay ["--burn-attestation", burnName]) `shouldBe` Nothing
    it "takes the address the signer pays from, as a payer of the overlay" $
        firstLine (overlay ["--payer", payerEnterprise]) `shouldBe` Nothing
    it "refuses a payer of the main network, as it refuses a wallet address of it" $
        case refusalOf (overlay ["--payer", payerMainnet]) of
            Nothing -> expectationFailure "accepted a main-network payer"
            Just (code, printed) -> do
                code `shouldBe` ExitFailure 2
                take 1 printed `shouldBe` ["ckeri: --payer " <> payerMainnet <> " is a main-network address, but --network-magic 42 names a test network"]
    it "refuses a payer that is not a key address of a bech32 string, with the usage and the hint, exit 2" $
        forM_ ["", "not-an-address", payerEnterprise <> "x", payerBase, payerScript] $ \address -> case refusalOf (overlay ["--payer", address]) of
            Nothing -> expectationFailure ("accepted: " <> show address)
            Just (code, printed) -> do
                code `shouldBe` ExitFailure 2
                take 1 printed `shouldSatisfy` all ("ckeri: --payer " `isPrefixOf`)
                printed `shouldSatisfy` any ("Usage: ckeri registry overlay" `isInfixOf`)
                last printed `shouldBe` "Try 'ckeri registry overlay --help'."
    it "refuses a burn token name that is not 64 hexadecimal digits, with the usage and the hint, exit 2" $
        forM_ ["", "zz" <> drop 2 burnName, drop 1 burnName, drop 2 burnName, burnName <> "5a", take 63 burnName <> "\353"] $ \name -> case refusalOf (overlay ["--burn-attestation", name]) of
            Nothing -> expectationFailure ("accepted: " <> show name)
            Just (code, printed) -> do
                code `shouldBe` ExitFailure 2
                take 1 printed `shouldSatisfy` all ("ckeri: --burn-attestation " `isPrefixOf`)
                printed `shouldSatisfy` any ("Usage: ckeri registry overlay" `isInfixOf`)
                last printed `shouldBe` "Try 'ckeri registry overlay --help'."
    it "refuses every signer flag by name" $
        forM_ [("--signing-key", "k"), ("--signing-key-vault", "v"), ("--vault-identity", "i"), ("--wallet-address", "addr_test1vzyg8ndhzscnk7krsfrvrhvddlplsp8320qlr3x28ptphgqlxnx9d"), ("--bundle", "b"), ("--passphrase-fd", "3")] $ \(flag, value) ->
            firstLine (overlay [flag, value]) `shouldBe` Just ("ckeri: " <> flag <> " is not accepted by registry overlay")
    it "refuses the flags of the other commands by name" $
        forM_ ["--kli-export", "--deposit", "--aid", "--request", "--attestation-reference", "--token-name"] $ \flag ->
            firstLine (overlay [flag, "x"]) `shouldBe` Just ("ckeri: " <> flag <> " is not accepted by registry overlay")
    it "names the file it writes and the registry" $ do
        firstLine (["registry", "overlay", "--blueprint", "b", "--state-token", stateToken] <> provider) `shouldBe` Just "ckeri: missing --overlay-out"
        firstLine (["registry", "overlay", "--blueprint", "b", "--overlay-out", "o"] <> provider) `shouldSatisfy` maybe False ("missing --state-token" `isInfixOf`)
    it "is refused for the main network before anything is read" $
        firstLine ["registry", "overlay", "--blueprint", "b", "--state-token", stateToken, "--overlay-out", "o", "--koios-url", "http://koios.invalid", "--network-magic", "764824073"]
            `shouldBe` Just "ckeri: mainnet is not supported"
    it "offers a help page with the flags it takes and no signer" $
        readRegistryRequestIn [] ["registry", "overlay", "--help"] >>= \case
            Right (AskedHelp page) -> do
                forM_ ["ckeri registry overlay", "--overlay-out", "--burn-attestation", "--payer", "--state-token", "--koios-url"] $ \text ->
                    page `shouldSatisfy` (text `isInfixOf`)
                page `shouldSatisfy` (not . ("--signing-key" `isInfixOf`))
            other -> expectationFailure ("the line did not read to a page: " <> either renderRefusal show other)
    it "ends a refusal with the usage and the hint the shared renderer prints, bound to the golden file" $ do
        golden <- readFile =<< getDataFileName "cli-test/golden/refusal-tail-overlay.txt"
        fmap (unlines . drop 1 . snd) (refusalOf (overlay ["--bogus", "1"])) `shouldBe` Just golden
