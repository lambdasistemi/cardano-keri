# The project's words

For a worked example of booking, folding and advancing a checkpoint, see [the registry journey](../user/registry-journey.md).

You are reading these pages for the first time, and every page uses the same
dozen words: poison, hunter, pool, premium, juvenility, convicted. This page is
where each of them is decided: what it means, why it was kept when readers
objected to it, and what it was kept over. Every other page repeats the
meaning in one clause the first time it uses the word, so you never need to
come back here; this page exists so that the clause is the same everywhere.

The words below are the project's own. KERI's words — AID, KEL, inception,
rotation, witness, toad, receipt, duplicity — keep KERI's meaning; the
[KERI primer](../keri-primer.md) introduces them and the simulator's story file
links each to its clause of the specification.

## Where the words sit

```mermaid
flowchart TB
    start(( )) --> KeyUnknown["<b>Key unknown</b><br/>register — the conviction bond D_reg, the freeze bond B and the pool are posted"]
    KeyUnknown -->|register| Live["<b>Checkpoint live</b><br/>rotate — a hunter lands it; the premium P goes to the payee it names when the pool covers it<br/>poison — the owner's lock#59; any witnessed rotation clears it<br/>freeze — B goes to the payee the freeze names when the pool is below P<br/>deposit — a rotation that refills B"]
    Live -->|duplicity proof| Convicted["<b>Checkpoint convicted</b><br/>no local exit#59; a booked termination moves the token to the request"]
    Convicted -->|associated consuming Registry fold| KeyTerminal["<b>Key terminal</b><br/>token burned#59; registry key terminal for good"]
```

A consumer trusts a live checkpoint only once it is at least the juvenility window `W` old (`born_at + W ≤ now`). There is no owner exit: no close, no parked output and
no revival; only a conviction ends a checkpoint.

A conviction pays the addressed D/B/pool flows defined by Checkpoint.
`Samaritan.Reap` describes termination booking after conviction.
Its booker avoids a loss only when the booking premium covers the external
booking fee. Addressed self-fold recovery has additional accepted-fold and
output-destination premises.

## The decision record

Two independent readers of the onboarding material, in September 2026, met
these words on every page before any page defined them, and objected to some
of the names themselves. The table records each objection, the alternatives
weighed, and the outcome. The outcome for every word is *keep and define*: a
rename would also rename a Lean definition, a simulator transition or a
planned `ckeri` command, and that cost is recorded in the last column rather
than paid here.

| Word | What it means (the clause every page uses) | The readers' objection | Alternatives weighed | Outcome and the cost of renaming |
|---|---|---|---|---|
| **poison** | The owner's own lock on the checkpoint: a declaration the current key quorum authorizes at its threshold that makes the checkpoint unconsumable until a witnessed rotation clears it. | Reads as an attack on the identity when it is the owner's defence against a thief holding the current keys. | *lock* (collides with locking a UTxO at a script), *hold* and *seal* (ACDC and KERI already use *seal*), *alarm*. | Keep and define. Renaming touches `Checkpoint.lean`, both simulators and the planned `ckeri poison` command. |
| **hunter** | Anyone who lands an owner's rotation on chain, the premium going to the payee the submission names when the pool covers it, or who freezes a checkpoint whose pool is below the premium. | Reads as a bounty hunter, when the ordinary paid work is relaying valid rotations. | *relayer* (already names the unpaid role that submits what the owner signed), *keeper* (another ecosystem's word), *operator* (collides with the stake-pool operator). | Keep and define. The simulator's cast, the Lean economics and the planned hunter daemon all use it. |
| **juvenility window** `W` | The age a checkpoint must reach, counted from `born_at`, the booking's validity upper bound, which can precede the fold, before a consumer trusts it. | Infantilises what is a consumer-side aging rule. | *maturity window*, *settling window*, *aging window*, *quarantine*. | Keep and define. `W`, `born_at` and the refusal `juvenile` are in the Lean, the API and the simulators. |
| **the reap** | Retired. It named the owner's close, which the design no longer has: there is no owner exit. | An agricultural metaphor; and older pages used *reap* for something else, a hunter consuming a paused checkpoint after a grace period. | *close*, *leave*, *retire*. | Retired with the close. `Samaritan.Reap` keeps the name as a Lean file and models termination booking after conviction. |
| **the cage** | An MPFS store: a Merkle Patricia Forestry map whose every update passes through one validator. The registry is such a store, made permissionless. | Undefined jargon on the pages that use it. | *store*, *vault*, *registry contract*. | Keep and define. It is the MPFS project's own word for the pattern. |
| **the samaritan** | The economic role of a termination booker; the folder is a separate role, and a request's declared tip is ordinary transaction value, not an automatic payment to a named person. `Samaritan.Reap` models the convicted carrier’s booking split: carrier minimum ADA funds request minimum ADA plus declared tip, and the remainder is the booking premium. Booker non-loss requires that premium to cover the external booking fee; self-fold recovery also requires the theorem’s accepted-fold and addressed-output premises. | Appears as a Lean file name in prose, undefined. | *reaper*, *applier*. | Keep, define, and confine it to the registry design page. |
| **parked** | Retired. It named a retained output after the owner's close, revived by a later rotation; there is no owner exit, so there is no parked state. Parking may return only with an economic model that settles who holds the deposit while parked and how a sponsor is tracked. | None; the objection was to its undefined use. | *dormant*, *closed*, *tombstoned*. | Retired. |
| **checkpoint convicted** | Said of a checkpoint only: a duplicity proof was accepted against it. The token stays with the convicted checkpoint until the termination is booked, then with the request until the fold; the conviction pays the conviction bond to the payee of its commitment and the freeze bond still held and the pool to the refund address. The fold burns the token and makes the key terminal; the alias stays. Nothing reopens a terminal key. | None; the objection was to its undefined use. | *tombstoned*, *burned*. | Keep and define. |
| **key unknown** | The state of a key the registry has no record of. Two refusals name it. The registry simulator's `key-unknown` refuses the termination of a key with no record (a key it records as absent is refused as `not-booked`). The checkpoint simulator's `key-unknown-needs-register` refuses any local step but a registration in this state. | | | Keep and define. |
| **checkpoint live** | A checkpoint that is not convicted, not claimed and not suspended. A consumer may still refuse it, for example while it is poisoned, frozen or younger than `W`. | None. | | Keep and define. |
| **checkpoint claimed** | A bonded claim is open against the checkpoint: that a later rotation, signed by the keys the checkpoint committed as next, lacks the outgoing quorum. The rotation and its signatures are checked; that its receipts are missing is the claimant's assertion and is not checked. Its keys are refused while the claim is open; whoever refutes it removes the claim and takes its bond, less a treasury amount. | None. | | Keep and define. |
| **checkpoint suspended** | A claim settled unrefuted: the claimant took back its bond and was paid the freeze bond. Consumers refuse the checkpoint until the claimed rotation arrives with its quorum receipts and the freeze bond is posted again. A suspension is not a conviction. | None. | | Keep and define. |
| **key active** | The state of a registered key that is not terminal: its checkpoint is live, claimed, suspended or convicted, or its termination is booked and not yet folded. | | | Keep and define. |
| **key terminal** | The state after a duplicity proof and its associated consuming Registry fold. Nothing reopens it. | | | Keep and define. |
| **freeze bond** `B` | What a freeze pays to the payee it names when the owner's pool is below the premium; a `deposit` rotation refills it. | Older pages call the same money the *delay bond*. | *delay bond* (the retired enforcement economy's name). | Keep and define; *delay bond* is not used for the accepted design. |
| **conviction bond** `D_reg` | The stake a duplicity proof seizes. Never a fee source. | Older pages call it the *divergence bond*, the *registration bond* or the *deposit*. | *registration bond* (survives only as the shipped V1 deployment parameter). | Keep and define. |
| **the pool** | The owner's advance funds, from which the premium is paid; anyone may top it up. | Collides with the *witness pool* and the *stake pool*. | *advance fund*, *purse*. | Keep and define; the other two pools are always written with their qualifier. |
| **premium** `P` | The fee the pool pays to the payee the submitter names when it lands a rotation, if the pool covers it. | None; the objection was to its undefined use. | *fee*, *bounty* (retired with the enforcement economy), *tip* (the registry's declared tip, a different amount: ordinary transaction value that the spender of a request may keep). | Keep and define. |

## The name of the design

Issues, pull requests and the wiki from September 2026 name the design after
the first milestone's code followed by the word *return*: the return, inside the
first milestone, from an abandoned enforcement economy to a checkpoint that only
projects key state. That name tells a newcomer nothing, so reader-facing pages
say **the accepted design**, or **the model** where they mean the Lean model,
and [What the release does](../what-it-does.md) says which part of it the release
implements.

## Where else the words are fixed

- The simulator's story file, `simulator/M1-STORIES.md`, carries a glossary
  with the same clauses.
- The [consumer checklist](../user/consumer-checklist.md) is the shortest
  page that uses most of them, and a good place to see the clauses in use.
