{-# LANGUAGE NumericUnderscores #-}
{-# LANGUAGE OverloadedStrings #-}

{- |
Module      : Cardano.KERI.Deployment.RegistryLiftSpec
Description : a suspended checkpoint is lifted by the rotation it was settled on, and refused by name otherwise

The plan and the run of a lift over a deployed registry on a chain that keeps its unspent outputs. The amounts are
read from the terms the registry was deployed with. The ledger's judgement of the move is in
"Cardano.KERI.Deployment.RegistrySuspensionEvaluationSpec".
-}
module Cardano.KERI.Deployment.RegistryLiftSpec (spec, settled, lower, suspendedOn, termsOf, funded, holding, plant) where

import Cardano.KERI.AID.Checkpoint.Datum (CheckpointDatum (..), CheckpointDatumV2 (..), KeyStateView (..), blake2b_256, checkpointDatumFromData, checkpointDatumToData, convictedOf)
import Cardano.KERI.AID.Checkpoint.Suspension (RecordedDatum (..), RecordedRotation (..), SuspensionClaim (..), recordedDatumToData)
import Cardano.KERI.Deployment.KEL (RotationExport (..), RotationRefusal (..))
import Cardano.KERI.Deployment.KelFixtures (Inception (..), Made (..), Rotation (..), Rule (..), inception, rotation, stream)
import Cardano.KERI.Deployment.LedgerEvaluation (Purpose (..), accepts, purposeOf)
import Cardano.KERI.Deployment.LedgerEvaluation qualified as Evaluation
import Cardano.KERI.Deployment.Registry (RegistryTerms (..))
import Cardano.KERI.Deployment.Registry.Advance (AdvanceEvent (..), AdvanceRefusal (..), AdvanceRequest (..), WriterMissing (..))
import Cardano.KERI.Deployment.Registry.Chain (RegistryRuntime (..), deriveRecordedDeployment, renderTxIn)
import Cardano.KERI.Deployment.Registry.Deploy (Deployed (..))
import Cardano.KERI.Deployment.Registry.Lift
import Cardano.KERI.Deployment.Registry.Transaction.Types (RegistryDeployment (..))
import Cardano.KERI.Deployment.RegistryAdvanceSpec (aid, attestedPolicyIds, attestedWorld, base, liveOfStream, outputWith, requestOf, rotates, spentRef, writtenBy)
import Cardano.KERI.Deployment.RegistryBookingChain
import Cardano.KERI.Deployment.RegistryDeploySpec (Chain (..), noFaults, walletAddress)
import Cardano.KERI.Deployment.Script (CheckpointTerms (..))
import Cardano.KERI.Deployment.TransactionRuntime (TransactionRuntime (..))
import Cardano.Ledger.Alonzo.TxWits (Redeemers (..))
import Cardano.Ledger.Api.Scripts.Data (getPlutusData)
import Cardano.Ledger.Api.Tx (txIdTx, witsTxL)
import Cardano.Ledger.Api.Tx.Out (TxOut, coinTxOutL, datumTxOutL)
import Cardano.Ledger.Api.Tx.Wits (rdmrsTxWitsL)
import Cardano.Ledger.BaseTypes (TxIx (..))
import Cardano.Ledger.Coin (Coin (..))
import Cardano.Ledger.Conway (ConwayEra)
import Cardano.Ledger.Mary.Value (PolicyID)
import Cardano.Ledger.TxIn (TxIn (..))
import Cardano.Node.Client.Ledger (ConwayTx)
import Control.Monad (forM_, void)
import Data.ByteString qualified as BS
import Data.IORef (modifyIORef', newIORef, readIORef)
import Data.List (isInfixOf)
import Data.Map.Strict qualified as Map
import Data.Text.Encoding qualified as TE
import Data.Word (Word8)
import Lens.Micro ((&), (.~), (^.))
import PlutusCore.Data qualified as PLC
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

-- | Above the floor of the test registry's suspended checkpoints (its deposit of 1,000 ADA and its least value): a pool of 7 ADA.
funded :: Integer
funded = 1_012_000_000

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
            `shouldBe` ("claim-open: a claim is open on checkpoint " <> renderTxIn spentRef <> " and has not settled; ckeri registry advance can refute it")
        renderLiftRefusal (SettledRotationAbsent 2)
            `shouldBe` "rotation-is-another: the export does not hold the settled rotation, to sequence number 2; no other rotation lifts the suspension"
    it "says of missing writer evidence that the checkpoint is the suspended one, not a live one" $ do
        let said missing = renderLiftRefusal (LiftRefused (WriterEvidenceMissing spentRef missing))
            ofTheSuspended = "writer-evidence-missing: the suspended checkpoint " <> renderTxIn spentRef <> ": "
        said (WriterEvidenceAbsent "none") `shouldBe` ofTheSuspended <> "the signed bytes of the writing event are absent: none"
        said (WriterHistoryUnfollowed "why")
            `shouldBe` ofTheSuspended <> "the history from the registration to the suspended checkpoint cannot be followed: why"
    it "says of a refused rotation that the checkpoint is the suspended one, whatever the refusal" $ do
        let said = renderLiftRefusal . LiftRefused . RotationRefused spentRef
            refusals =
                [ ExportUnreadable "why"
                , RotationOfAnotherIdentifier
                , WriterUnreadable "why"
                , WriterOfAnotherIdentifier
                , WriterDoesNotProject 1
                , NoLaterRotation 1
                , RotationNotLater 1 1
                , PriorQuorumUnsatisfied
                , ReceiptQuorumUnsatisfied
                ]
        said RotationOfAnotherIdentifier
            `shouldBe` "the suspended checkpoint "
                <> renderTxIn spentRef
                <> ": rotation-of-other-identity: an event of the export is of another identifier than the suspended checkpoint's"
        -- every refusal is asked before any is judged, so one run shows each that is wrong
        filter ("live checkpoint" `isInfixOf`) (map said refusals) `shouldBe` []
    it "says of an interval too short that a lift of the suspended checkpoint cannot be built" $
        renderLiftRefusal (LiftRefused (NoValidityWindow spentRef))
            `shouldBe` "no-validity-window: the interval from the tip is too short to build a lift of the suspended checkpoint "
                <> renderTxIn spentRef
    describe "the plan" $ do
        it "moves a suspended checkpoint to the settled rotation, found behind another" $ do
            world <- attestedWorld
            out <- holding world funded suspendedOn
            case planLift Nothing aid (stream [base, lower, settled]) (writtenBy [base]) walletAddress (spentRef, out) of
                Right (_, found) -> cdNativeSn (rotationDatum found) `shouldBe` 2
                Left refusal -> expectationFailure (renderLiftRefusal refusal)
        it "names what stands in the checkpoint's place of a suspension" $ do
            world <- attestedWorld
            live <- liveOfStream (stream [base])
            convicted <- maybe (fail "no convicted form") pure (convictedOf live)
            let planned out = void (planLift Nothing aid (stream [base, settled]) (writtenBy [base]) walletAddress (spentRef, out))
                status word = Left (NotSuspended aid word)
            holding world funded NoRecordDatum >>= (`shouldBe` status "checkpoint-live") . planned
            planned (outputWith world live & datumTxOutL .~ mkInlineDatum (checkpointDatumToData (V2 convicted))) `shouldBe` status "checkpoint-convicted"
            holding world funded claimOn >>= (`shouldBe` Left (ClaimOpen spentRef)) . planned
        it "refuses an export that does not hold the settled rotation, another of its number and one below it included" $ do
            world <- attestedWorld
            out <- holding world funded suspendedOn
            let rival = rotates base 2 [0x22, 0x23] [0x22, 0x23] [0x40 .. 0x44]
                planned events = void (planLift Nothing aid (stream events) (writtenBy [base]) walletAddress (spentRef, out))
            mapM_ (\events -> planned events `shouldBe` Left (SettledRotationAbsent 2)) [[base], [base, lower], [base, rival], [base, lower, rival]]
    describe "the run" $ do
        it "lifts: the freeze bond goes back into the checkpoint and the premium to the payer when the pool holds it" $ do
            world <- attestedWorld
            terms <- termsOf world
            let amounts = registryCheckpointTerms terms
            out <- holding world funded suspendedOn
            plant world out
            events <- newIORef []
            sent <- submissionsMade world
            lifted <- liftOver world (\e -> modifyIORef' events (e :)) >>= either (fail . show) pure
            (liftedSpent lifted, liftedFreezeBond lifted, liftedPremium lifted) `shouldBe` (spentRef, termsFreezeBond amounts, termsPremium amounts)
            liftedSuccessor lifted `shouldBe` TxIn (liftedTransaction lifted) (TxIx 0)
            submissionsMade world `shouldReturn` (sent + 1)
            (successor, sn) <- successorIn world lifted
            successor ^. coinTxOutL `shouldBe` Coin (funded + termsFreezeBond amounts - termsPremium amounts)
            sn `shouldBe` Just 2
            seen <- reverse <$> readIORef events
            case seen of
                [spending, AdvanceSubmitting submitted, AdvanceSettled landed output _] -> do
                    spending `shouldBe` AdvanceSpending spentRef 0 2 Nothing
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
            holding world funded NoRecordDatum >>= plant world
            liftUnread world >>= (`shouldBe` Left (LiftNotBuilt (NotSuspended aid "checkpoint-live")))
            holding world funded claimOn >>= plant world
            liftUnread world >>= (`shouldBe` Left (LiftNotBuilt (ClaimOpen spentRef)))
            submissionsMade world `shouldReturn` sent
        it "refuses an identifier with no checkpoint" $ do
            world <- attestedWorld
            liftUnread world >>= (`shouldBe` Left (LiftNotBuilt (LiftRefused (NoLiveCheckpoint aid))))
    describe "of an identifier of five witnesses" $ do
        it "lifts on a registry that bounds its equivocators: the ledger accepts what it submits, with the outgoing receipts the registry asks for" $ do
            world <- newJointWorld 1 1_000
            suspendedFive world >>= plant world
            (outcome, submitted) <- liftRecording world (fiveRequest world (settledBy roster))
            lifted <- either (fail . show) pure outcome
            (tx, utxo) <- case submitted of
                [one] -> pure one
                other -> fail ("the lift submitted " <> show (length other) <> " transactions, not one")
            txIdTx tx `shouldBe` liftedTransaction lifted
            params <- Evaluation.parameters
            let answers = Evaluation.evaluated params utxo tx
            length answers `shouldBe` 3
            accepts answers `shouldBe` True
            (_, change) <- attestedPolicyIds world
            -- five witnesses under a fault bound of one: four receipts, of the five the export holds
            outgoingIn tx change >>= (`shouldBe` 4)
        it "refuses a settled rotation short of its own witnesses' receipts as an advance does, and submits nothing" $
            forM_ [attestedWorld, newJointWorld 1 1_000] $ \deploy -> do
                world <- deploy
                refusesAsAdvance world (take 2 roster) ReceiptQuorumUnsatisfied "receipt-quorum: the witnesses' receipts verified are fewer than the rotation's threshold"
        it "refuses a settled rotation short of the outgoing receipts the registry asks for as an advance does, and submits nothing" $ do
            world <- newJointWorld 1 1_000
            refusesAsAdvance
                world
                (take 3 roster)
                (JointWitnessRefused "rotation 1 requires 4 distinct predecessor receipts; verified 3")
                "joint-witness: rotation 1 requires 4 distinct predecessor receipts; verified 3"

-- | The five witnesses of 'five', three of which make its own threshold.
roster :: [Word8]
roster = [0x70 .. 0x74]

-- | An identifier of five witnesses.
five :: Made
five =
    inception
        Inception
            { icpKeys = [0x10 .. 0x14]
            , icpThreshold = Count 2
            , icpNext = [0x20 .. 0x24]
            , icpNextThreshold = Count 2
            , icpWitnesses = roster
            , icpToad = 3
            , icpTraits = []
            }

-- | The first rotation of 'five', receipted by the witnesses given, from the first of its roster.
settledBy :: [Word8] -> Made
settledBy receipted =
    rotation
        Rotation
            { rotAid = madeAid five
            , rotSn = 1
            , rotPrior = madeDigest five
            , rotPriorNext = madeNext five
            , rotKeys = [0x20, 0x21]
            , rotThreshold = Count 2
            , rotNext = [0x30 .. 0x34]
            , rotNextThreshold = Count 2
            , rotCuts = []
            , rotAdds = []
            , rotToad = 3
            , rotSigners = [0x20, 0x21]
            , rotWitnesses = receipted
            }

-- | The checkpoint of 'five', suspended on its first rotation.
suspendedFive :: World -> IO (TxOut ConwayEra)
suspendedFive world = do
    live <- liveOfStream (stream [five])
    let recorded = CheckpointSuspendedDatum live (RecordedRotation 1 (blake2b_256 (madeEvent (settledBy roster))))
    pure (outputWith world live & coinTxOutL .~ Coin funded & datumTxOutL .~ mkInlineDatum (recordedDatumToData recorded))

fiveRequest :: World -> Made -> LiftRequest
fiveRequest world rotated = (requestOf world (Right (writtenBy [five])) (stream [five, rotated])){advanceAid = TE.decodeUtf8 (madeAid five)}

-- | Run the lift, keeping each transaction it submits and the outputs the chain held at that moment.
liftRecording :: World -> LiftRequest -> IO (Either LiftFailure Lifted, [(ConwayTx, Map.Map TxIn (TxOut ConwayEra))])
liftRecording world request = do
    seen <- newIORef []
    let runtime = runtimeOf noFaults world
        transactions = rtTransactions runtime
        recording =
            transactions
                { trSubmit = \tx -> do
                    chain <- readIORef (worldChain world)
                    modifyIORef' seen (<> [(tx, chainOutputs chain)])
                    trSubmit transactions tx
                }
    outcome <- liftSuspension (settlingThrough runtime{rtTransactions = recording}) (const (pure ())) request
    (,) outcome <$> readIORef seen

-- | The number of outgoing receipts the change policy's redeemer of a transaction carries.
outgoingIn :: ConwayTx -> PolicyID -> IO Int
outgoingIn tx change = do
    let Redeemers redeemers = tx ^. witsTxL . rdmrsTxWitsL
    case getPlutusData . fst <$> Map.lookup (purposeOf tx (Minting change)) redeemers of
        Just (PLC.Constr 0 [PLC.List [PLC.Constr 0 [_, PLC.List receipts]]]) -> pure (length receipts)
        other -> fail ("not the change policy's issue redeemer: " <> show other)

{- | The lift of 'five' with its settled rotation receipted by the witnesses given is refused with what an advance says
of those receipts, of the suspended checkpoint, and submits nothing.
-}
refusesAsAdvance :: World -> [Word8] -> RotationRefusal -> String -> IO ()
refusesAsAdvance world receipted refusal named = do
    suspendedFive world >>= plant world
    sent <- submissionsMade world
    let expected = LiftRefused (RotationRefused spentRef refusal)
    outcome <- liftSuspension (runtimeOf noFaults world) (const (pure ())) (fiveRequest world (settledBy receipted))
    outcome `shouldBe` Left (LiftNotBuilt expected)
    renderLiftRefusal expected `shouldBe` "the suspended checkpoint " <> renderTxIn spentRef <> ": " <> named
    submissionsMade world `shouldReturn` sent
