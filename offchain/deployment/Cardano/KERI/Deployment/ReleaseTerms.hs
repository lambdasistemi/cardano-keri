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
    releaseWaitingTime,
    releaseWaitingTimeMilliseconds,
    releaseCheckpointTerms,
) where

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

{- | The waiting time W of the release, in slots: a live checkpoint is consumable only once born_at + W has passed. It is a term of the release, read by
consumers and readers; no deployed script is applied with it.
-}
releaseWaitingTime :: Integer
releaseWaitingTime = 100

{- | W in the unit of a checkpoint datum's born_at, which is POSIX milliseconds. Premise (declared): the release names networks with
one-second slots, preprod and mainnet, so a slot is 1,000 milliseconds.
-}
releaseWaitingTimeMilliseconds :: Integer
releaseWaitingTimeMilliseconds = releaseWaitingTime * 1_000

-- | The checkpoint terms of the release on a network.
releaseCheckpointTerms :: Integer -> CheckpointTerms
releaseCheckpointTerms network =
    CheckpointTerms
        { termsNetwork = network
        , termsDeposit = releaseDeposit
        , termsFreezeBond = releaseFreezeBond
        , termsPremium = releasePremium
        }
