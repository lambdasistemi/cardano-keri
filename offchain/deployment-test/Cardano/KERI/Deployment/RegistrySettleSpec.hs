{-# LANGUAGE NumericUnderscores #-}
{-# LANGUAGE OverloadedStrings #-}

{- |
Module      : Cardano.KERI.Deployment.RegistrySettleSpec
Description : a claim nobody refuted is settled once the window has passed, and not a millisecond before

The plan of a settlement, its run over a deployed registry on a chain that keeps its unspent outputs, and the
ledger's judgement of what the run submits.
-}
module Cardano.KERI.Deployment.RegistrySettleSpec (spec) where

import Cardano.Crypto.Hash (hashFromBytes)
import Cardano.KERI.AID.Checkpoint.Datum (CheckpointDatum (..), checkpointDatumToData, convictedOf)
import Cardano.KERI.AID.Checkpoint.Suspension (RecordedDatum (..), RecordedRotation (..), SuspensionClaim (..), recordedDatumFromData, recordedDatumToData)
import Cardano.KERI.AID.Release (ClaimTerms (..))
import Cardano.KERI.Deployment.KelFixtures (stream)
import Cardano.KERI.Deployment.LedgerEvaluation (Purpose (..), accepts, refusedAt)
import Cardano.KERI.Deployment.Registry (RegistryTerms (..))
import Cardano.KERI.Deployment.Registry.Chain (RegistryRuntime (..))
import Cardano.KERI.Deployment.Registry.Claim (Claimed (..))
import Cardano.KERI.Deployment.Registry.Command.Common (renderInstantUtc)
import Cardano.KERI.Deployment.Registry.Deploy (Deployed (..))
import Cardano.KERI.Deployment.Registry.Settle
import Cardano.KERI.Deployment.Registry.Transaction.Checkpoint (CheckpointMove (..))
import Cardano.KERI.Deployment.Registry.Window (reachedIn)
import Cardano.KERI.Deployment.RegistryAdvanceSpec (aid, base, liveOfStream, outputWith, spentRef)
import Cardano.KERI.Deployment.RegistryBookingChain
import Cardano.KERI.Deployment.RegistryClaimSpec (answersOf, claimOpened, editOutputs, evaluatorTime, recording)
import Cardano.KERI.Deployment.RegistryDeploySpec (Chain (..), noFaults, walletAddress)
import Cardano.KERI.Deployment.RegistryLiftSpec (funded, holding, plant, suspendedOn, termsOf)
import Cardano.KERI.Deployment.RegistryValidityEndSpec (atTip, longNetwork, timeOf)
import Cardano.KERI.Deployment.Script (CheckpointTerms (..))
import Cardano.Ledger.Address (Addr (..), serialiseAddr)
import Cardano.Ledger.Api.Tx (bodyTxL)
import Cardano.Ledger.Api.Tx.Body (feeTxBodyL, inputsTxBodyL, outputsTxBodyL)
import Cardano.Ledger.Api.Tx.Out (TxOut, addrTxOutL, coinTxOutL, datumTxOutL)
import Cardano.Ledger.BaseTypes (Network (..), TxIx (..))
import Cardano.Ledger.Coin (Coin (..))
import Cardano.Ledger.Conway (ConwayEra)
import Cardano.Ledger.Credential (Credential (..), StakeReference (..))
import Cardano.Ledger.Hashes (KeyHash (..))
import Cardano.Ledger.TxIn (TxIn (..))
import Control.Monad (forM_, unless, void)
import Data.ByteString qualified as BS
import Data.Foldable (toList)
import Data.IORef (modifyIORef', newIORef, readIORef, writeIORef)
import Data.Map.Strict qualified as Map
import Data.Maybe (fromJust)
import Data.Set qualified as Set
import Lens.Micro ((&), (.~), (^.))
import Singular.Registry.TxBuilder.Internal (mkInlineDatum)
import Singular.State.Assemble (inlineDatumOf)
import Test.Hspec

-- | The claim of a checkpoint of 'base' opened at this time.
claimAt :: Integer -> SuspensionClaim
claimAt openedAt =
    SuspensionClaim
        { scSuspender = serialiseAddr walletAddress
        , scSn = 2
        , scDigest = BS.replicate 32 0x62
        , scOpenedAt = openedAt
        , scStake = 22_000_000
        }

-- | Plant the checkpoint of 'base' under the claim given, its pool and the stake beyond its floor.
plantClaimed :: World -> SuspensionClaim -> IO (TxOut ConwayEra)
plantClaimed world claim = do
    out <- holding world (funded + scStake claim) (`CheckpointClaimedDatum` claim)
    plant world out
    pure out

request :: World -> SettleRequest
request world =
    SettleRequest
        { settleBlueprint = worldBlueprint world
        , settleIdentity = deployedIdentity (worldDeployed world)
        , settleRecord = deployedRecord (worldDeployed world)
        , settleAid = aid
        , settlePayer = walletAddress
        }

windowOf :: World -> IO Integer
windowOf world = claimWindowMilliseconds . termsClaim . registryCheckpointTerms <$> termsOf world

-- | What the claimant is paid: the registry's freeze bond and the claim's stake.
paidOf :: World -> IO Integer
paidOf world = (\terms -> termsFreezeBond (registryCheckpointTerms terms) + 22_000_000) <$> termsOf world

settle :: RegistryRuntime -> World -> IO (Either SettleFailure Settled)
settle runtime world = settleClaim runtime (\_ -> pure True) (\_ -> pure ()) (request world)

-- | The settlement over a runtime that reads time as this tip of a network of one-second slots does.
atSlot :: World -> Integer -> RegistryRuntime
atSlot world slot = (runtimeOf noFaults world){rtReached = atTip longNetwork slot . reachedIn}

spec :: Spec
spec = describe "#734 a claim nobody refuted is settled once the window has passed" $ do
    describe "the plan" $ do
        it "pays the claimant the freeze bond and the stake, and suspends the checkpoint on the claimed rotation" $ do
            world <- newAttestedWorld 1_000
            terms <- termsOf world
            live <- liveOfStream (stream [base])
            out <- plantClaimed world (claimAt 5_000)
            window <- windowOf world
            paid <- paidOf world
            plan <- either (fail . show) pure (planSettle terms aid (spentRef, out))
            (settleSpent plan, settleClaimed plan) `shouldBe` ((spentRef, out), claimAt 5_000)
            (settleFromMs plan, settlePaid plan) `shouldBe` (5_000 + window, paid)
            moveSuccessor (settleMove plan) `shouldBe` recordedDatumToData (CheckpointSuspendedDatum live (RecordedRotation 2 (BS.replicate 32 0x62)))
            movePayee (settleMove plan) `shouldBe` walletAddress
        it "names the status of a checkpoint with no open claim" $ do
            world <- newAttestedWorld 1_000
            terms <- termsOf world
            live <- liveOfStream (stream [base])
            convicted <- maybe (fail "no convicted form") pure (convictedOf live)
            let refused out = either Just (const Nothing) (planSettle terms aid (spentRef, out))
                status word = Just (NoOpenClaim aid word)
            holding world funded NoRecordDatum >>= (`shouldBe` status "checkpoint-live") . refused
            holding world funded suspendedOn >>= (`shouldBe` status "checkpoint-suspended") . refused
            refused (outputWith world live & datumTxOutL .~ mkInlineDatum (checkpointDatumToData (V2 convicted))) `shouldBe` status "checkpoint-convicted"
        it "says each refusal with its name" $ do
            let duration :: Integer -> String
                duration millis = show millis <> " ms"
                said = renderSettleRefusal duration renderInstantUtc
            said (NoOpenClaim "EAid" "checkpoint-live") `shouldBe` "no-open-claim: there is nothing to settle: the status of EAid is checkpoint-live"
            said (WindowOpen 1_800_000_090_000 1_800_000_000_000)
                `shouldBe` ("window-open: the claim cannot be settled before " <> renderInstantUtc 1_800_000_090_000 <> ", in " <> duration 90_000 <> "; until a settlement is on the chain it can be refuted; run this again then")
    describe "the time" $ do
        it "refuses a millisecond before the time a claim can be settled from, submitting nothing, and builds at it" $ do
            world <- newAttestedWorld 1_000
            window <- windowOf world
            now <- timeOf longNetwork 700_000
            sent <- submissionsMade world
            _ <- plantClaimed world (claimAt (now - window + 1))
            settle (atSlot world 700_000) world >>= (`shouldBe` Left (SettleNotBuilt (WindowOpen (now + 1) now)))
            submissionsMade world `shouldReturn` sent
            _ <- plantClaimed world (claimAt (now - window))
            void (settle (atSlot world 700_000) world >>= either (fail . show) pure)
            submissionsMade world `shouldReturn` (sent + 1)
        it "says window-open of a claim opened just now, seven days ahead of the ledger's horizon" $ do
            world <- newAttestedWorld 1_000
            window <- windowOf world
            now <- timeOf longNetwork 100_000
            _ <- plantClaimed world (claimAt now)
            settle (atSlot world 100_000) world >>= (`shouldBe` Left (SettleNotBuilt (WindowOpen (now + window) now)))
    describe "the run" $ do
        it "asks with the plan, submits one settlement that pays the claimant and suspends the checkpoint, and reports it" $ do
            world <- newAttestedWorld 1_000
            window <- windowOf world
            paid <- paidOf world
            tip <- readIORef (worldTip world)
            out <- plantClaimed world (claimAt (slotStart (worldSlotMs world) tip - window))
            asked <- newIORef []
            events <- newIORef []
            sent <- submissionsMade world
            settled <-
                settleClaim (runtimeOf noFaults world) (\plan -> modifyIORef' asked (<> [settlePaid plan]) >> pure True) (\e -> modifyIORef' events (<> [e])) (request world)
                    >>= either (fail . show) pure
            readIORef asked >>= (`shouldBe` [paid])
            submissionsMade world `shouldReturn` (sent + 1)
            (settledSpent settled, settledPaid settled) `shouldBe` (spentRef, paid)
            settledSuccessor settled `shouldBe` TxIn (settledTransaction settled) (TxIx 0)
            chain <- readIORef (worldChain world)
            successor <- maybe (fail "no successor") pure (Map.lookup (settledSuccessor settled) (chainOutputs chain))
            payment <- maybe (fail "no payment") pure (Map.lookup (TxIn (settledTransaction settled) (TxIx 1)) (chainOutputs chain))
            successor ^. coinTxOutL `shouldBe` Coin (unCoin (out ^. coinTxOutL) - paid)
            (payment ^. coinTxOutL, payment ^. addrTxOutL) `shouldBe` (Coin paid, walletAddress)
            fmap recordsSuspension (inlineDatumOf successor >>= recordedDatumFromData) `shouldBe` Just (Just (RecordedRotation 2 (BS.replicate 32 0x62)))
            readIORef events >>= \case
                [spending, SettleSubmitting submitted, SettleSettledOnChain landed output _] -> do
                    spending `shouldBe` SettleSpending spentRef 2 paid
                    (submitted, landed, output) `shouldBe` (settledTransaction settled, settledTransaction settled, settledSuccessor settled)
                other -> expectationFailure ("the events of a settlement: " <> show other)
        it "pays the claimant, and a payer who is another pays only the fee" $ do
            world <- newAttestedWorld 1_000
            window <- windowOf world
            paid <- paidOf world
            tip <- readIORef (worldTip world)
            let other = Addr Testnet (KeyHashObj (KeyHash (fromJust (hashFromBytes (BS.replicate 28 0x44))))) StakeRefNull
            _ <- plantClaimed world (claimAt (slotStart (worldSlotMs world) tip - window)){scSuspender = serialiseAddr other}
            (kept, submitted) <- recording world (runtimeOf noFaults world)
            _ <- settle kept world >>= either (fail . show) pure
            submitted >>= \case
                [(tx, utxo)] -> do
                    let coinsOf out = unCoin (out ^. coinTxOutL)
                        outputs = toList (tx ^. bodyTxL . outputsTxBodyL)
                        given = sum [coinsOf out | ref <- Set.toList (tx ^. bodyTxL . inputsTxBodyL), ref /= spentRef, Just out <- [Map.lookup ref utxo]]
                        returned = sum [coinsOf out | out <- outputs, out ^. addrTxOutL == walletAddress]
                    [coinsOf out | out <- outputs, out ^. addrTxOutL == other] `shouldBe` [paid]
                    given - returned `shouldBe` unCoin (tx ^. bodyTxL . feeTxBodyL)
                made -> expectationFailure ("the settlement submitted " <> show (length made) <> " transactions")
        it "submits nothing when the question is answered no" $ do
            world <- newAttestedWorld 1_000
            window <- windowOf world
            tip <- readIORef (worldTip world)
            _ <- plantClaimed world (claimAt (slotStart (worldSlotMs world) tip - window))
            sent <- submissionsMade world
            outcome <- settleClaim (runtimeOf noFaults world) (\_ -> pure False) (\_ -> pure ()) (request world)
            outcome `shouldBe` Left SettleDeclined
            submissionsMade world `shouldReturn` sent
        it "refuses an identifier with no checkpoint" $ do
            world <- newAttestedWorld 1_000
            settle (runtimeOf noFaults world) world >>= (`shouldBe` Left (SettleNotBuilt (SettleNoCheckpoint aid)))
    describe "the ledger with the real scripts, on a registry with a fault bound" $
        it "accepts the settlement of the claim a run opened, paying the claimant the stake and the bond, and refuses one changed amount or record" $ do
            world <- newJointWorld 1 1_000
            let timed = evaluatorTime world (runtimeOf noFaults world)
            claimed <- claimOpened world timed
            window <- windowOf world
            paid <- paidOf world
            -- the first slot at or after the time the claim can be settled from, as the evaluation reads slots
            writeIORef (worldTip world) ((claimedSettleFromMs claimed + 999) `div` 1_000 - 1_700_000_000 + 1_000)
            (kept, submitted) <- recording world timed
            _ <- settle kept world >>= either (fail . show) pure
            (tx, utxo) <-
                submitted >>= \case
                    [one] -> pure one
                    other -> fail ("the settlement submitted " <> show (length other) <> " transactions")
            window `shouldSatisfy` (> 0)
            answers <- answersOf utxo tx
            accepts answers `shouldBe` True
            length answers `shouldBe` 1
            let pay change = \case
                    successor : payment : rest -> successor : (payment & coinTxOutL .~ Coin (paid + change)) : rest
                    outputs -> outputs
                keep amount = \case
                    successor : rest -> (successor & coinTxOutL .~ Coin (unCoin (successor ^. coinTxOutL) + amount)) : rest
                    [] -> []
                record = \case
                    successor : rest -> case inlineDatumOf successor >>= recordedDatumFromData of
                        Just (CheckpointSuspendedDatum live (RecordedRotation sn digest)) ->
                            (successor & datumTxOutL .~ mkInlineDatum (recordedDatumToData (CheckpointSuspendedDatum live (RecordedRotation (sn + 1) digest)))) : rest
                        _ -> successor : rest
                    [] -> []
            forM_ [("one lovelace less to the claimant", pay (-1)), ("one lovelace less left on the checkpoint", keep (-1)), ("another number recorded", record)] $ \(what, edit) -> do
                let edited = editOutputs edit tx
                edited `shouldNotBe` tx
                verdict <- answersOf utxo edited
                unless (refusedAt edited verdict (SpendingOf (claimedSuccessor claimed))) $
                    expectationFailure ("accepted with " <> what <> ": " <> show verdict)
  where
    recordsSuspension = \case
        CheckpointSuspendedDatum _ rotationRecorded -> Just rotationRecorded
        _ -> Nothing
    unCoin (Coin lovelace) = lovelace
