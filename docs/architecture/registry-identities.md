# The identities of this generation

To deploy these scripts and use both resulting records, follow the [worked registry journey](../user/registry-journey.md).

An integrator who wants to run or review a registry on a local test chain asks
which code that registry runs: which model it follows, which public registry
package it builds on, which compiler produced the scripts, which terms the
devnet journey gives the registry, and which script hashes and sizes the chain
will see. This page states those numbers for this generation, and every number
comes from a command the page names, so a reader can run the command and
compare.

!!! warning "Not for mainnet"
    This code is not for mainnet.

## The identities

The table is checked: a hosted step recomputes every row and fails when a row
differs, is missing or is extra, so no value here is a stale literal.

The rows are those of the contracts after release 0.15.0. A registry deployed from the contracts of release
0.15.0 or an earlier one runs another checkpoint validator, and one deployed from the contracts of releases
0.10.0 to 0.15.0 refutes a claim only by
[the earlier rule](../design/checkpoint-freshness.md#the-claim-as-the-checkpoint-enforces-it).

The terms are the ones the devnet journey creates its registry with: the
release's amounts for the deposit, the freeze bond, the premium and
the network, a short processing window so that a journey can pass a request's
deadline, and the two numbers of a termination: the minimum ADA a checkpoint
output holds, which a convicted checkpoint's output holds exactly, and
the carrier a termination request holds beside the tip. The first four and the
last two enter the scripts; the four between are the registry's request
parameters, which the configuration record holds. Both booking paths read the
minimum tip from that record. Before submitting genesis, the registry creator
checks that the termination carrier plus the configured tip fits in the convicted
checkpoint. A later booker can check those public amounts independently. The
configuration mint receives neither carrier amount and enforces no funding bound.

The checkpoint validator is
also applied to the application's policy, which is how it knows the termination
approvals that release a convicted checkpoint's output.

The application and the state script are the same for every seed (the state script
is the one parameterless script of the pinned Singular release, applied to nothing), and the
checkpoint validator is not: it is applied to the registry's own identity, which
the seed fixes. The derivation checks both for two reference seeds and stops
unless they hold, and the checkpoint validator's rows are those of the first
reference seed, a transaction id of 32 zero bytes at index 0. A reference seed is
a derivation input, not a deployed registry.

The Lean revision in the table includes the signed inception and receipt vectors. The accepted joint-witness behavior is bound to `328f9c311ab362c7a3ff6084e2398433994f9a32`. For the commitment a
conviction reveals, the scripts on this page follow it: the commitment names the
identifier, the deployment and the key state it accuses, the validators compare
all three with the checkpoint that settles, a top-up or a freeze of that
checkpoint leaves an open commitment entitled inside its window, and a rotation voids it. The
entitlement reads the identifier and key state of the checkpoint, so a
checkpoint whose datum is marked poisoned is treated the same, but no
transaction of these scripts produces one. [Who a
conviction pays](../design/trust-model.md#who-a-conviction-pays) describes the
model.

For a registration the scripts follow it. The model validates a
registration when it is booked, and a fold delivers what was approved; the
application mint of these scripts verifies the inception at the booking, through
an attestation minted in the same transaction. It runs on local test chains.

The rows are the registry of the current build over the same terms and the same reference seed: its
booking attestation, application, state script, fact policy, change policy and checkpoint validator. The
blueprint is the repository's own validators together with the state validator of the pinned Singular
release (the flake's `plutus-blueprint`, which is also the default blueprint of `ckeri`). The registry's
name follows from the seed and the application's policy. The checkpoint validator requires the attestation
of the change policy in the transaction's mint field, which the fact policy and the change policy mint. A
registry created by an earlier design, whose state script was applied to its application, is not read by this
version: only registries created by this deployment are.

<!-- identities:begin -->
| What | Value |
|---|---|
| Lean model revision | `5c5c8122d674be8ce371373951f5a4627c4193c3` |
| Public Singular commit | `e5562680587c098f6d3f82acfdde9f7078c5e05e` |
| Aiken compiler | `1.1.23` |
| Network discriminator | `0` |
| Registration deposit (lovelace) | `50000000` |
| Freeze bond (lovelace) | `5000000` |
| Premium (lovelace) | `2000000` |
| Registration cost (lovelace) | `1000000` |
| Minimum tip (lovelace) | `1500000` |
| Processing time (milliseconds) | `90000` |
| Booking width (milliseconds) | `5000` |
| Checkpoint minimum ADA (lovelace) | `5000000` |
| Termination request carrier (lovelace) | `1500000` |
| Booking attestation policy hash | `c58c4e7aa20683405c8b572d22b56be184872ca06d82cb2ad9b62d31` |
| Booking attestation program bytes | `15822` |
| Application script hash | `001802176cb5533f8d31e1cf072dd45166c2c11123ae69ef8d243cf3` |
| Application program bytes | `11597` |
| State script hash | `f2eda709c815f04752ac946de58c53fe40801a34cfff99c6614b687a` |
| State script program bytes | `8281` |
| Application and state script across two seeds | `the same` |
| Fact policy hash | `af4e57a8c1e04310655ecb3129aab7e1b4dd099da5a2793bd312f248` |
| Fact policy program bytes | `11461` |
| Change policy hash | `cf2d03035f0e7a9930c49be939cbdd9a9eddeedcf595473d75328bd5` |
| Change policy program bytes | `13820` |
| Freshness attestation policy hash (registry created by ckeri registry deploy) | `da66211d379a1ba060b37f9562529331a80dfee9f920ec8c08995a68` |
| Freshness attestation policy program bytes (registry created by ckeri registry deploy) | `9879` |
| Checkpoint validator script hash | `b26af4bb71cba7e5c188c93e7cefa246f023f84d15b6bdf2cbf5562b` |
| Checkpoint validator program bytes | `13789` |
| Reference registry name | `01390599453a67694cc94df30ddf4acf07096db5ed62b7e43dac55fda66fe8ad` |
<!-- identities:end -->


## How each value is produced

| Value | Command |
|---|---|
| Lean model revision: the last commit that changed `lean/` | `git log -1 --no-merges --format=%H -- lean` (needs the full history) |
| Public Singular commit | the `revision=` line of `onchain/stage-dependencies.sh` |
| Aiken compiler | the compiler the blueprint records, which the pinned compiler wrote when it built the blueprint from the sources |
| Terms, script hashes and program bytes | `bash scripts/registry-identities.sh`, over the blueprint the flake builds (`.#plutus-blueprint` of `offchain`), with the same devnet terms and the all-zero reference seed |
| The whole table against the page | `bash scripts/check-identities.sh` |

`scripts/registry-identities.sh` compiles the scripts from the tracked sources
into the blueprint, then runs `scripts/registry-identities.hs`, which calls the
library's own derivation with the terms the devnet journey imports from one
module (`Cardano.KERI.AID.E2E.DevnetTerms`). The size is the length of the
applied program, which the chain carries and the transaction size limit counts.

```mermaid
flowchart LR
  T[One set of terms] --> O[Proof policy]
  O --> B[Booking attestation policy]
  B --> A[Application validator]
  T --> A
  S[State script] --> A
  S --> C[Checkpoint validator]
  Seed[Seed output] --> C
  T --> C
```

The freshness attestation policy ([the freshness attestation](../design/checkpoint-freshness.md)) is applied to the state script's hash and the application's hash, the two constants of a registry, and to no seed. The id in the table is the one for the registries `ckeri registry deploy` creates, which are always protected: their application is built on the witnessed booking attestation, so the id differs from the one of the unprotected configuration the other rows of this table use, and a consumer that hard-codes it hard-codes this one. The id depends on the registry's application, that is on whether it is protected and on the release's booking terms, and on nothing else: not on the seed and not on the number of equivocators; the derivation stops unless the policy is the same for two seeds and two numbers. `ckeri attestation publish` and `ckeri attestation read` print the id (`policy-id`) for the registry at hand, which is the id to use when it is not one this page derives, for instance for a registry of an earlier release whose two constants differ. Its program bytes are the size of the reference script `ckeri attestation publish` carries.

The booking attestation policy is applied to the hash-proof policy and the registration deposit; the application to the state script's hash, that policy and the amounts of the deposit; the
state script to nothing; the checkpoint validator to the state script,
the registry's name (which the seed fixes) and the same amounts. One set of
terms feeds all three, so the amounts cannot disagree.

## The identity of a devnet registry, printed by each run

A registry on the devnet is created by spending one seed output, which fixes
its name; its state policy is the state script's hash, one constant of the release. Every transaction of
the journey has an identifier that depends on the transaction's contents. The
run derives all of them and prints them. The registry identity (state policy and
name) and the genesis transaction were the same in every run observed so far (the
logs of the end-to-end check of this change); nothing checks that they repeat.
Transaction identifiers after genesis differed from run to run. No value is written here; the
printed lines, not this page, are where they are current.

The hosted job named "E2E (withDevnet)", step "withDevnet registry and
checkpoint journeys", builds the devnet check with its log shown. The lines
beginning with `[checkpoint-e2e]` carry the registry's state policy, name and
checkpoint validator hash (the line containing `registry identity`, with the
genesis transaction) and the identifier of each fold that delivers a checkpoint
(the lines containing `registration fold transaction`). The lines are printed
only when the check is built; a build that the cache substitutes runs nothing
and prints nothing, so a reader who needs them builds the check without
substitution.

## What the check does and does not establish

The check establishes that the values on this page are the ones the derivation
gives for the repository at this commit, that a row cannot be changed, deleted
or added without the check failing, and that the application and the state
script do not depend on the seed. It does not establish that a deployed
registry's scripts are these: a deployment's hashes come from its own seed and
terms. Local test chain only; not for mainnet.
