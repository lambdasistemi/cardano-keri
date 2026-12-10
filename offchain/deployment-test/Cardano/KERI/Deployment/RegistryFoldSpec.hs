{-# LANGUAGE LambdaCase #-}
{-# LANGUAGE NumericUnderscores #-}
{-# LANGUAGE OverloadedStrings #-}
{-# LANGUAGE TypeApplications #-}

{- |
Module      : Cardano.KERI.Deployment.RegistryFoldSpec
Description : a booked request is folded into the registry through Singular's fold in one transaction, and the fold stops and reports when it cannot

Folding runs over a registry that @ckeri registry deploy@ created, on a chain that
keeps its unspent outputs and runs no script. The request is booked with the
library's own builder, so a fold is judged on what it does, not on the command
that books. The fold is the one the command runs: 'foldNamed', Singular's fold with the KERI application, over
an in-memory Singular session of the world. The folder supplies no export: the booking attested the inception,
and the key is the request's own. Refusals and stops are observed from outside: which transactions were
submitted and what the fold stopped with.
-}
module Cardano.KERI.Deployment.RegistryFoldSpec (spec) where

import Cardano.KERI.AID.Application (RegistrationData (..))
import Cardano.KERI.AID.Consumer (Release (..))
import Cardano.KERI.AID.Release (ReleaseIdentity (..))
import Cardano.KERI.Deployment.RecordedHistory (terminatingFold)
import Cardano.KERI.Deployment.Registry.Chain (Refusal (..), txInOfReference)
import Cardano.KERI.Deployment.Registry.Deploy (Deployed (..))
import Cardano.KERI.Deployment.Registry.Files (ReferenceRecord (..))
import Cardano.KERI.Deployment.Registry.FoldNamed (FoldedRequest (..), NamedFoldDone (..), NamedFoldStop (..))
import Cardano.KERI.Deployment.RegistryBookingChain
import Cardano.KERI.Deployment.RegistryDeploySpec (Chain (..), noFaults)
import Cardano.KERI.Deployment.RegistrySingularFold (foldedAt, foldedOrFail, foldedOver, foldedUnderIdentity, foldedWithChain)
import Cardano.KERI.Deployment.RegistryTransactionsSpec (outputAt)
import Cardano.KERI.Deployment.TransactionRuntime (transactionId)
import Cardano.Ledger.Allegra.Scripts (ValidityInterval (..))
import Cardano.Ledger.Api.Tx (bodyTxL, txIdTx)
import Cardano.Ledger.Api.Tx.Body (vldtTxBodyL)
import Cardano.Ledger.Api.Tx.Out (coinTxOutL)
import Cardano.Ledger.BaseTypes (StrictMaybe (..), TxIx (..))
import Cardano.Ledger.Coin (Coin (..))
import Cardano.Ledger.TxIn (TxIn (..))
import Cardano.Node.Client.N2C.Types (ConnectionLost (..), LocalStateQueryTimeout (..))
import Cardano.Node.Client.Provider (SlotNo (..))
import Control.Exception (AsyncException (..), SomeException, toException, try)
import Control.Monad (forM_)
import Data.ByteString qualified as BS
import Data.IORef (readIORef)
import Data.List (isInfixOf)
import Data.Map.Strict qualified as Map
import Lens.Micro ((^.))
import Singular.State.Assemble (inlineDatumOf)
import Singular.State.Records (stateDatum)
import Test.Hspec

-- | A registry with a booked request for an export, and nothing folded.
booking :: Integer -> FilePath -> IO (World, TxIn, RegistrationData)
booking slotMs name = do
    world <- newWorld slotMs
    export <- loadExport name
    (ref, record) <- bookDirectly world export
    pure (world, ref, record)

-- | The reason Singular's fold gave for refusing, in its own words; any other end of the fold fails the example.
refusedBy :: Either NamedFoldStop NamedFoldDone -> IO String
refusedBy = \case
    Left (NamedFoldRefused reason _) -> pure reason
    Left (NamedFilesRefused refusal) -> pure ("files refused: " <> show refusal)
    Left (NamedReadFailed failure) -> expectationFailure ("a failed read, not a refusal: " <> failure) >> fail "not refused"
    Left (NamedNotAcquired failure) -> expectationFailure ("no session, not a refusal: " <> failure) >> fail "not refused"
    Left (NamedProviderDown failure) -> expectationFailure ("the provider is down, not a refusal: " <> failure) >> fail "not refused"
    Left (NamedTransaction _ _) -> expectationFailure "the transaction was built and sent, not refused" >> fail "not refused"
    Right _ -> expectationFailure "the fold was not refused" >> fail "not refused"

-- | The fold stopped on a read of the node that failed.
readFailedWith :: Either NamedFoldStop NamedFoldDone -> IO String
readFailedWith = \case
    Left (NamedReadFailed failure) -> pure failure
    other -> expectationFailure ("not a failed read: " <> either (const "another stop") (const "a settled fold") other) >> fail "not a failed read"

-- | The slot that starts at a deadline of these specs, whose slots last a second.
deadlineSlot :: Integer -> Integer
deadlineSlot deadline = (deadline - originMs) `div` 1_000

spec :: Spec
spec = describe "#351 folding a booked registration" $ around_ withinOneMinute $ do
    describe "a fold that settles" $ do
        it "delivers the checkpoint, moves the registry's root to the one key, and spends the request" $ do
            (world, request, record) <- booking 1_000 "kli-export-single.cesr"
            base <- length <$> accepted world
            done <- foldedOrFail world request
            transactions <- accepted world
            -- one transaction: no premint of a hash proof precedes the fold
            length transactions `shouldBe` base + 1
            [foldTx] <- pure (drop base transactions)
            let key = requestKey record
            -- the holding: an output of the fold at the checkpoint validator, the committed deposit, the committed datum, the key's active token
            held <- checkpointHolding world key
            map (\(TxIn txId _, _) -> txId) held `shouldBe` [transactionId foldTx]
            forM_ held $ \(_, out) -> do
                out ^. coinTxOutL `shouldBe` Coin (requestDeposit record)
                inlineDatumOf out `shouldBe` Just (requestInitialDatum record)
            -- the registry's root is the root of the one key, in the one state output
            Just (_, stateOut) <- stateOutputOf world
            inlineDatumOf stateOut `shouldBe` Just (stateDatum (registryRootOf [key] []))
            transactionId (doneTransaction done) `shouldBe` transactionId foldTx
            map foldedRef (doneFolded done) `shouldBe` [request]
            map foldedKeyBytes (doneFolded done) `shouldBe` [key]
        it "folds a second identity into a registry that already holds the first: the root is the root of both" $ do
            world <- newWorld 1_000
            single <- loadExport "kli-export-single.cesr"
            multi <- loadExport "kli-export-2-of-5.cesr"
            (firstRef, _) <- bookDirectly world single
            (secondRef, _) <- bookDirectly world multi
            _ <- foldedOrFail world firstRef
            _ <- foldedOrFail world secondRef
            Just (_, stateOut) <- stateOutputOf world
            inlineDatumOf stateOut
                `shouldBe` Just (stateDatum (registryRootOf [keyOf single, keyOf multi] []))

    describe "the registry state the fold builds on is the one the chain holds" $ do
        it "refuses it as a registry with no state when the node holds no output with the registry's state token" $ do
            (world, request, _) <- booking 1_000 "kli-export-single.cesr"
            Just (stateRef, _) <- stateOutputOf world
            removeOutput world stateRef
            sent0 <- submissionsMade world
            reason <- foldedAt world request >>= refusedBy
            reason `shouldSatisfy` ("NoRegistryState" `isInfixOf`)
            submissionsMade world >>= (`shouldBe` sent0)

    describe "a key the registry holds is refused, before any transaction" $ do
        it "when the same identity was booked twice and the first was folded" $ do
            world <- newWorld 1_000
            export <- loadExport "kli-export-single.cesr"
            (firstRef, _) <- bookDirectly world export
            (secondRef, _) <- bookDirectly world export
            _ <- foldedOrFail world firstRef
            sent0 <- submissionsMade world
            reason <- foldedAt world secondRef >>= refusedBy
            reason `shouldSatisfy` ("KeyAlreadyRegistered" `isInfixOf`)
            submissionsMade world >>= (`shouldBe` sent0)
        it "when the chain holds the key terminal, as a fold that terminated it leaves it, and an unrelated key still folds" $ do
            world <- newWorld 1_000
            export <- loadExport "kli-export-single.cesr"
            multi <- loadExport "kli-export-2-of-5.cesr"
            (firstRef, _) <- bookDirectly world export
            (secondRef, _) <- bookDirectly world export
            (multiRef, _) <- bookDirectly world multi
            _ <- foldedOrFail world firstRef
            Just (stateIn, stateOut) <- stateOutputOf world
            txs <- accepted world
            chain <- readIORef (worldChain world)
            let key = keyOf export
                seed = txInOfReference (riSeed (deployedIdentity (worldDeployed world)))
                -- a terminating fold built by the test, as the replay specs build theirs: it is not a fold of the registry's own
                ending = terminatingFold seed (rlApplicationPolicy (riRelease (deployedIdentity (worldDeployed world)))) (stateIn, stateOut) firstRef key (registryRootOf [] [key])
                endingOut = TxIn (txIdTx ending) (TxIx 0)
                terminated = chain{chainOutputs = Map.insert endingOut (snd (outputAt ending 0)) (Map.delete stateIn (chainOutputs chain))}
                inTerminatedView ref = foldedWithChain world terminated (txs <> [ending]) folderAddress [ref]
            sent0 <- submissionsMade world
            reason <- inTerminatedView secondRef >>= refusedBy
            reason `shouldSatisfy` ("KeyAlreadyRegistered" `isInfixOf`)
            submissionsMade world >>= (`shouldBe` sent0)
            -- control: in the same view an unrelated key is not refused, the fold is built and handed over
            -- (the world's own chain, which never saw the terminating fold, then refuses its spent input)
            built' <- try @SomeException (inTerminatedView multiRef)
            case built' of
                Left failure -> show failure `shouldSatisfy` ("an input is not unspent" `isInfixOf`)
                Right (Left NamedTransaction{}) -> pure ()
                Right (Left _) -> expectationFailure "the unrelated key was refused in the terminated view"
                Right (Right _) -> pure ()
        it "an unrelated fresh key folds while another key is held: the root is the root of both" $ do
            world <- newWorld 1_000
            single <- loadExport "kli-export-single.cesr"
            multi <- loadExport "kli-export-2-of-5.cesr"
            (multiRef, _) <- bookDirectly world multi
            (singleRef, _) <- bookDirectly world single
            _ <- foldedOrFail world multiRef
            done <- foldedOrFail world singleRef
            map foldedKeyBytes (doneFolded done) `shouldBe` [keyOf single]
            Just (_, stateOut) <- stateOutputOf world
            inlineDatumOf stateOut
                `shouldBe` Just (stateDatum (registryRootOf [keyOf multi, keyOf single] []))
        it "when other keys are held too, only this key is the refusal" $ do
            world <- newWorld 1_000
            single <- loadExport "kli-export-single.cesr"
            multi <- loadExport "kli-export-2-of-5.cesr"
            (multiRef, _) <- bookDirectly world multi
            (firstRef, _) <- bookDirectly world single
            (secondRef, _) <- bookDirectly world single
            _ <- foldedOrFail world multiRef
            _ <- foldedOrFail world firstRef
            reason <- foldedAt world secondRef >>= refusedBy
            reason `shouldSatisfy` ("KeyAlreadyRegistered" `isInfixOf`)
            reason `shouldSatisfy` (not . (show (keyOf multi) `isInfixOf`))

    describe "the request" $ do
        it "must be an output the node holds unspent that is a registration of this registry" $ do
            (world, request, _) <- booking 1_000 "kli-export-single.cesr"
            let configuration = txInOfReference (recordConfiguration (deployedRecord (worldDeployed world)))
                unknown = case request of TxIn txId _ -> TxIn txId (TxIx 9)
            sent0 <- submissionsMade world
            a <- foldedAt world unknown >>= refusedBy
            a `shouldSatisfy` ("PendingNotFound" `isInfixOf`)
            b <- foldedAt world configuration >>= refusedBy
            b `shouldSatisfy` ("NotAPendingRegistration" `isInfixOf`)
            submissionsMade world >>= (`shouldBe` sent0)
        it "is refused when the files do not describe the scripts the blueprint derives" $ do
            (world, request, _) <- booking 1_000 "kli-export-single.cesr"
            sent0 <- submissionsMade world
            outcome <- foldedUnderIdentity world (\identity -> identity{riCheckpointValidator = BS.replicate 28 0x99}) request
            case outcome of
                Left (NamedFilesRefused (DeploymentDisagrees _)) -> pure ()
                other -> expectationFailure ("not refused as a disagreeing deployment: " <> either (const "another stop") (const "a settled fold") other)
            submissionsMade world >>= (`shouldBe` sent0)
            -- control: the identity the files describe folds
            genuine <- foldedUnderIdentity world id request
            either (const (expectationFailure "the identity the files describe was refused")) (const (pure ())) genuine

    describe "an output that only looks like the request" $ do
        it "is refused by name before any transaction when it holds the datum and not the approval the booking minted" $ do
            (world, request, _) <- booking 1_000 "kli-export-single.cesr"
            forged <- stripApproval world request
            sent0 <- submissionsMade world
            reason <- foldedAt world forged >>= refusedBy
            reason `shouldSatisfy` ("NotAPendingRegistration" `isInfixOf`)
            submissionsMade world >>= (`shouldBe` sent0)
            -- the genuine request is folded
            genuine <- foldedAt world request
            either (const (expectationFailure "the genuine request was refused")) (const (pure ())) genuine

    describe "a failed read of the node" $ do
        let failures =
                [ ("a query timeout", toException (LocalStateQueryTimeout 1_000_000))
                , ("a lost connection", toException ConnectionLost)
                , ("an unrelated failure", toException (userError "the disk is full"))
                ]
        it "ends the fold with nothing submitted, as a failed read" $
            forM_ failures $ \(label, failure) -> do
                (world, request, _) <- booking 1_000 "kli-export-single.cesr"
                sent0 <- submissionsMade world
                runtime <- failingObservation 1 failure (runtimeOf noFaults world)
                (outcome, _) <- foldedOver world runtime folderAddress [request]
                reason <- readFailedWith outcome
                (label :: String, reason) `shouldBe` (label, show failure)
                submissionsMade world >>= (`shouldBe` sent0)
        it "treats the node client ending as a failed read" $ do
            (world, request, _) <- booking 1_000 "kli-export-single.cesr"
            sent0 <- submissionsMade world
            runtime <- withClient (failingObservationBy 1 . connectionEnds) (runtimeOf noFaults world)
            (outcome, _) <- foldedOver world runtime folderAddress [request]
            reason <- readFailedWith outcome
            reason `shouldSatisfy` ("ConnectionLost" `isInfixOf`)
            submissionsMade world >>= (`shouldBe` sent0)
        it "is not caused by a cancellation, which passes through as itself" $ do
            (world, request, _) <- booking 1_000 "kli-export-single.cesr"
            runtime <- failingObservation 1 (toException UserInterrupt) (runtimeOf noFaults world)
            outcome <- try @AsyncException (foldedOver world runtime folderAddress [request])
            either show (const "a stop record") outcome `shouldBe` show UserInterrupt

    describe "the deadline of the request" $ do
        it "ends the validity of the fold by the deadline" $ do
            (world, request, record) <- booking 1_000 "kli-export-single.cesr"
            let deadline = requestProcessDeadline record
            -- thirty slots before the deadline: Singular's window starts at the tip and its end is the deadline's slot
            setTip world (deadlineSlot deadline - 30)
            base <- length <$> accepted world
            _ <- foldedOrFail world request
            [foldTx] <- drop base <$> accepted world
            let endsBy limit tx = case tx ^. bodyTxL . vldtTxBodyL of
                    ValidityInterval _ (SJust slot) -> slotStart 1_000 (toInteger (unSlotNo slot)) <= limit
                    _ -> False
            endsBy deadline foldTx `shouldBe` True
            -- control: the predicate is false for the same transaction against a deadline five slots earlier
            endsBy (deadline - 5_000) foldTx `shouldBe` False
        it "refuses by name before any transaction when no whole slot is left" $
            forM_ [10_095, 10_096, 10_200] $ \tip -> do
                (world, request, _) <- booking 1_000 "kli-export-single.cesr"
                setTip world tip
                sent0 <- submissionsMade world
                reason <- foldedAt world request >>= refusedBy
                (tip, "ProcessingWindowClosed" `isInfixOf` reason) `shouldBe` (tip, True)
                submissionsMade world >>= (\n -> (tip, n) `shouldBe` (tip, sent0))
