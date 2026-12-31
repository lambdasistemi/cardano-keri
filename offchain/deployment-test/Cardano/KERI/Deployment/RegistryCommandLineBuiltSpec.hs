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
* The overview and every help page open with the first row of @ckeri --version@, whatever commit the person's environment names.
-}
module Cardano.KERI.Deployment.RegistryCommandLineBuiltSpec (spec) where

import Cardano.KERI.Deployment.Registry.Command.Line (Verb (..), traceDefaultStated)
import Cardano.KERI.TestSupport.PipeWatch (withWatchedPipe)
import Cardano.KERI.TestSupport.RegistryFlags (acceptedFlags)
import Control.Monad (forM_)
import Data.Aeson (Value (..), decodeStrict)
import Data.Aeson.Key qualified as Key
import Data.Aeson.KeyMap qualified as KeyMap
import Data.ByteString.Char8 qualified as B8
import Data.List (isInfixOf, isPrefixOf)
import Data.Text qualified as T
import Data.Version (showVersion)
import Paths_cardano_keri (version)
import System.Directory (doesDirectoryExist, listDirectory)
import System.Environment (lookupEnv)
import System.Exit (ExitCode (..))
import System.FilePath ((</>))
import System.IO.Temp (withSystemTempDirectory)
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
signerIn dir = ["--signing-key", dir </> "payment.skey"]

commands :: [Command]
commands =
    [ Command "deploy" (\d -> signerIn d <> provider <> ["--blueprint", "b.json", "--registration-cost", "1", "--minimum-tip", "1", "--process-time", "1", "--booking-width", "1", "--max-equivocators", "1"])
    , Command "register" (\d -> signerIn d <> provider <> ["--state-token", token, "--blueprint", "b.json", "--kli-export", "e.cesr"])
    , Command "advance" (\d -> signerIn d <> provider <> ["--state-token", token, "--blueprint", "b.json", "--aid", "Dexample", "--rotation-export", "r.cesr"])
    , Command "lift" (\d -> signerIn d <> provider <> ["--state-token", token, "--blueprint", "b.json", "--aid", "Dexample", "--rotation-export", "r.cesr"])
    , foldCommand
    , Command "return" (\d -> signerIn d <> provider <> ["--state-token", token, "--blueprint", "b.json", "--request", concat (replicate 32 "aa") <> "#0"])
    ]

-- | The command the trace examples run: its line ends in a refusal by name before any read, because a missing blueprint is refused first.
foldCommand :: Command
foldCommand = Command "fold" (\d -> signerIn d <> provider <> ["--state-token", token, "--blueprint", "b.json"])

-- | The lines of a page that describe the @--trace@ setting: from its option line to the next blank line.
traceDefault :: String -> String
traceDefault page = unlines (takeWhile (not . null) (drop 1 (dropWhile (not . ("option: --trace LEVEL" `isInfixOf`)) (lines page))))

-- | The verb a command of the examples names.
verbOf :: Command -> Verb
verbOf command = case commandName command of
    "deploy" -> Deploy
    "register" -> Register
    "advance" -> Advance
    "lift" -> Lift
    "fold" -> Fold
    _ -> Return

-- | What a run of the built command left.
data Ran = Ran
    { ranStatus :: ExitCode
    , ranOut :: String
    , ranErr :: String
    , ranFiles :: [(FilePath, String)]
    -- ^ every file the folder holds afterwards, relative to it, with its contents, the key file excluded
    }

said :: Ran -> String
said r = "exit " <> show (ranStatus r) <> "; standard output: " <> show (ranOut r) <> "; standard error: " <> show (ranErr r) <> "; files: " <> show (map fst (ranFiles r))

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
    contents <- mapM (\file -> (,) file . B8.unpack <$> B8.readFile (dir </> file)) (filter (/= "payment.skey") files)
    pure (Ran status out err contents)

-- | Run the built command in a given folder with nothing but HOME, at most thirty seconds.
inFolder :: FilePath -> [String] -> IO (Maybe (ExitCode, String, String))
inFolder dir args = do
    exe <- builtCommand
    writeFile (dir </> "payment.skey") keyFile
    timeout 30_000_000 (readCreateProcessWithExitCode (proc exe args){cwd = Just dir, env = Just [("HOME", dir)]} "")

filesUnder :: FilePath -> FilePath -> IO [FilePath]
filesUnder root relative = do
    names <- listDirectory (root </> relative)
    concat <$> mapM (\name -> let path = relative </> name in doesDirectoryExist (root </> path) >>= \case True -> filesUnder root path; False -> pure [path]) names

check :: Bool -> String -> Expectation
check ok message = if ok then pure () else expectationFailure message

-- | The first row of @ckeri --version@, as the built command prints it: the identity line every help page opens with. It names the package's version.
versionLine :: IO String
versionLine = do
    ran <- runIn [] (const (pure ())) ["--version"]
    case lines (ranOut ran) of
        row : _ | ("ckeri " <> showVersion version <> " (commit ") `isPrefixOf` row -> pure row
        _ -> fail ("ckeri --version does not open with the program and the package's version: " <> said ran)

-- | The event a line of a JSON trace names, and the outcome it carries, if any.
eventOf :: String -> (Maybe String, Maybe String)
eventOf line = case decodeStrict (B8.pack line) of
    Just (Object o) -> (textOf "event" o, textOf "outcome" o)
    _ -> (Nothing, Nothing)
  where
    textOf key o = case KeyMap.lookup (Key.fromString key) o of
        Just (String t) -> Just (show' t)
        _ -> Nothing
    show' = T.unpack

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
                    expected <- versionLine
                    check (expected `isPrefixOf` ranOut ran) ("the page does not open with the identity line " <> show expected <> ": " <> said ran)
                    check (null (ranErr ran)) ("a help request wrote to standard error: " <> said ran)

                it ("prints the same page for " <> flag <> " on a complete line, and runs nothing: no receipt, no file, no provider") $ do
                    bare <- runIn [] (const (pure ())) ["registry", commandName command, flag]
                    ran <- runIn [] (const (pure ())) (["registry", commandName command] <> commandComplete command "." <> [flag])
                    check (ranStatus ran == ExitSuccess) ("the exit status was not 0: " <> said ran)
                    check (ranOut ran == ranOut bare && not (null (ranOut bare))) ("the page of a complete line is not the page of an empty one: " <> said ran)
                    check (null (ranErr ran)) ("a help request wrote to standard error: " <> said ran)
                    check (null (ranFiles ran)) ("a help request left files behind: " <> said ran)

    describe "the page of a command lists every flag its reader accepts" $
        forM_ commands $ \command -> do
            it ("ckeri registry " <> commandName command <> ": the page the built command prints states what a terminal says when the line names no trace level") $ do
                ran <- runIn [] (const (pure ())) ["registry", commandName command, "--help"]
                -- the page wraps the sentence; the words are compared, not the lines
                unwords (words (traceDefault (ranOut ran))) `shouldSatisfy` (("default: " <> traceDefaultStated) `isInfixOf`)
            it ("ckeri registry " <> commandName command <> ": each flag the reader takes for it, found by asking the reader, is on the page the built command prints") $ do
                ran <- runIn [] (const (pure ())) ["registry", commandName command, "--help"]
                filter (not . (`isInfixOf` ranOut ran)) (acceptedFlags (verbOf command)) `shouldBe` []
    describe "help reads no settings" $ do
        it "is printed whatever configuration file the line names: one that is not there, one that is not JSON, one that names a passphrase" $
            forM_ [("a missing file", Nothing), ("a file that is not JSON", Just "koios-url: nothing"), ("a file that names a passphrase", Just "{\"passphrase\": \"x\"}")] $ \(what, content) -> do
                ran <- runIn [] (\dir -> mapM_ (writeFile (dir </> "config.json")) content) ["registry", "fold", "--config", "config.json", "--help"]
                check (ranStatus ran == ExitSuccess && ("Usage: ckeri registry fold" `isInfixOf` ranOut ran)) ("--config naming " <> what <> " stopped the help: " <> said ran)
        it "is printed whatever the variables of the settings hold: an empty network-time directory, a configuration variable naming a missing file" $ do
            ran <- runIn [("SINGULAR_NETWORK_TIME", ""), ("SINGULAR_CONFIG", "/no-such-file.json")] (const (pure ())) ["registry", "fold", "--help"]
            check (ranStatus ran == ExitSuccess && ("Usage: ckeri registry fold" `isInfixOf` ranOut ran)) ("the variables of the settings stopped the help: " <> said ran)
        it "never opens a configuration file: the named pipe in its place is not read, and the help is printed without waiting for it" $
            withSystemTempDirectory "registry-line-pipe" $ \dir -> do
                (finished, opened) <- withWatchedPipe (dir </> "config.json") (inFolder dir ["registry", "fold", "--config", "config.json", "--help"])
                check (not opened) "the help opened the configuration file for reading"
                case finished of
                    Nothing -> expectationFailure "the help waited for a configuration file (no answer in 30 seconds)"
                    Just (status, out, _) -> check (status == ExitSuccess && ("Usage: ckeri registry fold" `isInfixOf` out)) ("the help was not printed: " <> show (status, out))
        it "control: a line that is run reads the configuration file, and the named pipe shows it" $
            withSystemTempDirectory "registry-line-pipe" $ \dir -> do
                (_, opened) <- withWatchedPipe (dir </> "config.json") (inFolder dir (["registry", "fold", "--config", "config.json"] <> commandComplete foldCommand "."))
                check opened "the pipe was not opened for reading by a run line, so it cannot show that a help request did not open it"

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
                expected <- versionLine
                ran <- runIn [] (const (pure ())) args
                -- the identity line of ckeri, then the row that names the wallet library the program embeds, with its release and the commit it was built from
                let rows = lines (ranOut ran)
                check (ranStatus ran == ExitSuccess && null (ranErr ran)) (show args <> ": " <> said ran)
                check (take 1 rows == [expected] && length rows == 2 && any ("cardano-wallet-tools " `isPrefixOf`) (drop 1 rows) && any ("-commit-" `isInfixOf`) (drop 1 rows)) (show args <> ": the identity line and the wallet row were not printed: " <> said ran)

    describe "trace" $ do
        it "control: a refusing registry fold with no trace flag writes no trace file and prints its receipt" $ do
            ran <- runIn [] (const (pure ())) (["registry", "fold"] <> commandComplete foldCommand ".")
            check (ranStatus ran /= ExitSuccess && ("client-refusal" `isInfixOf` ranOut ran)) ("the line did not end in the refusal the examples below rely on: " <> said ran)
            check (null (ranFiles ran)) ("a trace file appeared with no trace flag: " <> said ran)
        it "--trace how --trace-to file:PATH --trace-format json appends the command's events to PATH" $ do
            ran <- runIn [] (const (pure ())) (["registry", "fold"] <> commandComplete foldCommand "." <> ["--trace", "how", "--trace-to", "file:trace.jsonl", "--trace-format", "json"])
            check (ranStatus ran /= ExitSuccess && ("client-refusal" `isInfixOf` ranOut ran)) ("the receipt changed: " <> said ran)
            case lookup "trace.jsonl" (ranFiles ran) of
                Nothing -> expectationFailure ("no trace file was written: " <> said ran)
                Just contents -> do
                    let events = map eventOf (lines contents)
                    check (map fst events == [Just "command-started", Just "refused", Just "command-ended"]) ("the trace file does not hold the events of the command: " <> show contents)
                    check (map snd (drop 2 events) == [Just "client-refusal"]) ("the end of the command does not say its outcome: " <> show contents)
        it "--trace how alone shows each command's end on standard error, and --trace off shows nothing" $ do
            loud <- runIn [] (const (pure ())) (["registry", "fold"] <> commandComplete foldCommand "." <> ["--trace", "how"])
            check ("registry fold client-refusal" `isInfixOf` ranErr loud) ("the trace did not reach standard error: " <> said loud)
            quiet <- runIn [] (const (pure ())) (["registry", "fold"] <> commandComplete foldCommand "." <> ["--trace", "off"])
            check (not ("registry fold client-refusal" `isInfixOf` ranErr quiet)) ("--trace off still traced: " <> said quiet)
        it "SINGULAR_TRACE gives the level as --trace does, and the trace goes to standard error" $ do
            ran <- runIn [("SINGULAR_TRACE", "how")] (const (pure ())) (["registry", "fold"] <> commandComplete foldCommand ".")
            check ("registry fold client-refusal" `isInfixOf` ranErr ran) ("the variable was not read as the flag: " <> said ran)
        it "--trace-format json on standard error shows the events as JSON lines" $ do
            ran <- runIn [] (const (pure ())) (["registry", "fold"] <> commandComplete foldCommand "." <> ["--trace", "how", "--trace-format", "json"])
            check ("command-ended" `isInfixOf` ranErr ran) ("no JSON event on standard error: " <> said ran)

    describe "#922 every help page opens with the line ckeri --version prints first" $ do
        forM_ [[], ["--help"], ["-h"], ["status", "--help"], ["checkpoint", "-h"]] $ \args ->
            it (unwords ("ckeri" : args) <> " opens with it") $ do
                expected <- versionLine
                ran <- runIn [] (const (pure ())) args
                check (take 1 (lines (ranOut ran <> ranErr ran)) == [expected]) ("the page does not open with " <> show expected <> ": " <> said ran)
        it "a commit variable in the person's environment does not change the line of a registry or attestation page" $ do
            expected <- versionLine
            forM_ [["registry", "--help"], ["registry", "fold", "--help"], ["attestation", "mint", "-h"], ["registry", "fold", "--version"]] $ \args -> do
                ran <- runIn [("SINGULAR_RELEASE_COMMIT", replicate 40 'c')] (const (pure ())) args
                check (take 1 (lines (ranOut ran)) == [expected]) (show args <> " does not open with " <> show expected <> ": " <> said ran)
        it "a setting whose value reads as a help request still gives a page that opens with it" $ do
            expected <- versionLine
            ran <- runIn [("CKERI_BLUEPRINT", "-h")] (const (pure ())) ["status", "--state-token", replicate 56 'a' <> "." <> replicate 8 'b']
            check (ranStatus ran == ExitSuccess && take 1 (lines (ranOut ran)) == [expected]) ("the page does not open with " <> show expected <> ": " <> said ran)
        it "a help request refused for a removed variable prints the refusal and no heading" $ do
            expected <- versionLine
            ran <- runIn [("CKERI_KOIOS_URL", "probe")] (const (pure ())) ["status", "--help"]
            check (ranStatus ran /= ExitSuccess && "CKERI_KOIOS_URL was removed" `isInfixOf` ranErr ran) ("the removed variable was not refused by name: " <> said ran)
            check (expected `notElem` lines (ranOut ran <> ranErr ran)) ("a heading was printed with no page under it: " <> said ran)

    describe "ckeri --help" $
        it "says what the program does now, not that it publishes releases" $ do
            ran <- runIn [] (const (pure ())) ["--help"]
            check (ranStatus ran == ExitSuccess) ("the exit status was not 0: " <> said ran)
            check (not ("Publish and verify" `isInfixOf` ranOut ran)) ("the summary still says the program publishes releases: " <> said ran)
            check ("Register and rotate KERI identities on Cardano" `isInfixOf` ranOut ran) ("the summary does not say what the program does: " <> said ran)
