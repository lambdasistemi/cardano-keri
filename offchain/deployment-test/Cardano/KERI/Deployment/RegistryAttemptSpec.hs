{-# LANGUAGE NumericUnderscores #-}
{-# LANGUAGE OverloadedStrings #-}

{- |
Module      : Cardano.KERI.Deployment.RegistryAttemptSpec
Description : how far a signed transaction got, at the real boundaries of a fold and a booking

A transaction that was signed is in one of four conditions when the command stops: it was
never handed to the node, the handoff began and its outcome is unknown, the node refused it,
or the node accepted it. Each is reached here where it is reachable: a refusal by the
node, a client that dies as the handoff begins or after the node took it, a client that dies in
the code between two checked calls (while an event is reported), and a cancellation, which
is never a stop.
-}
module Cardano.KERI.Deployment.RegistryAttemptSpec (spec) where

import Cardano.KERI.Deployment.Registry.Chain (Attempt (..), AttemptStatus (..), SubmitError (..), feeOf, whileConnected)
import Cardano.KERI.Deployment.Registry.Command.Register (renderRegisterFailure)
import Cardano.KERI.Deployment.Registry.Register
import Cardano.KERI.Deployment.RegistryBookingChain
import Cardano.KERI.Deployment.RegistryDeploySpec (noFaults)
import Cardano.KERI.Deployment.RegistrySingularFold (foldedReporting)
import Cardano.KERI.Deployment.TransactionRuntime (renderTransactionId, transactionId)
import Control.Exception (AsyncException (..), throwIO, try)
import Control.Monad (forM_, when)
import Data.IORef (modifyIORef', newIORef, readIORef)
import Data.List (isInfixOf, isPrefixOf)
import Data.Maybe (isJust)
import Data.Text qualified as T
import System.Timeout (timeout)
import Test.Hspec

spec :: Spec
spec = describe "#351 how far a signed transaction got" $ around_ withinOneMinute $ do
    describe "a fold" $ do
        let setup = do
                world <- newWorld 1_000
                export <- loadExport "kli-export-single.cesr"
                (request, _) <- bookDirectly world export
                base <- length <$> accepted world
                sent0 <- submissionsMade world
                pure (world, request, base, sent0)
        it "lets a cancellation through at each of its own boundaries, as one, and sends nothing after it" $
            mapM_
                ( \(label, isHere) -> do
                    (world, request, _, _) <- setup
                    let report attempt = when (isHere (attemptStatus attempt)) throwUser
                    outcome <- try @AsyncException (foldedReporting world (runtimeOf noFaults world) report request)
                    (label :: String, either show (const "an outcome") outcome) `shouldBe` (label, show UserInterrupt)
                )
                [ ("while the fold is announced", \case NotHandedToNode -> True; _ -> False)
                , ("after the fold settled", \case SettledOnChain{} -> True; _ -> False)
                ]
        it "is a fold that settled, whatever happens to the node client after it settled: it ends while the settlement is reported" $ do
            (world, request, base, _) <- setup
            client <- newStandIn
            let report attempt = case attemptStatus attempt of
                    SettledOnChain{} -> standInEnd client
                    _ -> pure ()
            outcome <- foldedReporting world (whileConnected (standInStatus client) (runtimeOf noFaults world)) report request
            either (const False) (const True) outcome `shouldBe` True
            accepted world >>= (`shouldBe` (base + 1)) . length
    describe "a booking" $ do
        let setup = do
                world <- newWorld 1_000
                export <- loadExport "kli-export-single.cesr"
                base <- length <$> accepted world
                sent0 <- submissionsMade world
                pure (world, export, base, sent0)
            book runtime report world export = registerRegistration runtime report (registerRequestOf world export)
            leaving event = case event of
                BookingSubmitting{eventTransaction = txId} -> Just txId
                _ -> Nothing
        it "says a booking whose report failed as its id was reported was not handed to the node" $ do
            (world, export, base, sent0) <- setup
            ids <- newIORef []
            let report event = do
                    mapM_ (\txId -> modifyIORef' ids (txId :)) (leaving event)
                    when (isJust (leaving event)) (ioError (userError "the report cannot be written"))
            outcome <- book (runtimeOf noFaults world) report world export
            reported <- readIORef ids
            case outcome of
                Left failure@(RegisterAfterPremint _ _ (NotHandedOver txId _)) -> do
                    [txId] `shouldBe` reported
                    -- the booking never left: the proof output is still the controller's
                    renderRegisterFailure failure `shouldSatisfy` any ("stays with the controller" `isInfixOf`)
                other -> expectationFailure ("not a booking that was never handed over: " <> show other)
            -- the premint settled before the booking was built; the booking never left
            accepted world >>= (`shouldBe` (base + 1)) . length
            submissionsMade world >>= (`shouldBe` (sent0 + 1))
        it "keeps the receipt of a booking seen to settle, and says so, when the report of it cannot be written" $ do
            (world, export, base, _) <- setup
            outcome <- book (runtimeOf noFaults world) (\case BookingSettled{} -> ioError (userError "the report cannot be written"); _ -> pure ()) world export
            transactions <- accepted world
            length transactions `shouldBe` base + 2
            let settledBooking = last transactions
            case outcome of
                Left failure@(RegisterAfterPremint _ _ (SettledReportInterrupted settled _)) -> do
                    transactionId settled `shouldBe` transactionId settledBooking
                    let said = renderRegisterFailure failure
                        idText = T.unpack . renderTransactionId . transactionId
                    said `shouldSatisfy` any ("ckeri: registry register settled; the command was cut short after that" `isPrefixOf`)
                    said `shouldSatisfy` elem ("booking-transaction: " <> idText settledBooking)
                    said `shouldSatisfy` elem ("booking-output: " <> idText settledBooking <> "#0")
                    said `shouldSatisfy` elem ("booking-fee: " <> show (feeOf settledBooking))
                    said `shouldSatisfy` (not . any ("not seen on chain" `isInfixOf`))
                other -> expectationFailure ("not a booking seen to settle: " <> show other)
        it "is a booking that settled, whatever happens to the node client after it settled: it ends while the settlement is reported" $ do
            (world, export, base, _) <- setup
            client <- newStandIn
            outcome <- book (whileConnected (standInStatus client) (runtimeOf noFaults world)) (\case BookingSettled{} -> standInEnd client; _ -> pure ()) world export
            either (const False) (const True) outcome `shouldBe` True
            accepted world >>= (`shouldBe` (base + 2)) . length
        it "answers within ten seconds wherever the node client ends, over calls that hold no acquired ledger state: every read before it is made" $ do
            (world0, export0, _, _) <- setup
            probe <- newStandIn
            (counting, callsMade) <- endingAt probe 0 False (runtimeOf noFaults world0)
            _ <- book counting (\_ -> pure ()) world0 export0
            calls <- callsMade
            length calls `shouldSatisfy` (> 5)
            forM_ [i | i <- [1 .. length calls], calls !! (i - 1) == ReadCall] $ \i -> do
                (world, export, base, _) <- setup
                client <- newStandIn
                (ending, _) <- endingAt client i False (runtimeOf noFaults world)
                let label = i
                outcome <- timeout 10_000_000 (book (whileConnected (standInStatus client) ending) (\_ -> pure ()) world export)
                failure <- case outcome of
                    Just (Left failed) -> pure failed
                    other -> expectationFailure (show label <> ": not a stop within ten seconds: " <> show other) >> fail "not a stop"
                landed <- length <$> accepted world
                let said = renderRegisterFailure failure
                -- the premint is the first transaction: a stop before it settled has landed nothing of it, a stop after it has
                let (premints, stop) = case failure of
                        RegisterTransaction failed -> (0, Just failed)
                        RegisterWithHeldProof _ failed -> (0, Just failed)
                        RegisterHeldSpent{} -> (0, Nothing)
                        RegisterBookingForeseen failed -> (0, Just failed)
                        RegisterAfterPremint _ _ failed -> (1, Just failed)
                        RegisterRefused _ -> (0, Nothing)
                        RegisterUnsendable{} -> (0, Nothing)
                        RegisterFundsShort _ -> (0, Nothing)
                        RegisterWalletAdvice{} -> (0, Nothing)
                        RegisterLimitsChanged -> (0, Nothing)
                        RegisterRefusedAfterPremint{} -> (1, Nothing)
                        RegisterStoppedAfterPremint{} -> (1, Nothing)
                        RegisterAfterCertificates{} -> (0, Nothing)
                        RegisterStepEvaluationRefused{} -> (0, Nothing)
                        RegisterStepStopped{} -> (0, Nothing)
                case stop of
                    Just (NodeFailed _) -> (label, landed, zeroLine `elem` said) `shouldBe` (label, base + premints, premints == 0)
                    other -> expectationFailure (show label <> ": " <> show other)
        it "lets a cancellation through while the booking is announced" $ do
            (world, export, _, _) <- setup
            outcome <- try @AsyncException (book (runtimeOf noFaults world) (\event -> when (isJust (leaving event)) throwUser) world export)
            either show (const "an outcome") outcome `shouldBe` show UserInterrupt
  where
    zeroLine = "nothing was submitted; nothing was spent"
    throwUser :: IO a
    throwUser = throwIO UserInterrupt
