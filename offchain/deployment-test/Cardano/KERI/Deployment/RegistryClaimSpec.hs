{-# LANGUAGE NumericUnderscores #-}
{-# LANGUAGE OverloadedStrings #-}

{- |
Module      : Cardano.KERI.Deployment.RegistryClaimSpec
Description : a claim records a rotation that lacks receipts, locks the stake and carries no more than asked

The plan of a claim, and its run over a deployed registry on a chain that keeps its unspent outputs. The bodies the
run submits are judged by the ledger with the real scripts.
-}
module Cardano.KERI.Deployment.RegistryClaimSpec (spec, claimable, claimableRotation, claimOpened, evaluatorMs, evaluatorTime, recording, editOutputs, answersOf) where

import Cardano.Crypto.Hash (hashFromBytes)
import Cardano.KERI.AID.Checkpoint.Advance (AdvanceEvidence (..))
import Cardano.KERI.AID.Checkpoint.Datum (CheckpointDatum (..), CheckpointDatumV2 (..), KeyStateView (..), blake2b_256, checkpointDatumToData, convictedOf, rotatedLive)
import Cardano.KERI.AID.Checkpoint.Suspension (RecordedDatum (..), SuspensionClaim (..), recordedDatumFromData, recordedDatumToData)
import Cardano.KERI.AID.Checkpoint.Wire (asPlcData)
import Cardano.KERI.AID.Release (ClaimTerms (..), releaseClaimTerms)
import Cardano.KERI.AID.SuspensionDatumVectors (SuspensionRow (..), suspensionRows)
import Cardano.KERI.Deployment.KEL (ReceiptsFound (..), RotationExport (..), RotationRefusal (..), StreamEvent (..), renderRotationRefusal, streamEvents)
import Cardano.KERI.Deployment.KelFixtures (Interaction (..), Made (..), Rotation (..), Rule (..), interaction, rotation, rotationAnchoring, stream)
import Cardano.KERI.Deployment.LedgerEvaluation (Purpose (..), accepts, purposeOf, refusedAt)
import Cardano.KERI.Deployment.LedgerEvaluation qualified as Evaluation
import Cardano.KERI.Deployment.Registry (RegistryScripts (..), RegistryTerms (..))
import Cardano.KERI.Deployment.Registry.Advance (WriterMissing)
import Cardano.KERI.Deployment.Registry.Chain (BodyWindow (..), RegistryRuntime (..), TimeReached (..), deriveRecordedDeployment, renderTxIn)
import Cardano.KERI.Deployment.Registry.Claim
import Cardano.KERI.Deployment.Registry.Command.Common (renderAddress, renderInstantUtc)
import Cardano.KERI.Deployment.Registry.Deploy (Deployed (..))
import Cardano.KERI.Deployment.Registry.Transaction.Checkpoint (CheckpointMove (..))
import Cardano.KERI.Deployment.Registry.Transaction.Types (RegistryDeployment (..))
import Cardano.KERI.Deployment.Registry.Window (windowWithinIn)
import Cardano.KERI.Deployment.RegistryAdvanceSpec (aid, attestedPolicyIds, base, liveOfStream, outputWith, rotationOver, spentRef, writtenBy)
import Cardano.KERI.Deployment.RegistryBookingChain
import Cardano.KERI.Deployment.RegistryDeploySpec (Chain (..), noFaults, testTerms, walletAddress)
import Cardano.KERI.Deployment.RegistryLiftSpec (funded, holding, plant, suspendedOn, termsOf)
import Cardano.KERI.Deployment.RegistryRebuildSpec (closedWindow)
import Cardano.KERI.Deployment.RegistryValidityEndSpec (atTip, devnet500, longNetwork, timeOf)
import Cardano.KERI.Deployment.Script (CheckpointTerms (..), RefutationRule (..), artifactScriptHash, loadBlueprint)
import Cardano.KERI.Deployment.TransactionRuntime (TransactionRuntime (..), transactionId)
import Cardano.Ledger.Address (Addr (..), decodeAddr, serialiseAddr)
import Cardano.Ledger.Allegra.Scripts (ValidityInterval (..))
import Cardano.Ledger.Alonzo.TxWits (Redeemers (..))
import Cardano.Ledger.Api.Scripts.Data (getPlutusData)
import Cardano.Ledger.Api.Tx (bodyTxL, witsTxL)
import Cardano.Ledger.Api.Tx.Body (outputsTxBodyL, vldtTxBodyL)
import Cardano.Ledger.Api.Tx.Out (TxOut, coinTxOutL, datumTxOutL)
import Cardano.Ledger.Api.Tx.Wits (rdmrsTxWitsL)
import Cardano.Ledger.BaseTypes (Network (..), StrictMaybe (..), TxIx (..))
import Cardano.Ledger.Coin (Coin (..))
import Cardano.Ledger.Conway (ConwayEra)
import Cardano.Ledger.Credential (Credential (..), StakeReference (..))
import Cardano.Ledger.Hashes (ScriptHash (..))
import Cardano.Ledger.Mary.Value (PolicyID (..))
import Cardano.Ledger.TxIn (TxIn (..))
import Cardano.Node.Client.Ledger (ConwayTx)
import Cardano.Node.Client.Provider (SlotNo (..))
import Cardano.Node.Client.Submitter (SubmitResult (..))
import Codec.Serialise (deserialiseOrFail)
import Control.Exception (throwIO)
import Control.Monad (forM_, unless)
import Data.ByteArray.Encoding (Base (Base16), convertFromBase)
import Data.ByteString (ByteString)
import Data.ByteString qualified as BS
import Data.ByteString.Char8 qualified as B8
import Data.ByteString.Lazy qualified as BSL
import Data.Foldable (toList)
import Data.IORef (atomicModifyIORef', modifyIORef', newIORef, readIORef, writeIORef)
import Data.Map.Strict qualified as Map
import Data.Maybe (listToMaybe)
import Data.Sequence.Strict qualified as StrictSeq
import Data.Text qualified as T
import Data.Word (Word8)
import Lens.Micro ((%~), (&), (.~), (^.))
import Paths_cardano_keri (getDataFileName)
import PlutusCore.Data qualified as PLC
import Singular.Registry.TxBuilder.Internal (mkInlineDatum)
import Singular.State.Assemble (inlineDatumOf)
import System.Environment (getEnv)
import Test.Hspec

-- ---------------------------------------------------------------------------
-- The exports
-- ---------------------------------------------------------------------------

{- | The first rotation of 'base' that a claim names: three of its committed keys sign it, where two meet both
thresholds, and the witnesses given receipt it.
-}
claimable :: [Word8] -> Made
claimable = rotation . claimableRotation

-- | What 'claimable' writes, before it is signed.
claimableRotation :: [Word8] -> Rotation
claimableRotation receipted =
    (rotationOver base 1 [0x20, 0x21, 0x22] [0x20, 0x21, 0x22] [0x30 .. 0x34])
        { rotThreshold = Count 2
        , rotWitnesses = receipted
        }

unreceipted :: Made
unreceipted = claimable []

claimExportOf :: [Word8] -> ByteString
claimExportOf receipted = stream [base, claimable receipted]

-- ---------------------------------------------------------------------------
-- Time and the chain
-- ---------------------------------------------------------------------------

-- | A slot's time as the ledger's evaluation of these tests reads it, in POSIX milliseconds.
evaluatorMs :: Integer -> Integer
evaluatorMs slot = (1_700_000_000 - 1_000 + slot) * 1_000

-- | The two reads of time of the world's tip as the ledger's evaluation reads slots, of a second each.
evaluatorTime :: World -> RegistryRuntime -> RegistryRuntime
evaluatorTime world rt =
    rt
        { rtWindowWithin = \width -> do
            tip <- readIORef (worldTip world)
            let end = tip + min 3_600_000 width `div` 1_000
            pure (Just (BodyWindow (slotOf tip) (slotOf end) (evaluatorMs end)))
        , rtReached = \time -> do
            tip <- readIORef (worldTip world)
            let first = (time + 999) `div` 1_000 - 1_700_000_000 + 1_000
            pure (if time > evaluatorMs tip then NotReached (evaluatorMs tip) else ReachedFrom (slotOf first))
        }
  where
    slotOf = SlotNo . fromInteger

-- | The runtime, keeping each transaction it submits with the outputs the chain held at that moment.
recording :: World -> RegistryRuntime -> IO (RegistryRuntime, IO [(ConwayTx, Map.Map TxIn (TxOut ConwayEra))])
recording world runtime = do
    seen <- newIORef []
    let transactions = rtTransactions runtime
        kept =
            transactions
                { trSubmit = \tx -> do
                    chain <- readIORef (worldChain world)
                    modifyIORef' seen (<> [(tx, chainOutputs chain)])
                    trSubmit transactions tx
                }
    pure (settlingThrough runtime{rtTransactions = kept}, readIORef seen)

-- | The ledger's answers for a transaction, over the outputs given.
answersOf :: Map.Map TxIn (TxOut ConwayEra) -> ConwayTx -> IO Evaluation.Answers
answersOf utxo tx = (\params -> Evaluation.evaluated params utxo tx) <$> Evaluation.parameters

-- | A transaction with its outputs edited.
editOutputs :: ([TxOut ConwayEra] -> [TxOut ConwayEra]) -> ConwayTx -> ConwayTx
editOutputs edit tx = tx & bodyTxL . outputsTxBodyL %~ (StrictSeq.fromList . edit . toList)

-- | The transaction's first slot and its exclusive upper slot.
boundsOf :: ConwayTx -> (Maybe Integer, Maybe Integer)
boundsOf tx = (slot (invalidBefore interval), slot (invalidHereafter interval))
  where
    interval = tx ^. bodyTxL . vldtTxBodyL
    slot = \case
        SJust (SlotNo n) -> Just (toInteger n)
        SNothing -> Nothing

-- ---------------------------------------------------------------------------
-- A claim
-- ---------------------------------------------------------------------------

requestOver :: World -> Either WriterMissing [ByteString] -> ByteString -> ClaimRequest
requestOver world writer export =
    ClaimRequest
        { claimBlueprint = worldBlueprint world
        , claimIdentity = deployedIdentity (worldDeployed world)
        , claimRecord = deployedRecord (worldDeployed world)
        , claimAid = aid
        , claimExport = export
        , claimWriter = \_ -> pure writer
        , claimPayer = walletAddress
        }

-- | The request of a claim of 'unreceipted'.
unreceiptedRequest :: World -> ClaimRequest
unreceiptedRequest world = requestOver world (Right (writtenBy [base])) (claimExportOf [])

-- | Plant the checkpoint of 'base', live and with nothing recorded.
plantLive :: World -> IO (TxOut ConwayEra)
plantLive world = do
    out <- holding world funded NoRecordDatum
    plant world out
    pure out

-- | A claim of 'unreceipted' on the planted checkpoint, run on the runtime given and answered yes.
claimOpened :: World -> RegistryRuntime -> IO Claimed
claimOpened world runtime = do
    _ <- plantLive world
    openClaim runtime (\_ -> pure True) (\_ -> pure ()) (unreceiptedRequest world) >>= either (fail . show) pure

planned :: World -> ByteString -> IO ClaimPlan
planned world export = do
    terms <- termsOf world
    out <- holding world funded NoRecordDatum
    either (fail . show) pure (planClaim terms AnyAcceptedRotation export (writtenBy [base]) walletAddress (spentRef, out))

-- | The claim the chain holds at the successor of a claim.
claimOnChain :: World -> Claimed -> IO (TxOut ConwayEra, CheckpointDatumV2, SuspensionClaim)
claimOnChain world claimed = do
    chain <- readIORef (worldChain world)
    out <- maybe (fail "the successor is not on the chain") pure (Map.lookup (claimedSuccessor claimed) (chainOutputs chain))
    case inlineDatumOf out >>= recordedDatumFromData of
        Just (CheckpointClaimedDatum live claim) -> pure (out, live, claim)
        other -> fail ("the successor records no claim: " <> show other)

-- | A world over a registry whose claims have a window of 40 seconds.
shortWindowWorld :: IO World
shortWindowWorld = do
    blueprint <- getEnv "KERI_ATTESTED_BLUEPRINT" >>= loadBlueprint >>= either fail pure
    let checkpoint = registryCheckpointTerms testTerms
    newWorldWith testTerms{registryCheckpointTerms = checkpoint{termsClaim = releaseClaimTerms{claimWindowMilliseconds = 40_000}}} blueprint 1_000

missing :: RotationRefusal -> ReceiptsFound
missing = ReceiptsMissing . T.pack . renderRotationRefusal

spec :: Spec
spec = describe "#734 a claim on a checkpoint whose rotation lacks receipts" $ do
    planSpec
    runSpec
    ledgerSpec

planSpec :: Spec
planSpec = describe "the plan" $ do
    it "carries the claimed rotation with the fewest signatures its two thresholds ask for, and no receipt" $
        forM_ [(attestedWorld', [], missing ReceiptQuorumUnsatisfied), (attestedWorld', [0x70], missing ReceiptQuorumUnsatisfied), (attestedWorld', [0x70, 0x71, 0x72], ReceiptsSuffice), (joint, [0x70, 0x71, 0x72], ReceiptsSuffice), (joint, [0x70, 0x71], missing (JointWitnessRefused "rotation 1 requires 3 distinct predecessor receipts; verified 2"))] $ \(deploy, receipted, found) -> do
            world <- deploy
            plan <- planned world (claimExportOf receipted)
            let carried = planRotation plan
            planReceipts plan `shouldBe` found
            length (rotationEventSignatures carried) `shouldBe` 2
            aeWitReceipts (rotationEvidence carried) `shouldBe` []
            rotationOutgoingReceipts carried `shouldBe` []
            cdNativeSn (rotationDatum carried) `shouldBe` 1
            aeEventBytes (rotationEvidence carried) `shouldBe` madeEvent (claimable receipted)
    it "writes the claimant, the rotation's number and digest, the end of the validity and the registry's stake beside the checkpoint's facts" $ do
        world <- attestedWorld'
        terms <- termsOf world
        live <- liveOfStream (stream [base])
        out <- holding world funded NoRecordDatum
        plan <- planned world (claimExportOf [])
        (move, rotated) <- either (fail . show) pure (claimMoveAt plan 1_234_567_000)
        fst (moveSpent move) `shouldBe` spentRef
        snd (moveSpent move) `shouldBe` out
        moveSuccessor move
            `shouldBe` recordedDatumToData
                ( CheckpointClaimedDatum
                    live
                    SuspensionClaim
                        { scSuspender = serialiseAddr walletAddress
                        , scSn = 1
                        , scDigest = blake2b_256 (madeEvent unreceipted)
                        , scOpenedAt = 1_234_567_000
                        , scStake = claimStake (termsClaim (registryCheckpointTerms terms))
                        }
                )
        moveOutgoingReceipts move `shouldBe` []
        advanced <- maybe (fail "the rotation cannot be applied") pure (rotatedLive live (rotationDatum (planRotation plan)))
        rotated `shouldBe` asPlcData (V2 advanced)
        case movePayload move of
            PLC.Constr 0 [PLC.B event, _, _, PLC.List signatures, PLC.List receipts] -> do
                event `shouldBe` madeEvent unreceipted
                (length signatures, length receipts) `shouldBe` (2, 0)
            other -> expectationFailure ("not the evidence of a rotation: " <> show other)
    it "writes the model's claimed row for that row's facts, claimant, number, time and stake" $ do
        row <- maybe (fail "no claimed row") pure (lookup "claimed" [(srId r, srDatum r) | r <- suspensionRows])
        bytes <- either fail pure (convertFromBase Base16 (B8.pack row) :: Either String ByteString)
        expected <- either (fail . show) pure (deserialiseOrFail (BSL.fromStrict bytes)) :: IO PLC.Data
        (live, claim) <- case recordedDatumFromData expected of
            Just (CheckpointClaimedDatum live claim) -> pure (live, claim)
            other -> fail ("the row is no claimed datum: " <> show other)
        claimant <- maybe (fail "the row's claimant is no address") pure (decodeAddr (scSuspender claim))
        world <- attestedWorld'
        real <- planned world (claimExportOf [])
        let rowRotation = (planRotation real){rotationDatum = (rotationDatum (planRotation real)){cdNativeSn = scSn claim}}
            plan =
                real
                    { planFacts = live
                    , planRotation = rowRotation
                    , planTerms = (planTerms real){claimStake = scStake claim}
                    , planClaimant = claimant
                    , planSpent = (spentRef, snd (planSpent real) & datumTxOutL .~ mkInlineDatum (recordedDatumToData (NoRecordDatum live)))
                    }
        (move, _) <- either (fail . show) pure (claimMoveAt plan (scOpenedAt claim))
        -- the row's digest is of no event: the plan's is the digest of the event it claims
        moveSuccessor move `shouldBe` recordedDatumToData (CheckpointClaimedDatum live claim{scDigest = blake2b_256 (madeEvent unreceipted)})
    it "names what stands in the way of a claim" $ do
        world <- attestedWorld'
        terms <- termsOf world
        live <- liveOfStream (stream [base])
        convicted <- maybe (fail "no convicted form") pure (convictedOf live)
        let window = claimWindowMilliseconds (termsClaim (registryCheckpointTerms terms))
            over claimant out = planClaim terms AnyAcceptedRotation (claimExportOf []) (writtenBy [base]) claimant (spentRef, out)
            refused claimant out = either Just (const Nothing) (over claimant out)
            opened = CheckpointClaimedDatum live SuspensionClaim{scSuspender = serialiseAddr walletAddress, scSn = 1, scDigest = BS.replicate 32 7, scOpenedAt = 5_000, scStake = 22_000_000}
        out <- holding world funded NoRecordDatum
        claimed <- holding world funded (const opened)
        suspended <- holding world funded suspendedOn
        frozenFacts <- case live of
            CheckpointLive{} -> pure live{lvFrozen = True}
            CheckpointConvicted{} -> fail "the facts are not live"
        frozen <- holding world funded (const (NoRecordDatum frozenFacts))
        refused walletAddress claimed `shouldBe` Just (AlreadyClaimed spentRef (5_000 + window))
        refused walletAddress suspended `shouldBe` Just (AlreadySuspended spentRef 2)
        refused walletAddress frozen `shouldBe` Just (FrozenCheckpoint spentRef)
        refused walletAddress (outputWith world live & datumTxOutL .~ mkInlineDatum (checkpointDatumToData (V2 convicted))) `shouldBe` Just (ClaimNotLive spentRef)
        payment <- case walletAddress of
            Addr _ credential _ -> pure credential
            _ -> fail "the wallet's address is not a payment address"
        script <- maybe (fail "no script hash") (pure . ScriptHash) (hashFromBytes (BS.replicate 28 0x22))
        forM_ [Addr Mainnet payment StakeRefNull, Addr Testnet (ScriptHashObj script) StakeRefNull] $ \claimant ->
            refused claimant out `shouldBe` Just (ClaimantNotPayable claimant)
    it "refuses an export an advance would refuse for more than its receipts, with that refusal" $ do
        world <- attestedWorld'
        terms <- termsOf world
        out <- holding world funded NoRecordDatum
        let refused events = either Just (const Nothing) (planClaim terms AnyAcceptedRotation (stream events) (writtenBy [base]) walletAddress (spentRef, out))
            uncommitted = rotation (rotationOver base 1 [0x20, 0x55] [0x20, 0x55] [0x30 .. 0x34]){rotWitnesses = []}
        refused [base] `shouldBe` Just (ClaimRotationRefused spentRef (NoLaterRotation 0))
        refused [base, uncommitted] `shouldBe` Just (ClaimRotationRefused spentRef PriorQuorumUnsatisfied)
    it "plans a claim over a history in which an interaction lies before the rotation" $ do
        world <- attestedWorld'
        let between = interaction Interaction{ixnAid = madeAid base, ixnSn = 1, ixnPrior = madeDigest base, ixnNext = madeNext base, ixnKeys = [0x10 .. 0x14], ixnSigners = [0x10, 0x11]}
            later = rotation (claimableRotation []){rotSn = 2, rotPrior = madeDigest between}
        plan <- planned world (stream [base, between, later])
        cdNativeSn (rotationDatum (planRotation plan)) `shouldBe` 2
    it "takes the kli export of a rotation whose witnesses never answered" $ do
        world <- attestedWorld'
        terms <- termsOf world
        bytes <- getDataFileName "deployment-test/fixtures/kli-export-rotation-no-receipts.cesr" >>= BS.readFile
        live <- liveOfStream bytes
        opening <- either fail (maybe (fail "the export holds no event") (pure . streamRaw) . listToMaybe) (streamEvents bytes)
        case planClaim terms AnyAcceptedRotation bytes [opening] walletAddress (spentRef, outputWith world live) of
            Right plan -> do
                planReceipts plan `shouldBe` missing ReceiptQuorumUnsatisfied
                cdNativeSn (rotationDatum (planRotation plan)) `shouldBe` 1
            Left refusal -> expectationFailure (show refusal)
    it "says each refusal with its name" $ do
        let said = renderClaimRefusal renderInstantUtc renderAddress
            ref = renderTxIn spentRef
        said (AlreadyClaimed spentRef 1_800_000_000_000)
            `shouldBe` ("checkpoint-claimed: a claim is already open on checkpoint " <> ref <> "; it can be settled from " <> renderInstantUtc 1_800_000_000_000 <> " (ckeri registry settle), or refuted until a settlement is on the chain (ckeri registry advance)")
        said (AlreadySuspended spentRef 2)
            `shouldBe` ("checkpoint-suspended: checkpoint " <> ref <> " is already suspended, on the rotation to sequence number 2; ckeri registry lift ends that")
        said (FrozenCheckpoint spentRef)
            `shouldBe` ("checkpoint-frozen: checkpoint " <> ref <> " is frozen and holds no freeze bond, so no claim can be opened on it")
        said (ClaimantNotPayable walletAddress)
            `shouldBe` ("claimant-not-payable: " <> renderAddress walletAddress <> " cannot be paid by a settlement: use a wallet of this network with a payment key")
  where
    attestedWorld' = newAttestedWorld 1_000
    joint = newJointWorld 1 1_000

runSpec :: Spec
runSpec = describe "the run" $ do
    it "asks once with the plan, submits one claim holding the stake, and reports it" $ do
        world <- newAttestedWorld 1_000
        terms <- termsOf world
        let stake = claimStake (termsClaim (registryCheckpointTerms terms))
            window = claimWindowMilliseconds (termsClaim (registryCheckpointTerms terms))
        _ <- plantLive world
        asked <- newIORef []
        events <- newIORef []
        sent <- submissionsMade world
        tip <- readIORef (worldTip world)
        let ends = slotStart (worldSlotMs world) (tip + 3_600)
        claimed <-
            openClaim (runtimeOf noFaults world) (\plan -> modifyIORef' asked (<> [planReceipts plan]) >> pure True) (\e -> modifyIORef' events (<> [e])) (unreceiptedRequest world)
                >>= either (fail . show) pure
        readIORef asked >>= (`shouldBe` [missing ReceiptQuorumUnsatisfied])
        submissionsMade world `shouldReturn` (sent + 1)
        (claimedSpent claimed, claimedStake claimed, claimedSettleFromMs claimed) `shouldBe` (spentRef, stake, ends + window)
        claimedSuccessor claimed `shouldBe` TxIn (claimedTransaction claimed) (TxIx 0)
        (out, _, claim) <- claimOnChain world claimed
        out ^. coinTxOutL `shouldBe` Coin (funded + stake)
        (scOpenedAt claim, scSn claim, scStake claim) `shouldBe` (ends, 1, stake)
        readIORef events >>= \case
            [opening, ClaimSubmitting submitted, ClaimSettledOnChain landed successor _ from] -> do
                opening `shouldBe` ClaimOpening spentRef 0 1 stake
                (submitted, landed, successor, from) `shouldBe` (claimedTransaction claimed, claimedTransaction claimed, claimedSuccessor claimed, ends + window)
            other -> expectationFailure ("the events of a claim: " <> show other)
    it "submits nothing when the question is answered no" $ do
        world <- newAttestedWorld 1_000
        _ <- plantLive world
        sent <- submissionsMade world
        outcome <- openClaim (runtimeOf noFaults world) (\_ -> pure False) (\_ -> pure ()) (unreceiptedRequest world)
        outcome `shouldBe` Left ClaimDeclined
        submissionsMade world `shouldReturn` sent
    it "says what the checkpoint's datum alone refuses before it reads the history" $ do
        world <- newAttestedWorld 1_000
        holding world funded suspendedOn >>= plant world
        sent <- submissionsMade world
        outcome <- openClaim (runtimeOf noFaults world) (\_ -> fail "asked") (\_ -> pure ()) (unreceiptedRequest world){claimWriter = \_ -> fail "the history was read"}
        outcome `shouldBe` Left (ClaimNotBuilt (AlreadySuspended spentRef 2))
        submissionsMade world `shouldReturn` sent
    forM_
        [ ("an empty prior digest", rotation (claimableRotation []){rotPrior = ""})
        , ("anchors that are no list", rotationAnchoring "{}" (claimableRotation []))
        ]
        $ \(what, event) ->
            it ("asks nothing and submits nothing for a rotation with " <> what <> ", which the claim policy would refuse") $ do
                world <- newAttestedWorld 1_000
                _ <- plantLive world
                sent <- submissionsMade world
                asked <- newIORef (0 :: Int)
                outcome <- openClaim (runtimeOf noFaults world) (\_ -> modifyIORef' asked (+ 1) >> pure True) (\_ -> pure ()) (unreceiptedRequest world){claimExport = stream [base, event]}
                readIORef asked >>= (`shouldBe` 0)
                submissionsMade world `shouldReturn` sent
                outcome `shouldBe` Left (ClaimNotBuilt (ClaimRotationRefused spentRef (RotationMalformed "the rotation is not in the form the registry reads")))
    it "refuses an identifier with no checkpoint" $ do
        world <- newAttestedWorld 1_000
        outcome <- openClaim (runtimeOf noFaults world) (\_ -> fail "asked") (\_ -> pure ()) (unreceiptedRequest world)
        outcome `shouldBe` Left (ClaimNotBuilt (ClaimNoCheckpoint aid))
    it "asks for a window no wider than the usual hour, and no wider than the registry's window" $
        forM_ [(newAttestedWorld 1_000, 3_600_000), (shortWindowWorld, 40_000)] $ \(deploy, width) -> do
            world <- deploy
            widths <- newIORef []
            let runtime = runtimeOf noFaults world
            _ <- claimOpened world runtime{rtWindowWithin = \asked -> modifyIORef' widths (<> [asked]) >> rtWindowWithin runtime asked}
            readIORef widths >>= (`shouldBe` [width])
    it "refuses when no window is usable, and submits nothing" $ do
        world <- newAttestedWorld 1_000
        _ <- plantLive world
        sent <- submissionsMade world
        outcome <- openClaim (runtimeOf noFaults world){rtWindowWithin = \_ -> pure Nothing} (\_ -> pure True) (\_ -> pure ()) (unreceiptedRequest world)
        outcome `shouldBe` Left (ClaimNotBuilt (ClaimNoWindow spentRef))
        submissionsMade world `shouldReturn` sent
    it "records the end of the body it hands over: a body built again after its window closed records its own end" $ do
        world <- newAttestedWorld 1_000
        _ <- plantLive world
        handed <- newIORef []
        closed <- newIORef Nothing
        let runtime = runtimeOf noFaults world
            transactions = rtTransactions runtime
            slow =
                transactions
                    { trSubmit = \tx -> do
                        n <- atomicModifyIORef' handed (\kept -> (kept <> [tx], length kept))
                        if n == 0
                            then writeIORef closed (Just tx) >> pure (Submitted (transactionId tx))
                            else trSubmit transactions tx
                    , trObserve = \txId ->
                        readIORef closed >>= \case
                            Just first | transactionId first == txId -> do
                                forM_ (snd (boundsOf first)) (writeIORef (worldTip world) . (+ 1))
                                throwIO (closedWindow first)
                            _ -> trObserve transactions txId
                    }
        claimed <- openClaim (settlingThrough runtime{rtTransactions = slow}) (\_ -> pure True) (\_ -> pure ()) (unreceiptedRequest world) >>= either (fail . show) pure
        bodies <- readIORef handed
        ends <- case map (snd . boundsOf) bodies of
            [Just first, Just second] -> do
                second `shouldSatisfy` (> first)
                pure (slotStart (worldSlotMs world) second)
            other -> fail ("the upper slots of the bodies handed over: " <> show other)
        (_, _, claim) <- claimOnChain world claimed
        scOpenedAt claim `shouldBe` ends
        terms <- termsOf world
        claimedSettleFromMs claimed `shouldBe` ends + claimWindowMilliseconds (termsClaim (registryCheckpointTerms terms))
    forM_ [("slots of a second", longNetwork, 1_000), ("slots of a tenth of a second", devnet500, 100)] $ \(name, network, slot) ->
        it ("on a registry with a window of 40 seconds gives the claim a validity no wider, with " <> name) $ do
            world <- shortWindowWorld
            let runtime = (runtimeOf noFaults world){rtWindowWithin = atTip network 100_000 . windowWithinIn}
            (kept, submitted) <- recording world runtime
            claimed <- claimOpened world kept
            (_, _, claim) <- claimOnChain world claimed
            submitted >>= \case
                [(tx, _)] -> case boundsOf tx of
                    (Just from, Just upper) -> do
                        (upper - from) * slot `shouldSatisfy` (<= 40_000)
                        timeOf network upper >>= (scOpenedAt claim `shouldBe`)
                    other -> expectationFailure ("the claim's validity: " <> show other)
                other -> expectationFailure ("the claim submitted " <> show (length other) <> " transactions")

ledgerSpec :: Spec
ledgerSpec = describe "the ledger with the real scripts, on a registry with a fault bound" $
    it "accepts the claim the run submits, with the fewest signatures, and refuses it with one field of the claim changed" $ do
        world <- newJointWorld 1 1_000
        (kept, submitted) <- recording world (evaluatorTime world (runtimeOf noFaults world))
        claimed <- claimOpened world kept
        (tx, utxo) <-
            submitted >>= \case
                [one] -> pure one
                other -> fail ("the claim submitted " <> show (length other) <> " transactions")
        answers <- answersOf utxo tx
        accepts answers `shouldBe` True
        length answers `shouldBe` 3
        -- the body handed over, not only the plan, carries two of the export's three signatures and no receipt
        (factPolicy, _) <- attestedPolicyIds world
        let Redeemers redeemers = tx ^. witsTxL . rdmrsTxWitsL
        case getPlutusData . fst <$> Map.lookup (purposeOf tx (Minting factPolicy)) redeemers of
            Just (PLC.Constr 0 [PLC.List [PLC.Constr 0 [PLC.B event, _, _, _, _, _, _, PLC.List signatures, PLC.List receipts]]]) -> do
                event `shouldBe` madeEvent unreceipted
                (length signatures, length receipts) `shouldBe` (2, 0)
            other -> expectationFailure ("the fact policy's redeemer is not one signed fact: " <> show other)
        (_, live, claim) <- claimOnChain world claimed
        deployment <- either (fail . show) pure (deriveRecordedDeployment (worldBlueprint world) (deployedIdentity (worldDeployed world)) (deployedRecord (worldDeployed world)))
        let claimPolicy = PolicyID (artifactScriptHash (scriptsClaim (deploymentScripts deployment)))
            otherNetwork = BS.cons 0x61 (BS.drop 1 (scSuspender claim))
            changes =
                [ ("the opening time", claim{scOpenedAt = scOpenedAt claim + 1_000}, SpendingOf spentRef)
                , ("the stake", claim{scStake = scStake claim - 1}, SpendingOf spentRef)
                , ("a claimant of another network", claim{scSuspender = otherNetwork}, SpendingOf spentRef)
                , ("the claimed number", claim{scSn = scSn claim + 1}, Minting claimPolicy)
                , ("the claimed digest", claim{scDigest = BS.replicate 32 7}, Minting claimPolicy)
                ]
        forM_ changes $ \(what, changed, purpose) -> do
            let datum = mkInlineDatum (recordedDatumToData (CheckpointClaimedDatum live changed))
                edited = editOutputs (\case successor : rest -> (successor & datumTxOutL .~ datum) : rest; [] -> []) tx
            verdict <- answersOf utxo edited
            unless (refusedAt edited verdict purpose) $
                expectationFailure ("accepted with " <> what <> " changed: " <> show verdict)
