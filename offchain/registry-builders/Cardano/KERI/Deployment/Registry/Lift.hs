{- |
Module      : Cardano.KERI.Deployment.Registry.Lift
Description : Lift a suspension with the rotation it was settled on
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

import Cardano.KERI.Deployment.KEL (RotationExport)
import Cardano.KERI.Deployment.Registry.Advance (AdvanceEvent, AdvanceRefusal (..), AdvanceRequest)
import Cardano.KERI.Deployment.Registry.Chain (RegistryRuntime, SubmitError)
import Cardano.KERI.Deployment.Registry.Transaction.Checkpoint (CheckpointMove)
import Cardano.Ledger.Address (Addr)
import Cardano.Ledger.Api.Tx.Out (TxOut)
import Cardano.Ledger.Conway (ConwayEra)
import Cardano.Ledger.TxIn (TxId, TxIn)
import Data.ByteString (ByteString)
import Data.Text (Text)
import Numeric.Natural (Natural)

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
    , liftedPremium :: !Integer
    }
    deriving stock (Eq, Show)

planLift :: Maybe Natural -> Text -> ByteString -> [ByteString] -> Addr -> (TxIn, TxOut ConwayEra) -> Either LiftRefusal (CheckpointMove, RotationExport)
planLift _ _ _ _ _ _ = Left (LiftRefused (MoveRefused "not written"))

liftSuspension :: RegistryRuntime -> (LiftEvent -> IO ()) -> LiftRequest -> IO (Either LiftFailure Lifted)
liftSuspension _ _ _ = pure (Left (LiftNotBuilt (LiftRefused (MoveRefused "not written"))))

renderLiftRefusal :: LiftRefusal -> String
renderLiftRefusal _ = ""
