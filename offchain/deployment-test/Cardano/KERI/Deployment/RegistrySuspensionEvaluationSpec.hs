{-# LANGUAGE DataKinds #-}
{-# LANGUAGE OverloadedStrings #-}

{- |
Module      : Cardano.KERI.Deployment.RegistrySuspensionEvaluationSpec
Description : the suspension moves of the checkpoint, evaluated by the ledger

Each move of a claimed or suspended checkpoint the builders write is handed to the
ledger's script evaluation against the real checkpoint validator and the claim, fact and change policies of the
attested generation: the claim, its settlement, its refutation by its own rotation and by an earlier one, the lift of
a suspension, and the top-up that keeps the record byte for byte. A claim whose digest is not the claimed event's, a
settlement before the window has passed, a lift that deposits the bond and a top-up that changes the record are
refused by the script that owns the rule.
-}
module Cardano.KERI.Deployment.RegistrySuspensionEvaluationSpec (spec) where

import Cardano.KERI.AID.Checkpoint.Datum (CheckpointDatumV2 (..), blake2b_256)
import Cardano.KERI.AID.Checkpoint.Deposit (BondOption (..))
import Cardano.KERI.AID.Checkpoint.Suspension (
    RecordedDatum (..),
    RecordedRotation (..),
    SuspensionClaim (..),
    recordedDatumFromData,
    recordedDatumToData,
 )
import Cardano.KERI.AID.Checkpoint.TopUp (markedLive)
import Cardano.KERI.AID.Release (ClaimTerms (..))
import Cardano.KERI.Deployment.AdvanceVectors (Vector (..))
import Cardano.KERI.Deployment.LedgerEvaluation (
    Purpose (..),
    accepts,
    negative,
    refusedAt,
 )
import Cardano.KERI.Deployment.Registry (RegistryScripts (..))
import Cardano.KERI.Deployment.Registry.Transaction.Checkpoint (
    CheckpointMove (..),
    advanceAttested,
    refuteEarlierAttested,
    settleAttested,
    suspendAttested,
    topUpCheckpoint,
 )
import Cardano.KERI.Deployment.Registry.Transaction.Types (Payer (..), RegistryDeployment (..))
import Cardano.KERI.Deployment.RegistryAdvanceEvaluationSpec (
    World (..),
    answers,
    chainOf,
    checkpointOutput,
    checkpointTerms,
    payeeAddress,
    rotationMove,
    world,
 )
import Cardano.KERI.Deployment.RegistryTransactionsSpec (built, txIn)
import Cardano.KERI.Deployment.Script (CheckpointTerms (..), ScriptArtifact (..))
import Cardano.Ledger.Address (serialiseAddr)
import Cardano.Ledger.Api.Tx (bodyTxL)
import Cardano.Ledger.Api.Tx.Body (outputsTxBodyL, treasuryDonationTxBodyL)
import Cardano.Ledger.Api.Tx.Out (coinTxOutL, datumTxOutL)
import Cardano.Ledger.Coin (Coin (..))
import Cardano.Ledger.Mary.Value (PolicyID (..))
import Cardano.Ledger.TxIn (TxIn)
import Cardano.Node.Client.Ledger (ConwayTx)
import Cardano.Node.Client.Provider (SlotNo (..))
import Data.ByteString (ByteString)
import Data.ByteString qualified as BS
import Data.Foldable (toList)
import Data.Map.Strict qualified as Map
import Data.Maybe (fromMaybe)
import Data.Sequence.Strict qualified as StrictSeq
import Lens.Micro ((%~), (&), (.~), (^.))
import PlutusCore.Data qualified as PLC
import Singular.Registry.TxBuilder.Internal (mkInlineDatum)
import Singular.State.Assemble (inlineDatumOf)
import Test.Hspec (Spec, describe, it, shouldBe)

-- | The instant a slot stands for, in POSIX milliseconds: slot 1,000 is the second 1,700,000,000.
slotMs :: Integer -> Integer
slotMs slot = (1_700_000_000 + slot - 1_000) * 1_000

claimTerms' :: ClaimTerms
claimTerms' = termsClaim checkpointTerms

-- | The first and the last slot of a claim's transaction: its opening time is the last slot's instant.
claimSlots :: (SlotNo, SlotNo)
claimSlots = (SlotNo 1_000, SlotNo 1_100)

openedAt :: Integer
openedAt = slotMs 1_100

-- | The slot the claim's window has passed from.
settleSlot :: SlotNo
settleSlot = SlotNo (fromInteger (1_100 + claimWindowMilliseconds claimTerms' `div` 1_000))

live :: PLC.Data -> CheckpointDatumV2
live datum = case recordedDatumFromData datum of
    Just (OrdinaryDatum facts) -> facts
    other -> error ("the vector's datum is not an ordinary live checkpoint: " <> show other)

-- | The unfrozen checkpoint's facts with the top-up mark set.
markedOld :: World -> CheckpointDatumV2
markedOld w = fromMaybe (error "the vector's checkpoint cannot be marked") (markedLive (live (vectorOld (worldVector w))))

eventOf :: World -> ByteString
eventOf w = case vectorEvidence (worldVector w) of
    PLC.Constr 0 (PLC.B event : _) -> event
    _ -> error "the evidence carries no event"

-- | The claim of the vector's rotation, by the payer.
claimOf :: World -> SuspensionClaim
claimOf w =
    SuspensionClaim
        { scSuspender = serialiseAddr (payerAddress (worldPayer w))
        , scSn = lvSn (live (vectorNew (worldVector w)))
        , scDigest = blake2b_256 (eventOf w)
        , scOpenedAt = openedAt
        , scStake = claimStake claimTerms'
        }

claimed :: World -> SuspensionClaim -> PLC.Data
claimed w claim = recordedDatumToData (ClaimedDatum (live (vectorOld (worldVector w))) claim)

suspended :: World -> PLC.Data
suspended w =
    recordedDatumToData (SuspendedDatum (live (vectorOld (worldVector w))) (RecordedRotation (scSn claim) (scDigest claim)))
  where
    claim = claimOf w

-- | The unfrozen ordinary checkpoint a claim is made on.
suspendMove :: World -> CheckpointMove
suspendMove w =
    (rotationMove w)
        { moveSpent = checkpointOutput w (txIn 0xb1) False 3_000_000 (vectorOld (worldVector w))
        , moveSuccessor = claimed w (claimOf w)
        }

-- | The claimed checkpoint: the pool and the stake above the floor.
claimedMove :: World -> TxIn -> SuspensionClaim -> CheckpointMove
claimedMove w ref claim =
    (rotationMove w)
        { moveSpent = checkpointOutput w ref False (3_000_000 + claimStake claimTerms') (claimed w claim)
        }

-- | The suspended checkpoint: no bond, no stake.
suspendedMove :: World -> TxIn -> CheckpointMove
suspendedMove w ref =
    (rotationMove w)
        { moveSpent = checkpointOutput w ref True 3_000_000 (suspended w)
        }

spec :: Spec
spec = describe "the suspension moves of the checkpoint, evaluated by the ledger" $ do
    it "accepts the claim the builder writes, holding the stake in the claimed successor and minting the claim and the fact attestation" $ do
        w <- world
        let move = suspendMove w
        tx <- buildSuspend w move
        accepts (answers w move tx) `shouldBe` True
        outputLovelace tx 0 `shouldBe` Just (coinOfOutput (snd (moveSpent move)) + claimStake claimTerms')
    it "refuses a claim whose digest is not the digest of the claimed event, at the claim policy" $ do
        w <- world
        let move = (suspendMove w){moveSuccessor = claimed w (claimOf w){scDigest = BS.replicate 32 0x5a}}
        tx <- buildSuspend w move
        refusedAt tx (answers w move tx) (Minting (claimPolicyOf w)) `shouldBe` True
    it "refuses a claim that records another stake than the release's, at the checkpoint's spend" $ do
        w <- world
        let move = (suspendMove w){moveSuccessor = claimed w (claimOf w){scStake = claimStake claimTerms' + 1}}
        tx <- buildSuspend w move
        refusedAt tx (answers w move tx) (SpendingOf (fst (moveSpent move))) `shouldBe` True
    it "accepts the settlement once the window has passed, paying the claimant the bond and the stake, and refuses it before" $ do
        w <- world
        let move = (claimedMove w (txIn 0xb2) (claimOf w)){moveSuccessor = suspended w}
        tx <- buildSettle w move settleSlot
        accepts (answers w move tx) `shouldBe` True
        outputLovelace tx 1 `shouldBe` Just (termsFreezeBond checkpointTerms + claimStake claimTerms')
        early <- buildSettle w move (SlotNo (let SlotNo s = settleSlot in s - 1))
        refusedAt early (answers w move early) (SpendingOf (fst (moveSpent move))) `shouldBe` True
    it "accepts the refutation of a claim by its own rotation, donating the treasury amount and paying the refuter the rest with the premium" $ do
        w <- world
        let move = (claimedMove w (txIn 0xb3) (claimOf w)){movePayee = payeeAddress}
        tx <- buildAdvanceOn w move Keep
        accepts (answers w move tx) `shouldBe` True
        (tx ^. bodyTxL . treasuryDonationTxBodyL) `shouldBe` Coin (claimRefutedTreasuryAmount claimTerms')
        outputLovelace tx 1
            `shouldBe` Just (termsPremium checkpointTerms + claimStake claimTerms' - claimRefutedTreasuryAmount claimTerms')
    it "accepts the refutation of a claim by a strictly earlier rotation, and refuses an advance past the claimed sequence number" $ do
        w <- world
        let later = (claimOf w){scSn = scSn (claimOf w) + 3}
            move = claimedMove w (txIn 0xb4) later
        tx <- buildRefuteEarlier w move
        accepts (answers w move tx) `shouldBe` True
        let level = claimedMove w (txIn 0xb5) (claimOf w)
        wrong <- buildRefuteEarlier w level
        refusedAt wrong (answers w level wrong) (SpendingOf (fst (moveSpent level))) `shouldBe` True
    it "accepts the lift of a suspension by the rotation it was settled on, the payer posting the bond again, and refuses a lift that deposits" $ do
        w <- world
        let move = suspendedMove w (txIn 0xb6)
        tx <- buildAdvanceOn w move Keep
        accepts (answers w move tx) `shouldBe` True
        outputLovelace tx 0
            `shouldBe` Just (coinOfOutput (snd (moveSpent move)) + termsFreezeBond checkpointTerms - termsPremium checkpointTerms)
        deposit <- buildAdvanceOn w move (Deposit [])
        refusedAt deposit (answers w move deposit) (SpendingOf (fst (moveSpent move))) `shouldBe` True
    describe "the top-up of a checkpoint that records a claim or a settled rotation" $ do
        it "keeps the claim byte for byte, setting only the top-up mark" $ do
            w <- world
            let move = claimedMove w (txIn 0xb7) (claimOf w)
            tx <- buildTopUp w move
            accepts (answers w move tx) `shouldBe` True
            successorOf tx
                `shouldBe` Just (recordedDatumToData (ClaimedDatum (markedOld w) (claimOf w)))
        it "keeps the settled sequence number and digest byte for byte, setting only the top-up mark" $ do
            w <- world
            let move = suspendedMove w (txIn 0xb8)
                claim = claimOf w
            tx <- buildTopUp w move
            accepts (answers w move tx) `shouldBe` True
            successorOf tx
                `shouldBe` Just
                    ( recordedDatumToData
                        (SuspendedDatum (markedOld w) (RecordedRotation (scSn claim) (scDigest claim)))
                    )
        it "is refused at the spend when the successor changes the claim's digest alone" $ do
            w <- world
            let move = claimedMove w (txIn 0xb9) (claimOf w)
                tampered = recordedDatumToData (ClaimedDatum (markedOld w) (claimOf w){scDigest = BS.replicate 32 0x5a})
            tx <- buildTopUp w move
            negative
                (worldParameters w)
                (chainOf w move)
                tx
                (withFirstDatum tampered)
                successorOf
                [SpendingOf (fst (moveSpent move))]
                []
  where
    successorOf tx = case toList (tx ^. bodyTxL . outputsTxBodyL) of
        out : _ -> inlineDatumOf out
        [] -> Nothing
    withFirstDatum datum tx = tx & bodyTxL . outputsTxBodyL %~ StrictSeq.fromList . (\case o : rest -> (o & datumTxOutL .~ mkInlineDatum datum) : rest; [] -> []) . toList
    outputLovelace tx index = case drop index (toList (tx ^. bodyTxL . outputsTxBodyL)) of
        out : _ -> let Coin c = out ^. coinTxOutL in Just c
        [] -> Nothing
    claimPolicyOf = PolicyID . artifactScriptHash . scriptsClaim . deploymentScripts . worldDeployment
    coinOfOutput out = let Coin c = out ^. coinTxOutL in c

buildSuspend :: World -> CheckpointMove -> IO ConwayTx
buildSuspend w move =
    fst <$> built (suspendAttested (worldParameters w) (worldDeployment w) (worldReferences w) (worldPayer w) move (vectorNew (worldVector w)) claimSlots Map.empty)

buildSettle :: World -> CheckpointMove -> SlotNo -> IO ConwayTx
buildSettle w move from =
    fst <$> built (settleAttested (worldParameters w) (worldDeployment w) (worldReferences w) (worldPayer w) move from Nothing Map.empty)

buildAdvanceOn :: World -> CheckpointMove -> BondOption -> IO ConwayTx
buildAdvanceOn w move bond =
    fst <$> built (advanceAttested (worldParameters w) (worldDeployment w) (worldReferences w) (worldPayer w) move bond Map.empty)

buildRefuteEarlier :: World -> CheckpointMove -> IO ConwayTx
buildRefuteEarlier w move =
    fst <$> built (refuteEarlierAttested (worldParameters w) (worldDeployment w) (worldReferences w) (worldPayer w) move Keep Map.empty)

buildTopUp :: World -> CheckpointMove -> IO ConwayTx
buildTopUp w move =
    fst <$> built (topUpCheckpoint (worldParameters w) (worldDeployment w) (worldReferences w) (worldPayer w) (moveSpent move) (termsPremium checkpointTerms) Map.empty)
