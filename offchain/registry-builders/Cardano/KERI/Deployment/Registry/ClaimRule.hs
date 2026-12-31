{- |
Module      : Cardano.KERI.Deployment.Registry.ClaimRule
Description : Which rotation refutes an open claim on the contracts of today
-}
module Cardano.KERI.Deployment.Registry.ClaimRule (
    RefutationBy (..),
    ClaimRefusal (..),
    refutationToday,
    renderClaimRefusal,
) where

import Cardano.KERI.AID.Checkpoint.Suspension (SuspensionClaim)
import Cardano.KERI.Deployment.KEL (RotationExport)

-- | The spend that ends a claim by a rotation.
data RefutationBy
    = -- | the ordinary advance, by the claimed rotation itself
      ByTheClaimed
    | -- | the earlier refutation, by a rotation of a lower native sequence
      ByALower
    deriving stock (Eq, Show)

-- | Why the contracts of today accept no refutation by a rotation.
data ClaimRefusal
    = -- | the native sequence claimed, and the higher one of the rotation
      RotationPastTheClaim !Integer !Integer
    | -- | the native sequence claimed, which the rotation has with another digest
      ClaimForAnotherRotation !Integer
    deriving stock (Eq, Show)

refutationToday :: SuspensionClaim -> RotationExport -> Either ClaimRefusal RefutationBy
refutationToday _ _ = Right ByTheClaimed

renderClaimRefusal :: ClaimRefusal -> String
renderClaimRefusal _ = ""
