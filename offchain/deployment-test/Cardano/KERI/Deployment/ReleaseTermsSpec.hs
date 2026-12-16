{-# LANGUAGE NumericUnderscores #-}

{- |
Module      : Cardano.KERI.Deployment.ReleaseTermsSpec
Description : the release's terms are the shipped values, and they clear the floors

Given the release a ckeri build ships, when its terms are read, then they are the
published ones: a deposit of 50,000,000 lovelace, a freeze bond of 5,000,000, a
premium of 2,000,000, a termination carrier of 1,500,000, a minimum tip of
1,500,000 and a minimum ADA of 5,000,000, and, for a suspension claim, a stake of
22,000,000 of which the treasury takes 13,200,000 and a window of 604,800
seconds. Deposit, bond and premium clear the floors the checkpoint validator
applies, and the carrier with the tip fits in the minimum ADA.
-}
module Cardano.KERI.Deployment.ReleaseTermsSpec (spec) where

import Cardano.KERI.AID.Checkpoint.FreezeBond (freezeBondValid)
import Cardano.KERI.AID.Checkpoint.Registration (validRegistrationDeposit)
import Cardano.KERI.AID.Checkpoint.Value (checkpointMinAda)
import Cardano.KERI.Deployment.ReleaseTerms
import Cardano.KERI.Deployment.Script (CheckpointTerms (..))
import Test.Hspec

spec :: Spec
spec = describe "the terms the release fixes" $ do
    it "are the published values" $ do
        releaseDeposit `shouldBe` 50_000_000
        releaseFreezeBond `shouldBe` 5_000_000
        releasePremium `shouldBe` 2_000_000
        releaseTerminationCarrier `shouldBe` 1_500_000
        releaseMinimumTip `shouldBe` 1_500_000
        releaseMinimumAda `shouldBe` 5_000_000
    it "clear the floors the checkpoint validator applies" $ do
        validRegistrationDeposit releaseDeposit `shouldBe` True
        freezeBondValid releaseFreezeBond `shouldBe` True
        (releasePremium >= 0) `shouldBe` True
    it "leave the registry's minimum tip room beside the carrier, in the minimum ADA" $
        (releaseTerminationCarrier + releaseMinimumTip <= releaseMinimumAda) `shouldBe` True
    it "name the minimum ADA of a checkpoint output" $
        releaseMinimumAda `shouldBe` checkpointMinAda
    it "fix the waiting time as a duration of 300 seconds, 300,000 milliseconds, whatever a network's slot length" $
        releaseWaitingTimeMilliseconds `shouldBe` 300_000
    it "fix the stake of a suspension claim and what the treasury takes when it is refuted" $ do
        releaseSuspensionStake `shouldBe` 22_000_000
        releaseRefutedTreasuryAmount `shouldBe` 13_200_000
        releaseSuspensionStake - releaseRefutedTreasuryAmount `shouldBe` 8_800_000
    it "fix the window a claim is open as a duration of 604,800 seconds" $
        releaseSuspensionWindowMilliseconds `shouldBe` 604_800_000
    it "give the same checkpoint terms on a network as the constants" $ do
        let terms = releaseCheckpointTerms 0
        (termsNetwork terms, termsDeposit terms, termsFreezeBond terms, termsPremium terms)
            `shouldBe` (0, releaseDeposit, releaseFreezeBond, releasePremium)
