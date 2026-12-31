{-# LANGUAGE LambdaCase #-}
{-# LANGUAGE NumericUnderscores #-}
{-# LANGUAGE OverloadedStrings #-}

{- |
Module      : Cardano.KERI.Deployment.RegistryCommandSpec
Description : @ckeri registry deploy@ over a chain that keeps its outputs

The command is run whole, over the chain of "Cardano.KERI.Deployment.RegistryDeploySpec",
in a directory of its own: what it prints, what it writes, what it leaves
alone. Every term it deploys with is one of its settings, and a failed
deployment is told in words that name what landed and what did not.
-}
module Cardano.KERI.Deployment.RegistryCommandSpec (spec, settingsIn, settingsFromLine) where

import Cardano.Crypto.Hash (hashFromBytes)
import Cardano.KERI.AID.Application (ApplicationParameters (..), OutputReference (..))
import Cardano.KERI.CLI (Instructions (..), declaredSwitches, parseInstructionsFor)
import Cardano.KERI.ChainQuery.ReleaseIdentity (decodeReleaseIdentity)
import Cardano.KERI.Deployment.Registry (AttestedRegistry (..), RegistryScripts (..), RegistryTerms (..), deriveAttestedRegistryScripts)
import Cardano.KERI.Deployment.Registry.Attestation (deployedFreshnessPolicy)
import Cardano.KERI.Deployment.Registry.Chain (RegistryRuntime (..))
import Cardano.KERI.Deployment.Registry.Command.Common qualified as Common
import Cardano.KERI.Deployment.Registry.Command.Deploy
import Cardano.KERI.Deployment.Registry.Command.Line (RegistrySettings (..), readRegistryLine, registrySettingsOf)
import Cardano.KERI.Deployment.Registry.Command.Use (RegistryUseSettings (..), runRegistryUse)
import Cardano.KERI.Deployment.Registry.Deploy
import Cardano.KERI.Deployment.Registry.Files (FilesError (..), decodeReferenceRecord, readDeploymentFiles)
import Cardano.KERI.Deployment.Registry.Transaction.Attestation (AttestationContext (..), deriveFreshnessPolicy)
import Cardano.KERI.Deployment.Registry.Write (DeployRun (..), DeployWriter, finishCommand)
import Cardano.KERI.Deployment.RegistryDeploySpec (
    Chain (..),
    Faults (..),
    chainRuntime,
    expectedSeedIn,
    lifecycleAccount,
    loadTestBlueprint,
    newChain,
    noFaults,
    registrationsOf,
    testTerms,
    walletAddress,
    walletOutputs,
 )
import Cardano.KERI.Deployment.RegistryTestSupport (namesNothingOfTheProgram, receiptField, receiptList, scriptedDeployWriter, settleByScript, testKeyFile, testProvider)
import Cardano.KERI.Deployment.RegistryVaultSpec (descriptorHolding, keyA, rightPassphrase, sealed, vaultFileIn)
import Cardano.KERI.Deployment.ReleaseTerms (releaseDeposit, releaseFreezeBond, releaseMinimumAda, releasePremium, releaseTerminationCarrier)
import Cardano.KERI.Deployment.Script (CheckpointTerms (..), artifactScriptHash, loadBlueprint, scriptHashBytes)
import Cardano.KERI.Deployment.TransactionRuntime (renderTransactionId, transactionId)
import Cardano.KERI.TestSupport.Capture (capturing)
import Cardano.Ledger.Api.Tx.Out (addrTxOutL, coinTxOutL, referenceScriptTxOutL)
import Cardano.Ledger.BaseTypes (StrictMaybe (SNothing), TxIx (..))
import Cardano.Ledger.Hashes (unsafeMakeSafeHash)
import Cardano.Ledger.TxIn (TxId (..), TxIn (..))
import Control.Concurrent (threadDelay)
import Control.Concurrent.Async (concurrently, mapConcurrently)
import Control.Exception (IOException, bracket_, finally, throwIO, try)
import Control.Monad (forM, forM_, unless, void, when)
import Data.Aeson (Value (..), decode, eitherDecodeStrict, encode, object, toJSON, (.=))
import Data.Aeson.Key qualified as Key
import Data.Aeson.KeyMap qualified as KeyMap
import Data.ByteString qualified as BS
import Data.ByteString.Char8 qualified as B8
import Data.ByteString.Lazy qualified as BL
import Data.Either (rights)
import Data.IORef (IORef, modifyIORef', newIORef, readIORef, writeIORef)
import Data.List (isInfixOf, nub, sort, sortOn)
import Data.Map.Strict qualified as Map
import Data.Maybe (fromJust, fromMaybe, listToMaybe)
import Data.Set qualified as Set
import Data.Text qualified as T
import Data.Text.Encoding (encodeUtf8)
import Lens.Micro ((^.))
import Singular.CLI.Failure (CommandFailure (..), failWithFields)
import Singular.CLI.FlagGroup (Signer (..))
import Singular.CLI.Receipt (OutcomeClass (..), exitCodeOf)
import Singular.CLI.Trace (noTraceRequest)
import Singular.Registry.Address (renderRegistryAddress)
import Singular.Registry.LedgerProvider (Asset)
import Singular.Registry.ProviderSettings (ProviderSettings (..))
import Singular.Registry.StateToken (parseStateToken, renderStateToken)
import Singular.Registry.WaitTypes (WaitFailure (..), WaitStage (..))
import Singular.Registry.Wallet (bech32Address)
import System.Directory (Permissions (writable), createDirectory, createDirectoryIfMissing, doesDirectoryExist, doesFileExist, getPermissions, listDirectory, makeAbsolute, pathIsSymbolicLink, removeFile, setPermissions, withCurrentDirectory)
import System.Environment (getEnv, lookupEnv, setEnv, unsetEnv, withArgs)
import System.Exit (ExitCode (..))
import System.FilePath (takeDirectory, (</>))
import System.IO (hClose, hFlush, hPutStrLn, stderr, stdout)
import System.IO.Temp (withSystemTempDirectory)
import System.Posix.Files (createSymbolicLink, fileMode, getFileStatus, intersectFileModes, setFileMode)
import System.Posix.IO (OpenFileFlags (..), OpenMode (ReadOnly), closeFd, defaultFileFlags, dup, dupTo, fdToHandle, openFd, stdError)
import System.Posix.Terminal (getSlaveTerminalName, openPseudoTerminal)
import System.Posix.Types (Fd, FileMode)
import System.Posix.User (getEffectiveUserID)
import System.Process (CreateProcess (..), createProcess, getProcessExitCode, proc, readCreateProcessWithExitCode, shell)
import Test.Hspec (Spec, describe, it, pendingWith, shouldBe, shouldContain, shouldNotContain, shouldReturn, shouldSatisfy)

settingsIn :: FilePath -> FilePath -> RegistryDeploySettings
settingsIn blueprint directory =
    RegistryDeploySettings
        { rdProvider = testProvider 42
        , rdBlueprint = blueprint
        , rdSigner = SignerKeyFile testKeyFile
        , rdConfirmTimeout = Nothing
        , rdTrace = noTraceRequest
        , rdReferenceLovelace = Nothing
        , rdReleaseIdentityOut = Just (directory </> "release-identity.json")
        , rdReferenceRecordOut = Just (directory </> "reference-outputs.json")
        , rdRegistrationCost = 1_000_000
        , rdMinimumTip = 500_000
        , rdProcessTime = 90_000
        , rdBookingWidth = 5_000
        , rdMaxEquivocators = 1
        , rdSettingsFile = directory </> "singular.json"
        }

spec :: Spec
spec = describe "#351 ckeri registry deploy" $ do
    describe "the terms" $ do
        it "give the freshness policy the identities page publishes: the policy of the registry the command creates, protected, whatever the number and the seed, and not the unprotected one" $ do
            blueprint <- getEnv "KERI_ATTESTED_BLUEPRINT" >>= loadBlueprint >>= either fail pure
            let hashOf = scriptHashBytes . artifactScriptHash
                created terms seed = do
                    registry <- either fail pure (deriveAttestedRegistryScripts terms seed blueprint)
                    let scripts = attestedScripts registry
                    policy <- either fail pure (deriveFreshnessPolicy blueprint (AttestationContext (scriptsStateHash scripts) (hashOf (scriptsApplication scripts))))
                    pure (hashOf policy)
                seedOf n = OutputReference (BS.replicate 32 n) (fromIntegral n)
            published <- either fail (pure . hashOf) (deployedFreshnessPolicy (registryTermsOf (settingsIn "b" "d")) blueprint)
            forM_ [(1, 2), (4, 3), (9, 4)] $ \(equivocators, seed) -> do
                made <- created (registryTermsOf (settingsIn "b" "d"){rdMaxEquivocators = equivocators}) (seedOf seed)
                (equivocators, made == published) `shouldBe` (equivocators, True)
            unprotected <- created (registryTermsOf (settingsIn "b" "d")){registryMaxEquivocators = Nothing} (seedOf 5)
            unprotected == published `shouldBe` False
        it "are the settings, each its own, except the release's amounts and minimum ADA, which are the release's whatever the settings say" $ do
            let distinct =
                    (settingsIn "b" "d")
                        { rdRegistrationCost = 11
                        , rdMinimumTip = 12
                        , rdProcessTime = 13
                        , rdBookingWidth = 14
                        , rdMaxEquivocators = 1
                        }
                terms = registryTermsOf distinct
            registrationCost (registryParameters terms) `shouldBe` 11
            minimumTip (registryParameters terms) `shouldBe` 12
            processTime (registryParameters terms) `shouldBe` 13
            bookingWidth (registryParameters terms) `shouldBe` 14
            termsDeposit (registryCheckpointTerms terms) `shouldBe` releaseDeposit
            termsFreezeBond (registryCheckpointTerms terms) `shouldBe` releaseFreezeBond
            termsPremium (registryCheckpointTerms terms) `shouldBe` releasePremium
            registryMinimumAda terms `shouldBe` releaseMinimumAda
            registryTerminationCarrier terms `shouldBe` releaseTerminationCarrier
            -- the settings leave the rest as the fixture has it; the deposit is the release's, whatever the fixture says
            registryTermsOf (settingsIn "b" "d")
                `shouldBe` testTerms{registryCheckpointTerms = (registryCheckpointTerms testTerms){termsDeposit = releaseDeposit}, registryMaxEquivocators = Just 1}

    describe "a deployment that completes" $ do
        it "reports each transaction in the order it landed, and leaves exactly the two files, which agree" $ do
            blueprintPath <- getEnv "KERI_ATTESTED_BLUEPRINT"
            withSystemTempDirectory "registry-command" $ \scratch -> do
                let directory = scratch </> "out"
                    workDirectory = scratch </> "cwd"
                    decoys = [workDirectory </> "deploy" </> "preprod" </> name | name <- ["m1-manifest.json", "board-manifest.json"]]
                    settings = settingsIn blueprintPath directory
                createDirectory directory
                -- where the first deployment keeps its manifests and its store: here they cannot be read
                createDirectoryIfMissing True workDirectory
                mapM_ (createDirectoryIfMissing True) decoys
                before <- treeOf workDirectory
                chainRef <- newIORef (newChain walletOutputs)
                let script _ use = use (chainRuntime noFaults chainRef, walletAddress)
                ((ran, out), err) <-
                    capturing stderr $
                        capturing stdout $
                            try @ExitCode $
                                withCurrentDirectory workDirectory $
                                    runRegistryDeployWith (scriptedDeployWriter script) settings
                ran `shouldBe` Left ExitSuccess
                chain <- readIORef chainRef
                let landedIds = reverse (map (T.unpack . renderTransactionId . transactionId) (chainAccepted chain))
                -- each landed id is reported, with its step, in the order it landed
                receiptList "steps" out `shouldBe` Just (map renderStep currentSteps)
                receiptList "transactions" out `shouldBe` Just landedIds
                out `shouldSatisfy` (not . ("credential" `isInfixOf`))
                err `shouldSatisfy` ("not for mainnet" `isInfixOf`)
                -- nothing but the two files and the settings file appears, and nothing it could have read was touched: no store, no manifest
                filesWritten <- sort <$> listDirectory directory
                filesWritten `shouldBe` ["reference-outputs.json", "release-identity.json", "singular.json"]
                treeOf workDirectory >>= (`shouldBe` before)
                identityBytes <- BS.readFile (directory </> "release-identity.json")
                recordBytes <- BS.readFile (directory </> "reference-outputs.json")
                either (fail . show) (const (pure ())) (decodeReleaseIdentity identityBytes)
                either (fail . show) (const (pure ())) (decodeReferenceRecord recordBytes)
                readDeploymentFiles (directory </> "release-identity.json") (directory </> "reference-outputs.json")
                    >>= either (fail . show) (const (pure ()))

    describe "#916 the deployment writes its files only when asked" $ do
        it "writes neither file when neither option is given, only the settings file, and a second deployment in the same folder is not refused for them" $ do
            blueprintPath <- getEnv "KERI_ATTESTED_BLUEPRINT"
            settings <- settingsFromLine blueprintPath []
            withSystemTempDirectory "registry-command" $ \work -> do
                first <- deployIn work settings
                second <- deployIn work settings
                map fst [first, second] `shouldBe` [Left ExitSuccess, Left ExitSuccess]
                listDirectory work `shouldReturn` ["singular.json"]
        it "is not refused for files an earlier deployment left in the folder, and leaves them as they were" $ do
            blueprintPath <- getEnv "KERI_ATTESTED_BLUEPRINT"
            settings <- settingsFromLine blueprintPath []
            withSystemTempDirectory "registry-command" $ \work -> do
                let names = ["release-identity.json", "reference-outputs.json"]
                    earlier name = "another deployment's " <> B8.pack name
                forM_ names $ \name -> BS.writeFile (work </> name) (earlier name)
                (ran, _) <- deployIn work settings
                ran `shouldBe` Left ExitSuccess
                forM_ names $ \name -> BS.readFile (work </> name) >>= (`shouldBe` earlier name)
        it "carries the content of both files in the receipt when neither is asked for, each as its file would hold it, and has no key of the retired name" $ do
            blueprintPath <- getEnv "KERI_ATTESTED_BLUEPRINT"
            withSystemTempDirectory "registry-command" $ \scratch -> do
                let work = scratch </> "work"
                    named = scratch </> "named"
                createDirectory work
                createDirectory named
                (inline, inlineOut) <- settingsFromLine blueprintPath [] >>= deployIn work
                (asked, _) <- settingsFromLine blueprintPath ["--release-identity-out", named </> "identity.json", "--reference-record-out", named </> "record.json"] >>= deployIn work
                (inline, asked) `shouldBe` (Left ExitSuccess, Left ExitSuccess)
                -- each value of the receipt is read by the decoder of the file it stands for, and is what that file holds when the deployment is asked for it
                identityContent <- maybe (fail "the receipt has no releaseIdentity") pure (receiptValue "releaseIdentity" inlineOut)
                recordContent <- maybe (fail "the receipt has no referenceOutputs") pure (receiptValue "referenceOutputs" inlineOut)
                inlineIdentity <- either (fail . show) pure (decodeReleaseIdentity (documentOf identityContent))
                inlineRecord <- either (fail . show) pure (decodeReferenceRecord (documentOf recordContent))
                (fileIdentity, fileRecord) <- readDeploymentFiles (named </> "identity.json") (named </> "record.json") >>= either (fail . show) pure
                (inlineIdentity, inlineRecord) `shouldBe` (fileIdentity, fileRecord)
                receiptValue "referenceRecord" inlineOut `shouldBe` Nothing
                listDirectory work `shouldReturn` ["singular.json"]
        it "names the path of a file that is asked for under the same key, and writes it" $ do
            blueprintPath <- getEnv "KERI_ATTESTED_BLUEPRINT"
            withSystemTempDirectory "registry-command" $ \scratch -> do
                let work = scratch </> "work"
                    named = scratch </> "named"
                    identityPath = named </> "identity.json"
                    recordPath = named </> "record.json"
                createDirectory work
                createDirectory named
                (ran, out) <- settingsFromLine blueprintPath ["--release-identity-out", identityPath, "--reference-record-out", recordPath] >>= deployIn work
                ran `shouldBe` Left ExitSuccess
                receiptValue "releaseIdentity" out `shouldBe` Just (String (T.pack identityPath))
                receiptValue "referenceOutputs" out `shouldBe` Just (String (T.pack recordPath))
                receiptValue "referenceRecord" out `shouldBe` Nothing
                sort <$> listDirectory named `shouldReturn` ["identity.json", "record.json"]
                listDirectory work `shouldReturn` ["singular.json"]
        it "writes only the file that is asked for, and carries the content of the other in the receipt" $ do
            blueprintPath <- getEnv "KERI_ATTESTED_BLUEPRINT"
            withSystemTempDirectory "registry-command" $ \scratch -> do
                let work = scratch </> "work"
                    named = scratch </> "named"
                    both = scratch </> "both"
                createDirectory work
                createDirectory named
                createDirectory both
                -- the deployment as it is written when both files are asked for: what each file holds, in full
                (ranBoth, _) <- settingsFromLine blueprintPath ["--release-identity-out", both </> "identity.json", "--reference-record-out", both </> "record.json"] >>= deployIn work
                ranBoth `shouldBe` Left ExitSuccess
                (bothIdentity, bothRecord) <- readDeploymentFiles (both </> "identity.json") (both </> "record.json") >>= either (fail . show) pure
                (ranIdentity, identityOut) <- settingsFromLine blueprintPath ["--release-identity-out", named </> "identity.json"] >>= deployIn work
                ranIdentity `shouldBe` Left ExitSuccess
                listDirectory named `shouldReturn` ["identity.json"]
                receiptValue "releaseIdentity" identityOut `shouldBe` Just (String (T.pack (named </> "identity.json")))
                recordContent <- maybe (fail "the receipt has no referenceOutputs") pure (receiptValue "referenceOutputs" identityOut)
                fileIdentity <- BS.readFile (named </> "identity.json") >>= either (fail . show) pure . decodeReleaseIdentity
                inlineRecord <- either (fail . show) pure (decodeReferenceRecord (documentOf recordContent))
                fileIdentity `shouldBe` bothIdentity
                inlineRecord `shouldBe` bothRecord
                (ranRecord, recordOut) <- settingsFromLine blueprintPath ["--reference-record-out", named </> "record.json"] >>= deployIn work
                ranRecord `shouldBe` Left ExitSuccess
                receiptValue "referenceOutputs" recordOut `shouldBe` Just (String (T.pack (named </> "record.json")))
                identityContent <- maybe (fail "the receipt has no releaseIdentity") pure (receiptValue "releaseIdentity" recordOut)
                inlineIdentity <- either (fail . show) pure (decodeReleaseIdentity (documentOf identityContent))
                fileRecord <- BS.readFile (named </> "record.json") >>= either (fail . show) pure . decodeReferenceRecord
                fileRecord `shouldBe` bothRecord
                inlineIdentity `shouldBe` bothIdentity
                listDirectory work `shouldReturn` ["singular.json"]
        describe "says in words that a destination is refused, before it asks the node anything" $ do
            let refusedIn scratch options said = do
                    blueprintPath <- getEnv "KERI_ATTESTED_BLUEPRINT"
                    chainRef <- newIORef (newChain walletOutputs)
                    settings <- settingsFromLine blueprintPath options
                    let opener _ use = use (chainRuntime noFaults chainRef, walletAddress)
                    (outcome, out) <- capturing stdout (try (withCurrentDirectory scratch (runRegistryDeployWith (scriptedDeployWriter opener) settings)))
                    outcome `shouldBe` (Left (exitCodeOf ClientRefusal) :: Either ExitCode ())
                    -- the receipt is JSON: the guard reads what it says under its reason
                    let reason = fromMaybe "" (receiptField "reason" out)
                    reason `shouldSatisfy` (said `isInfixOf`)
                    namesNothingOfTheProgram (map ("reason: " <>) (lines reason))
                    chain <- readIORef chainRef
                    chainCalls chain `shouldBe` 0
            it "one destination given for both files" $
                withSystemTempDirectory "registry-command" $ \scratch -> do
                    let both = scratch </> "one.json"
                    refusedIn scratch ["--release-identity-out", both, "--reference-record-out", both] ("files: " <> both <> " is given both as the release identity file and as the reference record file; give two different paths")
            -- a file name may hold a line break: the reason stays one line and says so
            it "one destination given for both files, its name holding a line break" $
                withSystemTempDirectory "registry-command" $ \scratch -> do
                    let both = scratch </> "one\nstatus: ok.json"
                    refusedIn scratch ["--release-identity-out", both, "--reference-record-out", both] ("files: " <> scratch </> "one\\nstatus: ok.json" <> " is given both as the release identity file and as the reference record file; give two different paths")
            it "a destination that is a folder, its name holding a line break" $
                withSystemTempDirectory "registry-command" $ \scratch -> do
                    let folder = scratch </> "fol\nder"
                    createDirectory folder
                    refusedIn scratch ["--release-identity-out", folder, "--reference-record-out", scratch </> "record.json"] ("files: " <> scratch </> "fol\\nder" <> " is not a file, so nothing can be written there")
            it "a destination that is a folder" $
                withSystemTempDirectory "registry-command" $ \scratch -> do
                    let folder = scratch </> "folder"
                    createDirectory folder
                    refusedIn scratch ["--release-identity-out", folder] ("files: " <> folder <> " is not a file, so nothing can be written there")
        it "keeps a file name holding a line break on the line of every refusal that names it" $ do
            let path = "one\nstatus: ok\ESC[2J"
                failures = [FileExists path, DirectoryNotWritable path, NotAFile path, SameDestination path, FileIo path ("openFile: " <> path)]
            forM_ [renderFilesError, Common.renderFilesError] $ \worded ->
                forM_ failures $ \failure -> do
                    let said = worded failure
                    said `shouldSatisfy` ("one\\nstatus: ok\\ESC[2J" `isInfixOf`)
                    filter (`elem` ("\n\ESC\xE000\xE001" :: String)) said `shouldBe` ""
        it "refuses a file that is asked for and already there, naming it, before it asks the node anything" $ do
            blueprintPath <- getEnv "KERI_ATTESTED_BLUEPRINT"
            withSystemTempDirectory "registry-command" $ \scratch -> do
                let taken = scratch </> "taken.json"
                BS.writeFile taken "another deployment's"
                BS.writeFile (scratch </> "reference-outputs.json") "another deployment's too"
                chainRef <- newIORef (newChain walletOutputs)
                settings <- settingsFromLine blueprintPath ["--release-identity-out", taken]
                let opener _ use = use (chainRuntime noFaults chainRef, walletAddress)
                (outcome, out) <- capturing stdout (try (withCurrentDirectory scratch (runRegistryDeployWith (scriptedDeployWriter opener) settings)))
                outcome `shouldBe` (Left (exitCodeOf ClientRefusal) :: Either ExitCode ())
                out `shouldSatisfy` (\said -> ("file-exists: " <> taken) `isInfixOf` said)
                chain <- readIORef chainRef
                chainCalls chain `shouldBe` 0
                BS.readFile taken >>= (`shouldBe` "another deployment's")

    describe "what a deployment says about stake credentials" $ do
        it "makes no claim about one, whether or not the chain holds the credential of the historical observer" $ do
            blueprintPath <- getEnv "KERI_ATTESTED_BLUEPRINT"
            blueprint <- loadTestBlueprint
            account <- lifecycleAccount blueprint
            let deploying preRegistered faults = withSystemTempDirectory "registry-command" $ \directory -> do
                    let settings = settingsIn blueprintPath directory
                        start = newChain walletOutputs
                    chainRef <- newIORef (if preRegistered then start{chainRegistered = Set.singleton account} else start)
                    let script _ use = use (chainRuntime faults chainRef, walletAddress)
                    (outcome, out) <- capturing stdout (try @ExitCode (runRegistryDeployWith (scriptedDeployWriter script) settings))
                    chain <- readIORef chainRef
                    pure (outcome, out, chainAccepted chain)
                -- the precondition: the deployment succeeded and produced every one of its transactions
                completed (outcome, _, landed) = outcome == Left ExitSuccess && length landed == length currentSteps
            forM_ [True, False] $ \preRegistered -> do
                ran@(_, out, landed) <- deploying preRegistered noFaults
                completed ran `shouldBe` True
                out `shouldSatisfy` (not . ("credential" `isInfixOf`))
                -- nothing the deployment submits registers a credential
                forM_ landed $ \tx -> registrationsOf tx `shouldBe` Set.empty
            -- the precondition can fail: a deployment refused before its first publication does not satisfy it
            refused <- deploying False noFaults{rejectSubmissionAt = Just 0}
            completed refused `shouldBe` False

    describe "the receipt reader the examples use" $ do
        it "reads the texts of a list, and refuses a list with an entry that is not text" $ do
            receiptList "steps" "{\"steps\": [\"a\", \"b\"]}" `shouldBe` Just ["a", "b"]
            receiptList "steps" "{\"steps\": [\"a\", null, \"b\"]}" `shouldBe` Nothing
            receiptList "steps" "{\"steps\": [\"a\", 3]}" `shouldBe` Nothing
            receiptList "steps" "{\"other\": []}" `shouldBe` Nothing

    describe "a deployment that stops after a transaction was accepted says so at the terminal" $ do
        it "says nothing of it when standard error is not a terminal" $ do
            blueprintPath <- getEnv "KERI_ATTESTED_BLUEPRINT"
            withSystemTempDirectory "registry-command" $ \directory -> do
                let stopped :: DeployWriter
                    stopped _ _ _ _ _ _ = throwIO (refusedBy closedWindow (ofVault ["sent", "sent", "submission-refused"]))
                (outcome, said) <- capturing stderr (try (runRegistryDeployWith stopped (settingsIn blueprintPath directory)))
                outcome `shouldBe` (Left (exitCodeOf LedgerRefusal) :: Either ExitCode ())
                said `shouldSatisfy` (not . ("this deploy stopped" `isInfixOf`))
        it "leaves the run's failure as it was when the terminal cannot be written to" $ do
            blueprintPath <- getEnv "KERI_ATTESTED_BLUEPRINT"
            withSystemTempDirectory "registry-command" $ \directory ->
                withTerminalRefusingWrites $ \refuseWrites -> do
                    -- the terminal refuses writes only from the moment the run stops: what the command said before it got there
                    let stopped :: DeployWriter
                        stopped _ _ _ _ _ _ = refuseWrites >> throwIO (refusedBy closedWindow (ofVault ["sent", "sent", "submission-refused"]))
                    (outcome, _) <- atATerminal (try (runRegistryDeployWith stopped (settingsIn blueprintPath directory)))
                    outcome `shouldBe` (Left (exitCodeOf LedgerRefusal) :: Either ExitCode ())
        forM_ [(1, "1 of its 10 transactions is on the chain, one unknown: its fee is spent, and the ada in a script it published is tied up"), (2, "2 of its 10 transactions are on the chain, one unknown: their fees are spent, and the ada in the scripts they published is tied up")] $ \(seen, line) ->
            it ("counts what the run handed over and saw when a wait ends it and no submission is listed, " <> show seen <> " seen") $ do
                blueprintPath <- getEnv "KERI_ATTESTED_BLUEPRINT"
                withSystemTempDirectory "registry-command" $ \directory -> do
                    chainRef <- newIORef (newChain walletOutputs)
                    let opener _ use = use (chainRuntime noFaults{failObservationAt = Just seen} chainRef, walletAddress)
                    (_, said) <- atATerminal (try @ExitCode (runRegistryDeployWith (scriptedDeployWriter opener) (settingsIn blueprintPath directory)))
                    said `shouldContain` line
                    -- the outputs of those were read on the chain, so their scripts passed
                    said `shouldSatisfy` (not . ("collateral" `isInfixOf`))
        it "says to look on the chain for a transaction whose wait was left undecided, and does not say it can be typed again" $ do
            blueprintPath <- getEnv "KERI_ATTESTED_BLUEPRINT"
            withSystemTempDirectory "registry-command" $ \directory -> do
                chainRef <- newIORef (newChain walletOutputs)
                handed <- newIORef []
                let base = chainRuntime noFaults chainRef
                    undecided tx =
                        WaitFailure
                            { waitStage = UndecidedConfirmationWait
                            , waitTxId = transactionId tx
                            , waitElapsed = 600
                            , waitBound = 600
                            , waitClosedAt = Nothing
                            }
                    runtime = base{rtSettle = \_ tx -> modifyIORef' handed (<> [T.unpack (renderTransactionId (transactionId tx))]) >> throwIO (undecided tx)}
                    waiting :: DeployWriter
                    waiting _ _ _ _ _ body = body DeployRun{deployReconciled = Null, deployRuntime = runtime, deployPayer = walletAddress}
                (outcome, said) <- atATerminal (try @ExitCode (runRegistryDeployWith waiting (settingsIn blueprintPath directory)))
                outcome `shouldBe` Left (exitCodeOf Timeout)
                identifiers <- readIORef handed
                length identifiers `shouldBe` 1
                forM_ identifiers $ \identifier -> do
                    said `shouldContain` "may be on the chain: look for it on the chain before running the command again"
                    said `shouldContain` ("look on the chain for transaction " <> identifier <> " first; only then run the command again: " <> costOfRunningAgainWithKeyFile)
                said `shouldSatisfy` (not . ("can be typed again" `isInfixOf`))
        it "does not call a body unknown that a fresh view showed off the chain" $
            stoppedSays (CommandFailure Timeout "no block took it in time" [("submissions", toJSON (ofKeyFileOf [("aa", "included"), ("bb", "included"), ("cc", "timeout")])), ("transaction", toJSON ("cc" :: T.Text)), ("shown-off-chain", toJSON True)]) $ \said -> do
                said `shouldContain` "2 of its 10 transactions are on the chain: "
        it "does not call an expired body unknown when the one built in its place is on the chain" $
            stoppedSays (CommandFailure LedgerRefusal "publish-claim refused by the node: BadInputsUTxO" [("submissions", toJSON (ofKeyFileOf [("aa", "included"), ("bb", "timeout"), ("cc", "included"), ("dd", "rejected")])), ("rebuilds", toJSON [object ["expired" .= ("bb" :: T.Text), "sent" .= ("cc" :: T.Text)]])]) $ \said -> do
                said `shouldContain` "2 of its 10 transactions are on the chain: "
                said `shouldSatisfy` (not . ("unknown" `isInfixOf`))
        it "calls an expired body unknown when the one built in its place did not land" $
            stoppedSays (CommandFailure LedgerRefusal "publish-hash-proof refused by the node: BadInputsUTxO" [("submissions", toJSON (ofKeyFileOf [("aa", "included"), ("bb", "timeout"), ("cc", "rejected")])), ("rebuilds", toJSON [object ["expired" .= ("bb" :: T.Text), "sent" .= ("cc" :: T.Text)]])]) $ \said -> do
                said `shouldContain` "1 of its 10 transactions is on the chain, one unknown: "
                said `shouldContain` ("look on the chain for transaction bb first; only then run the command again: " <> costOfRunningAgainWithKeyFile)
                said `shouldSatisfy` (not . ("can be typed again" `isInfixOf`))
        it "calls every body of a step built again unknown when the last window closes, whatever the provider shows" $
            stoppedSays (CommandFailure Timeout "no block took it in time" [("submissions", toJSON (ofKeyFileOf [("aa", "included"), ("bb", "timeout"), ("cc", "timeout")])), ("rebuilds", toJSON [object ["expired" .= ("bb" :: T.Text), "sent" .= ("cc" :: T.Text)]]), ("transaction", toJSON ("cc" :: T.Text)), ("shown-off-chain", toJSON True)]) $ \said -> do
                said `shouldContain` ("look on the chain for transactions bb, cc first; only then run the command again: " <> costOfRunningAgainWithKeyFile)
                said `shouldSatisfy` (not . ("can be typed again" `isInfixOf`))
        it "says the count is not known when a vault's batch ends with nothing said of its transactions" $ do
            blueprintPath <- getEnv "KERI_ATTESTED_BLUEPRINT"
            withSystemTempDirectory "registry-command" $ \directory -> do
                vault <- sealed rightPassphrase keyA >>= vaultFileIn directory
                chainRef <- newIORef (newChain walletOutputs)
                let base = chainRuntime noFaults chainRef
                    runtime = base{rtStaged = True, rtSettle = settleByScript (rtTransactions base)}
                    stopped :: DeployWriter
                    stopped _ _ _ _ _ body = do
                        _ <- body DeployRun{deployReconciled = Null, deployRuntime = runtime, deployPayer = walletAddress}
                        throwIO (CommandFailure Timeout "no block took it in time" [])
                (_, said) <-
                    descriptorHolding rightPassphrase >>= \fd ->
                        atATerminal (try @ExitCode (runRegistryDeployWith stopped (settingsIn blueprintPath directory){rdSigner = SignerVault vault (Just fd) Nothing Nothing}))
                said `shouldContain` "this deploy stopped: no block took it in time"
                said `shouldContain` "how many of its 10 transactions are on the chain is not known"
                said `shouldContain` ("look on the chain for what it may have sent first; only then run the command again: " <> costOfRunningAgain)
                said `shouldSatisfy` (not . ("can be typed again" `isInfixOf`))
        -- the rows are the two deploys of the measurement of 23 December 2026 that cost money, and the shapes beside them
        it "says its time ran out, that 2 of its 10 transactions are on the chain, and what to do" $
            stoppedSays (refusedBy closedWindow (ofVault ["sent", "sent", "submission-refused"])) $ \said -> do
                said `shouldContain` "this deploy stopped: its time ran out"
                said `shouldContain` ("2 of its 10 transactions are on the chain: " <> spentUnseenByMany)
                said `shouldContain` ("the same command can be typed again: " <> costOfRunningAgainWithKeyFile)
        it "says it of one transaction" $
            stoppedSays (refusedBy closedWindow (ofVault ["sent", "submission-refused"])) $ \said -> do
                said `shouldContain` ("1 of its 10 transactions is on the chain: " <> spentUnseenByOne)
        it "says nothing of the kind when none was accepted" $
            stoppedSays (refusedBy closedWindow (ofVault ["submission-refused"])) $ \said -> do
                said `shouldSatisfy` (not . ("this deploy stopped" `isInfixOf`))
                said `shouldSatisfy` (not . ("on the chain" `isInfixOf`))
        it "counts a transaction whose fate is not known neither as landed nor as lost" $
            stoppedSays (CommandFailure Timeout "no block took it in time" [("submissions", toJSON (ofVault ["sent", "sent", "sent-unknown"]))]) $ \said -> do
                said `shouldContain` "this deploy stopped: no block took it in time"
                said `shouldContain` "2 of its 10 transactions are on the chain, one unknown: "
                said `shouldContain` ("look on the chain for the unknown transaction first; only then run the command again: " <> costOfRunningAgainWithKeyFile)
                said `shouldSatisfy` (not . ("can be typed again" `isInfixOf`))
        it "names the one unknown transaction to look for, when none is confirmed" $
            stoppedSays (CommandFailure Timeout "no block took it in time" [("submissions", toJSON (ofKeyFileOf [("5be1f0", "timeout")]))]) $ \said -> do
                said `shouldContain` "0 of its 10 transactions are on the chain, one unknown: what was spent is not known until the chain shows it"
                said `shouldContain` ("look on the chain for transaction 5be1f0 first; only then run the command again: " <> costOfRunningAgainWithKeyFile)
                said `shouldSatisfy` (not . ("can be typed again" `isInfixOf`))
        it "names each unknown transaction when several are" $
            stoppedSays (CommandFailure Timeout "no block took it in time" [("submissions", toJSON (ofKeyFileOf [("aa", "included"), ("bb", "timeout"), ("cc", "unknown")]))]) $ \said -> do
                said `shouldContain` ("look on the chain for transactions bb, cc first; only then run the command again: " <> costOfRunningAgainWithKeyFile)
                said `shouldSatisfy` (not . ("can be typed again" `isInfixOf`))
        it "names the ledger's failures when the answer holds them, and not the answer whole" $
            stoppedSays (refusedBy "ConwayApplyTxError (ConwayUtxowFailure (UtxoFailure (BadInputsUTxO (NonEmptySet (fromList [])))) :| [])" (ofVault ["sent", "submission-refused"])) $ \said -> do
                said `shouldContain` "this deploy stopped: refused by the provider for the ledger's failures BadInputsUTxO"
                said `shouldSatisfy` (not . ("NonEmptySet" `isInfixOf`))
        it "gives the reason of the ledger when the window was not the cause" $
            stoppedSays (refusedBy "ConwayApplyTxError (ConwayUtxowFailure (UtxoFailure (ValueNotConservedUTxO (Mismatch {}))) :| [])" (ofVault ["sent", "submission-refused"])) $ \said -> do
                said `shouldContain` "this deploy stopped: refused by the provider for the ledger's failures ValueNotConservedUTxO"
        it "says that the ledger's answer names no failure it knows" $
            stoppedSays (refusedBy "the transaction is not wanted" (ofVault ["sent", "submission-refused"])) $ \said -> do
                said `shouldContain` "this deploy stopped: refused by the provider for the ledger, whose answer names no failure known to ckeri"
                said `shouldSatisfy` (not . ("not wanted" `isInfixOf`))
        it "says the same of a deploy signed with a key file, from the journal of its run" $
            stoppedSays (CommandFailure LedgerRefusal "publish-hash-proof refused by the node: OutsideValidityIntervalUTxO" [("submissions", toJSON (ofKeyFile ["included", "included", "included", "rejected"]))]) $ \said -> do
                said `shouldContain` "this deploy stopped: its time ran out"
                said `shouldContain` ("3 of its 10 transactions are on the chain: " <> spentUnseenByMany)

    describe "#920 a stopped deploy says whether its registry exists" $ do
        it "calls the registry created, names it and calls it complete, when the run stops after the creation was seen" $ do
            (token, address) <- theRegistry
            stopped <- stopping noFaults (\_ -> pure ()) $ \_ runtime body -> do
                _ <- body (runOver runtime)
                throwIO (CommandFailure Partial "the run stopped after its last step" [])
            stoppedOutcome stopped `shouldBe` Left (exitCodeOf Partial)
            saidComplete (token, address) stopped
        it "calls it created when a file cannot be written after the creation was seen, key file" $ do
            (token, address) <- theRegistry
            stopped <- stopping noFaults (\_ -> pure ()) $ \directory runtime body -> do
                BS.writeFile (directory </> "release-identity.json") "taken meanwhile"
                body (runOver runtime)
            stoppedOutcome stopped `shouldBe` Left (exitCodeOf ClientRefusal)
            stoppedReceipt stopped `shouldSatisfy` ("file-exists: " `isInfixOf`)
            saidComplete (token, address) stopped
        it "calls it created when a file cannot be written after a vault's batch was sent" $ do
            (token, address) <- theRegistry
            stopped <- stoppingVault noFaults $ \directory runtime body -> do
                sent <- body (runOver runtime)
                BS.writeFile (directory </> "release-identity.json") "taken meanwhile"
                pure sent
            stoppedOutcome stopped `shouldBe` Left (exitCodeOf ClientRefusal)
            saidComplete (token, address) stopped
        it "calls it created when a vault's batch says the creation was sent, however the run ends" $ do
            (token, address) <- theRegistry
            stopped <- stoppingVault noFaults $ \_ runtime body -> do
                _ <- body (runOver runtime)
                creation <- lastOf <$> readIORef (watchedChain runtime)
                throwIO (CommandFailure Partial "not all are found on chain yet" [("submissions", toJSON (ofBatch creation "sent"))])
            saidComplete (token, address) stopped
        it "says the registry may exist, names it and gives the status line, when the answer to the creation's submission is lost" $ do
            (token, address) <- theRegistry
            stopped <- stopping noFaults (\_ -> pure ()) $ \_ runtime body -> body (runOver (losingTheCreationsAnswer runtime))
            stoppedOutcome stopped `shouldBe` Left (exitCodeOf Partial)
            saidUnknown (token, address) stopped
            -- the creation did land here: a second deploy would have made a second registry
            length (stoppedAccepted stopped) `shouldBe` length currentSteps
        it "says the same off a terminal, in the receipt" $ do
            (token, _) <- theRegistry
            blueprintPath <- getEnv "KERI_ATTESTED_BLUEPRINT"
            withSystemTempDirectory "registry-command" $ \directory -> do
                chainRef <- newIORef (newChain walletOutputs)
                let writer _ _ _ _ _ body = body (runOver (losingTheCreationsAnswer (scripted noFaults chainRef)))
                ((_, out), said) <- capturing stderr (capturing stdout (try @ExitCode (runRegistryDeployWith writer (settingsIn blueprintPath directory))))
                receiptValue "registryCreation" out `shouldBe` Just "unknown"
                receiptValue "stateToken" out `shouldBe` Just token
                receiptValue "statusCommand" out `shouldBe` Just (String (T.pack (statusLine blueprintPath token)))
                said `shouldSatisfy` (not . ("this deploy stopped" `isInfixOf`))
        it "says the registry may exist when the wait for the creation ends without seeing it" $ do
            (token, address) <- theRegistry
            stopped <- stopping noFaults{failObservationAt = Just (length currentSteps - 1)} (\_ -> pure ()) $ \_ runtime body -> body (runOver runtime)
            saidUnknown (token, address) stopped
        it "says the registry may exist when a vault's batch has no answer for the creation" $ do
            (token, address) <- theRegistry
            stopped <- stoppingVault noFaults $ \_ runtime body -> do
                _ <- body (runOver runtime)
                creation <- lastOf <$> readIORef (watchedChain runtime)
                throwIO (CommandFailure Partial "no answer" [("submissions", toJSON (ofBatch creation "sent-unknown"))])
            saidUnknown (token, address) stopped
            stoppedSaid stopped `shouldContain` "the transaction that creates it was sent and nothing shows whether it landed"
        it "says the registry may exist, without claiming it was sent, when nothing tells whether a vault's batch was sent" $ do
            (token, address) <- theRegistry
            stopped <- stoppingVault noFaults $ \_ runtime body -> do
                _ <- body (runOver runtime)
                throwIO (CommandFailure Timeout "no block took it in time" [])
            saidUnknown (token, address) stopped
            stoppedSaid stopped `shouldContain` "nothing shows whether the transaction that creates it was sent"
            stoppedSaid stopped `shouldSatisfy` (not . ("was sent and nothing shows" `isInfixOf`))
            stoppedSaid stopped `shouldContain` "look on the chain for what it may have sent first"
            stoppedSaid stopped `shouldContain` "registry-unresolved means the provider shows no usable registry under this token"
        it "says no registry was created, and that nothing was sent, when a vault's batch stops before it is signed or sent" $ do
            stopped <- stoppingVault noFaults $ \_ runtime body -> do
                _ <- body (runOver runtime)
                -- the staged session adds what it read to the failure, and nothing of a bundle or a submission
                throwIO (CommandFailure NodeUnavailable "the transactions cannot be read" [("sessionEvidence", Null)])
            saidNotCreated stopped
            stoppedSaid stopped `shouldContain` "this deploy stopped: the transactions cannot be read"
            stoppedSaid stopped `shouldContain` "nothing of this run was sent, so none of its 10 transactions is on the chain"
            stoppedSaid stopped `shouldContain` "the same command can be typed again"
            stoppedSaid stopped `shouldSatisfy` (not . ("look on the chain" `isInfixOf`))
        it "says what FILE stands for when the status line holds it" $ do
            blueprintPath <- getEnv "KERI_ATTESTED_BLUEPRINT"
            withSystemTempDirectory "registry-command" $ \directory -> do
                chainRef <- newIORef (newChain walletOutputs)
                let watched = scripted noFaults chainRef
                    base = settingsIn blueprintPath directory
                    held = base{rdProvider = (rdProvider base){providerTokenFile = Just "token"}}
                stopped <- stoppedOver blueprintPath chainRef (losingTheCreationsAnswer watched) (\seen body -> body (runOver seen)) held
                stoppedSaid stopped `shouldContain` "--koios-token-file FILE"
                stoppedSaid stopped `shouldContain` "(FILE: the file that holds your provider token)"
        it "says no registry was created when a publication is refused, names what landed, and carries no state token" $ do
            stopped <- stopping noFaults{rejectSubmissionAt = Just 3} (\_ -> pure ()) $ \_ runtime body -> listing runtime >>= body . runOver
            stoppedOutcome stopped `shouldBe` Left (exitCodeOf LedgerRefusal)
            saidNotCreated stopped
            stoppedSaid stopped `shouldContain` "3 of its 10 transactions are on the chain: "
            stoppedSaid stopped `shouldContain` ("the same command can be typed again: " <> costOfRunningAgainWithKeyFile)
        it "says no registry was created, with the ledger's reason, when the ledger refuses the creation" $ do
            stopped <- stopping noFaults{rejectSubmissionAt = Just (length currentSteps - 1)} (\_ -> pure ()) $ \_ runtime body -> listing runtime >>= body . runOver
            stoppedOutcome stopped `shouldBe` Left (exitCodeOf LedgerRefusal)
            stoppedReceipt stopped `shouldSatisfy` ("create-registry refused by the provider for the ledger" `isInfixOf`)
            saidNotCreated stopped
            stoppedSaid stopped `shouldSatisfy` (not . ("unknown" `isInfixOf`))
        it "says no registry was created when the creation is refused and no journal lists it" $ do
            stopped <- stopping noFaults{rejectSubmissionAt = Just (length currentSteps - 1)} (\_ -> pure ()) $ \_ runtime body -> body (runOver runtime)
            stoppedOutcome stopped `shouldBe` Left (exitCodeOf LedgerRefusal)
            saidNotCreated stopped
        it "says no registry was created when a vault's batch says the creation was refused" $ do
            stopped <- stoppingVault noFaults $ \_ runtime body -> do
                _ <- body (runOver runtime)
                creation <- lastOf <$> readIORef (watchedChain runtime)
                throwIO (CommandFailure LedgerRefusal "c5f9d329 was refused by the ledger" [("submissions", toJSON (ofBatch creation "submission-refused"))])
            saidNotCreated stopped
        it "says no registry was created when a fresh view showed the creation off the chain" $ do
            stopped <- stopping noFaults (\_ -> pure ()) $ \_ runtime body -> body (runOver (closingOnTheCreation runtime))
            saidNotCreated stopped
        it "does not ask to keep the seed unspent when the run stopped because it was spent" $ do
            let spendSeed accepted chain
                    | accepted == 2 = chain{chainOutputs = Map.delete expectedSeedIn (chainOutputs chain)}
                    | otherwise = chain
            stopped <- stopping noFaults{afterAccepted = spendSeed} (\_ -> pure ()) $ \_ runtime body -> listing runtime >>= body . runOver
            stoppedReceipt stopped `shouldSatisfy` ("seed-spent: " `isInfixOf`)
            stoppedSaid stopped `shouldSatisfy` (not . ("unspent: the registry is created from it" `isInfixOf`))
        it "does not ask to keep the seed unspent where the registry may exist" $ do
            stopped <- stopping noFaults (\_ -> pure ()) $ \_ runtime body -> body (runOver (losingTheCreationsAnswer runtime))
            stoppedSaid stopped `shouldSatisfy` ("the registry may exist" `isInfixOf`)
            stoppedSaid stopped `shouldSatisfy` (not . ("unspent: the registry is created from it" `isInfixOf`))
        it "says no registry was created when the run stops before it sends anything" $ do
            stopped <- stopping noFaults (\_ -> pure ()) $ \_ _ _ -> throwIO (CommandFailure NodeUnavailable "the provider could not be read" [])
            saidNotCreated stopped
            stoppedSaid stopped `shouldSatisfy` (not . ("on the chain" `isInfixOf`))

    describe "#912 the registry's state token is recorded in the settings file" $ do
        it "registry use: creates the file when there is none, holding the state token" $
            inScratch $ \_ file asset token -> do
                ran <- using False file asset
                usedOutcome ran `shouldBe` Right ()
                settingsKeys file `shouldReturn` [("state-token", token)]
                receiptValue "stateToken" (usedReceipt ran) `shouldBe` Just token
        it "registry use: keeps the file's other keys" $
            inScratch $ \_ file asset token -> do
                BS.writeFile file "{\"blueprint\":\"plutus.json\",\"trace\":\"off\"}\n"
                ran <- using False file asset
                usedOutcome ran `shouldBe` Right ()
                settingsKeys file `shouldReturn` [("blueprint", String "plutus.json"), ("state-token", token), ("trace", String "off")]
        it "registry use: the same token already there, under either name, writes nothing and says so" $
            inScratch $ \_ file asset token -> do
                address <- addressOf asset
                forM_ [("state-token", textOfValue token), ("registry", address)] $ \(key, value) -> do
                    let kept = B8.pack ("{  \"" <> key <> "\": \"" <> value <> "\"  }")
                    BS.writeFile file kept
                    ran <- using False file asset
                    usedOutcome ran `shouldBe` Right ()
                    BS.readFile file `shouldReturn` kept
                    usedSaid ran `shouldContain` "already names this registry; nothing written"
        it "registry use: another registry is never replaced without --replace, and both are named" $
            inScratch $ \_ file asset token -> do
                address <- addressOf otherAsset
                forM_ [("state-token", T.unpack (renderStateToken otherAsset)), ("registry", address)] $ \(key, value) -> do
                    let kept = B8.pack ("{\"" <> key <> "\": \"" <> value <> "\", \"trace\": \"off\"}")
                    BS.writeFile file kept
                    ran <- using False file asset
                    usedOutcome ran `shouldBe` Left (exitCodeOf ClientRefusal)
                    BS.readFile file `shouldReturn` kept
                    let said = usedReceipt ran <> usedSaid ran
                    said `shouldContain` value
                    said `shouldContain` textOfValue token
                    said `shouldContain` "--replace"
        it "takes no address for a settings file's name, from the line, the variable or a link, whatever the run would have come to: nothing is done and no part of it is said" $ do
            (token, _) <- theRegistry
            wrong <- fmap concat . forM [(form, place, outcome) | form <- addressForms, place <- [minBound ..], outcome <- [minBound ..]] $ \(form, place, outcome) ->
                refusedName token form place outcome
            (length wrong, take 12 wrong) `shouldBe` (0, [])
        it "the built command refuses such a name as it refuses any line, before it reads or asks anything" $
            inScratch $ \directory _ _ token -> do
                exe <- builtCommand
                deploy <- deployLineWith ["--config", fullAddress]
                forM_ [["registry", "use", "--state-token", textOfValue token, "--config", fullAddress], deploy] $ \line -> do
                    (ended, out, said) <- readCreateProcessWithExitCode (proc exe line){cwd = Just directory, env = Just [("HOME", directory)]} ""
                    (ended, out) `shouldBe` (ExitFailure 2, "")
                    said `shouldContain` "--config names an address, not a settings file"
                    said `shouldSatisfy` (\text -> not (any (`isInfixOf` text) addressMarkers))
                    listDirectory directory `shouldReturn` []
        it "refuses such a name for every command that reads a settings file, by the option, the variable and a link: nothing is done and no part of it is said" $ do
            exe <- builtCommand
            let cells = [(command, place, form) | command@(_, byFlag) <- commandsReadingSettings, place <- [ByFlag, ByVariable, ByLinkFromVariable, ByDefaultLink], byFlag || place /= ByFlag, form <- addressForms]
            wrong <- fmap concat . forM cells $ \((line, _), place, (form, name)) ->
                withSystemTempDirectory "registry-commands" $ \directory -> do
                    (flags, variable, sentence) <- case place of
                        ByFlag -> pure (["--config", name], [], "--config names an address, not a settings file")
                        ByVariable -> pure ([], [("SINGULAR_CONFIG", name)], "SINGULAR_CONFIG names an address, not a settings file")
                        ByDefaultLink -> ([], [], "singular.json is a link that leads to an address") <$ createSymbolicLink name (directory </> "singular.json")
                        _ -> ([], [("SINGULAR_CONFIG", "link.json")], "link.json is a link that leads to an address") <$ createSymbolicLink name (directory </> "link.json")
                    before <- snapshotOf directory
                    (ended, out, said) <- readCreateProcessWithExitCode (proc exe (line <> flags)){cwd = Just directory, env = Just (("HOME", directory) : variable)} ""
                    after <- snapshotOf directory
                    let cell = unwords line <> ", " <> show place <> ", " <> form <> ": "
                    pure . map (cell <>) $
                        ["says a part of the address" | any (`isInfixOf` (out <> said)) addressMarkers]
                            <> ["ends " <> show ended | ended /= ExitFailure 2]
                            <> ["does not refuse in its sentence" | not (sentence `isInfixOf` said)]
                            <> ["changed the folder" | before /= after]
            (length wrong, take 12 wrong) `shouldBe` (0, [])
        it "says the name is an address before it looks for a retired key in an older file" $ do
            exe <- builtCommand
            withSystemTempDirectory "registry-older" $ \directory -> do
                writeFile (directory </> "old.yaml") "koios-url: http://old.invalid\n"
                let ran line variable = readCreateProcessWithExitCode (proc exe line){cwd = Just directory, env = Just ([("HOME", directory), ("CKERI_CONFIG_FILE", "old.yaml")] <> variable)} ""
                forM_ ["status", "checkpoint"] $ \command -> do
                    forM_ [(["--config", fullAddress], [], "--config names an address"), ([], [("SINGULAR_CONFIG", fullAddress)], "SINGULAR_CONFIG names an address")] $ \(flags, variable, sentence) -> do
                        (ended, _, said) <- ran ([command, "--aid", "x"] <> flags) variable
                        ended `shouldBe` ExitFailure 2
                        said `shouldContain` sentence
                    (_, _, older) <- ran [command, "--aid", "x"] []
                    older `shouldContain` "the configuration file old.yaml names koios-url"
        it "reads a name that only looks like a user and a password when a file has it, and one that begins http: with no slash" $ do
            exe <- builtCommand
            (token, _) <- theRegistry
            wrong <- fmap concat . forM ["work: test @office.json", "2026-12-27T05:10@host.json", "http: local.json"] $ \name ->
                withSystemTempDirectory "registry-name" $ \directory -> withCurrentDirectory directory $ do
                    BS.writeFile name "{}"
                    (_, used) <- runSaying UseRecords ["registry", "use", "--state-token", textOfValue token, "--config", name]
                    createSymbolicLink name "link.json"
                    let lines' = [["status", "--aid", "x"], ["registry", "fold"], ["wallet", "address"]]
                        places = [(["--config", name], []), ([], [("SINGULAR_CONFIG", name)]), (["--config", "link.json"], [])]
                    refused <- fmap concat . forM [(line, place) | line <- lines', place@(flags, _) <- places, take 1 line /= ["wallet"] || null flags] $ \(line, (flags, variable)) -> do
                        (_, out, said) <- readCreateProcessWithExitCode (proc exe (line <> flags)){cwd = Just directory, env = Just (("HOME", directory) : variable)} ""
                        pure [name <> ": " <> unwords line <> " " <> show (flags, variable) | any (`isInfixOf` (out <> said)) ["names an address", "leads to an address"]]
                    pure ([name <> ": registry use: " <> used | not ("state token recorded in" `isInfixOf` used)] <> refused)
            wrong `shouldBe` []
        it "answers a request for help or for the version whatever the variable or the link names" $ do
            exe <- builtCommand
            let asked = ["--help"] : ["--version"] : [line <> ["--help"] | (line, _) <- commandsReadingSettings, line /= ["wallet", "balance"]] <> [["registry", "--help"], ["attestation", "--help"]]
            wrong <- fmap concat . forM [(line, linked) | line <- asked, linked <- [False, True]] $ \(line, linked) ->
                withSystemTempDirectory "registry-help" $ \directory -> do
                    when linked $ createSymbolicLink fullAddress (directory </> "singular.json")
                    let variable = [("SINGULAR_CONFIG", fullAddress) | not linked]
                    (ended, out, said) <- readCreateProcessWithExitCode (proc exe line){cwd = Just directory, env = Just (("HOME", directory) : variable)} ""
                    pure . map ((unwords line <> (if linked then ", a link" else ", the variable") <> ": ") <>) $
                        ["says a part of the address" | any (`isInfixOf` (out <> said)) addressMarkers]
                            <> ["ends " <> show ended <> ": " <> take 200 said | ended /= ExitSuccess]
            (length wrong, take 12 wrong) `shouldBe` (0, [])
        it "repeats no address given for another file or name, by an option or a variable, where ckeri says it" $ do
            exe <- builtCommand
            blueprint <- getEnv "KERI_ATTESTED_BLUEPRINT"
            key <- makeAbsolute testKeyFile
            let chain = ["--koios-url", "http://koios.invalid", "--network-magic", "42", "--blueprint", blueprint]
                named = chain <> ["--state-token", T.unpack (renderStateToken otherAsset)]
                signed = named <> ["--signing-key", key]
                costs = ["--registration-cost", "1000000", "--minimum-tip", "500000", "--process-time", "90000", "--booking-width", "5000", "--max-equivocators", "1"]
                reference = T.unpack (T.replicate 64 "1") <> "#0"
                signing =
                    [ ["registry", "deploy"] <> chain <> costs
                    , ["registry", "register"] <> named <> ["--kli-export", "absent.json"]
                    , ["registry", "advance"] <> named <> ["--aid", "x", "--rotation-export", "absent.json"]
                    , ["registry", "fold"] <> named
                    , ["registry", "return"] <> named <> ["--request", reference]
                    , ["attestation", "publish"] <> named <> ["--attestation-reference-out", "reference.json"]
                    , ["attestation", "burn"] <> named <> ["--token-name", "00", "--attestation-reference", "absent.json"]
                    ]
                byOption name =
                    [ (["registry", "deploy"] <> chain <> ["--signing-key", key] <> costs <> ["--release-identity-out", name], [])
                    , (["registry", "deploy"] <> chain <> ["--signing-key", key] <> costs <> ["--reference-record-out", name], [])
                    , (["registry", "overlay"] <> named <> ["--overlay-out", name], [])
                    , (["attestation", "publish"] <> signed <> ["--attestation-reference-out", name], [])
                    , (["attestation", "mint"] <> signed <> ["--aid", "x", "--replies", "absent.json", "--attestation-reference", name], [])
                    , (["attestation", "burn"] <> signed <> ["--token-name", name, "--attestation-reference", "absent.json"], [])
                    ]
                byVariable name =
                    [(line, [(variable, name)]) | line <- signing, variable <- ["CWT_SIGNING_KEY", "CWT_SIGNING_KEY_VAULT"]]
                        <> [(line, [("CWT_CONFIG_FILE", name)]) | line <- map (<> ["--signing-key", key]) signing <> [["registry", "overlay"] <> named <> ["--overlay-out", "o.ttl"], ["attestation", "read"] <> named <> ["--aid", "x"], ["status", "--aid", "x"] <> named, ["checkpoint", "--aid", "x"] <> named]]
                fromWalletFile name =
                    [(line, [("CWT_CONFIG_FILE", "wallet.yaml")], Just (setting, name)) | line <- signing, setting <- ["signing-key", "signing-key-vault"]]
                cells =
                    [ (line, variable, held, form)
                    | (form, name) <- addressForms
                    , (line, variable, held) <- [(line, variable, Nothing) | (line, variable) <- byOption name <> byVariable name] <> fromWalletFile name
                    ]
            wrong <- fmap concat . forM cells $ \(line, variable, held, form) ->
                withSystemTempDirectory "registry-names" $ \directory -> do
                    forM_ held $ \(setting, name) -> BL.writeFile (directory </> "wallet.yaml") (encode (object [Key.fromString setting .= name]))
                    (ended, out, said) <- readCreateProcessWithExitCode (proc exe line){cwd = Just directory, env = Just (("HOME", directory) : variable)} ""
                    let cell = unwords (take 2 line) <> ", " <> maybe (maybe (last (init line)) fst (listToMaybe variable)) (("wallet file " <>) . fst) held <> ", " <> form <> ": "
                    pure . map (cell <>) $
                        ["says a part of the address: " <> take 300 (out <> said) | any (`isInfixOf` (out <> said)) addressMarkers]
                            <> ["ends in success" | ended == ExitSuccess]
            (length wrong, take 8 wrong) `shouldBe` (0, [])
        it "says no address a command was given in the reason or the fields of a failure it ends with" $
            forM_ addressForms $ \(_, name) ->
                withArgs ["registry", "advance", "--rotation-export", name] $ do
                    let failing = finishCommand noTraceRequest "registry advance" $ \_ ->
                            failWithFields ClientRefusal ("rotation-export-invalid: " <> name <> ": " <> name <> ": does not exist") [("file", toJSON name), ("rows", toJSON [object ["path" .= name]])]
                    ((ran, out), said) <- atATerminal (capturing stdout (try @ExitCode failing))
                    ran `shouldBe` Left (exitCodeOf ClientRefusal)
                    (out <> said) `shouldContain` "rotation-export-invalid: "
                    (out <> said) `shouldSatisfy` (\text -> not (any (`isInfixOf` text) addressMarkers))
        it "names no folder and no link target that the line did not give" $
            inScratch $ \directory _ asset _ -> withCurrentDirectory directory $ do
                absent <- using False ("absent-folder" </> "settings.json") asset
                (usedReceipt absent <> usedSaid absent) `shouldContain` "the folder it is in is not there"
                (usedReceipt absent <> usedSaid absent) `shouldSatisfy` (not . ("there is no folder" `isInfixOf`))
                createSymbolicLink ("kept-elsewhere" </> "settings.json") "plain.json"
                through <- using False "plain.json" asset
                usedOutcome through `shouldBe` Left (exitCodeOf ClientRefusal)
                (usedReceipt through <> usedSaid through) `shouldContain` "the folder it is in is not there"
                (usedReceipt through <> usedSaid through) `shouldSatisfy` (not . ("kept-elsewhere" `isInfixOf`))
                exe <- builtCommand
                blueprint <- getEnv "KERI_ATTESTED_BLUEPRINT"
                let overlay = ["registry", "overlay", "--koios-url", "http://koios.invalid", "--network-magic", "42", "--blueprint", blueprint, "--state-token", T.unpack (renderStateToken otherAsset), "--overlay-out", "absent-output" </> "overlay.ttl"]
                (_, out, said) <- readCreateProcessWithExitCode (proc exe overlay){cwd = Just directory, env = Just [("HOME", directory)]} ""
                (out <> said) `shouldContain` "directory-missing: the folder it is in is not there"
                (out <> said) `shouldSatisfy` (not . ("absent-output" `isInfixOf`))
        it "shows a value found in the file only when it reads as a state token or a registry address" $
            inScratch $ \_ file asset _ ->
                forM_ [(key, value) | key <- ["state-token", "registry"], value <- ["\"https://user-secret:password-secret@host.invalid/p?key=query-secret#fragment-secret\"", "\"user-secret\"", "12", "{\"password-secret\": [\"query-secret\"]}"]] $ \(key, value) -> do
                    BS.writeFile file (B8.pack ("{\"" <> key <> "\": " <> value <> "}"))
                    held <- using False file asset
                    usedOutcome held `shouldBe` Left (exitCodeOf ClientRefusal)
                    (usedReceipt held <> usedSaid held) `shouldContain` (key <> " another value")
                    (usedReceipt held <> usedSaid held) `shouldSatisfy` (\text -> not (any (`isInfixOf` text) addressMarkers))
        it "still records at an ordinary path with an at sign, a colon or a space" $
            forM_ ["me@corp.json", "http: local.json", "with space" </> "settings.json", "notes: 2026" </> "settings.json", "dir:1" </> "x@y.json", "http notes.json"] $ \name ->
                withSystemTempDirectory "registry-path" $ \directory -> withCurrentDirectory directory $ do
                    (token, _) <- theRegistry
                    createDirectoryIfMissing True (takeDirectory name)
                    (_, used) <- runSaying UseRecords ["registry", "use", "--state-token", textOfValue token, "--config", name]
                    used `shouldContain` "state token recorded in"
                    settingsKeys name `shouldReturn` [("state-token", token)]
                    -- a deploy reads the file it is given, so there is one
                    BS.writeFile name "{}"
                    line <- deployLineWith ["--config", name]
                    deployed <- runSaying DeployRecords line
                    deployed `shouldSatisfy` fst
                    map fst <$> settingsKeys name `shouldReturn` ["state-token"]
        it "refuses a value given to any switch ckeri declares, on every command, and says no part of it: nothing is read, written, asked or signed" $ do
            exe <- builtCommand
            blueprint <- getEnv "KERI_ATTESTED_BLUEPRINT"
            key <- makeAbsolute testKeyFile
            (token, _) <- theRegistry
            -- the switches come from the declarations; all of them are named here, so that a reading which loses one cannot pass
            sort declaredSwitches
                `shouldBe` sort
                    [ "--help"
                    , "-h"
                    , "--version"
                    , "--preview"
                    , "--replace"
                    , "--yes"
                    , "--debug-optparse"
                    , "--run-settings-check"
                    , "--render-man-page"
                    , "--render-reference-documentation"
                    , "--render-nix-options"
                    , "--query-opt-env-conf-completion"
                    , "--completion-enriched"
                    ]
            let named = ["--koios-url", "http://koios.invalid", "--network-magic", "42", "--blueprint", blueprint, "--state-token", T.unpack (renderStateToken otherAsset)]
                use = ["registry", "use", "--state-token", textOfValue token]
                register = ["registry", "register"] <> named <> ["--signing-key", key, "--kli-export", "absent.cesr"]
                commandLines = [use, register, ["attestation", "read"] <> named, ["status"] <> named, ["checkpoint"] <> named, []]
                values = ["no", "false", "yes", "", fullAddress]
                spellings =
                    [(switch <> "=" <> value, switch) | switch <- declaredSwitches, value <- values]
                        <> [(switch <> glued, switch) | switch <- declaredSwitches, length switch == 2, glued <- ["no", fullAddress]]
                        <> [("--settings-capabilities-" <> turn <> "-load-files=no", "--settings-capabilities-" <> turn <> "-NAME") | turn <- ["disable", "enable"]]
                ran directory args = readCreateProcessWithExitCode (proc exe args){cwd = Just directory, env = Just [("HOME", directory)]} ""
            wrong <- fmap concat . forM [(line, spelling) | line <- commandLines, spelling <- spellings] $ \(line, (word, switch)) ->
                withSystemTempDirectory "registry-switch" $ \directory -> do
                    writeFile (directory </> "singular.json") ("{\"state-token\": \"" <> T.unpack (renderStateToken otherAsset) <> "\"}")
                    before <- snapshotOf directory
                    (ended, out, said) <- ran directory (line <> [word])
                    after <- snapshotOf directory
                    pure . map ((unwords (take 2 line) <> " " <> word <> ": ") <>) $
                        ["says a part of the address" | any (`isInfixOf` (out <> said)) addressMarkers]
                            <> ["ends " <> show ended | ended /= ExitFailure 2]
                            <> ["does not say the switch takes no value" | not ((switch <> " takes no value") `isInfixOf` said)]
                            <> ["changed the folder" | before /= after]
            (length wrong, take 8 wrong) `shouldBe` (0, [])
            -- the word after a flag is its value, whatever it begins with, and a shell completing a half-typed line is answered
            withSystemTempDirectory "registry-switch" $ \directory -> do
                (kept, _, _) <- ran directory (use <> ["--config", "-h.json"])
                written <- doesFileExist (directory </> "-h.json")
                (asNamed, _, _) <- ran directory (use <> ["--config", "--yes=no"])
                writtenAsNamed <- doesFileExist (directory </> "--yes=no")
                (asNamed, writtenAsNamed) `shouldBe` (ExitSuccess, True)
                (completed, _, _) <- ran directory ["--query-opt-env-conf-completion", "--completion-index", "2", "--completion-word", "ckeri", "--completion-word", "status", "--completion-word", "--help=no"]
                (kept, written, completed) `shouldBe` (ExitSuccess, True, ExitSuccess)
        it "registry use --replace: writes the state token and removes the other registry's name" $
            inScratch $ \_ file asset token -> do
                address <- addressOf otherAsset
                BS.writeFile file (B8.pack ("{\"registry\": \"" <> address <> "\", \"trace\": \"off\"}"))
                ran <- using True file asset
                usedOutcome ran `shouldBe` Right ()
                settingsKeys file `shouldReturn` [("state-token", token), ("trace", String "off")]
        it "registry use: a file that is not one JSON object is left untouched" $
            inScratch $ \_ file asset _ ->
                forM_ ["[1, 2]", "state-token: nothing", "{} {}"] $ \kept -> do
                    BS.writeFile file kept
                    ran <- using True file asset
                    usedOutcome ran `shouldBe` Left (exitCodeOf ClientRefusal)
                    BS.readFile file `shouldReturn` kept
                    (usedReceipt ran <> usedSaid ran) `shouldContain` "does not hold one JSON object"
        it "registry use: a file that cannot be written is said, and nothing is left beside it" $
            inScratch $ \directory _ asset _ -> do
                let shut = directory </> "shut"
                createDirectory shut
                ran <- readOnlyWhile shut (using False (shut </> "singular.json") asset)
                usedOutcome ran `shouldBe` Left (exitCodeOf ClientRefusal)
                listDirectory shut `shouldReturn` []
                (usedReceipt ran <> usedSaid ran) `shouldContain` "cannot be written"
        it "registry use: two writing one file at once record one registry, and the other is told of it" $
            inScratch $ \directory file _ token -> do
                exe <- builtCommand
                let large = T.replicate (1024 * 1024) "x"
                    before = documentOf (object ["blueprint" .= large])
                    contenders = [textOfValue token, T.unpack (renderStateToken otherAsset)]
                    record named = readCreateProcessWithExitCode (useProcess exe directory [] ["--state-token", named]) ""
                forM_ [1 .. 20 :: Int] $ \_ -> do
                    BS.writeFile file before
                    runs <- mapConcurrently record contenders
                    let codes = [code | (code, _, _) <- runs]
                        recorded = [named | (named, (ExitSuccess, _, _)) <- zip contenders runs]
                    sort codes `shouldBe` [ExitSuccess, exitCodeOf ClientRefusal]
                    keys <- settingsKeys file
                    map fst keys `shouldBe` ["blueprint", "state-token"]
                    lookup "blueprint" keys `shouldBe` Just (String large)
                    [lookup "state-token" keys] `shouldBe` map (Just . String . T.pack) recorded
                    listDirectory directory `shouldReturn` ["singular.json"]
        it "registry use: while another ckeri holds the file it waits, then says so and changes nothing" $
            inScratch $ \_ file asset _ -> do
                let kept = "{\"trace\": \"off\"}"
                BS.writeFile file kept
                BS.writeFile (file <> ".ckeri-writing") "of another run"
                ran <- using False file asset
                usedOutcome ran `shouldBe` Left (exitCodeOf ClientRefusal)
                BS.readFile file `shouldReturn` kept
                BS.readFile (file <> ".ckeri-writing") `shouldReturn` "of another run"
                (usedReceipt ran <> usedSaid ran) `shouldContain` ("another ckeri is writing " <> file <> "; if none runs, remove " <> file <> ".ckeri-writing")
        it "registry use: goes on once the other ckeri has finished" $
            inScratch $ \directory file asset token -> do
                BS.writeFile (file <> ".ckeri-writing") "of another run"
                (ran, ()) <- concurrently (using False file asset) (threadDelay 300_000 >> removeFile (file <> ".ckeri-writing"))
                usedOutcome ran `shouldBe` Right ()
                settingsKeys file `shouldReturn` [("state-token", token)]
                listDirectory directory `shouldReturn` ["singular.json"]
        it "registry use: the line it prints writes the file it named, whatever SINGULAR_CONFIG names where it is run" $
            inScratch $ \directory _ _ token -> do
                exe <- builtCommand
                let commands = directory </> "commands"
                    work = directory </> "work"
                    other = "{\"state-token\": \"" <> B8.pack (T.unpack (renderStateToken otherAsset)) <> "\"}"
                    environment = [("SINGULAR_CONFIG", "from-env.json"), ("PATH", commands)]
                mapM_ createDirectory [commands, work]
                createSymbolicLink exe (commands </> "ckeri")
                mapM_ (\name -> BS.writeFile (work </> name) other) ["singular.json", "from-env.json"]
                (refused, out, _) <- readCreateProcessWithExitCode (useProcess exe work environment ["--state-token", textOfValue token, "--config", "singular.json"]) ""
                refused `shouldBe` exitCodeOf ClientRefusal
                line <- maybe (fail "no line in the receipt") (pure . textOfValue) (receiptValue "recordCommand" out)
                (ran, _, said) <- readCreateProcessWithExitCode (shell line){cwd = Just work, env = Just (("HOME", work) : environment)} ""
                (ran, said) `shouldBe` (ExitSuccess, "")
                settingsKeys (work </> "singular.json") `shouldReturn` [("state-token", token)]
                BS.readFile (work </> "from-env.json") `shouldReturn` other
        it "registry use: a link to a file that is not there yet makes that file and keeps the link" $
            inScratch $ \directory file asset token -> do
                createDirectory (directory </> "kept")
                createSymbolicLink "kept/settings.json" file
                ran <- using False file asset
                usedOutcome ran `shouldBe` Right ()
                pathIsSymbolicLink file `shouldReturn` True
                settingsKeys (directory </> "kept" </> "settings.json") `shouldReturn` [("state-token", token)]
                listDirectory (directory </> "kept") `shouldReturn` ["settings.json"]
        it "registry use: a link into a folder that is not there is refused, and nothing changes" $
            inScratch $ \directory file asset _ -> do
                createSymbolicLink "nowhere/settings.json" file
                ran <- using False file asset
                usedOutcome ran `shouldBe` Left (exitCodeOf ClientRefusal)
                pathIsSymbolicLink file `shouldReturn` True
                listDirectory directory `shouldReturn` ["singular.json"]
                (usedReceipt ran <> usedSaid ran) `shouldContain` "cannot be written"
        it "registry use: the new file is its owner's alone while a file of its owner's alone is replaced" $
            inScratch $ \directory file _ token -> do
                exe <- builtCommand
                BS.writeFile file (documentOf (object ["blueprint" .= T.replicate (8 * 1024 * 1024) "x"]))
                setFileMode file 0o600
                -- the run under the usual creation mask, and every other file of the folder looked at while it runs
                (_, _, _, running) <-
                    createProcess
                        (proc "/bin/sh" ["-c", "umask 022; exec \"$0\" registry use --state-token \"$1\" > /dev/null", exe, textOfValue token])
                            { cwd = Just directory
                            , env = Just [("HOME", directory)]
                            }
                let watch seen = do
                        ended <- getProcessExitCode running
                        others <- filter (/= "singular.json") <$> listDirectory directory
                        modes <- forM others $ \name -> try @IOException (modeOf (directory </> name))
                        let now = seen <> rights modes
                        maybe (watch (nub now)) (\code -> pure (code, nub now)) ended
                watch [] `shouldReturn` (ExitSuccess, [0o600])
                modeOf file `shouldReturn` 0o600
        it "registry use: a replaced file keeps its mode, and a new one has the mode any new file has" $
            inScratch $ \directory file asset _ -> do
                writeFile (directory </> "any") ""
                ordinary <- modeOf (directory </> "any")
                _ <- using False file asset
                modeOf file `shouldReturn` ordinary
                setFileMode file 0o640
                _ <- using True file otherAsset
                modeOf file `shouldReturn` 0o640
        it "a successful deploy records its state token and says so" $
            withDeploySettings $ \directory settings -> do
                (ran, out, said) <- deploySaying directory settings
                ran `shouldBe` Left ExitSuccess
                token <- maybe (fail "no state token in the receipt") pure (receiptValue "stateToken" out)
                settingsKeys (rdSettingsFile settings) `shouldReturn` [("state-token", token)]
                said `shouldContain` ("state token recorded in " <> rdSettingsFile settings)
                receiptValue "recordCommand" out `shouldBe` Nothing
        it "a deploy that stops after its creation was seen records the state token too" $ do
            (token, _) <- theRegistry
            stopped <- stopping noFaults (\_ -> pure ()) $ \_ runtime body -> do
                _ <- body (runOver runtime)
                throwIO (CommandFailure Partial "the run stopped after its last step" [])
            saidNotRecorded stopped `shouldBe` Nothing
            stoppedSaid stopped `shouldContain` "state token recorded in "
            stoppedSettings stopped `shouldBe` Just [("state-token", token)]
        it "a deploy whose creation is unknown writes nothing and gives the line that records it" $ do
            (token, _) <- theRegistry
            stopped <- stopping noFaults (\_ -> pure ()) $ \_ runtime body -> body (runOver (losingTheCreationsAnswer runtime))
            stoppedSettings stopped `shouldBe` Nothing
            let command = "ckeri registry use --state-token " <> textOfValue token
            stoppedSaid stopped `shouldContain` ("once ckeri status shows it, record it: " <> command)
            saidNotRecorded stopped `shouldSatisfy` maybe False (command `isInfixOf`)
        it "a deploy that made no registry writes nothing and gives no such line" $ do
            stopped <- stopping noFaults{rejectSubmissionAt = Just 3} (\_ -> pure ()) $ \_ runtime body -> listing runtime >>= body . runOver
            stoppedSettings stopped `shouldBe` Nothing
            stoppedSaid stopped `shouldSatisfy` (not . ("registry use" `isInfixOf`))
            saidNotRecorded stopped `shouldBe` Nothing
        it "a deploy leaves a file that names another registry, ends as it would have, and prints the line that replaces it" $
            withDeploySettings $ \directory settings -> do
                let file = rdSettingsFile settings
                    kept = B8.pack ("{\"state-token\": \"" <> T.unpack (renderStateToken otherAsset) <> "\"}")
                BS.writeFile file kept
                (ran, out, said) <- deploySaying directory settings
                ran `shouldBe` Left ExitSuccess
                BS.readFile file `shouldReturn` kept
                token <- maybe (fail "no state token in the receipt") (pure . textOfValue) (receiptValue "stateToken" out)
                let command = "ckeri registry use --state-token " <> token <> " --config " <> file <> " --replace"
                said `shouldContain` command
                said `shouldContain` T.unpack (renderStateToken otherAsset)
                receiptValue "recordCommand" out `shouldBe` Just (String (T.pack command))
        it "a deploy leaves a file that is not one JSON object, ends as it would have, and prints the line that records it" $
            withDeploySettings $ \directory settings -> do
                let file = rdSettingsFile settings
                BS.writeFile file "not json"
                (ran, out, said) <- deploySaying directory settings
                ran `shouldBe` Left ExitSuccess
                BS.readFile file `shouldReturn` "not json"
                said `shouldContain` "does not hold one JSON object"
                token <- maybe (fail "no state token in the receipt") (pure . textOfValue) (receiptValue "stateToken" out)
                let command = "ckeri registry use --state-token " <> token <> " --config " <> file
                said `shouldContain` command
                said `shouldSatisfy` (not . ("--replace" `isInfixOf`))
                receiptValue "recordCommand" out `shouldBe` Just (String (T.pack command))
        it "a settings file that cannot be written changes neither the deploy's status nor its outcome" $
            withDeploySettings $ \directory settings -> do
                let shut = directory </> "shut"
                createDirectory shut
                (ran, out, said) <- readOnlyWhile shut (deploySaying directory settings{rdSettingsFile = shut </> "singular.json"})
                ran `shouldBe` Left ExitSuccess
                receiptValue "outcome" out `shouldBe` Just "success"
                said `shouldContain` "cannot be written"
                listDirectory shut `shouldReturn` []
        it "a deploy that writes a bundle for another signer writes nothing and gives the line that records its token" $
            withDeploySettings $ \directory settings -> do
                chainRef <- newIORef (newChain walletOutputs)
                let watched = scripted noFaults chainRef
                    writer _ _ _ _ _ body = body (runOver watched{watchedRuntime = (watchedRuntime watched){rtStaged = True}})
                    external = settings{rdSigner = SignerExternal (T.pack (bech32Address walletAddress)) (directory </> "bundle")}
                ((ran, out), said) <- atATerminal (capturing stdout (try @ExitCode (runRegistryDeployWith writer external)))
                ran `shouldBe` Left ExitSuccess
                doesFileExist (rdSettingsFile settings) `shouldReturn` False
                said `shouldContain` "once ckeri status shows it, record it: ckeri registry use --state-token "
                receiptValue "recordCommand" out `shouldSatisfy` (/= Nothing)

    describe "a deployment that cannot begin" $ do
        it "stops before it asks the node anything when a file it would write is already there" $ do
            blueprintPath <- getEnv "KERI_ATTESTED_BLUEPRINT"
            withSystemTempDirectory "registry-command" $ \directory -> do
                chainRef <- newIORef (newChain walletOutputs)
                let settings = settingsIn blueprintPath directory
                    opener _ use = use (chainRuntime noFaults chainRef, walletAddress)
                BS.writeFile (directory </> "release-identity.json") "another deployment's"
                (outcome, _) <-
                    capturing stderr (try (runRegistryDeployWith (scriptedDeployWriter opener) settings))
                outcome `shouldBe` (Left (exitCodeOf ClientRefusal) :: Either ExitCode ())
                chain <- readIORef chainRef
                chainCalls chain `shouldBe` 0
                BS.readFile (directory </> "release-identity.json") >>= (`shouldBe` "another deployment's")
        it "stops before it asks the node anything when the directory of a file is missing" $ do
            blueprintPath <- getEnv "KERI_ATTESTED_BLUEPRINT"
            withSystemTempDirectory "registry-command" $ \directory -> do
                chainRef <- newIORef (newChain walletOutputs)
                let settings =
                        (settingsIn blueprintPath directory)
                            { rdReferenceRecordOut = Just (directory </> "absent" </> "reference-outputs.json")
                            }
                    opener _ use = use (chainRuntime noFaults chainRef, walletAddress)
                (outcome, _) <- capturing stderr (try (runRegistryDeployWith (scriptedDeployWriter opener) settings))
                outcome `shouldBe` (Left (exitCodeOf ClientRefusal) :: Either ExitCode ())
                chain <- readIORef chainRef
                chainCalls chain `shouldBe` 0
        it "stops before it asks the node anything when both files are given one destination, or a directory" $ do
            blueprintPath <- getEnv "KERI_ATTESTED_BLUEPRINT"
            withSystemTempDirectory "registry-command" $ \directory -> do
                let one = directory </> "both.json"
                    cases =
                        [ (settingsIn blueprintPath directory){rdReleaseIdentityOut = Just one, rdReferenceRecordOut = Just one}
                        , (settingsIn blueprintPath directory){rdReferenceRecordOut = Just directory}
                        ]
                forM_ cases $ \settings -> do
                    chainRef <- newIORef (newChain walletOutputs)
                    let opener _ use = use (chainRuntime noFaults chainRef, walletAddress)
                    (outcome, _) <- capturing stderr (try (runRegistryDeployWith (scriptedDeployWriter opener) settings))
                    outcome `shouldBe` (Left (exitCodeOf ClientRefusal) :: Either ExitCode ())
                    chain <- readIORef chainRef
                    chainCalls chain `shouldBe` 0
        it "stops before it asks the node anything when two names reach one destination" $ do
            blueprintPath <- getEnv "KERI_ATTESTED_BLUEPRINT"
            withSystemTempDirectory "registry-command" $ \directory -> do
                let out = directory </> "out"
                    alias = directory </> "alias"
                createDirectory out
                createSymbolicLink out alias
                chainRef <- newIORef (newChain walletOutputs)
                let settings =
                        (settingsIn blueprintPath directory)
                            { rdReleaseIdentityOut = Just (out </> "result.json")
                            , rdReferenceRecordOut = Just (alias </> "result.json")
                            }
                    opener _ use = use (chainRuntime noFaults chainRef, walletAddress)
                (outcome, _) <- capturing stderr (try (runRegistryDeployWith (scriptedDeployWriter opener) settings))
                outcome `shouldBe` (Left (exitCodeOf ClientRefusal) :: Either ExitCode ())
                chain <- readIORef chainRef
                chainCalls chain `shouldBe` 0
                listDirectory out `shouldReturn` []
        it "stops before it asks the node anything when the directory of a file cannot be written in" $ do
            blueprintPath <- getEnv "KERI_ATTESTED_BLUEPRINT"
            root <- (== 0) <$> getEffectiveUserID
            if root
                then pendingWith "a superuser can create files in a read-only directory"
                else withSystemTempDirectory "registry-command" $ \directory -> do
                    let readOnly = directory </> "read-only"
                        settings = (settingsIn blueprintPath directory){rdReferenceRecordOut = Just (readOnly </> "reference-outputs.json")}
                    createDirectory readOnly
                    setFileMode readOnly 0o555
                    chainRef <- newIORef (newChain walletOutputs)
                    let opener _ use = use (chainRuntime noFaults chainRef, walletAddress)
                    (outcome, err) <-
                        capturing stdout (try (runRegistryDeployWith (scriptedDeployWriter opener) settings))
                            `finally` setFileMode readOnly 0o755
                    outcome `shouldBe` (Left (exitCodeOf ClientRefusal) :: Either ExitCode ())
                    err `shouldSatisfy` ("directory-not-writable" `isInfixOf`)
                    chain <- readIORef chainRef
                    chainCalls chain `shouldBe` 0
    describe "a deployment that stops" $ do
        it "names the ledger refusal of the write, leaves exactly the transactions that landed on the chain, writes no file and exits with the ledger refusal's class" $ do
            blueprintPath <- getEnv "KERI_ATTESTED_BLUEPRINT"
            withSystemTempDirectory "registry-command" $ \directory -> do
                chainRef <- newIORef (newChain walletOutputs)
                let settings = settingsIn blueprintPath directory
                    faults = noFaults{rejectSubmissionAt = Just 2}
                    opener _ use = use (chainRuntime faults chainRef, walletAddress)
                ((outcome, out), _) <-
                    capturing stderr (capturing stdout (try (runRegistryDeployWith (scriptedDeployWriter opener) settings)))
                outcome `shouldBe` (Left (exitCodeOf LedgerRefusal) :: Either ExitCode ())
                chain <- readIORef chainRef
                let landedIds = reverse (map (T.unpack . renderTransactionId . transactionId) (chainAccepted chain))
                length landedIds `shouldBe` 2
                -- the refused third transaction is the one more submission, and none follows it
                chainSubmissions chain `shouldBe` 3
                -- the write's own classification of a definite ledger rejection, as Singular's submit core words it, for the step that was refused
                out `shouldSatisfy` ((renderStep (currentSteps !! 2) <> " refused by the provider for the ledger, whose answer names no failure known to ckeri") `isInfixOf`)
                out `shouldSatisfy` ("the node refuses this transaction" `isInfixOf`)
                listDirectory directory `shouldBe'` []

    describe "a deployment run again with a key file" $ do
        let keyRun blueprintPath chainRef directory faults =
                stoppedOver blueprintPath chainRef (scripted faults chainRef) (\watched body -> body (runOver watched)) (settingsIn blueprintPath directory)
            heldOf first = [(renderStep step, T.unpack txid <> "#0") | (step, txid) <- zip currentSteps (stoppedAccepted first)]
            usedLine (step, reference) = "already on the chain, used: " <> step <> " " <> reference
            fieldOf name run = case eitherDecodeStrict (B8.pack (stoppedReceipt run)) of
                Right (Object fields) -> KeyMap.lookup name fields
                _ -> Nothing
            usedEntries held = toJSON [object ["step" .= step, "output" .= reference] | (step, reference) <- held]
        it "names, on the screen and in the receipt, each publication it uses instead of sending, with no fee" $ do
            blueprintPath <- getEnv "KERI_ATTESTED_BLUEPRINT"
            withSystemTempDirectory "registry-command" $ \directory -> do
                chainRef <- newIORef (newChain walletOutputs)
                first <- keyRun blueprintPath chainRef directory noFaults{rejectSubmissionAt = Just 3}
                length (stoppedAccepted first) `shouldBe` 3
                again <- keyRun blueprintPath chainRef directory noFaults
                stoppedOutcome again `shouldBe` Left ExitSuccess
                receiptList "steps" (stoppedReceipt again) `shouldBe` Just (map renderStep (drop 3 currentSteps))
                receiptList "transactions" (stoppedReceipt again) `shouldBe` Just (map T.unpack (drop 3 (stoppedAccepted again)))
                fieldOf "alreadyPublished" again `shouldBe` Just (usedEntries (heldOf first))
                mapM_ (\held -> stoppedSaid again `shouldContain` usedLine held) (heldOf first)
                stoppedSaid again `shouldContain` keepUnspent
                fieldOf "alreadyPublished" first `shouldBe` Nothing
                stoppedSaid first `shouldSatisfy` (not . ("already on the chain" `isInfixOf`))
                stoppedSaid first `shouldSatisfy` (not . ("keep these outputs" `isInfixOf`))
        it "says what it uses, and what spending it would do, before it submits anything" $ do
            blueprintPath <- getEnv "KERI_ATTESTED_BLUEPRINT"
            withSystemTempDirectory "registry-command" $ \directory -> do
                chainRef <- newIORef (newChain walletOutputs)
                nothingReused <- keyRun blueprintPath chainRef directory noFaults{rejectSubmissionAt = Just 3}
                stoppedSaid nothingReused `shouldNotContain` "already on the chain, used"
                stoppedSaid nothingReused `shouldNotContain` "keep these outputs unspent"
                let watched = scripted noFaults chainRef
                    base = watchedRuntime watched
                    submitting name tx = hPutStrLn stderr "submitting now" >> hFlush stderr >> rtSettle base name tx
                run <- stoppedOver blueprintPath chainRef watched{watchedRuntime = base{rtSettle = submitting}} (\over body -> body (runOver over)) (settingsIn blueprintPath directory)
                let (before, after) = T.breakOn "submitting now" (T.pack (stoppedSaid run))
                after `shouldSatisfy` (not . T.null)
                T.unpack before `shouldContain` "already on the chain, used: publish-booking-attestation "
                T.unpack before `shouldContain` keepUnspent
        it "says the same of a run that stops after using them, and counts only the transactions of its own" $ do
            blueprintPath <- getEnv "KERI_ATTESTED_BLUEPRINT"
            withSystemTempDirectory "registry-command" $ \directory -> do
                chainRef <- newIORef (newChain walletOutputs)
                first <- keyRun blueprintPath chainRef directory noFaults{rejectSubmissionAt = Just 3}
                -- the first run made four submissions, the last refused; this one lands two and is refused on its third
                again <- stoppedOver blueprintPath chainRef (scripted noFaults{rejectSubmissionAt = Just 6} chainRef) (\over body -> listing over >>= body . runOver) (settingsIn blueprintPath directory)
                stoppedOutcome again `shouldBe` Left (exitCodeOf LedgerRefusal)
                fieldOf "alreadyPublished" again `shouldBe` Just (usedEntries (heldOf first))
                mapM_ (\held -> stoppedSaid again `shouldContain` usedLine held) (heldOf first)
                stoppedSaid again `shouldContain` keepUnspent
                stoppedSaid again `shouldContain` "2 of its 7 transactions are on the chain"
                stoppedSaid again `shouldContain` "the same command can be typed again: it uses the scripts this wallet already published and publishes only the others"
                stoppedSaid again `shouldSatisfy` (not . ("publishes everything anew" `isInfixOf`))
        it "says a seed made alone spent its fee, and counts as tied up only what was published" $ do
            blueprintPath <- getEnv "KERI_ATTESTED_BLUEPRINT"
            forM_
                [ (0 :: Int, "1 of its 4 transactions is on the chain: its fee is spent, and the output it made stays in the wallet")
                , (1, "2 of its 4 transactions are on the chain: their fees are spent, and the ada in a script they published is tied up")
                , (2, "3 of its 4 transactions are on the chain: their fees are spent, and the ada in the scripts they published is tied up")
                ]
                $ \(published, said) -> withSystemTempDirectory "registry-command" $ \directory -> withSystemTempDirectory "registry-command" $ \next -> do
                    chainRef <- newIORef (newChain walletOutputs)
                    _ <- keyRun blueprintPath chainRef directory noFaults
                    -- the wallet as a run can leave it: what it published, and one other output
                    let carriesScript out = out ^. referenceScriptTxOutL /= SNothing
                        keepOne chain =
                            let (scripts, rest) = Map.partition carriesScript (chainOutputs chain)
                                largest = last (sortOn ((^. coinTxOutL) . snd) [held | held@(_, out) <- Map.toList rest, out ^. addrTxOutL == walletAddress])
                             in chain{chainOutputs = uncurry Map.insert largest scripts}
                    modifyIORef' chainRef keepOne
                    submitted <- chainSubmissions <$> readIORef chainRef
                    stopped <- stoppedOver blueprintPath chainRef (scripted noFaults{rejectSubmissionAt = Just (submitted + 1 + published)} chainRef) (\over body -> listing over >>= body . runOver) (settingsIn blueprintPath next)
                    (stoppedReceipt stopped, stoppedSaid stopped) `shouldSatisfy` ((said `isInfixOf`) . snd)
                    stoppedOutcome stopped `shouldBe` Left (exitCodeOf LedgerRefusal)
                    when (published == 0) $ stoppedSaid stopped `shouldNotContain` "tied up"
        it "says to leave the seed unspent where a script of it is on the chain and the command can be typed again" $ do
            blueprintPath <- getEnv "KERI_ATTESTED_BLUEPRINT"
            -- the change policy, derived from the seed, is the seventh publication
            forM_ [(6, False), (7, True), (9, True)] $ \(published, said) ->
                withSystemTempDirectory "registry-command" $ \directory -> do
                    chainRef <- newIORef (newChain walletOutputs)
                    stopped <- stoppedOver blueprintPath chainRef (scripted noFaults{rejectSubmissionAt = Just published} chainRef) (\over body -> listing over >>= body . runOver) (settingsIn blueprintPath directory)
                    stoppedSaid stopped `shouldContain` "the same command can be typed again"
                    (published, leaveSeed `isInfixOf` stoppedSaid stopped) `shouldBe` (published, said)
        it "says it of a run that used a script of the seed and stopped" $ do
            blueprintPath <- getEnv "KERI_ATTESTED_BLUEPRINT"
            withSystemTempDirectory "registry-command" $ \directory -> do
                chainRef <- newIORef (newChain walletOutputs)
                _ <- keyRun blueprintPath chainRef directory noFaults{rejectSubmissionAt = Just 7}
                -- the first run made eight submissions, the last refused; this one lands one and is refused on the next
                again <- keyRun blueprintPath chainRef directory noFaults{rejectSubmissionAt = Just 9}
                stoppedSaid again `shouldContain` leaveSeed
        it "does not say it of a run signed from a vault, which publishes everything anew" $ do
            vault <- stoppingVault noFaults{rejectSubmissionAt = Just 8} (\_ over body -> listing over >>= body . runOver)
            stoppedSaid vault `shouldContain` "8 of its 10 transactions are on the chain"
            stoppedSaid vault `shouldSatisfy` (not . (leaveSeed `isInfixOf`))
        it "says what the creation lacks where only the seed is left, names the seed and sends nothing" $ do
            blueprintPath <- getEnv "KERI_ATTESTED_BLUEPRINT"
            withSystemTempDirectory "registry-command" $ \directory -> do
                chainRef <- newIORef (newChain walletOutputs)
                first <- keyRun blueprintPath chainRef directory noFaults{rejectSubmissionAt = Just 9}
                let kept ref out = ref == expectedSeedIn || out ^. referenceScriptTxOutL /= SNothing
                modifyIORef' chainRef (\chain -> chain{chainOutputs = Map.filterWithKey kept (chainOutputs chain)})
                again <- keyRun blueprintPath chainRef directory noFaults
                stoppedOutcome again `shouldBe` Left (exitCodeOf ClientRefusal)
                stoppedAccepted again `shouldBe` stoppedAccepted first
                stoppedReceipt again
                    `shouldContain` ("funds-below-requirement: only the creation of the registry is left to send, and what the wallet holds beside its seed " <> seedName <> ", 0 lovelace, cannot pay its fee and collateral; send the wallet an output of lovelace alone and run the command again, leaving the seed unspent")
        it "is not what a run signed from a vault does: it publishes everything, over the same chain, and names nothing as used" $ do
            blueprintPath <- getEnv "KERI_ATTESTED_BLUEPRINT"
            withSystemTempDirectory "registry-command" $ \directory -> do
                chainRef <- newIORef (newChain walletOutputs)
                _ <- keyRun blueprintPath chainRef directory noFaults{rejectSubmissionAt = Just 3}
                vault <- sealed rightPassphrase keyA >>= vaultFileIn directory
                let watched = scripted noFaults chainRef
                    staged = watched{watchedRuntime = (watchedRuntime watched){rtStaged = True}}
                run <-
                    descriptorHolding rightPassphrase >>= \fd ->
                        stoppedOver blueprintPath chainRef staged (\over body -> body (runOver over)) (settingsIn blueprintPath directory){rdSigner = SignerVault vault (Just fd) Nothing Nothing}
                stoppedOutcome run `shouldBe` Left ExitSuccess
                receiptList "steps" (stoppedReceipt run) `shouldBe` Just (map renderStep currentSteps)
                fieldOf "alreadyPublished" run `shouldBe` Nothing
                stoppedSaid run `shouldSatisfy` (not . ("already on the chain" `isInfixOf`))

    describe "what a stopped deployment tells" $ do
        it "names the seed spent before the genesis and the transactions that landed" $ do
            let seedRef = OutputReference (BS.replicate 32 0xa3) 4
                seedSpent =
                    DeployFailure
                        { failureLanded = [Landed PublishAttestation (transactionIdOf 1) 170_000 5_000_000 0 Nothing]
                        , failureStoppedAt = Just CreateRegistry
                        , failureNotLanded = drop 1 allSteps
                        , failureCause = SeedSpent seedRef
                        }
                text = unlines (renderFailure False seedSpent)
            text `shouldSatisfy` (("landed: publish-booking-attestation " <> hexOf 1) `isInfixOf`)
            text `shouldSatisfy` ("stopped at: create-registry" `isInfixOf`)
            text `shouldSatisfy` ("not landed: create-registry" `isInfixOf`)
            text `shouldSatisfy` (("seed-spent: the registry's seed " <> concat (replicate 32 "a3") <> "#4 was spent") `isInfixOf`)
        it "tells, when the command runs, which seed was spent and what landed before" $ do
            blueprintPath <- getEnv "KERI_ATTESTED_BLUEPRINT"
            withSystemTempDirectory "registry-command" $ \directory -> do
                chainRef <- newIORef (newChain walletOutputs)
                let spendSeed accepted chain
                        | accepted == 2 = chain{chainOutputs = Map.delete expectedSeedIn (chainOutputs chain)}
                        | otherwise = chain
                    opener _ use = use (chainRuntime noFaults{afterAccepted = spendSeed} chainRef, walletAddress)
                    settings = settingsIn blueprintPath directory
                (outcome, out) <- capturing stdout (try (runRegistryDeployWith (scriptedDeployWriter opener) settings))
                outcome `shouldBe` (Left (exitCodeOf ClientRefusal) :: Either ExitCode ())
                chain <- readIORef chainRef
                let landedIds = reverse (map (T.unpack . renderTransactionId . transactionId) (chainAccepted chain))
                length landedIds `shouldBe` (length currentSteps - 1)
                out `shouldSatisfy` (("seed-spent: the registry's seed " <> concat (replicate 32 "a3") <> "#4 was spent before the genesis") `isInfixOf`)
                sequence_
                    [ out `shouldSatisfy` (("landed: " <> renderStep step <> " " <> txid) `isInfixOf`)
                    | (step, txid) <- zip currentSteps landedIds
                    ]
                out `shouldSatisfy` ("not landed: create-registry" `isInfixOf`)
                listDirectory directory `shouldBe'` []
        it "says of the same stop in a run signed from a vault that what it built was not sent, and never that it landed" $ do
            blueprintPath <- getEnv "KERI_ATTESTED_BLUEPRINT"
            withSystemTempDirectory "registry-command" $ \directory -> do
                vault <- sealed rightPassphrase keyA >>= vaultFileIn directory
                chainRef <- newIORef (newChain walletOutputs)
                let spendSeed accepted chain
                        | accepted == 2 = chain{chainOutputs = Map.delete expectedSeedIn (chainOutputs chain)}
                        | otherwise = chain
                    base = chainRuntime noFaults{afterAccepted = spendSeed} chainRef
                    runtime = base{rtStaged = True, rtSettle = settleByScript (rtTransactions base)}
                    writer :: DeployWriter
                    writer _ _ _ _ _ body = body DeployRun{deployReconciled = Null, deployRuntime = runtime, deployPayer = walletAddress}
                ((outcome, out), said) <-
                    descriptorHolding rightPassphrase >>= \fd ->
                        atATerminal (capturing stdout (try @ExitCode (runRegistryDeployWith writer (settingsIn blueprintPath directory){rdSigner = SignerVault vault (Just fd) Nothing Nothing})))
                outcome `shouldBe` Left (exitCodeOf ClientRefusal)
                out `shouldSatisfy` ("seed-spent: the registry's seed " `isInfixOf`)
                out `shouldSatisfy` ("nothing of this run was sent, so none of it is on the chain" `isInfixOf`)
                -- the receipt is JSON, so a line of its reason ends with the two characters \n
                sequence_
                    [ out `shouldSatisfy` (("built, not sent: " <> renderStep step <> "\\n") `isInfixOf`)
                    | step <- take (length currentSteps - 1) currentSteps
                    ]
                out `shouldSatisfy` ("stopped at: create-registry" `isInfixOf`)
                out `shouldSatisfy` ("not built: create-registry" `isInfixOf`)
                out `shouldSatisfy` (not . ("landed" `isInfixOf`))
                -- nor does the terminal count them as transactions of a deploy
                said `shouldSatisfy` (not . ("this deploy stopped" `isInfixOf`))
                said `shouldSatisfy` (not . ("of its 10 transactions" `isInfixOf`))
  where
    shouldBe' action expected = action >>= (`shouldBe` expected)
    transactionIdOf n = TxId (unsafeMakeSafeHash (fromJust (hashFromBytes (BS.replicate 32 n))))
    hexOf n = T.unpack (renderTransactionId (transactionIdOf n))

{- | A deploy run whole over a chain of its own, at a terminal, with a write the example gives: how it ended, the receipt it printed, what it
said on standard error, and the transactions the chain accepted.
-}
data Stopped = Stopped
    { stoppedOutcome :: Either ExitCode ()
    , stoppedReceipt :: String
    , stoppedSaid :: String
    , stoppedAccepted :: [T.Text]
    , stoppedBlueprint :: FilePath
    , stoppedSettings :: Maybe [(String, Value)]
    -- ^ the keys of the settings file after the run, when there is one
    }

-- | The runtime a write is given, with the chain behind it, so that an example can read which transaction was the creation.
data Watched = Watched
    { watchedRuntime :: RegistryRuntime
    , watchedChain :: IORef Chain
    }

type StoppingWrite = FilePath -> Watched -> (DeployRun -> IO Value) -> IO Value

scripted :: Faults -> IORef Chain -> Watched
scripted faults chainRef =
    let base = chainRuntime faults chainRef
     in Watched base{rtSettle = settleByScript (rtTransactions base)} chainRef

runOver :: Watched -> DeployRun
runOver watched = DeployRun{deployReconciled = Null, deployRuntime = watchedRuntime watched, deployPayer = walletAddress}

stopping :: Faults -> (FilePath -> IO ()) -> StoppingWrite -> IO Stopped
stopping faults prepare write = do
    blueprintPath <- getEnv "KERI_ATTESTED_BLUEPRINT"
    withSystemTempDirectory "registry-command" $ \directory -> do
        prepare directory
        chainRef <- newIORef (newChain walletOutputs)
        stoppedOver blueprintPath chainRef (scripted faults chainRef) (write directory) (settingsIn blueprintPath directory)

-- | The same for a deploy signed from a vault, whose run stages its bodies and sends them at the end.
stoppingVault :: Faults -> StoppingWrite -> IO Stopped
stoppingVault faults write = do
    blueprintPath <- getEnv "KERI_ATTESTED_BLUEPRINT"
    withSystemTempDirectory "registry-command" $ \directory -> do
        vault <- sealed rightPassphrase keyA >>= vaultFileIn directory
        chainRef <- newIORef (newChain walletOutputs)
        let watched = scripted faults chainRef
            staged = watched{watchedRuntime = (watchedRuntime watched){rtStaged = True}}
        descriptorHolding rightPassphrase >>= \fd ->
            stoppedOver blueprintPath chainRef staged (write directory) (settingsIn blueprintPath directory){rdSigner = SignerVault vault (Just fd) Nothing Nothing}

stoppedOver :: FilePath -> IORef Chain -> Watched -> (Watched -> (DeployRun -> IO Value) -> IO Value) -> RegistryDeploySettings -> IO Stopped
stoppedOver blueprintPath chainRef watched write settings = do
    let writer :: DeployWriter
        writer _ _ _ _ _ = write watched
    ((outcome, out), said) <- atATerminal (capturing stdout (try @ExitCode (runRegistryDeployWith writer settings)))
    accepted <- map (renderTransactionId . transactionId) . reverse . chainAccepted <$> readIORef chainRef
    recorded <- doesFileExist (rdSettingsFile settings) >>= \there -> if there then Just <$> settingsKeys (rdSettingsFile settings) else pure Nothing
    pure (Stopped outcome out said accepted blueprintPath recorded)

-- | The creation's transaction: the last one the chain accepted.
lastOf :: Chain -> T.Text
lastOf = foldr (const . renderTransactionId . transactionId) (error "the chain accepted nothing") . chainAccepted

-- | The submissions of a vault's batch of ten, every publication sent and the creation as said.
ofBatch :: T.Text -> T.Text -> [Value]
ofBatch creation how =
    [object ["identity" .= ("publication-" <> show n), "how" .= ("sent" :: T.Text)] | n <- [1 .. 9 :: Int]]
        <> [object ["identity" .= creation, "how" .= how]]

-- | The answer to the creation's submission lost after the node took it, as Singular's submit core says it and journals it.
losingTheCreationsAnswer :: Watched -> Watched
losingTheCreationsAnswer watched =
    watched{watchedRuntime = base{rtSettle = settle}}
  where
    base = watchedRuntime watched
    settle name tx
        | name /= "create-registry" = rtSettle base name tx
        | otherwise = do
            _ <- rtSettle base name tx
            let sent = renderTransactionId (transactionId tx)
            throwIO (CommandFailure Partial ("no answer from the node for " <> T.unpack sent <> "; it may or may not have been accepted") [("submissions", toJSON [object ["step" .= name, "tx" .= sent, "case" .= ("unknown" :: T.Text), "observed" .= False]])])

{- | The same runtime whose failures list the run's submissions as a run signed with a key file journals them: each settled one included,
the one the node refused rejected.
-}
listing :: Watched -> IO Watched
listing watched = do
    rows <- newIORef []
    let base = watchedRuntime watched
        settle name tx = do
            let sent = renderTransactionId (transactionId tx)
                row met = object ["step" .= name, "tx" .= sent, "case" .= (met :: T.Text)]
            try (rtSettle base name tx) >>= \case
                Right left -> modifyIORef' rows (<> [row "included"]) >> pure left
                Left (CommandFailure class' why _) -> do
                    listed <- readIORef rows
                    throwIO (CommandFailure class' why [("submissions", toJSON (listed <> [row "rejected"]))])
    pure watched{watchedRuntime = base{rtSettle = settle}}

-- | No block takes the creation before its window closes, and a fresh view shows an input of it unspent.
closingOnTheCreation :: Watched -> Watched
closingOnTheCreation watched =
    watched{watchedRuntime = base{rtSettle = settle}}
  where
    base = watchedRuntime watched
    settle name tx
        | name /= "create-registry" = rtSettle base name tx
        | otherwise = do
            let sent = renderTransactionId (transactionId tx)
                row = object ["step" .= name, "tx" .= sent, "case" .= ("timeout" :: T.Text), "observed" .= False]
            throwIO (CommandFailure Timeout "no block took it in time" [("transaction", toJSON sent), ("shown-off-chain", toJSON True), ("submissions", toJSON [row])])

-- | The state token and address a successful deploy over the same wallet prints: what a stopped one must name.
theRegistry :: IO (Value, Value)
theRegistry = do
    blueprintPath <- getEnv "KERI_ATTESTED_BLUEPRINT"
    withSystemTempDirectory "registry-command" $ \directory -> do
        (ran, out) <- deployIn directory (settingsIn blueprintPath directory)
        ran `shouldBe` Left ExitSuccess
        maybe (fail "a successful deploy names no registry") pure ((,) <$> receiptValue "stateToken" out <*> receiptValue "registry" out)

-- | The receipt's line that records the registry of a stopped run, when it gives one.
saidNotRecorded :: Stopped -> Maybe String
saidNotRecorded stopped = textOfValue <$> receiptValue "recordCommand" (stoppedReceipt stopped)

-- | The keys a settings file holds, in order, each with its value.
settingsKeys :: FilePath -> IO [(String, Value)]
settingsKeys file =
    BS.readFile file >>= \bytes -> case eitherDecodeStrict bytes of
        Right (Object keys) -> pure (sortOn fst [(Key.toString key, value) | (key, value) <- KeyMap.toList keys])
        other -> fail ("not one JSON object: " <> show (other :: Either String Value))

otherAsset :: Asset
otherAsset = either (error . T.unpack) id (parseStateToken (T.pack (replicate 56 'b' <> "." <> replicate 64 'c')))

addressOf :: Asset -> IO String
addressOf asset = maybe (fail "the test network has no registry address") (pure . T.unpack) (renderRegistryAddress 42 asset)

-- | A word each for the user, the password, the query and the fragment of an invented address.
addressMarkers :: [String]
addressMarkers = ["user-secret", "password-secret", "query-secret", "fragment-secret"]

{- | Invented addresses given where a settings file is asked for: with a scheme and without, with white space in a part a path reads as a folder, and with the
scheme spelled as a person might paste it.
-}
addressForms :: [(String, String)]
addressForms =
    [ ("a full address", "https://" <> user <> "@host.invalid/settings?" <> rest)
    , ("an address with no scheme", user <> "@host.invalid/settings?" <> rest)
    , ("a space in a folder", "https://" <> user <> "@host.invalid/a folder ?" <> rest <> "/settings.json")
    , ("a new line in a folder", "https://" <> user <> "@host.invalid/a folder\n?" <> rest <> "/settings.json")
    , ("a space before an upper-case scheme", " HTTPS://" <> user <> "@host.invalid/settings?" <> rest)
    , ("a slash in the password", "https://" <> user <> "/word@host.invalid?" <> rest)
    ]
  where
    user = "user-secret:password-secret"
    rest = "key=query-secret#fragment-secret"

-- | The first of those forms: an address as it is pasted.
fullAddress :: String
fullAddress = "https://user-secret:password-secret@host.invalid/settings?key=query-secret#fragment-secret"

-- | Every command line of ckeri that reads a settings file, and whether it takes the file by @--config@.
commandsReadingSettings :: [([String], Bool)]
commandsReadingSettings =
    [(line, True) | line <- [["status"], ["checkpoint"]] <> [["registry", verb] | verb <- registryVerbs] <> [["attestation", verb] | verb <- ["publish", "mint", "read", "burn"]]]
        <> [(line, False) | line <- ["wallet"] : [["wallet", verb] | verb <- ["seal", "sign-tx", "bundle", "create", "address", "local-overlay", "sign", "submit", "send", "balance"]]]
  where
    registryVerbs = ["deploy", "register", "advance", "lift", "fold", "return", "overlay", "rules-package", "use"]

-- | Where a settings file's name comes from: the line, the variable, or a link that leads to it.
data NamePlace = ByFlag | ByVariable | ByLink | ByLinkFromVariable | ByDefaultLink | ByTwoLinks
    deriving stock (Show, Eq, Enum, Bounded)

-- | What the run would have come to, had the name been taken.
data NameOutcome = UseRecords | UseAlreadyThere | UseAnother | UseCannotWrite | UseHeld | DeployRecords | DeployStops | DeployUnknown | DeploySignsElsewhere
    deriving stock (Show, Eq, Ord, Enum, Bounded)

-- | A folder and everything in it: each file with its bytes and each link with where it leads.
snapshotOf :: FilePath -> IO [(FilePath, String)]
snapshotOf root = concat <$> (listDirectory root >>= mapM entry . sort)
  where
    entry name = do
        let path = root </> name
        linked <- pathIsSymbolicLink path
        folder <- doesDirectoryExist path
        if linked
            then pure [(path, "a link")]
            else
                if folder
                    then ((path, "a folder") :) <$> snapshotOf path
                    else (\bytes -> [(path, B8.unpack bytes)]) <$> BS.readFile path

-- | An action with @SINGULAR_CONFIG@ as given, and as it was before again after.
withSettingsVariable :: Maybe String -> IO a -> IO a
withSettingsVariable value action = do
    before <- lookupEnv "SINGULAR_CONFIG"
    let set = maybe (unsetEnv "SINGULAR_CONFIG") (setEnv "SINGULAR_CONFIG")
    bracket_ (set value) (set before) action

-- | The line of a deploy over test doubles, its signer the test key, with what the example adds.
deployLineWith :: [String] -> IO [String]
deployLineWith more = do
    blueprint <- getEnv "KERI_ATTESTED_BLUEPRINT"
    key <- makeAbsolute testKeyFile
    pure $
        ["registry", "deploy", "--blueprint", blueprint, "--koios-url", "http://koios.invalid", "--network-magic", "42", "--signing-key", key]
            <> ["--registration-cost", "1000000", "--minimum-tip", "500000", "--process-time", "90000", "--booking-width", "5000", "--max-equivocators", "1"]
            <> more

{- | Run a line as the command reads and runs it, over test doubles for the chain, at a terminal: whether the writer of a deploy was entered, and
everything that was said, the refusal of a line that was not read among it.
-}
runSaying :: NameOutcome -> [String] -> IO (Bool, String)
runSaying outcome line =
    parseInstructionsFor line >>= \case
        Left refused -> pure (False, show refused)
        Right instructions -> do
            entered <- newIORef False
            chainRef <- newIORef (newChain walletOutputs)
            let writer :: DeployWriter
                writer _ _ _ _ _ body = do
                    writeIORef entered True
                    let faults = case outcome of
                            DeployUnknown -> noFaults{failObservationAt = Just 10}
                            _ -> noFaults
                    answered <- body (runOver (scripted faults chainRef))
                    case outcome of
                        DeployStops -> throwIO (CommandFailure Partial "the run stopped after its last step" [])
                        _ -> pure answered
            command <- case instructions of
                RegistryUse settings -> pure (runRegistryUse settings)
                RegistryDeploy settings -> pure (runRegistryDeployWith writer settings)
                _ -> fail "the line was taken for another command"
            ((_, out), said) <- atATerminal (capturing stdout (try @ExitCode command))
            (,out <> said) <$> readIORef entered

{- | One cell of the table: the address as the settings file's name, from one place, before one outcome. What is wrong with what the command did, if
anything is.
-}
refusedName :: Value -> (String, String) -> NamePlace -> NameOutcome -> IO [String]
refusedName token (form, name) place outcome =
    withSystemTempDirectory "registry-name" $ \directory -> withCurrentDirectory directory $ do
        -- what the run would find at the name, were it taken
        let schemeless = form == "an address with no scheme"
        unless (outcome == UseCannotWrite || schemeless) $ createDirectoryIfMissing True (takeDirectory (directory </> name))
        let holds value = BS.writeFile (directory </> name) (B8.pack ("{\"state-token\": \"" <> value <> "\"}"))
        unless schemeless $ case outcome of
            UseAlreadyThere -> holds (textOfValue token)
            UseAnother -> holds (T.unpack (renderStateToken otherAsset))
            UseHeld -> BS.writeFile (directory </> name <> ".ckeri-writing") ""
            -- a deploy reads the settings file it is given, so the run has one to read
            _ | outcome >= DeployRecords -> BS.writeFile (directory </> name) "{}"
            _ -> pure ()
        (flags, variable, sentence) <- case place of
            ByFlag -> pure (["--config", name], Nothing, "--config names an address, not a settings file")
            ByVariable -> pure ([], Just name, "SINGULAR_CONFIG names an address, not a settings file")
            ByLink -> linked "link.json" name (["--config", "link.json"], Nothing)
            ByLinkFromVariable -> linked "link.json" name ([], Just "link.json")
            ByDefaultLink -> linked "singular.json" name ([], Nothing)
            ByTwoLinks -> createSymbolicLink name "second.json" >> linked "link.json" "second.json" (["--config", "link.json"], Nothing)
        signer <- case outcome of
            DeploySignsElsewhere -> pure ["--wallet-address", bech32Address walletAddress, "--bundle", directory </> "bundle"]
            _ -> pure []
        line <-
            if outcome >= DeployRecords
                then deployLineWith (signer <> flags)
                else pure (["registry", "use", "--state-token", textOfValue token] <> flags)
        before <- snapshotOf directory
        (entered, said) <- withSettingsVariable variable (runSaying outcome line)
        after <- snapshotOf directory
        let cell = form <> ", " <> show place <> ", " <> show outcome <> ": "
        pure . map (cell <>) $
            ["says a part of the address" | any (`isInfixOf` said) addressMarkers]
                <> ["does not refuse in its sentence" | not (sentence `isInfixOf` said)]
                <> ["entered the deployment" | entered]
                <> ["changed the folder" | before /= after]
  where
    linked link target (flags, variable) = do
        createSymbolicLink target link
        pure (flags, variable, link <> " is a link that leads to an address")

-- | A scratch folder, the settings file's path in it, and the registry a successful deploy names, as the asset and as printed.
inScratch :: (FilePath -> FilePath -> Asset -> Value -> IO a) -> IO a
inScratch use = do
    (token, _) <- theRegistry
    asset <- either (fail . T.unpack) pure (parseStateToken (T.pack (textOfValue token)))
    withSystemTempDirectory "registry-use" $ \directory -> use directory (directory </> "singular.json") asset token

-- | The built command the runner names, run as @ckeri registry use@ in a folder, with what the example adds to its environment.
useProcess :: FilePath -> FilePath -> [(String, String)] -> [String] -> CreateProcess
useProcess exe directory variables args =
    (proc exe (["registry", "use"] <> args)){cwd = Just directory, env = Just (("HOME", directory) : variables)}

builtCommand :: IO FilePath
builtCommand = lookupEnv "KERI_CKERI_EXE" >>= maybe (fail "KERI_CKERI_EXE names the built ckeri these examples run, and it is not set") pure

-- | The permission bits of a file.
modeOf :: FilePath -> IO FileMode
modeOf path = intersectFileModes 0o7777 . fileMode <$> getFileStatus path

-- | How @ckeri registry use@ ended, the receipt it printed and what it said on standard error, at a terminal.
data Used = Used
    { usedOutcome :: Either ExitCode ()
    , usedReceipt :: String
    , usedSaid :: String
    }

using :: Bool -> FilePath -> Asset -> IO Used
using replace file asset = do
    ((ran, out), said) <- atATerminal (capturing stdout (try @ExitCode (runRegistryUse (RegistryUseSettings asset file replace))))
    -- a command that ends in success exits as one that answers
    pure (Used (if ran == Left ExitSuccess then Right () else ran) out said)

withDeploySettings :: (FilePath -> RegistryDeploySettings -> IO a) -> IO a
withDeploySettings use = do
    blueprintPath <- getEnv "KERI_ATTESTED_BLUEPRINT"
    withSystemTempDirectory "registry-command" $ \directory -> use directory (settingsIn blueprintPath directory)

-- | A deploy that runs whole over a chain of its own, at a terminal: how it ended, its receipt and what it said on standard error.
deploySaying :: FilePath -> RegistryDeploySettings -> IO (Either ExitCode (), String, String)
deploySaying _ settings = do
    chainRef <- newIORef (newChain walletOutputs)
    let writer _ _ _ _ _ body = body (runOver (scripted noFaults chainRef))
    ((ran, out), said) <- atATerminal (capturing stdout (try @ExitCode (runRegistryDeployWith writer settings)))
    pure (ran, out, said)

-- | The action while the folder cannot be written to.
readOnlyWhile :: FilePath -> IO a -> IO a
readOnlyWhile directory action = do
    before <- getPermissions directory
    bracket_ (setPermissions directory before{writable = False}) (setPermissions directory before) action

statusLine :: FilePath -> Value -> String
statusLine blueprintPath token =
    "ckeri status --koios-url http://koios.invalid --network-magic 42 --blueprint " <> blueprintPath <> " --state-token " <> textOfValue token <> " --aid AID"

textOfValue :: Value -> String
textOfValue = \case
    String text -> T.unpack text
    other -> error ("not a text: " <> show other)

saidComplete :: (Value, Value) -> Stopped -> IO ()
saidComplete (token, address) stopped = do
    receiptValue "registryCreation" (stoppedReceipt stopped) `shouldBe` Just "created"
    receiptValue "stateToken" (stoppedReceipt stopped) `shouldBe` Just token
    receiptValue "registry" (stoppedReceipt stopped) `shouldBe` Just address
    receiptValue "statusCommand" (stoppedReceipt stopped) `shouldBe` Nothing
    let said = stoppedSaid stopped
    said `shouldContain` "the registry was created and is complete"
    said `shouldContain` ("state token: " <> textOfValue token)
    said `shouldContain` ("registry: " <> textOfValue address)
    said `shouldSatisfy` (not . ("can be typed again" `isInfixOf`))
    said `shouldSatisfy` (not . ("run the command again" `isInfixOf`))

saidUnknown :: (Value, Value) -> Stopped -> IO ()
saidUnknown (token, address) stopped = do
    receiptValue "registryCreation" (stoppedReceipt stopped) `shouldBe` Just "unknown"
    receiptValue "stateToken" (stoppedReceipt stopped) `shouldBe` Just token
    receiptValue "registry" (stoppedReceipt stopped) `shouldBe` Just address
    receiptValue "statusCommand" (stoppedReceipt stopped) `shouldBe` Just (String (T.pack (statusLine (stoppedBlueprint stopped) token)))
    let said = stoppedSaid stopped
    said `shouldContain` "the registry may exist"
    said `shouldContain` ("state token: " <> textOfValue token)
    said `shouldContain` ("registry: " <> textOfValue address)
    said `shouldContain` ("before anything else, run: " <> statusLine (stoppedBlueprint stopped) token)
    said `shouldSatisfy` (not . ("deploy failed" `isInfixOf`))
    said `shouldSatisfy` (not . ("can be typed again" `isInfixOf`))
    said `shouldSatisfy` (not . ("no registry was created" `isInfixOf`))

saidNotCreated :: Stopped -> IO ()
saidNotCreated stopped = do
    receiptValue "registryCreation" (stoppedReceipt stopped) `shouldBe` Just "not-created"
    receiptValue "stateToken" (stoppedReceipt stopped) `shouldBe` Nothing
    receiptValue "registry" (stoppedReceipt stopped) `shouldBe` Nothing
    receiptValue "statusCommand" (stoppedReceipt stopped) `shouldBe` Nothing
    stoppedSaid stopped `shouldContain` "no registry was created by this run"
    stoppedSaid stopped `shouldSatisfy` (not . ("may exist" `isInfixOf`))

{- | The settings a deploy command line reads to, as the packaged command reads it: the key file, the terms of 'settingsIn' and the options the line
carries, over the test chain's provider. A file that no option names has no path in them.
-}
settingsFromLine :: FilePath -> [String] -> IO RegistryDeploySettings
settingsFromLine blueprint options =
    case readRegistryLine line >>= registrySettingsOf of
        Right (DeploySettingsOf settings) -> pure settings{rdProvider = testProvider 42}
        other -> fail ("the line does not read to the settings of a deploy: " <> show other)
  where
    line =
        ["registry", "deploy", "--blueprint", blueprint, "--signing-key", testKeyFile]
            <> ["--koios-url", "http://koios.invalid", "--network-magic", "42"]
            <> ["--registration-cost", "1000000", "--minimum-tip", "500000", "--process-time", "90000"]
            <> ["--booking-width", "5000", "--max-equivocators", "1"]
            <> options

-- | One deployment of the command, over a chain of its own, run from a directory: how it ended and what it printed.
deployIn :: FilePath -> RegistryDeploySettings -> IO (Either ExitCode (), String)
deployIn directory settings = do
    chainRef <- newIORef (newChain walletOutputs)
    let script _ use = use (chainRuntime noFaults chainRef, walletAddress)
    ((ran, out), _) <-
        capturing stderr . capturing stdout . try @ExitCode . withCurrentDirectory directory $
            runRegistryDeployWith (scriptedDeployWriter script) settings
    pure (ran, out)

-- | What a receipt holds at its top under a name: the value, or nothing when the receipt has no such name.
receiptValue :: String -> String -> Maybe Value
receiptValue name printed = case decode (BL.fromStrict (encodeUtf8 (T.pack printed))) of
    Just (Object fields) -> KeyMap.lookup (Key.fromString name) fields
    _ -> Nothing

-- | The bytes a value is written as, for the decoder that reads a file.
documentOf :: Value -> BS.ByteString
documentOf = BL.toStrict . encode

-- | Every path under a directory, relative to it.
treeOf :: FilePath -> IO [FilePath]
treeOf root = do
    entries <- sort <$> listDirectory root
    concat
        <$> mapM
            ( \entry -> do
                isDirectory <- doesDirectoryExist (root </> entry)
                below <- if isDirectory then map (entry </>) <$> treeOf (root </> entry) else pure []
                pure (entry : below)
            )
            entries

{- | The steps of a deployment from the current blueprint: the attested generation's, with the publication of the chunk-certificate
policy after the proof policy's.
-}
currentSteps :: [Step]
currentSteps = withChunkCertificate allSteps

-- | The end of the last line a stopped deploy says: what running it again costs.
costOfRunningAgain :: String
costOfRunningAgain = "it publishes everything anew, so the wallet needs the whole amount again"

-- | The same for a deploy signed with a key file, which looks for what it published before.
costOfRunningAgainWithKeyFile :: String
costOfRunningAgainWithKeyFile = "it uses the scripts this wallet already published and publishes only the others"

-- | The seed of a deployment from 'walletOutputs', as the command names it.
seedName :: String
seedName = let TxIn txid (TxIx index) = expectedSeedIn in T.unpack (renderTransactionId txid) <> "#" <> show index

-- | What a stop says of the seed, once a script derived from it is on the chain.
leaveSeed :: String
leaveSeed = "leave " <> seedName <> " unspent: the registry is created from it, and once it is spent a new run cannot use the scripts published for it"

-- | What is said of the outputs a deploy uses and does not publish.
keepUnspent :: String
keepUnspent = "keep these outputs unspent: every registry that uses one shares it, and if no other output on the chain carries that script, spending it to take its ada back stops them all"

{- | What is said of what was spent for transactions on the chain whose outputs the run did not read itself: the receipt does not say
whether their scripts passed.
-}
spentUnseenByOne, spentUnseenByMany :: String
spentUnseenByOne = "if its scripts passed, its fee is spent and the ada in a script it published is tied up; if they failed, its collateral is spent instead"
spentUnseenByMany = "if their scripts passed, their fees are spent and the ada in the scripts they published is tied up; where they failed, collateral is spent instead"

-- | What a deploy whose write ends in this failure says on standard error; its exit status stays the one of the failure's class.
stoppedSays :: CommandFailure -> (String -> IO ()) -> IO ()
stoppedSays failure@(CommandFailure class' _ _) judge = do
    blueprintPath <- getEnv "KERI_ATTESTED_BLUEPRINT"
    withSystemTempDirectory "registry-command" $ \directory -> do
        let stopped :: DeployWriter
            stopped _ _ _ _ _ _ = throwIO failure
        (outcome, said) <- atATerminal (try (runRegistryDeployWith stopped (settingsIn blueprintPath directory)))
        outcome `shouldBe` (Left (exitCodeOf class') :: Either ExitCode ())
        judge said

-- | Run an action with a pseudo-terminal as its standard error, and give what it wrote there.
atATerminal :: IO a -> IO (a, String)
atATerminal action = do
    (master, slave) <- openPseudoTerminal
    outcome <- errorsOn slave action `finally` closeFd slave
    reading <- fdToHandle master
    let drain read' =
            try @IOException (BS.hGetSome reading 4096) >>= \case
                Right chunk | not (BS.null chunk) -> drain (read' <> chunk)
                _ -> pure read'
    said <- drain BS.empty `finally` hClose reading
    pure (outcome, B8.unpack said)

-- | A second terminal that refuses every write, being open for reading only: the action given puts standard error on it.
withTerminalRefusingWrites :: (IO () -> IO a) -> IO a
withTerminalRefusingWrites use = do
    (master, slave) <- openPseudoTerminal
    name <- getSlaveTerminalName master
    readOnly <- openFd name ReadOnly defaultFileFlags{noctty = True}
    use (void (dupTo readOnly stdError)) `finally` mapM_ closeFd [readOnly, slave, master]

-- | Run an action with standard error on a descriptor, and put it back.
errorsOn :: Fd -> IO a -> IO a
errorsOn descriptor action = do
    hFlush stderr
    saved <- dup stdError
    _ <- dupTo descriptor stdError
    action `finally` (dupTo saved stdError >> closeFd saved)

-- | The submissions of a run signed with a key file, each with the transaction it names and the case it met.
ofKeyFileOf :: [(T.Text, T.Text)] -> [Value]
ofKeyFileOf rows = [object ["tx" .= named, "case" .= met, "observed" .= (met == "included")] | (named, met) <- rows]

-- | A refusal by the ledger of the transaction it refused, with its answer.
refusedBy :: String -> [Value] -> CommandFailure
refusedBy answer rows =
    CommandFailure
        LedgerRefusal
        "c5f9d329 was refused by the ledger"
        [("submissions", toJSON (map answered rows))]
  where
    answered (Object row)
        | KeyMap.lookup "how" row == Just "submission-refused" = Object (KeyMap.insert "ledgerAnswer" (toJSON answer) row)
    answered row = row

closedWindow :: String
closedWindow = "ConwayUtxowFailure (UtxoFailure (OutsideValidityIntervalUTxO (ValidityInterval {invalidHereafter = SJust (SlotNo 1999)}) (SlotNo 2004)))"

-- | The submissions of a run signed from a vault: the ten transactions, those after the ones named not sent.
ofVault :: [T.Text] -> [Value]
ofVault hows = [object ["how" .= how] | how <- take 10 (hows <> repeat "not-sent")]

-- | The submissions of a run signed with a key file: the transactions its journal prepared, each with the case it met.
ofKeyFile :: [T.Text] -> [Value]
ofKeyFile cases = [object ["case" .= met, "observed" .= (met == "included")] | met <- cases]
