# The M1 identity model

As an identity owner, keep a checkpoint live — bonds, rotations, freeze and
unfreeze — until it is convicted; there is no owner exit, no parking and no
revival. As a relying party of the base machine, which records no claim,
see a checkpoint that is not convicted or convicted, and refuse convicted
outputs; a claimed or suspended checkpoint belongs to the suspension machine. A conviction leaves the checkpoint convicted;
an associated consuming fold makes the key terminal. Registration can lock the
deposit and checkpoint bonds indefinitely. A basic non-transferable identifier
cannot rotate. An abandoning rotation leaves no commitments for another
rotation. Neither condition gives the owner a withdrawal or ends the holding.
Conviction still requires qualifying rival evidence.

The project uses Lean 4.27.0 and the public Singular pin below. Checkpoint owns
the funded lifecycle; Registry is the imported economic transport adapter;
Application states KERI's application against the application-held registry model.
The prose in each theorem comment states its complete Given/When/Then contract.
The model is not a claim of production validator or builder conformance.

## Build and inspect

```sh
cd lean
lake build
lake build CardanoKeriStatements
lake env lean --run AxiomInventory.lean
```

Use the repository's pinned compiler, through elan or
`nix shell --no-write-lock-file .#lean --command lake build`. The compiled
axiom inventory includes module-owned public, private and generated declarations;
the allowed trust set is exactly `propext`, `Quot.sound` and `Classical.choice`.
The traceability gate performs a clean build and checks exact contract types.

## Model and proof ownership

| Source | Responsibility |
| --- | --- |
| `Checkpoint.lean` | Local states/actions, addressed flow, concrete evidence, executable mirror, associated SysStep and SysReach |
| `CheckpointGoals.lean` | Local and system invariants, inversions, executable equivalence and consumer refusal |
| `CheckpointCompletionGoals.lean` | Stored origin, whole pending entry, request/key binding and completion consequences |
| `CheckpointCertificate.lean`, `CheckpointSystemEvidence.lean` | Executable certificates and their actual SysStep proofs |
| `Registry.lean`, `RegistryAgreement.lean` | Complete generic booking/fold execution, the request return and projection correspondence |
| `RegistryInvariant.lean`, `RegistryReach.lean`, `RegistryCompleteness.lean` | Well-formedness, reachable preservation and complete reconstruction |
| `RegistryCustody.lean`, `RegistryBurns.lean`, `RegistryAuthorization.lean` | Whole pending custody, a key made terminal by a fold only, and application authorization |
| `RegistryGoals.lean` | Numbered consequences and inversions |
| `RegistryRequestLifecycle.lean` | Request lifecycle: only a fold until the deadline, then a return to the refund address less the tip; duplicates wait; termination custody only through its fold |
| `RequestLifecycleVectors.lean` | Fold and return vectors at each time boundary, emitted by `RequestLifecycleDriver.lean` into `request-lifecycle-vectors.json` and checked against the Lean |
| `Samaritan.lean` | Booking conservation and conditional actual-fold addressed accounting |
| `Application.lean`, `ApplicationGoals.lean` | KERI's application on Singular's application-held model: the configuration record, booking, the request spend (a fold until the deadline, a return after it), the treasury donation and the registration approval |
| `ApplicationVectors.lean` | Approval bytes, the configuration record and accepted and refused transactions, emitted by `ApplicationDriver.lean` into `application-vectors.json` and checked against the Lean |
| `BookingAttestationName.lean` | The name of a booking attestation: the preimage the contract hashes, the refusal of a token named for another booking, index, datum, deposit or application, and the contract's vector |
| `MintedFacts.lean` | A fact checked when its token is minted and used in a later transaction: a token held or burned names a fact its policy checked and minted earlier, and a token only held presents nothing |
| `ReaderStatus.lean`, `ReaderStatusGoals.lean` | What a reader answers about one identifier at one chain point: the evidence it holds (the holders of the representative asset and the registry's history), the replay of the history to the key's leaf, when a history refuses a holder, the five outcomes, the classifier and its relation, and the answer against the registry's history and the checkpoint system |
| `ReaderStatusVectors.lean` | Evidence and answers on the concrete identity bytes and datum, emitted by `ReaderStatusDriver.lean` into `reader-status-vectors.json` and checked against the Lean; `ReaderStatusDriver.lean --run` answers one scenario read from standard input |

Supporting metadata/fold/termination modules prove the intermediate list and
projection lemmas. `RegistryReplay.lean` replays a fixed context.
`RegistryAdapterFacts.lean` proves construction exclusions used by the finite
refusal inventory; an excluded construction is not an executed refusal.

## Stories, executions and mutation evidence

The canonical reader register is `simulator/M1-STORIES.md`; Registry stories
live in `simulator/REGISTRY-STORIES.md`. Stable story IDs retain explicit
migration records. `CheckpointTraceDriver.lean` emits local wire-v2 traces,
grid and stories. `RegistryTraceDriver.lean` emits wire-v3 complete economic
transactions; `CheckpointSystemDriver.lean` emits the associated system's
connected 34-cell journeys. Local cases alone do not establish SysReach.

`CheckpointLifecycleExamples.lean` and `RegistryLifecycleExamples.lean`
provide connected witnesses. Runtime subjects in the project root check full
successors, addressed flows and named refusals. Current mutation manifests and
the runner live in `retained-parking/`; model/subject compilation must succeed
before a named runtime failure counts as a kill. Fabricated JavaScript checker
failures and implementation mutants are recorded separately.

The 151 changed contracts and 49 preserved live contracts are checked under
explicit expected types in `retained-parking/ReviewedContracts.lean` and
`PreservedContracts.lean`. Historical identities retain their dispositions;
retired contracts do not count as current proofs or fresh mutation passes.
`NO-OWNER-EXIT-DISPOSITIONS.md` records each statement the owner-exit removal
retired, changed or replaced; `REQUEST-LIFECYCLE-DISPOSITIONS.md` does the same
for the request lifecycle, which replaced the retraction and the early rejection;
`INCEPTION-AT-BOOKING-DISPOSITIONS.md` for the move of a registration's
validation from the fold to the booking.
The pre-D-036 retirement ledger remains `traceability.csv`.

Read [the Registry design](../docs/design/registry-as-mpfs.md) for model limits
and [the simulator guide](../simulator/README.md) for replay commands.

## Statements: ACDC admission, the revocation mirror, delegation

`CardanoKeri/Statements/` is a **separate Lake library**,
`CardanoKeriStatements`, that is *not* a default target: `lake build`
never touches it, so the zero-`sorry` gate above is unaffected. It holds
the specification of the 2026-09-10 design
(`docs/design/credential-verification.md`; #391, #392, #292) as repaired
by the statement audit and the invariant review of the same day: four
models, four statement files, four proof-side helper files and one probe
file.

| Module | Model | Statements |
|---|---|---|
| `Statements/History.lean` | key-state history with back-pointers, approval position (KERI rules B1–B3), `cover`, the seal walk over well-formed TEL events, anchors | `HistoryGoals.lean` H1–H12, S1–S8 (proved) |
| `Statements/Mirror.lean` | per-registry revoked set with its inception anchor, `open`, permissionless `push`, `reanchor`, `miss` | `MirrorGoals.lean` M1–M13 (proved) |
| `Statements/Credential.lean` | ACDC chain admission with policy links and registry anchors, bound to the actor; the cage, `evict` on evidence, `expire`, `gate` | `CredentialGoals.lean` C1–C20 (proved) |
| `Statements/Delegation.lean` | approval certificates with position and anchor, delegated `dip`/`drt` with re-validation, rule-B superseding, ancestry | `DelegationGoals.lean` D1–D18 (proved) |
| `Statements/Probes.lean` | 39 executable `#guard` scenarios from the invariant review, with controls; the build fails if any scenario changes outcome | — |

```
cd lean
lake build CardanoKeriStatements   # zero sorry; probes run at build
```

`STATEMENTS-ATOMS.md` is the theorem ledger (ruling, witness of the
antecedent, falsifying mutant, kind, status), the semantic-atom ledger,
the dispositions of the invariant review and the explicit residuals.
All 71 statements are proved: `#print axioms` reports at most `propext`,
`Quot.sound` and `Classical.choice`, never `sorryAx`. Proof-side lemmas
live in `Statements/*Helpers.lean`.

## Checkpoint freshness (#725)

`CardanoKeri/Freshness/` is a separate Lake library, `CardanoKeriFreshness`,
not a default target. It models freshness of a checkpoint as ruled
(R1–R19, quoted in `docs/design/checkpoint-freshness.md`): the attestation
policy, consuming as keys and as anchors, willing and unwilling controllers,
public and private witnesses, and the refutable suspension claim.

| Module | Content |
|---|---|
| `Freshness/Machine.lean` | state, actions, `step`, `Reach` |
| `Freshness/Scenarios.lean` | the stories as replayed traces, checked by `#guard` |
| `Freshness/Goals.lean` | 103 theorems: guarantees, stories, inversions (all proved) |
| `Freshness/Lemmas.lean` | proof-side lemmas and invariants; states no guarantee |

```
cd lean
lake build CardanoKeriFreshness   # zero sorry; CI audits its axioms
```

`FRESHNESS-MUTANTS.md` is the theorem, witness and mutant ledger;
`freshness-mutants/run.sh` reruns the mutation campaign. The playable
simulation is `simulator/freshness/`.

## Files outside the libraries

`lake build` elaborates only what a library root imports. The drivers, checks and mutation subjects beside
the libraries are listed in `standalone-files.tsv`, each with what a hosted job does with it: elaborate it,
run it, or leave it out, with the reason. `check-standalone-files.sh` carries the list out and fails on a
Lean file that is in no library and has no row, and on a row whose file is gone. Locally:
`just check-lean-standalone-files`.

## The same model under other names

`names/run.sh OLD-LEAN-DIR NEW-LEAN-DIR MAP [ALLOWANCE]` says whether a new build of the model is
the old one under other names, and names every difference. Both directories are built first
(`lake build CardanoKeri CardanoKeriStatements CardanoKeriFreshness`). It compares the compiled
declarations of the modules under `CardanoKeri`: the kind (abbreviation, unsafe, partial and
registration as an instance included), the type with its texts, the value of a definition, the
constructors and fields in their order.

`MAP` has one line for each renamed declaration, `old full name → new full name`. What the compiler
derives from a renamed declaration follows it. A declaration written by hand under a renamed name
(`T.lemma` when `T` is renamed) needs a line of its own, and so does a derived instance whose own
name changes. A map that gives a declaration the name another old declaration had is refused. Only
the project's own declarations are renamed: a constant of Singular or of Lean is never moved.

A value of a definition that differs only in a text it holds, as a derived instance does, is listed
in `ALLOWANCE`, one line for each occurrence: the old declaration, the number of the occurrence
among the texts of that value, the old text and the new one, separated by tabs. A line is used once;
a second occurrence that it matches is refused. A text in a type is never allowed.

The two builds must rest on the same foundations: `lakefile.lean`, `lake-manifest.json`,
`lean-toolchain` and the files under `retired-singular/` are equal, none of them nor any module of
the model is a link or a special file, the checkout of Singular is at the pinned revision with no
changed file, every source module is built from its present source, and both builds load the same
modules beside the project's own.

The run lists every declaration that moved, old and new full name, as given by the map or derived
from it. The list is for the reader of a renaming; it checks nothing.

The comparison does not see proofs (the build checks them), attributes other than the registration
of an instance (a `simp` set among them), notations, or a source file that no library contains.
A definition's equation lemmas are generated where a proof asks for them, so a change of a proof
can add or remove some; they are reported as new or missing, like any other declaration.
`names/selftest.sh` shows each difference it must refuse, planted in a copy of the model.

The hosted job "Names" runs that self-test on every change. A change of `names/renaming.map` claims a
renaming, and `names/since-base.sh BASE-REVISION` then holds it to the claim: the model is compared
under the map, with `names/renaming.allowance` when there is one, and `names/contracts.sh` requires
the title, hash and compiled code of every script of the blueprint to be the base's.
`names/contracts-selftest.sh` shows that a changed constant is refused. The map stays in the tree; the
next renaming replaces its content.

## Pinned Singular dependency (#381; successor to #478)

KERI pins public Singular main commit
`9607477bd9f70a24d04d847bb428f80e3c19f13b`,
Git tree `2979dcfc58b092313b0ce7fa0493722539b9ea65`. This merged commit has
the same source tree as the previously pinned branch commit. Both projects declare
`leanprover/lean4:v4.27.0`. `lakefile.lean` and `lake-manifest.json` pin the
Git dependency; `flake.nix` and `flake.lock` pin its source and compiler.
The compiler comes from nixpkgs `7f4e8517083e42a1b38907598dadc02c7235b30e`.
The GitHub source NAR is
`sha256-vV5/4mW4O4NwAsr8rAyTZUhH3pvqlBmsAJQIHUqTVfA=`; the fixed-output
Git checkout retains Lake's required commit and tree metadata as deterministic
loose Git objects, independent of the fetched pack layout. Its NAR hash is
`sha256-Pv45FlCcNHxp97iddexrEcNA0bjAcmSoY+wkw3ZlvTU=`.

From a clean checkout, in order:

```sh
# At repository root: sandboxed, cache-free build and controls, also in just ci.
just check-singular-lean
# To retain readable receipts in a chosen directory:
nix run --no-write-lock-file ./lean#singular-dependency -- "$PWD/lean-receipts"
# Interactive Lake use (Git access is required for the first resolution):
cd lean
nix shell --no-write-lock-file .#lean --command lake update singular
nix shell --no-write-lock-file .#lean --command lake build CardanoKeri CardanoKeriStatements Singular
nix shell --no-write-lock-file .#lean --command lake env lean SingularDependencyProbe.lean
```

The Nix check starts without build products, re-resolves Lake against a
fixed-output Git checkout without network, requires byte-identical locks and
clean source at the pin, and builds all three library targets. Receipts retain
the compiler version, consumer identity, source/lock hashes, build output,
axiom report and rejected controls. The dedicated hosted CI job retains these
receipts for 14 days, including its build log on failure. Missing dependency
source and an invalid lock are errors, with executable refusal controls.
The existing required Lean CI status explicitly checks this dependency job's
result with `if: always()`: failure, cancellation or skip cannot become a
successful skipped required status. Repository branch protection is unchanged.

`CardanoKeri.singular_step_binding` states: **Given** any
`Singular.RegistryState`, **when** `Singular.step` executes
`Singular.canonicalRequest .updateActive`, **then** it returns
`.error "edge-inadmissible"`. This is the pinned model's excluded-edge
boundary (`allowed`, `canonicalRequest`, `refusal`, `step` in
[`Singular/Model/Fold.lean`](https://github.com/lambdasistemi/singular/blob/9607477bd9f70a24d04d847bb428f80e3c19f13b/lean/Singular/Model/Fold.lean)).
The proof uses `rfl`; its axiom closure is exactly `propext` and `Quot.sound`,
already used by upstream `step` and allowed by KERI's trust policy.
`SingularDependencyProbe.lean` executes that request on an empty fixture and
checks that `insertActive` without approval instead returns `no-approval`.
The check rejects a changed expected error and a substituted action by
executing the guards; this is a finite API check, not a lifecycle journey.
It also injects an unproved binding in a disposable control and requires the
same axiom policy to reject its `sorryAx` dependency.

The dependency check establishes the pinned import and compiler boundary. The
retained-output model additionally executes imported booking and fold judgments
and proves its own correspondence contracts. Neither class of evidence proves
production Aiken/Haskell correspondence or discharges consumer authentication
(#439) and the production request lifecycle, whose model is
`RegistryRequestLifecycle.lean` (#468).
