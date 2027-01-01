{-# LANGUAGE LambdaCase #-}

{- |
Module      : Cardano.KERI.Deployment.Registry.ClaimRule
Description : Which rotation refutes an open claim

The rule is the registry's: its deployment reads it from the blueprint its contracts come from
('Cardano.KERI.Deployment.Script.RefutationRule'). The model lets every rotation the registry could follow without the
claim refute it, and contracts that do so take the ordinary advance for every one of them.

The contracts of releases 0.10.0 to 0.15.0 are narrower. Their checkpoint validator takes the ordinary advance over a
claim only to the claimed sequence number, and their change policy asks the event at that number to have the claimed
digest. Their validator takes the earlier refutation only to a lower number, and the rotation predicate only to one
later than the checkpoint's, which the export's reader has already asked. The two refusals belong to those registries.
-}
module Cardano.KERI.Deployment.Registry.ClaimRule (
    RefutationBy (..),
    ClaimRefusal (..),
    refutationUnder,
    refutationSaid,
    renderClaimRefusal,
) where

import Cardano.KERI.AID.Checkpoint.Advance (AdvanceEvidence (..))
import Cardano.KERI.AID.Checkpoint.Datum (KeyStateView (..), blake2b_256)
import Cardano.KERI.AID.Checkpoint.Suspension (SuspensionClaim (..))
import Cardano.KERI.Deployment.KEL (RotationExport (..))
import Cardano.KERI.Deployment.Script (RefutationRule (..))

-- | The spend that ends a claim by a rotation.
data RefutationBy
    = -- | the ordinary advance
      ByAdvance
    | -- | the earlier refutation, which only contracts of the earlier rule have, by a rotation of a lower native sequence
      ByALower
    deriving stock (Eq, Show)

-- | Why a registry of the earlier rule accepts no refutation by a rotation.
data ClaimRefusal
    = -- | the native sequence claimed, and the higher one of the rotation
      RotationPastTheClaim !Integer !Integer
    | -- | the native sequence claimed, which the rotation has with another digest
      ClaimForAnotherRotation !Integer
    deriving stock (Eq, Show)

{- | The spend by which a rotation, already read over the checkpoint, ends the claim on it under the registry's rule,
or why none does.
-}
refutationUnder :: RefutationRule -> SuspensionClaim -> RotationExport -> Either ClaimRefusal RefutationBy
refutationUnder AnyAcceptedRotation _ _ = Right ByAdvance
refutationUnder ClaimedRotationOrEarlier claim rotation
    | offered > claimed = Left (RotationPastTheClaim claimed offered)
    | offered < claimed = Right ByALower
    | blake2b_256 (aeEventBytes (rotationEvidence rotation)) == scDigest claim = Right ByAdvance
    | otherwise = Left (ClaimForAnotherRotation claimed)
  where
    claimed = scSn claim
    offered = cdNativeSn (rotationDatum rotation)

-- | What refutes a claim under the rule, as the question of a claim says it.
refutationSaid :: RefutationRule -> String
refutationSaid = \case
    AnyAcceptedRotation -> "any rotation this registry would accept without the claim refutes it, whatever its number, once it has the receipts an advance asks for"
    ClaimedRotationOrEarlier -> "the claimed rotation, or one with a lower sequence number, refutes it once it has the receipts an advance asks for"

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
