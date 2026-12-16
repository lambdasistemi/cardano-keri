{-# LANGUAGE LambdaCase #-}
{-# LANGUAGE OverloadedStrings #-}

{- |
Module      : Cardano.KERI.CLI.AttestationCommandLineSpec
Description : The attestation commands' command line (#731), read by Singular's own reader

@ckeri attestation publish@, @mint@, @read@ and @burn@ are read as the registry commands are: by the shared reader over the common flags, with its refusal
texts and the usage and the hint of the command a refusal ends with. The three that spend take exactly one signer; @read@ spends nothing and takes none. Each
names its registry as the four registry commands do (the state token, or the address that gives it) and its own flags, and no other command's.

Written from the lines a person types: nothing here constructs a type the commands will have, so the examples execute the reader and fail while it does not
know the group.
-}
module Cardano.KERI.CLI.AttestationCommandLineSpec (spec) where

import Cardano.KERI.Deployment.Registry.Command.Line
import Control.Monad (forM_)
import Data.Either (isRight)
import Data.List (isInfixOf)
import Data.Maybe (listToMaybe)
import Singular.Registry.ProviderSettings (ProviderSettings (..))
import System.Exit (ExitCode (..))
import Test.Hspec

stateToken :: String
stateToken = "aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa.bbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbb"

identifier :: String
identifier = replicate 44 'E'

provider :: [String]
provider = ["--koios-url", "http://koios.invalid", "--network-magic", "42"]

-- | The flags a verb owns.
own :: String -> [String]
own = \case
    "publish" -> ["--attestation-reference-out", "reference.json"]
    "mint" -> ["--aid", identifier, "--replies", "replies.cesr", "--attestation-reference", "reference.json"]
    "burn" -> ["--token-name", replicate 64 'a', "--attestation-reference", "reference.json"]
    "read" -> ["--aid", identifier]
    _ -> []

-- | A line of a verb with the flags it owns, the registry and the blueprint, and nothing of a signer or a provider.
line :: String -> [String] -> [String]
line verb extra = ["attestation", verb, "--blueprint", "b", "--state-token", stateToken] <> own verb <> extra

-- | The first refusal line, behind the program name, or Nothing if the line is accepted: the line is read, then the settings of its command, as the program reads them.
firstLine :: [String] -> Maybe String
firstLine args = either (listToMaybe . refusalLines args) (const Nothing) (readRegistryLine args >>= registrySettingsOf)

spec :: Spec
spec = describe "#731 the attestation commands' command line is read by Singular's reader" $ do
    forM_ ["publish", "mint", "burn"] $ \verb -> describe ("attestation " <> verb) $ do
        let args extra = line verb (extra <> provider)
        it "is read with a signer and the provider, as the registry commands are" $ do
            readRegistryLine (args ["--signing-key", "k"]) `shouldSatisfy` isRight
            readRegistryLine (args ["--signing-key-vault", "w.vault", "--passphrase-fd", "3"]) `shouldSatisfy` isRight
            fmap (providerMagic . lineProvider) (readRegistryLine (args ["--signing-key", "k"])) `shouldBe` Right 42
            fmap (map fst . lineFlags) (readRegistryLine (args ["--signing-key", "k"])) `shouldSatisfy` either (const False) ("--state-token" `elem`)
        it "takes exactly one signer, and says so in the reader's own words" $ do
            firstLine (args []) `shouldSatisfy` maybe False ("ckeri: partially configured write: no signer;" `isInfixOf`)
            firstLine (args ["--signing-key", "k", "--signing-key-vault", "v"]) `shouldBe` Just "ckeri: --signing-key-vault cannot be combined with --signing-key: a write takes exactly one signer"
            firstLine (line verb ["--signing-key", "k", "--network-magic", "42"]) `shouldSatisfy` maybe False ("missing --koios-url" `isInfixOf`)
        it "names no registry, no secret and no node socket" $ do
            firstLine (["attestation", verb, "--blueprint", "b", "--signing-key", "k"] <> own verb <> provider) `shouldSatisfy` isMissing "--state-token"
            firstLine (args ["--signing-key", "k", "--passphrase", "x"]) `shouldBe` Just "ckeri: --passphrase is not a flag ckeri reads"
            firstLine (args ["--signing-key", "k", "--node-socket", "n"])
                `shouldBe` Just "ckeri: --node-socket was removed: singular uses Koios through --koios-url and optional --koios-token-file"
        it "is a refusal of the command's own usage, with the hint of this command" $
            case readRegistryLine (args ["--signing-key", "k", "--signing-key-vault", "v"]) of
                Right _ -> expectationFailure "the line was accepted"
                Left err -> do
                    let printed = refusalLines (args ["--signing-key", "k", "--signing-key-vault", "v"]) err
                    printed `shouldSatisfy` any (("Usage: ckeri attestation " <> verb) `isInfixOf`)
                    last printed `shouldBe` ("Try 'ckeri attestation " <> verb <> " --help'.")
                    fst (refusalOutcome (args ["--signing-key", "k", "--signing-key-vault", "v"]) err) `shouldBe` ExitFailure 2
        it "refuses --confirm-timeout by name, as the registry commands do" $
            firstLine (args ["--signing-key", "k", "--confirm-timeout", "5"]) `shouldBe` Just ("ckeri: --confirm-timeout is not accepted by attestation " <> verb)
    describe "the flags each command owns" $ do
        let signed verb extra = line verb (["--signing-key", "k"] <> extra <> provider)
        it "publish takes the file the record is written to, and none of the others" $ do
            firstLine (signed "publish" []) `shouldBe` Nothing
            forM_ ["--aid", "--replies", "--token-name", "--attestation-reference"] $ \flag ->
                firstLine (signed "publish" [flag, "x"]) `shouldBe` Just ("ckeri: " <> flag <> " is not accepted by attestation publish")
        it "mint takes the replies, the identifier and the record it reads, and refuses the burn's and the publication's flags" $ do
            firstLine (signed "mint" []) `shouldBe` Nothing
            forM_ ["--token-name", "--attestation-reference-out", "--kli-export"] $ \flag ->
                firstLine (signed "mint" [flag, "x"]) `shouldBe` Just ("ckeri: " <> flag <> " is not accepted by attestation mint")
            firstLine (["attestation", "mint", "--blueprint", "b", "--state-token", stateToken, "--aid", identifier, "--attestation-reference", "r", "--signing-key", "k"] <> provider)
                `shouldBe` Just "ckeri: missing --replies"
        it "burn names the unit it burns and the record it reads, not an identifier or replies" $ do
            firstLine (signed "burn" []) `shouldBe` Nothing
            forM_ ["--aid", "--replies", "--attestation-reference-out"] $ \flag ->
                firstLine (signed "burn" [flag, "x"]) `shouldBe` Just ("ckeri: " <> flag <> " is not accepted by attestation burn")
            firstLine (["attestation", "burn", "--blueprint", "b", "--state-token", stateToken, "--attestation-reference", "r", "--signing-key", "k"] <> provider)
                `shouldBe` Just "ckeri: missing --token-name"
    describe "attestation read spends nothing" $ do
        let reading extra = line "read" (extra <> provider)
        it "is read with the provider and the registry and no signer" $ do
            firstLine (reading []) `shouldBe` Nothing
            fmap (providerMagic . lineProvider) (readRegistryLine (reading [])) `shouldBe` Right 42
        it "refuses every signer flag by name, and the flags of the commands that spend" $ do
            forM_ [("--signing-key", "k"), ("--signing-key-vault", "v"), ("--wallet-address", "addr_test1vzyg8ndhzscnk7krsfrvrhvddlplsp8320qlr3x28ptphgqlxnx9d"), ("--bundle", "b"), ("--passphrase-fd", "3")] $ \(flag, value) ->
                firstLine (reading [flag, value]) `shouldBe` Just ("ckeri: " <> flag <> " is not accepted by attestation read")
            forM_ ["--replies", "--token-name", "--attestation-reference", "--attestation-reference-out"] $ \flag ->
                firstLine (reading [flag, "x"]) `shouldBe` Just ("ckeri: " <> flag <> " is not accepted by attestation read")
        it "names its identifier and its registry" $ do
            firstLine (["attestation", "read", "--blueprint", "b", "--state-token", stateToken] <> provider) `shouldBe` Just "ckeri: missing --aid"
            firstLine (["attestation", "read", "--blueprint", "b", "--aid", identifier] <> provider) `shouldSatisfy` isMissing "--state-token"
            firstLine ["attestation", "read", "--blueprint", "b", "--state-token", stateToken, "--aid", identifier, "--network-magic", "42"] `shouldSatisfy` isMissing "--koios-url"
        it "is a command of the group and no other word is" $ do
            firstLine (["attestation", "freeze", "--blueprint", "b"] <> provider) `shouldSatisfy` maybe False ("freeze" `isInfixOf`)
            firstLine (["registry", "mint", "--blueprint", "b"] <> provider) `shouldSatisfy` maybe False ("mint" `isInfixOf`)
  where
    isMissing flag = maybe False (\text -> ("missing " <> flag) `isInfixOf` text)
