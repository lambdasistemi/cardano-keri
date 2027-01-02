{-# LANGUAGE DataKinds #-}
{-# LANGUAGE OverloadedStrings #-}
{-# OPTIONS_GHC -Wno-incomplete-record-updates #-}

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
module Cardano.KERI.Deployment.RegistrySuspensionEvaluationSpec (
    spec,
    claimTerms',
    claimOf,
    claimed,
    suspended,
    settleSlot,
    claimSlots,
    buildSuspend,
    buildSettle,
    buildAdvanceOn,
    buildRefuteEarlier,
    buildTopUp,
) where

import Cardano.KERI.AID.Checkpoint.Advance (AdvanceEvidence (..))
import Cardano.KERI.AID.Checkpoint.Datum (CheckpointDatum (..), CheckpointDatumV2 (..), blake2b_256, datumKeyState)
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
import Cardano.KERI.Deployment.KEL (RotationExport (..))
import Cardano.KERI.Deployment.KelFixtures (stream)
import Cardano.KERI.Deployment.LedgerEvaluation (
    Purpose (..),
    accepts,
    negative,
    refusedAt,
 )
import Cardano.KERI.Deployment.Registry (RegistryScripts (..), RegistryTerms (..))
import Cardano.KERI.Deployment.Registry.Advance (planAdvanceFor)
import Cardano.KERI.Deployment.Registry.Chain (deriveRecordedDeployment, txInOfReference)
import Cardano.KERI.Deployment.Registry.ClaimRule (RefutationBy (..), refutationUnder)
import Cardano.KERI.Deployment.Registry.Deploy (Deployed (..))
import Cardano.KERI.Deployment.Registry.Files (ReferenceRecord (..))
import Cardano.KERI.Deployment.Registry.Lift (LiftRefusal (..), planLift)
import Cardano.KERI.Deployment.Registry.Transaction.Checkpoint (
    AttestedReferences (..),
    CheckpointMove (..),
    advanceAttested,
    advanceAttestedUntil,
    refuteEarlierAttested,
    refuteEarlierAttestedUntil,
    settleAttested,
    suspendAttested,
    topUpCheckpoint,
 )
import Cardano.KERI.Deployment.Registry.Transaction.Types (Payer (..), RegistryDeployment (..), RegistryTransactionError (..))
import Cardano.KERI.Deployment.RegistryAdvanceEvaluationSpec (
    World (..),
    answers,
    atField,
    chainOf,
    changePolicy,
    checkpointOutput,
    checkpointTerms,
    factPolicy,
    flipFirstByte,
    payeeAddress,
    releasedWorld,
    rotationMove,
    withNextKeys,
    world,
 )
import Cardano.KERI.Deployment.RegistryAdvanceSpec (aid, attestedWorld, judgedMove, liveOfStream, outputWith, rotates, spentRef, writtenBy)
import Cardano.KERI.Deployment.RegistryAdvanceSpec qualified as Advance
import Cardano.KERI.Deployment.RegistryBookingChain qualified as Chain
import Cardano.KERI.Deployment.RegistryDeploySpec (Chain (..), walletAddress)
import Cardano.KERI.Deployment.RegistryLiftSpec (lower, settled, suspendedOn)
import Cardano.KERI.Deployment.RegistryTransactionsSpec (built, txIn)
import Cardano.KERI.Deployment.Script (CheckpointTerms (..), RefutationRule (..), ScriptArtifact (..))
import Cardano.Ledger.Address (serialiseAddr)
import Cardano.Ledger.Allegra.Scripts (ValidityInterval (..))
import Cardano.Ledger.Alonzo.TxWits (Redeemers (..))
import Cardano.Ledger.Api.Scripts.Data (Data (..))
import Cardano.Ledger.Api.Tx (bodyTxL, witsTxL)
import Cardano.Ledger.Api.Tx.Body (outputsTxBodyL, referenceInputsTxBodyL, treasuryDonationTxBodyL, vldtTxBodyL)
import Cardano.Ledger.Api.Tx.Out (coinTxOutL, datumTxOutL)
import Cardano.Ledger.Api.Tx.Wits (rdmrsTxWitsL)
import Cardano.Ledger.Coin (Coin (..))
import Cardano.Ledger.Mary.Value (PolicyID (..))
import Cardano.Ledger.TxIn (TxIn)
import Cardano.Node.Client.Ledger (ConwayTx)
import Cardano.Node.Client.Provider (SlotNo (..))
import Control.Monad (forM_, void)
import Data.ByteString (ByteString)
import Data.ByteString qualified as BS
import Data.Foldable (toList)
import Data.IORef (readIORef)
import Data.List (isInfixOf)
import Data.Map.Strict qualified as Map
import Data.Maybe (fromMaybe, listToMaybe)
import Data.Maybe.Strict (StrictMaybe (..))
import Data.Sequence.Strict qualified as StrictSeq
import Data.Set qualified as Set
import Lens.Micro ((%~), (&), (.~), (^.))
import PlutusCore.Data qualified as PLC
import Singular.Registry.TxBuilder.Internal (mkInlineDatum)
import Singular.State.Assemble (inlineDatumOf)
import Test.Hspec (Spec, describe, it, shouldBe, shouldSatisfy)

strictMaybe :: StrictMaybe a -> Maybe a
strictMaybe = \case
    SJust a -> Just a
    SNothing -> Nothing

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
    Just (NoRecordDatum facts) -> facts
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
claimed w claim = recordedDatumToData (CheckpointClaimedDatum (live (vectorOld (worldVector w))) claim)

suspended :: World -> PLC.Data
suspended w =
    recordedDatumToData (CheckpointSuspendedDatum (live (vectorOld (worldVector w))) (RecordedRotation (scSn claim) (scDigest claim)))
  where
    claim = claimOf w

-- | The unfrozen checkpoint with nothing recorded a claim is made on.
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
    it "accepts the ordinary advance as the refutation of a claim numbered above, at and below the rotation" $ do
        w <- world
        forM_ [3, 0, -1] $ \above -> do
            let claim = (claimOf w){scSn = scSn (claimOf w) + above}
                move = (claimedMove w (txIn 0xb4) claim){movePayee = payeeAddress}
            tx <- buildAdvanceOn w move Keep
            (above, accepts (answers w move tx)) `shouldBe` (above, True)
    it "accepts under release 0.15.0 the refutation of a claim by a strictly earlier rotation, and refuses it at the claimed sequence number" $ do
        w <- releasedWorld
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
    describe "the order of the history the builders write" $ do
        it "places the same valid refutation before or at the opening of the claim, and only the order of the replay refuses the earlier one" $ do
            w <- world
            let opened = 2 :: Integer
                claim = (claimOf w){scOpenedAt = slotMs opened}
                opening = (suspendMove w){moveSuccessor = claimed w claim}
                refutation = (claimedMove w (txIn 0xba) claim){movePayee = payeeAddress}
            -- the common prefix: the registration at slot 0 and the claim, opened at slot 2
            claimTx <- buildSuspendAt w opening (SlotNo 1, SlotNo (fromInteger opened))
            accepts (answers w opening claimTx) `shouldBe` True
            slotOf claimTx `shouldBe` Just opened
            -- the same refutation, planned to end at slot 1 and at slot 2: each is accepted by the ledger's evaluation alone
            before <- buildAdvanceUntil w refutation (SlotNo 1)
            at <- buildAdvanceUntil w refutation (SlotNo (fromInteger opened))
            accepts (answers w refutation before) `shouldBe` True
            accepts (answers w refutation at) `shouldBe` True
            slotOf before `shouldBe` Just 1
            slotOf at `shouldBe` Just opened
            -- the replay refuses the history in which the refutation precedes the claim, and takes the one in which it is level with it
            inOrder (0 : map slotOrZero [claimTx, before]) `shouldBe` False
            inOrder (0 : map slotOrZero [claimTx, at]) `shouldBe` True
    describe "the opening of a claim the builder refuses or the policies refuse" $ do
        let attempt w move = case suspendAttested (worldParameters w) (worldDeployment w) (worldReferences w) (worldPayer w) move (vectorNew (worldVector w)) claimSlots Map.empty of
                Left refusal -> pure (Left (show refusal))
                Right (tx, _) -> pure (Right (tx, answers w move tx))
            refusedBy w move purpose =
                attempt w move >>= \case
                    Right (tx, verdict) -> pure (refusedAt tx verdict purpose)
                    Left _ -> pure False
            facts w = vectorOld (worldVector w)
        it "accepts the opening the control builds, so that each refusal below is of the one fault it names" $ do
            w <- world
            attempt w (suspendMove w) >>= \case
                Right (_, verdict) -> accepts verdict `shouldBe` True
                Left refusal -> fail refusal
        it "refuses a claim of a rotation that carries no signatures, at the fact policy" $ do
            w <- world
            let move = (suspendMove w){movePayload = atField 3 (const (PLC.List [])) (vectorEvidence (worldVector w))}
            refusedBy w move (Minting (factPolicy w)) >>= (`shouldBe` True)
        it "refuses a claim of a rotation whose keys the checkpoint did not commit to, at the fact policy" $ do
            w <- world
            let uncommitted = withNextKeys (map flipFirstByte) (facts w)
                spent = checkpointOutput w (txIn 0xbb) False 3_000_000 uncommitted
                move = (suspendMove w){moveSpent = spent, moveSuccessor = recordedDatumToData (CheckpointClaimedDatum (live uncommitted) (claimOf w))}
            refusedBy w move (Minting (factPolicy w)) >>= (`shouldBe` True)
        it "refuses a claim of the event the checkpoint already sits at, the event and its record unchanged, at the claim policy" $ do
            w <- world
            -- the tip is at the claimed event's own sequence number, still committing to its keys: the claimed number equals the
            -- request's and the record's digest is the event's, so only the strict comparison with the tip's number refuses
            let claim = claimOf w
                atTip = (live (facts w)){lvSn = scSn claim}
                spent = checkpointOutput w (txIn 0xbf) False 3_000_000 (recordedDatumToData (NoRecordDatum atTip))
                move = (suspendMove w){moveSpent = spent, moveSuccessor = recordedDatumToData (CheckpointClaimedDatum atTip claim)}
            lvSn atTip `shouldBe` scSn claim
            lvSn (live (facts w)) `shouldSatisfy` (< scSn claim)
            refusedBy w move (Minting (claimPolicyOf w)) >>= (`shouldBe` True)
        it "refuses a claim on a frozen checkpoint, at the checkpoint's spend" $ do
            w <- world
            let spent = checkpointOutput w (txIn 0xbc) True 3_000_000 (vectorFrozen (worldVector w))
                move = (suspendMove w){moveSpent = spent, moveSuccessor = recordedDatumToData (CheckpointClaimedDatum (live (vectorFrozen (worldVector w))) (claimOf w))}
            refusedBy w move (SpendingOf (fst spent)) >>= (`shouldBe` True)
        it "refuses a second claim on a checkpoint that already records one, and a claim on a suspended one, at the checkpoint's spend" $ do
            w <- world
            forM_ [claimedMove w (txIn 0xbd) (claimOf w), suspendedMove w (txIn 0xbe)] $ \spentMove -> do
                let move = spentMove{moveSuccessor = claimed w (claimOf w)}
                outcome <- attempt w move
                case outcome of
                    Left refusal -> fail ("the builder refused, not the spend: " <> refusal)
                    Right (tx, verdict) -> refusedAt tx verdict (SpendingOf (fst (moveSpent move))) `shouldBe` True
    describe "the earlier refutation on a protected registry of release 0.15.0" $ do
        it "does not build without the registry's configuration, and carries the outgoing receipts it is given verbatim beside it" $ do
            joint <- Chain.newJointWorldOver "KERI_RELEASED_BLUEPRINT" 1 1_000
            let deployed = Chain.worldDeployed joint
            deployment <- either (fail . show) pure (deriveRecordedDeployment (Chain.worldBlueprint joint) (deployedIdentity deployed) (deployedRecord deployed))
            ledger <- readIORef (Chain.worldChain joint)
            let configurationRef = txInOfReference (recordConfiguration (deployedRecord deployed))
            configuration <- maybe (fail "the deployed registry holds no configuration record") (pure . (,) configurationRef) (Map.lookup configurationRef (chainOutputs ledger))
            base <- releasedWorld
            let w = base{worldDeployment = deployment}
                claim = (claimOf w){scSn = scSn (claimOf w) + 3}
                move receipts = (claimedMove w (txIn 0xbf) claim){moveOutgoingReceipts = receipts}
                withConfiguration = (worldReferences w){attestedConfiguration = Just configuration}
                build references receipts = refuteEarlierAttested (worldParameters w) deployment references (worldPayer w) (move receipts) Keep Map.empty
                sig = BS.replicate 64
                -- the receipts of the earlier rotation at the first and the last position of the roster, and one beyond it
                receiptSets = [[], [(0, sig 1)], [(4, sig 2)], [(0, sig 1), (1, sig 3), (2, sig 4), (3, sig 5), (4, sig 2)], [(7, sig 6)]]
                carried tx =
                    [ receipts
                    | (Data (PLC.Constr 0 [PLC.List [PLC.Constr 0 [PLC.Constr 0 [_, PLC.I 0], PLC.List receipts]]]), _) <- Map.elems (let Redeemers m = tx ^. witsTxL . rdmrsTxWitsL in m)
                    ]
            case build (worldReferences w) [] of
                Left (CheckpointMoveRefused why) -> why `shouldSatisfy` isInfixOf "authenticated configuration"
                other -> fail ("the protected refutation built without its configuration: " <> either show (const "built") other)
            forM_ receiptSets $ \receipts -> do
                (tx, _) <- built (build withConfiguration receipts)
                carried tx `shouldBe` [[PLC.List [PLC.I (toInteger i), PLC.B s] | (i, s) <- receipts]]
                Set.member (fst configuration) (tx ^. bodyTxL . referenceInputsTxBodyL) `shouldBe` True
    describe "the earlier refutation, in the sequence numbers around the claim and the tip" $ do
        it "refuses a successor that is not strictly below the claimed sequence number (at the spend) or not strictly above the checkpoint's (at the change policy)" $ do
            w <- releasedWorld
            let newSn = lvSn (live (vectorNew (worldVector w)))
                oldSn = lvSn (live (vectorOld (worldVector w)))
                refutedAt claimSn spentSn = do
                    let claim = (claimOf w){scSn = claimSn}
                        spent = checkpointOutput w (txIn 0xc1) False (3_000_000 + claimStake claimTerms') (recordedDatumToData (CheckpointClaimedDatum (live (vectorOld (worldVector w))){lvSn = spentSn} claim))
                        move = (claimedMove w (txIn 0xc1) claim){moveSpent = spent}
                    tx <- buildRefuteEarlier w move
                    let verdict = answers w move tx
                    pure
                        ( refusedAt tx verdict (SpendingOf (fst spent))
                        , refusedAt tx verdict (Minting (changePolicy w))
                        , accepts verdict
                        )
            -- the successor sits one below the claim and above the checkpoint: accepted
            refutedAt (newSn + 1) oldSn >>= (`shouldBe` (False, False, True))
            -- at the claimed number, and above it: the checkpoint's spend refuses
            refutedAt newSn oldSn >>= (`shouldBe` (True, False, False))
            refutedAt (newSn - 1) oldSn >>= (`shouldBe` (True, False, False))
            -- at the checkpoint's own number the successor moves nothing: the change policy refuses
            refutedAt (newSn + 1) newSn >>= (`shouldBe` (False, True, False))
    describe "the rule of each registry against the real scripts" $ do
        let asked rule registry expectedOf = do
                w <- registry
                let new = live (vectorNew (worldVector w))
                    sn = lvSn new
                    view = fromMaybe (error "the successor holds no key state") (datumKeyState (V2 new))
                    export = RotationExport "" view (AdvanceEvidence (eventOf w) [] [] [] []) [] []
                    other = BS.replicate 32 0x5a
                    claim = claimOf w
                    cases =
                        [ ("claimed", claim)
                        , ("lower than claimed", claim{scSn = sn + 3, scDigest = other})
                        , ("another of the claimed number", claim{scDigest = other})
                        , ("past the claimed one", claim{scSn = sn - 1})
                        ]
                forM_ (zip cases expectedOf) $ \((name, held), expected) -> do
                    let move = (claimedMove w (txIn 0xc4) held){movePayee = payeeAddress}
                        taken by build = do
                            tx <- build
                            pure [by | accepts (answers w move tx)]
                    ordinary <- taken ByAdvance (buildAdvanceOn w move Keep)
                    earlier <- taken ByALower (buildRefuteEarlier w move)
                    (name :: String, ordinary <> earlier) `shouldBe` (name, expected)
                    (name, either (const []) pure (refutationUnder rule held export)) `shouldBe` (name, expected)
        it "accepts under release 0.15.0, for each claim over the rotation, the one redeemer its rule names and no other" $
            asked ClaimedRotationOrEarlier releasedWorld [[ByAdvance], [ByALower], [], []]
        it "accepts, for each of those claims, the ordinary advance alone over the contracts of these sources" $
            asked AnyAcceptedRotation world [[ByAdvance], [ByAdvance], [ByAdvance], [ByAdvance]]
        it "writes the earlier refutation with a last slot, and the ledger of release 0.15.0 accepts it" $ do
            w <- releasedWorld
            let move = claimedMove w (txIn 0xc5) (claimOf w){scSn = scSn (claimOf w) + 3}
            (tx, _) <- built (refuteEarlierAttestedUntil (Just (SlotNo 1_050)) (worldParameters w) (worldDeployment w) (worldReferences w) (worldPayer w) move Keep Map.empty)
            fmap (\(SlotNo s) -> s) (strictMaybe (invalidHereafter (tx ^. bodyTxL . vldtTxBodyL))) `shouldBe` Just 1_050
            accepts (answers w move tx) `shouldBe` True
    describe "the lift planned from an export, against the real scripts" $ do
        let suspendedOutput chain = do
                facts <- liveOfStream (stream [Advance.base])
                pure (outputWith chain facts & datumTxOutL .~ mkInlineDatum (recordedDatumToData (suspendedOn facts)))
            plannedOver events out = planLift Nothing aid (stream events) (writtenBy [Advance.base]) walletAddress (spentRef, out)
            accepted = do
                chain <- attestedWorld
                out <- suspendedOutput chain
                (move, _) <- either (fail . show) pure (plannedOver [Advance.base, lower, settled] out)
                pure (chain, out, move)
            lovelaceOf out = let Coin c = out ^. coinTxOutL in c
            paidAt tx index = lovelaceOf <$> listToMaybe (drop index (toList (tx ^. bodyTxL . outputsTxBodyL)))
        it "is accepted, and puts the freeze bond back less the premium, which the payee gets" $ do
            (chain, out, move) <- accepted
            (tx, verdict, _, _) <- judgedMove chain move
            accepts verdict `shouldBe` True
            let deployed = Chain.worldDeployed chain
            deployment <- either (fail . show) pure (deriveRecordedDeployment (Chain.worldBlueprint chain) (deployedIdentity deployed) (deployedRecord deployed))
            let amounts = registryCheckpointTerms (deploymentTerms deployment)
            (paidAt tx 0, paidAt tx 1)
                `shouldBe` (Just (lovelaceOf out + termsFreezeBond amounts - termsPremium amounts), Just (termsPremium amounts))
        it "is not to be had with another confirmed rotation, one of a lower number or of the settled number: the plan refuses, and the scripts refuse its advance" $ do
            chain <- attestedWorld
            out <- suspendedOutput chain
            let rival = rotates Advance.base 2 [0x22, 0x23] [0x22, 0x23] [0x40 .. 0x44]
            forM_ [lower, rival] $ \other -> do
                void (plannedOver [Advance.base, other] out) `shouldBe` Left (SettledRotationAbsent 2)
                (move, _) <- either (fail . show) pure (planAdvanceFor Nothing (stream [Advance.base, other]) (writtenBy [Advance.base]) walletAddress (spentRef, out))
                (_, verdict, _, _) <- judgedMove chain move
                accepts verdict `shouldBe` False
        it "is refused with one field changed: the settled number, the settled digest, the successor's birth slot" $ do
            (chain, out, move) <- accepted
            facts <- liveOfStream (stream [Advance.base])
            let spentAs recorded = move{moveSpent = (spentRef, out & datumTxOutL .~ mkInlineDatum (recordedDatumToData recorded))}
                rotation = case suspendedOn facts of
                    CheckpointSuspendedDatum _ held -> held
                    other -> error ("not a suspended form: " <> show other)
                born = case recordedDatumFromData (moveSuccessor move) of
                    Just (NoRecordDatum new@CheckpointLive{}) -> move{moveSuccessor = recordedDatumToData (NoRecordDatum new{lvBornAt = lvBornAt new + 1})}
                    other -> error ("the successor is no live datum: " <> show other)
                refused changed purpose = do
                    (tx, verdict, _, changes) <- judgedMove chain changed
                    refusedAt tx verdict (purpose changes) `shouldBe` True
                atSpend = const (SpendingOf spentRef)
            refused (spentAs (CheckpointSuspendedDatum facts rotation{rrSn = 3})) atSpend
            refused (spentAs (CheckpointSuspendedDatum facts rotation{rrDigest = BS.replicate 32 0x5a})) Minting
            refused born atSpend
    describe "the top-up of a checkpoint that records a claim or a settled rotation" $ do
        it "keeps the claim byte for byte, setting only the top-up mark" $ do
            w <- world
            let move = claimedMove w (txIn 0xb7) (claimOf w)
            tx <- buildTopUp w move
            accepts (answers w move tx) `shouldBe` True
            successorOf tx
                `shouldBe` Just (recordedDatumToData (CheckpointClaimedDatum (markedOld w) (claimOf w)))
        it "keeps the settled sequence number and digest byte for byte, setting only the top-up mark" $ do
            w <- world
            let move = suspendedMove w (txIn 0xb8)
                claim = claimOf w
            tx <- buildTopUp w move
            accepts (answers w move tx) `shouldBe` True
            successorOf tx
                `shouldBe` Just
                    ( recordedDatumToData
                        (CheckpointSuspendedDatum (markedOld w) (RecordedRotation (scSn claim) (scDigest claim)))
                    )
        it "is refused at the spend when the successor changes the claim's digest alone" $ do
            w <- world
            let move = claimedMove w (txIn 0xb9) (claimOf w)
                tampered = recordedDatumToData (CheckpointClaimedDatum (markedOld w) (claimOf w){scDigest = BS.replicate 32 0x5a})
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
    -- the slot a transaction ends at: the slot its place in a history is read from
    slotOf tx = case invalidHereafter (tx ^. bodyTxL . vldtTxBodyL) of
        SJust (SlotNo slot) -> Just (toInteger slot)
        SNothing -> Nothing
    slotOrZero = fromMaybe 0 . slotOf
    -- the replay of a history is in the order of its slots: a step does not come before the one it follows
    inOrder slots = and (zipWith (<=) slots (drop 1 slots))
    coinOfOutput out = let Coin c = out ^. coinTxOutL in c

buildSuspend :: World -> CheckpointMove -> IO ConwayTx
buildSuspend w move =
    fst <$> built (suspendAttested (worldParameters w) (worldDeployment w) (worldReferences w) (worldPayer w) move (vectorNew (worldVector w)) claimSlots Map.empty)

buildSuspendAt :: World -> CheckpointMove -> (SlotNo, SlotNo) -> IO ConwayTx
buildSuspendAt w move slots =
    fst <$> built (suspendAttested (worldParameters w) (worldDeployment w) (worldReferences w) (worldPayer w) move (vectorNew (worldVector w)) slots Map.empty)

buildAdvanceUntil :: World -> CheckpointMove -> SlotNo -> IO ConwayTx
buildAdvanceUntil w move end =
    fst <$> built (advanceAttestedUntil (Just end) (worldParameters w) (worldDeployment w) (worldReferences w) (worldPayer w) move Keep Map.empty)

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
