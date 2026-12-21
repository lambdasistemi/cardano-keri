# Deploy guides: fault bound 0 and a minimum ADA the deploy accepts

Issue: https://github.com/lambdasistemi/cardano-keri/issues/908

## Story

As a person deploying a registry from the docs or the `ckeri` skill, I want the deploy command I copy to work and to choose the fault bound the project recommends, so that my registry gives joint witness confirmation with a plain majority of the outgoing witnesses.

## Facts the slice builds on

- `ckeri registry deploy` refuses the guide's `--minimum-ada 2000000` on a local devnet at c32c04fe with exit 10: `scripts-refused: the application's minimum ADA is not the checkpoint validator's: no pending output could match it`.
- The refusal comes from the term checks of the registry foundation (`deriveFoundationBase`, offchain/registry-builders/Cardano/KERI/Deployment/Registry.hs). The minimum ADA must equal the checkpoint validator's minimum ADA (`checkpointMinAda`, offchain/lib/Cardano/KERI/AID/Checkpoint/Value.hs, 5,000,000 lovelace). The release's termination carrier (`releaseTerminationCarrier`, 1,500,000 lovelace) plus `--minimum-tip` must not exceed the minimum ADA, so the minimum tip is at most 3,500,000 lovelace.
- With fault bound F and N outgoing witnesses the outgoing requirement is floor((N + F) / 2) + 1. With F = 0 it is a plain majority of the outgoing pool; two such quorums share a witness, so the guarantee holds as long as no historical witness signs both of two conflicting rotations. A larger F asks for more outgoing receipts and tolerates up to F such witnesses.

## Requirements

- **copied-deploy-accepted**: every `ckeri registry deploy` command in docs/ and skills/ckeri/ that is meant to be copied passes the argument and term checks of the built `ckeri registry deploy`, with a `--minimum-ada` (and a `--minimum-tip`) from the constraint above. The values are seen to deploy on a local devnet once.
- **fault-bound-zero**: every such command uses `--max-equivocators 0`; a command that uses another value says why next to it.
- **why-zero-written**: docs/design/joint-witness-confirmation.md and the deploy guides say why 0, in the terms of the facts above, including what 0 assumes.
- **minimum-ada-constraint-written**: the deploy guides state the constraint between `--minimum-ada`, `--minimum-tip` and the checkpoint validator, in the words of the refusal.
- **booking-width-fits-external-signing**: the copyable deploy commands of the journey pages (docs/user/registry-journey.md, skills/ckeri/references/journey-deploy.md) use a `--booking-width` (and a `--process-time` at least as long) that leaves time to sign a staged booking outside the run, and the guide says why: the width is how long a staged booking's transactions stay valid, so it must cover the time to sign outside the run, and on a public network it must also hold a block (issue 666). With width 5000 a staged booking lives 5 s, and on a local devnet the bundle expired before it was signed. A local devnet recording deployed with `--booking-width 90000 --process-time 120000` and followed the external-signing route.
- **deploy-commands-check**: a hosted CI check runs the built `ckeri` over every deploy command it finds in docs/ and skills/ckeri/ and fails when one is refused by the deploy's argument or term checks, or uses a fault bound other than 0 without a stated reason. It has controls that make it fail: the old `--minimum-ada 2000000`, and `--max-equivocators 1` with no reason. Preprod records of past deployments (docs/architecture/*-preprod-record.md) stay as recorded and are outside the check.

## Model position

Below the model: documentation and the values in it. The Lean's `Policy.required` is unchanged; no behaviour of `ckeri`, the builders or the validators changes.

## Out of scope

- Any change to `ckeri`, the builders, the validators or the Lean.
- Past preprod records.
