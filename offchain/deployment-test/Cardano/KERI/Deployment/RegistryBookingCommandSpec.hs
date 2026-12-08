{-# LANGUAGE NumericUnderscores #-}
{-# LANGUAGE OverloadedStrings #-}
{-# LANGUAGE TypeApplications #-}

{- |
Module      : Cardano.KERI.Deployment.RegistryBookingCommandSpec
Description : @ckeri registry register@ and @ckeri registry fold@ over a chain that keeps its outputs

Each command is run whole, over the chain of "Cardano.KERI.Deployment.RegistryBookingChain",
in a directory of its own: what it prints as it goes, what it refuses and at which
boundary, what it leaves alone. The words a refusal is made of are spelled here.
-}
module Cardano.KERI.Deployment.RegistryBookingCommandSpec (spec, Setup (..), withSetup, openerOver, runCaptured, requestText, keyEnvelope, keyAddressText) where

import Cardano.Crypto.DSIGN.Class (deriveVerKeyDSIGN, rawDeserialiseSignKeyDSIGN)
import Cardano.KERI.Deployment.NodeSocketRuntime
import Cardano.KERI.Deployment.RegistryBookingChain
import Cardano.KERI.Deployment.RegistryBookingCommand
import Cardano.KERI.Deployment.RegistryChain (Observation (..), Refusal (..), RegistryRuntime (..), foldWindow)
import Cardano.KERI.Deployment.RegistryCommandSpec (capturing, capturingLive)
import Cardano.KERI.Deployment.RegistryDeploy (Deployed (..))
import Cardano.KERI.Deployment.RegistryDeploySpec (Faults (..), noFaults, walletAddress)
import Cardano.KERI.Deployment.RegistryFiles (writeDeploymentFiles)
import Cardano.KERI.Deployment.RegistryTestSupport (koiosStyle, testKeyFile, testPayer, testProvider)
import Cardano.KERI.Deployment.RegistryTokenFixture (worldResolver, worldToken)
import Cardano.KERI.Deployment.RegistryTransactions (ValidityPlan (..))
import Cardano.KERI.Deployment.TransactionRuntime (TransactionRuntime (..), renderTransactionId, transactionId)
import Cardano.Ledger.Address (Addr (..), serialiseAddr)
import Cardano.Ledger.BaseTypes (Network (Testnet), TxIx (..))
import Cardano.Ledger.Credential (Credential (..), StakeReference (StakeRefNull))
import Cardano.Ledger.Keys (DSIGN, KeyRole (Payment), VKey (..), hashKey)
import Cardano.Ledger.TxIn (TxIn (..))
import Cardano.Node.Client.N2C.Types (ConnectionLost (..), LocalStateQueryTimeout (..))
import Cardano.Node.Client.Provider (SlotNo (..))
import Codec.Binary.Bech32 qualified as Bech32
import Control.Exception (AsyncException (..), ErrorCall (..), SomeException, throwIO, toException, try)
import Control.Monad (forM_, when)
import Data.Aeson (Value, object, (.=))
import Data.Bifunctor qualified as Bi
import Data.ByteArray.Encoding (Base (Base16), convertFromBase)
import Data.ByteString qualified as BS
import Data.ByteString.Char8 qualified as B8
import Data.Either (fromLeft, isLeft, isRight)
import Data.IORef (modifyIORef', newIORef, readIORef)
import Data.List (isInfixOf)
import Data.Text qualified as T
import Paths_cardano_keri (getDataFileName)
import Singular.CLI.FlagGroup (Signer (..))
import System.Directory (createDirectory, listDirectory, withCurrentDirectory)
import System.Environment (getEnv)
import System.Exit (ExitCode (..))
import System.FilePath ((</>))
import System.IO (hPutStrLn, stderr, stdout)
import System.IO.Temp (withSystemTempDirectory)
import Test.Hspec

-- | A directory with the two files of the deployment, the export, and the settings that name them.
data Setup = Setup
    { setupDirectory :: FilePath
    , setupRegister :: RegistryRegisterSettings
    , setupFold :: RegistryFoldSettings
    }

withSetup :: World -> (Setup -> IO a) -> IO a
withSetup world action = withSystemTempDirectory "registry-booking-command" $ \scratch -> do
    blueprint <- getEnv "KERI_CHECKPOINT_BLUEPRINT"
    export <- getDataFileName "deployment-test/fixtures/kli-export-single.cesr"
    let work = scratch </> "work"
        identityFile = scratch </> "release-identity.json"
        recordFile = scratch </> "reference-outputs.json"
    createDirectory work
    written <-
        writeDeploymentFiles
            identityFile
            recordFile
            (deployedIdentity (worldDeployed world))
            (deployedRecord (worldDeployed world))
    either (fail . show) pure written
    action
        Setup
            { setupDirectory = work
            , setupRegister =
                RegistryRegisterSettings
                    { rgProvider = testProvider 42
                    , rgBlueprint = blueprint
                    , rgSigner = SignerKeyFile testKeyFile
                    , rgConfirmTimeout = Nothing
                    , rgRegistry = worldToken world
                    , rgKliExport = export
                    , rgDeposit = Nothing
                    }
            , setupFold =
                RegistryFoldSettings
                    { rfProvider = testProvider 42
                    , rfBlueprint = blueprint
                    , rfSigner = SignerKeyFile testKeyFile
                    , rfConfirmTimeout = Nothing
                    , rfRegistry = worldToken world
                    , rfPending = []
                    }
            }

-- | The opener over a world, with the payer the command is given and a note of how it was reached.
openerOver :: Faults -> World -> Addr -> IO (RegistryOpener, IO [NodeAccess])
openerOver faults world payer = do
    reached <- newIORef []
    pure
        ( \access use -> do
            modifyIORef' reached (access :)
            use (runtimeOf faults world, payer)
        , reverse <$> readIORef reached
        )

-- | Run an action, and give its exit, what it printed and what it printed as an error.
runCaptured :: IO () -> IO (ExitCode, String, String)
runCaptured action = do
    ((outcome, out), err) <- capturing stderr (capturing stdout (try @ExitCode action))
    pure (fromLeft ExitSuccess outcome, out, err)

requestText :: TxIn -> String
requestText (TxIn txId (TxIx ix)) = T.unpack (renderTransactionId txId) <> "#" <> show ix

spec :: Spec
spec = describe "#351 ckeri registry register and ckeri registry fold" $ around_ withinOneMinute $ do
    describe "register" $ do
        it "checks the entire claimed protected history before submitting the inception booking" $ do
            world <- newJointWorld 1 1_000
            withSetup world $ \setup -> do
                blueprint <- getEnv "KERI_ATTESTED_BLUEPRINT"
                fixture <- getDataFileName "deployment-test/fixtures/keripy-joint-handover.cesr"
                bytes <- BS.readFile fixture
                let path = setupDirectory setup </> "history.cesr"
                    settings = (setupRegister setup){rgBlueprint = blueprint, rgKliExport = path}
                (opener, _) <- openerOver noFaults world walletAddress
                initialSubmissions <- submissionsMade world
                -- A partial final attachment cannot certify the claimed tip.
                BS.writeFile path (BS.init bytes)
                (code, _, _) <- runCaptured (runRegistryRegisterOver (hPutStrLn stderr) (worldResolver world) (koiosStyle opener) settings)
                code `shouldBe` ExitFailure 1
                submissionsMade world `shouldReturn` initialSubmissions
                receipts <- either fail pure (incompleteHandovers bytes)
                let refusals =
                        [ "receipt-quorum: the witnesses' receipts verified are fewer than the rotation's threshold"
                        , "joint-witness: rotation 1 requires 4 distinct predecessor receipts; verified 0"
                        , "joint-witness: rotation 1 requires 4 distinct predecessor receipts; verified 0"
                        ]
                length receipts `shouldBe` length refusals
                forM_ (zip receipts refusals) $ \(offered, refusal) -> do
                    BS.writeFile path offered
                    (refused, _, reason) <- runCaptured (runRegistryRegisterOver (hPutStrLn stderr) (worldResolver world) (koiosStyle opener) settings)
                    refused `shouldBe` ExitFailure 1
                    lines reason
                        `shouldBe` [ "ckeri: not for mainnet"
                                   , "ckeri: kli-export-invalid: " <> path <> ": " <> refusal
                                   , "nothing was submitted; nothing was spent"
                                   ]
                    submissionsMade world `shouldReturn` initialSubmissions
                BS.writeFile path bytes
                (ok, out, err) <- runCaptured (runRegistryRegisterOver (hPutStrLn stderr) (worldResolver world) (koiosStyle opener) settings)
                (ok, err) `shouldSatisfy` ((== ExitSuccess) . fst)
                out `shouldSatisfy` ("booking-output:" `isInfixOf`)
        it "prints the window, the deadline and the time left before it submits, then the booking and its output as it settles" $ do
            world <- newWorld 1_000
            withSetup world $ \setup -> do
                (opener, reachedBy) <- openerOver noFaults world walletAddress
                (code, out, _err) <- withCurrentDirectory (setupDirectory setup) (runCaptured (runRegistryRegisterOver (hPutStrLn stderr) (worldResolver world) (koiosStyle opener) (setupRegister setup)))
                code `shouldBe` ExitSuccess
                transactions <- accepted world
                let booking = last transactions
                    premint = last (init transactions)
                    txText = T.unpack (renderTransactionId (transactionId booking))
                    premintText = T.unpack (renderTransactionId (transactionId premint))
                    linesOut = lines out
                    position needle = length (takeWhile (not . (needle `isInfixOf`)) linesOut)
                -- spelled values: tip slot 10000 of one-second slots from the origin; five slots wide; 90 s to process
                out `shouldSatisfy` ("validity-interval-slots: 10000..10005" `isInfixOf`)
                out `shouldSatisfy` ("validity-interval-ms: 1800010000000..1800010005000" `isInfixOf`)
                out `shouldSatisfy` ("deadline-ms: 1800010095000" `isInfixOf`)
                -- the premint is signed first: half a second of the chain's clock less is left than for a booking alone
                out `shouldSatisfy` ("time-left-ms: 93400" `isInfixOf`)
                out `shouldSatisfy` (("premint-transaction: " <> premintText) `isInfixOf`)
                out `shouldSatisfy` (("proof-output: " <> premintText <> "#0") `isInfixOf`)
                out `shouldSatisfy` (("booking-transaction: " <> txText) `isInfixOf`)
                out `shouldSatisfy` (("booking-output: " <> txText <> "#0") `isInfixOf`)
                -- in the order the transactions happen
                (position "premint-transaction" < position "validity-interval-ms") `shouldBe` True
                (position "validity-interval-ms" < position "booking-transaction") `shouldBe` True
                (position "deadline-ms" < position "booking-transaction") `shouldBe` True
                (position "booking-transaction" < position "booking-output") `shouldBe` True
                -- it says what it cannot see
                out `shouldSatisfy` ("cannot see a terminal key or another pending booking" `isInfixOf`)
                out `shouldSatisfy` ("the fold is where a duplicate is stopped" `isInfixOf`)
                -- it reached the node as it was told, and left nothing in its directory
                reachedBy >>= (`shouldBe` [NodeAccess 42 "" testPayer (KeyFile testKeyFile) 600 Nothing])
                listDirectory (setupDirectory setup) >>= (`shouldBe` [])
        it "flushes the window before the booking is submitted, so whoever pipes it has it first" $ do
            world <- newWorld 1_000
            withSetup world $ \setup -> do
                (opener, _) <- openerOver noFaults world walletAddress
                (liveAtSubmission, _) <-
                    capturingLive stdout $ \readLive -> do
                        seen <- newIORef ""
                        let probed access use =
                                opener access $ \(runtime, payer) ->
                                    use
                                        ( runtime
                                            { rtTransactions =
                                                (rtTransactions runtime)
                                                    { trSubmit = \tx -> do
                                                        readLive >>= writeSeen seen
                                                        trSubmit (rtTransactions runtime) tx
                                                    }
                                            }
                                        , payer
                                        )
                        _ <- try @ExitCode (runRegistryRegisterOver (hPutStrLn stderr) (worldResolver world) (koiosStyle probed) (setupRegister setup))
                        readIORef seen
                liveAtSubmission `shouldSatisfy` ("deadline-ms: " `isInfixOf`)
                liveAtSubmission `shouldSatisfy` ("time-left-ms: " `isInfixOf`)
                liveAtSubmission `shouldSatisfy` (not . ("booking-transaction" `isInfixOf`))
        it "refuses an identity already registered here by name, before any transaction, as the command's refusal" $ do
            world <- newWorld 1_000
            export <- loadExport "kli-export-single.cesr"
            plantCheckpoint world (keyOf export)
            withSetup world $ \setup -> do
                (opener, _) <- openerOver noFaults world walletAddress
                sent0 <- submissionsMade world
                (code, _out, err) <- runCaptured (runRegistryRegisterOver (hPutStrLn stderr) (worldResolver world) (koiosStyle opener) (setupRegister setup))
                code `shouldBe` ExitFailure 1
                err `shouldSatisfy` ("already registered in this registry" `isInfixOf`)
                err `shouldSatisfy` ("nothing was submitted; nothing was spent" `isInfixOf`)
                err `shouldSatisfy` ("refused by the command, before any transaction" `isInfixOf`)
                submissionsMade world >>= (`shouldBe` sent0)
        it "says which boundary refused a transaction: the node's evaluation, or the ledger" $ do
            world1 <- newWorld 1_000
            withSetup world1 $ \setup -> do
                (opener, _) <- openerOver noFaults{distortEvaluation = \_ _ -> mempty} world1 walletAddress
                (code, _, err) <- runCaptured (runRegistryRegisterOver (hPutStrLn stderr) (worldResolver world1) (koiosStyle opener) (setupRegister setup))
                code `shouldBe` ExitFailure 1
                err `shouldSatisfy` ("refused by the local evaluation of the transaction" `isInfixOf`)
            world2 <- newWorld 1_000
            withSetup world2 $ \setup -> do
                base <- submissionsMade world2
                (opener, _) <- openerOver noFaults{rejectSubmissionAt = Just base} world2 walletAddress
                (code, _, err) <- runCaptured (runRegistryRegisterOver (hPutStrLn stderr) (worldResolver world2) (koiosStyle opener) (setupRegister setup))
                code `shouldBe` ExitFailure 1
                err `shouldSatisfy` ("refused by the provider" `isInfixOf`)
        it "refuses an export it cannot read, by name, before the node is reached" $ do
            world <- newWorld 1_000
            withSetup world $ \setup -> do
                (opener, reachedBy) <- openerOver noFaults world walletAddress
                (code, _, err) <-
                    runCaptured (runRegistryRegisterOver (hPutStrLn stderr) (worldResolver world) (koiosStyle opener) (setupRegister setup){rgKliExport = setupDirectory setup </> "missing.cesr"})
                code `shouldBe` ExitFailure 1
                err `shouldSatisfy` ("kli-export-invalid" `isInfixOf`)
                reachedBy >>= (`shouldBe` [])

    describe "the node's time" $ do
        it "recognises the pin's own forecast refusal and nothing else: a timeout, a lost connection and an unrelated failure end the observation at the failed read, whatever the stage; a cancellation is not a failure" $ do
            let origin = 1_800_000_000_000 :: Integer
                failures =
                    [ ("a query timeout", toException (LocalStateQueryTimeout 1_000_000))
                    , ("a lost connection", toException ConnectionLost)
                    , ("an unrelated failure", toException (userError "the disk is full"))
                    , ("another error call", toException (ErrorCall "queryUTxOByTxIn: era mismatch"))
                    ]
            forM_ failures $ \(label :: String, failure) ->
                forM_ [1, 2, 5, 13 :: Int] $ \failingCall -> do
                    calls <- newIORef (0 :: Int)
                    let toSlot ms = do
                            modifyIORef' calls (+ 1)
                            n <- readIORef calls
                            when (n == failingCall) $ throwIO failure
                            when (ms > origin + 10_003_999) pinRefusal
                            pure (SlotNo (fromInteger ((ms - origin) `div` 1_000)))
                    outcome <- try @SomeException (observeFrom (pure (SlotNo 10_000)) toSlot (origin + 10_004_100))
                    -- the failed read ends the observation: it is the failure, and no read follows it
                    (label, failingCall, either show (const "an observation") outcome) `shouldBe` (label, failingCall, show failure)
                    readIORef calls >>= (\n -> (label, failingCall, n) `shouldBe` (label, failingCall, failingCall))
            -- a cancellation passes through as itself
            forM_ [1, 4 :: Int] $ \failingCall -> do
                calls <- newIORef (0 :: Int)
                let toSlot ms = do
                        modifyIORef' calls (+ 1)
                        n <- readIORef calls
                        when (n == failingCall) $ throwIO UserInterrupt
                        when (ms > origin + 10_003_999) pinRefusal
                        pure (SlotNo (fromInteger ((ms - origin) `div` 1_000)))
                outcome <- try @AsyncException (observeFrom (pure (SlotNo 10_000)) toSlot (origin + 10_004_100))
                either show (const "an observation") outcome `shouldBe` show UserInterrupt
                readIORef calls >>= (`shouldBe` failingCall)
        it "observes a clock beyond the node's forecast without asking for it to be converted: the forecast, the tip start and the slot length are exact" $ do
            let origin = 1_800_000_000_000 :: Integer
                forecastEnd = origin + 10_003_999
                toSlot ms = do
                    when (ms > forecastEnd) pinRefusal
                    pure (SlotNo (fromInteger ((ms - origin) `div` 1_000)))
            reads' <- newIORef (0 :: Int)
            observed <-
                observeFrom (modifyIORef' reads' (+ 1) >> pure (SlotNo 10_000)) toSlot (origin + 10_004_100)
            observed
                `shouldBe` Observation
                    { obsTipSlot = SlotNo 10_000
                    , obsTipStartMs = origin + 10_000_000
                    , obsSlotLengthMs = 1_000
                    , obsClockMs = origin + 10_004_100
                    , obsHorizonSlot = SlotNo 10_003
                    }
            readIORef reads' >>= (`shouldBe` 1)
            -- the decision on it is W4, with the clock as sampled
            foldWindow observed 5_000 (origin + 10_095_000)
                `shouldBe` Left (NoIntervalYet (origin + 10_095_000) (origin + 10_004_100))
        it "keeps a clock conflict and an established expiry under a short forecast: W2 and W1, not W4" $ do
            let origin = 1_800_000_000_000 :: Integer
                toSlot forecastEnd ms = do
                    when (ms > forecastEnd) pinRefusal
                    pure (SlotNo (fromInteger ((ms - origin) `div` 1_000)))
                forecast = origin + 10_003_999
            -- tip 10000, the clock far beyond the forecast, the deadline just after the tip's start
            conflict <- observeFrom (pure (SlotNo 10_000)) (toSlot forecast) (origin + 10_600_100)
            foldWindow conflict 5_000 (origin + 10_000_050)
                `shouldBe` Left (TimeEvidenceConflicts (origin + 10_600_100) (origin + 10_000_050) (origin + 10_000_000))
            -- the chain has reached the deadline: the tip's slot starts at it
            reached <- observeFrom (pure (SlotNo 10_000)) (toSlot forecast) (origin + 10_600_100)
            foldWindow reached 5_000 (origin + 10_000_000) `shouldBe` Left (DeadlineReached (origin + 10_000_000))
        it "keeps exact slot boundaries for a clock far ahead of an old tip that the node converts" $
            forM_ [1_000, 700, 250] $ \slotMs -> do
                let origin = 1_800_000_000_000 :: Integer
                    toSlot ms = do
                        when (ms < origin) pinRefusal
                        pure (SlotNo (fromInteger ((ms - origin) `div` slotMs)))
                    clock = origin + 10_601 * slotMs + 100
                observed <- observeFrom (pure (SlotNo 10_000)) toSlot clock
                obsTipStartMs observed `shouldBe` origin + 10_000 * slotMs
                obsSlotLengthMs observed `shouldBe` slotMs
                -- a tip so old and a clock so far ahead: the plan starts in the clock's slot
                case foldWindow observed (5 * slotMs) (origin + 10_695 * slotMs) of
                    Right plan -> lowerSlot plan `shouldBe` SlotNo 10_601
                    Left refusal -> expectationFailure ("not a plan: " <> show refusal)
        it "takes a request reference only with an index a transaction can have" $ do
            let transaction = concat (replicate 32 "ab")
            parseRequestReference (transaction <> "#0") `shouldSatisfy` isRight
            parseRequestReference (transaction <> "#65535") `shouldSatisfy` isRight
            parseRequestReference (transaction <> "#65536") `shouldSatisfy` isLeft
            parseRequestReference (transaction <> "#-1") `shouldSatisfy` isLeft
            parseRequestReference (transaction <> "#4294967296") `shouldSatisfy` isLeft
  where
    writeSeen ref text = modifyIORef' ref (const text)

{- | What the pinned client raises for an instant past the node's forecast: a plain error
call from the interpreter's refusal (N2C/Provider.hs, queryWallclockToSlot).
-}
pinRefusal :: IO a
pinRefusal =
    throwIO
        ( ErrorCall
            "posixMsToSlot: PastHorizon {pastHorizonCallStack = [], pastHorizonExpression = Some (EDict []), pastHorizonSummary = []}"
        )

-- | A payment signing key in the shape the key files have: a throwaway used only by tests.
keyEnvelope :: Value
keyEnvelope =
    object
        [ "type" .= ("PaymentSigningKeyShelley_ed25519" :: String)
        , "description" .= ("Payment Signing Key" :: String)
        , "cborHex" .= ("582083c69e0facc37e938558a50b4335f0ca9855857bb5625f583a68464f54496bde" :: String)
        ]

-- | The testnet address of that key.
keyAddress :: Addr
keyAddress =
    case convertFromBase Base16 (B8.pack "83c69e0facc37e938558a50b4335f0ca9855857bb5625f583a68464f54496bde") :: Either String BS.ByteString of
        Left failure -> error ("test key: " <> failure)
        Right bytes -> case rawDeserialiseSignKeyDSIGN @DSIGN bytes of
            Nothing -> error "test key: not an Ed25519 signing key"
            Just signingKey ->
                Addr Testnet (KeyHashObj (hashKey (VKey (deriveVerKeyDSIGN signingKey) :: VKey Payment))) StakeRefNull

-- | The testnet address of that key, as the commands take it.
keyAddressText :: T.Text
keyAddressText =
    either (error . ("test address: " <>)) id $ do
        hrp <- Bi.first show (Bech32.humanReadablePartFromText "addr_test")
        Bi.first show (Bech32.encode hrp (Bech32.dataPartFromBytes (serialiseAddr keyAddress)))
