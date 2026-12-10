{-# LANGUAGE NumericUnderscores #-}
{-# LANGUAGE OverloadedStrings #-}

{- |
Module      : Cardano.KERI.Deployment.RegistryRegisterSpec
Description : a registration is booked in the registry the files name, inside the booking width, and refused by name when the chain shows it cannot be

Booking runs over a registry that @ckeri registry deploy@ created, on a chain
that keeps its unspent outputs and runs no script. What it books, over what
interval, and what it refuses before it pays are observed from outside. Every
expected value is spelled out here or read from the export and the files, never
from the code that booked.
-}
module Cardano.KERI.Deployment.RegistryRegisterSpec (spec) where

import Cardano.Crypto.Hash (hashFromBytes)
import Cardano.KERI.AID.Application (
    Credential (..),
    PlutusAddress (..),
    RegistrationData (..),
    RegistryIdentity (..),
 )
import Cardano.KERI.AID.Blake3.Chunks (chunkCertificateName, chunkValue)
import Cardano.KERI.AID.Consumer (Release (..))
import Cardano.KERI.AID.Release (ReleaseIdentity (..))
import Cardano.KERI.Deployment.Registry.Chain
import Cardano.KERI.Deployment.Registry.Command.Register (renderRegisterFailure)
import Cardano.KERI.Deployment.Registry.Deploy (Deployed (..))
import Cardano.KERI.Deployment.Registry.Files (ReferenceRecord (..), ScriptReference (..))
import Cardano.KERI.Deployment.Registry.Register
import Cardano.KERI.Deployment.Registry.Request (registrationOfOutput)
import Cardano.KERI.Deployment.Registry.Transaction.Types (ValidityPlan (..))
import Cardano.KERI.Deployment.RegistryBookingChain
import Cardano.KERI.Deployment.RegistryChunkCertificateSpec (chunksOf, groupInception, mintedBy, redeemersOf)
import Cardano.KERI.Deployment.RegistryDeploySpec (
    Chain (..),
    Faults (..),
    noFaults,
    walletAddress,
 )
import Cardano.KERI.Deployment.TransactionRuntime (renderTransactionId, transactionId)
import Cardano.Ledger.Alonzo.Plutus.Evaluate (TransactionScriptFailure (UnknownTxIn))
import Cardano.Ledger.Api.Tx (bodyTxL)
import Cardano.Ledger.Api.Tx.Body (inputsTxBodyL, outputsTxBodyL, referenceInputsTxBodyL)
import Cardano.Ledger.Api.Tx.Out (addrTxOutL, coinTxOutL)
import Cardano.Ledger.BaseTypes (TxIx (..))
import Cardano.Ledger.Coin (Coin (..))
import Cardano.Ledger.Hashes (unsafeMakeSafeHash)
import Cardano.Ledger.Plutus.ExUnits (ExUnits (..))
import Cardano.Ledger.TxIn (TxId (..), TxIn (..))
import Cardano.Node.Client.N2C.Types (ConnectionLost (..))
import Cardano.Node.Client.Provider (SlotNo (..))
import Control.Exception (AsyncException (..), toException, try)
import Control.Monad (forM_, void)
import Data.ByteString qualified as BS
import Data.Foldable (toList)
import Data.IORef (modifyIORef', newIORef, readIORef)
import Data.List (isInfixOf)
import Data.Map.Strict qualified as Map
import Data.Maybe (fromJust)
import Data.Text qualified as T
import Data.Word (Word64)
import Lens.Micro ((^.))
import Test.Hspec

-- | What a booking reported, with how many submissions had been made when it did.
type Seen = [(Int, RegisterEvent)]

booked :: World -> RegisterRequest -> IO (Either RegisterFailure Registered, Seen)
booked world request = do
    seen <- newIORef []
    outcome <-
        registerRegistration
            (runtimeOf noFaults world)
            ( \event -> do
                n <- submissionsMade world
                modifyIORef' seen ((n, event) :)
            )
            request
    (,) outcome . reverse <$> readIORef seen

spec :: Spec
spec = describe "#351 booking a registration" $ around_ withinOneMinute $ do
    it "refuses a witnessless protected booking before preminting its proof" $ do
        world <- newJointWorld 1 1_000
        opening <- loadExport "kli-export-single.cesr"
        beforeCount <- submissionsMade world
        outcome <- registerRegistration (runtimeOf noFaults world) (const (pure ())) (registerRequestOf world opening)
        case outcome of
            Left (RegisterRefused _) -> pure ()
            other -> expectationFailure ("expected refusal before premint, received " <> show other)
        submissionsMade world `shouldReturn` beforeCount

    describe "a booking that settles" $ do
        it "books one request at the application's address: the export's key, the payer as refund and controller, the registry's floor as deposit" $ do
            world <- newWorld 1_000
            export <- loadExport "kli-export-single.cesr"
            submissionsBefore <- submissionsMade world
            (outcome, seen) <- booked world (registerRequestOf world export)
            result <- either (fail . show) pure outcome
            submitted <- submissionsMade world
            -- the hash proof is preminted first, then the booking spends and burns it
            submitted - submissionsBefore `shouldBe` 2
            transactions <- accepted world
            let booking = last transactions
                premint = last (init transactions)
                proofOutput = TxIn (transactionId premint) (TxIx 0)
                identity = deployedIdentity (worldDeployed world)
                outputs = toList (booking ^. bodyTxL . outputsTxBodyL)
                request = case outputs of
                    first : _ -> first
                    [] -> error "the booking has no output"
                record = registeredRecord result
            registeredPremint result `shouldBe` transactionId premint
            registeredTransaction result `shouldBe` transactionId booking
            toList (booking ^. bodyTxL . inputsTxBodyL) `shouldSatisfy` elem proofOutput
            registeredOutput result `shouldBe` TxIn (transactionId booking) (TxIx 0)
            -- the output the booking names is the request, at the application's address
            request ^. coinTxOutL `shouldBe` Coin 1_010_500_000
            registrationOfOutput request `shouldBe` Just record
            -- the record is what the export and the payer commit, spelled here
            requestKey record `shouldBe` keyOf export
            requestRefundAddress record `shouldBe` PlutusAddress (KeyCredential (BS.replicate 28 0x11)) Nothing
            requestController record `shouldBe` BS.replicate 28 0x11
            requestHoldingAddress record
                `shouldBe` PlutusAddress (ScriptCredential (riCheckpointValidator identity)) Nothing
            requestDeposit record `shouldBe` 1_009_000_000
            registryStatePolicy (requestRegistry record) `shouldBe` rlStatePolicy (riRelease identity)
            -- the clock: booked at the interval's upper bound, due the processing time later
            let plan = registeredPlan result
            requestBookedAt record `shouldBe` upperPosixMs plan
            requestProcessDeadline record `shouldBe` upperPosixMs plan + 90_000
            requestReclaimEnd record `shouldBe` requestProcessDeadline record
            -- it reported the window, the time left as the transaction leaves, then the settled booking
            map fst seen `shouldBe` [submissionsBefore + 1, submissionsBefore + 1, submissionsBefore + 1, submissionsBefore + 2]
            case map snd seen of
                [ PremintSettledForBooking{eventTransaction = premintId, eventProof = proofIn}
                    , BookingWindow{eventPlan = reported, eventDeadline = deadline}
                    , BookingSubmitting{eventTransaction = leaving, eventTimeLeftMs = left}
                    , BookingSettled{eventTransaction = txId, eventOutput = out}
                    ] -> do
                        reported `shouldBe` plan
                        deadline `shouldBe` requestProcessDeadline record
                        premintId `shouldBe` transactionId premint
                        proofIn `shouldBe` proofOutput
                        -- the time left is the deadline less the chain's clock as the booking leaves
                        left `shouldSatisfy` (\l -> l < deadline - slotStart 1_000 10_000)
                        leaving `shouldBe` transactionId booking
                        txId `shouldBe` transactionId booking
                        out `shouldBe` registeredOutput result
                other -> expectationFailure ("unexpected events: " <> show other)
        it "starts the interval at the node's tip and spans whole slots no wider than the registry's booking width" $
            forM_ [(1_000, 5), (700, 7), (250, 20), (5_000, 1), (1_300, 3)] $ \(slotMs, slots) -> do
                world <- newWorld slotMs
                export <- loadExport "kli-export-single.cesr"
                (outcome, _) <- booked world (registerRequestOf world export)
                result <- either (fail . show) pure outcome
                let plan = registeredPlan result
                lowerSlot plan `shouldBe` SlotNo 10_000
                upperSlot plan `shouldBe` SlotNo (10_000 + slots)
                lowerPosixMs plan `shouldBe` slotStart slotMs 10_000
                upperPosixMs plan - lowerPosixMs plan `shouldBe` slotMs * toInteger slots
                (upperPosixMs plan - lowerPosixMs plan <= 5_000) `shouldBe` True
        it "books two different identities, each under its own key" $ do
            world <- newWorld 1_000
            single <- loadExport "kli-export-single.cesr"
            multi <- loadExport "kli-export-2-of-5.cesr"
            keyOf single `shouldSatisfy` (/= keyOf multi)
            (first', _) <- booked world (registerRequestOf world single)
            (second', _) <- booked world (registerRequestOf world multi)
            fmap (requestKey . registeredRecord) first' `shouldBe` Right (keyOf single)
            fmap (requestKey . registeredRecord) second' `shouldBe` Right (keyOf multi)
        it "commits the deposit it is given when it is at or above the registry's floor" $ do
            world <- newWorld 1_000
            export <- loadExport "kli-export-single.cesr"
            (outcome, _) <-
                booked world (registerRequestOf world export){registerDeposit = Just 1_013_000_000}
            fmap (requestDeposit . registeredRecord) outcome `shouldBe` Right 1_013_000_000

    describe "the window" $ do
        it "never spans more than the width, starts at the tip, and is the widest whole-slot interval that fits" $
            forM_ [(slotMs, width) | slotMs <- [250, 500, 700, 1_000, 1_300, 4_999], width <- [1, 249, 250, 999, 1_000, 5_000, 12_345]] $ \(slotMs, width) -> do
                world <- newWorld slotMs
                observed <- rtObserve (runtimeOf noFaults world)
                case bookingWindow observed width of
                    Nothing -> (width < slotMs) `shouldBe` True
                    Just p -> do
                        lowerSlot p `shouldBe` SlotNo 10_000
                        let span' = upperPosixMs p - lowerPosixMs p
                        (span' <= width) `shouldBe` True
                        (span' + slotMs > width) `shouldBe` True
                        (span' `mod` slotMs) `shouldBe` 0
        it "stops at the node's horizon: a width the node cannot convert is cut to the slots it can" $ do
            world <- newWorld 1_000
            setHorizon world 3
            observed <- rtObserve (runtimeOf noFaults world)
            plan <- maybe (fail "no window") pure (bookingWindow observed 5_000)
            upperSlot plan `shouldBe` SlotNo 10_003
            upperPosixMs plan `shouldBe` slotStart 1_000 10_003
            setHorizon world 0
            observed' <- rtObserve (runtimeOf noFaults world)
            bookingWindow observed' 5_000 `shouldBe` Nothing

    describe "a failed read of the node" $ do
        it "ends the run with nothing submitted when the first read fails, and with only the premint landed when a later one does, as a node failure; a cancellation passes through" $ do
            world <- newWorld 1_000
            export <- loadExport "kli-export-single.cesr"
            sent0 <- submissionsMade world
            -- the first observation is the premint's: nothing of the run has left
            first' <- failingObservation 1 (toException ConnectionLost) (runtimeOf noFaults world)
            outcome0 <- registerRegistration first' (\_ -> pure ()) (registerRequestOf world export)
            outcome0 `shouldBe` Left (RegisterTransaction (NodeFailed (show ConnectionLost)))
            submissionsMade world >>= (`shouldBe` sent0)
            -- the second is the booking's: the premint settled
            runtime <- failingObservation 2 (toException ConnectionLost) (runtimeOf noFaults world)
            outcome <- registerRegistration runtime (\_ -> pure ()) (registerRequestOf world export)
            case outcome of
                Left (RegisterAfterPremint _ _ (NodeFailed failure)) -> failure `shouldSatisfy` ("ConnectionLost" `isInfixOf`)
                other -> expectationFailure ("not a node failure after the premint: " <> show other)
            submissionsMade world >>= (`shouldBe` (sent0 + 1))
            linked <- withClient (failingObservationBy 2 . connectionEnds) (runtimeOf noFaults world)
            linkedOutcome <- registerRegistration linked (\_ -> pure ()) (registerRequestOf world export)
            case linkedOutcome of
                Left (RegisterAfterPremint _ _ (NodeFailed failure)) -> failure `shouldSatisfy` ("ConnectionLost" `isInfixOf`)
                other -> expectationFailure ("not a node failure: " <> show other)
            submissionsMade world >>= (`shouldBe` (sent0 + 2))
            -- the booking handed to the node whose settlement is lost: uncertain, with its id
            lost <- withClient (failingSettlementBy 2 . void . connectionEnds) (runtimeOf noFaults world)
            lostOutcome <- registerRegistration lost (\_ -> pure ()) (registerRequestOf world export)
            transactions <- accepted world
            case lostOutcome of
                Left failure@(RegisterAfterPremint _ _ (NotObserved txId _)) -> do
                    txId `shouldBe` transactionId (last transactions)
                    -- accepted by the node and not seen on chain: custody of the proof is unknown, not spent
                    let said = renderRegisterFailure failure
                    said `shouldSatisfy` (not . any ("stays with the controller" `isInfixOf`))
                    said `shouldSatisfy` any (("is spent if the booking " <> T.unpack (renderTransactionId txId) <> " landed") `isInfixOf`)
                    said `shouldSatisfy` any ("reconcile it by that transaction's identifier" `isInfixOf`)
                    said `shouldSatisfy` (not . any ("if it reached the node" `isInfixOf`))
                other -> expectationFailure ("not an uncertain booking: " <> show other)
            interrupted <- failingObservation 2 (toException UserInterrupt) (runtimeOf noFaults world)
            result <- try @AsyncException (registerRegistration interrupted (\_ -> pure ()) (registerRequestOf world export))
            either show (const "an outcome") result `shouldBe` show UserInterrupt

    describe "what it refuses before it pays, by name" $ do
        it "an identity whose active token stands at the checkpoint validator's address in this registry" $ do
            world <- newWorld 1_000
            export <- loadExport "kli-export-single.cesr"
            plantCheckpoint world (keyOf export)
            sent0 <- submissionsMade world
            (outcome, seen) <- booked world (registerRequestOf world export)
            outcome `shouldBe` Left (RegisterRefused (AlreadyRegistered (keyOf export)))
            seen `shouldBe` []
            submissionsMade world >>= (`shouldBe` sent0)
        it "but books an identity when only another identity's token stands there" $ do
            world <- newWorld 1_000
            single <- loadExport "kli-export-single.cesr"
            multi <- loadExport "kli-export-2-of-5.cesr"
            plantCheckpoint world (keyOf single)
            (outcome, _) <- booked world (registerRequestOf world multi)
            fmap (requestKey . registeredRecord) outcome `shouldBe` Right (keyOf multi)
        it "a booking width the slot is wider than: no whole slot fits" $ do
            world <- newWorld 5_001
            export <- loadExport "kli-export-single.cesr"
            sent0 <- submissionsMade world
            (outcome, seen) <- booked world (registerRequestOf world export)
            outcome `shouldBe` Left (RegisterRefused (BookingWidthBelowSlotLength 5_000 5_001))
            seen `shouldBe` []
            submissionsMade world >>= (`shouldBe` sent0)
        it "files that do not describe the scripts the blueprint derives" $ do
            world <- newWorld 1_000
            export <- loadExport "kli-export-single.cesr"
            let identity = deployedIdentity (worldDeployed world)
                tampered = identity{riCheckpointValidator = BS.replicate 28 0x99}
            sent0 <- submissionsMade world
            (outcome, _) <- booked world (registerRequestOf world export){registerIdentity = tampered}
            case outcome of
                Left (RegisterRefused (DeploymentDisagrees _)) -> pure ()
                other -> expectationFailure ("not refused as a disagreeing deployment: " <> show other)
            submissionsMade world >>= (`shouldBe` sent0)
        it "a record whose published outputs are not on the chain" $ do
            world <- newWorld 1_000
            export <- loadExport "kli-export-single.cesr"
            let ref = scriptOutput (recordApplication (deployedRecord (worldDeployed world)))
            let gone = txInOfReference ref
            removeOutput world gone
            sent0 <- submissionsMade world
            (outcome, _) <- booked world (registerRequestOf world export)
            outcome `shouldBe` Left (RegisterRefused (ReferenceOutputsMissing [gone]))
            submissionsMade world >>= (`shouldBe` sent0)

    describe "where a transaction that does not land was refused" $ do
        it "the node's evaluation refuses before submission; the ledger refuses a submission; a transaction not seen settle is unsettled" $ do
            export <- loadExport "kli-export-single.cesr"
            -- evaluation: the node names a failing purpose
            world1 <- newWorld 1_000
            base1 <- submissionsMade world1
            -- the premint is evaluated too: the node answers nothing to the second evaluation, the booking's
            firstEvaluation <- chainEvaluations <$> readIORef (worldChain world1)
            outcome1 <-
                registerRegistration
                    (runtimeOf noFaults{distortEvaluation = \n answer -> if n == firstEvaluation + 1 then Map.empty else answer} world1)
                    (\_ -> pure ())
                    (registerRequestOf world1 export)
            case outcome1 of
                Left (RegisterAfterPremint _ _ failure) -> submitBoundary failure `shouldBe` NodeEvaluation
                other -> expectationFailure ("evaluation: " <> show other)
            -- the premint, which runs no script, landed; the booking was never submitted
            submissionsMade world1 >>= (`shouldBe` (base1 + 1))
            -- the ledger: the node refuses the submission
            world2 <- newWorld 1_000
            base2 <- submissionsMade world2
            outcome2 <-
                registerRegistration
                    (runtimeOf noFaults{rejectSubmissionAt = Just base2} world2)
                    (\_ -> pure ())
                    (registerRequestOf world2 export)
            case outcome2 of
                Left (RegisterTransaction failure) -> submitBoundary failure `shouldBe` Ledger
                other -> expectationFailure ("submission: " <> show other)
            -- not seen to settle: neither refused nor landed as far as the command knows
            world3 <- newWorld 1_000
            observed <- chainObservations <$> readIORef (worldChain world3)
            outcome3 <-
                registerRegistration
                    (runtimeOf noFaults{failObservationAt = Just observed} world3)
                    (\_ -> pure ())
                    (registerRequestOf world3 export)
            case outcome3 of
                Left (RegisterTransaction failure) -> submitBoundary failure `shouldBe` Unsettled
                other -> expectationFailure ("observation: " <> show other)
            -- the booking itself refused by the ledger, and the booking not seen to settle: after the premint
            world4 <- newWorld 1_000
            base4 <- submissionsMade world4
            outcome4 <-
                registerRegistration
                    (runtimeOf noFaults{rejectSubmissionAt = Just (base4 + 1)} world4)
                    (\_ -> pure ())
                    (registerRequestOf world4 export)
            case outcome4 of
                Left (RegisterAfterPremint _ _ failure) -> submitBoundary failure `shouldBe` Ledger
                other -> expectationFailure ("booking submission: " <> show other)
            world5 <- newWorld 1_000
            observed5 <- chainObservations <$> readIORef (worldChain world5)
            outcome5 <-
                registerRegistration
                    (runtimeOf noFaults{failObservationAt = Just (observed5 + 1)} world5)
                    (\_ -> pure ())
                    (registerRequestOf world5 export)
            case outcome5 of
                Left (RegisterAfterPremint _ _ failure) -> submitBoundary failure `shouldBe` Unsettled
                other -> expectationFailure ("booking observation: " <> show other)
        it "every refusal the command makes is the command's" $ do
            map renderBoundary [Command, NodeEvaluation, Ledger]
                `shouldBe` [ "the command, before any transaction"
                           , "the node's evaluation of the transaction"
                           , "the ledger"
                           ]

    describe "#706 an event over 1,024 bytes" $ do
        let certificateOf tx = TxIn (transactionId tx) (TxIx 0)
            unitsOf tx = [units | (_, units) <- Map.elems (redeemersOf tx)]
            lastFour transactions = drop (length transactions - 4) transactions
        it "settles one certificate per chunk, then the premint that reads them, then the booking" $ do
            world <- newJointWorld 1 1_000
            export <- groupInception
            chunks <- chunksOf export
            sentBefore <- submissionsMade world
            (outcome, seen) <- booked world (registerRequestOf world export)
            result <- either (fail . show) pure outcome
            submissionsMade world >>= (`shouldBe` (sentBefore + 4))
            transactions <- accepted world
            case lastFour transactions of
                [certificate0, certificate1, premint, booking] -> do
                    -- each certificate transaction mints the one token its chunk is named by
                    let registry = deployedIdentity (worldDeployed world)
                    forM_ (zip3 [0 :: Word64 ..] chunks [certificate0, certificate1]) $ \(index, chunk, tx) ->
                        map (\(_, name, quantity) -> (name, quantity)) (mintedBy tx)
                            `shouldBe` [(chunkCertificateName index chunk (chunkValue index chunk), 1)]
                    -- the premint reads both by reference and the booking spends the proof the premint made
                    toList (premint ^. bodyTxL . referenceInputsTxBodyL) `shouldMatchList` map certificateOf [certificate0, certificate1]
                    toList (booking ^. bodyTxL . inputsTxBodyL) `shouldSatisfy` elem (certificateOf premint)
                    registeredPremint result `shouldBe` transactionId premint
                    registeredTransaction result `shouldBe` transactionId booking
                    riCheckpointValidator registry `shouldSatisfy` (not . BS.null)
                    -- reported in the order it happened
                    [ (settledChunk c, settledTransaction c, settledOutput c)
                      | CertificateSettled c <- map snd seen
                      ]
                        `shouldBe` [ (0, transactionId certificate0, certificateOf certificate0)
                                   , (1, transactionId certificate1, certificateOf certificate1)
                                   ]
                    case map snd seen of
                        CertificateSettled _ : CertificateSettled _ : PremintSettledForBooking{eventTransaction = premintId} : _ ->
                            premintId `shouldBe` transactionId premint
                        other -> expectationFailure ("the events are not certificates, certificates, premint: " <> show other)
                other -> expectationFailure ("not four transactions: " <> show (length other))
        it "keeps each certificate with the registering wallet, and leaves them out of what funds the later transactions" $ do
            world <- newJointWorld 1 1_000
            export <- groupInception
            _ <- booked world (registerRequestOf world export)
            transactions <- accepted world
            case lastFour transactions of
                [certificate0, certificate1, premint, booking] -> do
                    forM_ [certificate0, certificate1] $ \tx ->
                        (firstOutputOf tx ^. addrTxOutL) `shouldBe` walletAddress
                    -- the premint and the booking pay their fees from other outputs: neither spends a certificate
                    forM_ [premint, booking] $ \tx ->
                        toList (tx ^. bodyTxL . inputsTxBodyL) `shouldSatisfy` all (`notElem` map certificateOf [certificate0, certificate1])
                other -> expectationFailure ("not four transactions: " <> show (length other))
        it "declares the premint at the units its evaluation measured, with the margin, for one chunk and for two" $ do
            forM_ [("one chunk" :: String, loadExport "kli-export-2-of-5.cesr"), ("two chunks", groupInception)] $ \(label, getExport) -> do
                world <- newJointWorld 1 1_000
                export <- getExport
                _ <- booked world (registerRequestOf world export)
                transactions <- accepted world
                -- the node's answer in the test world is 1,000,000 memory and 400,000,000 steps for every purpose
                let premint = last (init transactions)
                (label, unitsOf premint) `shouldBe` (label, [ExUnits 1_100_000 440_000_000])
        it "an event of one chunk settles no certificate" $ do
            world <- newJointWorld 1 1_000
            export <- loadExport "kli-export-2-of-5.cesr"
            sentBefore <- submissionsMade world
            (outcome, seen) <- booked world (registerRequestOf world export)
            void (either (fail . show) pure outcome)
            submissionsMade world >>= (`shouldBe` (sentBefore + 2))
            [c | CertificateSettled c <- map snd seen] `shouldBe` []
        it "names the certificates and the premint it spent when the booking is refused for its units" $ do
            world <- newJointWorld 1 1_000
            export <- groupInception
            first' <- chainEvaluations <$> readIORef (worldChain world)
            -- the node's evaluations are, in order, the two certificates, the premint and the booking
            let refuseBooking n answer = if n == first' + 3 then Map.empty else answer
            outcome <-
                registerRegistration
                    (runtimeOf noFaults{distortEvaluation = refuseBooking} world)
                    (\_ -> pure ())
                    (registerRequestOf world export)
            transactions <- accepted world
            case (outcome, lastThree transactions) of
                (Left failure@(RegisterAfterCertificates certificates (RegisterAfterPremint _ _ inner)), [certificate0, certificate1, premint]) -> do
                    submitBoundary inner `shouldBe` NodeEvaluation
                    map settledTransaction certificates `shouldBe` map transactionId [certificate0, certificate1]
                    let rendered = unlines (renderRegisterFailure failure)
                    forM_ (map transactionId [certificate0, certificate1, premint]) $ \txId ->
                        T.unpack (renderTransactionId txId) `isInfixOf` rendered `shouldBe` True
                    "certificate" `isInfixOf` rendered `shouldBe` True
                    "nothing was spent" `isInfixOf` rendered `shouldBe` False
                other -> expectationFailure ("not a refusal after the certificates and the premint: " <> show other)
        it "names the first certificate when the second is refused by the ledger" $ do
            world <- newJointWorld 1 1_000
            export <- groupInception
            base <- submissionsMade world
            outcome <-
                registerRegistration
                    (runtimeOf noFaults{rejectSubmissionAt = Just (base + 1)} world)
                    (\_ -> pure ())
                    (registerRequestOf world export)
            transactions <- accepted world
            case outcome of
                Left failure@(RegisterAfterCertificates [one] (RegisterStepStopped (CertificateStep 1) inner)) -> do
                    submitBoundary inner `shouldBe` Ledger
                    Just (transactionId (last transactions)) `shouldBe` Just (settledTransaction one)
                    T.unpack (renderTransactionId (settledTransaction one)) `isInfixOf` unlines (renderRegisterFailure failure) `shouldBe` True
                    "nothing was spent" `isInfixOf` unlines (renderRegisterFailure failure) `shouldBe` False
                other -> expectationFailure ("not a stop after the first certificate: " <> show other)
    describe "#706 an evaluation that refuses a transaction of the registration names that transaction" $ do
        it "names the certificate and its chunk, never the premint, when the units the node measured for it are over the limit" $ do
            world <- newJointWorld 1 1_000
            export <- groupInception
            first' <- chainEvaluations <$> readIORef (worldChain world)
            -- the node measures, for the second certificate, far more than a transaction may declare: the builder's own budget check refuses it
            let overTheLimit n answer = if n == first' + 1 then Map.map (const (Right (ExUnits 90_000_000 90_000_000_000))) answer else answer
            sent0 <- submissionsMade world
            outcome <-
                registerRegistration
                    (runtimeOf noFaults{distortEvaluation = overTheLimit} world)
                    (\_ -> pure ())
                    (registerRequestOf world export)
            case outcome of
                Left failure@(RegisterAfterCertificates [_] (RegisterStepStopped (CertificateStep 1) (BudgetExceeded _ _))) -> do
                    let text = unlines (renderRegisterFailure failure)
                    text `shouldSatisfy` ("the certificate of chunk 1 was not submitted" `isInfixOf`)
                    text `shouldSatisfy` (not . ("premint" `isInfixOf`))
                    text `shouldSatisfy` ("budget-exceeded" `isInfixOf`)
                other -> expectationFailure ("not a budget refusal of the second certificate: " <> show other)
            -- the first certificate settled and the second was never submitted
            submissionsMade world >>= (`shouldBe` (sent0 + 1))
        -- the node's evaluations of a group registration are, in order: the certificate of chunk 0, of chunk 1, the premint, the booking
        let missing = TxIn (TxId (unsafeMakeSafeHash (fromJust (hashFromBytes (BS.replicate 32 0xee))))) (TxIx 0)
            refusedAt position = do
                world <- newJointWorld 1 1_000
                export <- groupInception
                first' <- chainEvaluations <$> readIORef (worldChain world)
                outcome <-
                    registerRegistration
                        (runtimeOf noFaults{distortEvaluation = \n answer -> if n == first' + position then Map.map (const (Left (UnknownTxIn missing))) answer else answer} world)
                        (\_ -> pure ())
                        (registerRequestOf world export)
                case outcome of
                    Left failure -> pure (failure, unlines (renderRegisterFailure failure))
                    other -> fail ("not refused: " <> show other)
            names =
                [ ("the certificate of chunk 0", 0)
                , ("the certificate of chunk 1", 1)
                , ("the premint of the hash proof", 2)
                , ("the booking", 3)
                ]
        forM_ names $ \(name, position) ->
            it ("says " <> name <> ", and no other, when that evaluation is refused") $ do
                (_, text) <- refusedAt position
                text `shouldSatisfy` (("the node's evaluation refused " <> name) `isInfixOf`)
                forM_ [other | (other, _) <- names, other /= name] $ \other ->
                    text `shouldSatisfy` (not . (("the node's evaluation refused " <> other) `isInfixOf`))
  where
    lastThree transactions = drop (length transactions - 3) transactions
    firstOutputOf tx = case toList (tx ^. bodyTxL . outputsTxBodyL) of
        out : _ -> out
        [] -> error "a transaction without outputs"
