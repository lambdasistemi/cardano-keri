# What the Lean left open, and what the simulator decided

The Lean (`lean/CardanoKeri/Freshness/Machine.lean`, `Goals.lean`, `Scenarios.lean`) is the only authority. Each point below
is one the Lean did not settle, how it was settled, which outside source settled it, or why it stays open. Nothing was
settled by editing the Lean.

Model identities this record and the simulator are bound to (sha256): `Machine.lean` 18bb2a25c75d…, `Goals.lean`
f5cbfea81283…, `Scenarios.lean` 6189b8131d71…, `FRESHNESS-MUTANTS.md` a1b9ff5977b0…, `mutants.tsv` 0daf171727e5…. A change of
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
| theorem statements that quantify over "every attestation" | a battery: none, every token's (all of them, not a prefix), one naming a later establishment event, and every token with a changed event number | the statements |
| helper definitions the statements spell out (`namesState`, `namesLatest`, `canSign`, `receiptRoster`) | the rows restate them apart from the machine's own copy, so a change of the machine's helper is seen by the row | the statements |
| rows beyond 2⁵⁰ | the theorem rows add and ask hypothetical moves (one instant on, one witness asked) in the exact domain; a row is evaluated only where every number of its step is at most 2⁵⁰, and otherwise reports *not evaluated*, which is no verdict and never *broken* (the machine itself stays exact to 2⁵³ − 1) | the simulator's contract |
| naturals | exact to 2⁵³ − 1. Every field of the state, every field of an action, and every sum the machine computes (`now + 1`, `now + by`, `openedAt + window`, `freezeBond + bond`, `attestedAt + maxAge`, `to + 1`, the outgoing quorum `n + faultBound`) is checked; a value beyond is refused `invalid-nat/<field>` and a state or action that is not a value of the Lean type `invalid-state/<field>`, `invalid-action`. A registration the machine does not admit is refused `not-enrolled`. These four names are the simulator's boundary, not Lean refusals | the simulator's contract |
| stories 29–33 and several forks | stories the Lean does not have: the log's own bookkeeping, an attestation from before the rotation (story 31), a suspended checkpoint refusing anchored content (32), a claim on the second of two rotations that install the same keys (33), the same keys at a later event (30). Each exists because a mutant of the machine survived without it (see the mutant ledger below). They are folded by the Lean driver like every other story | the mutant ledger |
| three named consumers beyond `Scenarios.lean` | `generous` (two witnesses, at most 100 old) and two inline consumers in stories 03 and 30 | the stories that need them |
| cast and vocabulary | Alice (the controller), Hal (a hunter), Mallory (the attacker) are the cast of the existing checkpoint simulator; "time" for the Lean's one clock; the three rooms ("following the log", "a claim is open", "suspended") name combinations of `claim` and `suspended`; the Lean has no such word | prior simulators; the Lean's field names |
| what each stakeholder holds and wants | the cast's own words: the Lean has parties (`controller`, `hunter`, `attacker`), not stakeholders; what each wants is this simulator's reading of the stories | prior simulators |
| the tag and the words of each move | made from the guards of the move's branch of `step` and from nothing else: the core lists per action the guards that bear on a label (`ACTION_GUARDS`: `obtains`, `canSign`, `fresh s`, `tokens.contains`, `replies.contains`, `privateWitnesses`, `keyNotInLog`, `witnessNotCompromised`, `acts s`, `servedBeyondLog`, `eventNotInLog`), one reading per guard. The scenario gate reads the same list from `Machine.lean` branch by branch and requires equality; requires the words to carry the reading of every guard the branch has and of none it lacks (an unrelated replacement of a label is red); and checks that every one of the 1,917 accepted cells of the Lean corpus, of all 19 kinds, satisfies what its label says (185 of them are labelled with the log the party can obtain). Readings: `leak` needs a key that appears in the log and nothing else; `compromise` needs nothing; `forge` needs a witness key already taken; `mint` needs witness replies the party holds (the attestation is its result); `settle` needs only the claim's window and a willing controller. A consumer's attestation is mentioned only when its requirement is `some _` | `Machine.lean`: `step` |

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

## 4c. Repairs after the independent audit (F1 to F8)

None of these touched the Lean; each has a control in `repair-controls.mjs` that finds the defect in the tree before the repair
and none after it (run by `gate.mjs --selftest`).

- **F1, which key a rotation installs.** `rotate` installs the key the previous establishment event committed (`ks.next`) and
  commits the action's own `next` for the event after. The narration is now made from the state the move is made from
  ("key 61 takes over, committing key 62 as the next"); the scenario gate requires every rotation's narration to equal it.
- **F2, numbers past 2⁵³ − 1.** The Lean's `Nat` has no limit; this page does. A move whose numbers leave the exact domain is
  not played: the page says so in words and records nothing, so no theorem lamp reads it. The core still refuses it by name
  (`invalid-nat/<field>`) and no theorem row reads such a refusal.
- **F3, the observed verdict.** The universal rows (`no_spend_while_suspended`, `no_spend_while_claimed`, `no_anchor_while_suspended`,
  `no_advance_while_suspended`, the starvation, publicity and willingness rows, `settlement_enabled`, `lifting_follows_the_rotation`)
  also require the step's own recorded result to agree: a spend, read or advance made in the antecedent state and recorded as
  accepted turns the row red. The batteries try every party (the attacker too), every token's attestation and, when a story is
  checked, the whole battery rather than a prefix.
- **F4, input to the Lean domain.** `replay` refuses a list that is not a list; `initial` refuses a registration outside the
  domain; `checkCorpus` requires each cell to be exactly `{action, result}`, the action a value of the Lean type, the result
  exactly `{err: a name the Lean has}` or `{ok: changed fields}`, the resulting state in the domain, and checks every grid base
  state used or not.
- **F5, labels.** A move's requirement is worded from its guard: a signature (`spend`: `canSign`); the party's own act
  (including a controller's query, which `query` admits for private witnesses); a public witness endpoint (a query by anyone
  else); the log the party can obtain (`obtains`); a reply or token the party holds (`mint`, `burn`). The battery of
  attestations now includes every token.
- **F6, clauses.** The clause set of every story is pinned (`clauses.json`, written by `pin-stories.mjs`); a clause's identity is
  made from its story, label, position and tie; its words must share a content word with the refusal's own wording, the
  theorem's title or the step's narration; the same words may not stand twice in a story.
- **F7, the page.** The gate requires a click handler on every button drawn, plays the coda of the first stories, and the page's
  own self-test reads the rows the page shows for every step of every story against the pinned exhibits.
- **F8, evidence.** The browser receipt (stories played, both themes, console, and the sha256 of the built page equal to the
  docs page of a `mkdocs build --strict` site and to the republished preview) is in `handoffs/receipts/`.
- **N1, the ledger.** The model branch's ledger correction (`0d558dc6`) is merged: `interact_refusals` is credited to
  `append-ignores-said` (the reused digest, probe `pSaidInteract`), no longer to `unlisted-swapped`; the threshold edit `accepted-ignores-threshold` is not credited to `interact_refusals` (the unchanged interaction proofs compile under it).

## 4d. Repairs after the second audit (class by class)

Each has a control in `repair-controls-8.mjs` written for the class, red on the head before (`09e4c8ba`) and green after.

- **No lamp turns red from the simulator's own limit.** Every row is evaluated only where every number of its step is at most 2⁵⁰; beyond,
  it reports *not evaluated* (shown as such on the page). The control sweeps every kind of move from states whose clock stands at the
  limit and at 2⁵⁰, and requires no broken lamp and a non-empty evaluated set.
- **Rows judge the recorded post-state.** Every hypothetical move a row makes goes through one function that answers with the recorded
  result when the move is the one the step recorded from the state it was made from; no row re-executes the recorded move (the control
  instruments the machine and checks all 918 steps; the three constructive rows, which build a path, are the statement of their
  theorems and are excluded by name).
- **The corpus verifier validates every field.** The whole corpus is checked by type and range, field by field; a story flagged
  unregistered must be a non-enrolment (a valid registration the machine refuses) and must carry no cells; the number of cells replayed
  must equal the number the corpus holds. The control corrupts every wrapper field with wrong-typed and out-of-range values.
- **Labels are readings of guards.** See the tag row above; the words about an attestation follow the consumer's requirement.
- **Ties are judged by the theorem's own row at the story's step.** A refusal or theorem tie names a step of its story; the step must be
  refused with that name, or its row must find the theorem's antecedent there; a theorem clause's claim is the Lean's own title (see 4e). The retired-key clause of story 31 states the minimum and the cutoff; story 5 says its minimum of 4 is below
  `N − M + compromised = 5`.

## 4e. Repairs after the third audit, and what a tie does not establish

- **Every state of the corpus is validated.** The initial state of every story (admitted or not), of every trace and every grid base is
  checked against the Lean type; the initial state of a story the machine does not admit must still equal what `initial` gives; a grid
  offset is bounded by the length of the story it names; a Lean fork cell must be an object. Control: `repair-controls-9.mjs`, F4.
- **Labels.** See the tag row in section 2; the coverage is all 1,917 accepted cells, not a sample.
- **The party follows the clicked actor.** Choosing an actor (pill, move card, figure of the scene) sets the party of every open move form.
- **What a tie does and does not establish.** A theorem clause's claim is the Lean's own title, word for word. The tie names a story step;
  the theorem's own row must find its antecedent there and hold, and for an existential theorem the step must be the one that creates
  the witness. That is all it establishes. It does **not** establish that our prose beside the claim (the clause's *note*, shown as
  "here: …") says the same thing: a note is a remark of ours and is not checked. Where a note is a qualification (story 31: the
  premise of the guarantee, both of its causes, and the case below the premise; story 5: a minimum of 4 is not above N − M + the
  compromised witnesses = 5; story 25: only this controller's refutation is the subject), it is the page's reading of the Lean's
  statement, not a checked claim. A clause re-tied to another theorem now shows that theorem's title as its claim.
- **Title of `fresh_spend_signer_was_current`.** The Lean's bold title names one cause (the rotation lacks the outgoing quorum); the
  statement has two (the key was current within the maximum age, or that). The title is shown as the Lean's name for the theorem; the
  note carries the statement's two causes.

## 5. Open, escalated nothing

No behaviour was found that the Lean should rule on. The surprising-but-permitted behaviours (lagging witnesses satisfying a
low minimum; a rotation that replaces the roster satisfying any minimum; a leaked key accepted by a consumer requiring no
freshness; an unrefuted claim suspending a healthy checkpoint) are exactly the Lean's own existential theorems and are
played as such in stories 05, 06, 01 and 21.
