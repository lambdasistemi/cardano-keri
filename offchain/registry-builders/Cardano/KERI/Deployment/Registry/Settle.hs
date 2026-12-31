{- |
Module      : Cardano.KERI.Deployment.Registry.Settle
Description : settle a claim nobody refuted in the registry's window

A settlement suspends the checkpoint on the claimed rotation and pays the claimant the stake and the freeze bond.
Anyone can pay for it, once the window has passed since the end of the claim's validity.
-}
module Cardano.KERI.Deployment.Registry.Settle (
    SettleRequest (..),
    SettlePlan (..),
    SettleEvent (..),
    SettleRefusal (..),
    SettleFailure (..),
    Settled (..),
    planSettle,
    settleClaim,
    renderSettleRefusal,
) where

import Cardano.KERI.AID.Checkpoint.Suspension (SuspensionClaim)
import Cardano.KERI.AID.Release (ReleaseIdentity)
import Cardano.KERI.Deployment.Registry (RegistryTerms)
import Cardano.KERI.Deployment.Registry.Chain (Refusal, RegistryRuntime, SubmitError)
import Cardano.KERI.Deployment.Registry.Files (ReferenceRecord)
import Cardano.KERI.Deployment.Registry.Transaction.Checkpoint (CheckpointMove)
import Cardano.KERI.Deployment.Script (Blueprint)
import Cardano.Ledger.Address (Addr)
import Cardano.Ledger.Api.Tx.Out (TxOut)
import Cardano.Ledger.Conway (ConwayEra)
import Cardano.Ledger.TxIn (TxId, TxIn)
import Data.Text (Text)

-- | What a settlement is given.
data SettleRequest = SettleRequest
    { settleBlueprint :: !Blueprint
    , settleIdentity :: !ReleaseIdentity
    , settleRecord :: !ReferenceRecord
    , settleAid :: !Text
    , settlePayer :: !Addr
    -- ^ pays the fee; the claim says who is paid
    }

-- | What a settlement will do, for the question.
data SettlePlan = SettlePlan
    { settleSpent :: !(TxIn, TxOut ConwayEra)
    , settleClaimed :: !SuspensionClaim
    , settleFromMs :: !Integer
    -- ^ the claim can be settled from this time, POSIX milliseconds
    , settlePaid :: !Integer
    -- ^ lovelace the claimant is paid: the freeze bond and the stake
    , settleMove :: !CheckpointMove
    }

-- | What a settlement reports, in the order it happens.
data SettleEvent
    = SettleSpending
        { eventSpent :: !TxIn
        , eventClaimedSequence :: !Integer
        , eventPaid :: !Integer
        }
    | SettleSubmitting {eventTransaction :: !TxId}
    | SettleSettledOnChain
        { eventTransaction :: !TxId
        , eventSuccessor :: !TxIn
        , eventFee :: !Integer
        }
    deriving stock (Eq, Show)

-- | Why a settlement was refused before anything was built.
data SettleRefusal
    = SettleDeploymentRefused !Refusal
    | SettleNotAttested
    | SettleReferenceMissing !TxIn
    | SettleNoCheckpoint !Text
    | SettleNotLive !TxIn
    | -- | the identifier and the status of its checkpoint, which has no open claim
      NoOpenClaim !Text !Text
    | -- | the window has not passed: when it does, and the time of the tip, POSIX milliseconds
      WindowOpen {openUntilMs :: !Integer, openTipMs :: !Integer}
    | SettleNoWindow !TxIn
    deriving stock (Eq, Show)

data SettleFailure
    = SettleNotBuilt !SettleRefusal
    | -- | the question was answered no
      SettleDeclined
    | SettleTransaction !SubmitError
    deriving stock (Eq, Show)

-- | A settlement that is on the chain.
data Settled = Settled
    { settledSpent :: !TxIn
    , settledTransaction :: !TxId
    , settledSuccessor :: !TxIn
    , settledPaid :: !Integer
    }
    deriving stock (Eq, Show)

-- | What a settlement of the checkpoint's claim would do, or why there is nothing to settle.
planSettle :: RegistryTerms -> Text -> (TxIn, TxOut ConwayEra) -> Either SettleRefusal SettlePlan
planSettle _ _ _ = Left (SettleNoCheckpoint "unwritten")

-- | Settle the claim of the request's identifier, once the question about its plan is answered yes.
settleClaim :: RegistryRuntime -> (SettlePlan -> IO Bool) -> (SettleEvent -> IO ()) -> SettleRequest -> IO (Either SettleFailure Settled)
settleClaim _ _ _ _ = pure (Left (SettleNotBuilt (SettleNoCheckpoint "unwritten")))

-- | The text of a refusal, a length of time and a time written by the functions given.
renderSettleRefusal :: (Integer -> String) -> (Integer -> String) -> SettleRefusal -> String
renderSettleRefusal _ _ _ = ""
