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

The terms are the ones the devnet journey creates its registry with: the
deployed generation's amounts for the deposit, the freeze bond, the premium and
the network, a short processing window so that a journey can pass a request's
deadline, and the two numbers of a termination: the minimum ADA a checkpoint
output holds, which a convicted checkpoint's pending output holds exactly, and
the carrier a termination request holds beside the tip. The first four and the
last two enter the scripts; the four between are the registry's request
parameters, which the configuration record holds. Both booking paths read the
minimum tip from that record. Before submitting genesis, the registry creator
checks that the termination carrier plus the configured tip fits in the pending
checkpoint. A later booker can check those public amounts independently. The
configuration mint receives neither carrier amount and enforces no funding bound.

The checkpoint validator is
also applied to the application's policy, which is how it knows the termination
approvals that release a pending output.

The application and the state script are the same for every seed, and the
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
an attestation minted in the same transaction. The evidence is local: no
deployed registry runs it yet.

The two generations are listed in rows of their own. The rows without a heading are the deployed generation's,
whose blueprint is committed as `offchain/deployed-generation/plutus.json`: its identities are the ones recorded when it
was deployed, so registries deployed with it stay readable by their own codecs. The rows headed Attested are the
registry of the attested generation over the same terms and the same reference seed, derived from the build pinned in `offchain/attested-generation/plutus.json`: its booking attestation, application, state script, fact policy, change policy and checkpoint validator are the
programs its own sources compile to, with the reader inside the booking attestation and the application, and none of
their identities is asked to equal the deployed generation's. The registry's name follows from the terms and the seed, and
is the same. The checkpoint validator requires the attestation of the change policy in the transaction's mint field,
which the fact policy and the change policy mint. The commands that read a registry take its generation from its
reference record, which names the attestation policies of the attested generation and none for the deployed one. A deployment given the attested
blueprint (`ckeri registry deploy --blueprint <it>`; the default blueprint of
`ckeri` is the deployed generation's) publishes the reference scripts of the fact
policy and the change policy before the checkpoint validator's, and the release
identity and the reference record it writes name this generation's scripts; a
blueprint of the other generation is refused when they are read back.

<!-- identities:begin -->
| What | Value |
|---|---|
| Lean model revision | `04a18bff84c2f163660e1cd9f1d667f2e36ad45e` |
| Public Singular commit | `d69ab005c3b710aeebf033d3c5cd08c56feb5643` |
| Aiken compiler | `1.1.23` |
| Network discriminator | `0` |
| Registration deposit (lovelace) | `1000000000` |
| Freeze bond (lovelace) | `5000000` |
| Premium (lovelace) | `2000000` |
| Registration cost (lovelace) | `1000000` |
| Minimum tip (lovelace) | `500000` |
| Processing time (milliseconds) | `90000` |
| Booking width (milliseconds) | `5000` |
| Checkpoint minimum ADA (lovelace) | `2000000` |
| Termination request carrier (lovelace) | `1500000` |
| Booking attestation policy hash | `58854d37463e29fedf5990994f5e5e988770948d9cd1ca0e53e971ea` |
| Booking attestation program bytes | `9261` |
| Application script hash | `ea1b254f1cae4aa9ddaf09bdbb64aac646b8282adec55c822b2e4329` |
| Application program bytes | `10856` |
| State script hash | `66cf7ec25e703c46d3f884cf089f70702bcfba0e8685945cce108cf8` |
| State script program bytes | `7786` |
| Application and state script across two seeds | `the same` |
| Checkpoint validator script hash | `f7cb75d0a4d43cf00cf452acc91cb07e4e0f370efc19ace725694da2` |
| Checkpoint validator program bytes | `8957` |
| Reference registry name | `a060e76604c811bc4f47264e86a593a4539d57e251709f83af18ad5789d6c0b3` |
| Attested booking attestation policy hash | `48c774eb99ff22839f1412252cb5a8ef972e7167f4d27f4d9964361b` |
| Attested booking attestation program bytes | `16110` |
| Attested application script hash | `d3b3687b54d740db31b17e90aa554c8adbfee36acdb338917c9668c3` |
| Attested application program bytes | `11099` |
| Attested state script hash | `37b3dd80876847e496c3a05b9ca5a2b64d546ee693cd3002bef18a93` |
| Attested state script program bytes | `7786` |
| Attested application and state script across two seeds | `the same` |
| Attested reference registry name | `a060e76604c811bc4f47264e86a593a4539d57e251709f83af18ad5789d6c0b3` |
| Attested fact policy hash | `af4e57a8c1e04310655ecb3129aab7e1b4dd099da5a2793bd312f248` |
| Attested fact policy program bytes | `11461` |
| Attested change policy hash | `ae83620fe6249918d8d8b6ea3e1f23d048bd403dc2ef7e3da4e6bf57` |
| Attested change policy program bytes | `13869` |
| Attested checkpoint validator script hash | `858f6d04fabf3a3958f79d38bf14773ace74505b98a028fb6b2c7826` |
| Attested checkpoint validator program bytes | `10453` |
<!-- identities:end -->

## How each value is produced

| Value | Command |
|---|---|
| Lean model revision: the last commit that changed `lean/` | `git log -1 --no-merges --format=%H -- lean` (needs the full history) |
| Public Singular commit | the `revision=` line of `onchain/stage-dependencies.sh` |
| Aiken compiler | the compiler the blueprint records, which the pinned compiler wrote when it built the blueprint from the sources |
| Terms, script hashes and program bytes of the deployed generation | `bash scripts/registry-identities.sh`, over the blueprint committed as `offchain/deployed-generation/plutus.json` |
| The rows headed Attested: the booking attestation, the application, the state script, the fact policy, the change policy and the checkpoint validator of the attested generation | the same command, over the pinned pre-joint-witness build, with the same devnet terms and the all-zero reference seed |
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
  A --> S[State script]
  S --> C[Checkpoint validator]
  Seed[Seed output] --> C
  T --> C
```

The booking attestation policy is applied to the hash-proof policy and the registration deposit; the application to that policy and the amounts of the deposit; the
state script to the application; the checkpoint validator to the state script,
the registry's name (which the seed fixes) and the same amounts. One set of
terms feeds all three, so the amounts cannot disagree.

## The identity of a devnet registry, printed by each run

A registry on the devnet is created by spending one seed output, which fixes
its name; its state policy follows from the application. Every transaction of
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
