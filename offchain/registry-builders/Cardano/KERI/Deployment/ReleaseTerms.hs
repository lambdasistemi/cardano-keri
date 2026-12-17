{-# LANGUAGE NumericUnderscores #-}

{- |
Module      : Cardano.KERI.Deployment.ReleaseTerms
Description : the economic terms a ckeri release fixes

A registry is its release and its seed. These are the release's values for the
terms it carries: the checkpoint deposit, the freeze bond, the premium, the
termination carrier, the minimum tip, the minimum ADA of a checkpoint output, and
the stake, treasury amount and window of a suspension claim. The deploy command
reads the checkpoint terms and the carrier here. The tip is the value the release
and the devnet registry use; the deploy command takes it as an argument and
accepts any value the registry's rules permit. The identities page derives its
terms from here and from the devnet registry's terms.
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
import Cardano.KERI.AID.Release (ClaimTerms (..), releaseClaimTerms)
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

{- | The minimum tip of the release and devnet registries, in lovelace.
A request pays it to its folder; the deploy command takes it as an argument.
-}
releaseMinimumTip :: Integer
releaseMinimumTip = 1_500_000

-- | The minimum ADA of a checkpoint output, in lovelace.
releaseMinimumAda :: Integer
releaseMinimumAda = 5_000_000

-- | The stake a suspension claim puts up, in lovelace.
releaseSuspensionStake :: Integer
releaseSuspensionStake = claimStake releaseClaimTerms

{- | What the registry treasury takes from the stake of a refuted claim, in
lovelace; the refuter receives the rest.
-}
releaseRefutedTreasuryAmount :: Integer
releaseRefutedTreasuryAmount = claimRefutedTreasuryAmount releaseClaimTerms

{- | How long after a suspension claim opens before it may settle, in
milliseconds. A refutation is accepted at any time before the claim settles, also
after this time has passed.
-}
releaseSuspensionWindowMilliseconds :: Integer
releaseSuspensionWindowMilliseconds = claimWindowMilliseconds releaseClaimTerms

-- | The checkpoint terms of the release on a network.
releaseCheckpointTerms :: Integer -> CheckpointTerms
releaseCheckpointTerms network =
    CheckpointTerms
        { termsNetwork = network
        , termsDeposit = releaseDeposit
        , termsFreezeBond = releaseFreezeBond
        , termsPremium = releasePremium
        , termsClaim = releaseClaimTerms
        }
