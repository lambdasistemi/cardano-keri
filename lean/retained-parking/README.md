# Verify retained custody and the key made terminal

The current campaigns execute the actual model definitions and complete finite
fixtures. Each subject must compile against an unchanged baseline and its
mutant before execution. Only its bound runtime assertion, a whole line of the
subject's output, counts as a kill.
A proof failure, missing import, timeout or unrelated error is not a kill.

| Campaign | Cases | Evidence |
| --- | --- | --- |
| `checkpoint-atoms.json` | 52 | Local decidable mirror and observation mutations, including the commitment a conviction reveals (the key state, evidence, payee and window it names, its one-slot age, that a top-up, a freeze and a poison keep it, its burn, and that it is open for this AID and this deployment); complete result checks |
| `checkpoint-mutants.json` | 5 | Convicted refusal, convicted keys and addressed conviction flows |
| `registry-mutants.json` | 21 | Token/output/minimum ADA, live-booking refusal, custody tails, binding domain, generation and plugin; the return's deadline, balance and registration-only guards |
| `samaritan-mutants.json` | 4 | Actual constructor domain, request funding, premium and external fee |
| `application-mutants.json` | 62 | KERI's application on the application-held model: foreign registry, retraction window, carrier floor, exact request contents, holding address committed to the checkpoint validator, checkpoint validator distinct from the application, deadline, configuration reference, one approval, the inception evidence at the booking, that the initial datum the request carries is the initial checkpoint state (each of sequence number, epoch, poison, freeze, top-up, birth slot and refund address, a convicted datum, the AID, one premium in the pool, a refund address a checkpoint can record), fold deadline, holding at the committed address, exact holding, the delivered datum, the closed application mint (unchecked, and each justified configuration token, approval, burn and termination burn dropped), treasury donation, approval burn, return deadline, refund amount and address, active burn, uncovered inputs; the termination booking (the convicted datum, its key, the checkpoint validator's address, the minimum ADA, the active token held, the request's shape and exact lovelace each way, the registry's state policy, one approval per booking, the justified approval), the spent reference, identifier and native position read into the receipt, the terminating fold's configuration reference and treasury donation, and the checkpoint validator's release (convicted datum, one approval), and the registry and checkpoint terms and configuration tip used by both booking paths |
| `reader-status-mutants.json` | 70 | 70 executions of 66 distinct edits: 64 edits have one row each, and two, the holder's credential left unchecked and its quantity left positive, have three rows each. The reader's status: the authenticated context, a holder deciding beside a history that refuses it (complete or not), a history that refutes itself whatever it names, the members an incomplete history is replayed from (the creation, a key not taken as active, a termination or a registration not accounted for), the point and the asset of the holding observation, the point, the registry and the completeness of the history (for the leaf, and for refusing a holder), the replay (a registration of a key the registry already knows, a termination of a key that is not active, a fold without a change), the holder's credential, quantity and identifier, the convicted checkpoint and the termination request, two holders, the claimed and the suspended checkpoint (the credential, quantity and identifier of the holder, which of the two is answered, a refusing history beside it, the holder named), every cell of the table of custody, history and leaf (each deciding cell changed, and each refusing cell given a status: a missing token, no evidence, a holder against the history, a registered key without its holder, an inconsistent holding), and the holder the answer names |

The application campaign rebuilds `Application.lean` and its vectors from the
mutated source and requires each committed row of `lean/application-vectors.json`
to keep its verdict; a mutant is killed only by the row it is bound to. The
reader's status campaign does the same with `ReaderStatus.lean`, its vectors
and `lean/reader-status-vectors.json`: each committed row's own evidence must
keep its committed answer.

The reader's status campaign also requires each mutant to break the proof of
every theorem its row names, in `CardanoKeri/ReaderStatusGoals.lean`: an error
inside that theorem, or `sorryAx` among its axioms when it rests on a lemma that
no longer proves. The unmutated file must prove every named theorem, and a name
that is no theorem of the file is refused. The row stays what counts as the kill;
the theorem is required on top of it. It shows that the proof no longer goes
through, not that the statement is false of the mutated model. The number of
cases is stated on the command line, so a dropped case is refused; `--parts` runs
them in up to eight parts side by side, each with its own baseline. The hosted
Lean job runs all of them.

The economic campaign compiles the exact definition prefix of `Samaritan.lean`
without its proof suffix. It tests definitions, not whether a modified proof
script happens to elaborate. The full unmodified module is built and audited
separately. Whole-pending tail mutations are detected by reconstruction refusal;
they demonstrate lost valid execution, not acceptance of a malformed successor.

Run each with the project compiler and a fresh, nonexistent receipt directory:

```sh
node lean/retained-parking/run-registry-mutants.mjs RECEIPTS Registry
node lean/retained-parking/run-registry-mutants.mjs RECEIPTS Checkpoint
node lean/retained-parking/run-registry-mutants.mjs RECEIPTS Checkpoint checkpoint-atoms.json
node lean/retained-parking/run-registry-mutants.mjs RECEIPTS Samaritan
node lean/retained-parking/run-registry-mutants.mjs RECEIPTS Application
node lean/retained-parking/run-registry-mutants.mjs RECEIPTS ReaderStatus --cases=70 --parts=6
```

Set `LEAN_BIN` to the project's pinned compiler if it is not on PATH. Each run
records exact sources, commands, model/subject compilation, exits and bound
failures. Finite mutation coverage does not prove that no other fault survives.

`rival-validity-mutants.mjs` changes the rule on a rival of a rotated checkpoint,
one condition at a time, and evaluates the original and the changed definition on
the same tip and rival. Each row states both outcomes. A hosted job runs it; by
hand, from `lean/`, after `lake build`:

```sh
nix shell .#lean nixpkgs#nodejs --command node retained-parking/rival-validity-mutants.mjs
```

`conviction-quorum-mutants.mjs` changes the outgoing witness minimum of a registry
with a fault bound, one condition at a time. Each row states both outcomes for a
conviction, and, where the advance shares the definition, for the advance; a control
shows that the refused rival convicts once the minimum is dropped. On 2026-12-31 every
one of its 21 changes reported its specified verdicts, and the control reported. A
hosted job runs it; by hand:

```sh
nix shell .#lean nixpkgs#nodejs --command node retained-parking/conviction-quorum-mutants.mjs
```

The `run-system-implementation-mutants.mjs` cases alter the JavaScript
certificate adapter. They cover the consumed request, stored context, booked
time, refund and pool, and the subject of rotation, deposit and poison evidence.
They are implementation mutants. The separate foreign-context receipt controls
are type-interface checks. Neither category is counted as a Lean model mutant.
The hosted Simulator gates job runs the implementation mutants.

`ReviewedContracts.lean` checks all 151 revised exact contracts and
`PreservedContracts.lean` checks 49 preserved contracts. `theorem-stories.json`
binds 676 lifecycle, transport and application theorem identities, their source narratives,
complete formal Given/Then and source hashes. `story-bindings.mjs` rejects drift;
compilation remains the authority on the propositions and axiom closure.

The earlier mutation ledgers and receipts remain historical at their recorded
revisions. In particular, their 79-atom/20-theorem denominator is not a fresh
result for this revision. The owner-exit removal retired the parking, revival
and close mutants (31 of them, listed with reasons in
`../NO-OWNER-EXIT-DISPOSITIONS.md`); the old system-revival guard has no
current counterpart; exact stored-origin
and pending-request completion have separate actual-system evidence.

Production validators and builders require their own two implementation layers
and independent acceptance. These model and simulator checks do not supply it.
