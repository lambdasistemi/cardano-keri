{- |
Module      : Cardano.KERI.Deployment.Registry.Claim
Description : open a claim that a checkpoint misses a later rotation

A claim records a rotation the registry cannot follow, because the rotation lacks receipts, and locks the registry's
stake. The claimant's address, the rotation's number and digest, the end of the claim's validity and the stake are
written in the checkpoint's datum.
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

import Cardano.KERI.AID.Checkpoint.Datum (CheckpointDatumV2)
import Cardano.KERI.AID.Release (ClaimTerms, ReleaseIdentity)
import Cardano.KERI.Deployment.KEL (ReceiptsFound, RotationExport, RotationRefusal)
import Cardano.KERI.Deployment.Registry (RegistryTerms)
import Cardano.KERI.Deployment.Registry.Advance (WriterMissing)
import Cardano.KERI.Deployment.Registry.Chain (Refusal, RegistryRuntime, SubmitError)
import Cardano.KERI.Deployment.Registry.Files (ReferenceRecord)
import Cardano.KERI.Deployment.Registry.Transaction.Checkpoint (CheckpointMove)
import Cardano.KERI.Deployment.Script (Blueprint)
import Cardano.Ledger.Address (Addr)
import Cardano.Ledger.Api.Tx.Out (TxOut)
import Cardano.Ledger.Conway (ConwayEra)
import Cardano.Ledger.TxIn (TxId, TxIn)
import Data.ByteString (ByteString)
import Data.Text (Text)
import PlutusCore.Data qualified as PLC

-- | What a claim is given.
data ClaimRequest = ClaimRequest
    { claimBlueprint :: !Blueprint
    , claimIdentity :: !ReleaseIdentity
    , claimRecord :: !ReferenceRecord
    , claimAid :: !Text
    , claimExport :: !ByteString
    , claimWriter :: TxIn -> IO (Either WriterMissing [ByteString])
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
    }
    deriving stock (Eq, Show)

-- | What a claim reports, in the order it happens.
data ClaimEvent
    = ClaimOpening
        { eventSpent :: !TxIn
        , eventSequence :: !Integer
        , eventClaimedSequence :: !Integer
        , eventStake :: !Integer
        }
    | ClaimSubmitting {eventTransaction :: !TxId}
    | ClaimSettledOnChain
        { eventTransaction :: !TxId
        , eventSuccessor :: !TxIn
        , eventFee :: !Integer
        , eventSettleFromMs :: !Integer
        }
    deriving stock (Eq, Show)

-- | Why a claim was refused before anything was built.
data ClaimRefusal
    = ClaimDeploymentRefused !Refusal
    | ClaimNotAttested
    | ClaimPolicyMissing
    | ClaimReferenceMissing !TxIn
    | ClaimNoCheckpoint !Text
    | ClaimNotLive !TxIn
    | -- | the checkpoint and the time its open claim can be settled from, POSIX milliseconds
      AlreadyClaimed !TxIn !Integer
    | -- | the checkpoint and the sequence number of the rotation it was settled on
      AlreadySuspended !TxIn !Integer
    | FrozenCheckpoint !TxIn
    | ClaimWriterMissing !TxIn !WriterMissing
    | ClaimRotationRefused !TxIn !RotationRefusal
    | ClaimantNotPayable !Addr
    | ClaimNoWindow !TxIn
    | ClaimMoveRefused !String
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
    RegistryTerms -> ByteString -> [ByteString] -> Addr -> (TxIn, TxOut ConwayEra) -> Either ClaimRefusal ClaimPlan
planClaim _ _ _ _ _ = Left (ClaimMoveRefused "unwritten")

{- | The move of a claim by this claimant whose validity ends at this time, POSIX milliseconds, and the live datum an
advance to the claimed rotation would write.
-}
claimMoveAt :: ClaimPlan -> Addr -> Integer -> Either ClaimRefusal (CheckpointMove, PLC.Data)
claimMoveAt _ _ _ = Left (ClaimMoveRefused "unwritten")

-- | Open a claim on the checkpoint of the request's identifier, once the question about its plan is answered yes.
openClaim :: RegistryRuntime -> (ClaimPlan -> IO Bool) -> (ClaimEvent -> IO ()) -> ClaimRequest -> IO (Either ClaimFailure Claimed)
openClaim _ _ _ _ = pure (Left (ClaimNotBuilt (ClaimMoveRefused "unwritten")))

-- | The text of a refusal, its times and addresses written by the functions given.
renderClaimRefusal :: (Integer -> String) -> (Addr -> String) -> ClaimRefusal -> String
renderClaimRefusal _ _ _ = ""
