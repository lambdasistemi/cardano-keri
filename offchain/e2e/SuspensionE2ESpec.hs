{- |
Module      : SuspensionE2ESpec
Description : A checkpoint is claimed, refuted, settled, topped up and lifted on a devnet

A protocol-11 devnet and a registry with a claim window of forty seconds; each example registers identifiers of its own and moves their
checkpoints through the library's builders; the examples of the commands then move them by @ckeri registry advance@ and @ckeri registry lift@.
The examples of the earlier rule of refutation run on a registry deployed from the blueprint of release 0.15.0, on a devnet of its own.
-}
module SuspensionE2ESpec (spec) where

import Test.Hspec

import E2E.Registry.ClaimCommand (claimSettledByAnotherJourney, claimantSettlesAndSignsOutsideJourney, claimantSpendsSettlementJourney)
import E2E.Registry.Suspension (
    anyRotationRefutesJourney,
    claimRefutedJourney,
    convictDuringClaimJourney,
    convictionDevnet,
    earlierAtClaimJourney,
    lateReceiptsJourney,
    releasedSuspensionDevnet,
    reusedKeysJourney,
    suspensionDevnet,
    unfollowableSettlesJourney,
 )
import E2E.Registry.SuspensionCommands (advanceFromAKeyJourney, advanceFromAVaultJourney, liftSignedOutsideJourney)

spec :: Spec
spec = do
    describe "#734 the suspension of a checkpoint on a bonded claim" $
        aroundAll (suspensionDevnet 3_600) $ do
            it
                "refutes a claim by the rotation it claims, before and after its window, paying the refuter and donating to the treasury"
                claimRefutedJourney
            it
                "settles a claim of a rotation the witnesses never confirmed, after its window and not before"
                unfollowableSettlesJourney
            it
                "lifts a suspension by the late receipts of the rotation it settled on, topping up a claimed and a suspended checkpoint on the way"
                lateReceiptsJourney
            it
                "refutes a claim numbered below, at and above the controller's next rotation by its ordinary advance, and not a settled one"
                anyRotationRefutesJourney
            it
                "refutes a claim with ckeri registry advance from a key file, and advances by the next rotation after it"
                advanceFromAKeyJourney
            it
                "refutes a claim of the second rotation by the first with ckeri registry advance from a signing-key vault"
                advanceFromAVaultJourney
            it
                "lifts a suspension with ckeri registry lift as a bundle that ckeri wallet signs and submits"
                liftSignedOutsideJourney
            it
                "opens a claim with ckeri registry claim and settles it with ckeri registry settle from another wallet, which is refused while the window is open"
                claimSettledByAnotherJourney
            it
                "claims from a vault and as a signed bundle, and the claimant settles its own claim each way, under the rules of the registry"
                claimantSettlesAndSignsOutsideJourney
            it
                "claims again from what a settlement paid a wallet that could not have claimed without it"
                claimantSpendsSettlementJourney
    describe "#734 the suspension of a checkpoint on a bonded claim, on a registry of release 0.15.0" $
        aroundAll (releasedSuspensionDevnet 3_600) $ do
            it
                "refutes a claim by an earlier rotation that reuses the next keys, and not a settled one"
                reusedKeysJourney
            it
                "refuses a refutation by the claimed rotation as an earlier one, and by a rotation above it either way, at the checkpoint's script alone"
                earlierAtClaimJourney
    -- the conviction story's registry, with a claim open on the checkpoint it convicts
    describe "#734 the suspension of a checkpoint on a bonded claim, and a conviction" $
        around convictionDevnet $
            it
                "convicts a checkpoint under a claim, returning the stake to the claimant and refusing the rotation it claims as evidence"
                convictDuringClaimJourney
