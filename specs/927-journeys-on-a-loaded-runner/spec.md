# The journeys that sign outside the run fit a loaded runner

Issue: https://github.com/lambdasistemi/cardano-keri/issues/927 (its first repair, pull request 937, stages a step again when the window runs out; under load the third attempt still fails)

## Story

As a maintainer reading a red end-to-end job, I want the journeys that sign outside the run to pass on a runner shared with twenty other jobs, and to say how long each part of a step took when one does not, so that a red job means a defect.

## Facts the slice builds on

- A step stages its bundle, checks it and four altered copies of it, signs it and sends it (`externalStep`, offchain/e2e/E2E/Registry/InstalledBookFold.hs). It waits for a phase of the epoch from which a staged body lives into the next epoch.
- The journeys run on `wideWindowGenesis` (offchain/flake.nix): slots of 0.1 s, security parameter 70, epochs of 500 slots. A body staged at the first long phase lives 708 slots.
- Measured on run 51027059931, eleven staged steps: staging took 206 to 631 slots, the bundle check and the four copies 161 to 426 (70 are allowed), signing and handing over at least 55 in one step (36 are allowed with the margin). The slowest step, by its parts, needs about 1,112 slots.
- Three attempts, each waiting for the bound of the one before it and for the next phase, take longer than the registries' processing time (180 s), so the third is refused with `ProcessingWindowClosed`.
- A body built at phase p of an epoch of E slots with a forecast of h slots lives 2E - 1 - p slots when p > E - h.

## Requirements

- **wider-window**: the shards whose journeys sign outside the run (registry register and fold, external booking, external advance, attestation commands) run on a genesis of their own with security parameter 290 and epochs of 900 slots, everything else as `wideWindowGenesis`. The other shards keep theirs. A step starts at any phase that leaves at least 1,200 slots to the bound of a body built then, counted from the slot the step starts at, so it does not wait for the first long phase.
- **measured-first**: before the numbers are relied on, the forecast and the lifetime of a staged body are read from a devnet on that genesis and recorded; the numbers follow the measurement if it differs. The longer epochs' effect on the start of the chain (the protocol 11 upgrade takes epochs) is measured with it.
- **allowances-match**: the inspection allowance is 430 slots and signing with handing over is 60, before the margin; the processing time of these journeys' registries is 400 s and their booking width 180 s, so that three attempts fit before the deadline. The other journeys' terms do not change.
- **times-are-printed**: each step prints the slots its staging, its inspection and its signing with handing over took, each against what was allowed, whether it passes or fails.
- **closing-window-still-shown**: the policy tests of the staging window still show a window that closes, with the new numbers; the tests of the product's own refusals of a passed window do not use this genesis and are unchanged.

## What the journeys no longer show

That a step fits the 708 slots of the former genesis, or an inspection the 70 slots formerly allowed. No product behaviour promises either. The commands, the bodies, the altered copies and every check of a step are the same.

## Model position

Below the model: test harness only. No product code, on-chain code or script hash changes.
