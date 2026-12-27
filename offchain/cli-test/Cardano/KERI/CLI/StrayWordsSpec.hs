{- |
Module      : Cardano.KERI.CLI.StrayWordsSpec
Description : A refused line repeats no user, password, query or fragment of an address (#959)

A word of a line may be a provider address pasted out of its option, or given twice. Read through
'parseInstructionsFor', which reads @checkpoint@, @status@ and a word in the command's place as the shipped command
does: the refusal is the registry commands' sentence, the address in it shown as Singular's
'Singular.Registry.ProviderAddress.shownWord' shows it.
-}
module Cardano.KERI.CLI.StrayWordsSpec (spec) where

import Cardano.KERI.CLI (parseInstructionsFor, registryRefusalLines)
import Control.Monad (forM_)
import Data.List (isInfixOf)
import Test.Hspec

secret, shown :: String
secret = "https://user:SECRET-PW@example.invalid/path?probe=SECRET-QUERY#SECRET-FRAGMENT"
shown = "https://example.invalid/path"

-- | The shapes a secret part comes in: any letter case of the scheme, none at all, and a password that ends the host early.
addresses :: [String]
addresses =
    [ secret
    , "HTTPS://user:SECRET-PW@example.invalid/path?probe=SECRET-QUERY"
    , "user:SECRET-PW@example.invalid/path"
    , "https://user:SECRET-1/SECRET-2?SECRET-3#SECRET-4@example.invalid/path"
    ]

-- | A whole line of a read command: the word added to it is the only thing wrong.
line :: String -> [String]
line verb = [verb, "--aid", "x", "--koios-url", "https://one.invalid", "--network-magic", "42"]

-- | The places a word can stand on a refused line.
places :: [String -> [String]]
places =
    [ \word -> line "status" <> [word]
    , \word -> line "checkpoint" <> ["--unknown-option", word]
    , \word -> line "status" <> ["--unknown-option=" <> word]
    , \word -> line "status" <> ["-x" <> word]
    , \word -> line "status" <> ["--aid", word]
    , \word -> line "checkpoint" <> ["--blueprint", "x", "--blueprint", word]
    , \word -> line "status" <> ["--koios-url", word]
    , \word -> line "checkpoint" <> ["--network-magic", word]
    , \word -> line "status" <> ["--version", word]
    , \word -> line "status" <> ["--config", word]
    , \word -> line "status" <> ["--wallet-config=" <> word]
    , pure
    , \word -> ["registry", "fold", "--koios-url", "https://one.invalid", "--network-magic", "42", "--koios-url", word]
    ]

refusal :: [String] -> IO [String]
refusal args = either registryRefusalLines (const []) <$> parseInstructionsFor args

spec :: Spec
spec = describe "#959 a refused line repeats no secret part of an address" $ do
    forM_ ["status", "checkpoint"] $ \verb -> do
        it (verb <> " says a stray word as no command of ckeri, without its secret parts") $
            refusal (line verb <> [secret]) `shouldReturn` ["ckeri: not a command ckeri supports: " <> verb <> " " <> shown]
        it (verb <> " names an option it does not read, and repeats no value") $
            refusal (line verb <> ["--unknown-option", secret]) `shouldReturn` ["ckeri: --unknown-option is not a flag ckeri reads"]
        it (verb <> " says an option given twice, and repeats no value") $
            refusal (line verb <> ["--aid", secret]) `shouldReturn` ["ckeri: --aid is given twice: give it once"]

    it "says a shared wallet setting given twice the same way, for a read and for a registry command" $
        forM_ [line "status", ["registry", "fold", "--koios-url", "https://one.invalid", "--network-magic", "42"]] $ \whole ->
            (take 1 <$> refusal (whole <> ["--koios-url", secret])) `shouldReturn` ["ckeri: --koios-url is given twice: give it once"]

    it "says a word in the command's place, and goes on with the available commands" $
        (take 2 <$> refusal [secret]) `shouldReturn` ["ckeri: not a command ckeri supports: " <> shown, "available commands:"]

    it "prints no secret part, wherever the address stands on the line" $
        forM_ addresses $ \address ->
            forM_ places $ \place -> do
                said <- refusal (place address)
                (place address, said) `shouldSatisfy` (\(_, lines') -> not (null lines') && not (any ("SECRET" `isInfixOf`) lines'))
