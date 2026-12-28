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
module Cardano.KERI.Deployment.RegistryBookingCommandSpec (spec, Setup (..), withSetup, openerOver, runCaptured, requestText, keyEnvelope, keyAddressText, writerReading, liveProvider) where

import Cardano.Crypto.DSIGN.Class (deriveVerKeyDSIGN, rawDeserialiseSignKeyDSIGN)
import Cardano.KERI.AID.Application (RegistrationData (..))
import Cardano.KERI.Deployment.RecordedHistory (outputsSession)
import Cardano.KERI.Deployment.Registry.Chain (Observation (..), RegistryRuntime (..))
import Cardano.KERI.Deployment.Registry.Command.Common (RegistryWriter, parseRequestReference)
import Cardano.KERI.Deployment.Registry.Command.Fold (RegistryFoldSettings (..), runRegistryFoldWith)
import Cardano.KERI.Deployment.Registry.Command.Register (Asking (..), RegistryRegisterSettings (..), asker, runRegistryRegisterAsking, runRegistryRegisterWith)
import Cardano.KERI.Deployment.Registry.Command.Return (RegistryReturnSettings (..), runRegistryReturnWith)
import Cardano.KERI.Deployment.Registry.Deploy (Deployed (..))
import Cardano.KERI.Deployment.Registry.Files (writeDeploymentFiles)
import Cardano.KERI.Deployment.Registry.Register (registerRegistration)
import Cardano.KERI.Deployment.Registry.Request (registrationOfOutput)
import Cardano.KERI.Deployment.RegistryBookingChain
import Cardano.KERI.Deployment.RegistryDeploySpec (Chain (..), Faults (..), noFaults, walletAddress)
import Cardano.KERI.Deployment.RegistrySingularFold (sessionOf)
import Cardano.KERI.Deployment.RegistryTestSupport (Provided (..), Reached (..), Scripted, providerOver, receiptField, scriptedFoldWriter, scriptedWriter, testKeyFile, testPayer, testProvider, unreadableProvider)
import Cardano.KERI.Deployment.RegistryTokenFixture (worldResolver, worldToken)
import Cardano.KERI.Deployment.TransactionRuntime (renderTransactionId, transactionId)
import Cardano.KERI.TestSupport.Capture (runCaptured)
import Cardano.Ledger.Address (Addr (..), serialiseAddr)
import Cardano.Ledger.BaseTypes (Network (Testnet), TxIx (..))
import Cardano.Ledger.Credential (Credential (..), StakeReference (StakeRefNull))
import Cardano.Ledger.Keys (DSIGN, KeyRole (Payment), VKey (..), hashKey)
import Cardano.Ledger.TxIn (TxIn (..))
import Codec.Binary.Bech32 qualified as Bech32
import Control.Concurrent (threadDelay)
import Control.Monad (forM_)
import Data.Aeson (Value (..), decode, object, toJSON, (.=))
import Data.Aeson.Key qualified as Key
import Data.Aeson.KeyMap qualified as KeyMap
import Data.Bifunctor qualified as Bi
import Data.ByteArray.Encoding (Base (Base16), convertFromBase)
import Data.ByteString qualified as BS
import Data.ByteString.Char8 qualified as B8
import Data.ByteString.Lazy qualified as BL
import Data.Char (chr, ord)
import Data.Either (isLeft, isRight)
import Data.IORef (IORef, atomicModifyIORef', modifyIORef', newIORef, readIORef, writeIORef)
import Data.List (isInfixOf)
import Data.Map.Strict qualified as Map
import Data.Maybe (isJust)
import Data.Text qualified as T
import Data.Text.Encoding (encodeUtf8)
import Paths_cardano_keri (getDataFileName)
import Singular.CLI.Failure (failWith, failWithFields)
import Singular.CLI.FlagGroup (Signer (..))
import Singular.CLI.Live (receipt)
import Singular.CLI.Receipt (OutcomeClass (..), exitCodeOf)
import Singular.CLI.Trace (noTraceRequest)
import Singular.Registry.Evidence (NoWitness)
import Singular.Registry.LedgerProvider (AcquireFailure (..), LedgerProvider (..), ReadFailure (..), Session (..))
import System.Directory (createDirectory, listDirectory, withCurrentDirectory)
import System.Environment (getEnv)
import System.Exit (ExitCode (..))
import System.FilePath ((</>))
import System.IO.Temp (withSystemTempDirectory)
import Test.Hspec
import Test.Hspec.QuickCheck (prop)
import Test.QuickCheck (Gen, arbitraryUnicodeChar, choose, elements, forAll, oneof, suchThat)

-- | A directory with the two files of the deployment, the export, and the settings that name them.
data Setup = Setup
    { setupDirectory :: FilePath
    , setupRegister :: RegistryRegisterSettings
    , setupFold :: RegistryFoldSettings
    }

withSetup :: World -> (Setup -> IO a) -> IO a
withSetup world action = withSystemTempDirectory "registry-booking-command" $ \scratch -> do
    blueprint <- getEnv "KERI_ATTESTED_BLUEPRINT"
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
                    , rgTrace = noTraceRequest
                    , rgRegistry = worldToken world
                    , rgKliExport = export
                    , rgDeposit = Nothing
                    , rgYes = False
                    }
            , setupFold =
                RegistryFoldSettings
                    { rfProvider = testProvider 42
                    , rfBlueprint = blueprint
                    , rfSigner = SignerKeyFile testKeyFile
                    , rfConfirmTimeout = Nothing
                    , rfTrace = noTraceRequest
                    , rfRegistry = worldToken world
                    , rfPending = []
                    }
            }

-- | The opener over a world, with the payer the command is given and a note of how it was reached.
openerOver :: Faults -> World -> Addr -> IO (Scripted, IO [Reached])
openerOver faults world payer = do
    reached <- newIORef []
    pure
        ( \access use -> do
            modifyIORef' reached (access :)
            use (runtimeOf faults world, payer)
        , reverse <$> readIORef reached
        )

-- | What the world's clock charges for each signing through its runtime (RegistryBookingChain, `transactionsOf`).
signingCharge :: Integer
signingCharge = 500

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
                (code, _, _) <- runCaptured (runRegistryRegisterWith (worldResolver world) (scriptedWriter opener) settings)
                code `shouldBe` exitCodeOf ClientRefusal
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
                    (refused, out, err) <- runCaptured (runRegistryRegisterWith (worldResolver world) (scriptedWriter opener) settings)
                    refused `shouldBe` exitCodeOf ClientRefusal
                    -- the refusal is the receipt: its reason names the cause, the zero spend is a field of its own, and standard error holds only the banner
                    receiptField "reason" out `shouldBe` Just ("kli-export-invalid: " <> path <> ": " <> refusal)
                    receiptField "spend" out `shouldBe` Just "nothing was submitted; nothing was spent"
                    lines err `shouldBe` ["ckeri: not for mainnet"]
                    submissionsMade world `shouldReturn` initialSubmissions
                BS.writeFile path bytes
                (ok, out, err) <- runCaptured (runRegistryRegisterWith (worldResolver world) (scriptedWriter opener) settings)
                (ok, err) `shouldSatisfy` ((== ExitSuccess) . fst)
                receiptField "booking-output" out `shouldSatisfy` isJust
        it "books the premint and the booking, and reports the window, the deadline, the time left, the premint, the booking and its output in the receipt" $ do
            world <- newWorld 1_000
            withSetup world $ \setup -> do
                (opener, reachedBy) <- openerOver noFaults world walletAddress
                (code, out, _err) <- withCurrentDirectory (setupDirectory setup) (runCaptured (runRegistryRegisterWith (worldResolver world) (writerReading (liveProvider world) opener) (setupRegister setup)))
                code `shouldBe` ExitSuccess
                transactions <- accepted world
                let booking = last transactions
                    premint = last (init transactions)
                    txText = T.unpack (renderTransactionId (transactionId booking))
                    premintText = T.unpack (renderTransactionId (transactionId premint))
                    field label = receiptField label out
                -- spelled values: tip slot 10000 of one-second slots from the origin; five slots wide; 90 s to process
                field "validity-interval-slots" `shouldBe` Just "10000..10005"
                field "validity-interval-ms" `shouldBe` Just "1800010000000..1800010005000"
                field "deadline-ms" `shouldBe` Just "1800010095000"
                -- the window leaves 94900 ms; each signing through the runtime is charged 500 ms of the world's clock: the premint is signed to be evaluated, to be evaluated again at the units it declares, and to be settled; the booking is signed to be evaluated and to be evaluated again at the units it declares. The booking's final signing belongs to Singular's submit core and follows the report, so it is not charged.
                field "time-left-ms" `shouldBe` Just (show (94_900 - 5 * signingCharge :: Integer))
                field "premint-transaction" `shouldBe` Just premintText
                field "proof-output" `shouldBe` Just (premintText <> "#0")
                field "booking-transaction" `shouldBe` Just txText
                field "booking-output" `shouldBe` Just (txText <> "#0")
                -- it says what it checked and what it cannot see
                fmap ("the requests the provider shows pending for this identifier" `isInfixOf`) (field "note") `shouldBe` Just True
                fmap ("it cannot see a terminal key, and the provider may omit a request" `isInfixOf`) (field "note") `shouldBe` Just True
                fmap ("the fold is where a duplicate is stopped" `isInfixOf`) (field "note") `shouldBe` Just True
                -- it reached the write as it was told, and left nothing in its directory
                reached <- reachedBy
                map reachedSigner reached `shouldBe` [SignerKeyFile testKeyFile]
                map reachedProvider reached `shouldBe` [testProvider 42]
                map reachedPayer reached `shouldBe` [testPayer]
                map reachedTimeout reached `shouldBe` [Nothing]
                map reachedToken reached `shouldBe` [worldToken world]
                listDirectory (setupDirectory setup) >>= (`shouldBe` [])
        it "refuses an identity already registered here by name, before any transaction, as the command's refusal" $ do
            world <- newWorld 1_000
            export <- loadExport "kli-export-single.cesr"
            plantCheckpoint world (keyOf export)
            withSetup world $ \setup -> do
                (opener, _) <- openerOver noFaults world walletAddress
                sent0 <- submissionsMade world
                (code, out, _err) <- runCaptured (runRegistryRegisterWith (worldResolver world) (scriptedWriter opener) (setupRegister setup))
                code `shouldBe` exitCodeOf ClientRefusal
                out `shouldSatisfy` ("already registered in this registry" `isInfixOf`)
                out `shouldSatisfy` ("nothing was submitted; nothing was spent" `isInfixOf`)
                out `shouldSatisfy` ("refused by the command, before any transaction" `isInfixOf`)
                submissionsMade world >>= (`shouldBe` sent0)
        it "says which boundary refused a transaction: the local evaluation of it" $ do
            world <- newWorld 1_000
            withSetup world $ \setup -> do
                (opener, _) <- openerOver noFaults{distortEvaluation = \_ _ -> mempty} world walletAddress
                (code, out, _) <- runCaptured (runRegistryRegisterWith (worldResolver world) (scriptedWriter opener) (setupRegister setup))
                code `shouldBe` exitCodeOf ClientRefusal
                out `shouldSatisfy` ("refused by the local evaluation of the transaction" `isInfixOf`)
        it "refuses an export it cannot read, naming the file and the cause, before the node is reached" $ do
            world <- newWorld 1_000
            withSetup world $ \setup -> do
                (opener, reachedBy) <- openerOver noFaults world walletAddress
                let unreadable =
                        [ (setupDirectory setup </> "missing.cesr", "it does not exist")
                        , (setupDirectory setup, "it is a directory")
                        ]
                forM_ unreadable $ \(path, cause) -> do
                    (code, out, err) <- runCaptured (runRegistryRegisterWith (worldResolver world) (scriptedWriter opener) (setupRegister setup){rgKliExport = path})
                    code `shouldBe` exitCodeOf ClientRefusal
                    receiptField "reason" out `shouldBe` Just ("kli-export-invalid: " <> path <> ": cannot read the export file: " <> cause <> "\nnothing was submitted; nothing was spent")
                    receiptField "spend" out `shouldBe` Just "nothing was submitted; nothing was spent"
                    lines err `shouldBe` ["ckeri: not for mainnet"]
                reachedBy >>= (`shouldBe` [])
        it "keeps the registry's booking width and the slot's length in milliseconds as fields of the refusal, and says them in seconds" $ do
            world <- newWorld 6_000
            withSetup world $ \setup -> do
                (opener, _) <- openerOver noFaults world walletAddress
                (code, out, _) <- withCurrentDirectory (setupDirectory setup) (runCaptured (runRegistryRegisterWith (worldResolver world) (scriptedWriter opener) (setupRegister setup)))
                code `shouldBe` exitCodeOf ClientRefusal
                receiptField "reason" out `shouldSatisfy` maybe False ("booking-width-below-slot-length: the registry's booking width 5 s is shorter than a slot of 6 s" `isInfixOf`)
                (receiptField "booking-width-ms" out, receiptField "slot-length-ms" out) `shouldBe` (Just "5000", Just "6000")
        it "keeps the machine's clock in milliseconds as a field of a refusal that finds no slot to book in, and says it in UTC" $ do
            world <- newWorld 1_000
            withSetup world $ \setup -> do
                (opener, _) <- openerOver noFaults world walletAddress
                calls <- newIORef (0 :: Int)
                -- the first two observations are read before anything is sent, the third is the premint's as it is sent
                let noSlotAfterThePremint runtime =
                        runtime
                            { rtObserve = do
                                n <- atomicModifyIORef' calls (\c -> (c + 1, c))
                                observed <- rtObserve runtime
                                pure (if n >= 3 then observed{obsHorizonSlot = obsTipSlot observed} else observed)
                            }
                    wrapped access use = opener access (\(runtime, payer) -> use (noSlotAfterThePremint runtime, payer))
                (code, out, _) <- withCurrentDirectory (setupDirectory setup) (runCaptured (runRegistryRegisterWith (worldResolver world) (scriptedWriter wrapped) (setupRegister setup)))
                code `shouldBe` exitCodeOf ClientRefusal
                -- the clock reads 10:46:41.600 UTC, a second and six tenths after the tip slot starts (the tip slot 10000 of one-second slots from the origin): the world charges 500 ms for each of the premint's three signings, to be evaluated, to be evaluated again at the units it declares, and to be settled
                receiptField "reason" out `shouldSatisfy` maybe False ("no-interval-yet: the provider's forecast shows no slot to book in at the machine's clock (2027-01-15T10:46:41.600Z)" `isInfixOf`)
                -- the field is that reading to the millisecond, not seconds and not rounded
                receiptField "machine-clock-ms" out `shouldBe` Just "1800010001600"

    describe "#713 register with a booking already pending" $ do
        it "says so before it books, with the booking's output, deposit and deadline, and goes on when nobody is at a terminal" $
            withPending $ \waiting -> do
                (code, out, err) <- bookAgain waiting nobody (pendingSettings waiting)
                (code, receiptField "outcome" out) `shouldBe` (ExitSuccess, Just "success")
                err `shouldSatisfy` (("the provider shows a booking already pending for this identifier: output " <> pendingRef waiting) `isInfixOf`)
                err `shouldSatisfy` (("deposit " <> show (pendingDeposit waiting) <> " lovelace") `isInfixOf`)
                err `shouldSatisfy` (("(" <> pendingDeadline waiting <> " ms)") `isInfixOf`)
                err `shouldSatisfy` ("a second booking locks another deposit until its deadline, and at most one of them can be folded" `isInfixOf`)
                err `shouldSatisfy` (not . ("Book it a second time?" `isInfixOf`))
                receiptValue "pending-requests" out
                    `shouldBe` Just (toJSON [object ["output" .= pendingRef waiting, "deposit-lovelace" .= show (pendingDeposit waiting), "deadline-ms" .= pendingDeadline waiting]])
                submissionsMade (pendingWorld waiting) >>= (`shouldSatisfy` (> pendingSent waiting))
        it "asks once at a terminal, and books nothing unless the answer is yes" $
            forM_ [Just "", Just "n", Just "no", Just "yess", Nothing] $ \answer ->
                withPending $ \waiting -> do
                    asked <- newIORef []
                    (code, out, _) <- bookAgain waiting (answering asked answer) (pendingSettings waiting)
                    readIORef asked >>= (`shouldBe` ["Book it a second time? [y/N]"])
                    code `shouldBe` exitCodeOf ClientRefusal
                    out `shouldSatisfy` ("not booked: a booking is already pending for this identifier; nothing was signed or spent" `isInfixOf`)
                    submissionsMade (pendingWorld waiting) >>= (`shouldBe` pendingSent waiting)
        it "books at a terminal when the answer is yes" $
            forM_ ["y", "Y", "yes"] $ \answer ->
                withPending $ \waiting -> do
                    asked <- newIORef []
                    (code, _, _) <- bookAgain waiting (answering asked (Just answer)) (pendingSettings waiting)
                    code `shouldBe` ExitSuccess
                    readIORef asked >>= (`shouldBe` ["Book it a second time? [y/N]"])
                    submissionsMade (pendingWorld waiting) >>= (`shouldSatisfy` (> pendingSent waiting))
        it "takes --yes for the answer: it says so and does not ask" $
            withPending $ \waiting -> do
                asked <- newIORef []
                (code, _, err) <- bookAgain waiting (answering asked (Just "n")) (pendingSettings waiting){rgYes = True}
                code `shouldBe` ExitSuccess
                readIORef asked >>= (`shouldBe` [])
                err `shouldSatisfy` ("the provider shows a booking already pending" `isInfixOf`)
        it "reports nothing when the provider shows none for the identifier, another identifier's booking included" $ do
            world <- newWorld 1_000
            other <- loadExport "kli-export-2-of-5.cesr"
            _ <- registerRegistration (runtimeOf noFaults world) (const (pure ())) (registerRequestOf world other) >>= either (fail . show) pure
            withSetup world $ \setup -> do
                (opener, _) <- openerOver noFaults world walletAddress
                asked <- newIORef []
                (code, out, err) <- runCaptured (runRegistryRegisterAsking (answering asked (Just "n")) (worldResolver world) (writerReading (liveProvider world) opener) (setupRegister setup))
                code `shouldBe` ExitSuccess
                readIORef asked >>= (`shouldBe` [])
                err `shouldSatisfy` (not . ("pending" `isInfixOf`))
                receiptValue "pending-requests" out `shouldBe` Nothing
                receiptField "note" out `shouldBe` Just "this checks the registry's checkpoint address and the requests the provider shows pending for this identifier: it cannot see a terminal key, and the provider may omit a request; the fold is where a duplicate is stopped"
        it "says that the pending requests could not be read, and books" $ do
            world <- newWorld 1_000
            withSetup world $ \setup -> do
                (opener, _) <- openerOver noFaults world walletAddress
                sent0 <- submissionsMade world
                (code, out, err) <- runCaptured (runRegistryRegisterWith (worldResolver world) (writerReading (unreadableProvider (AcquisitionReadFailure (BackendReadFailure "secret-in-the-reason"))) opener) (setupRegister setup))
                code `shouldBe` ExitSuccess
                err `shouldSatisfy` ("the requests pending for this identifier could not be read from the provider; a booking may already be waiting" `isInfixOf`)
                (out <> err) `shouldSatisfy` (not . ("secret-in-the-reason" `isInfixOf`))
                receiptField "pending-requests-read" out `shouldBe` Just "failed"
                receiptValue "pending-requests" out `shouldBe` Nothing
                receiptField "note" out `shouldBe` Just "this checks the registry's checkpoint address only: it cannot see a terminal key, and the pending requests were not read; the fold is where a duplicate is stopped"
                submissionsMade world >>= (`shouldSatisfy` (> sent0))
        it "keeps what was pending in the receipt when the node gives no answer to the booking" $
            withPending $ \waiting -> do
                -- the premint of this run settles; the booking, the second thing this run waits for, is never seen
                (opener, _) <- openerOver noFaults{failObservationAt = Just (pendingObserved waiting + 1)} (pendingWorld waiting) walletAddress
                (code, out, _) <- bookAgainThrough (writerReading (liveProvider (pendingWorld waiting)) opener) waiting nobody (pendingSettings waiting)
                code `shouldBe` exitCodeOf Partial
                out `shouldSatisfy` ("was accepted by the node" `isInfixOf`)
                receiptValue "pending-requests" out `shouldBe` Just (listedAs waiting)
        it "keeps that the pending requests were not read when the node gives no answer to the booking" $
            withPending $ \waiting -> do
                (opener, _) <- openerOver noFaults{failObservationAt = Just (pendingObserved waiting + 1)} (pendingWorld waiting) walletAddress
                (code, out, _) <- bookAgainThrough (writerReading unread opener) waiting nobody (pendingSettings waiting)
                code `shouldBe` exitCodeOf Partial
                receiptField "pending-requests-read" out `shouldBe` Just "failed"
        it "keeps what was pending, or that it was not read, when the write fails after the booking was built, as for a bundle that lacks a producer" $
            withPending $ \waiting -> do
                (_, listed, _) <- bookAgainThrough (failingAfterTheBody (writerReading (liveProvider (pendingWorld waiting)) (pendingOpener waiting))) waiting nobody (pendingSettings waiting)
                listed `shouldSatisfy` ("producer not held" `isInfixOf`)
                receiptValue "pending-requests" listed `shouldBe` Just (listedAs waiting)
                (_, notRead, _) <- bookAgainThrough (failingAfterTheBody (writerReading unread (pendingOpener waiting))) waiting nobody (pendingSettings waiting)
                receiptField "pending-requests-read" notRead `shouldBe` Just "failed"
        it "names the pending requests, or that they were not read, once in the whole receipt however the run ends" $ do
            let endings :: [(String, ExitCode, RegistryWriter -> RegistryWriter, Pending -> Faults)]
                endings =
                    [ ("booked", ExitSuccess, id, const noFaults)
                    , ("the node refuses a member of the vault's bundle", exitCodeOf LedgerRefusal, stoppedFromVault LedgerRefusal "a member was refused by the node", const noFaults)
                    , ("a stop after the vault's bundle was sent", exitCodeOf Partial, stoppedFromVault Partial "every member was sent, but not all are found on chain yet", const noFaults)
                    , ("written for an external signer", exitCodeOf WaitingForSignatures, writtenForASigner, const noFaults)
                    , ("the node refuses the booking signed from the key file", exitCodeOf LedgerRefusal, id, \waiting -> noFaults{rejectSubmissionAt = Just (pendingSent waiting + 1)})
                    ]
            forM_ endings $ \(how, expected, ending, faults) ->
                forM_ [("pending-requests", liveProvider . pendingWorld), ("pending-requests-read", const unread)] $ \(name, providerFor) ->
                    withPending $ \waiting -> do
                        (opener, _) <- openerOver (faults waiting) (pendingWorld waiting) walletAddress
                        (code, out, _) <- bookAgainThrough (ending (writerReading (providerFor waiting) opener)) waiting nobody (pendingSettings waiting)
                        (how, name, code, timesNamed name out) `shouldBe` (how, name, expected, 1)
            withPending $ \waiting -> do
                asked <- newIORef []
                (code, out, _) <- bookAgain waiting (answering asked (Just "n")) (pendingSettings waiting)
                (code, timesNamed "pending-requests" out) `shouldBe` (exitCodeOf ClientRefusal, 1)
        it "lists what it found, without a word on whether the deadlines passed, when only the tip cannot be read"
            $ forM_
                [ ("the tip is refused" :: String, \served -> served{tipObservation = pure (Left (BackendReadFailure "secret-in-the-reason"))})
                , ("the tip read throws", \served -> served{tipObservation = fail "secret-in-the-reason"})
                , ("the tip read never answers", \served -> served{tipObservation = threadDelay 20_000_000 >> fail "answered too late"})
                ]
            $ \(how, broken) -> withPending $ \waiting -> do
                -- the first booking's deadline is reached, which this run cannot know
                setTip (pendingWorld waiting) 10_095
                asked <- newIORef []
                let person = (answering asked (Just "y")){askingPatience = 2_000_000}
                (code, out, err) <- bookAgainThrough (writerReading (liveProviderThrough broken (pendingWorld waiting)) (pendingOpener waiting)) waiting person (pendingSettings waiting)
                (how, code) `shouldBe` (how, ExitSuccess)
                readIORef asked >>= (`shouldBe` ["Book it a second time? [y/N]"])
                err `shouldSatisfy` (("the provider shows a booking already pending for this identifier: output " <> pendingRef waiting <> ", deposit " <> show (pendingDeposit waiting) <> " lovelace, deadline ") `isInfixOf`)
                err `shouldSatisfy` (("(" <> pendingDeadline waiting <> " ms)\n") `isInfixOf`)
                forM_ ["past its deadline", "can no longer be folded", "could not be read", "secret-in-the-reason"] $ \needle ->
                    (out <> err) `shouldSatisfy` (not . (needle `isInfixOf`))
                receiptValue "pending-requests" out `shouldBe` Just (listedAs waiting)
                receiptValue "pending-requests-read" out `shouldBe` Nothing
        it "says that a booking past its deadline can only be returned, and asks nothing" $
            withPending $ \waiting -> do
                -- the first booking's deadline is the start of slot 10095
                setTip (pendingWorld waiting) 10_095
                asked <- newIORef []
                (code, out, err) <- bookAgain waiting (answering asked (Just "n")) (pendingSettings waiting)
                code `shouldBe` ExitSuccess
                readIORef asked >>= (`shouldBe` [])
                forM_
                    [ "the provider shows a booking of this identifier that is past its deadline: output " <> pendingRef waiting
                    , "it can no longer be folded"
                    , "its deposit is still locked until it is returned: ckeri registry return --request " <> pendingRef waiting <> "\n"
                    ]
                    $ \needle -> err `shouldSatisfy` (needle `isInfixOf`)
                err `shouldSatisfy` (not . ("a new booking" `isInfixOf`))
                err `shouldSatisfy` (not . ("at most one of them can be folded" `isInfixOf`))
                receiptValue "pending-requests" out
                    `shouldBe` Just (toJSON [object ["output" .= pendingRef waiting, "deposit-lovelace" .= show (pendingDeposit waiting), "deadline-ms" .= pendingDeadline waiting, "past-deadline" .= True]])
        it "still asks one slot before the deadline, and says that at most one of them can be folded" $
            withPending $ \waiting -> do
                setTip (pendingWorld waiting) 10_094
                asked <- newIORef []
                (code, _, err) <- bookAgain waiting (answering asked (Just "n")) (pendingSettings waiting)
                code `shouldBe` exitCodeOf ClientRefusal
                readIORef asked >>= (`shouldBe` ["Book it a second time? [y/N]"])
                err `shouldSatisfy` ("a second booking locks another deposit until its deadline, and at most one of them can be folded" `isInfixOf`)
        it "asks while any pending booking is still before its deadline" $
            withPending $ \waiting -> do
                setTip (pendingWorld waiting) 10_050
                (second, _, _) <- bookAgain waiting nobody (pendingSettings waiting){rgYes = True}
                second `shouldBe` ExitSuccess
                setTip (pendingWorld waiting) 10_100
                asked <- newIORef []
                (_, _, err) <- bookAgain waiting (answering asked (Just "n")) (pendingSettings waiting)
                readIORef asked >>= (`shouldBe` ["Book it a second time? [y/N]"])
                err `shouldSatisfy` ("past its deadline: output " `isInfixOf`)
                err `shouldSatisfy` ("a booking already pending for this identifier: output " `isInfixOf`)
                -- the other booking can still be folded: nothing says that one more is needed
                err `shouldSatisfy` (not . ("a new booking" `isInfixOf`))
        it "counts a read that takes too long as not read, says so, and books" $ do
            world <- newWorld 1_000
            withSetup world $ \setup -> do
                (opener, _) <- openerOver noFaults world walletAddress
                sent0 <- submissionsMade world
                let slow = providerOver (outputsSession Map.empty){outputs = \_ -> threadDelay 20_000_000 >> fail "answered too late"}
                    hasty = nobody{askingPatience = 1_000_000}
                (code, out, err) <- runCaptured (runRegistryRegisterAsking hasty (worldResolver world) (writerReading slow opener) (setupRegister setup))
                code `shouldBe` ExitSuccess
                err `shouldSatisfy` ("the requests pending for this identifier could not be read from the provider within 1 s; a booking may already be waiting" `isInfixOf`)
                receiptField "pending-requests-read" out `shouldBe` Just "failed"
                submissionsMade world >>= (`shouldSatisfy` (> sent0))
        it "waits sixty seconds for that read at the terminal" $
            askingPatience asker `shouldBe` 60_000_000
    describe "a request reference" $ do
        it "takes a request reference only with an index a transaction can have" $ do
            let transaction = concat (replicate 32 "ab")
            parseRequestReference (transaction <> "#0") `shouldSatisfy` isRight
            parseRequestReference (transaction <> "#65535") `shouldSatisfy` isRight
            parseRequestReference (transaction <> "#65536") `shouldSatisfy` isLeft
            parseRequestReference (transaction <> "#-1") `shouldSatisfy` isLeft
            parseRequestReference (transaction <> "#4294967296") `shouldSatisfy` isLeft

        -- 'š' is U+0161, whose low byte is the digit 'a': read byte by byte, the line below names a transaction
        forM_ [("--pending", foldOf), ("--request", returnOf)] $ \(option, run) ->
            it ("refuses 63 hexadecimal digits and a letter outside ASCII given to " <> option <> ", before anything is submitted") $ do
                world <- newJointWorld 1 1_000
                withSetup world $ \setup -> do
                    (opener, _) <- openerOver noFaults world walletAddress
                    submitted <- submissionsMade world
                    (code, out, _) <- runCaptured (run world opener (setupFold setup) (replicate 63 'a' <> "\x161#0"))
                    out `shouldSatisfy` isInfixOf "request-reference-invalid"
                    code `shouldBe` exitCodeOf ClientRefusal
                    submissionsMade world `shouldReturn` submitted

        prop "takes no character outside ASCII for a hexadecimal digit" $
            forAll outsideAscii $ \character ->
                forAll (choose (0, 63)) $ \position ->
                    let (ahead, behind) = splitAt position (replicate 64 'a')
                     in isLeft (parseRequestReference (ahead <> [character] <> drop 1 behind <> "#0"))
  where
    foldOf world opener fold reference =
        runRegistryFoldWith (worldResolver world) (scriptedWriter opener) fold{rfPending = [T.pack reference]}
    returnOf world opener RegistryFoldSettings{..} reference =
        runRegistryReturnWith (worldResolver world) (scriptedWriter opener) $
            RegistryReturnSettings
                { rnBlueprint = rfBlueprint
                , rnProvider = rfProvider
                , rnSigner = rfSigner
                , rnConfirmTimeout = rfConfirmTimeout
                , rnTrace = rfTrace
                , rnRegistry = rfRegistry
                , rnRequest = T.pack reference
                }

{- | A character outside ASCII: any one, or one whose low byte is a hexadecimal digit, which is the case a byte-by-byte reading takes. The second is
drawn half the time, so that every run meets it.
-}
outsideAscii :: Gen Char
outsideAscii =
    oneof
        [ arbitraryUnicodeChar `suchThat` (> '\x7f')
        , (\page digit -> chr (page * 256 + ord digit)) <$> choose (1, 0x10ff) <*> elements "0123456789abcdefABCDEF"
        ]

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

-- | A world in which the identifier of the export was booked once by the command and not folded, and what that run said of its booking.
data Pending = Pending
    { pendingWorld :: World
    , pendingSetup :: Setup
    , pendingOpener :: Scripted
    , pendingRef :: String
    , pendingDeposit :: Integer
    , pendingDeadline :: String
    , pendingSent :: Int
    , pendingObserved :: Int
    -- ^ how many transactions the chain was asked to see settle so far
    }

withPending :: (Pending -> IO a) -> IO a
withPending use = do
    world <- newWorld 1_000
    withSetup world $ \setup -> do
        (opener, _) <- openerOver noFaults world walletAddress
        (code, out, _) <- runCaptured (runRegistryRegisterWith (worldResolver world) (writerReading (liveProvider world) opener) (setupRegister setup))
        code `shouldBe` ExitSuccess
        ref <- maybe (fail "the first booking named no output") pure (receiptField "booking-output" out)
        deadline <- maybe (fail "the first booking named no deadline") pure (receiptField "deadline-ms" out)
        chain <- readIORef (worldChain world)
        booked <- case [data' | (input, output) <- Map.toList (chainOutputs chain), requestText input == ref, Just data' <- [registrationOfOutput output]] of
            [one] -> pure one
            found -> fail ("not one booking at the output the first run named: " <> show (length found))
        sent <- submissionsMade world
        use . Pending world setup opener ref (requestDeposit booked) deadline sent . chainObservations =<< readIORef (worldChain world)

pendingSettings :: Pending -> RegistryRegisterSettings
pendingSettings = setupRegister . pendingSetup

bookAgain :: Pending -> Asking -> RegistryRegisterSettings -> IO (ExitCode, String, String)
bookAgain waiting = bookAgainThrough (writerReading (liveProvider (pendingWorld waiting)) (pendingOpener waiting)) waiting

-- | The same booking through the write given.
bookAgainThrough :: RegistryWriter -> Pending -> Asking -> RegistryRegisterSettings -> IO (ExitCode, String, String)
bookAgainThrough writer waiting person settings =
    runCaptured (runRegistryRegisterAsking person (worldResolver (pendingWorld waiting)) writer settings)

-- | What the receipt lists of the one booking that waits, while it can still be folded.
listedAs :: Pending -> Value
listedAs waiting = toJSON [object ["output" .= pendingRef waiting, "deposit-lovelace" .= show (pendingDeposit waiting), "deadline-ms" .= pendingDeadline waiting]]

-- | A provider the pending requests cannot be read from.
unread :: LedgerProvider NoWitness IO
unread = unreadableProvider (AcquisitionReadFailure (BackendReadFailure "secret-in-the-reason"))

-- | A write that fails once the body has built everything, as Singular's does for a staged run whose archive lacks a producer of a body.
failingAfterTheBody :: RegistryWriter -> RegistryWriter
failingAfterTheBody writer tracer command opened provider timeout token body =
    writer tracer command opened provider timeout token (\staged ledger runtime payer -> body staged ledger runtime payer >> failWith ClientRefusal "producer not held")

{- | A write that ends as Singular's ends a run signed from a vault once its bundle is built: the run stops with the class and
reason given, and what the body answered sits under expected.
-}
stoppedFromVault :: OutcomeClass -> String -> RegistryWriter -> RegistryWriter
stoppedFromVault stop why writer tracer command opened provider timeout token body =
    writer tracer command opened provider timeout token $ \staged ledger runtime payer -> do
        own <- body staged ledger runtime payer
        failWithFields stop why [("bundle", object []), ("expected", underExpected own)]

-- | A write that ends as Singular's ends a run whose bundle is left for an external signer: what the body answered sits under expected.
writtenForASigner :: RegistryWriter -> RegistryWriter
writtenForASigner writer tracer command opened provider timeout token body = do
    own <- newIORef []
    _ <- writer tracer command opened provider timeout token (\staged ledger runtime payer -> body staged ledger runtime payer >>= writeIORef own >> pure [])
    fields <- readIORef own
    pure (receipt command WaitingForSignatures [("bundle", object []), ("expected", underExpected fields)])

underExpected :: [(T.Text, Value)] -> Value
underExpected fields = object [Key.fromText name .= said | (name, said) <- fields]

-- | How many times a name is said anywhere in the receipt printed.
timesNamed :: String -> String -> Int
timesNamed name printed = maybe 0 named (decode (BL.fromStrict (encodeUtf8 (T.pack printed))))
  where
    named :: Value -> Int
    named = \case
        Object fields -> length (filter (== Key.fromString name) (KeyMap.keys fields)) + sum (named <$> fields)
        Array items -> sum (named <$> items)
        _ -> 0

-- | Nobody is at a terminal, so no question is asked.
nobody :: Asking
nobody = Asking (pure False) (\question -> fail ("asked with nobody at a terminal: " <> question)) 60_000_000

-- | A person at a terminal who gives one answer, and a note of what was asked.
answering :: IORef [String] -> Maybe String -> Asking
answering asked answer = Asking (pure True) (\question -> modifyIORef' asked (<> [question]) >> pure answer) 60_000_000

-- | The write of a booking whose sessions the command acquires from the provider given.
writerReading :: LedgerProvider NoWitness IO -> Scripted -> RegistryWriter
writerReading provider opener = scriptedFoldWriter (\reached use -> opener reached (\(runtime, payer) -> use (Provided runtime provider) payer))

-- | A provider that answers output queries from what the world's chain holds when it is asked.
liveProvider :: World -> LedgerProvider NoWitness IO
liveProvider = liveProviderThrough id

-- | The same, with the session it gives changed first.
liveProviderThrough :: (Session NoWitness IO -> Session NoWitness IO) -> World -> LedgerProvider NoWitness IO
liveProviderThrough changed world =
    LedgerProvider
        { acquire = \_ use -> do
            chain <- readIORef (worldChain world)
            served <- sessionOf (runtimeOf noFaults world) chain []
            Right <$> use (changed served{outputs = \query -> readIORef (worldChain world) >>= \now -> outputs (outputsSession (chainOutputs now)) query})
        , submitTx = \_ _ -> fail "a transaction was submitted through a provider the spec gave a session"
        }

receiptValue :: String -> String -> Maybe Value
receiptValue label printed = case decode (BL.fromStrict (encodeUtf8 (T.pack printed))) of
    Just (Object fields) -> KeyMap.lookup (Key.fromString label) fields
    _ -> Nothing
