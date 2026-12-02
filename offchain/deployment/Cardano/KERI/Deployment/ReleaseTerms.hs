{-# LANGUAGE NumericUnderscores #-}

{- |
Module      : Cardano.KERI.Deployment.ReleaseTerms
Description : the economic terms a ckeri release fixes

A registry is its release and its seed, and the release fixes the terms: the
checkpoint deposit, the freeze bond, the premium, the termination carrier and the
minimum ADA of a checkpoint output. The deploy command reads them here; the
identities page and its generator derive from the same values.
-}
module Cardano.KERI.Deployment.ReleaseTerms (
    releaseDeposit,
    releaseFreezeBond,
    releasePremium,
    releaseTerminationCarrier,
    releaseMinimumAda,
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

-- | The minimum ADA of a checkpoint output, in lovelace.
releaseMinimumAda :: Integer
releaseMinimumAda = 2_000_000


-- | The checkpoint terms of the release on a network.
releaseCheckpointTerms :: Integer -> CheckpointTerms
releaseCheckpointTerms network =
    CheckpointTerms
        { termsNetwork = network
        , termsDeposit = releaseDeposit
        , termsFreezeBond = releaseFreezeBond
        , termsPremium = releasePremium
        }
