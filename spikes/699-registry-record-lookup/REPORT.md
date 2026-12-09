# Rotation and freeze with one more reference input: margins on a local devnet

Issue 699, part of 698. A measurement: no shipped script, command or identity changes.

## Question

If the checkpoint validator and the change policy became generic scripts that learn their registry from a record
(the shape decided in singular#855), each rotation and freeze would read one more reference input. Does it still fit
the transaction size and execution limits?

## Conclusion

The generic shape fits for the checkpoint validator and for the change policy on the transactions of the stories, and
does not fit on the rotation that fits today with the least to spare. The rotation of the joint-witness story with the
record input and two lookups declares 7.9 of 16.5 million memory units and 3.2 of 10 billion steps and is 3,997 of 16,384
bytes; the freeze declares 5.7 million memory units. The checkpoint validator is the lighter script (0.85 million memory
for the story rotation, 0.39 for the freeze, 1.3 for the rotation of 487 digits) and a lookup adds at most 0.17 million
to it. The change policy is the heavy one (4.9 million memory for the story rotation, 3.2 for the freeze, 11.3 for the
rotation of 487 digits); a lookup adds the same 0.17 million, and carrying the record input adds 8,015 more (about 3.8
million steps). The tightest margin is the memory of the rotation of 487 denominator digits, the largest that fits in every
run seen: today it declares 16,499,568 of 16,500,000 (432 left); one more reference input alone overflows it by 8,384;
the record with two lookups overflows it by 192,662 (one lookup) to 376,940 (two). The largest rotation that fits the generic
shape in a run is about 463 digits (derived from a sweep, not evaluated; the boundary depends on the run, see below), 24 fewer
than today, and both are below the 556 digits the product states for a rotation. Transaction size and reference script bytes
are never the constraint (at most 6,593 of 16,384 bytes, 39,582 of 204,800 bytes).

## What was measured

Everything runs on a protocol-11 local devnet, the chain of the checkpoint journeys, on a **protected registry**: the
registry the product deploys, whose genesis holds the authenticated configuration record (bound of equivocating
witnesses: one). The moves are built with the deployment library's own builders and planned as the command plans them.
The numbers are the ledger's execution-budget evaluation, run in the client over the devnet's protocol parameters and
UTxOs; the node's acceptance is evidenced separately, by submitting one variant of each transaction (below).

| transaction | what it is |
|---|---|
| rotation (story fixture) | the first rotation of the repository's joint-witness export (an inception under five witnesses and two later rotations), as the product advances it |
| freeze (story fixture) | the same registration, its first rotation advanced (the premium leaves the pool, which drops below it), then the export's second rotation presented as a freeze |
| rotation (487 digits) | a synthetic rotation whose thresholds have denominators of 487 digits, over an inception under five witnesses that all receipt it (the same shape as the story); 487 is fixed by the command and fits today with the margin a submission declares in every run seen |

Today each carries **four reference inputs** (the checkpoint validator, the fact policy and the change policy as
published scripts, and the registry's configuration record) and **three redeemers**: the spend of the checkpoint
validator (`checkpoint_register`), the mint of the change attestation (the change policy, which carries the joint
witness redeemer with the outgoing receipts) and the mint of the fact attestation (the fact policy). The record makes
five reference inputs.

Each transaction is built as a submission builds it: a first pass at default budgets, the units evaluated, a final pass
declaring them with the repository's 10 % margin, the final body signed and evaluated again. The size is the signed final
body's. Two kinds of units are kept apart: the units the evaluation **observed** for the redeemers (`evaluated` in the
tables) and the units the submission **declares** (evaluated plus margin), which the ledger checks against the limit
and which decide fit. The upper validity slot that the Koios route adds to a body is not added (the node-socket route has
none): a few bytes.

### The order of the transaction ids is fixed by construction

The ledger sorts a transaction's inputs and reference inputs by transaction id, and a script's cost depends on that order
(the id of a transaction depends on the clock of the run). Two orders are fixed so that a rerun measures the same
transactions:

- The **record's id sorts ahead of every other reference input** (its transaction is built again with one more lovelace
  until its id is the smallest; the run prints how many). The change policy pays 8,015 memory for the record at the head of the
  list and nothing when it sorts late, so the head is the worst case for the record input. For the lookup that scans the
  whole list the place does not matter.
- The **payer of each measured transaction has one output of lovelace alone whose id sorts before the checkpoint the move
  spends** (the same construction, with its own funding transaction). That order costs the scripts 16,176 memory more than
  the other (a note printed beside each table measures the other order); the table is measured in the worse one.

### The record

The minimum ADA, one marker token (quantity one, minted by a native script of the owner key) and an inline datum. Datum
fields: the registry identity (state policy 28 bytes, name 32 bytes), the state script hash (28), the application policy
(28), the seed reference (transaction id 32, index) and the checkpoint policy (28). Datum 201 bytes of CBOR, whole output
297 bytes, 1.97 ADA. The record under the singular#855 shape names at least the identity, the state script hash and the
application policy; this one names those and two more, so it is no smaller than the real one. The library adds a reference
input only for the configuration, so the harness takes the library's transaction, removes its change output and fee, adds
the record and balances again with the balancer the library uses. A control comes first and stops the run if it fails: the
same re-balancing with nothing added reproduces the library's transaction byte for byte (it did, for all three).

### The lookup

`spikes/699-registry-record-lookup/` is an Aiken project (compiler 1.1.23, the repository's pinned one, standard library
2.2.0; seven unit tests, `aiken check` and `aiken fmt --check` pass). One validator, run as a zero withdrawal inside the
measured transaction (so the script context it decodes is the rotation's or the freeze's, with its five reference
inputs): it finds the reference input holding the marker token, requires an inline datum, decodes the whole record and
compares two fields (state script hash and application policy). Its compiled program is 1,022 bytes. The table's lookup
scans the whole list, an upper bound whatever place the record takes: **167,525 memory, 53,388,554 steps**. A second run of
it that stops at the record, whose cost depends on the record's place (97,617 memory with the record at the head, as built here;
up to 162,765 at the tail), is printed as a note and is not in the table.

**Estimate for the generic shape** = the transaction with the record input, plus the lookup counted once for each script
that would read the record (the checkpoint validator and the change policy: twice), per script, then the margin applied per
script as a submission does. Its size is that of the transaction with the record input (the lookup code would live in the
already referenced scripts, not in the body); its reference script bytes grow by twice the compiled size of the spike (2,044).

## Limits

| limit | devnet (read from the node by the run) | mainnet | source of the mainnet value |
|---|---|---|---|
| transaction size | 16,384 bytes | 16,384 bytes | Koios `epoch_params`, epoch 672, fetched 2026-12-09T03:16:03Z (`koios-epoch-params.txt`) |
| transaction execution memory | 16,500,000 | 16,500,000 | same |
| transaction execution steps | 10,000,000,000 | 10,000,000,000 | same (protocol 11.0) |
| reference script bytes per transaction | 204,800 | 204,800 | ledger constant, 200 × 1,024 (`ppMaxRefScriptSizePerTxG` of the Conway ledger library the run uses; the run prints it) |

## Margins

One row per transaction and variant. "Left" is the limit minus the use; a negative number is a shortfall.
Variants: **today**; **record input** (one more reference input, no script change); **record input and lookup** (the
spike run inside the transaction, scanning the whole list; its size includes the spike script carried as a witness and is
not the generic shape's size); **generic shape estimate** (see above).

| transaction | variant | size, bytes (left) | declared memory (left) | declared steps (left) | evaluated memory (left) | evaluated steps (left) | reference script bytes (left) |
|---|---|---|---|---|---|---|---|
| rotation (story fixture) | today | 3,961 (12,423) | 7,568,114 (8,931,886) | 3,112,532,422 (6,887,467,578) | 6,880,102 (9,619,898) | 2,829,574,928 (7,170,425,072) | 37,538 (167,262) |
| rotation (story fixture) | record input | 3,997 (12,387) | 7,576,930 (8,923,070) | 3,116,725,567 (6,883,274,433) | 6,888,117 (9,611,883) | 2,833,386,878 (7,166,613,122) | 37,538 (167,262) |
| rotation (story fixture) | record input and lookup, whole list | 5,189 (11,195) | 7,761,208 (8,738,792) | 3,175,452,977 (6,824,547,023) | 7,055,642 (9,444,358) | 2,886,775,432 (7,113,224,568) | 37,538 (167,262) |
| rotation (story fixture) | generic shape estimate (record input and two lookups, each scanning the whole list) | 3,997 (12,387) | 7,945,485 (8,554,515) | 3,234,180,387 (6,765,819,613) | 7,223,167 (9,276,833) | 2,940,163,986 (7,059,836,014) | 39,582 (165,218) |
| rotation (487 digits) | today | 5,365 (11,019) | 16,499,568 (432) | 5,907,092,698 (4,092,907,302) | 14,999,606 (1,500,394) | 5,370,084,270 (4,629,915,730) | 37,538 (167,262) |
| rotation (487 digits) | record input | 5,401 (10,983) | 16,508,384 (-8,384) | 5,911,285,843 (4,088,714,157) | 15,007,621 (1,492,379) | 5,373,896,220 (4,626,103,780) | 37,538 (167,262) |
| rotation (487 digits) | record input and lookup, whole list | 6,593 (9,791) | 16,692,662 (-192,662) | 5,970,013,253 (4,029,986,747) | 15,175,146 (1,324,854) | 5,427,284,774 (4,572,715,226) | 37,538 (167,262) |
| rotation (487 digits) | generic shape estimate (record input and two lookups, each scanning the whole list) | 5,401 (10,983) | 16,876,940 (-376,940) | 6,028,740,662 (3,971,259,338) | 15,342,671 (1,157,329) | 5,480,673,328 (4,519,326,672) | 39,582 (165,218) |
| freeze (story fixture) | today | 3,329 (13,055) | 5,320,682 (11,179,318) | 2,346,962,508 (7,653,037,492) | 4,836,982 (11,663,018) | 2,133,602,279 (7,866,397,721) | 37,538 (167,262) |
| freeze (story fixture) | record input | 3,365 (13,019) | 5,329,498 (11,170,502) | 2,351,155,653 (7,648,844,347) | 4,844,997 (11,655,003) | 2,137,414,229 (7,862,585,771) | 37,538 (167,262) |
| freeze (story fixture) | record input and lookup, whole list | 4,557 (11,827) | 5,513,776 (10,986,224) | 2,409,883,063 (7,590,116,937) | 5,012,522 (11,487,478) | 2,190,802,783 (7,809,197,217) | 37,538 (167,262) |
| freeze (story fixture) | generic shape estimate (record input and two lookups, each scanning the whole list) | 3,365 (13,019) | 5,698,054 (10,801,946) | 2,468,610,473 (7,531,389,527) | 5,180,047 (11,319,953) | 2,244,191,337 (7,755,808,663) | 39,582 (165,218) |

Units per script, as the execution-budget evaluation gave them (the three redeemers of every transaction, and the lookup where it runs):

| transaction | variant | script | evaluated memory | evaluated steps |
|---|---|---|---|---|
| rotation (story fixture) | today | checkpoint validator (spend) | 851,605 | 283,496,587 |
| rotation (story fixture) | today | change policy (mint) | 4,860,274 | 1,881,084,550 |
| rotation (story fixture) | today | fact policy (mint) | 1,168,223 | 664,993,791 |
| rotation (story fixture) | record input | checkpoint validator (spend) | 851,605 | 283,496,587 |
| rotation (story fixture) | record input | change policy (mint) | 4,868,289 | 1,884,896,500 |
| rotation (story fixture) | record input | fact policy (mint) | 1,168,223 | 664,993,791 |
| rotation (story fixture) | record input and lookup, whole list | checkpoint validator (spend) | 851,605 | 283,496,587 |
| rotation (story fixture) | record input and lookup, whole list | change policy (mint) | 4,868,289 | 1,884,896,500 |
| rotation (story fixture) | record input and lookup, whole list | fact policy (mint) | 1,168,223 | 664,993,791 |
| rotation (story fixture) | record input and lookup, whole list | record lookup (zero withdrawal) | 167,525 | 53,388,554 |
| rotation (487 digits) | today | checkpoint validator (spend) | 1,297,420 | 410,772,452 |
| rotation (487 digits) | today | change policy (mint) | 11,289,003 | 3,445,602,170 |
| rotation (487 digits) | today | fact policy (mint) | 2,413,183 | 1,513,709,648 |
| rotation (487 digits) | record input | checkpoint validator (spend) | 1,297,420 | 410,772,452 |
| rotation (487 digits) | record input | change policy (mint) | 11,297,018 | 3,449,414,120 |
| rotation (487 digits) | record input | fact policy (mint) | 2,413,183 | 1,513,709,648 |
| rotation (487 digits) | record input and lookup, whole list | checkpoint validator (spend) | 1,297,420 | 410,772,452 |
| rotation (487 digits) | record input and lookup, whole list | change policy (mint) | 11,297,018 | 3,449,414,120 |
| rotation (487 digits) | record input and lookup, whole list | fact policy (mint) | 2,413,183 | 1,513,709,648 |
| rotation (487 digits) | record input and lookup, whole list | record lookup (zero withdrawal) | 167,525 | 53,388,554 |
| freeze (story fixture) | today | checkpoint validator (spend) | 393,397 | 154,353,069 |
| freeze (story fixture) | today | change policy (mint) | 3,195,263 | 1,184,406,257 |
| freeze (story fixture) | today | fact policy (mint) | 1,248,322 | 794,842,953 |
| freeze (story fixture) | record input | checkpoint validator (spend) | 393,397 | 154,353,069 |
| freeze (story fixture) | record input | change policy (mint) | 3,203,278 | 1,188,218,207 |
| freeze (story fixture) | record input | fact policy (mint) | 1,248,322 | 794,842,953 |
| freeze (story fixture) | record input and lookup, whole list | checkpoint validator (spend) | 393,397 | 154,353,069 |
| freeze (story fixture) | record input and lookup, whole list | change policy (mint) | 3,203,278 | 1,188,218,207 |
| freeze (story fixture) | record input and lookup, whole list | fact policy (mint) | 1,248,322 | 794,842,953 |
| freeze (story fixture) | record input and lookup, whole list | record lookup (zero withdrawal) | 167,525 | 53,388,554 |

## What the node accepted

One variant of each transaction was submitted to the devnet's node, the most loaded one that fits the limits, and its
successor read back: the rotation of the story and the freeze with the record input and the lookup scanning the whole list;
the rotation of 487 digits as today (the record input already overflows it). The node's acceptance is the evidence for
those three transactions; every other row is an evaluation.

## Run-dependent notes (outside the table)

The sweep that looks for the largest rotation that fits in a run prints its result as a note: 487 digits in the reported
run and in the rerun, 487 and 489 in earlier runs, because the ids of the run's other transactions change the cost a little.
The boundary of the generic shape (463 digits in the reported run) is derived from that sweep and the measured addition and is
not an evaluated transaction. Neither is in the table.

## Not measured

- The upper validity slot a transaction of the Koios route carries (a few bytes).
- Any shipped script with the lookup inside it: the lookup is the spike's, run beside the existing scripts, so the
  estimate adds its units to each script; a lookup compiled into the checkpoint validator or the change policy would
  also grow their reference script bytes (counted: twice the spike's 1,022 bytes) and would not pay for a second decode
  of the script context if it shares one.
- Anything on mainnet: only the local chain is used.

## Reproduce

From `offchain/` of a checkout of this branch, with a directory of your own for the devnet's temporary files; the status of the
measurement is the status of the pipeline:

```
set -o pipefail
TMPDIR=/path/to/your/own/directory nix run .#e2e-reference-input-margins 2>&1 | tee output.txt
```

It starts three devnets in turn (rotation of the story, rotation of 487 digits, freeze; about 11 minutes), prints every
measurement as a `[#699]` line and submits one variant of each transaction. The tables above are made from those lines
(from the root of the checkout):

```
grep -a '\[#699\]' offchain/output.txt > measurements.txt
spikes/699-registry-record-lookup/make-table.sh measurements.txt
spikes/699-registry-record-lookup/make-redeemers.sh measurements.txt
```

Three runs on clean devnets, two started at the same time and one later, each on its own temporary directory, gave tables and per-script tables that
are identical (`diff` empty); the numbers of this report are those of the last, whose output is kept here.

The lookup spike: `cd spikes/699-registry-record-lookup && nix shell github:NixOS/nixpkgs/753cc8a3a87467296ddd1fa93f0cc3e81120ee46#aiken --command bash -c 'aiken fmt --check && aiken check'`.

## Files beside this report

- `METHOD.md`: how the measurement is built and why each choice bounds the result.
- `run-output.txt.gz`: the complete output of the reported run (gunzip it; sha256 of the uncompressed output `a039e3f3ee5e5c6544a1649af11dcf5fc01a9d07b57387a80619c0c0de95c22d`); `run-measurements.txt`: its `[#699]` lines.
- `koios-epoch-params.txt`: the mainnet parameters response with its fetch time.
- `make-table.sh`, `make-redeemers.sh`: the tables from the output.
