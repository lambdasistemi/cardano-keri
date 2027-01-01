{-# LANGUAGE OverloadedStrings #-}

{- |
Module      : Cardano.KERI.Deployment.RegistryClaimRuleSpec
Description : which rotation refutes an open claim on the contracts of today

The table of the rule over one rotation of sequence number 2, one claim to a row. The rows are the conditions of
the checkpoint validator and its change policy, and the ledger is asked the same of them in
"Cardano.KERI.Deployment.RegistrySuspensionEvaluationSpec".
-}
module Cardano.KERI.Deployment.RegistryClaimRuleSpec (spec) where

import Cardano.KERI.AID.Checkpoint.Datum (blake2b_256)
import Cardano.KERI.AID.Checkpoint.Suspension (SuspensionClaim (..))
import Cardano.KERI.Deployment.KEL (InceptionExport (..), RotationExport, parseInceptionExport, rotationOverWriter)
import Cardano.KERI.Deployment.KelFixtures (madeEvent, stream)
import Cardano.KERI.Deployment.Registry.ClaimRule
import Cardano.KERI.Deployment.RegistryAdvanceSpec (base, rotates, writtenBy)
import Control.Monad (forM_)
import Data.ByteString (ByteString)
import Data.ByteString qualified as BS
import Test.Hspec

-- | The rotation of sequence number 2 the rows are asked of, and the digest of its event bytes.
offered :: IO (RotationExport, ByteString)
offered = do
    let rotated = rotates base 2 [0x20, 0x21] [0x20, 0x21] [0x30 .. 0x34]
    live <- either fail (pure . inceptionDatum) (parseInceptionExport (stream [base]))
    export <- either (fail . show) pure (rotationOverWriter live (writtenBy [base]) (stream [base, rotated]))
    pure (export, blake2b_256 (madeEvent rotated))

claiming :: Integer -> ByteString -> SuspensionClaim
claiming sn digest = SuspensionClaim{scSuspender = BS.replicate 29 0x61, scSn = sn, scDigest = digest, scOpenedAt = 1, scStake = 22_000_000}

spec :: Spec
spec = describe "#997 the rule of the contracts of today: which rotation refutes an open claim" $ do
    it "names the redeemer, or why there is none, for each claim over a rotation of sequence number 2" $ do
        (export, digest) <- offered
        let other = BS.replicate 32 0x62
            rows =
                [ ("the rotation claimed: its number and its digest", claiming 2 digest, Right ByTheClaimed)
                , ("a rotation below the one claimed", claiming 3 other, Right ByALower)
                , ("a rotation below the one claimed, the claim holding its digest", claiming 5 digest, Right ByALower)
                , ("another rotation of the number claimed", claiming 2 other, Left (ClaimForAnotherRotation 2))
                , ("a rotation past the one claimed", claiming 1 other, Left (RotationPastTheClaim 1 2))
                , ("a rotation past the one claimed, the claim holding its digest", claiming 1 digest, Left (RotationPastTheClaim 1 2))
                ]
        forM_ rows $ \(row, claim, verdict) -> (row :: String, refutationToday claim export) `shouldBe` (row, verdict)
    it "says which rotation refutes, in the words the claim is asked with" $
        refutedByToday `shouldBe` "the claimed rotation, or one with a lower sequence number, refutes it once it has the receipts an advance asks for"
    it "says why there is none" $ do
        renderClaimRefusal (RotationPastTheClaim 1 2)
            `shouldBe` "rotation-past-the-claim: a claim is open for the rotation to sequence number 1, and this registry accepts no rotation past it; yours is to 2"
        renderClaimRefusal (ClaimForAnotherRotation 2)
            `shouldBe` "rotation-is-another: a claim is open for another rotation to sequence number 2, and this registry accepts only that one, or one with a lower number"
