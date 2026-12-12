# What the Lean left open, and what the simulator decided

The Lean (`lean/CardanoKeri/Freshness/Machine.lean`, `Goals.lean`, `Scenarios.lean`) is the only authority. Each point below
is one the Lean did not settle, how it was settled, which outside source settled it, or why it stays open. Nothing was
settled by editing the Lean.

Model identities this record and the simulator are bound to (sha256): `Machine.lean` 18bb2a25c75d…, `Goals.lean`
f5cbfea81283…, `Scenarios.lean` 6189b8131d71…, `FRESHNESS-MUTANTS.md` 9600305bdbd4…, `mutants.tsv` 2596d002ff5f…. A change of
any of them reopens the candidate: the corpus is regenerated from the driver, and the gates say what moved.

## 1. Decided by the Lean itself

- **Refusal names.** `Refusal` names all 44, and each `step` guard throws one. Nothing was named from outside. The
  scenario gate reconciles them both ways: the set of constructors, and the count of decision sites per name (`throw .x` in
  `Machine.lean` against `refuse('x')` or `return 'x'` in the core's machine), so a renamed, added or dropped site is red.
- **The step.** `step : State → Action → Except Refusal State`, with `replay` and `Reach`. The core transcribes it. There is
  no relation and no flow record: a step's effect is the post-state, and value moves are the logs `payouts`, `slashed`,
  `reposts`.
- **Oracle surface.** The driver `FreshnessTraceDriver.lean` runs `step` itself and prints derived `ToJson` only. A cell is
  `{action, result}`; a refused step is `{"err": name}`, an accepted one `{"ok": <the top-level fields of the post-state that
  changed>}`. The core applies the same diff to the stored input state and compares it with its own post-state.

## 2. Not in the Lean, decided here

| point | decision | settled by |
|---|---|---|
| what a step "exhibits" for each of the 103 declarations | one row per declaration, keyed by its exact name: `exhibited` is the antecedent holding non-vacuously at that step, `holds` the consequent. Success theorems (`*_ok_iff`) are checked in both directions and on the exact post-state; refusal theorems on every clause whose antecedent holds; invariants over a reachable state on every state of a run; step theorems on the matching action; universal theorems against a battery of moves from the state (a spend or read for every consumer, party, key, bound and attestation shape the state suggests) | the statements in `Goals.lean` |
| existential theorems (`∃ s, Reach s ∧ …`) | the row evaluates the body on the states of a story; it must be exhibited by the story the ledger names in its Witness column, and a core that loses the capability turns the row red | `FRESHNESS-MUTANTS.md`, column Witness |
| progress theorems (`willing_controller_attests_privately`, `unfollowable_rotation_is_suspendable`, `committed_unfollowable_claim_settles`) | executed as the constructive path the statement names (queries then the mint; claim, one window of time, settlement) and compared with the statement's conclusions | the statements |
| `private_witnesses_drag_without_bound` quantifies over every delay `D` | the row reports the drag it finds; the scenario gate scales the story's own delay over 1, 10³, 10⁶ and 2⁴⁰ and requires the witness each time | the statement |
| theorem statements that quantify over "every attestation" | a battery: none, every token's, one naming a later establishment event, one with a changed event number | the statements |
| helper definitions the statements spell out (`namesState`, `namesLatest`, `canSign`, `receiptRoster`) | the rows restate them apart from the machine's own copy, so a change of the machine's helper is seen by the row | the statements |
| naturals | exact to 2⁵³ − 1. Every field of the state, every field of an action, and every sum the machine computes (`now + 1`, `now + by`, `openedAt + window`, `freezeBond + bond`, `attestedAt + maxAge`, `to + 1`, the outgoing quorum `n + faultBound`) is checked; a value beyond is refused `invalid-nat/<field>` and a state or action that is not a value of the Lean type `invalid-state/<field>`, `invalid-action`. A registration the machine does not admit is refused `not-enrolled`. These four names are the simulator's boundary, not Lean refusals | the simulator's contract |
| stories 29–33 and several forks | stories the Lean does not have: the log's own bookkeeping, an attestation from before the rotation (story 31), a suspended checkpoint refusing anchored content (32), a claim on the second of two rotations that install the same keys (33), the same keys at a later event (30). Each exists because a mutant of the machine survived without it (see the mutant ledger below). They are folded by the Lean driver like every other story | the mutant ledger |
| three named consumers beyond `Scenarios.lean` | `generous` (two witnesses, at most 100 old) and two inline consumers in stories 03 and 30 | the stories that need them |
| cast and vocabulary | Alice (the controller), Hal (a hunter), Mallory (the attacker) are the cast of the existing checkpoint simulator; "time" for the Lean's one clock; the three rooms ("following the log", "a claim is open", "suspended") name combinations of `claim` and `suspended`; the Lean has no such word | prior simulators; the Lean's field names |
| what each stakeholder holds and wants, and the tag on each move (public KERI data, a signature, an own act) | read off the guards: `canSign` for a signature, `obtains` for public data | `Machine.lean` |

## 3. Refusals no story reaches

`notPreRotated` needs a log with no establishment event and `notCommittedKeys` a rotation signed by keys other than the
committed next: no accepted step builds either state (the first establishment event is the inception, and `rotate` installs
`ks.next` as the key). The corpus meets both from two seeded unreachable states (a log emptied; a rotation whose key is
replaced), and the scenario gate lists them in `UNREACHABLE_BY_STORY` and fails if a story ever meets them.

## 4. Disagreements between a doc comment, a story and a definition

1. **One instant per observation.** `State.next` says a reply, a receipt, a publicity change or a transaction happens strictly
   after everything before it, so "no two observations share an instant". `serve`, `leak`, `compromise` and `forge` do not
   advance `now`, and `tick 0` does not either. Nothing in `Goals.lean` depends on the stronger claim, but the sentence is
   wider than the definitions. Played as the definitions have it.
2. **`spend` has no `acts` guard; `consume` does.** An unwilling controller submitting a spend is refused `cannotSign`, not
   `unwillingController`; `spend_refusals` agrees with the definition. Recorded because the sibling `consume_refusals` names
   `unwillingController` first.
3. **A claimant may refute its own claim.** `refuted_claimant_loses_its_stake` says so for the distinct case and
   `refuted_suspender_loses_the_bond` covers both: the claimant refuting itself moves its own stake back. Played as written
   (story 33 ends this way).
4. **Replies carry any `dt` when forged.** `forge` takes `dt` freely, so a witness key in the attacker's hands dates a reply up to
   the mint's upper bound, and the attested time is the oldest such date. This is what `compromisedListed` pays for in
   `fresh_spend_signer_was_current`; no theorem bounds it further. Shown, not changed (story 03, the forged replies).
5. **`jointBy` is used only by statements.** The machine never calls it. Its Lean mutant (`joint-by-untimed`) is therefore
   invisible to a replay of the Lean's own steps and is caught only by the theorem row that mentions it.
6. **Doc of `Action.advance`** says it may cross several establishment events at once; `jointlyConfirmed` checks each. Agrees.

## 4b. Mutants the first cut of the corpus did not catch

Run against the twin of the Lean's mutant ledger (90 mutants, 146 ledger pairs), the first corpus left these alive, each
closed by a story or fork rather than by a weaker check: `mint-threshold` (a forged reply with another threshold),
`compromise-refuses` (a witness key taken twice), `names-ee` (two events installing the same keys; story 30),
`suspend-ignores-next` (story 33), `fresh-too-old` for the signer theorem (story 31), `mint-dup` (one witness counted
thrice), `consume-ignores-suspension` (story 32), `advance-keeps-claim` (waiting out the window after an advance),
`fresh-not-minted` (an otherwise good attestation that was never minted). Two of the ledger's claims were wider than a replay
can show: helper mutants (`under-swapped`, `unlisted-swapped`, …) change both sides of a statement that quotes the helper, so
those pairs are held to "the corpus or some row goes red", not to one named row.

## 5. Open, escalated nothing

No behaviour was found that the Lean should rule on. The surprising-but-permitted behaviours (lagging witnesses satisfying a
low minimum; a rotation that replaces the roster satisfying any minimum; a leaked key accepted by a consumer requiring no
freshness; an unrefuted claim suspending a healthy checkpoint) are exactly the Lean's own existential theorems and are
played as such in stories 05, 06, 01 and 21.
