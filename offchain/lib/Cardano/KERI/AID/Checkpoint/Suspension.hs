{- |
Module      : Cardano.KERI.AID.Checkpoint.Suspension
Description : The datums of claimed and suspended checkpoints

The wire codec of the version 3 checkpoint datum (Lean
@CardanoKeri.CheckpointSuspensionDatum@), the Haskell mirror of the Aiken
@write_suspension@ and @read_recorded@:

@
CheckpointDatum = V2 CheckpointDatumV2  -- Constr 1: an ordinary checkpoint
                | V3 SuspensionForm     -- Constr 2
SuspensionForm
  = Claimed   -- Constr 0: { live, claim }
  | Suspended -- Constr 1: { live, rotation }
claim    -- Constr 0: { suspender, sn, digest, opened_at, stake }
rotation -- Constr 0: { sn, digest }
@

@live@ is the version 2 @Live@ record; a pending termination in its place is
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
    = -- | version 2, live or pending termination
      OrdinaryDatum !CheckpointDatumV2
    | -- | a live checkpoint under an open claim
      ClaimedDatum !CheckpointDatumV2 !SuspensionClaim
    | -- | a live checkpoint whose claim settled
      SuspendedDatum !CheckpointDatumV2 !RecordedRotation
    deriving stock (Show, Eq)

-- | The checkpoint facts a datum carries, whatever it records beside them.
recordedLive :: RecordedDatum -> CheckpointDatumV2
recordedLive = \case
    OrdinaryDatum facts -> facts
    ClaimedDatum facts _ -> facts
    SuspendedDatum facts _ -> facts

claimData :: SuspensionClaim -> Data
claimData SuspensionClaim{..} =
    Constr 0 [B scSuspender, I scSn, B scDigest, I scOpenedAt, I scStake]

rotationData :: RecordedRotation -> Data
rotationData RecordedRotation{..} = Constr 0 [I rrSn, B rrDigest]

-- | The inline datum of a checkpoint.
recordedDatumToData :: RecordedDatum -> Data
recordedDatumToData = \case
    OrdinaryDatum facts -> checkpointDatumToData (V2 facts)
    ClaimedDatum facts claim -> Constr 2 [Constr 0 [liveData facts, claimData claim]]
    SuspendedDatum facts rotation -> Constr 2 [Constr 1 [liveData facts, rotationData rotation]]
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
            flip ClaimedDatum SuspensionClaim{..} <$> liveFacts facts
    Constr 2 [Constr 1 [facts, Constr 0 [I rrSn, B rrDigest]]]
        | rrSn >= 0 ->
            flip SuspendedDatum RecordedRotation{..} <$> liveFacts facts
    other -> (\(V2 facts) -> OrdinaryDatum facts) <$> checkpointDatumFromData other
  where
    liveFacts d = case fromBuiltinData (BuiltinData d) of
        Just facts@Live{..}
            | all (>= 0) [lvSn, lvEpoch, lvBornAt] -> Just facts
        _ -> Nothing
