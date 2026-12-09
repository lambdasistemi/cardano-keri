# Method: margins of rotation and freeze with one more reference input (#699)

What is measured and how, written before the first measured run. The numbers
and the conclusion are in `REPORT.md`, which this note does not pre-empt.

## The transactions

Both transactions are the ones the product route builds today for the attested
generation, on a protocol-11 local devnet (the chain of the checkpoint journeys):

- **Rotation (advance)**: `buildRotationTxWith (advanceOp evidence)`, which calls
  `advanceAttested` of the deployment library. Redeemers: the spend of the
  checkpoint validator (`checkpoint_register`), the mint of the change
  attestation (change policy), the mint of the fact attestation (fact policy).
  No other script runs. Reference inputs today: the three published scripts
  (checkpoint validator, fact policy, change policy).
- **Freeze**: `buildRotationTxWith (freezeOp ...)`, which calls `freezeAttested`:
  the same three redeemers and the same three reference inputs.
- Each redeemer is named by the script it runs: the spend is the checkpoint
  validator; each mint is the policy whose hash is the mint entry the redeemer
  index points at (the harness prints the hash next to the name).

Sizes of the rotation, two points: the **story fixture** (`loadRotateStoryFixture`,
the one `productionRegisterAdvanceScenario` settles) and the **largest rotation
that fits today at the submission's margin**, found with the synthetic rotations
and the sweep of `largeDenominatorJourney` (digits 540 to the largest admitted).
The freeze is the story fixture of `productionRegisterFreezeScenario` (its setup
advance, then the freeze of the controller's next rotation).

Every transaction is built the way a submission builds it: a discovery pass at
default budgets, the units evaluated by the node, the final pass declaring each
redeemer's units plus the repository's margin (`deterministicMargin`, 10 %), and
the final body signed and evaluated again. The size is that of the signed final
body; the per-redeemer units are the node's evaluation of it.

## The extra reference input

One UTxO placed on the devnet before the measurement: the registry record. It
holds the minimum ADA, one marker token (quantity one, minted by a native
script of the owner key) and an inline datum with the fields
`(registry identity {state policy, name}, state script hash, application
policy, seed output reference {transaction id, index}, checkpoint policy)`.
The record under the singular#855 shape names at least the registry identity,
the state script hash and the application policy; this datum names those and
two more, so it is no smaller than the real record. Its CBOR byte size is
printed by the run and stated in the report.

The deployment library adds a reference input only for the joint-witness
configuration, so the measurement cannot pass it in. The harness takes the
transaction the library built, removes its change outputs and fee, adds the
record to the reference inputs, and balances again with the library's own
`balanced`, which prices the fee for the new size. A control comes first: the
same re-balancing with no record added must give back exactly the bytes the
library built; the run stops if it does not. Scripts, redeemers and their order
are untouched (the spending index depends only on the inputs).

## The lookup

A minimal Aiken project `spikes/699-registry-record-lookup/` (the repository's
pinned compiler, standard library 2.2.0). One validator, run as a zero
withdrawal: it scans the reference inputs for the one holding the marker
token, requires an inline datum, decodes the full record, and checks two of its
fields (the state script hash and the application policy) against the redeemer.
A fixed credential registration (a certificate, like the existing observers)
precedes it.

It runs inside the very rotation and freeze transaction (with the record as
reference input), so the script context it decodes is the one of the measured
transaction: the same inputs, reference inputs, mints and outputs. The shipped
scripts would read the same list of reference inputs in the same context, so its
units are the cost of one lookup in that context. The record is searched
among four reference inputs; the position the record takes is printed, and a
second run of the same script scans the whole list (no early exit) so that the
unit count is an upper bound whatever position the record takes.

The lookup's own units come from its redeemer in that transaction. Its size
effect is not taken from this transaction (the spike's script is carried as a
witness, which the generic shape would not do): in the generic shape the code
lives inside the already referenced scripts, so the transaction body is the one
with the record and the reference script bytes grow by the compiled size of the
lookup.

Estimate for the generic shape: today + the record input + the lookup counted
once per script that would read the record (the checkpoint validator and the
change policy: twice).

## Limits

- Devnet: read from the node by the run (maximum transaction size, maximum
  transaction execution units, reference script bytes per transaction), printed.
- Mainnet: the maximum transaction execution units come from the committed
  mainnet parameters fixture of the pinned node client library (a live query
  of a synced node dated 2026-07-22, protocol 11); the maximum transaction size
  is the repository's recorded production bound; the reference script bytes
  per transaction is the ledger's fixed limit. Each source is named next to the
  value in the report.

## Reproduction

`nix run .#e2e-reference-input-margins` from `offchain/`, with its own
`TMPDIR`. The example is named "#699 measurement: ..." and is in the exclusion
list of the hosted shards. Its raw output is kept beside the report.
