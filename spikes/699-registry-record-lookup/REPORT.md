# Rotation and freeze with one more reference input: margins on a local devnet

Issue 699, part of 698. A measurement: no shipped script, command or identity changes.

## Question

If the checkpoint validator and the change policy became generic scripts that learn their registry from a record
(the shape decided in singular#855), each rotation and freeze would read one more reference input. Does it still fit
the transaction size and execution limits?

## Conclusion

The generic shape fits for the checkpoint validator and for the change policy on the transactions of the stories, and
does not fit on the largest rotation that fits today. The rotation of the joint-witness story declares 7.9 of 16.5 million
memory units and is 4,005 of 16,384 bytes with the record input and the lookups, so the generic shape leaves it more than
half its memory and steps; the freeze declares 5.7 million. The checkpoint validator is the lighter of the two scripts
(0.85 million memory for a rotation of the story, 1.3 million for the largest one) and a lookup adds at most 0.17
million to it. The change policy is the heavy one (4.9 million memory for the story, 11.3 million for the largest
rotation) and the same lookup adds the same 0.17 million, plus up to 8,015 for carrying the record input. The tightest
margin is the memory of the largest rotation that fits today, a rotation of 489 denominator digits: it has 10,236
memory units left declared as a submission declares them, one more reference input leaves 1,419, and the record with
two lookups leaves a shortfall of 213,337 (lookup stopping at the record) to 367,135 (lookup scanning the whole
list). That rotation then no longer fits; the largest that fits the generic shape is about 465 digits (derived from
the sweep, not evaluated), 24 digits fewer than today, and both are below the 556 digits the product states for a
rotation. Transaction size and reference script bytes are never the constraint (at most 6,607 of 16,384 bytes and
39,582 of 204,800 bytes).

## What was measured

Everything runs on a protocol-11 local devnet, the chain of the checkpoint journeys, on a **protected registry**: the
registry the product deploys, whose genesis holds the authenticated configuration record (bound of equivocating
witnesses: one). The moves are built with the deployment library's own builders and planned as the command plans them.

| transaction | what it is |
|---|---|
| rotation (story fixture) | the first rotation of the repository's joint-witness export (an inception under five witnesses and two later rotations), as the product advances it |
| freeze (story fixture) | the same registration, its first rotation advanced (the premium leaves the pool, which drops below it), then the export's second rotation presented as a freeze |
| rotation (largest that fits) | a synthetic rotation of growing denominator over an inception under five witnesses that all receipt it, the largest of 300 to 664 digits whose body, as a submission builds it, fits the limits with the margin the submission declares: 489 digits |

Today each carries **four reference inputs** (the checkpoint validator, the fact policy and the change policy as
published scripts, and the registry's configuration record) and **three redeemers**: the spend of the checkpoint
validator (`checkpoint_register`), the mint of the change attestation (the change policy, which carries the joint
witness redeemer with the outgoing receipts) and the mint of the fact attestation (the fact policy). The record makes
five reference inputs.

Each transaction is built as a submission builds it: a first pass at default budgets, the units the node evaluates,
a final pass declaring them with the repository's 10 % margin, the final body signed and evaluated again. The size is the
signed final body's. Two kinds of units are kept apart: the units the node **observed** for the redeemers, and the units
the submission **declares** (observed plus margin), which the ledger checks against the limit and which decide fit.
The upper validity slot that the Koios route adds to a body is not added (the node-socket route has none): a few bytes.

### The record

One output placed on the devnet before the measurement: the minimum ADA, one marker token (quantity one, minted by a
native script of the owner key) and an inline datum. Datum fields: the registry identity (state policy 28 bytes, name 32
bytes), the state script hash (28), the application policy (28), the seed reference (transaction id 32, index) and the
checkpoint policy (28). Datum 201 bytes of CBOR, whole output 297 bytes, 1.97 ADA. The record under the singular#855
shape names at least the identity, the state script hash and the application policy; this one names those and two
more, so it is no smaller than the real one. The library adds a reference input only for the configuration, so the
harness takes the library's transaction, removes its change output and fee, adds the record and balances again with the
balancer the library uses. A control comes first and stops the run if it fails: the same re-balancing with nothing added
reproduces the library's transaction byte for byte (it did, for all three transactions).

### The lookup

`spikes/699-registry-record-lookup/` is an Aiken project (compiler 1.1.23, the repository's pinned one, standard library
2.2.0; seven unit tests, `aiken check` and `aiken fmt --check` pass). One validator, run as a zero withdrawal inside the
measured transaction (so the script context it decodes is the rotation's or the freeze's, with its five reference
inputs): it finds the reference input holding the marker token, requires an inline datum, decodes the whole record and
compares two fields (state script hash and application policy). It is run twice: stopping at the first holder of the
marker, and scanning the whole list (an upper bound whatever place the record takes). Its compiled program is 1,022
bytes. Its own units:

| run | memory | steps |
|---|---|---|
| stopping at the record | 97,617 to 162,765 (place of the record in the sorted list) | 32,136,604 to 52,149,391 |
| scanning the whole list | 167,525 | 53,388,554 |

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
spike run inside the transaction, stopping early or scanning the whole list; its size includes the spike script carried
as a witness and is not the generic shape's size); **generic shape estimate** (see above; the second row of each pair
is the upper bound).

| transaction | variant | size, bytes (left) | declared memory (left) | declared steps (left) | observed memory (left) | observed steps (left) | reference script bytes (left) |
|---|---|---|---|---|---|---|---|
| rotation (story fixture) | today | 3,969 (12,415) | 7,568,114 (8,931,886) | 3,112,532,422 (6,887,467,578) | 6,880,102 (9,619,898) | 2,829,574,928 (7,170,425,072) | 37,538 (167,262) |
| rotation (story fixture) | record input | 4,005 (12,379) | 7,576,930 (8,923,070) | 3,116,725,567 (6,883,274,433) | 6,888,117 (9,611,883) | 2,833,386,878 (7,166,613,122) | 37,538 (167,262) |
| rotation (story fixture) | record input and lookup, early exit | 5,197 (11,187) | 7,684,309 (8,815,691) | 3,152,075,832 (6,847,924,168) | 6,985,734 (9,514,266) | 2,865,523,482 (7,134,476,518) | 37,538 (167,262) |
| rotation (story fixture) | record input and lookup, whole list | 5,197 (11,187) | 7,761,208 (8,738,792) | 3,175,452,977 (6,824,547,023) | 7,055,642 (9,444,358) | 2,886,775,432 (7,113,224,568) | 37,538 (167,262) |
| rotation (story fixture) | generic shape estimate, lookup early exit (record input + two lookups) | 4,005 (12,379) | 7,791,688 (8,708,312) | 3,187,426,097 (6,812,573,903) | 7,083,351 (9,416,649) | 2,897,660,086 (7,102,339,914) | 39,582 (165,218) |
| rotation (story fixture) | generic shape estimate, lookup whole list (record input + two lookups, upper bound) | 4,005 (12,379) | 7,945,485 (8,554,515) | 3,234,180,387 (6,765,819,613) | 7,223,167 (9,276,833) | 2,940,163,986 (7,059,836,014) | 39,582 (165,218) |
| rotation (largest that fits, 489 digits) | today | 5,379 (11,005) | 16,489,764 (10,236) | 5,897,488,999 (4,102,511,001) | 14,990,693 (1,509,307) | 5,361,353,634 (4,638,646,366) | 37,538 (167,262) |
| rotation (largest that fits, 489 digits) | record input | 5,415 (10,969) | 16,498,581 (1,419) | 5,901,682,144 (4,098,317,856) | 14,998,708 (1,501,292) | 5,365,165,584 (4,634,834,416) | 37,538 (167,262) |
| rotation (largest that fits, 489 digits) | record input and lookup, early exit | 6,607 (9,777) | 16,605,960 (-105,960) | 5,937,032,409 (4,062,967,591) | 15,096,325 (1,403,675) | 5,397,302,188 (4,602,697,812) | 37,538 (167,262) |
| rotation (largest that fits, 489 digits) | record input and lookup, whole list | 6,607 (9,777) | 16,682,859 (-182,859) | 5,960,409,554 (4,039,590,446) | 15,166,233 (1,333,767) | 5,418,554,138 (4,581,445,862) | 37,538 (167,262) |
| rotation (largest that fits, 489 digits) | generic shape estimate, lookup early exit (record input + two lookups) | 5,415 (10,969) | 16,713,337 (-213,337) | 5,972,382,673 (4,027,617,327) | 15,193,942 (1,306,058) | 5,429,438,792 (4,570,561,208) | 39,582 (165,218) |
| rotation (largest that fits, 489 digits) | generic shape estimate, lookup whole list (record input + two lookups, upper bound) | 5,415 (10,969) | 16,867,135 (-367,135) | 6,019,136,963 (3,980,863,037) | 15,333,758 (1,166,242) | 5,471,942,692 (4,528,057,308) | 39,582 (165,218) |
| freeze (story fixture) | today | 3,337 (13,047) | 5,302,888 (11,197,112) | 2,335,516,010 (7,664,483,990) | 4,820,806 (11,679,194) | 2,123,196,371 (7,876,803,629) | 37,538 (167,262) |
| freeze (story fixture) | record input | 3,373 (13,011) | 5,302,888 (11,197,112) | 2,335,516,010 (7,664,483,990) | 4,820,806 (11,679,194) | 2,123,196,371 (7,876,803,629) | 37,538 (167,262) |
| freeze (story fixture) | record input and lookup, early exit | 4,565 (11,819) | 5,481,930 (11,018,070) | 2,392,880,341 (7,607,119,659) | 4,983,571 (11,516,429) | 2,175,345,762 (7,824,654,238) | 37,538 (167,262) |
| freeze (story fixture) | record input and lookup, whole list | 4,565 (11,819) | 5,487,166 (11,012,834) | 2,394,243,420 (7,605,756,580) | 4,988,331 (11,511,669) | 2,176,584,925 (7,823,415,075) | 37,538 (167,262) |
| freeze (story fixture) | generic shape estimate, lookup early exit (record input + two lookups) | 3,373 (13,011) | 5,660,971 (10,839,029) | 2,450,244,670 (7,549,755,330) | 5,146,336 (11,353,664) | 2,227,495,153 (7,772,504,847) | 39,582 (165,218) |
| freeze (story fixture) | generic shape estimate, lookup whole list (record input + two lookups, upper bound) | 3,373 (13,011) | 5,671,443 (10,828,557) | 2,452,970,828 (7,547,029,172) | 5,155,856 (11,344,144) | 2,229,973,479 (7,770,026,521) | 39,582 (165,218) |

Units per script, as the node observed them (the three redeemers of every transaction, and the lookup where it runs):

| transaction | variant | script | observed memory | observed steps |
|---|---|---|---|---|
| rotation (story fixture) | today | checkpoint validator (spend) | 851,605 | 283,496,587 |
| rotation (story fixture) | today | change policy (mint) | 4,860,274 | 1,881,084,550 |
| rotation (story fixture) | today | fact policy (mint) | 1,168,223 | 664,993,791 |
| rotation (story fixture) | record input | checkpoint validator (spend) | 851,605 | 283,496,587 |
| rotation (story fixture) | record input | change policy (mint) | 4,868,289 | 1,884,896,500 |
| rotation (story fixture) | record input | fact policy (mint) | 1,168,223 | 664,993,791 |
| rotation (story fixture) | record input and lookup, early exit | checkpoint validator (spend) | 851,605 | 283,496,587 |
| rotation (story fixture) | record input and lookup, early exit | change policy (mint) | 4,868,289 | 1,884,896,500 |
| rotation (story fixture) | record input and lookup, early exit | fact policy (mint) | 1,168,223 | 664,993,791 |
| rotation (story fixture) | record input and lookup, early exit | record lookup (zero withdrawal) | 97,617 | 32,136,604 |
| rotation (story fixture) | record input and lookup, whole list | checkpoint validator (spend) | 851,605 | 283,496,587 |
| rotation (story fixture) | record input and lookup, whole list | change policy (mint) | 4,868,289 | 1,884,896,500 |
| rotation (story fixture) | record input and lookup, whole list | fact policy (mint) | 1,168,223 | 664,993,791 |
| rotation (story fixture) | record input and lookup, whole list | record lookup (zero withdrawal) | 167,525 | 53,388,554 |
| rotation (largest that fits, 489 digits) | today | checkpoint validator (spend) | 1,289,632 | 405,617,498 |
| rotation (largest that fits, 489 digits) | today | change policy (mint) | 11,287,878 | 3,441,917,801 |
| rotation (largest that fits, 489 digits) | today | fact policy (mint) | 2,413,183 | 1,513,818,335 |
| rotation (largest that fits, 489 digits) | record input | checkpoint validator (spend) | 1,289,632 | 405,617,498 |
| rotation (largest that fits, 489 digits) | record input | change policy (mint) | 11,295,893 | 3,445,729,751 |
| rotation (largest that fits, 489 digits) | record input | fact policy (mint) | 2,413,183 | 1,513,818,335 |
| rotation (largest that fits, 489 digits) | record input and lookup, early exit | checkpoint validator (spend) | 1,289,632 | 405,617,498 |
| rotation (largest that fits, 489 digits) | record input and lookup, early exit | change policy (mint) | 11,295,893 | 3,445,729,751 |
| rotation (largest that fits, 489 digits) | record input and lookup, early exit | fact policy (mint) | 2,413,183 | 1,513,818,335 |
| rotation (largest that fits, 489 digits) | record input and lookup, early exit | record lookup (zero withdrawal) | 97,617 | 32,136,604 |
| rotation (largest that fits, 489 digits) | record input and lookup, whole list | checkpoint validator (spend) | 1,289,632 | 405,617,498 |
| rotation (largest that fits, 489 digits) | record input and lookup, whole list | change policy (mint) | 11,295,893 | 3,445,729,751 |
| rotation (largest that fits, 489 digits) | record input and lookup, whole list | fact policy (mint) | 2,413,183 | 1,513,818,335 |
| rotation (largest that fits, 489 digits) | record input and lookup, whole list | record lookup (zero withdrawal) | 167,525 | 53,388,554 |
| freeze (story fixture) | today | checkpoint validator (spend) | 385,609 | 149,198,115 |
| freeze (story fixture) | today | change policy (mint) | 3,186,875 | 1,179,155,303 |
| freeze (story fixture) | today | fact policy (mint) | 1,248,322 | 794,842,953 |
| freeze (story fixture) | record input | checkpoint validator (spend) | 385,609 | 149,198,115 |
| freeze (story fixture) | record input | change policy (mint) | 3,186,875 | 1,179,155,303 |
| freeze (story fixture) | record input | fact policy (mint) | 1,248,322 | 794,842,953 |
| freeze (story fixture) | record input and lookup, early exit | checkpoint validator (spend) | 385,609 | 149,198,115 |
| freeze (story fixture) | record input and lookup, early exit | change policy (mint) | 3,186,875 | 1,179,155,303 |
| freeze (story fixture) | record input and lookup, early exit | fact policy (mint) | 1,248,322 | 794,842,953 |
| freeze (story fixture) | record input and lookup, early exit | record lookup (zero withdrawal) | 162,765 | 52,149,391 |
| freeze (story fixture) | record input and lookup, whole list | checkpoint validator (spend) | 385,609 | 149,198,115 |
| freeze (story fixture) | record input and lookup, whole list | change policy (mint) | 3,186,875 | 1,179,155,303 |
| freeze (story fixture) | record input and lookup, whole list | fact policy (mint) | 1,248,322 | 794,842,953 |
| freeze (story fixture) | record input and lookup, whole list | record lookup (zero withdrawal) | 167,525 | 53,388,554 |

## How much the numbers move between runs

The same measurement was run four times; the sizes of the
story transactions are identical every time, the units are not. Transaction ids of the registry and of the record enter
the script context, so the order of the reference inputs, which the ledger sorts by transaction id, changes from run to
run:

- The record input costs the change policy **8,015 memory and about 3.8 million steps** when its transaction id sorts
  ahead of the fourth reference input (three of four runs: the first and second place), and **nothing** when it sorts
  after it (one run: fourth place). The checkpoint validator and the fact policy are not affected.
- A lookup that stops at the record costs 97,617 to 162,765 memory depending on the place of the record in that list; the
  one that scans the whole list costs 167,525 every time.
- Today's change policy for the same story rotation used 4,860,274 memory in three runs and 4,851,886 in the fourth.
- The largest rotation that fits at the submission's margin was 487 digits in one run and 489 in the others.

A rerun therefore prints the same sizes and the same lookup-whole-list figure, and units within a fraction of a percent
of the table's; it does not print every number identically. The table is the run kept in `run-output.txt.gz`.

## Not measured

- The upper validity slot a transaction of the Koios route carries (a few bytes).
- Any shipped script with the lookup inside it: the lookup is the spike's, run beside the existing scripts, so the
  estimate adds its units to each script; a lookup compiled into the checkpoint validator or the change policy would
  also grow their reference script bytes (counted: twice the spike's 1,022 bytes) and would not pay for a second decode
  of the script context if it shares one.
- The deployed generation's four-reference shape on mainnet: only the local chain is used.

## Reproduce

From `offchain/` of a checkout of this branch, with a directory of your own for the devnet's temporary files:

```
TMPDIR=/path/to/your/own/directory nix run .#e2e-reference-input-margins 2>&1 | tee output.txt
```

It starts three devnets in turn (rotation of the story, largest rotation, freeze; about 12 minutes), prints every
measurement as a `[#699]` line, submits the most loaded variant that fits for each transaction and reads its successor
back (the node accepted all three of the reported run: the rotation and the freeze with the record input and the whole-list
lookup, the largest rotation with the record input only, the one that fits). The tables above are made from those lines:

```
spikes/699-registry-record-lookup/make-table.sh output.txt
spikes/699-registry-record-lookup/make-redeemers.sh output.txt
```

The lookup spike: `cd spikes/699-registry-record-lookup && nix shell github:NixOS/nixpkgs/753cc8a3a87467296ddd1fa93f0cc3e81120ee46#aiken --command bash -c 'aiken fmt --check && aiken check'`.

## Files beside this report

- `METHOD.md`: how the measurement is built and why each choice bounds the result.
- `run-output.txt.gz`: the complete output of the reported run (gunzip it); `run-measurements.txt`: its `[#699]` lines.
- `koios-epoch-params.txt`: the mainnet parameters response with its fetch time.
- `make-table.sh`, `make-redeemers.sh`: the tables from the output.
