{-# LANGUAGE NumericUnderscores #-}
{-# LANGUAGE OverloadedStrings #-}

{- |
Module      : Cardano.KERI.Deployment.RegistryLiftSpec
Description : a suspended checkpoint is lifted by the rotation it was settled on, and refused by name otherwise

The plan and the run of a lift over a deployed registry on a chain that keeps its unspent outputs. The amounts are
read from the terms the registry was deployed with. The ledger's judgement of the move is in
"Cardano.KERI.Deployment.RegistrySuspensionEvaluationSpec".
-}
module Cardano.KERI.Deployment.RegistryLiftSpec (spec, settled, lower, suspendedOn) where

import Cardano.KERI.AID.Checkpoint.Datum (CheckpointDatum (..), CheckpointDatumV2 (..), KeyStateView (..), blake2b_256, checkpointDatumFromData, checkpointDatumToData, convictedOf)
import Cardano.KERI.AID.Checkpoint.Suspension (RecordedDatum (..), RecordedRotation (..), SuspensionClaim (..), recordedDatumToData)
import Cardano.KERI.Deployment.KEL (RotationExport (..))
import Cardano.KERI.Deployment.KelFixtures (Made (..), stream)
import Cardano.KERI.Deployment.Registry (RegistryTerms (..))
import Cardano.KERI.Deployment.Registry.Advance (AdvanceEvent (..), AdvanceRefusal (..), AdvanceRequest (..))
import Cardano.KERI.Deployment.Registry.Chain (deriveRecordedDeployment)
import Cardano.KERI.Deployment.Registry.Deploy (Deployed (..))
import Cardano.KERI.Deployment.Registry.Lift
import Cardano.KERI.Deployment.Registry.Transaction.Types (RegistryDeployment (..))
import Cardano.KERI.Deployment.RegistryAdvanceSpec (aid, attestedWorld, base, liveOfStream, outputWith, requestOf, rotates, spentRef, writtenBy)
import Cardano.KERI.Deployment.RegistryBookingChain
import Cardano.KERI.Deployment.RegistryDeploySpec (Chain (..), noFaults, walletAddress)
import Cardano.KERI.Deployment.Script (CheckpointTerms (..))
import Cardano.Ledger.Api.Tx.Out (TxOut, coinTxOutL, datumTxOutL)
import Cardano.Ledger.BaseTypes (TxIx (..))
import Cardano.Ledger.Coin (Coin (..))
import Cardano.Ledger.Conway (ConwayEra)
import Cardano.Ledger.TxIn (TxIn (..))
import Control.Monad (void)
import Data.ByteString qualified as BS
import Data.IORef (modifyIORef', newIORef, readIORef)
import Data.Map.Strict qualified as Map
import Lens.Micro ((&), (.~), (^.))
import Singular.Registry.TxBuilder.Internal (mkInlineDatum)
import Singular.State.Assemble (inlineDatumOf)
import Test.Hspec

-- | The rotation the suspension was settled on, and one of a lower number that reveals the same commitments.
settled, lower :: Made
settled = rotates base 2 [0x20, 0x21] [0x20, 0x21] [0x30 .. 0x34]
lower = rotates base 1 [0x22, 0x23] [0x22, 0x23] [0x40 .. 0x44]

-- | The checkpoint suspended on the rotation 'settled'.
suspendedOn :: CheckpointDatumV2 -> RecordedDatum
suspendedOn live = CheckpointSuspendedDatum live (RecordedRotation 2 (blake2b_256 (madeEvent settled)))

-- | The terms the world's registry was deployed with: its floor and its checkpoint's amounts.
termsOf :: World -> IO RegistryTerms
termsOf world = do
    let deployed = worldDeployed world
    deployment <- either (fail . show) pure (deriveRecordedDeployment (worldBlueprint world) (deployedIdentity deployed) (deployedRecord deployed))
    pure (deploymentTerms deployment)

-- | The successor a lift left on the chain, and the sequence number of its live datum when it records nothing beside it.
successorIn :: World -> Lifted -> IO (TxOut ConwayEra, Maybe Integer)
successorIn world lifted = do
    chain <- readIORef (worldChain world)
    out <- maybe (fail "the successor is not on the chain") pure (Map.lookup (liftedSuccessor lifted) (chainOutputs chain))
    pure (out, inlineDatumOf out >>= checkpointDatumFromData >>= sequenceOf)
  where
    sequenceOf = \case
        V2 live@CheckpointLive{} -> Just (lvSn live)
        _ -> Nothing

-- | The checkpoint of 'base', under the datum given, holding the lovelace given.
holding :: World -> Integer -> (CheckpointDatumV2 -> RecordedDatum) -> IO (TxOut ConwayEra)
holding world coin recorded = do
    live <- liveOfStream (stream [base])
    pure (outputWith world live & coinTxOutL .~ Coin coin & datumTxOutL .~ mkInlineDatum (recordedDatumToData (recorded live)))

plant :: World -> TxOut ConwayEra -> IO ()
plant world out = modifyIORef' (worldChain world) $ \chain -> chain{chainOutputs = Map.insert spentRef out (chainOutputs chain)}

claimOn :: CheckpointDatumV2 -> RecordedDatum
claimOn live = CheckpointClaimedDatum live SuspensionClaim{scSuspender = BS.replicate 29 0x61, scSn = 2, scDigest = BS.replicate 32 0x62, scOpenedAt = 1, scStake = 22_000_000}

liftOver :: World -> (LiftEvent -> IO ()) -> IO (Either LiftFailure Lifted)
liftOver world report = liftSuspension (runtimeOf noFaults world) report (requestOf world (Right (writtenBy [base])) (stream [base, lower, settled]))

-- | A lift over a request whose history must not be read.
liftUnread :: World -> IO (Either LiftFailure Lifted)
liftUnread world =
    liftSuspension
        (runtimeOf noFaults world)
        (const (pure ()))
        (requestOf world (Right []) (stream [base, settled])){advanceWriter = \_ -> fail "the history was read"}

spec :: Spec
spec = describe "#734 a suspended checkpoint is lifted by the rotation it was settled on" $ do
    it "says each refusal with its name" $ do
        renderLiftRefusal (NotSuspended "EAid" "checkpoint-live") `shouldBe` "not-suspended: there is nothing to lift: the status of EAid is checkpoint-live"
        renderLiftRefusal (ClaimOpen spentRef)
            `shouldBe` ("claim-open: a claim is open on checkpoint " <> show spentRef <> " and has not settled; ckeri registry advance refutes it")
        renderLiftRefusal (SettledRotationAbsent 2)
            `shouldBe` "rotation-is-another: the export does not hold the settled rotation, to sequence number 2; no other rotation lifts the suspension"
    describe "the plan" $ do
        it "moves a suspended checkpoint to the settled rotation, found behind another" $ do
            world <- attestedWorld
            out <- holding world 40_000_000 suspendedOn
            case planLift Nothing aid (stream [base, lower, settled]) (writtenBy [base]) walletAddress (spentRef, out) of
                Right (_, rotation) -> cdNativeSn (rotationDatum rotation) `shouldBe` 2
                Left refusal -> expectationFailure (renderLiftRefusal refusal)
        it "names what stands in the checkpoint's place of a suspension" $ do
            world <- attestedWorld
            live <- liveOfStream (stream [base])
            convicted <- maybe (fail "no convicted form") pure (convictedOf live)
            let planned out = void (planLift Nothing aid (stream [base, settled]) (writtenBy [base]) walletAddress (spentRef, out))
                status word = Left (NotSuspended aid word)
            holding world 40_000_000 NoRecordDatum >>= (`shouldBe` status "checkpoint-live") . planned
            planned (outputWith world live & datumTxOutL .~ mkInlineDatum (checkpointDatumToData (V2 convicted))) `shouldBe` status "checkpoint-convicted"
            holding world 40_000_000 claimOn >>= (`shouldBe` Left (ClaimOpen spentRef)) . planned
        it "refuses an export that does not hold the settled rotation, another of its number and one below it included" $ do
            world <- attestedWorld
            out <- holding world 40_000_000 suspendedOn
            let rival = rotates base 2 [0x22, 0x23] [0x22, 0x23] [0x40 .. 0x44]
                planned events = void (planLift Nothing aid (stream events) (writtenBy [base]) walletAddress (spentRef, out))
            mapM_ (\events -> planned events `shouldBe` Left (SettledRotationAbsent 2)) [[base], [base, lower], [base, rival], [base, lower, rival]]
    describe "the run" $ do
        it "lifts: the freeze bond goes back into the checkpoint and the premium to the payer when the pool holds it" $ do
            world <- attestedWorld
            terms <- termsOf world
            let amounts = registryCheckpointTerms terms
            out <- holding world 40_000_000 suspendedOn
            plant world out
            events <- newIORef []
            sent <- submissionsMade world
            lifted <- liftOver world (\e -> modifyIORef' events (e :)) >>= either (fail . show) pure
            (liftedSpent lifted, liftedFreezeBond lifted, liftedPremium lifted) `shouldBe` (spentRef, termsFreezeBond amounts, termsPremium amounts)
            liftedSuccessor lifted `shouldBe` TxIn (liftedTransaction lifted) (TxIx 0)
            submissionsMade world `shouldReturn` (sent + 1)
            (successor, sn) <- successorIn world lifted
            successor ^. coinTxOutL `shouldBe` Coin (40_000_000 + termsFreezeBond amounts - termsPremium amounts)
            sn `shouldBe` Just 2
            seen <- reverse <$> readIORef events
            case seen of
                [spending, AdvanceSubmitting submitted, AdvanceSettled landed output _] -> do
                    spending `shouldBe` AdvanceSpending spentRef 0 2
                    (submitted, landed, output) `shouldBe` (liftedTransaction lifted, liftedTransaction lifted, liftedSuccessor lifted)
                other -> expectationFailure ("the events of a lift: " <> show other)
        it "lifts a checkpoint whose pool is below the premium, and pays none" $ do
            world <- attestedWorld
            terms <- termsOf world
            let amounts = registryCheckpointTerms terms
                floorOnly = registryMinimumAda terms + termsDeposit amounts
            holding world floorOnly suspendedOn >>= plant world
            lifted <- liftOver world (const (pure ())) >>= either (fail . show) pure
            (liftedFreezeBond lifted, liftedPremium lifted) `shouldBe` (termsFreezeBond amounts, 0)
            (successor, _) <- successorIn world lifted
            successor ^. coinTxOutL `shouldBe` Coin (floorOnly + termsFreezeBond amounts)
        it "refuses a checkpoint that is not suspended before it reads the history, and submits nothing" $ do
            world <- attestedWorld
            sent <- submissionsMade world
            holding world 40_000_000 NoRecordDatum >>= plant world
            liftUnread world >>= (`shouldBe` Left (LiftNotBuilt (NotSuspended aid "checkpoint-live")))
            holding world 40_000_000 claimOn >>= plant world
            liftUnread world >>= (`shouldBe` Left (LiftNotBuilt (ClaimOpen spentRef)))
            submissionsMade world `shouldReturn` sent
        it "refuses an identifier with no checkpoint" $ do
            world <- attestedWorld
            liftUnread world >>= (`shouldBe` Left (LiftNotBuilt (LiftRefused (NoLiveCheckpoint aid))))
