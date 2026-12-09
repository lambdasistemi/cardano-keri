# Method: margins of rotation and freeze with one more reference input (#699)

What is measured and how, written before the first measured run and revised
once, before any measurement, to match the protected registry the product deploys. The numbers and the conclusion are in `REPORT.md`.

## The transactions: the product's shape today

The registry the measurement runs on is a **protected registry**, as the
product deploys it (`ckeri registry deploy` requires the bound of equivocating
witnesses; the measurement uses a bound of one): its genesis holds the
authenticated configuration record, and every move of a checkpoint reads it.
The protocol-11 local devnet is the chain of the checkpoint journeys.

Both moves are built by the deployment library's `advanceAttested` and
`freezeAttested`, with the references the command gives them:

- **Reference inputs today: four.** The checkpoint validator, the fact policy and
  the change policy (published scripts), and the registry's configuration record.
- **Redeemers: three.** The spend of the checkpoint validator
  (`checkpoint_register`), the mint of the change attestation (change policy,
  which carries the joint witness redeemer with the outgoing receipts) and the
  mint of the fact attestation (fact policy). Each redeemer is named by the script
  it runs: the mint entry its index points at, by policy hash.
- The move is planned as the command plans it: `planAdvanceFor` over the writer
  events the chain carries for the checkpoint and the keripy export, which gives
  the rotation, its evidence and the joint witness receipts. The freeze is the
  command's plan of the second rotation presented as a freeze.

Three transactions:

- **Rotation, story fixture**: the first rotation of the joint-witness export of
  the repository (`keripy-joint-handover.cesr`: an inception under five
  witnesses and two later rotations), as `attestedDeployJourney` advances it.
- **Freeze, story fixture**: the same registration, its first rotation advanced
  (the premium leaves the pool, which drops below it), then the second rotation
  of the export presented as a freeze.
- **Rotation, fixed large denominators**: a synthetic rotation (growing
  denominators, as `largeDenominatorJourney`) over an inception under five
  witnesses that all receipt it, the same five receipting the rotation as new and
  as outgoing witnesses. Its digit count is fixed by the command (487, which fits
  today at the submission's margin in every run seen), not chosen by a sweep; a
  sweep of 455 to 495 digits is printed as a note labelled run-dependent.

Every transaction is built the way a submission builds it: a discovery pass at
the default budgets, the units the node evaluates, the final pass declaring each
redeemer's units plus the repository's margin (10 %), the final body signed and
evaluated again. The size is that of the signed final body. Two margins stay
distinguishable throughout: the units the node observed, and the units the
submission declares (the ones the ledger checks against the limit). The upper
validity slot the Koios route adds to the body is not added (the node-socket
route has none); it is a few bytes and is stated in the report.

## The extra reference input

One UTxO placed on the devnet before the measurement: the registry record. It
holds the minimum ADA, one marker token (quantity one, minted by a native
script of the owner key) and an inline datum with the fields
`(registry identity {state policy, name}, state script hash, application
policy, seed output reference {transaction id, index}, checkpoint policy)`.
The record under the singular#855 shape names at least the registry identity,
the state script hash and the application policy; this datum names those and
two more, so it is no smaller than the real record. Its CBOR byte size and the
size of its whole output are printed by the run.

The deployment library adds a reference input only for the configuration, so
the measurement cannot pass the record in. The harness takes the transaction the
library built, removes its change output and fee, adds the record to the
reference inputs, and balances again with the same balancer the library uses
(`balanceTxWith`), which prices the fee for the new size. A control comes first
and the run stops if it fails: the same re-balancing with nothing added must
give back exactly the bytes the library built. The run prints, for every
variant, the reference inputs of the body and the script of each redeemer, so
the added UTxO and the evaluator's purposes are visible. Scripts, redeemers and
their order are untouched (the spending index depends only on the inputs).

## The lookup

A minimal Aiken project `spikes/699-registry-record-lookup/` (the repository's
pinned compiler, standard library 2.2.0). One validator, run as a zero
withdrawal: it scans the reference inputs for the one holding the marker token,
requires an inline datum, decodes the full record, and checks two of its fields
(the state script hash and the application policy) against the redeemer. A
credential registration (a certificate, like the existing observers) precedes it.

It runs inside the very rotation and freeze transaction (with the record as a
reference input), so the script context it decodes is the one of the measured
transaction: the same inputs, the five reference inputs, the mints and the
outputs. The shipped scripts would read the same list in the same context, so
its units are the cost of one lookup in that context. It is run twice: stopping
at the first holder of the marker (the cost at the position the record takes,
which the run prints) and scanning the whole list (an upper bound whatever
position the record takes).

The lookup's size effect is not taken from this transaction (the spike's script
is carried as a witness, which the generic shape would not do): in the generic
shape the code lives inside the already referenced scripts, so the transaction
body is the one with the record and the reference script bytes grow by the
compiled size of the lookup, counted once for each script that reads it.

Estimate for the generic shape: today + the record input + the lookup counted
once per script that would read the record (the checkpoint validator and the
change policy: twice), per script, then the margin applied per script as the
submission does.

## Limits

- Devnet: read from the node by the run (maximum transaction size, maximum
  transaction execution units, reference script bytes per transaction), printed.
- Mainnet: the maximum transaction execution units come from the committed
  mainnet parameters fixture of the pinned node client library (a live query of a
  synced node, protocol 11, dated in its provenance); the maximum transaction
  size is the repository's recorded production bound; the reference script
  bytes per transaction is the ledger's fixed limit (`ppMaxRefScriptSizePerTxG`,
  200 KiB). The report names each source and its date.

## Reproduction

`nix run .#e2e-reference-input-margins` from `offchain/`, with its own
`TMPDIR`. The example is named "#699 measurement: ..." and is in the exclusion
list of the hosted shards. Its raw output is kept beside the report.

## Repair after the first measured runs: the order of the ids is fixed

The first runs gave slightly different units for the same transaction, and a
different largest rotation (487 and 489 digits). Cause: the ledger sorts the
inputs and the reference inputs by transaction id, a script's cost depends on
that order, and the ids of a run depend on its clock. The repair fixes the order
by construction instead of leaving it to the run:

- the record's transaction is built again with one more lovelace until its id is
  smaller than that of every other reference input of the move (the head of the
  list is where the change policy pays most for it);
- each measured transaction is paid by a party of its own whose wallet is one
  output of lovelace alone, funded by a transaction whose id is ground to sort
  before the checkpoint the move spends (the order in which the scripts cost
  more); a second payer whose output sorts after the checkpoint gives the note
  that measures the other order;
- the digit count of the large rotation is fixed (above), and the sweep is a note;
- the lookup that stops at the record is a note: its cost depends on the record's
  place, which is fixed here at the head; the table's lookup scans the whole list.

Two clean runs started together on their own temporary directories must print
identical tables (`make-table.sh`, `make-redeemers.sh`): they did.

The units in the tables are the ledger's execution-budget evaluation run in the
client over the devnet's protocol parameters and UTxOs ("evaluated"); one variant
of each transaction is also submitted, and the node's acceptance is the evidence
for those.
