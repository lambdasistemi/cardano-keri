# keripy admission acceptance

A flake check that puts a corpus of ordinary inputs to keripy 1.3.5 and to this repository's own verdicts, on every
run, and fails on any difference that is not a named, ticketed exception. No receipt is committed: every receipt is
produced by the run and read strictly in the same run.

```
cd offchain
nix build --no-write-lock-file -L .#checks.x86_64-linux.keripy-admission     # or: just check-keripy-admission
```

Hosted: the `Build Gate` job of `.github/workflows/ci.yml` builds the same check. Locally the receipts, `MATRIX.md`
and `controls.txt` are in `result/`. No network transaction is made; every key is a test key derived from a fixed seed.

## What each input is asked

| engine | what it is asked | file |
|---|---|---|
| keripy 1.3.5 (input `keriFixtures`, its own locked flake) | `Kevery.processEvent`, then a key event log readback: the event is admitted only when the log holds the exact SAID at its sequence number and the exact stored bytes; anything else is reported as it is (escrow index, exception class, unknown) | `keripy_admission.py`, `thresholds.py` |
| Lean model (input `leanModel`, Lean 4.27.0) | `CardanoKeri.Duplicity.rotationValid` on the decoded rotation; `Threshold.satisfied` on every signer subset | `Admission.lean` |
| Aiken (compiler pinned by `aikenNixpkgs`, project staged from `onchain/`) | the typed verdict of `registration_predicate` (inceptions) and `advance_predicate` (rotations from an inception); `threshold.well_formed` and `threshold.evaluate` on every signer subset | `registration.py`, `advance.py`, `gen_aiken_thresholds.py` |

The generated Aiken tests live in a copy of the onchain project, never in its own test path: each prints its verdict and
ends with `False` on purpose, so the printed trace is the measurement. `live.sh` is the one driver; `matrix.py` joins
the comparisons and decides acceptance.

## Kept cases

49 event cases and 25 threshold cases, 148 comparison rows: a threshold is compared once per engine (the model, the codec), so each engine's verdict is a row of its own.

| kind | cases |
|---|---|
| inceptions (40) | I01, I02, I03a, I03b, I05, I06, I07, I08, I10, I13, I15, I16, I17, I18, I20, I21, I22, I23, I24, I25, I26, I27, I28, I29, I30, I31, I32, I33, I34, I35, I36, I37, I38, I39, I40, I41, I42, I43, I44, I45 |
| rotations (29) | R01, R02, R07, R08a, R08b, R09a, R09b, R10a, R10b, R10c, R15, R17, R18, R19, R20, R21, R22, R23, R24, R25, R26, R27, R28, R29, R30, R31, R32, R33, R34 |
| rotations with witnesses (11) | W01 to W09, W12, W13 |
| thresholds (25) | T01 to T03, T05 to T19, T24 to T30; every signer subset of each |

Each is a plain conformance input with a verdict on both sides: a well-formed event or threshold, or a plain refusal
class (a threshold that does not fit its keys, a witness list that repeats or misses a member, a signature set that falls
short). A rotation runs against its inception as predecessor.

## Named exceptions

A disagreement fails the run unless it is a named refusal (`REFUSALS` in `matrix.py`) or a named exception (`EXCEPTIONS`). Each is
bound to one engine, one case, the exact keripy outcome and the exact verdict of that engine; a difference of another engine, another
verdict of the same engine, or another keripy outcome is not covered and fails the run. An entry whose row now agrees also fails the run.
No exception stands: the rows of #615 became named refusals (A-014).

| row | engine | keripy | engine verdict | ASCII twin (admitted by both) | rule |
|---|---|---|---|---|---|
| I31, a no-break space before the digit of `kt` | registration predicate | accepted | `R6EventNotCanonical` | I34, a space | OP4 |
| I32, an Arabic-Indic digit as `kt` | registration predicate | accepted | `R6EventNotCanonical` | I35, the ASCII digit | OP4 |
| R24, the no-break space, at rotation | advance predicate | accepted | `AEEventNotCanonical` | R26 | OP4 |
| R25, the Arabic-Indic digit, at rotation | advance predicate | accepted | `AEEventNotCanonical` | R27 | OP4 |
| I36, a no-break space in `s` | registration predicate | accepted | `R6EventNotCanonical` | I44, a space | OP4 |
| I37, a no-break space in `bt` | registration predicate | accepted | `R6EventNotCanonical` | I45, a space | OP4 |
| R28, a no-break space in `s`, at rotation | advance predicate | accepted | `AEEventNotCanonical` | R31, a space | OP4 |
| R29, a no-break space in `bt`, at rotation | advance predicate | accepted | `AEEventNotCanonical` | R32, a space | OP4 |

OP4 is the fourth named refusal (operator, 29 November, A-012; widened on 30 November, A-014): the text of a numeric field holds a
character outside ASCII. The fields are every one keripy reads with Python's `int()` or `Fraction()`: `s`, `bt`, `kt`, `nt` and the weights
inside them. A row of this table is not a disagreement and is shown as a named refusal; it fails the run when it is stale (the row
agrees or is something else), when the verdict differs, or when its ASCII twin is not admitted by both keripy and the chain. The other
numeric reads of keripy are not of an event the chain reads: the `s` of a seal inside the anchor array `a` (read by keripy as
`int(seal.s, 16)`), and the sequence numbers of key-state and query messages. The chain keeps the anchor array as bytes and reads no
value in it, so no refusal applies there.

The threshold rows have none. The model layer of a threshold row is the model's admission (every weight at most one, every
denominator positive: `weightsAtMostOne` and `positiveDenominators`, which `rotationValid` checks) and then its evaluation
(`Threshold.satisfied`), so a weight of 3/2 (T15) is refused by keripy, by the model and by the codec.

## Controls

One control changes the program, not a receipt. `live.sh` also compiles a copy of the onchain project whose advance
predicate tallies the witness receipts against the set before the rotation, and runs the same rotations through it. The
acceptance must fail on W01, which removes one witness, adds one and is receipted by the set after it: keripy accepts
it and the changed program answers `AdvReceiptQuorumUnsatisfied`. The shipped program's acceptance passes in the same
run.

`controls.sh` runs on the receipts of the same run, after the matrix: the unmodified receipts pass every reporting path,
and each mutation of a copy is rejected by the script that reads that receipt, with the stated reason. Among them, an
ordinary case whose verdict is flipped (I02 on the chain, R01 in the model) fails acceptance as a disagreement that is not
a named exception, and a named exception whose row now agrees (an exception for the unreduced weights of T11, which the codec now admits as keripy does) fails it as stale. A difference that no exception names (T11 evaluated differently by the model) fails acceptance as well. A case whose predecessor receipt is absent fails both the model reader and the
acceptance: the steps each case must have run come from the corpus definitions, not from the receipts. The others are a missing
or extra row, a missing model output, an unknown verdict, a second verdict, a missing evaluation receipt or completion
summary, a missing signer subset, and a context readback that contradicts its status. A coverage exclusion is declared by
the producer and never inferred from an absent line.

## Not kept

- Pairs of events at one position, and the likely-duplicity classification: they need the conviction work that is not
  on main yet, and regenerate with it.
- Wire parsing refusals, inceptions with no keys, and interactions: no decoder, datum or admission predicate for them on
  main, so there is no repository verdict to compare.
- Nested weight groups: the threshold codec has no representation for them.
- Inputs that exercise authorization rather than conformance (events signed by keys without the authority, events whose
  predecessor link or sequence is wrong, repeated or altered signatures, zero thresholds): not part of this corpus.

## Coverage limits

A finite set of ordinary inputs: each row exhibits its case and says nothing about inputs outside it. Aiken rows exercise
the pure predicates, not an enclosing transaction. The model rows use decoded inputs and a structure flag the translation
derives from the event's identifier and prior digest. An escrowed event is not admitted at the time of the readback, and its terminal outcome is not
established.
