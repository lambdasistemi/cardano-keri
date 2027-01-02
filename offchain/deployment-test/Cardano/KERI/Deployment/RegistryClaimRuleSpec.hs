{-# LANGUAGE OverloadedStrings #-}

{- |
Module      : Cardano.KERI.Deployment.RegistryClaimRuleSpec
Description : which rotation refutes an open claim, under the rule of each registry

The table of the two rules over one rotation of sequence number 2, one claim to a row. The rows of the earlier rule are
the conditions of its checkpoint validator and change policy, and the ledger is asked the same of both rules in
"Cardano.KERI.Deployment.RegistrySuspensionEvaluationSpec".
-}
module Cardano.KERI.Deployment.RegistryClaimRuleSpec (spec) where

import Cardano.KERI.AID.Checkpoint.Datum (blake2b_256)
import Cardano.KERI.AID.Checkpoint.Suspension (SuspensionClaim (..))
import Cardano.KERI.Deployment.KEL (InceptionExport (..), RotationExport, parseInceptionExport, rotationOverWriter)
import Cardano.KERI.Deployment.KelFixtures (madeEvent, stream)
import Cardano.KERI.Deployment.Registry.ClaimRule
import Cardano.KERI.Deployment.RegistryAdvanceSpec (base, rotates, writtenBy)
import Cardano.KERI.Deployment.Script (RefutationRule (..))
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
spec = describe "#997 which rotation refutes an open claim, under the rule of the registry" $ do
    it "names for a registry of the earlier rule the redeemer, or why there is none, for each claim over a rotation of sequence number 2" $ do
        (export, digest) <- offered
        let other = BS.replicate 32 0x62
            rows =
                [ ("the rotation claimed: its number and its digest", claiming 2 digest, Right ByAdvance)
                , ("a rotation below the one claimed", claiming 3 other, Right ByALower)
                , ("a rotation below the one claimed, the claim holding its digest", claiming 5 digest, Right ByALower)
                , ("another rotation of the number claimed", claiming 2 other, Left (ClaimForAnotherRotation 2))
                , ("a rotation past the one claimed", claiming 1 other, Left (RotationPastTheClaim 1 2))
                , ("a rotation past the one claimed, the claim holding its digest", claiming 1 digest, Left (RotationPastTheClaim 1 2))
                ]
        forM_ rows $ \(row, claim, verdict) -> (row :: String, refutationUnder ClaimedRotationOrEarlier claim export) `shouldBe` (row, verdict)
    it "names the ordinary advance for every one of those claims on a registry of the contracts of these sources" $ do
        (export, digest) <- offered
        let other = BS.replicate 32 0x62
        forM_ [claiming sn held | sn <- [1, 2, 3, 5], held <- [digest, other]] $ \claim ->
            (scSn claim, refutationUnder AnyAcceptedRotation claim export) `shouldBe` (scSn claim, Right ByAdvance)
    it "says which rotation refutes, in the words the claim is asked with" $ do
        refutationSaid AnyAcceptedRotation `shouldBe` "any rotation this registry would accept without the claim refutes it, whatever its number, once it has the receipts an advance asks for"
        refutationSaid ClaimedRotationOrEarlier `shouldBe` "the claimed rotation, or one with a lower sequence number, refutes it once it has the receipts an advance asks for"
    it "says why there is none" $ do
        renderClaimRefusal (RotationPastTheClaim 1 2)
            `shouldBe` "rotation-past-the-claim: a claim is open for the rotation to sequence number 1, and this registry accepts no rotation past it; yours is to 2"
        renderClaimRefusal (ClaimForAnotherRotation 2)
            `shouldBe` "rotation-is-another: a claim is open for another rotation to sequence number 2, and this registry accepts only that one, or one with a lower number"
