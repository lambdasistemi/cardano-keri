{- |
Module      : Cardano.KERI.AID.Checkpoint.Suspension
Description : The datums of claimed and suspended checkpoints

The wire codec of the version 3 checkpoint datum (Lean
@CardanoKeri.CheckpointSuspensionDatum@), the Haskell mirror of the Aiken
@write_suspension@ and @read_recorded@:

@
CheckpointDatum = V2 CheckpointDatumV2  -- Constr 1: a checkpoint with nothing recorded
                | V3 SuspensionForm     -- Constr 2
SuspensionForm
  = Claimed   -- Constr 0: { live, claim }
  | Suspended -- Constr 1: { live, rotation }
claim    -- Constr 0: { suspender, sn, digest, opened_at, stake }
rotation -- Constr 0: { sn, digest }
@

@live@ is the version 2 @CheckpointLive@ record; a convicted datum in its place is
refused. 'checkpointDatumFromData' of "Cardano.KERI.AID.Checkpoint.Datum"
reads version 2 only, so a reader of it refuses both forms.
-}
module Cardano.KERI.AID.Checkpoint.Suspension (
    SuspensionClaim (..),
    RecordedRotation (..),
    RecordedDatum (..),
    recordedDatumToData,
    recordedDatumFromData,
    recordedLive,
) where

import Cardano.KERI.AID.Checkpoint.Datum (
    CheckpointDatum (..),
    CheckpointDatumV2 (..),
    checkpointDatumFromData,
    checkpointDatumToData,
 )
import Data.ByteString (ByteString)
import PlutusCore.Data (Data (..))
import PlutusTx.Builtins.Internal (BuiltinData (..))
import PlutusTx.IsData.Class (FromData (..), ToData (..))

-- | The claim a claimed checkpoint carries (Lean @Claim@).
data SuspensionClaim = SuspensionClaim
    { scSuspender :: !ByteString
    -- ^ ledger bytes of the claimant's address
    , scSn :: !Integer
    -- ^ sequence number of the claimed rotation
    , scDigest :: !ByteString
    -- ^ digest of the claimed rotation's event bytes
    , scOpenedAt :: !Integer
    -- ^ exclusive upper validity bound of the claim, POSIX milliseconds
    , scStake :: !Integer
    -- ^ lovelace the claimant posted
    }
    deriving stock (Show, Eq)

-- | The rotation a suspended checkpoint was settled on (Lean @Rotation@).
data RecordedRotation = RecordedRotation
    { rrSn :: !Integer
    , rrDigest :: !ByteString
    }
    deriving stock (Show, Eq)

-- | Every form of a checkpoint datum.
data RecordedDatum
    = -- | version 2, live or convicted
      NoRecordDatum !CheckpointDatumV2
    | -- | a live checkpoint under an open claim
      CheckpointClaimedDatum !CheckpointDatumV2 !SuspensionClaim
    | -- | a live checkpoint whose claim settled
      CheckpointSuspendedDatum !CheckpointDatumV2 !RecordedRotation
    deriving stock (Show, Eq)

-- | The checkpoint facts a datum carries, whatever it records beside them.
recordedLive :: RecordedDatum -> CheckpointDatumV2
recordedLive = \case
    NoRecordDatum facts -> facts
    CheckpointClaimedDatum facts _ -> facts
    CheckpointSuspendedDatum facts _ -> facts

claimData :: SuspensionClaim -> Data
claimData SuspensionClaim{..} =
    Constr 0 [B scSuspender, I scSn, B scDigest, I scOpenedAt, I scStake]

rotationData :: RecordedRotation -> Data
rotationData RecordedRotation{..} = Constr 0 [I rrSn, B rrDigest]

-- | The inline datum of a checkpoint.
recordedDatumToData :: RecordedDatum -> Data
recordedDatumToData = \case
    NoRecordDatum facts -> checkpointDatumToData (V2 facts)
    CheckpointClaimedDatum facts claim -> Constr 2 [Constr 0 [liveData facts, claimData claim]]
    CheckpointSuspendedDatum facts rotation -> Constr 2 [Constr 1 [liveData facts, rotationData rotation]]
  where
    liveData facts = let BuiltinData d = toBuiltinData facts in d

{- | Read any checkpoint datum; 'Nothing' for every other shape, and for a
claimed or suspended datum with a negative sequence number, epoch, birth slot,
opening time or stake, which no step writes (the Lean layout holds them as
naturals).
-}
recordedDatumFromData :: Data -> Maybe RecordedDatum
recordedDatumFromData = \case
    Constr 2 [Constr 0 [facts, Constr 0 [B scSuspender, I scSn, B scDigest, I scOpenedAt, I scStake]]]
        | all (>= 0) [scSn, scOpenedAt, scStake] ->
            flip CheckpointClaimedDatum SuspensionClaim{..} <$> liveFacts facts
    Constr 2 [Constr 1 [facts, Constr 0 [I rrSn, B rrDigest]]]
        | rrSn >= 0 ->
            flip CheckpointSuspendedDatum RecordedRotation{..} <$> liveFacts facts
    other -> (\(V2 facts) -> NoRecordDatum facts) <$> checkpointDatumFromData other
  where
    liveFacts d = case fromBuiltinData (BuiltinData d) of
        Just facts@CheckpointLive{..}
            | all (>= 0) [lvSn, lvEpoch, lvBornAt] -> Just facts
        _ -> Nothing
