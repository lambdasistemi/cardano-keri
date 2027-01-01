{-# LANGUAGE LambdaCase #-}
-- the last alternative of 'runsSomething' is every instruction that is no run: a constructor the program has beyond those that run something is a request
{-# OPTIONS_GHC -Wno-overlapping-patterns #-}

{- |
Module      : Cardano.KERI.CLI.RegistryHonoursSpec
Description : what the registry command line accepts, it honours: its help, its version, its notes and its phase log (#682)

Executed against the production reading ('parseInstructionsFor') and the declaration of the program ('ckeriProgram'):

* a request for help on a registry line (@--help@, @-h@, or @--version@) reads to no instruction that runs anything, on an incomplete line and on a
  complete one alike, and whatever configuration file the line names (the answer is given before any source is read);
* the version the program declares is the package's;
* the notes the commands declare name no command that does not exist;
* the phase log (@SINGULAR_LOG@) is written by the tracing a command runs with.

The built command's own streams, statuses and files are observed in "Cardano.KERI.Deployment.RegistryCommandLineBuiltSpec".
-}
module Cardano.KERI.CLI.RegistryHonoursSpec (spec) where

import Cardano.KERI.CLI (Instructions (..), parseInstructionsFor)
import Cardano.KERI.Deployment.Registry.Command.Advance (RegistryAdvanceSettings (..))
import Cardano.KERI.Deployment.Registry.Command.Attestation (AttestationBurnSettings (..), AttestationMintSettings (..), AttestationPublishSettings (..), AttestationReadSettings (..))
import Cardano.KERI.Deployment.Registry.Command.Claim (RegistryClaimSettings (..))
import Cardano.KERI.Deployment.Registry.Command.Deploy (RegistryDeploySettings (..))
import Cardano.KERI.Deployment.Registry.Command.Fold (RegistryFoldSettings (..))
import Cardano.KERI.Deployment.Registry.Command.Line (RegistryLine (..), RegistrySettings (..), Verb (..), ckeriProgram, ownFlags, readRegistryLine, readRegistryLineFrom, readRegistryLineIn, registrySettingsOf, verbGroup, verbName)
import Cardano.KERI.Deployment.Registry.Command.Overlay (RegistryOverlaySettings (..))
import Cardano.KERI.Deployment.Registry.Command.Register (RegistryRegisterSettings (..))
import Cardano.KERI.Deployment.Registry.Command.Return (RegistryReturnSettings (..))
import Cardano.KERI.Deployment.Registry.Command.RulesPackage (RegistryRulesPackageSettings (..))
import Cardano.KERI.Deployment.Registry.Command.Settle (RegistrySettleSettings (..))
import Cardano.KERI.Deployment.Registry.Write (withCommandTracing)
import Cardano.KERI.TestSupport.PipeWatch (withWatchedPipe)
import Cardano.KERI.TestSupport.RegistryFlags (acceptedFlags)
import Control.Exception (bracket, evaluate)
import Control.Monad (forM_)
import Control.Tracer (traceWith)
import Data.List (isInfixOf)
import Data.List.NonEmpty (NonEmpty)
import Data.Version (showVersion)
import OptEnvConf.Error (ParseError)
import Paths_cardano_keri (version)
import Singular.CLI.Command (renderCLIError)
import Singular.CLI.Options (Leaf (..), Node (..), Program (..))
import Singular.CLI.Sources (noSources)
import Singular.CLI.Trace (Ended (..), Event (..), How (..), Trace (..), TraceFormat (..), TraceLevel (..), TraceRequest (..), TraceSink (..), TxEvent (..), noTraceRequest)
import System.Directory (doesFileExist)
import System.Environment (lookupEnv, setEnv, unsetEnv)
import System.FilePath ((</>))
import System.IO.Temp (withSystemTempDirectory)
import Test.Hspec

policyHex :: String
policyHex = concat (replicate 28 "aa")

token :: String
token = policyHex <> "." <> concat (replicate 32 "bb")

-- | A line that is complete for the command, on a provider nobody listens on.
complete :: Verb -> [String]
complete verb = [verbGroup verb, verbName verb] <> signer <> provider <> own verb
  where
    signer = if verb `elem` [ReadAttestation, Overlay, RulesPackage] then [] else ["--signing-key", "payment.skey"]
    provider = ["--koios-url", "http://127.0.0.1:9/api/v1", "--network-magic", "42"]
    registry = ["--state-token", token, "--blueprint", "b.json"]
    own = \case
        Deploy -> ["--blueprint", "b.json", "--registration-cost", "1", "--minimum-tip", "1", "--process-time", "1", "--booking-width", "1", "--max-equivocators", "1"]
        Register -> registry <> ["--kli-export", "e.cesr"]
        Advance -> registry <> ["--aid", "Dexample", "--rotation-export", "r.cesr"]
        Lift -> registry <> ["--aid", "Dexample", "--rotation-export", "r.cesr"]
        Claim -> registry <> ["--aid", "Dexample", "--rotation-export", "r.cesr"]
        Settle -> registry <> ["--aid", "Dexample"]
        Fold -> registry
        Return -> registry <> ["--request", concat (replicate 32 "aa") <> "#0"]
        Publish -> registry <> ["--attestation-reference-out", "reference.json"]
        Mint -> registry <> ["--aid", "Dexample", "--replies", "r.cesr", "--attestation-reference", "reference.json"]
        ReadAttestation -> registry <> ["--aid", "Dexample"]
        Burn -> registry <> ["--token-name", "aabbccdd", "--attestation-reference", "reference.json"]
        Overlay -> registry <> ["--overlay-out", "overlay.ttl"]
        RulesPackage -> registry <> ["--rules", "rules", "--package-out", "package"]

-- | Whether an instruction runs a command or a read: what a request for help must not read to.
runsSomething :: Instructions -> Bool
runsSomething = \case
    Status{} -> True
    Checkpoint{} -> True
    RegistryDeploy{} -> True
    RegistryRegister{} -> True
    RegistryAdvance{} -> True
    RegistryLift{} -> True
    RegistryClaim{} -> True
    RegistrySettle{} -> True
    RegistryFold{} -> True
    RegistryReturn{} -> True
    AttestationPublish{} -> True
    AttestationMint{} -> True
    AttestationRead{} -> True
    AttestationBurn{} -> True
    RegistryOverlay{} -> True
    RegistryRulesPackage{} -> True
    _ -> False

-- | What the line reads to, for a failure to say.
describeRead :: Either (NonEmpty ParseError) Instructions -> String
describeRead = \case
    Left _ -> "a refusal"
    Right instruction
        | runsSomething instruction -> "an instruction that runs a command"
        | otherwise -> "a request that runs nothing"

-- | The lines of the page that describe the @--trace@ setting: from its option line to the next blank line.
traceDefault :: String -> String
traceDefault page = unlines (takeWhile (not . null) (drop 1 (dropWhile (not . ("option: --trace LEVEL" `isInfixOf`)) (lines page))))

-- | The trace request a command's settings carry.
traceOf :: RegistrySettings -> TraceRequest
traceOf = \case
    DeploySettingsOf s -> rdTrace s
    RegisterSettingsOf s -> rgTrace s
    AdvanceSettingsOf s -> raTrace s
    LiftSettingsOf s -> raTrace s
    ClaimSettingsOf s -> raTrace (rcRotation s)
    SettleSettingsOf s -> rsTrace s
    FoldSettingsOf s -> rfTrace s
    ReturnSettingsOf s -> rnTrace s
    PublishSettingsOf s -> apTrace s
    MintSettingsOf s -> amTrace s
    ReadSettingsOf s -> arTrace s
    BurnSettingsOf s -> abTrace s
    OverlaySettingsOf s -> roTrace s
    RulesPackageSettingsOf s -> rpTrace s

-- | Read a line to its instruction, the reading of every source it names done before the answer is given: a file is read when what it holds is asked for.
parseForced :: [String] -> IO (Either (NonEmpty ParseError) Instructions)
parseForced args = do
    result <- parseInstructionsFor args
    _ <- evaluate (length (describeRead result))
    pure result

-- | The notes every declared command carries, in one text.
declaredNotes :: [String]
declaredNotes = concatMap nodeNotes (programNodes ckeriProgram)
  where
    nodeNotes = \case
        Runs leaf -> leafNotes leaf
        Group _ _ _ kids -> concatMap nodeNotes kids

-- | Run an action with a variable set (or unset), and put it back as it was.
withVariable :: String -> Maybe String -> IO a -> IO a
withVariable name value action = bracket (lookupEnv name) restore (\_ -> set value >> action)
  where
    set = maybe (unsetEnv name) (setEnv name)
    restore = set

spec :: Spec
spec = describe "#682 the registry command line honours what it accepts" $ do
    describe "a request for help reads to nothing that runs" $
        forM_ [minBound .. maxBound :: Verb] $ \verb -> forM_ ["--help", "-h", "--version"] $ \flag -> describe (verbGroup verb <> " " <> verbName verb <> " " <> flag) $ do
            it "on a line that names nothing" $ do
                result <- parseInstructionsFor [verbGroup verb, verbName verb, flag]
                (describeRead result, either (const False) (not . runsSomething) result) `shouldBe` ("a request that runs nothing", True)
            it "on a complete line, which is not run" $ do
                result <- parseInstructionsFor (complete verb <> [flag])
                (describeRead result, either (const False) (not . runsSomething) result) `shouldBe` ("a request that runs nothing", True)
            it "whatever configuration file the line names, which is not read" $
                withSystemTempDirectory "registry-honours" $ \directory -> do
                    let missing = directory </> "missing.json"
                        notJson = directory </> "not-json.json"
                    writeFile notJson "koios-url: nothing"
                    forM_ [missing, notJson] $ \file -> do
                        result <- parseInstructionsFor (complete verb <> ["--config", file, flag])
                        (file, describeRead result) `shouldBe` (file, "a request that runs nothing")
    describe "a request for help opens no configuration file" $ do
        forM_ ["--help", "-h", "--version"] $ \flag ->
            it (flag <> ": the named pipe the line names as its configuration is not read") $
                withSystemTempDirectory "registry-honours-pipe" $ \directory -> do
                    let pipe = directory </> "config.json"
                    (result, opened) <- withWatchedPipe pipe (parseForced (complete Fold <> ["--config", pipe, flag]))
                    (describeRead result, opened) `shouldBe` ("a request that runs nothing", False)
        it "control: a line that is run reads the configuration file, and the named pipe shows it" $
            withSystemTempDirectory "registry-honours-pipe" $ \directory -> do
                let pipe = directory </> "config.json"
                (_, opened) <- withWatchedPipe pipe (parseForced (complete Fold <> ["--config", pipe]))
                opened `shouldBe` True
    describe "the trace the line asks for reaches the settings of the command" $
        forM_ [minBound .. maxBound :: Verb] $ \verb ->
            it (verbGroup verb <> " " <> verbName verb <> ": the request of --trace, --trace-to and --trace-format, and none when the line asks for none") $ do
                let asked = TraceRequest (Just TraceHow) [ToFile "events.jsonl"] (Just JsonFormat)
                    traceOfLine args = traceOf <$> (readRegistryLine args >>= registrySettingsOf)
                traceOfLine (complete verb <> ["--trace", "how", "--trace-to", "file:events.jsonl", "--trace-format", "json"]) `shouldBe` Right asked
                traceOfLine (complete verb) `shouldBe` Right noTraceRequest
    describe "the help of a command lists every flag its reader accepts" $
        forM_ [minBound .. maxBound :: Verb] $ \verb -> do
            it (verbGroup verb <> " " <> verbName verb <> ": each flag the reader takes for it, found by asking the reader, is on its page") $ do
                result <- parseInstructionsFor [verbGroup verb, verbName verb, "--help"]
                page <- case result of
                    Right (RegistryHelp text) -> pure text
                    _ -> expectationFailure "the line did not read to a page" >> pure ""
                filter (not . (`isInfixOf` page)) (acceptedFlags verb) `shouldBe` []
            it (verbGroup verb <> " " <> verbName verb <> ": the page states what a terminal says when the line names no level (a line for each transaction sent, one before a batch from a vault, not a trace)") $ do
                result <- parseInstructionsFor [verbGroup verb, verbName verb, "--help"]
                page <- case result of
                    Right (RegistryHelp text) -> pure text
                    _ -> expectationFailure "the line did not read to a page" >> pure ""
                unwords (words (traceDefault page)) `shouldSatisfy` ("on a terminal, one line for each transaction sent" `isInfixOf`)
                unwords (words (traceDefault page)) `shouldSatisfy` ("from a vault, one line before they are sent" `isInfixOf`)
            it (verbGroup verb <> " " <> verbName verb <> ": the reader's list is the command's (control: its own flags, not the other commands')") $ do
                let accepted = acceptedFlags verb
                    othersOnly = concatMap (filter (`notElem` ownFlags verb) . ownFlags) [other | other <- [minBound .. maxBound], other /= verb]
                accepted `shouldSatisfy` ("--koios-url" `elem`)
                filter (`notElem` accepted) (ownFlags verb) `shouldBe` []
                filter (`elem` accepted) othersOnly `shouldBe` []
    describe "the trace settings a registry line may carry come from the variables and the file as Singular's own commands read them" $ do
        it "SINGULAR_TRACE names the level, and a value that is no level is refused as the flag is" $ do
            fmap lineTrace (readRegistryLineFrom (noSources [("SINGULAR_TRACE", "how")]) (complete Fold)) `shouldBe` Right (TraceRequest (Just TraceHow) [] Nothing)
            either (isInfixOf "--trace is off, what or how" . renderCLIError) (const False) (readRegistryLineFrom (noSources [("SINGULAR_TRACE", "bogus")]) (complete Fold)) `shouldBe` True
        it "the key trace of the configuration file names the level" $
            withSystemTempDirectory "registry-honours-config" $ \directory -> do
                let file = directory </> "config.json"
                writeFile file "{\"trace\": \"what\"}"
                result <- readRegistryLineIn [] (complete Fold <> ["--config", file])
                fmap lineTrace result `shouldBe` Right (TraceRequest (Just TraceWhat) [] Nothing)
    describe "the group" $ do
        it "reads --help to nothing that runs" $ do
            result <- parseInstructionsFor ["registry", "--help"]
            describeRead result `shouldBe` "a request that runs nothing"
        it "is still refused when it names no command and asks for nothing (control)" $ do
            result <- parseInstructionsFor ["registry"]
            describeRead result `shouldBe` "a refusal"
    describe "the program declares" $ do
        it "the version of the package" $
            showVersion (programVersion ckeriProgram) `shouldBe` showVersion version
        it "notes that name no command that does not exist" $ do
            declaredNotes `shouldSatisfy` any ("CKERI_BLUEPRINT" `isInfixOf`)
            filter ("verify" `isInfixOf`) declaredNotes `shouldBe` []
    describe "the phase log SINGULAR_LOG names" $ do
        let build = Trace [] (How (Tx (TxBuilt "register" 1.5 Done)))
            runWith path = withVariable "SINGULAR_LOG" path (withCommandTracing noTraceRequest (`traceWith` build))
        it "receives the transaction mechanics the command traces, one line for each" $
            withSystemTempDirectory "registry-honours-log" $ \directory -> do
                let logFile = directory </> "phase.log"
                runWith (Just logFile)
                written <- doesFileExist logFile
                written `shouldBe` True
                contents <- readFile logFile
                length (lines contents) `shouldBe` 1
                contents `shouldSatisfy` ("build" `isInfixOf`)
        it "is not created when the variable is unset or empty (control)" $
            withSystemTempDirectory "registry-honours-log" $ \directory -> do
                let logFile = directory </> "phase.log"
                forM_ [Nothing, Just ""] $ \value -> do
                    runWith value
                    doesFileExist logFile `shouldReturn` False
