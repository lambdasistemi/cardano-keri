{-# LANGUAGE LambdaCase #-}

{- |
Module      : Cardano.KERI.Deployment.RegistryCommandLineBuiltSpec
Description : the built @ckeri registry@ honours the help, the version and the trace its command line accepts (#682)

These examples run the built @ckeri@ (the command the runner names in @KERI_CKERI_EXE@), as a person's shell runs it: the environment is the folder
that is HOME and what an example gives, the working directory is a folder of its own, and what is observed is the exit status, the two streams and the
files the command leaves.

* A request for help (@--help@, @-h@) on a registry command prints that command's page and ends with status 0, on an incomplete line and on a complete
  one alike, and nothing else happens: no settings are read (a configuration file that cannot be read does not matter, a named pipe nobody writes to
  does not block it), no signer is opened, no provider is contacted, no receipt is written.
* @--version@ on a registry line prints the identity line with the package's version.
* A trace flag on a registry line produces the trace Singular documents for it.
* The summary @ckeri --help@ prints says what the program does.
-}
module Cardano.KERI.Deployment.RegistryCommandLineBuiltSpec (spec) where

import Control.Monad (forM_)
import Data.List (isInfixOf, isPrefixOf)
import Data.Version (showVersion)
import Paths_cardano_keri (version)
import System.Directory (doesDirectoryExist, listDirectory)
import System.Environment (lookupEnv)
import System.Exit (ExitCode (..))
import System.FilePath ((</>))
import System.IO.Temp (withSystemTempDirectory)
import System.Posix.Files (createNamedPipe, ownerReadMode, ownerWriteMode, unionFileModes)
import System.Process (CreateProcess (..), proc, readCreateProcessWithExitCode)
import System.Timeout (timeout)
import Test.Hspec

-- | The five registry commands, with a line that is complete for each of them on a provider nobody listens on.
data Command = Command
    { commandName :: String
    , commandComplete :: FilePath -> [String]
    -- ^ the arguments after @registry <name>@, given the folder the run is in
    }

policyHex :: String
policyHex = concat (replicate 28 "aa")

token :: String
token = policyHex <> "." <> concat (replicate 32 "bb")

provider :: [String]
provider = ["--koios-url", "http://127.0.0.1:9/api/v1", "--network-magic", "42"]

signerIn :: FilePath -> [String]
signerIn dir = ["--wallet-skey", dir </> "payment.skey"]

commands :: [Command]
commands =
    [ Command "deploy" (\d -> signerIn d <> provider <> ["--blueprint", "b.json", "--registration-cost", "1", "--minimum-tip", "1", "--process-time", "1", "--booking-width", "1", "--max-equivocators", "1", "--minimum-ada", "1"])
    , Command "register" (\d -> signerIn d <> provider <> ["--state-token", token, "--blueprint", "b.json", "--kli-export", "e.cesr"])
    , Command "advance" (\d -> signerIn d <> provider <> ["--state-token", token, "--blueprint", "b.json", "--aid", "Dexample", "--rotation-export", "r.cesr"])
    , foldCommand
    , Command "return" (\d -> signerIn d <> provider <> ["--state-token", token, "--blueprint", "b.json", "--request", concat (replicate 32 "aa") <> "#0"])
    ]

-- | The command the trace examples run: its line ends in a refusal by name before any read, because a missing blueprint is refused first.
foldCommand :: Command
foldCommand = Command "fold" (\d -> signerIn d <> provider <> ["--state-token", token, "--blueprint", "b.json"])

-- | What a run of the built command left.
data Ran = Ran
    { ranStatus :: ExitCode
    , ranOut :: String
    , ranErr :: String
    , ranFiles :: [FilePath]
    -- ^ every file the folder holds afterwards, relative to it, the key file excluded
    }

said :: Ran -> String
said r = "exit " <> show (ranStatus r) <> "; standard output: " <> show (ranOut r) <> "; standard error: " <> show (ranErr r) <> "; files: " <> show (ranFiles r)

builtCommand :: IO FilePath
builtCommand = lookupEnv "KERI_CKERI_EXE" >>= maybe (fail "KERI_CKERI_EXE names the built ckeri these examples run, and it is not set") pure

-- | A signing key the command can open, so that a run that goes on past its settings reaches the chain's rules.
keyFile :: String
keyFile = "{\"type\":\"PaymentSigningKeyShelley_ed25519\",\"description\":\"\",\"cborHex\":\"5820" <> concat (replicate 32 "11") <> "\"}"

-- | Run the built command in a folder of its own that holds a signing key; the environment is HOME (the folder) and what the example gives.
runIn :: [(String, String)] -> (FilePath -> IO ()) -> [String] -> IO Ran
runIn variables prepare args = withSystemTempDirectory "registry-line-built" $ \dir -> do
    exe <- builtCommand
    writeFile (dir </> "payment.skey") keyFile
    prepare dir
    (status, out, err) <-
        readCreateProcessWithExitCode
            (proc exe args){cwd = Just dir, env = Just ([("HOME", dir)] <> variables)}
            ""
    files <- filesUnder dir ""
    pure (Ran status out err (filter (/= "payment.skey") files))

filesUnder :: FilePath -> FilePath -> IO [FilePath]
filesUnder root relative = do
    names <- listDirectory (root </> relative)
    fmap concat $ mapM (\name -> let path = relative </> name in doesDirectoryExist (root </> path) >>= \case True -> filesUnder root path; False -> pure [path]) names

check :: Bool -> String -> Expectation
check ok message = if ok then pure () else expectationFailure message

-- | The identity line the help pages and the version answer open with: the program, the package's version, the commit.
identity :: String
identity = "ckeri " <> showVersion version <> " (commit unknown)"

spec :: Spec
spec = describe "#682 the built ckeri registry honours the help, the version and the trace its command line accepts" $ do
    describe "help" $
        forM_ commands $ \command -> describe ("ckeri registry " <> commandName command) $ do
            forM_ ["--help", "-h"] $ \flag -> do
                it ("prints the command's page for " <> flag <> " on a line that names nothing, and ends with status 0") $ do
                    ran <- runIn [] (const (pure ())) ["registry", commandName command, flag]
                    check (ranStatus ran == ExitSuccess) ("the exit status was not 0: " <> said ran)
                    check (("Usage: ckeri registry " <> commandName command) `isInfixOf` ranOut ran) ("the page is not the command's: " <> said ran)
                    check ("CKERI_BLUEPRINT" `isInfixOf` ranOut ran) ("the notes declared for the page are not shown: " <> said ran)
                    check (identity `isPrefixOf` ranOut ran) ("the page does not open with the identity line " <> show identity <> ": " <> said ran)
                    check (null (ranErr ran)) ("a help request wrote to standard error: " <> said ran)

                it ("prints the same page for " <> flag <> " on a complete line, and runs nothing: no receipt, no file, no provider") $ do
                    bare <- runIn [] (const (pure ())) ["registry", commandName command, flag]
                    ran <- runIn [] (const (pure ())) (["registry", commandName command] <> commandComplete command "." <> [flag])
                    check (ranStatus ran == ExitSuccess) ("the exit status was not 0: " <> said ran)
                    check (ranOut ran == ranOut bare && not (null (ranOut bare))) ("the page of a complete line is not the page of an empty one: " <> said ran)
                    check (null (ranErr ran)) ("a help request wrote to standard error: " <> said ran)
                    check (null (ranFiles ran)) ("a help request left files behind: " <> said ran)

    describe "help reads no settings" $ do
        it "is printed whatever configuration file the line names: one that is not there, one that is not JSON, one that names a passphrase" $
            forM_ [("a missing file", Nothing), ("a file that is not JSON", Just "koios-url: nothing"), ("a file that names a passphrase", Just "{\"passphrase\": \"x\"}")] $ \(what, content) -> do
                ran <- runIn [] (\dir -> mapM_ (writeFile (dir </> "config.json")) content) ["registry", "fold", "--config", "config.json", "--help"]
                check (ranStatus ran == ExitSuccess && ("Usage: ckeri registry fold" `isInfixOf` ranOut ran)) ("--config naming " <> what <> " stopped the help: " <> said ran)
        it "is printed whatever the variables of the settings hold: an empty network-time directory, a configuration variable naming a missing file" $ do
            ran <- runIn [("SINGULAR_NETWORK_TIME", ""), ("SINGULAR_CONFIG", "/no-such-file.json")] (const (pure ())) ["registry", "fold", "--help"]
            check (ranStatus ran == ExitSuccess && ("Usage: ckeri registry fold" `isInfixOf` ranOut ran)) ("the variables of the settings stopped the help: " <> said ran)
        it "does not wait for a configuration file nobody writes: a named pipe is not opened" $
            withSystemTempDirectory "registry-line-pipe" $ \dir -> do
                exe <- builtCommand
                createNamedPipe (dir </> "config.json") (ownerReadMode `unionFileModes` ownerWriteMode)
                finished <-
                    timeout 30_000_000 $
                        readCreateProcessWithExitCode
                            (proc exe ["registry", "fold", "--config", "config.json", "--help"]){cwd = Just dir, env = Just [("HOME", dir)]}
                            ""
                case finished of
                    Nothing -> expectationFailure "the help waited for a configuration file nobody writes (no answer in 30 seconds)"
                    Just (status, out, _) -> check (status == ExitSuccess && ("Usage: ckeri registry fold" `isInfixOf` out)) ("the help was not printed: " <> show (status, out))

    describe "the group" $ do
        it "prints its page, with the five commands, for --help" $ do
            ran <- runIn [] (const (pure ())) ["registry", "--help"]
            check (ranStatus ran == ExitSuccess && null (ranErr ran)) ("not a help page: " <> said ran)
            check (all (\command -> commandName command `isInfixOf` ranOut ran) commands) ("the page does not name the five commands: " <> said ran)
        it "is still refused when no command and no help is asked (control)" $ do
            ran <- runIn [] (const (pure ())) ["registry"]
            check (ranStatus ran == ExitFailure 2) ("a bare registry was not refused with status 2: " <> said ran)

    describe "version" $ do
        it "prints the identity line with the package's version and ends with status 0, whatever else the line carries" $
            forM_ [["registry", "fold", "--version"], ["registry", "fold", "--version", "--state-token", token]] $ \args -> do
                ran <- runIn [] (const (pure ())) args
                check (ranStatus ran == ExitSuccess && ranOut ran == identity <> "\n" && null (ranErr ran)) (show args <> ": " <> said ran)

    describe "trace" $ do
        it "control: a refusing registry fold with no trace flag writes no trace file and prints its receipt" $ do
            ran <- runIn [] (const (pure ())) (["registry", "fold"] <> commandComplete foldCommand ".")
            check (ranStatus ran /= ExitSuccess && ("client-refusal" `isInfixOf` ranOut ran)) ("the line did not end in the refusal the examples below rely on: " <> said ran)
            check (not (any ("trace" `isInfixOf`) (ranFiles ran))) ("a trace file appeared with no trace flag: " <> said ran)
        it "--trace how --trace-to file:PATH --trace-format json appends the command's events to PATH" $ do
            ran <- runIn [] (const (pure ())) (["registry", "fold"] <> commandComplete foldCommand "." <> ["--trace", "how", "--trace-to", "file:trace.jsonl", "--trace-format", "json"])
            check (ranStatus ran /= ExitSuccess && ("client-refusal" `isInfixOf` ranOut ran)) ("the receipt changed: " <> said ran)
            check ("trace.jsonl" `elem` ranFiles ran) ("no trace file was written: " <> said ran)
        it "--trace how alone shows each command's end on standard error, and --trace off shows nothing" $ do
            loud <- runIn [] (const (pure ())) (["registry", "fold"] <> commandComplete foldCommand "." <> ["--trace", "how"])
            check ("registry fold client-refusal" `isInfixOf` ranErr loud) ("the trace did not reach standard error: " <> said loud)
            quiet <- runIn [] (const (pure ())) (["registry", "fold"] <> commandComplete foldCommand "." <> ["--trace", "off"])
            check (not ("registry fold client-refusal" `isInfixOf` ranErr quiet)) ("--trace off still traced: " <> said quiet)
        it "--trace-format json on standard error shows the events as JSON lines" $ do
            ran <- runIn [] (const (pure ())) (["registry", "fold"] <> commandComplete foldCommand "." <> ["--trace", "how", "--trace-format", "json"])
            check ("command-ended" `isInfixOf` ranErr ran) ("no JSON event on standard error: " <> said ran)

    describe "ckeri --help" $
        it "says what the program does now, not that it publishes releases" $ do
            ran <- runIn [] (const (pure ())) ["--help"]
            check (ranStatus ran == ExitSuccess) ("the exit status was not 0: " <> said ran)
            check (not ("Publish and verify" `isInfixOf` ranOut ran)) ("the summary still says the program publishes releases: " <> said ran)
            check ("Register and rotate KERI identities on Cardano" `isInfixOf` ranOut ran) ("the summary does not say what the program does: " <> said ran)
