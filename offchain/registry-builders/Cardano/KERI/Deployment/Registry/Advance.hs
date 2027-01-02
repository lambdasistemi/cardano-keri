{-# LANGUAGE LambdaCase #-}

{- |
Module      : Cardano.KERI.Deployment.Registry.Advance
Description : Advance a live checkpoint of a registry by the controller's signed rotation

The controller's signed rotation export names the identity and carries the event, the controller's
indexed signatures and the witnesses' receipts. Before it pays, the command reads what the chain alone
shows for this registry: the live checkpoint of the identity at the checkpoint validator's address. The
rotation is checked against that live predecessor, not against the export's own inception: the sequence
must follow the checkpoint's, and the keys the rotation reveals must be the ones the checkpoint's
next-key commitments name. A refusal is made before anything is built, so the checkpoint output stays
where it was.
-}
module Cardano.KERI.Deployment.Registry.Advance (
    AdvanceRequest (..),
    AdvanceEvent (..),
    Refuted (..),
    Refuting,
    AdvanceRefusal (..),
    WriterMissing (..),
    AdvanceFailure (..),
    Advanced (..),
    advanceRegistration,
    planAdvance,
    planAdvanceFor,
    advancePlan,
    planRotationOver,
    spendByRotation,
    RotationPlan,
    RotationSpent (..),
    SpendFailure (..),
    holdsActive,
    onlyAsked,
    explainRotationBudget,
    renderAdvanceRefusal,
    renderMoveRefusal,
    renderWriterMissing,
) where

import Cardano.KERI.AID.Checkpoint.Advance (AdvanceEvidence (..))
import Cardano.KERI.AID.Checkpoint.Datum (
    CheckpointDatum (..),
    CheckpointDatumV2 (..),
    KeyStateView (..),
    datumKeyState,
    rotatedLive,
 )
import Cardano.KERI.AID.Checkpoint.Deposit (BondOption (..))
import Cardano.KERI.AID.Checkpoint.Suspension (
    RecordedDatum (..),
    RecordedRotation (..),
    SuspensionClaim (..),
    recordedDatumFromData,
    recordedLive,
 )
import Cardano.KERI.AID.Checkpoint.Threshold (largestDenominatorDigits)
import Cardano.KERI.AID.Checkpoint.ThresholdSpelling (longestThresholdText)
import Cardano.KERI.AID.Checkpoint.Wire (advanceEvidenceData, asPlcData)
import Cardano.KERI.AID.Release (ReleaseIdentity, riMaxEquivocators)
import Cardano.KERI.Deployment.KEL (
    RotationExport (..),
    RotationRefusal (..),
    RotationSought (..),
    StreamEvent (..),
    minimumOutgoing,
    plannedEvent,
    receiptQuorum,
    renderRotationRefusalOver,
    signingQuorums,
    soughtRotationOverWriter,
    streamEvents,
    streamReceipts,
    streamSignatures,
 )
import Cardano.KERI.Deployment.Registry (RegistryScripts (..), RegistryTerms (..))
import Cardano.KERI.Deployment.Registry.Chain (
    Attempt (..),
    AttemptStatus (..),
    Loaded (..),
    Refusal (..),
    RegistryRuntime (..),
    SubmitError (..),
    ValidityEnd (..),
    explainBudget,
    failureOfAttempt,
    feeOf,
    loadDeployment,
    nodeFailure,
    renderTxIn,
    rotationDenominatorLimit,
    transactBudgeted,
    tryNode,
    txInOfReference,
 )
import Cardano.KERI.Deployment.Registry.ClaimRule (ClaimRefusal, RefutationBy (..), refutationUnder, renderClaimRefusal)
import Cardano.KERI.Deployment.Registry.Files (ReferenceRecord (..), ScriptReference (..))
import Cardano.KERI.Deployment.Registry.Rebuild (rebuildingStep)
import Cardano.KERI.Deployment.Registry.Transaction.Checkpoint (
    AttestedReferences (..),
    CheckpointMove (..),
    advanceAttestedUntil,
    refuteEarlierAttestedUntil,
    refutedSplit,
 )
import Cardano.KERI.Deployment.Registry.Transaction.Types (RegistryDeployment (..), RegistryReferences (..), activeTokenName, checkpointAddress, statePolicyId)
import Cardano.KERI.Deployment.Script (Blueprint, CheckpointTerms (..), RefutationRule)
import Cardano.KERI.Deployment.TransactionRuntime (transactionId)
import Cardano.Ledger.Address (Addr, decodeAddr)
import Cardano.Ledger.Api.Tx (bodyTxL)
import Cardano.Ledger.Api.Tx.Body (outputsTxBodyL)
import Cardano.Ledger.Api.Tx.Out (TxOut, coinTxOutL, valueTxOutL)
import Cardano.Ledger.BaseTypes (TxIx (..))
import Cardano.Ledger.Coin (Coin (..))
import Cardano.Ledger.Conway (ConwayEra)
import Cardano.Ledger.Mary.Value (AssetName (..), MaryValue (..), MultiAsset (..))
import Cardano.Ledger.TxIn (TxId, TxIn (..))
import Control.Monad.IO.Class (liftIO)
import Control.Monad.Trans.Except (ExceptT (..), runExceptT, throwE, withExceptT)
import Data.Bifunctor (bimap, first)
import Data.ByteString (ByteString)
import Data.ByteString.Short qualified as SBS
import Data.Either (isRight)
import Data.Foldable (toList)
import Data.IORef (IORef, newIORef, readIORef, writeIORef)
import Data.List (find)
import Data.Map.Strict qualified as Map
import Data.Maybe (fromMaybe)
import Data.Set qualified as Set
import Data.Text (Text)
import Data.Text qualified as T
import Data.Text.Encoding qualified as TE
import Lens.Micro ((^.))
import Numeric.Natural (Natural)
import Singular.State.Assemble (inlineDatumOf)

-- | What an advance is given.
data AdvanceRequest = AdvanceRequest
    { advanceBlueprint :: !Blueprint
    , advanceIdentity :: !ReleaseIdentity
    , advanceRecord :: !ReferenceRecord
    , advanceAid :: !Text
    -- ^ the qualified identifier of the checkpoint to advance, as the controller signed it
    , advanceExport :: !ByteString
    -- ^ the controller's export: the inception and the events after it, each signed, the rotation receipted by the witnesses
    , advanceWriter :: TxIn -> IO (Either WriterMissing [ByteString])
    {- ^ the signed events that wrote a live checkpoint output, oldest first, as the chain carries them: the inception of
    its booking and the rotation of each advance, resolved through the provider
    -}
    , advancePayer :: !Addr
    -- ^ pays the fee and collects the premium of the advance unless another recipient is named
    , advancePayee :: !(Maybe Addr)
    }

-- | What an advance reports, in the order it happens.
data AdvanceEvent
    = -- | the live checkpoint found, its rotation checked against it and about to be spent
      AdvanceSpending
        { eventSpent :: !TxIn
        , eventSequence :: !Integer
        , eventNextSequence :: !Integer
        , eventRefutes :: !(Maybe Refuted)
        -- ^ the open claim this move refutes, and what the refutation moves
        }
    | -- | the advance is signed and about to be submitted
      AdvanceSubmitting {eventTransaction :: !TxId}
    | -- | the advance settled: the successor is the output at index 0
      AdvanceSettled
        { eventTransaction :: !TxId
        , eventSuccessor :: !TxIn
        , eventFee :: !Integer
        }
    deriving stock (Eq, Show)

-- | What an advance over a claim moves besides the checkpoint, as the claim and the registry's terms state it.
data Refuted = Refuted
    { refutedSequence :: !Integer
    -- ^ the sequence number of the rotation the claim names
    , refutedStake :: !Integer
    , refutedDonation :: !Integer
    -- ^ what of the stake goes to the treasury
    , refutedShare :: !Integer
    -- ^ what of the stake goes to the payee of the advance
    , refutedPayee :: !Addr
    -- ^ the address the claim records, which a settlement would pay; not proof of who made the claim
    }
    deriving stock (Eq, Show)

-- | Why an advance was refused by the command, before anything was built.
data AdvanceRefusal
    = -- | the deployment or its references are not the ones the files name
      DeploymentRefused !Refusal
    | -- | the registry is not of the attested generation: it has no policies to advance under
      NotAttestedRegistry
    | -- | the checkpoint validator's reference output is not on the chain
      CheckpointReferenceMissing !TxIn
    | -- | the evidence of the event that wrote the live checkpoint is not available from the chain: nothing is built
      WriterEvidenceMissing !TxIn !WriterMissing
    | -- | the export does not carry the next rotation of the live checkpoint
      RotationRefused !TxIn !RotationRefusal
    | -- | the chain holds no live checkpoint of this identifier
      NoLiveCheckpoint !Text
    | -- | the identifier's checkpoint output holds no live datum
      CheckpointNotLive !TxIn
    | -- | the node shows no slot the advance could be valid until
      NoValidityWindow !TxIn
    | -- | the move cannot be built from this checkpoint and this rotation
      MoveRefused !String
    | -- | the checkpoint is suspended, on the rotation of this native sequence: only that one lifts it
      CheckpointSuspended !TxIn !Integer
    | -- | the checkpoint has an open claim the rotation does not refute
      RefutationRefused !ClaimRefusal
    deriving stock (Eq, Show)

data AdvanceFailure
    = AdvanceRefused !AdvanceRefusal
    | AdvanceTransaction !SubmitError
    | -- | an advance refused or stopped once it had read a claim on the checkpoint, which is then not a live one
      AdvanceOverClaim !(Either AdvanceRefusal SubmitError)
    deriving stock (Eq, Show)

-- | An advance that settled.
data Advanced = Advanced
    { advancedSpent :: !TxIn
    , advancedTransaction :: !TxId
    , advancedSuccessor :: !TxIn
    , advancedReleased :: !Integer
    -- ^ the lovelace the checkpoint spent held over what its successor holds; negative when the successor holds more
    }
    deriving stock (Eq, Show)

renderAdvanceRefusal :: AdvanceRefusal -> String
renderAdvanceRefusal = renderMoveRefusal "live checkpoint" "an advance"

-- | A refusal of a move a signed rotation makes, naming the checkpoint it moves and the move.
renderMoveRefusal :: String -> String -> AdvanceRefusal -> String
renderMoveRefusal checkpoint move = \case
    DeploymentRefused refusal -> "deployment-refused: " <> show refusal
    NotAttestedRegistry -> "registry-not-attested: the registry has no fact and change policies to advance under"
    CheckpointReferenceMissing ref -> "reference-outputs-missing: the checkpoint validator's reference output " <> renderTxIn ref <> " is not on the chain"
    WriterEvidenceMissing ref missing -> "writer-evidence-missing: the " <> checkpoint <> " " <> renderTxIn ref <> ": " <> renderWriterMissingOver checkpoint missing
    RotationRefused ref refusal -> "the " <> checkpoint <> " " <> renderTxIn ref <> ": " <> renderRotationRefusalOver checkpoint refusal
    NoLiveCheckpoint aid -> "no-live-checkpoint: the chain holds no live checkpoint of " <> T.unpack aid <> " at this registry's checkpoint address"
    CheckpointNotLive ref -> "checkpoint-not-live: the output " <> renderTxIn ref <> " holds no live checkpoint datum"
    NoValidityWindow ref -> "no-validity-window: the interval from the tip is too short to build " <> move <> " of the " <> checkpoint <> " " <> renderTxIn ref
    MoveRefused reason -> "advance-refused: " <> reason
    CheckpointSuspended ref sn ->
        "checkpoint-suspended: checkpoint "
            <> renderTxIn ref
            <> " is suspended on the rotation to sequence number "
            <> show sn
            <> "; to bring it back use ckeri registry lift"
    RefutationRefused refusal -> renderClaimRefusal refusal

{- | The move of a live checkpoint a signed rotation makes: the successor datum, the evidence and the
recipient of the premium. The rotation is checked against the live checkpoint's datum and nothing else:
nothing is built from a rotation that does not follow it.
-}
planAdvance ::
    ByteString ->
    [ByteString] ->
    Addr ->
    (TxIn, TxOut ConwayEra) ->
    Either AdvanceRefusal (CheckpointMove, RotationExport)
planAdvance = planAdvanceFor Nothing

planAdvanceFor ::
    Maybe Natural -> ByteString -> [ByteString] -> Addr -> (TxIn, TxOut ConwayEra) -> Either AdvanceRefusal (CheckpointMove, RotationExport)
planAdvanceFor = planRotationOver FirstLater

-- | 'planAdvanceFor' for the rotation asked for: the one choice of what a move of a checkpoint by a rotation carries.
planRotationOver ::
    RotationSought -> Maybe Natural -> ByteString -> [ByteString] -> Addr -> (TxIn, TxOut ConwayEra) -> Either AdvanceRefusal (CheckpointMove, RotationExport)
planRotationOver sought bound export writer payee spent@(spentIn, spentOut) = do
    spentDatum <- maybe (Left (CheckpointNotLive spentIn)) Right (inlineDatumOf spentOut)
    -- a checkpoint under a claim, or suspended, is advanced on its live facts: the advance refutes the claim or lifts the
    -- suspension, which the validator judges
    datum <- maybe (Left (CheckpointNotLive spentIn)) (Right . V2 . recordedLive) (recordedDatumFromData spentDatum)
    facts <- case datum of
        V2 live@CheckpointLive{} -> Right live
        _ -> Left (CheckpointNotLive spentIn)
    old <- maybe (Left (CheckpointNotLive spentIn)) Right (datumKeyState datum)
    offered <- first (RotationRefused spentIn) (soughtRotationOverWriter bound sought old writer export)
    stream <- first (RotationRefused spentIn . ExportUnreadable) (streamEvents export)
    event <- first (RotationRefused spentIn) (plannedEvent old stream offered)
    let rotation = onlyAsked bound old event offered
    successor <- maybe (Left (MoveRefused "the checkpoint is not live")) Right (rotatedLive facts (rotationDatum rotation))
    let evidence = (rotationEvidence rotation){aeCtrlSigs = rotationEventSignatures rotation}
    pure
        ( CheckpointMove
            { moveSpent = spent
            , moveSuccessor = asPlcData (V2 successor)
            , movePayload = advanceEvidenceData evidence
            , moveOutgoingReceipts = rotationOutgoingReceipts rotation
            , movePayee = payee
            }
        , rotation
        )

{- | A planned rotation with only as much of its evidence as is asked of it. The export is judged whole before this, so
a refusal is of everything it carries; each signature or receipt costs the transaction memory, and one the thresholds
do not need is left out. The controller signatures kept satisfy the committed threshold and the event's own together,
the receipts kept reach the event's witness threshold, and of the predecessor's receipts, already distinct and
verified, only as many as the registry's fault bound asks for.
-}
onlyAsked :: Maybe Natural -> KeyStateView -> StreamEvent -> RotationExport -> RotationExport
onlyAsked bound old event offered =
    offered
        { rotationEvidence = (rotationEvidence offered){aeWitReceipts = receipts}
        , rotationEventSignatures = streamSignatures event{streamControllerSignatures = signatures}
        , rotationOutgoingReceipts = maybe id outgoing bound (rotationOutgoingReceipts offered)
        }
  where
    next = rotationDatum offered
    signatures = fewest (isRight . signingQuorums old next event) (streamControllerSignatures event)
    receipts = fewest (receiptQuorum next (streamRaw event)) (streamReceipts event)
    outgoing faultBound = take (fromInteger (minimumOutgoing faultBound (cdWitnesses old)))

{- | Elements of a list that still satisfy a rule the whole list satisfies, none of which can be dropped. The rule must
not be unmet by adding an element. Elements are tried from the last, so the earlier ones are kept.
-}
fewest :: ([a] -> Bool) -> [a] -> [a]
fewest holds = go [] . reverse
  where
    go later [] = later
    go later (x : earlier)
        | holds (reverse earlier <> later) = go later earlier
        | otherwise = go (x : later) earlier

advanceRegistration ::
    RegistryRuntime ->
    (AdvanceEvent -> IO ()) ->
    AdvanceRequest ->
    IO (Either AdvanceFailure Advanced)
advanceRegistration rt report request = do
    claimRead <- newIORef False
    ran <- spendByRotation (writeIORef claimRead . underClaim) id planned rt report request
    overClaim <- readIORef claimRead
    pure (bimap (failed overClaim) rotationSpentAdvanced ran)
  where
    planned = advancePlan (riMaxEquivocators (advanceIdentity request)) (advanceExport request)
    underClaim out = case inlineDatumOf out >>= recordedDatumFromData of
        Just CheckpointClaimedDatum{} -> True
        _ -> False
    failed overClaim failure
        | overClaim = AdvanceOverClaim stopped
        | otherwise = either AdvanceRefused AdvanceTransaction stopped
      where
        stopped = case failure of
            SpendRefused refusal -> Left refusal
            SpendTransaction transaction -> Right transaction

{- | What the checkpoint's datum says of an advance, before its history is read, and then the plan of the move: a
suspended checkpoint is lifted and not advanced, and over a claim the rotation has to be one that refutes it under the
registry's rule.
-}
advancePlan :: Maybe Natural -> ByteString -> RefutationRule -> RotationPlan AdvanceRefusal
advancePlan bound export rule spent@(spentIn, spentOut) =
    case inlineDatumOf spentOut >>= recordedDatumFromData of
        Just (CheckpointSuspendedDatum _ (RecordedRotation sn _)) -> Left (CheckpointSuspended spentIn sn)
        recorded -> Right $ \writer payee -> do
            (move, rotation) <- planAdvanceFor bound export writer payee spent
            refuting <- case recorded of
                Just (CheckpointClaimedDatum _ claim) ->
                    Just . (,) claim <$> first RefutationRefused (refutationUnder rule claim rotation)
                _ -> pure Nothing
            pure (move, rotation, refuting)

-- | The open claim a move refutes and the spend it refutes it by; 'Nothing' for a move that refutes none.
type Refuting = Maybe (SuspensionClaim, RefutationBy)

{- | How a move of a checkpoint by a rotation is planned once its output is known: what the output itself refuses is
said first, and only then is the move made, from the events that wrote the checkpoint and the address it pays.
-}
type RotationPlan refusal =
    (TxIn, TxOut ConwayEra) -> Either refusal ([ByteString] -> Addr -> Either refusal (CheckpointMove, RotationExport, Refuting))

-- | Why a spend of a checkpoint by a rotation did not settle.
data SpendFailure refusal
    = SpendRefused !refusal
    | SpendTransaction !SubmitError
    deriving stock (Eq, Show)

-- | A spend that settled, with the terms of its registry.
data RotationSpent = RotationSpent
    { rotationSpentAdvanced :: !Advanced
    , rotationSpentTerms :: !RegistryTerms
    }

{- | Spend the checkpoint of the request's identifier by a rotation of its export: load the registry, find the
checkpoint, plan the move, and submit it. The first argument is told of the output found, as soon as it is; the second
says a refusal the run itself makes in the caller's words. The plan is given the registry's rule for refuting a claim.
-}
spendByRotation ::
    (Show refusal) =>
    (TxOut ConwayEra -> IO ()) ->
    (AdvanceRefusal -> refusal) ->
    (RefutationRule -> RotationPlan refusal) ->
    RegistryRuntime ->
    (AdvanceEvent -> IO ()) ->
    AdvanceRequest ->
    IO (Either (SpendFailure refusal) RotationSpent)
spendByRotation found refusing plan rt report request = do
    attemptRef <- newIORef Nothing
    ran <- tryNode (spending attemptRef found refusing plan rt report request)
    case ran of
        Right result -> pure result
        Left failure -> do
            attempt <- readIORef attemptRef
            pure (Left (SpendTransaction (failureOfAttempt rt attempt failure)))

spending ::
    (Show refusal) =>
    IORef (Maybe Attempt) ->
    (TxOut ConwayEra -> IO ()) ->
    (AdvanceRefusal -> refusal) ->
    (RefutationRule -> RotationPlan refusal) ->
    RegistryRuntime ->
    (AdvanceEvent -> IO ()) ->
    AdvanceRequest ->
    IO (Either (SpendFailure refusal) RotationSpent)
spending attemptRef found refusing plan rt report request = runExceptT $ do
    let refuse = throwE . SpendRefused . refusing
        record = advanceRecord request
    loaded <- reading (loadDeployment rt (advanceBlueprint request) (advanceIdentity request) record) >>= either (refuse . DeploymentRefused) pure
    let deployment = loadedDeployment loaded
        key = TE.encodeUtf8 (advanceAid request)
    (fact, change) <- maybe (refuse NotAttestedRegistry) pure (loadedPolicyReferences loaded)
    let checkpointRef = txInOfReference (scriptOutput (recordCheckpoint record))
    published <- reading (rtOutputs rt (Set.singleton checkpointRef))
    checkpointScript <- maybe (refuse (CheckpointReferenceMissing checkpointRef)) (pure . (,) checkpointRef) (Map.lookup checkpointRef published)
    -- what the chain alone shows: the live checkpoint of the identifier at the checkpoint validator's address
    held <- reading (rtUtxosAt rt (checkpointAddress deployment))
    spent <- maybe (refuse (NoLiveCheckpoint (advanceAid request))) pure (find (holdsActive deployment key . snd) held)
    liftIO (found (snd spent))
    let payee = fromMaybe (advancePayer request) (advancePayee request)
    planned <- either (throwE . SpendRefused) pure (plan (deploymentRefutation deployment) spent)
    writer <- reading (advanceWriter request (fst spent)) >>= either (refuse . WriterEvidenceMissing (fst spent)) pure
    (move, rotation, refuting) <- either (throwE . SpendRefused) pure (planned writer payee)
    refutes <- case refuting of
        Nothing -> pure Nothing
        Just (claim, _) ->
            maybe (refuse (CheckpointNotLive (fst spent))) (pure . Just) (refutedBy (deploymentTerms deployment) claim)
    let spendBy = case refuting of
            Just (_, ByALower) -> refuteEarlierAttestedUntil
            _ -> advanceAttestedUntil
    liftIO . report $
        AdvanceSpending
            { eventSpent = fst spent
            , eventSequence = sequenceOf spent
            , eventNextSequence = cdNativeSn (rotationDatum rotation)
            , eventRefutes = refutes
            }
    let references = AttestedReferences checkpointScript fact change (Just (referenceConfiguration (loadedReferences loaded))) (loadedClaimReference loaded)
    -- an advance whose window closed is built again from the tip, with a window of its own
    advanced <-
        ExceptT . rebuildingStep rt "advance" $ \rt' -> runExceptT $ do
            end <-
                reading (rtValidityEnd rt') >>= \case
                    EndNotSet -> pure Nothing
                    EndAt slot -> pure (Just slot)
                    NoUsableWindow -> refuse (NoValidityWindow (fst spent))
            withExceptT (SpendTransaction . explainRotationBudget rotation) . ExceptT $
                transactBudgeted rt' (advancePayer request) (recordAttempt (followed report)) $ \params payer budgets ->
                    spendBy end params deployment references payer move Keep budgets
    let txId = transactionId advanced
        successor = TxIn txId (TxIx 0)
    -- the successor is the transaction's first output
    released <- case toList (advanced ^. bodyTxL . outputsTxBodyL) of
        successorOut : _ -> pure (lovelaceOf (snd spent) - lovelaceOf successorOut)
        [] -> error "Registry.Advance: a move without its successor output"
    liftIO . report $ AdvanceSettled{eventTransaction = txId, eventSuccessor = successor, eventFee = feeOf advanced}
    pure
        RotationSpent
            { rotationSpentAdvanced = Advanced{advancedSpent = fst spent, advancedTransaction = txId, advancedSuccessor = successor, advancedReleased = released}
            , rotationSpentTerms = deploymentTerms deployment
            }
  where
    reading action = withExceptT (SpendTransaction . nodeFailure rt) (ExceptT (tryNode action))
    recordAttempt next attempt = writeIORef attemptRef (Just attempt) >> next attempt
    followed reporting attempt = case attempt of
        Attempt txId NotHandedToNode -> reporting (AdvanceSubmitting txId)
        _ -> pure ()
    refutedBy terms claim = do
        claimant <- decodeAddr (scSuspender claim)
        let (donated, share) = refutedSplit (termsClaim (registryCheckpointTerms terms)) claim
        pure (Refuted (scSn claim) (scStake claim) donated share claimant)
    lovelaceOf out = let Coin lovelace = out ^. coinTxOutL in lovelace
    sequenceOf (_, out) = maybe 0 cdNativeSn (inlineDatumOf out >>= recordedDatumFromData >>= datumKeyState . V2 . recordedLive)

{- | A failure to submit a move by a rotation, saying, when the transaction is over its memory and the rotation's
thresholds have longer denominators than the registry is stated for, the digits and the bytes of the threshold as signed.
-}
explainRotationBudget :: RotationExport -> SubmitError -> SubmitError
explainRotationBudget rotation = explainBudget rotationDenominatorLimit digits signedBytes
  where
    next = rotationDatum rotation
    digits = max (largestDenominatorDigits (cdCurThreshold next)) (largestDenominatorDigits (cdNextThreshold next))
    signedBytes = longestThresholdText (aeEventBytes (rotationEvidence rotation))

-- | Whether an output holds the active token of a key in the registry.
holdsActive :: RegistryDeployment -> ByteString -> TxOut ConwayEra -> Bool
holdsActive deployment key out = case out ^. valueTxOutL of
    MaryValue _ (MultiAsset assets) ->
        (Map.lookup (statePolicyId deployment) assets >>= Map.lookup name) == Just 1
  where
    name = AssetName (SBS.toShort (activeTokenName (scriptsRegistry (deploymentScripts deployment)) key))

-- | Which evidence of the event that wrote a live checkpoint the chain does not show.
data WriterMissing
    = -- | the provider shows no transaction that produced the output, or no history at all
      NoProducingTransaction !String
    | -- | the producing transaction is shown and does not carry the signed bytes of the event
      WriterEvidenceAbsent !String
    | -- | the walk from the registration to the live checkpoint stops at a transaction it cannot follow: nothing is said of the bytes it did not look for
      WriterHistoryUnfollowed !String
    | -- | the provider could not be reached, or failed at its backend, on a read of a history: the answer it replaces is kept inside, since nothing is said of what the chain shows
      WriterProviderDown !WriterMissing
    deriving stock (Eq, Show)

-- | What a missing writer says, without the words of its kind.
missingText :: WriterMissing -> String
missingText = \case
    NoProducingTransaction why -> why
    WriterEvidenceAbsent why -> why
    WriterHistoryUnfollowed why -> why
    WriterProviderDown inner -> missingText inner

renderWriterMissing :: WriterMissing -> String
renderWriterMissing = renderWriterMissingOver "live checkpoint"

renderWriterMissingOver :: String -> WriterMissing -> String
renderWriterMissingOver checkpoint = \case
    NoProducingTransaction why -> "no producing transaction found: " <> why
    WriterEvidenceAbsent why -> "the signed bytes of the writing event are absent: " <> why
    WriterHistoryUnfollowed why -> "the history from the registration to the " <> checkpoint <> " cannot be followed: " <> why
    WriterProviderDown inner -> "the provider could not be read: " <> missingText inner
