{-# LANGUAGE LambdaCase #-}

{- |
Module      : Cardano.KERI.Deployment.Registry.ClaimRule
Description : Which rotation refutes an open claim on the contracts of today

The rule of the contracts of today, and narrower than the model's, which lets every rotation the registry could follow
without the claim refute it (https://github.com/lambdasistemi/cardano-keri/issues/997). It belongs, with its two
refusals, to registries on today's contracts; a registry on later ones needs its own. Nothing else knows it.

The checkpoint validator takes the ordinary advance over a claim only to the claimed sequence number, and the change
policy asks the event at that number to have the claimed digest. The validator takes the earlier refutation only to a
lower number, and the rotation predicate only to one later than the checkpoint's, which the export's reader has
already asked.
-}
module Cardano.KERI.Deployment.Registry.ClaimRule (
    RefutationBy (..),
    ClaimRefusal (..),
    refutationToday,
    refutedByToday,
    renderClaimRefusal,
) where

import Cardano.KERI.AID.Checkpoint.Advance (AdvanceEvidence (..))
import Cardano.KERI.AID.Checkpoint.Datum (KeyStateView (..), blake2b_256)
import Cardano.KERI.AID.Checkpoint.Suspension (SuspensionClaim (..))
import Cardano.KERI.Deployment.KEL (RotationExport (..))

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

-- | The spend by which a rotation, already read over the checkpoint, ends the claim on it, or why none does.
refutationToday :: SuspensionClaim -> RotationExport -> Either ClaimRefusal RefutationBy
refutationToday claim rotation
    | offered > claimed = Left (RotationPastTheClaim claimed offered)
    | offered < claimed = Right ByALower
    | blake2b_256 (aeEventBytes (rotationEvidence rotation)) == scDigest claim = Right ByTheClaimed
    | otherwise = Left (ClaimForAnotherRotation claimed)
  where
    claimed = scSn claim
    offered = cdNativeSn (rotationDatum rotation)

-- | What refutes a claim, as the question of a claim says it.
refutedByToday :: String
refutedByToday = "the claimed rotation, or one with a lower sequence number, refutes it once it has the receipts an advance asks for"

renderClaimRefusal :: ClaimRefusal -> String
renderClaimRefusal = \case
    RotationPastTheClaim claimed offered ->
        "rotation-past-the-claim: a claim is open for the rotation to sequence number "
            <> show claimed
            <> ", and this registry accepts no rotation past it; yours is to "
            <> show offered
    ClaimForAnotherRotation claimed ->
        "rotation-is-another: a claim is open for another rotation to sequence number "
            <> show claimed
            <> ", and this registry accepts only that one, or one with a lower number"
