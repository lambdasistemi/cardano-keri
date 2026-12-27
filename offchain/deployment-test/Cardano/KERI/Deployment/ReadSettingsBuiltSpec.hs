{-# LANGUAGE LambdaCase #-}

{- |
Module      : Cardano.KERI.Deployment.ReadSettingsBuiltSpec
Description : the built ckeri checkpoint and status read the settings the registry commands read (#661)

The five registry commands read their standing settings in Singular's order: the flag on the line, then the @SINGULAR_*@ variable, then the flat JSON
file (@--config@, @SINGULAR_CONFIG@, or @singular.json@ in the working directory); the blueprint then falls back to @CKERI_BLUEPRINT@. These examples run
the built @ckeri checkpoint@ and @ckeri status@ (the command the runner names in @KERI_CKERI_EXE@), as a person's shell runs them: the environment is
only what an example gives, the working directory is a folder of its own that holds the file, and the line is only @--aid@ unless an example says more.

What shows that a setting was read is where the command goes next. A read of the rebuilt registry opens its blueprint before it reaches the provider, and
a blueprint that is not there is refused naming its path; so each example gives a path that is not a file, and the path the command names is the setting it
read. A command that read none of them is refused for naming no registry. Every example carries what the command
printed, so a failure says what it saw.
-}
module Cardano.KERI.Deployment.ReadSettingsBuiltSpec (spec) where

import Control.Monad (forM_)
import Data.List (isInfixOf, isPrefixOf)
import Data.Text qualified as T
import Singular.Testing.FakeService (Seen (..), respond, withFakeService)
import System.Directory (createDirectoryIfMissing)
import System.Environment (lookupEnv)
import System.Exit (ExitCode (..))
import System.FilePath ((</>))
import System.IO.Temp (withSystemTempDirectory)
import System.Process (CreateProcess (..), proc, readCreateProcessWithExitCode)
import Test.Hspec

policyHex :: String
policyHex = concat (replicate 28 "aa")

tokenOf :: String -> String
tokenOf nameByte = policyHex <> "." <> concat (replicate 32 nameByte)

fileToken :: String
fileToken = tokenOf "bb"

aid :: String
aid = "EK2yEfOqPealBis14Qsz0SryEboxaAu9CG24ttSxUKW9"

-- | What a run of the built command left.
data Ran = Ran
    { ranStatus :: ExitCode
    , ranOut :: String
    , ranErr :: String
    }

-- | What the command printed, for a failure to carry.
said :: Ran -> String
said r = "exit " <> show (ranStatus r) <> "; standard output: " <> show (ranOut r) <> "; standard error: " <> show (ranErr r)

builtCommand :: IO FilePath
builtCommand = lookupEnv "KERI_CKERI_EXE" >>= maybe (fail "KERI_CKERI_EXE names the built ckeri these examples run, and it is not set") pure

{- | Run the built command in a folder of its own: the environment is HOME (the folder) and what the example gives, nothing else. The file given is
written as @singular.json@ there; the files given by name are written beside it.
-}
runIn :: [(String, String)] -> Maybe String -> [(FilePath, String)] -> [String] -> IO Ran
runIn variables file others args = withSystemTempDirectory "read-settings-built" $ \dir -> do
    exe <- builtCommand
    mapM_ (writeFile (dir </> "singular.json")) file
    forM_ others $ \(name, text) -> createDirectoryIfMissing True dir >> writeFile (dir </> name) text
    (status, out, err) <-
        readCreateProcessWithExitCode
            (proc exe args){cwd = Just dir, env = Just ([("HOME", dir)] <> [(k, replaceDir dir v) | (k, v) <- variables])}
            ""
    pure (Ran status out err)
  where
    replaceDir dir = \case
        '@' : rest -> dir <> rest
        value -> value

{- | A Koios server on loopback that refuses every request, and what it was asked: the base URL it serves (ending in @/api/v1@) is given with a path
prefix that only one source of a setting names, and the paths the server saw say which source the command read. The text of a refusal does not: since Singular
v1.2.0 a transport failure is printed as @reason=Unreachable@ with no detail, the same for every address that cannot be reached.
-}
withListener :: (String -> IO [Seen] -> IO a) -> IO a
withListener act = withFakeService (\_ _ -> respond 400 [] "") (act . T.unpack)

-- | The URL of a listener under a path prefix: @http://127.0.0.1:PORT/PREFIX/api/v1@.
under :: String -> String -> String
under prefix base = take (length base - length apiRoot) base <> "/" <> prefix <> apiRoot
  where
    apiRoot = "/api/v1" :: String

-- | Whether the listener was asked for something under a prefix.
askedUnder :: String -> [Seen] -> Bool
askedUnder prefix = any ((("/" <> prefix <> "/api/v1/") `isPrefixOf`) . T.unpack . seenPath)

-- | The registry every command of the demo shares, with a blueprint that is not a file: the file holds the registry alone, the chain is a shared wallet setting.
sharedFile :: String -> String
sharedFile blueprintPath =
    "{\"state-token\": \""
        <> fileToken
        <> "\", \"blueprint\": \""
        <> blueprintPath
        <> "\"}"

-- | The shared wallet settings that name a provider nobody listens on and the network of the local chain, as the variables of the wallet library.
chain :: [(String, String)]
chain = [("CWT_KOIOS_URL", "http://127.0.0.1:9/api/v1"), ("CWT_NETWORK_MAGIC", "42")]

-- | The two read commands, each with its line.
commands :: [(String, [String])]
commands = [("checkpoint", ["checkpoint", "--aid", aid]), ("status", ["status", "--aid", aid])]

spec :: Spec
spec = describe "#661 the built ckeri checkpoint and status read the settings the registry commands read" $ do
    forM_ commands $ \(name, line) -> describe ("ckeri " <> name) $ do
        it "reads the registry and the blueprint from singular.json in the working directory, with only --aid on the line" $ do
            ran <- runIn chain (Just (sharedFile "from-the-file.json")) [] line
            check ("blueprint-unreadable: from-the-file.json" `isInfixOf` ranErr ran) ("it did not go to the blueprint of the file: " <> said ran)

        it "reads the file --config names, and the file SINGULAR_CONFIG names" $ do
            byFlag <- runIn chain Nothing [("elsewhere.json", sharedFile "from-the-named-file.json")] (line <> ["--config", "elsewhere.json"])
            check ("blueprint-unreadable: from-the-named-file.json" `isInfixOf` ranErr byFlag) ("--config: " <> said byFlag)
            byVariable <- runIn (chain <> [("SINGULAR_CONFIG", "@/elsewhere.json")]) Nothing [("elsewhere.json", sharedFile "from-the-variable-file.json")] line
            check ("blueprint-unreadable: from-the-variable-file.json" `isInfixOf` ranErr byVariable) ("SINGULAR_CONFIG: " <> said byVariable)

        it "gives the line its flag over the variable, and the variable over the file" $ do
            byFlag <- runIn (chain <> [("SINGULAR_BLUEPRINT", "from-the-variable.json")]) (Just (sharedFile "from-the-file.json")) [] (line <> ["--blueprint", "from-the-line.json"])
            check ("blueprint-unreadable: from-the-line.json" `isInfixOf` ranErr byFlag) ("the line did not win: " <> said byFlag)
            byVariable <- runIn (chain <> [("SINGULAR_BLUEPRINT", "from-the-variable.json")]) (Just (sharedFile "from-the-file.json")) [] line
            check ("blueprint-unreadable: from-the-variable.json" `isInfixOf` ranErr byVariable) ("the variable did not win over the file: " <> said byVariable)

        it "takes CKERI_BLUEPRINT when nothing else names a blueprint, and the file over it" $ do
            let noBlueprint = "{\"state-token\": \"" <> fileToken <> "\"}"
            fallback <- runIn (chain <> [("CKERI_BLUEPRINT", "from-the-shell.json")]) (Just noBlueprint) [] line
            check ("blueprint-unreadable: from-the-shell.json" `isInfixOf` ranErr fallback) ("the shell's blueprint was not the last resort: " <> said fallback)
            over <- runIn (chain <> [("CKERI_BLUEPRINT", "from-the-shell.json")]) (Just (sharedFile "from-the-file.json")) [] line
            check ("blueprint-unreadable: from-the-file.json" `isInfixOf` ranErr over) ("the file did not win over CKERI_BLUEPRINT: " <> said over)

        it "refuses a line that names no registry when CKERI_BLUEPRINT is set (the packaged command sets it)" $ do
            ran <- runIn (chain <> [("CKERI_BLUEPRINT", "from-the-shell.json")]) Nothing [] line
            check ("registry-not-selected" `isInfixOf` ranErr ran && ranStatus ran /= ExitSuccess && not ("registry-incomplete" `isInfixOf` ranErr ran)) ("a line that names no registry was not refused for it, or the shell's blueprint turned it into a registry read: " <> said ran)

        it "refuses a file that names a passphrase, by name, and goes no further" $ do
            ran <- runIn chain (Just "{\"passphrase\": \"x\"}") [] line
            check ("passphrase" `isInfixOf` ranErr ran && ranStatus ran /= ExitSuccess) ("a file naming a passphrase was not refused by name: " <> said ran)

        it "refuses a file that is not JSON, naming the file" $ do
            ran <- runIn chain (Just "koios-url: nothing") [] line
            check ("singular.json" `isInfixOf` ranErr ran && ranStatus ran /= ExitSuccess) ("a file that is not JSON was not refused naming it: " <> said ran)

        it "refuses the koios-url key of the old YAML file by name, with the shared setting that replaces it, and never reaches the provider" $ withListener $ \base seen -> do
            attested <- attestedBlueprint
            ran <- runIn [] Nothing [("ckeri.yaml", name <> ":\n  koios-url: " <> under "from-yaml" base <> "\n")] (["--config-file", "ckeri.yaml"] <> line <> legacyLine attested)
            asked <- seen
            check (" names koios-url, which was removed" `isInfixOf` ranErr ran && "CWT_KOIOS_URL" `isInfixOf` ranErr ran && ranStatus ran /= ExitSuccess) ("the retired key was not refused by name: " <> said ran)
            check (null asked) ("the listener was reached after the retired key: " <> show (map seenPath asked))

        it "refuses CKERI_KOIOS_URL by name, with the shared setting that replaces it, and never reaches the provider" $ withListener $ \base seen -> do
            attested <- attestedBlueprint
            ran <- runIn [("CKERI_KOIOS_URL", under "from-variable" base)] Nothing [] (line <> legacyLine attested)
            asked <- seen
            check ("CKERI_KOIOS_URL was removed" `isInfixOf` ranErr ran && "CWT_KOIOS_URL" `isInfixOf` ranErr ran && ranStatus ran /= ExitSuccess) ("the retired variable was not refused by name: " <> said ran)
            check (null asked) ("the listener was reached after the retired variable: " <> show (map seenPath asked))

        it "takes the provider from CWT_KOIOS_URL, and from the wallet configuration file the variable CWT_CONFIG_FILE names" $ withListener $ \base seen -> do
            attested <- attestedBlueprint
            byVariable <- runIn [("CWT_KOIOS_URL", under "from-variable" base), ("CWT_NETWORK_MAGIC", "1")] Nothing [] (line <> ["--state-token", fileToken, "--blueprint", attested])
            fromVariable <- seen
            check (askedUnder "from-variable" fromVariable) ("the variable's koios URL was not the one the command used; the listener saw " <> show (map seenPath fromVariable) <> ": " <> said byVariable)
            byFile <- runIn [("CWT_CONFIG_FILE", "@/wallet.yaml")] Nothing [("wallet.yaml", "koios-url: " <> under "from-wallet-file" base <> "\nnetwork-magic: 1\n")] (line <> ["--state-token", fileToken, "--blueprint", attested])
            fromFile <- seen
            check (askedUnder "from-wallet-file" fromFile) ("the wallet configuration file's koios URL was not the one the command used; the listener saw " <> show (map seenPath fromFile) <> ": " <> said byFile)

        it "control: with no koios URL from any source the command does not go to that listener" $ withListener $ \_ seen -> do
            attested <- attestedBlueprint
            ran <- runIn [] Nothing [] (line <> legacyLine attested)
            asked <- seen
            check (null asked) ("a command with no koios URL reached the listener; it saw " <> show (map seenPath asked) <> ": " <> said ran)

        it "combines the wallet configuration file with singular.json: the wallet file gives the chain, singular.json the registry and the blueprint" $ do
            ran <- runIn [("CWT_CONFIG_FILE", "@/wallet.yaml")] (Just (sharedFile "from-the-file.json")) [("wallet.yaml", "koios-url: http://127.0.0.1:9/api/v1\nnetwork-magic: 42\n")] line
            check ("blueprint-unreadable: from-the-file.json" `isInfixOf` ranErr ran) ("the wallet file and singular.json were not combined: " <> said ran)

    describe "the commands outside the set read none of those sources" $ do
        forM_ [("ckeri list", ["list"]), ("ckeri payer", ["payer", "--address", "addr_test1vqe0wce07yt5q3edyp68vnhlx66wmdn7d76ty65czxgn5uqgp0v7r"]), ("ckeri manifest verify", ["manifest", "verify"]), ("ckeri board list", ["board", "list"])] $ \(label, args) ->
            it (label <> " is refused as unrecognised, and answers as it does with no file, whatever singular.json holds and whatever SINGULAR_CONFIG names") $ do
                clean <- runIn [] Nothing [] args
                check ("ckeri: not a command ckeri supports: " `isInfixOf` ranErr clean && ranStatus clean /= ExitSuccess) (label <> " was not refused as an unrecognised command: " <> said clean)
                malformed <- runIn [] (Just "koios-url: nothing") [] args
                missing <- runIn [("SINGULAR_CONFIG", "@/no-such-file.json")] Nothing [] args
                passphrase <- runIn [] (Just "{\"passphrase\": \"x\"}") [] args
                forM_ [("a malformed singular.json", malformed), ("a SINGULAR_CONFIG naming a missing file", missing), ("a singular.json naming a passphrase", passphrase)] $ \(what, ran) ->
                    check (sameAnswer clean ran) (label <> " with " <> what <> " answered differently from its answer with no file. With no file: " <> said clean <> ". With it: " <> said ran)

    describe "one file serves every command" $ do
        it "is read by ckeri registry fold as it is by checkpoint and status: the registry of the file, the vault of the line is the signer" $ do
            ran <- runIn chain (Just (sharedFile "from-the-file.json")) [] ["registry", "fold", "--pending", concat (replicate 32 "aa") <> "#0", "--signing-key-vault", "controller.vault"]
            check ("controller.vault" `isInfixOf` ranErr ran || "controller.vault" `isInfixOf` ranOut ran) ("the registry command did not read the shared file: " <> said ran)
  where
    check ok message = if ok then pure () else expectationFailure message

-- | The attested blueprint the runner names: a file the command can read, so that a line with it goes on to the provider.
attestedBlueprint :: IO FilePath
attestedBlueprint = lookupEnv "KERI_ATTESTED_BLUEPRINT" >>= maybe (fail "KERI_ATTESTED_BLUEPRINT names a blueprint these examples read, and it is not set") pure

-- | The rest of a line that goes on to the provider on the preprod network: the registry, a readable blueprint, and no other source of the URL.
legacyLine :: FilePath -> [String]
legacyLine blueprintPath = ["--state-token", fileToken, "--blueprint", blueprintPath, "--network-magic", "1"]

-- | Two runs answered alike: the same status and the same two streams.
sameAnswer :: Ran -> Ran -> Bool
sameAnswer a b = ranStatus a == ranStatus b && ranOut a == ranOut b && ranErr a == ranErr b
