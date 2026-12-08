{-# LANGUAGE NumericUnderscores #-}
{-# LANGUAGE OverloadedStrings #-}
{-# LANGUAGE TypeApplications #-}

{- |
Module      : Cardano.KERI.Deployment.RegistryShortDepositSpec
Description : a booking whose deposit is below the registry's initial floor is refused by the command, by name, before the premint

The floor is the registry's minimum ADA, checkpoint deposit, freeze bond and one premium (the library's own calculation, read from the registry's terms). Below it the
application's booking rule refuses the deposit; the command refuses it earlier, before it builds the premint, naming the deposit asked, the floor and its parts,
so that nothing is staged, signed or sent, on the key-file route and on the vault route alike (both run the same booking). The validator is unchanged: its own
refusal is shown by the ledger evaluation of "Cardano.KERI.Deployment.RegistryBookingEvaluationSpec".
-}
module Cardano.KERI.Deployment.RegistryShortDepositSpec (spec) where

import Cardano.KERI.AID.Application (RegistrationData (..))
import Cardano.KERI.Deployment.Koios.RegistryRuntime (KoiosOpened (..))
import Cardano.KERI.Deployment.NodeSocketRuntime (RegistryOpener)
import Cardano.KERI.Deployment.Registry (RegistryTerms (..), registryInitialFloor, registryMinimumDeposit)
import Cardano.KERI.Deployment.Registry.Chain (RegistryRuntime (..))
import Cardano.KERI.Deployment.Registry.Command.Common (RegistryWriter)
import Cardano.KERI.Deployment.Registry.Command.Register (RegistryRegisterSettings (..), runRegistryRegisterOver, runRegistryRegisterWith)
import Cardano.KERI.Deployment.Registry.Deploy (Deployed (..))
import Cardano.KERI.Deployment.Registry.Files (writeDeploymentFiles)
import Cardano.KERI.Deployment.Registry.Register
import Cardano.KERI.Deployment.Registry.Write (resultKeysOf)
import Cardano.KERI.Deployment.RegistryBookingChain
import Cardano.KERI.Deployment.RegistryCommandSpec (capturing)
import Cardano.KERI.Deployment.RegistryDeploySpec (Faults (..), noFaults, testTerms, walletAddress)
import Cardano.KERI.Deployment.RegistryTestSupport (koiosStyle, testKeyFile, testProvider)
import Cardano.KERI.Deployment.RegistryTokenFixture (worldResolver, worldToken)
import Cardano.KERI.Deployment.RegistryVaultSpec (descriptorHolding, keyA, rightPassphrase, sealed, vaultFileIn)
import Cardano.KERI.Deployment.Script (CheckpointTerms (..))
import Cardano.KERI.Deployment.TransactionRuntime (TransactionRuntime (..))
import Cardano.Node.Client.Ledger (ConwayTx)
import Control.Exception (try)
import Control.Monad (forM_)
import Control.Tracer (nullTracer)
import Data.Aeson (Value (..), decode)
import Data.Aeson.Key qualified as Key
import Data.Aeson.KeyMap qualified as KeyMap
import Data.ByteString.Lazy.Char8 qualified as BLC
import Data.Either (fromLeft, isLeft)
import Data.IORef (IORef, modifyIORef', newIORef, readIORef)
import Data.List (isInfixOf)
import Data.Map.Strict qualified as Map
import Data.Text qualified as T
import Paths_cardano_keri (getDataFileName)
import Singular.CLI.Finish (finish)
import Singular.CLI.FlagGroup (Signer (..))
import Singular.CLI.Live (receipt)
import Singular.CLI.Receipt (OutcomeClass (..), exitCodeOf)
import System.Directory (createDirectory, withCurrentDirectory)
import System.Environment (getEnv)
import System.Exit (ExitCode (..), exitWith)
import System.FilePath ((</>))
import System.IO (hPutStrLn, stderr, stdout)
import System.IO.Temp (withSystemTempDirectory)
import Test.Hspec

-- | The registry's minimum deposit (its minimum ADA, checkpoint deposit and freeze bond) and the initial floor (that and one premium), read from the terms of the world.
floorDeposit, initialFloor :: Integer
floorDeposit = registryMinimumDeposit testTerms
initialFloor = registryInitialFloor testTerms

checkpointTerms :: CheckpointTerms
checkpointTerms = registryCheckpointTerms testTerms

-- | The deposits the command refuses: the carrier floor itself, one lovelace below it, and one lovelace short of the initial floor.
shortDeposits :: [(String, Integer)]
shortDeposits =
    [ ("one lovelace below the registry's minimum", floorDeposit - 1)
    , ("at the registry's minimum, which leaves no premium", floorDeposit)
    , ("one lovelace short of the initial floor", initialFloor - 1)
    ]

-- | A runtime that keeps what the node was asked to evaluate.
watching :: RegistryRuntime -> IO (RegistryRuntime, IO [ConwayTx])
watching runtime = do
    asked <- newIORef []
    let transactions = rtTransactions runtime
    pure
        ( runtime{rtTransactions = transactions{trEvaluate = \tx -> modifyIORef' asked (tx :) >> trEvaluate transactions tx}}
        , reverse <$> readIORef asked
        )

booked :: RegistryRuntime -> RegisterRequest -> IO (Either RegisterFailure Registered)
booked runtime = registerRegistration runtime (const (pure ()))

zeroLine :: String
zeroLine = "nothing was submitted; nothing was spent"

spec :: Spec
spec = describe "#452 a booking whose deposit is below the registry's floor is refused by the command, by name, before any transaction" $ around_ withinOneMinute $ do
    describe "the library" $ do
        forM_ shortDeposits $ \(what, amount) ->
            it ("refuses a deposit " <> what <> " before the premint: nothing is submitted and the node is asked to evaluate nothing") $ do
                world <- newWorld 1_000
                export <- loadExport "kli-export-single.cesr"
                (runtime, askedOf) <- watching (runtimeOf noFaults world)
                sent0 <- submissionsMade world
                outcome <- booked runtime (registerRequestOf world export){registerDeposit = Just amount}
                case outcome of
                    Left (RegisterRefused _) -> pure ()
                    other -> expectationFailure ("not a refusal of the command: " <> show other)
                submissionsMade world >>= (`shouldBe` sent0)
                askedOf >>= (`shouldBe` 0) . length
        it "books the same booking at the initial floor: the booking is asked of the node, with that deposit" $ do
            world <- newWorld 1_000
            export <- loadExport "kli-export-single.cesr"
            (runtime, askedOf) <- watching (runtimeOf noFaults world)
            outcome <- booked runtime (registerRequestOf world export){registerDeposit = Just initialFloor}
            registered <- either (fail . show) pure outcome
            requestDeposit (registeredRecord registered) `shouldBe` initialFloor
            askedOf >>= (`shouldBe` 1) . length
    describe "the command" $ do
        let run faults deposit = do
                world <- newWorld 1_000
                withSystemTempDirectory "registry-short-deposit" $ \scratch -> do
                    blueprint <- getEnv "KERI_CHECKPOINT_BLUEPRINT"
                    export <- getDataFileName "deployment-test/fixtures/kli-export-single.cesr"
                    let work = scratch </> "work"
                        identityFile = scratch </> "release-identity.json"
                        recordFile = scratch </> "reference-outputs.json"
                    createDirectory work
                    written <- writeDeploymentFiles identityFile recordFile (deployedIdentity (worldDeployed world)) (deployedRecord (worldDeployed world))
                    either (fail . show) pure written
                    let settings =
                            RegistryRegisterSettings
                                { rgProvider = testProvider 42
                                , rgBlueprint = blueprint
                                , rgSigner = SignerKeyFile testKeyFile
                                , rgConfirmTimeout = Nothing
                                , rgRegistry = worldToken world
                                , rgKliExport = export
                                , rgDeposit = Just deposit
                                }
                        opener :: RegistryOpener
                        opener _ use = use (runtimeOf faults world, walletAddress)
                    sent0 <- submissionsMade world
                    ((outcome, out), err) <-
                        capturing stderr (capturing stdout (withCurrentDirectory work (try @ExitCode (runRegistryRegisterOver (hPutStrLn stderr) (worldResolver world) (koiosStyle opener) settings))))
                    sentAfter <- submissionsMade world
                    pure (fromLeft ExitSuccess outcome, out, err, sentAfter - sent0)
        forM_ shortDeposits $ \(what, amount) ->
            it ("refuses a deposit " <> what <> " by name before the premint, printing the deposit asked, the floor and its parts, and that nothing was staged, signed or sent") $ do
                (code, out, err, sent) <- run noFaults amount
                code `shouldBe` ExitFailure 1
                sent `shouldBe` 0
                -- the premint was not built: no window, no premint, no booking
                out `shouldSatisfy` (not . ("premint-transaction" `isInfixOf`))
                out `shouldSatisfy` (not . ("validity-interval" `isInfixOf`))
                err `shouldSatisfy` ("deposit-below-floor" `isInfixOf`)
                err `shouldSatisfy` (("the requested deposit of " <> show amount <> " lovelace") `isInfixOf`)
                err `shouldSatisfy` (("the registry's initial floor of " <> show initialFloor <> " lovelace") `isInfixOf`)
                forM_ [("minimum ADA", registryMinimumAda testTerms), ("checkpoint deposit", termsDeposit checkpointTerms), ("freeze bond", termsFreezeBond checkpointTerms), ("one premium", termsPremium checkpointTerms)] $ \(label, value) ->
                    err `shouldSatisfy` ((label <> " " <> show value) `isInfixOf`)
                err `shouldSatisfy` ("nothing was staged, signed or sent" `isInfixOf`)
                err `shouldSatisfy` (zeroLine `isInfixOf`)
                err `shouldSatisfy` ("refused by the command, before any transaction" `isInfixOf`)
                -- not the node's evaluation and not the ledger
                err `shouldSatisfy` (not . ("evaluation" `isInfixOf`))
                err `shouldSatisfy` (not . ("refused by the ledger" `isInfixOf`))
        it "books the same booking at the initial floor, the valid side of the boundary: the premint and the booking are submitted" $ do
            (code, out, _, sent) <- run noFaults initialFloor
            code `shouldBe` ExitSuccess
            sent `shouldBe` 2
            out `shouldSatisfy` ("booking-transaction: " `isInfixOf`)
    describe "the command as the package composes it, with a write that counts what is staged and prints the receipt as Singular's write does" $ do
        let through = throughWith noFaults
            throughWith faults route plant deposit = do
                world <- newWorld 1_000
                maybe (pure ()) ($ world) plant
                staged <- newIORef 0
                withSystemTempDirectory "registry-short-deposit-command" $ \scratch -> do
                    blueprint <- getEnv "KERI_CHECKPOINT_BLUEPRINT"
                    export <- getDataFileName "deployment-test/fixtures/kli-export-single.cesr"
                    let work = scratch </> "work"
                        identityFile = scratch </> "release-identity.json"
                        recordFile = scratch </> "reference-outputs.json"
                    createDirectory work
                    written <- writeDeploymentFiles identityFile recordFile (deployedIdentity (worldDeployed world)) (deployedRecord (worldDeployed world))
                    either (fail . show) pure written
                    signer <- case route of
                        KeyFileRoute -> pure (SignerKeyFile testKeyFile)
                        VaultRoute -> do
                            vault <- sealed rightPassphrase keyA >>= vaultFileIn work
                            SignerVault vault . Just <$> descriptorHolding rightPassphrase
                    let settings =
                            RegistryRegisterSettings
                                { rgProvider = testProvider 42
                                , rgBlueprint = blueprint
                                , rgSigner = signer
                                , rgConfirmTimeout = Nothing
                                , rgRegistry = worldToken world
                                , rgKliExport = export
                                , rgDeposit = Just deposit
                                }
                    sent0 <- submissionsMade world
                    ((outcome, out), err) <-
                        capturing stderr . capturing stdout . withCurrentDirectory work . try @ExitCode $
                            runRegistryRegisterWith (worldResolver world) (countingWriter staged (runtimeOf faults world)) settings
                    sentAfter <- submissionsMade world
                    stagedBodies <- readIORef staged
                    pure (fromLeft ExitSuccess outcome, out, err, stagedBodies, sentAfter - sent0)
        forM_ [KeyFileRoute, VaultRoute] $ \route ->
            describe (show route) $ do
                it "an identity already registered is refused before any transaction, with the receipt's class and the exit status of that refusal: the family the deposit refusals are held to" $ do
                    export <- loadExport "kli-export-single.cesr"
                    (code, out, _, stagedBodies, sent) <- through route (Just (\world -> plantCheckpoint world (keyOf export))) initialFloor
                    code `shouldBe` exitCodeOf ClientRefusal
                    out `shouldSatisfy` ("\"outcome\": \"client-refusal\"" `isInfixOf`)
                    (stagedBodies, sent) `shouldBe` (0, 0)
                forM_ shortDeposits $ \(what, amount) ->
                    it ("refuses a deposit " <> what <> " in that family, naming the rule and the deposit asked, with no body staged and none sent") $ do
                        (code, out, _, stagedBodies, sent) <- through route Nothing amount
                        code `shouldBe` exitCodeOf ClientRefusal
                        out `shouldSatisfy` ("\"outcome\": \"client-refusal\"" `isInfixOf`)
                        out `shouldSatisfy` ("deposit-below-floor" `isInfixOf`)
                        out `shouldSatisfy` (("the requested deposit of " <> show amount <> " lovelace") `isInfixOf`)
                        -- no body was staged, and none was sent: a premint that was staged and then dropped would count here
                        stagedBodies `shouldBe` 0
                        sent `shouldBe` 0
                it "a booking refused after its window was formed carries the would-be booking's result keys under expected and not at the top of its receipt; what the premint settled stays at the top; a success keeps them at the top" $ do
                    (refusedCode, refusedOut, _, _, _) <- throughWith noFaults{distortEvaluation = \_ _ -> Map.empty} route Nothing initialFloor
                    (_, bookedOut, _, _, _) <- through route Nothing initialFloor
                    let topOf out = case decode (BLC.pack out) of
                            Just (Object o) -> Just (map (T.unpack . Key.toText) (KeyMap.keys o))
                            _ -> Nothing
                        names = map T.unpack (resultKeysOf "registry register")
                        -- what the premint settled: its transaction, its fee and its output
                        settled = ["premint-transaction", "premint-fee", "proof-output"]
                        verdict top
                            | any (`elem` top) names = Left ("the would-be booking's result keys are at the top: " <> show (filter (`elem` top) names))
                            | any (`notElem` top) settled = Left ("the premint's evidence is not at the top: " <> show (filter (`notElem` top) settled))
                            | otherwise = Right ()
                    refusedCode `shouldBe` exitCodeOf ClientRefusal
                    fmap verdict (topOf refusedOut) `shouldBe` Just (Right ())
                    -- the verdict can fail: planned keys at the top, or the premint's evidence moved away from the top
                    verdict ("deadline-ms" : settled) `shouldSatisfy` isLeft
                    verdict ["premint-transaction", "premint-fee"] `shouldSatisfy` isLeft
                    verdict ["premint-transaction", "premint-fee", "proof-output", "deadline-ms"] `shouldSatisfy` isLeft
                    verdict [] `shouldSatisfy` isLeft
                    -- a success keeps its result at the top
                    fmap (\top -> all (`elem` top) names) (topOf bookedOut) `shouldBe` Just True
                it "does not refuse the deposit at the floor: the booking reaches staging" $ do
                    (_, out, _, stagedBodies, _) <- through route Nothing initialFloor
                    out `shouldSatisfy` (not . ("deposit-below-floor" `isInfixOf`))
                    stagedBodies `shouldSatisfy` (> 0)

data Route = KeyFileRoute | VaultRoute
    deriving stock (Show)

{- | Singular's write as a test gives it to a command: the body runs over the runtime given, whose transactions leave by being counted, as a staged
run's leave through the hook that keeps them, and the receipt is made, printed and exited with by Singular's own @finish@, from the failure or the fields the body gives.
-}
countingWriter :: IORef Int -> RegistryRuntime -> RegistryWriter
countingWriter staged runtime command _opened _provider _timeout _token body = do
    let counting = runtime{rtSettle = Just (\_ tx -> modifyIORef' staged (+ 1) >> pure tx)}
        koios =
            KoiosOpened
                { openedRuntime = counting
                , openedStage = \_ -> pure ()
                , openedTransactions = \_ -> pure []
                , openedAcquire = \_ -> fail "a session was acquired"
                }
    code <- finish nullTracer command Nothing $ do
        fields <- body koios counting walletAddress
        pure (receipt command Success fields)
    exitWith code
