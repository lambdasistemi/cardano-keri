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
module Cardano.KERI.Deployment.RegistryCommandSpec (spec, settingsIn) where

import Cardano.Crypto.Hash (hashFromBytes)
import Cardano.KERI.AID.Application (ApplicationParameters (..), OutputReference (..))
import Cardano.KERI.ChainQuery.ReleaseIdentity (decodeReleaseIdentity)
import Cardano.KERI.Deployment.Registry (AttestedRegistry (..), RegistryScripts (..), RegistryTerms (..), deriveAttestedRegistryScripts)
import Cardano.KERI.Deployment.Registry.Attestation (deployedFreshnessPolicy)
import Cardano.KERI.Deployment.Registry.Command.Deploy
import Cardano.KERI.Deployment.Registry.Deploy
import Cardano.KERI.Deployment.Registry.Files (decodeReferenceRecord, readDeploymentFiles)
import Cardano.KERI.Deployment.Registry.Transaction.Attestation (AttestationContext (..), deriveFreshnessPolicy)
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
import Cardano.KERI.Deployment.RegistryTestSupport (receiptList, scriptedDeployWriter, testKeyFile, testProvider)
import Cardano.KERI.Deployment.ReleaseTerms (releaseDeposit, releaseFreezeBond, releasePremium, releaseTerminationCarrier)
import Cardano.KERI.Deployment.Script (CheckpointTerms (..), artifactScriptHash, loadBlueprint, scriptHashBytes)
import Cardano.KERI.Deployment.TransactionRuntime (renderTransactionId, transactionId)
import Cardano.KERI.TestSupport.Capture (capturing)
import Cardano.Ledger.Hashes (unsafeMakeSafeHash)
import Cardano.Ledger.TxIn (TxId (..))
import Control.Exception (finally, try)
import Control.Monad (forM_)
import Data.ByteString qualified as BS
import Data.IORef (newIORef, readIORef)
import Data.List (isInfixOf, sort)
import Data.Map.Strict qualified as Map
import Data.Maybe (fromJust)
import Data.Set qualified as Set
import Data.Text qualified as T
import Singular.CLI.FlagGroup (Signer (..))
import Singular.CLI.Receipt (OutcomeClass (..), exitCodeOf)
import Singular.CLI.Trace (noTraceRequest)
import System.Directory (createDirectory, createDirectoryIfMissing, doesDirectoryExist, listDirectory, withCurrentDirectory)
import System.Environment (getEnv)
import System.Exit (ExitCode (..))
import System.FilePath ((</>))
import System.IO (stderr, stdout)
import System.IO.Temp (withSystemTempDirectory)
import System.Posix.Files (createSymbolicLink, setFileMode)
import System.Posix.User (getEffectiveUserID)
import Test.Hspec (Spec, describe, it, pendingWith, shouldBe, shouldReturn, shouldSatisfy)

settingsIn :: FilePath -> FilePath -> RegistryDeploySettings
settingsIn blueprint directory =
    RegistryDeploySettings
        { rdProvider = testProvider 42
        , rdBlueprint = blueprint
        , rdSigner = SignerKeyFile testKeyFile
        , rdConfirmTimeout = Nothing
        , rdTrace = noTraceRequest
        , rdReferenceLovelace = Nothing
        , rdReleaseIdentityOut = directory </> "release-identity.json"
        , rdReferenceRecordOut = directory </> "reference-outputs.json"
        , rdRegistrationCost = 1_000_000
        , rdMinimumTip = 500_000
        , rdProcessTime = 90_000
        , rdBookingWidth = 5_000
        , rdMinimumAda = 5_000_000
        , rdMaxEquivocators = 1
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
        it "are the settings, each its own, except the release's amounts, which are the release's whatever the settings say" $ do
            let distinct =
                    (settingsIn "b" "d")
                        { rdRegistrationCost = 11
                        , rdMinimumTip = 12
                        , rdProcessTime = 13
                        , rdBookingWidth = 14
                        , rdMinimumAda = 18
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
            registryMinimumAda terms `shouldBe` 18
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
                -- nothing but the two files appears, and nothing it could have read was touched: no store, no manifest
                filesWritten <- sort <$> listDirectory directory
                filesWritten `shouldBe` ["reference-outputs.json", "release-identity.json"]
                treeOf workDirectory >>= (`shouldBe` before)
                identityBytes <- BS.readFile (rdReleaseIdentityOut settings)
                recordBytes <- BS.readFile (rdReferenceRecordOut settings)
                either (fail . show) (const (pure ())) (decodeReleaseIdentity identityBytes)
                either (fail . show) (const (pure ())) (decodeReferenceRecord recordBytes)
                readDeploymentFiles (rdReleaseIdentityOut settings) (rdReferenceRecordOut settings)
                    >>= either (fail . show) (const (pure ()))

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

    describe "a deployment that cannot begin" $ do
        it "stops before it asks the node anything when a file it would write is already there" $ do
            blueprintPath <- getEnv "KERI_ATTESTED_BLUEPRINT"
            withSystemTempDirectory "registry-command" $ \directory -> do
                chainRef <- newIORef (newChain walletOutputs)
                let settings = settingsIn blueprintPath directory
                    opener _ use = use (chainRuntime noFaults chainRef, walletAddress)
                BS.writeFile (rdReleaseIdentityOut settings) "another deployment's"
                (outcome, _) <-
                    capturing stderr (try (runRegistryDeployWith (scriptedDeployWriter opener) settings))
                outcome `shouldBe` (Left (exitCodeOf ClientRefusal) :: Either ExitCode ())
                chain <- readIORef chainRef
                chainCalls chain `shouldBe` 0
                BS.readFile (rdReleaseIdentityOut settings) >>= (`shouldBe` "another deployment's")
        it "stops before it asks the node anything when the directory of a file is missing" $ do
            blueprintPath <- getEnv "KERI_ATTESTED_BLUEPRINT"
            withSystemTempDirectory "registry-command" $ \directory -> do
                chainRef <- newIORef (newChain walletOutputs)
                let settings =
                        (settingsIn blueprintPath directory)
                            { rdReferenceRecordOut = directory </> "absent" </> "reference-outputs.json"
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
                        [ (settingsIn blueprintPath directory){rdReleaseIdentityOut = one, rdReferenceRecordOut = one}
                        , (settingsIn blueprintPath directory){rdReferenceRecordOut = directory}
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
                            { rdReleaseIdentityOut = out </> "result.json"
                            , rdReferenceRecordOut = alias </> "result.json"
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
                        settings = (settingsIn blueprintPath directory){rdReferenceRecordOut = readOnly </> "reference-outputs.json"}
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
                out `shouldSatisfy` ((renderStep (currentSteps !! 2) <> " refused by the node") `isInfixOf`)
                listDirectory directory `shouldBe'` []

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
                text = unlines (renderFailure seedSpent)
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
  where
    shouldBe' action expected = action >>= (`shouldBe` expected)
    transactionIdOf n = TxId (unsafeMakeSafeHash (fromJust (hashFromBytes (BS.replicate 32 n))))
    hexOf n = T.unpack (renderTransactionId (transactionIdOf n))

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
