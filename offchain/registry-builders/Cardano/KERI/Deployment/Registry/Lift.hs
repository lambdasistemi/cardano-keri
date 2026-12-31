{-# LANGUAGE LambdaCase #-}

{- |
Module      : Cardano.KERI.Deployment.Registry.Lift
Description : Lift a suspension with the rotation it was settled on

A suspended checkpoint records the native sequence and the digest of the rotation it was settled on, and only that
rotation, confirmed by its witnesses, lifts it. Anyone can send the lift, at any time. It moves the checkpoint to the
rotation by the ordinary advance: the payer puts the freeze bond back into the checkpoint, and the payee, the payer
unless another is named, is paid the premium when the checkpoint's pool holds it. Both amounts are the registry's
terms. The claimant keeps what the settlement paid.
-}
module Cardano.KERI.Deployment.Registry.Lift (
    LiftRequest,
    LiftEvent,
    LiftRefusal (..),
    LiftFailure (..),
    Lifted (..),
    planLift,
    liftSuspension,
    renderLiftRefusal,
) where

import Cardano.KERI.AID.Checkpoint.Datum (CheckpointDatumV2 (..))
import Cardano.KERI.AID.Checkpoint.Suspension (RecordedDatum (..), RecordedRotation (..), recordedDatumFromData)
import Cardano.KERI.AID.Reader qualified as Reader
import Cardano.KERI.AID.Release (riMaxEquivocators)
import Cardano.KERI.Deployment.KEL (RotationExport, RotationRefusal (..), RotationSought (..))
import Cardano.KERI.Deployment.Registry (RegistryTerms (..))
import Cardano.KERI.Deployment.Registry.Advance (
    AdvanceEvent,
    AdvanceRefusal (..),
    AdvanceRequest (..),
    Advanced (..),
    RotationPlan,
    RotationSpent (..),
    SpendFailure (..),
    planRotationOver,
    renderMoveRefusal,
    spendByRotation,
 )
import Cardano.KERI.Deployment.Registry.Chain (RegistryRuntime, SubmitError, renderTxIn)
import Cardano.KERI.Deployment.Registry.Transaction.Checkpoint (CheckpointMove)
import Cardano.KERI.Deployment.Script (CheckpointTerms (..))
import Cardano.Ledger.Address (Addr)
import Cardano.Ledger.Api.Tx (bodyTxL)
import Cardano.Ledger.Api.Tx.Body (outputsTxBodyL)
import Cardano.Ledger.Api.Tx.Out (TxOut, coinTxOutL)
import Cardano.Ledger.Coin (Coin (..))
import Cardano.Ledger.Conway (ConwayEra)
import Cardano.Ledger.TxIn (TxId, TxIn)
import Data.Bifunctor (bimap)
import Data.ByteString (ByteString)
import Data.Foldable (toList)
import Data.Text (Text)
import Data.Text qualified as T
import Lens.Micro ((^.))
import Numeric.Natural (Natural)
import Singular.State.Assemble (inlineDatumOf)

-- | What a lift is given: what an advance is given.
type LiftRequest = AdvanceRequest

-- | What a lift reports, in the order it happens: what an advance reports.
type LiftEvent = AdvanceEvent

-- | Why a lift was refused by the command, before anything was built.
data LiftRefusal
    = -- | the identifier and the status of its checkpoint, which is not suspended
      NotSuspended !Text !Text
    | -- | the checkpoint has an open claim
      ClaimOpen !TxIn
    | -- | the export does not hold the settled rotation, of this native sequence
      SettledRotationAbsent !Integer
    | -- | refused as an advance is
      LiftRefused !AdvanceRefusal
    deriving stock (Eq, Show)

data LiftFailure
    = LiftNotBuilt !LiftRefusal
    | LiftTransaction !SubmitError
    deriving stock (Eq, Show)

-- | A lift that settled, with what it put back and what it was paid.
data Lifted = Lifted
    { liftedSpent :: !TxIn
    , liftedTransaction :: !TxId
    , liftedSuccessor :: !TxIn
    , liftedFreezeBond :: !Integer
    -- ^ the freeze bond the payer put back into the checkpoint
    , liftedPremium :: !Integer
    -- ^ what left the checkpoint's pool to the payee: the premium, or nothing
    }
    deriving stock (Eq, Show)

{- | The move of a suspended checkpoint the export's settled rotation makes, or why the checkpoint, or the export,
allows none. The rotation is found by the number and digest the checkpoint records, and asked what an advance asks.
-}
planLift ::
    Maybe Natural ->
    Text ->
    ByteString ->
    [ByteString] ->
    Addr ->
    (TxIn, TxOut ConwayEra) ->
    Either LiftRefusal (CheckpointMove, RotationExport)
planLift bound aid export writer payee spent = do
    planned <- liftPlan bound aid export spent
    (move, rotation, _) <- planned writer payee
    pure (move, rotation)

-- | What the checkpoint's datum says of a lift, before its history is read, and then the plan of the move.
liftPlan :: Maybe Natural -> Text -> ByteString -> RotationPlan LiftRefusal
liftPlan bound aid export spent@(spentIn, spentOut) =
    case inlineDatumOf spentOut >>= recordedDatumFromData of
        Just (CheckpointSuspendedDatum _ (RecordedRotation sn digest)) -> Right $ \writer payee ->
            bimap (ofAdvance sn) refutingNothing (planRotationOver (TheEvent sn digest) bound export writer payee spent)
        Just (CheckpointClaimedDatum _ _) -> Left (ClaimOpen spentIn)
        Just (NoRecordDatum CheckpointLive{}) -> Left (NotSuspended aid (statusOf Reader.CheckpointLive))
        Just (NoRecordDatum CheckpointConvicted{}) -> Left (NotSuspended aid (statusOf Reader.CheckpointConvicted))
        Nothing -> Left (LiftRefused (CheckpointNotLive spentIn))
  where
    refutingNothing (move, rotation) = (move, rotation, Nothing)
    ofAdvance sn = \case
        RotationRefused _ (SoughtRotationAbsent _) -> SettledRotationAbsent sn
        refusal -> LiftRefused refusal

-- | The status command's word for a status.
statusOf :: Reader.Status -> Text
statusOf = T.pack . Reader.statusWord

-- | Lift the suspension of the request's identifier.
liftSuspension :: RegistryRuntime -> (LiftEvent -> IO ()) -> LiftRequest -> IO (Either LiftFailure Lifted)
liftSuspension rt report request = do
    let plan = liftPlan (riMaxEquivocators (advanceIdentity request)) (advanceAid request) (advanceExport request)
    spent <- spendByRotation LiftRefused plan rt report request
    pure $ case spent of
        Left (SpendRefused refusal) -> Left (LiftNotBuilt refusal)
        Left (SpendTransaction failure) -> Left (LiftTransaction failure)
        Right settled -> Right (liftedBy settled)
  where
    liftedBy settled =
        let advanced = rotationSpentAdvanced settled
            bond = termsFreezeBond (registryCheckpointTerms (rotationSpentTerms settled))
         in Lifted
                { liftedSpent = advancedSpent advanced
                , liftedTransaction = advancedTransaction advanced
                , liftedSuccessor = advancedSuccessor advanced
                , liftedFreezeBond = bond
                , liftedPremium = lovelaceOf (rotationSpentFrom settled) + bond - successorLovelace settled
                }
    successorLovelace settled = case toList (rotationSpentBy settled ^. bodyTxL . outputsTxBodyL) of
        successor : _ -> lovelaceOf successor
        [] -> error "Registry.Lift: a lift without its successor output"
    lovelaceOf out = let Coin lovelace = out ^. coinTxOutL in lovelace

renderLiftRefusal :: LiftRefusal -> String
renderLiftRefusal = \case
    NotSuspended aid status -> "not-suspended: there is nothing to lift: the status of " <> T.unpack aid <> " is " <> T.unpack status
    ClaimOpen ref -> "claim-open: a claim is open on checkpoint " <> renderTxIn ref <> " and has not settled; ckeri registry advance refutes it"
    SettledRotationAbsent sn ->
        "rotation-is-another: the export does not hold the settled rotation, to sequence number "
            <> show sn
            <> "; no other rotation lifts the suspension"
    LiftRefused refusal -> renderMoveRefusal "suspended checkpoint" "a lift" refusal
