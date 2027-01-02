{-# LANGUAGE LambdaCase #-}

{- |
Module      : Cardano.KERI.Deployment.Registry.Claim
Description : open a claim that a checkpoint misses a later rotation

A claim records a rotation the registry cannot follow, because the rotation lacks receipts, and locks the registry's
stake. The claimant's address, the rotation's number and digest, the end of the claim's validity and the stake are
written in the checkpoint's datum. The claim can be settled once the registry's window has passed from that end.
-}
module Cardano.KERI.Deployment.Registry.Claim (
    ClaimRequest (..),
    ClaimPlan (..),
    ClaimEvent (..),
    ClaimRefusal (..),
    ClaimFailure (..),
    Claimed (..),
    planClaim,
    claimMoveAt,
    openClaim,
    renderClaimRefusal,
) where

import Cardano.KERI.AID.Checkpoint.Advance (AdvanceEvidence (..), eventBinding)
import Cardano.KERI.AID.Checkpoint.Datum (
    CheckpointDatum (..),
    CheckpointDatumV2 (..),
    KeyStateView (..),
    blake2b_256,
    datumKeyState,
    keyMaterialOf,
    qualifiedSpellingOf,
    rotatedLive,
 )
import Cardano.KERI.AID.Checkpoint.Suspension (
    RecordedDatum (..),
    RecordedRotation (..),
    SuspensionClaim (..),
    recordedDatumFromData,
    recordedDatumToData,
 )
import Cardano.KERI.AID.Checkpoint.Wire (advanceEvidenceData, asPlcData)
import Cardano.KERI.AID.Reader qualified as Reader
import Cardano.KERI.AID.Release (ClaimTerms (..), ReleaseIdentity)
import Cardano.KERI.Deployment.KEL (
    ReceiptsFound,
    RotationExport (..),
    RotationRefusal (..),
    claimedRotationOverWriter,
    plannedEvent,
    streamEvents,
 )
import Cardano.KERI.Deployment.Registry (RegistryTerms (..))
import Cardano.KERI.Deployment.Registry.Advance (
    AdvanceRefusal (..),
    WriterMissing,
    explainRotationBudget,
    holdsActive,
    onlyAsked,
    renderAdvanceRefusal,
 )
import Cardano.KERI.Deployment.Registry.Chain (
    Attempt (..),
    AttemptStatus (..),
    BodyWindow (..),
    Loaded (..),
    Refusal,
    RegistryRuntime (..),
    SubmitError,
    failureOfAttempt,
    feeOf,
    loadDeployment,
    nodeFailure,
    renderTxIn,
    transactBudgeted,
    tryNode,
    txInOfReference,
 )
import Cardano.KERI.Deployment.Registry.Files (ReferenceRecord (..), ScriptReference (..))
import Cardano.KERI.Deployment.Registry.Rebuild (rebuildingStep)
import Cardano.KERI.Deployment.Registry.Transaction.Checkpoint (AttestedReferences (..), CheckpointMove (..), suspendAttested)
import Cardano.KERI.Deployment.Registry.Transaction.Types (RegistryDeployment (..), RegistryReferences (..), checkpointAddress)
import Cardano.KERI.Deployment.Script (Blueprint, CheckpointTerms (..), RefutationRule)
import Cardano.KERI.Deployment.TransactionRuntime (transactionId)
import Cardano.Ledger.Address (Addr (..), serialiseAddr)
import Cardano.Ledger.Api.Tx.Out (TxOut)
import Cardano.Ledger.BaseTypes (TxIx (..), networkToWord8)
import Cardano.Ledger.Conway (ConwayEra)
import Cardano.Ledger.Credential (Credential (..), StakeReference (..))
import Cardano.Ledger.TxIn (TxId, TxIn (..))
import Control.Monad (unless)
import Control.Monad.IO.Class (liftIO)
import Control.Monad.Trans.Except (ExceptT (..), runExceptT, throwE, withExceptT)
import Data.Bifunctor (first)
import Data.ByteString (ByteString)
import Data.IORef (IORef, newIORef, readIORef, writeIORef)
import Data.List (find)
import Data.Map.Strict qualified as Map
import Data.Set qualified as Set
import Data.Text (Text)
import Data.Text.Encoding qualified as TE
import PlutusCore.Data qualified as PLC
import Singular.State.Assemble (inlineDatumOf, usualSpan)

-- | What a claim is given.
data ClaimRequest = ClaimRequest
    { claimBlueprint :: !Blueprint
    , claimIdentity :: !ReleaseIdentity
    , claimRecord :: !ReferenceRecord
    , claimAid :: !Text
    -- ^ the qualified identifier of the checkpoint the claim is on
    , claimExport :: !ByteString
    -- ^ the export that holds the claimed rotation: the first one later than the checkpoint
    , claimWriter :: TxIn -> IO (Either WriterMissing [ByteString])
    -- ^ the signed events that wrote a live checkpoint output, as an advance is given them
    , claimPayer :: !Addr
    -- ^ pays the stake and the fee, and is the claimant
    }

-- | What a claim will do, for the question. Nothing is built yet.
data ClaimPlan = ClaimPlan
    { planSpent :: !(TxIn, TxOut ConwayEra)
    , planFacts :: !CheckpointDatumV2
    , planRotation :: !RotationExport
    -- ^ the claimed rotation, with the signatures the claim carries and no receipt
    , planReceipts :: !ReceiptsFound
    , planTerms :: !ClaimTerms
    , planRefutation :: !RefutationRule
    -- ^ which rotation refutes a claim on the registry
    , planClaimant :: !Addr
    -- ^ the address the claim will record, which a settlement pays
    }
    deriving stock (Eq, Show)

-- | What a claim reports, in the order it happens.
data ClaimEvent
    = -- | the question was answered yes: the checkpoint is about to be spent
      ClaimOpening
        { eventSpent :: !TxIn
        , eventSequence :: !Integer
        , eventClaimedSequence :: !Integer
        , eventStake :: !Integer
        }
    | -- | the claim is signed and about to be submitted
      ClaimSubmitting {eventTransaction :: !TxId}
    | -- | the claim is on the chain: the successor is the output at index 0
      ClaimSettledOnChain
        { eventTransaction :: !TxId
        , eventSuccessor :: !TxIn
        , eventFee :: !Integer
        , eventSettleFromMs :: !Integer
        }
    deriving stock (Eq, Show)

-- | Why a claim was refused before anything was built.
data ClaimRefusal
    = -- | the deployment or its references are not the ones the files name
      ClaimDeploymentRefused !Refusal
    | -- | the registry is not of the attested generation
      ClaimNotAttested
    | -- | the registry names no published claim policy
      ClaimPolicyMissing
    | -- | the checkpoint validator's reference output is not on the chain
      ClaimReferenceMissing !TxIn
    | -- | the chain holds no live checkpoint of this identifier
      ClaimNoCheckpoint !Text
    | -- | the identifier's checkpoint output holds no live datum
      ClaimNotLive !TxIn
    | -- | the checkpoint and the time its open claim can be settled from, POSIX milliseconds
      AlreadyClaimed !TxIn !Integer
    | -- | the checkpoint and the sequence number of the rotation it was settled on
      AlreadySuspended !TxIn !Integer
    | -- | the checkpoint is frozen
      FrozenCheckpoint !TxIn
    | -- | the evidence of the event that wrote the checkpoint is not available from the chain
      ClaimWriterMissing !TxIn !WriterMissing
    | -- | the export is one an advance would refuse for more than its receipts
      ClaimRotationRefused !TxIn !RotationRefusal
    | -- | the claimant's address is not one a settlement can pay
      ClaimantNotPayable !Addr
    | -- | the node shows no slot the claim could be valid until
      ClaimNoWindow !TxIn
    | -- | the move cannot be made from this checkpoint and this rotation
      ClaimMoveRefused !String
    deriving stock (Eq, Show)

data ClaimFailure
    = ClaimNotBuilt !ClaimRefusal
    | -- | the question was answered no
      ClaimDeclined
    | ClaimTransaction !SubmitError
    deriving stock (Eq, Show)

-- | A claim that is on the chain.
data Claimed = Claimed
    { claimedSpent :: !TxIn
    , claimedTransaction :: !TxId
    , claimedSuccessor :: !TxIn
    , claimedStake :: !Integer
    , claimedSettleFromMs :: !Integer
    -- ^ the claim can be settled from this time, POSIX milliseconds
    }
    deriving stock (Eq, Show)

{- | What a claim on a checkpoint would do, from the export, the events that wrote the checkpoint and the claimant's
address, or why there is none.
-}
planClaim ::
    RegistryTerms -> RefutationRule -> ByteString -> [ByteString] -> Addr -> (TxIn, TxOut ConwayEra) -> Either ClaimRefusal ClaimPlan
planClaim terms rule export writer claimant spent = do
    plan <- claimPlan terms rule claimant spent
    plan export writer

{- | What the checkpoint's datum and the claimant's address say of a claim, before any history is read, and then the
plan of it. The rotation is read with every check of an advance but the receipts', and carries the signatures an
advance would, chosen the same way, and no receipt.
-}
claimPlan ::
    RegistryTerms ->
    RefutationRule ->
    Addr ->
    (TxIn, TxOut ConwayEra) ->
    Either ClaimRefusal (ByteString -> [ByteString] -> Either ClaimRefusal ClaimPlan)
claimPlan terms rule claimant spent@(spentIn, spentOut) = do
    facts <- case inlineDatumOf spentOut >>= recordedDatumFromData of
        Just (NoRecordDatum live@CheckpointLive{lvFrozen}) -> if lvFrozen then Left (FrozenCheckpoint spentIn) else Right live
        Just (CheckpointClaimedDatum _ claim) -> Left (AlreadyClaimed spentIn (scOpenedAt claim + claimWindowMilliseconds claimTerms))
        Just (CheckpointSuspendedDatum _ (RecordedRotation sn _)) -> Left (AlreadySuspended spentIn sn)
        _ -> notLive
    old <- maybe notLive Right (datumKeyState (V2 facts))
    unless (payable (termsNetwork checkpointTerms) claimant) $ Left (ClaimantNotPayable claimant)
    Right $ \export writer -> do
        (offered, receipts) <- first refused (claimedRotationOverWriter (registryMaxEquivocators terms) old writer export)
        inRegistryForm facts offered
        stream <- first (refused . ExportUnreadable) (streamEvents export)
        event <- first refused (plannedEvent old stream offered)
        pure
            ClaimPlan
                { planSpent = spent
                , planFacts = facts
                , planRotation = unreceipted (onlyAsked Nothing old event offered)
                , planReceipts = receipts
                , planTerms = claimTerms
                , planRefutation = rule
                , planClaimant = claimant
                }
  where
    checkpointTerms = registryCheckpointTerms terms
    claimTerms = termsClaim checkpointTerms
    notLive :: Either ClaimRefusal a
    notLive = Left (ClaimNotLive spentIn)
    refused = ClaimRotationRefused spentIn
    -- the export's reader takes the event as JSON; the claim policy reads its bytes whole, by this rule
    inRegistryForm facts offered =
        first (const (refused (RotationMalformed "the rotation is not in the form the registry reads"))) $
            eventBinding view (qualifiedSpellingOf (lvAid facts) (keyMaterialOf view)) (rotationEvidence offered)
      where
        view = rotationDatum offered
    unreceipted rotation =
        rotation
            { rotationEvidence = (rotationEvidence rotation){aeWitReceipts = []}
            , rotationOutgoingReceipts = []
            }

{- | Whether a settlement can pay an address: one of this network, with a payment key, and no stake part or one that
names a credential.
-}
payable :: Integer -> Addr -> Bool
payable network = \case
    Addr addressed (KeyHashObj _) stake -> toInteger (networkToWord8 addressed) == network && named stake
    _ -> False
  where
    named = \case
        StakeRefPtr _ -> False
        _ -> True

{- | The move of the planned claim whose validity ends at this time, POSIX milliseconds, and the live datum an advance
to the claimed rotation would write.
-}
claimMoveAt :: ClaimPlan -> Integer -> Either ClaimRefusal (CheckpointMove, PLC.Data)
claimMoveAt ClaimPlan{..} end = do
    advanced <- maybe (Left (ClaimMoveRefused "the checkpoint is not live")) Right (rotatedLive planFacts (rotationDatum planRotation))
    let evidence = (rotationEvidence planRotation){aeCtrlSigs = rotationEventSignatures planRotation}
        claim =
            SuspensionClaim
                { scSuspender = serialiseAddr planClaimant
                , scSn = cdNativeSn (rotationDatum planRotation)
                , scDigest = blake2b_256 (aeEventBytes evidence)
                , scOpenedAt = end
                , scStake = claimStake planTerms
                }
    pure
        ( CheckpointMove
            { moveSpent = planSpent
            , moveSuccessor = recordedDatumToData (CheckpointClaimedDatum planFacts claim)
            , movePayload = advanceEvidenceData evidence
            , moveOutgoingReceipts = []
            , movePayee = planClaimant
            }
        , asPlcData (V2 advanced)
        )

-- | Open a claim on the checkpoint of the request's identifier, once the question about its plan is answered yes.
openClaim :: RegistryRuntime -> (ClaimPlan -> IO Bool) -> (ClaimEvent -> IO ()) -> ClaimRequest -> IO (Either ClaimFailure Claimed)
openClaim rt ask report request = do
    attemptRef <- newIORef Nothing
    ran <- tryNode (claiming attemptRef rt ask report request)
    case ran of
        Right result -> pure result
        Left failure -> do
            attempt <- readIORef attemptRef
            pure (Left (ClaimTransaction (failureOfAttempt rt attempt failure)))

claiming ::
    IORef (Maybe Attempt) ->
    RegistryRuntime ->
    (ClaimPlan -> IO Bool) ->
    (ClaimEvent -> IO ()) ->
    ClaimRequest ->
    IO (Either ClaimFailure Claimed)
claiming attemptRef rt ask report ClaimRequest{..} = runExceptT $ do
    loaded <- reading (loadDeployment rt claimBlueprint claimIdentity claimRecord) >>= either (refuse . ClaimDeploymentRefused) pure
    let deployment = loadedDeployment loaded
    (fact, change) <- maybe (refuse ClaimNotAttested) pure (loadedPolicyReferences loaded)
    claimReference <- maybe (refuse ClaimPolicyMissing) pure (loadedClaimReference loaded)
    let checkpointRef = txInOfReference (scriptOutput (recordCheckpoint claimRecord))
    published <- reading (rtOutputs rt (Set.singleton checkpointRef))
    checkpointScript <- maybe (refuse (ClaimReferenceMissing checkpointRef)) (pure . (,) checkpointRef) (Map.lookup checkpointRef published)
    held <- reading (rtUtxosAt rt (checkpointAddress deployment))
    spent <- maybe (refuse (ClaimNoCheckpoint claimAid)) pure (find (holdsActive deployment (TE.encodeUtf8 claimAid) . snd) held)
    planned <- either refuse pure (claimPlan (deploymentTerms deployment) (deploymentRefutation deployment) claimPayer spent)
    writer <- reading (claimWriter (fst spent)) >>= either (refuse . ClaimWriterMissing (fst spent)) pure
    plan <- either refuse pure (planned claimExport writer)
    answered <- liftIO (ask plan)
    unless answered $ throwE ClaimDeclined
    let terms = planTerms plan
        stake = claimStake terms
    liftIO . report $
        ClaimOpening
            { eventSpent = fst spent
            , eventSequence = maybe 0 cdNativeSn (datumKeyState (V2 (planFacts plan)))
            , eventClaimedSequence = cdNativeSn (rotationDatum (planRotation plan))
            , eventStake = stake
            }
    let references = AttestedReferences checkpointScript fact change (Just (referenceConfiguration (loadedReferences loaded))) (Just claimReference)
    -- a claim whose window closed is built again from the tip, and records the end of its own window
    (claimed, end) <-
        ExceptT . rebuildingStep rt "claim" $ \rt' -> runExceptT $ do
            window <-
                reading (rtWindowWithin rt' (min usualSpan (claimWindowMilliseconds terms)))
                    >>= maybe (refuse (ClaimNoWindow (fst spent))) pure
            (move, rotated) <- either refuse pure (claimMoveAt plan (windowEndMs window))
            built <-
                withExceptT (ClaimTransaction . explainRotationBudget (planRotation plan)) . ExceptT $
                    transactBudgeted rt' claimPayer (recordAttempt followed) $ \params payer budgets ->
                        suspendAttested params deployment references payer move rotated (windowFirst window, windowEnd window) budgets
            pure (built, windowEndMs window)
    let txId = transactionId claimed
        successor = TxIn txId (TxIx 0)
        settleFrom = end + claimWindowMilliseconds terms
    liftIO . report $ ClaimSettledOnChain{eventTransaction = txId, eventSuccessor = successor, eventFee = feeOf claimed, eventSettleFromMs = settleFrom}
    pure
        Claimed
            { claimedSpent = fst spent
            , claimedTransaction = txId
            , claimedSuccessor = successor
            , claimedStake = stake
            , claimedSettleFromMs = settleFrom
            }
  where
    refuse = throwE . ClaimNotBuilt
    reading action = withExceptT (ClaimTransaction . nodeFailure rt) (ExceptT (tryNode action))
    recordAttempt next attempt = writeIORef attemptRef (Just attempt) >> next attempt
    followed = \case
        Attempt txId NotHandedToNode -> report (ClaimSubmitting txId)
        _ -> pure ()

{- | The text of a refusal, its times and addresses written by the functions given. A refusal an advance also makes
is said in its words.
-}
renderClaimRefusal :: (Integer -> String) -> (Addr -> String) -> ClaimRefusal -> String
renderClaimRefusal instant address = \case
    ClaimDeploymentRefused refusal -> renderAdvanceRefusal (DeploymentRefused refusal)
    ClaimNotAttested -> renderAdvanceRefusal NotAttestedRegistry
    ClaimPolicyMissing -> "reference-outputs-missing: the registry names no published claim policy"
    ClaimReferenceMissing ref -> renderAdvanceRefusal (CheckpointReferenceMissing ref)
    ClaimNoCheckpoint aid -> renderAdvanceRefusal (NoLiveCheckpoint aid)
    ClaimNotLive ref -> renderAdvanceRefusal (CheckpointNotLive ref)
    AlreadyClaimed ref from ->
        Reader.statusWord Reader.CheckpointClaimed
            <> ": a claim is already open on checkpoint "
            <> renderTxIn ref
            <> "; it can be settled from "
            <> instant from
            <> " (ckeri registry settle), or refuted until a settlement is on the chain (ckeri registry advance)"
    AlreadySuspended ref sn ->
        Reader.statusWord Reader.CheckpointSuspended
            <> ": checkpoint "
            <> renderTxIn ref
            <> " is already suspended, on the rotation to sequence number "
            <> show sn
            <> "; ckeri registry lift ends that"
    FrozenCheckpoint ref -> "checkpoint-frozen: checkpoint " <> renderTxIn ref <> " is frozen and holds no freeze bond, so no claim can be opened on it"
    ClaimWriterMissing ref missing -> renderAdvanceRefusal (WriterEvidenceMissing ref missing)
    ClaimRotationRefused ref refusal -> renderAdvanceRefusal (RotationRefused ref refusal)
    ClaimantNotPayable claimant -> "claimant-not-payable: " <> address claimant <> " cannot be paid by a settlement: use a wallet of this network with a payment key"
    ClaimNoWindow ref -> renderAdvanceRefusal (NoValidityWindow ref)
    ClaimMoveRefused reason -> "claim-refused: " <> reason
