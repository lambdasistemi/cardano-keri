{-# LANGUAGE NumericUnderscores #-}
{-# LANGUAGE OverloadedStrings #-}
{-# LANGUAGE TypeApplications #-}

{- |
Module      : Cardano.KERI.Deployment.RegistryGenerationRoutingSpec
Description : the generation a registry command works over is its reference record's, and the other blueprint is read only when needed

The record names the generation: the attestation policies of the attested generation, none for the deployed one. The
blueprint given with @--blueprint@ is used when it is of that generation, and the blueprint @CKERI_ATTESTED_BLUEPRINT@
names is read only when it is not. A file it names that is unreadable or invalid must not touch a registry that has no
use for it, and must stop a registry that does, with the name of the variable. The same path serves the four commands
that read a record (register, fold on supplied state, fold from history, return); each is run whole here.
-}
module Cardano.KERI.Deployment.RegistryGenerationRoutingSpec (spec) where

import Cardano.KERI.AID.Application (OutputReference (..))
import Cardano.KERI.Deployment.KoiosRegistryRuntime (KoiosOpened (..))
import Cardano.KERI.Deployment.RegistryBookingChain
import Cardano.KERI.Deployment.RegistryBookingCommand
import Cardano.KERI.Deployment.RegistryBookingCommandSpec (openerOver, runCaptured)
import Cardano.KERI.Deployment.RegistryChain (RegistryRuntime (..))
import Cardano.KERI.Deployment.RegistryDeploy (Deployed (..))
import Cardano.KERI.Deployment.RegistryDeploySpec (noFaults, walletAddress)
import Cardano.KERI.Deployment.RegistryFiles (ReferenceRecord (..), ScriptReference (..), writeDeploymentFiles)
import Cardano.KERI.Deployment.RegistryKoiosCommandSpec (Wired (..), wire)
import Cardano.KERI.Deployment.RegistryProvider (Openers (..), ProviderChoice (..))
import Cardano.KERI.Deployment.RegistrySnapshot (Snapshot (..), encodeSnapshot)
import Cardano.KERI.Deployment.Script (Blueprint, loadBlueprint)
import Cardano.Ledger.TxIn (TxIn)
import Control.Exception (IOException, bracket, try)
import Control.Monad (forM_)
import Data.ByteString qualified as BS
import Data.Either (fromLeft, isLeft)
import Data.IORef (modifyIORef', newIORef, readIORef)
import Data.List (isInfixOf)
import Data.Set qualified as Set
import Data.Text (Text)
import Paths_cardano_keri (getDataFileName)
import System.Directory (createDirectory, withCurrentDirectory)
import System.Environment (getEnv, lookupEnv, setEnv, unsetEnv)
import System.Exit (ExitCode (..))
import System.FilePath ((</>))
import System.IO (hPutStrLn, stderr)
import System.IO.Temp (withSystemTempDirectory)
import Test.Hspec

variable :: String
variable = "CKERI_ATTESTED_BLUEPRINT"

-- | The environment variable set to a value (or removed) around an action, and restored.
withFallback :: Maybe FilePath -> IO a -> IO a
withFallback value action =
    bracket (lookupEnv variable) (maybe (unsetEnv variable) (setEnv variable)) $ \_ -> do
        maybe (unsetEnv variable) (setEnv variable) value
        action

-- | A record of the attested generation: the two attestation policies named (the codec requires both or neither).
attestedRecord :: ReferenceRecord -> ReferenceRecord
attestedRecord record =
    record
        { recordFactPolicy = Just (ScriptReference (OutputReference (BS.replicate 32 0x0f) 7) (BS.replicate 28 0x0f))
        , recordChangePolicy = Just (ScriptReference (OutputReference (BS.replicate 32 0x0c) 8) (BS.replicate 28 0x0c))
        }

-- | What a fallback file is: a blueprint of the attested generation, one that is not a blueprint, one that is not there.
data Fallback = ValidAttested | ValidDeployed | Invalid | Unreadable
    deriving stock (Show, Eq)

spec :: Spec
spec = describe "the generation of a registry is its reference record's" $ do
    describe "the choice, over the blueprints themselves" $ do
        it "uses a matching historical or attested blueprint without reading the fallback, and reads it when the record needs it" $ do
            (deployed, attested, deployedPath, attestedPath) <- blueprints
            world <- newWorld 1_000
            withSystemTempDirectory "generation-routing" $ \scratch -> do
                let historical = deployedRecord (worldDeployed world)
                    attestedOne = attestedRecord historical
                    garbage = scratch </> "garbage.json"
                    missing = scratch </> "missing.json"
                writeFile garbage "this is not a blueprint"
                let choose = resolveGenerationFrom
                    chosen = either (const Nothing) Just
                -- a matching primary: the fallback is never read, whatever it is
                forM_ [Nothing, Just garbage, Just missing, Just attestedPath, Just deployedPath] $ \fallback -> do
                    chosen <$> choose fallback deployed historical `shouldReturn` Just deployed
                    chosen <$> choose fallback attested attestedOne `shouldReturn` Just attested
                -- a record that needs the other generation: the fallback is read, and used
                chosen <$> choose (Just attestedPath) deployed attestedOne `shouldReturn` Just attested
                chosen <$> choose (Just deployedPath) attested historical `shouldReturn` Just deployed
                -- ... and when it cannot be read or is invalid, the refusal names the variable
                forM_ [Just garbage, Just missing] $ \fallback -> do
                    refused <- choose fallback deployed attestedOne
                    refused `shouldSatisfy` isLeft
                    fromLeft "" refused `shouldSatisfy` (variable `isInfixOf`)
                    fromLeft "" refused `shouldSatisfy` ("blueprint-invalid" `isInfixOf`)
                -- no fallback, or a fallback of the wrong generation: the first is kept and the load refuses it, naming the generation
                chosen <$> choose Nothing deployed attestedOne `shouldReturn` Just deployed
                chosen <$> choose (Just deployedPath) deployed attestedOne `shouldReturn` Just deployed
    describe "the four entry points that read a record, each run whole" $ do
        forM_ entryPoints $ \(name, run) -> describe name $ do
            it "a historical registry over its own blueprint does not read an invalid or unreadable fallback" $
                forM_ [Invalid, Unreadable] $ \fallback -> do
                    (_, err) <- run Historical fallback
                    (name, fallback, variable `isInfixOf` err) `shouldBe` (name, fallback, False)
            it "an attested registry over an attested blueprint does not read an invalid or unreadable fallback" $
                forM_ [Invalid, Unreadable] $ \fallback -> do
                    (_, err) <- run AttestedOverAttested fallback
                    (name, fallback, variable `isInfixOf` err) `shouldBe` (name, fallback, False)
            it "an attested registry over a historical blueprint stops at an invalid or unreadable fallback, naming the variable" $
                forM_ [Invalid, Unreadable] $ \fallback -> do
                    (code, err) <- run AttestedOverHistorical fallback
                    (name, fallback, code) `shouldBe` (name, fallback, ExitFailure 1)
                    (name, fallback, ("ckeri: blueprint-invalid: " <> variable) `isInfixOf` err) `shouldBe` (name, fallback, True)
            it "an attested registry over a historical blueprint goes on with a valid attested fallback" $ do
                (_, err) <- run AttestedOverHistorical ValidAttested
                (name, variable `isInfixOf` err) `shouldBe` (name, False)
            it "an attested registry over a historical blueprint and a fallback of the deployed generation is refused by the load, which names the generation" $ do
                (_, err) <- run AttestedOverHistorical ValidDeployed
                (name, variable `isInfixOf` err) `shouldBe` (name, False)

    describe "when the record requires the other generation, the four entry points are distinguished by what they do with it" $ do
        forM_ (zip [0 :: Int ..] observedEntryPoints) $ \(_, (name, run)) -> describe name $ do
            it "the attested blueprint named by the variable reaches the loader of the registry: its reference outputs, the policies' among them, are read" $ do
                (_, err, queried) <- run CorrectAlternate
                (name, "checkpoint-validator" `isInfixOf` err) `shouldBe` (name, False)
                (name, length queried >= 7) `shouldBe` (name, True)
            it "a readable alternate of the wrong generation is refused by the generation check, before any reference output is read" $ do
                (code, err, queried) <- run WrongAlternate
                (name, code) `shouldBe` (name, ExitFailure 1)
                (name, "checkpoint-validator" `isInfixOf` err, "--blueprint" `isInfixOf` err) `shouldBe` (name, True, True)
                (name, queried) `shouldBe` (name, [])

-- | Which registry is read over which blueprint.
data Scenario = Historical | AttestedOverAttested | AttestedOverHistorical
    deriving stock (Show, Eq)

blueprints :: IO (Blueprint, Blueprint, FilePath, FilePath)
blueprints = do
    deployedPath <- getEnv "KERI_CHECKPOINT_BLUEPRINT"
    attestedPath <- getEnv "KERI_ATTESTED_BLUEPRINT"
    deployed <- loadBlueprint deployedPath >>= either fail pure
    attested <- loadBlueprint attestedPath >>= either fail pure
    pure (deployed, attested, deployedPath, attestedPath)

-- | Run one entry point over a scenario and a fallback: what it exited with and what it printed as an error.
type EntryPoint = Scenario -> Fallback -> IO (ExitCode, String)

entryPoints :: [(String, EntryPoint)]
entryPoints =
    [ ("register", viaRegister)
    , ("fold on supplied state", viaFoldSupplied)
    , ("return", viaReturn)
    , ("fold from history", viaFoldHistory)
    ]

-- | The directory, the two files of the registry of a scenario and the blueprint and the fallback of the run.
withScenario :: Scenario -> Fallback -> (World -> FilePath -> FilePath -> FilePath -> FilePath -> IO a) -> IO a
withScenario scenario fallback action = withSystemTempDirectory "generation-routing-run" $ \scratch -> do
    (_, _, deployedPath, attestedPath) <- blueprints
    world <- newWorld 1_000
    let work = scratch </> "work"
        identityFile = scratch </> "release-identity.json"
        recordFile = scratch </> "reference-outputs.json"
        record = case scenario of
            Historical -> deployedRecord (worldDeployed world)
            _ -> attestedRecord (deployedRecord (worldDeployed world))
        primary = case scenario of
            AttestedOverAttested -> attestedPath
            _ -> deployedPath
        garbage = scratch </> "garbage.json"
        fallbackPath = case fallback of
            ValidAttested -> attestedPath
            ValidDeployed -> deployedPath
            Invalid -> garbage
            Unreadable -> scratch </> "missing.json"
    createDirectory work
    writeFile garbage "this is not a blueprint"
    written <- writeDeploymentFiles identityFile recordFile (deployedIdentity (worldDeployed world)) record
    either (fail . show) pure written
    withFallback (Just fallbackPath) (action world work identityFile recordFile primary)

registerSettings :: FilePath -> FilePath -> FilePath -> FilePath -> IO RegistryRegisterSettings
registerSettings identityFile recordFile primary _ = do
    export <- getDataFileName "deployment-test/fixtures/kli-export-single.cesr"
    pure
        RegistryRegisterSettings
            { rgNetworkMagic = 42
            , rgBlueprint = primary
            , rgProvider = ProviderChoice (Just "no-node.socket") Nothing Nothing Nothing
            , rgFundingAddress = "addr_test1unused"
            , rgSigningKeyFile = Just "no-key.skey"
            , rgVault = Nothing
            , rgPassphraseFd = Nothing
            , rgBundle = Nothing
            , rgTimeoutSeconds = 5
            , rgReleaseIdentity = identityFile
            , rgReferenceRecord = recordFile
            , rgKliExport = export
            , rgDeposit = Nothing
            }

foldSettings :: FilePath -> FilePath -> FilePath -> FilePath -> ProviderChoice -> RegistryFoldSettings
foldSettings identityFile recordFile primary work provider =
    RegistryFoldSettings
        { rfNetworkMagic = 42
        , rfBlueprint = primary
        , rfProvider = provider
        , rfFundingAddress = "addr_test1unused"
        , rfSigningKeyFile = Just "no-key.skey"
        , rfVault = Nothing
        , rfPassphraseFd = Nothing
        , rfBundle = Nothing
        , rfTimeoutSeconds = 5
        , rfReleaseIdentity = identityFile
        , rfReferenceRecord = recordFile
        , rfRequest = ""
        , rfSnapshot = work </> "snapshot.json"
        , rfSnapshotOut = Nothing
        , rfPending = []
        }

viaRegister :: EntryPoint
viaRegister scenario fallback = withScenario scenario fallback $ \world work identityFile recordFile primary -> do
    settings <- registerSettings identityFile recordFile primary work
    (opener, _) <- openerOver noFaults world walletAddress
    (code, _, err) <- withCurrentDirectory work (runCaptured (runRegistryRegisterWith opener settings))
    pure (code, err)

viaFoldSupplied :: EntryPoint
viaFoldSupplied scenario fallback = withScenario scenario fallback $ \world work identityFile recordFile primary -> do
    (opener, _) <- openerOver noFaults world walletAddress
    let settings = foldSettings identityFile recordFile primary work (ProviderChoice (Just "no-node.socket") Nothing Nothing Nothing)
    (code, _, err) <- withCurrentDirectory work (runCaptured (runRegistryFoldWith opener settings))
    pure (code, err)

viaReturn :: EntryPoint
viaReturn scenario fallback = withScenario scenario fallback $ \world work identityFile recordFile primary -> do
    (opener, _) <- openerOver noFaults world walletAddress
    let settings =
            RegistryReturnSettings
                { rnNetworkMagic = 42
                , rnBlueprint = primary
                , rnProvider = ProviderChoice (Just "no-node.socket") Nothing Nothing Nothing
                , rnFundingAddress = "addr_test1unused"
                , rnSigningKeyFile = Just "no-key.skey"
                , rnVault = Nothing
                , rnPassphraseFd = Nothing
                , rnBundle = Nothing
                , rnTimeoutSeconds = 5
                , rnReleaseIdentity = identityFile
                , rnReferenceRecord = recordFile
                , rnRequest = "00000000000000000000000000000000000000000000000000000000000000aa#0"
                }
    (code, _, err) <- withCurrentDirectory work (runCaptured (runRegistryReturnWith opener settings))
    pure (code, err)

viaFoldHistory :: EntryPoint
viaFoldHistory scenario fallback = withScenario scenario fallback $ \world work identityFile recordFile primary -> do
    wired <- wire 3 (\_ -> fail "no settlement is wanted") (runtimeOf noFaults world) walletAddress
    let koios = ProviderChoice{chosenNodeSocket = Nothing, chosenKoiosUrl = Just "http://koios.invalid/api/v1", chosenKoiosTokenFile = Nothing, chosenNetworkTime = Nothing}
        settings = (foldSettings identityFile recordFile primary work koios){rfSnapshot = "", rfPending = ["00000000000000000000000000000000000000000000000000000000000000aa#0"]}
    -- the wired opener of a fold from history is the one thing the command reaches after it has chosen its blueprint: reaching
    -- it is the evidence that the choice was made and not refused
    reached <- try @IOException (withCurrentDirectory work (runCaptured (runRegistryFoldOver (hPutStrLn stderr) (wiredOpeners wired) settings)))
    pure $ case reached of
        Left opener -> (ExitSuccess, "the fold opener was reached: " <> show opener)
        Right (code, _, err) -> (code, err)

-- | What the fallback file is, when the record is of the attested generation and `--blueprint` is of the deployed one.
data Alternate = CorrectAlternate | WrongAlternate
    deriving stock (Show, Eq)

{- | One entry point over a registry of the attested generation: its exit, what it printed as an error, and the reference
outputs the loader asked the chain for (none when the generation check refused before the read).
-}
type ObservedEntryPoint = Alternate -> IO (ExitCode, String, [TxIn])

observedEntryPoints :: [(String, ObservedEntryPoint)]
observedEntryPoints =
    [ ("register", observedRegister)
    , ("fold on supplied state", observedFoldSupplied)
    , ("return", observedReturn)
    , ("fold from history", observedFoldHistory)
    ]

-- | The runtime of a world with the reference outputs it is asked for noted.
noting :: RegistryRuntime -> IO (RegistryRuntime, IO [TxIn])
noting base = do
    asked <- newIORef []
    pure (base{rtOutputs = \refs -> modifyIORef' asked (<> Set.toList refs) >> rtOutputs base refs}, readIORef asked)

{- | The files of a registry of the attested generation really deployed, the deployed blueprint as `--blueprint`, and the
alternate the variable names.
-}
withAttestedRegistry :: Alternate -> (World -> FilePath -> FilePath -> FilePath -> FilePath -> IO a) -> IO a
withAttestedRegistry alternate action = withSystemTempDirectory "generation-routing-attested" $ \scratch -> do
    (_, attested, deployedPath, attestedPath) <- blueprints
    world <- newWorldOver attested 1_000
    let work = scratch </> "work"
        identityFile = scratch </> "release-identity.json"
        recordFile = scratch </> "reference-outputs.json"
    createDirectory work
    written <- writeDeploymentFiles identityFile recordFile (deployedIdentity (worldDeployed world)) (deployedRecord (worldDeployed world))
    either (fail . show) pure written
    withFallback (Just (case alternate of CorrectAlternate -> attestedPath; WrongAlternate -> deployedPath)) $
        action world work identityFile recordFile deployedPath

observedRegister :: ObservedEntryPoint
observedRegister alternate = withAttestedRegistry alternate $ \world work identityFile recordFile primary -> do
    settings <- registerSettings identityFile recordFile primary work
    (runtime, queried) <- noting (runtimeOf noFaults world)
    (code, _, err) <- withCurrentDirectory work (runCaptured (runRegistryRegisterWith (\_ use -> use (runtime, walletAddress)) settings))
    (,,) code err <$> queried

observedFoldSupplied :: ObservedEntryPoint
observedFoldSupplied alternate = withAttestedRegistry alternate $ \world work identityFile recordFile primary -> do
    (runtime, queried) <- noting (runtimeOf noFaults world)
    let snapshot = work </> "snapshot.json"
        settings =
            (foldSettings identityFile recordFile primary work (ProviderChoice (Just "no-node.socket") Nothing Nothing Nothing))
                { rfRequest = aRequest
                , rfSnapshot = snapshot
                }
    BS.writeFile snapshot (encodeSnapshot (Snapshot "the deployer" [] []))
    (code, _, err) <- withCurrentDirectory work (runCaptured (runRegistryFoldWith (\_ use -> use (runtime, walletAddress)) settings))
    (,,) code err <$> queried

observedReturn :: ObservedEntryPoint
observedReturn alternate = withAttestedRegistry alternate $ \world work identityFile recordFile primary -> do
    (runtime, queried) <- noting (runtimeOf noFaults world)
    let settings =
            RegistryReturnSettings
                { rnNetworkMagic = 42
                , rnBlueprint = primary
                , rnProvider = ProviderChoice (Just "no-node.socket") Nothing Nothing Nothing
                , rnFundingAddress = "addr_test1unused"
                , rnSigningKeyFile = Just "no-key.skey"
                , rnVault = Nothing
                , rnPassphraseFd = Nothing
                , rnBundle = Nothing
                , rnTimeoutSeconds = 5
                , rnReleaseIdentity = identityFile
                , rnReferenceRecord = recordFile
                , rnRequest = aRequest
                }
    (code, _, err) <- withCurrentDirectory work (runCaptured (runRegistryReturnWith (\_ use -> use (runtime, walletAddress)) settings))
    (,,) code err <$> queried

observedFoldHistory :: ObservedEntryPoint
observedFoldHistory alternate = withAttestedRegistry alternate $ \world work identityFile recordFile primary -> do
    (runtime, queried) <- noting (runtimeOf noFaults world)
    let koios = ProviderChoice{chosenNodeSocket = Nothing, chosenKoiosUrl = Just "http://koios.invalid/api/v1", chosenKoiosTokenFile = Nothing, chosenNetworkTime = Nothing}
        settings = (foldSettings identityFile recordFile primary work koios){rfSnapshot = "", rfPending = [aRequest]}
        openers =
            Openers
                { openersNode = \_ _ -> fail "the node was reached"
                , openersKoios = \_ _ -> fail "the Koios opener was reached"
                , openersKoiosFold = \_ use -> use (KoiosOpened runtime (\_ -> fail "a session of the chain was acquired")) walletAddress
                }
    (code, _, err) <- withCurrentDirectory work (runCaptured (runRegistryFoldOver (hPutStrLn stderr) openers settings))
    (,,) code err <$> queried

-- | A request named in the form the commands read: a transaction id and an index.
aRequest :: Text
aRequest = "00000000000000000000000000000000000000000000000000000000000000aa#0"
