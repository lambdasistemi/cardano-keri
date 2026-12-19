{- |
Module      : Cardano.KERI.CLI.WalletMountSpec
Description : @ckeri wallet@ is the wallet command tree of cardano-wallet-tools, mounted under the word wallet (#740)

The tree is run by the library: this program declares none of its commands, flags, variables or help pages. What is ckeri's own is the way the tree is invoked
(the words @ckeri wallet@), the refusal of the names the shared settings replaced before the library reads anything, and the version row that names the
wallet library. Each is shown to hold for more than one name, beside a line that is accepted.
-}
module Cardano.KERI.CLI.WalletMountSpec (spec) where

import Cardano.KERI.CLI (runWalletMount, versionRows)
import Cardano.KERI.TestSupport.Capture (runCaptured)
import Control.Monad (forM_)
import Data.List (isInfixOf, isPrefixOf, isSuffixOf)
import Data.Version (makeVersion)
import Singular.CLI.Version (builtCommit)
import System.Exit (ExitCode (..), exitWith)
import Test.Hspec

-- | The mount run on a line, in a given environment: its status, what it printed on standard output and on standard error.
mounted :: [(String, String)] -> [String] -> IO (ExitCode, String, String)
mounted environment args = runCaptured (runWalletMount environment args >>= exitWith)

spec :: Spec
spec = describe "ckeri wallet is the wallet command tree of cardano-wallet-tools" $ do
    describe "the tree is run by the library, invoked as ckeri wallet" $ do
        it "answers a request for the help of the tree with the library's status, naming the invocation ckeri wallet and each command of the tree" $ do
            (status, out, _) <- mounted [] ["wallet", "--help"]
            status `shouldBe` ExitSuccess
            out `shouldSatisfy` ("ckeri wallet" `isInfixOf`)
            forM_ ["seal", "sign-tx", "bundle", "create", "address", "sign", "submit", "send"] $ \command ->
                (command, out) `shouldSatisfy` \(_, page) -> any ((command `isPrefixOf`) . dropWhile (== ' ')) (lines page)
        it "answers the help of each command of the tree, and the page of every one names the invocation of the program" $
            forM_ ["seal", "sign-tx", "create", "address", "sign", "submit", "send"] $ \command -> do
                (status, out, _) <- mounted [] ["wallet", command, "--help"]
                (command, status) `shouldBe` (command, ExitSuccess)
                (command, "ckeri wallet " <> command) `shouldSatisfy` \(_, invocation) -> invocation `isInfixOf` out
        it "refuses a command the tree does not have, with the library's status, and prints nothing on standard output" $ do
            (status, out, err) <- mounted [] ["wallet", "no-such-command"]
            status `shouldBe` ExitFailure 1
            out `shouldBe` ""
            err `shouldSatisfy` (not . null)
    describe "the names the shared settings replaced are refused by name, before the library reads anything" $ do
        let removed name line = ("ckeri: " <> name <> " was removed: ") `isPrefixOf` line
            variables =
                [ ("CKERI_KOIOS_URL", "CWT_KOIOS_URL")
                , ("CKERI_KOIOS_TOKEN_FILE", "CWT_KOIOS_TOKEN_FILE")
                , ("CKERI_NETWORK_MAGIC", "CWT_NETWORK_MAGIC")
                , ("CKERI_NETWORK_TIME", "CWT_NETWORK_TIME")
                , ("CKERI_VAULT", "CWT_SIGNING_KEY_VAULT")
                , ("CKERI_SIGNING_KEY_FILE", "CWT_SIGNING_KEY")
                , ("SINGULAR_KOIOS_URL", "CWT_KOIOS_URL")
                , ("SINGULAR_NETWORK_TIME", "CWT_NETWORK_TIME")
                , ("SINGULAR_VAULT", "CWT_SIGNING_KEY_VAULT")
                , ("SINGULAR_PASSPHRASE", "CWT_PASSPHRASE")
                , ("SINGULAR_WALLET_SKEY", "CWT_SIGNING_KEY")
                ]
        it "accepts the line none of them is given to, as the control of the refusals" $ do
            (status, _, _) <- mounted [] ["wallet", "--help"]
            status `shouldBe` ExitSuccess
        it "refuses each removed variable, with the status of a refused line and the setting that replaces it, beside nothing on standard output" $
            forM_ variables $ \(name, replacement) -> do
                (status, out, err) <- mounted [(name, "x")] ["wallet", "--help"]
                (name, status, out) `shouldBe` (name, ExitFailure 2, "")
                (name, err) `shouldSatisfy` \(_, said) -> removed name (head' (lines said)) && replacement `isInfixOf` said
        it "refuses each removed flag, with the status of a refused line and the flag that replaces it" $
            forM_ [("--wallet-skey", "--signing-key"), ("--vault", "--signing-key-vault")] $ \(flag, replacement) -> do
                (status, out, err) <- mounted [] ["wallet", "send", flag, "k"]
                (flag, status, out) `shouldBe` (flag, ExitFailure 2, "")
                (flag, err) `shouldSatisfy` \(_, said) -> removed flag (head' (lines said)) && replacement `isInfixOf` said
    describe "ckeri --version names its version, the commit it was built from, and the wallet library" $ do
        it "prints, first, the release of ckeri and the commit stamped into the executable, then the wallet library's release and the commit it was built from" $ do
            let rows = versionRows (makeVersion [0, 8, 0])
            length rows `shouldBe` 2
            take 1 rows `shouldBe` ["ckeri 0.8.0 (commit " <> builtCommit <> ")"]
            drop 1 rows `shouldSatisfy` \case
                [row] -> "cardano-wallet-tools " `isPrefixOf` row && "-commit-" `isInfixOf` row
                _ -> False
        it "names a commit and never a placeholder: the commit of the build, marked dirty or unknown, or the 40 digits of a commit, and never an empty or a padded one" $ do
            let row = head' (versionRows (makeVersion [0, 8, 0]))
                named = takeWhile (/= ')') (drop (length ("ckeri 0.8.0 (commit " :: String)) row)
            ("ckeri 0.8.0 (commit " `isPrefixOf` row, ")" `isSuffixOf` row) `shouldBe` (True, True)
            named `shouldSatisfy` \commit -> commit == "unknown" || isCommit commit
  where
    isCommit commit = case break (== '-') commit of
        (digits, rest) -> length digits == 40 && all (`elem` ['0' .. '9'] <> ['a' .. 'f']) digits && rest `elem` ["", "-dirty"]
    head' = \case
        first : _ -> first
        [] -> ""
