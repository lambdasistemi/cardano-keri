{- |
Module      : ReferenceInputMarginsE2ESpec
Description : #699 measurement: the margins of a rotation and a freeze with one more reference input

A measurement, not a guarantee: nothing is asserted about how much a transaction costs. The attested generation's rotation and freeze are
built as the product builds them on a protocol-11 local devnet, evaluated by the node, rebuilt with one more reference input (a registry
record holding a marker token and an inline datum) and with a minimal lookup script that finds that record, and the sizes and the units of
every redeemer are printed against the limits the node states. It is not part of the hosted run: the runner @e2e-reference-input-margins@
runs it, and the shard-coverage check lists it as excluded.
-}
module ReferenceInputMarginsE2ESpec (spec) where

import Test.Hspec

import CheckpointTxBuilder (
    referenceInputMarginsFreeze,
    referenceInputMarginsRotationFixture,
    referenceInputMarginsRotationLargest,
    stagedProtectedCheckpointDevnet,
 )

spec :: Spec
spec = describe "#699 measurement: the margins of a rotation and a freeze with one more reference input" $ do
    around stagedProtectedCheckpointDevnet $
        it
            "the rotation of the story fixture: today, with the registry record as one more reference input, and with the lookup"
            referenceInputMarginsRotationFixture
    around stagedProtectedCheckpointDevnet $
        it
            "the largest rotation that fits at the submission's margin: today, with the registry record as one more reference input, and with the lookup"
            referenceInputMarginsRotationLargest
    around stagedProtectedCheckpointDevnet $
        it
            "the freeze of the story fixture: today, with the registry record as one more reference input, and with the lookup"
            referenceInputMarginsFreeze
