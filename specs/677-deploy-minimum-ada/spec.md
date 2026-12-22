# Registry deploy takes the minimum ADA from the release

Issue: https://github.com/lambdasistemi/cardano-keri/issues/677

## Story

As a person deploying a registry, I want `ckeri registry deploy` to ask only for the terms I can actually choose, so that I am not asked for a number that only one value satisfies and refused for any other.

## Facts the slice builds on

- `ckeri registry deploy` requires `--minimum-ada` (offchain/registry-commands/Cardano/KERI/Deployment/Registry/Command/Line.hs) and passes it as the registry's minimum ADA (`registryMinimumAda`, `registryTermsOf` in .../Command/Deploy.hs).
- The registry foundation refuses any value other than the checkpoint validator's constant (`checkpointMinAda`, 5,000,000 lovelace, offchain/lib/Cardano/KERI/AID/Checkpoint/Value.hs) with `scripts-refused: the application's minimum ADA is not the checkpoint validator's: no pending output could match it` (`deriveFoundationBase`, offchain/registry-builders/Cardano/KERI/Deployment/Registry.hs).
- The release already fixes that value (`releaseMinimumAda`, offchain/registry-builders/Cardano/KERI/Deployment/ReleaseTerms.hs, checked equal to `checkpointMinAda` by ReleaseTermsSpec), as it fixes the deposit, the freeze bond, the premium and the termination carrier, which the deploy already takes from the release.
- The Lean takes the registry's minimum ADA as a parameter the release selects (`realizesState`, `realizesForRelease`, lean/CardanoKeri/ConsumerIdentity.lean).

## Requirements

- **minimum-ada-from-release**: the deploy's registry terms carry the release's minimum ADA (`releaseMinimumAda`) without the person naming it. A deploy line without `--minimum-ada` is accepted by the argument checks and passes the term checks with every other term unchanged; the release identity the deploy records names that minimum ADA.
- **minimum-ada-flag-gone**: `--minimum-ada` is not a flag of `ckeri registry deploy`. It is absent from the command's usage and `--help`, and a line carrying it is refused before anything is read or built, the way ckeri refuses any flag it does not read: one line naming the flag, the command's usage, the pointer to its `--help`, exit 2.
- **deploy-lines-without-flag**: every deploy command line in this repository's tests, end-to-end programs, scripts, goldens and checks drops `--minimum-ada`, and each still passes the check that runs it.
- **guides-without-flag**: every copyable deploy command in docs/ and skills/ckeri/ drops `--minimum-ada`, and the skill's description of the terms says the minimum ADA of a checkpoint output is the release's (5 ADA) and is not chosen at deploy. Past preprod records (docs/architecture/*-preprod-record.md) stay as recorded. Pull request 910 (issue 908) landed first; this change builds on it.

## Model position

Below the model. The Lean's registry minimum ADA is a release parameter and stays one; the on-chain code, the builders' term checks and the value of the minimum ADA are unchanged. Only where the command reads it from changes: the release instead of the command line.

## Out of scope

- Making the minimum ADA a real parameter applied into the checkpoint validator (the issue's second option).
- Any change to the validators, the Lean, the release's amounts or the term checks of the builders.
- Past preprod records.
