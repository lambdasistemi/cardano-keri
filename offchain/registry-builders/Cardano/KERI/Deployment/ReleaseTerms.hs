{-# LANGUAGE NumericUnderscores #-}

{- |
Module      : Cardano.KERI.Deployment.ReleaseTerms
Description : the economic terms a ckeri release fixes

A registry is its release and its seed, and the release fixes the terms: the
checkpoint deposit, the freeze bond, the premium, the termination carrier, the
minimum tip, the minimum ADA of a checkpoint output, and the stake, split and
window of a suspension claim. The deploy command reads them here; the
identities page and its generator derive from the same values.
-}
module Cardano.KERI.Deployment.ReleaseTerms (
    releaseDeposit,
    releaseFreezeBond,
    releasePremium,
    releaseTerminationCarrier,
    releaseMinimumTip,
    releaseMinimumAda,
    releaseSuspensionStake,
    releaseRefutedTreasuryAmount,
    releaseSuspensionWindowMilliseconds,
    releaseWaitingTimeMilliseconds,
    releaseCheckpointTerms,
) where

import Cardano.KERI.AID.Consumer (releaseWaitingTimeMilliseconds)
import Cardano.KERI.Deployment.Script (CheckpointTerms (..))

-- | The checkpoint deposit, in lovelace.
releaseDeposit :: Integer
releaseDeposit = 50_000_000

-- | The freeze bond, in lovelace.
releaseFreezeBond :: Integer
releaseFreezeBond = 5_000_000

-- | The premium paid out of a pool at each rotation, in lovelace.
releasePremium :: Integer
releasePremium = 2_000_000

-- | What a termination request holds besides the tip, in lovelace.
releaseTerminationCarrier :: Integer
releaseTerminationCarrier = 1_500_000

-- | The minimum tip a request of the registry pays its folder, in lovelace.
releaseMinimumTip :: Integer
releaseMinimumTip = 1_500_000

-- | The minimum ADA of a checkpoint output, in lovelace.
releaseMinimumAda :: Integer
releaseMinimumAda = 5_000_000

-- | The stake a suspension claim puts up, in lovelace.
releaseSuspensionStake :: Integer
releaseSuspensionStake = 22_000_000

{- | What the registry treasury takes from the stake of a refuted claim, in
lovelace; the refuter receives the rest.
-}
releaseRefutedTreasuryAmount :: Integer
releaseRefutedTreasuryAmount = 13_200_000

-- | How long a suspension claim stays open to refutation, in milliseconds.
releaseSuspensionWindowMilliseconds :: Integer
releaseSuspensionWindowMilliseconds = 604_800_000

-- | The checkpoint terms of the release on a network.
releaseCheckpointTerms :: Integer -> CheckpointTerms
releaseCheckpointTerms network =
    CheckpointTerms
        { termsNetwork = network
        , termsDeposit = releaseDeposit
        , termsFreezeBond = releaseFreezeBond
        , termsPremium = releasePremium
        }
