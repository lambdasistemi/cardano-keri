<!--
Sync impact report, 2027-01-01: 3.0.0 -> 3.1.0. Minor: principle XIV is
expanded with the identifiers a new registry refuses. Authority: the
operator's ruling of 2026-12-31 on #1006, to "Shall new registries refuse the
`D` kind, the single public key that can rotate, with the rule written in the
Lean model first and then in the contracts?": "ok". The same message said that
`B` stays as it is and `E` is not affected.
Replaced in part: the admission of code `D` under #590.
Amended, principle XIV: the paragraph on identifiers whose inception can be
replaced.
Amended, Governance: the list of recorded instructions adds 2026-12-31.
Dependent guidance synchronized: `lean/EXTERNAL-PREMISES.md`.
Dependent guidance not synchronized: the validators, the builders and the pages
on what can register (#1006).
-->
<!--
Sync impact report, 2026-12-28: 2.4.0 -> 3.0.0. Major: principle VI changes
incompatibly. A validator that convicts on exactly KERI's duplicity conformed
until now; in a registry with a witness fault bound it no longer does.
Authority: the operator's rulings of 2026-12-28. To "Should a conviction also
require enough of the old witnesses, so that a late rival rotation without them
is ignored?": "ok, make sure the lean model capture this". To "Does your new
rule replace the September decision, accepting that an identity KERI would
condemn can survive on Cardano?": "yes".
The same version holds the decision of 2026-12-30 on #997: while a claim is
open, every rotation the registry would accept without it is still accepted,
whatever its number, and refutes it; only the settled rotation lifts a
suspension.
Replaced in part: the ruling of 2026-09-11 (Lean correspondence register,
entry 3), for registries with a witness fault bound.
Amended, principle VI: the condition on terminal records and the accepted cost.
Amended, principle XIV: the outgoing minimum binds a conviction.
Amended, principle XIV: which rotation refutes a claim, and what is said of
who can sign the claimed one.
Amended, Governance: the list of recorded instructions adds 2026-12-28 and
2026-12-30.
Dependent guidance synchronized: `lean/EXTERNAL-PREMISES.md` and the pages
listed in the pull request.
Dependent guidance not synchronized: the validators and the builders
([#573](https://github.com/lambdasistemi/cardano-keri/issues/573),
[#997](https://github.com/lambdasistemi/cardano-keri/issues/997)).
-->
<!--
Sync impact report, 2026-12-12: 2.3.0 -> 2.4.0. Minor: principle XIV is
materially expanded with the suspension of a checkpoint superseded by an
authentic rotation. Authority: the operator's rulings of 2026-12-12 on #725:
"The question would be, can we convict it for this? If we can convict it, we
are fine." … "And the reason we convict is that we cannot prove that the old
keys has not been stolen." … "Yeah, I like it. Push it." The ruling amends the
sentence "Conviction requires separate evidence under principle VI". Its
refinements of the same day: "if it's proven false, the hunter has to be
slashed alive"; "the other hunters will try to get that bet by proving him
wrong"; on refusing the keys at once: "Yes, I think that's correct."; on
rollback: "Rollback is always possible"; on the name: "it's not a
conviction ... it's a suspension really"; on the bond: "So it will use the
freeze bond."
Amended, principle XIV: a bonded claim that the authentic rotation following
the checkpoint's establishment event, signed by the committed next keys, lacks
the outgoing quorum suspends the checkpoint unless refuted before it settles;
the checkpoint's keys are refused from the moment the claim is open; a refuted
claim advances the checkpoint and pays its bond to the refuter; a settled
claim pays the freeze bond to the claimant; a suspended checkpoint is refused
by every consumer, as keys and as anchors, until the quorum receipts lift it
and the freeze bond is posted again. A suspension never retires the checkpoint
and never touches its deposit; conviction stays reserved for duplicity.
Amended, Governance: the list of recorded instructions adds 2026-12-12.
Dependent guidance synchronized: AGENTS.md (CLAUDE.md links to it).
Dependent guidance not synchronized: `CardanoKeri.Checkpoint`, the
validators, the builders and `ckeri`, which do not implement the suspension
(the checkpoint machine is the following slice of #725); the claimant's bond
and the window's values are open on #725.
-->
<!--
Sync impact report, 2026-12-08: 2.2.0 -> 2.3.0. Minor: the benefactor role
and the reason it exists are added to principle VI, which materially expands
it, and the role is named in principle XII; three corollaries of principle VI
are corrected to the accepted model. No principle is added or removed.
Authority: the ruling of 2026-10-30 that a checkpoint has no owner exit,
entry 2 of the Lean correspondence register (#435). The Lean followed in #493
(PR #494) and the validators in #495; the operator asked on 2026-12-08 for
this text to follow and ruled on PR #671: "this is not a squatter, this is a
benefactor"; "some entities will be totally unwilling to control their
identities on Cardano, and so the benefactor is a critical role against
unwilling entities that potentially are the entities that produce ACDCs.";
"work on the leftovers in the Constitution. I think the findings are correct,
and we have to make it consistent."
Amended, principle VI: the corollary on duplicate projections no longer relies
on the owner close (someone other than the controller who books an identifier
is a benefactor, a role that exists because some entities, issuers of ACDC
credentials among them, will never act on Cardano; the benefactor pays the
deposit and the fees on the controller's behalf and gains no control, nothing
is redeemable; the booking also funds the freeze bond and the initial pool and
fixes the refund address, with the open design question #672 named; takeover
by a leaked historical key is referred to principle XIV). The corollary on
consumers is rewritten to the consumer model and retitled "consumers resolve
by registry, not by existence": one checkpoint per identifier in a registry,
read by the registry's active token; its rule preferring the projection the
controller had advanced has no counterpart in the model. The example in the
corollary on transaction context names the conviction settlement instead of
the removed owner close. The precedence note names entry 2.
Amended, principle XII: the benefactor is named among the roles; the
application validates a request at booking, whether the controller or a
benefactor books; the clause on gathered evidence covers the benefactor.
Amended, principle XIV: the pointer to the closed #627 is replaced by the
implementation (PR #630) and the preprod evidence (#629).
Amended, Governance: the list of recorded instructions adds 2026-10-30,
2026-12-03 and 2026-12-08.
Dependent guidance synchronized: AGENTS.md (CLAUDE.md links to it), the prose
of lean/CardanoKeri/Application.lean (comments only; the conformance report's
source fingerprint and the Lean revision on the identities page follow) and the
design pages registry-as-mpfs, singular-package-boundary, super-watcher,
trust-model and user-experience now say that the controller or a benefactor
books.
Dependent guidance not synchronized: docs/index.md,
docs/architecture/system.md, docs/architecture/identity-ops.md,
lean/CardanoKeri/InceptionPrefix.lean, lean/EXTERNAL-PREMISES.md and the
signing checklist of the ckeri skill still say that the controller books. The
PR template and the Spec Kit templates need no change.
-->
<!--
Sync impact report, 2026-12-03: 2.1.0 -> 2.2.0. Operator ruling in #627.
Added principle XIV for registry eligibility under historical key compromise.
Updated AGENTS.md and the PR template. Spec Kit templates defer to the constitution.
The ruling and implementation correspondence are tracked in #627 and #435.
-->
<!--
Sync impact report
Version: 2.0.0 -> 2.1.0
Amended: 2026-11-24
Authority: the operator's instructions of 2026-11-24, given when the
registration model was found to prove the inception in the fold instead of
in the booking: "it's the application mint the take the burden of proving the
inception"; "The folder is supposed to be COMPLETELY ignorant of the
application"; "I believe fold is only a singular command"; "so the folder is
a singular role"; "as stated in the singular decisions, there is no
communication between roles aside the chain"; "there is no L2 mechanics in
cardano-keri"; "we have to stay consistent with singular and capitalize the
efforts on that CLI"; "make those points part of the constitution".
Added principles: XII roles meet only on the chain; XIII consistent with
Singular.
Amended: none of principles I to XI.
Synchronized: AGENTS.md (two paragraphs), .github/pull_request_template.md
(one checklist line).
Spec Kit templates: plan-template.md gates already defer to this file; no
migration required.
Open escalations at amendment time: issue #435, the Lean correspondence
register; issue #559, the first correction under principle XII (the Lean and
the validators on main prove the inception in the fold).
Previous amendment: 1.1.0 -> 2.0.0 on 2026-09-11 (principles VII to XI, the
operator's instruction of 2026-09-11; mirrors the Singular constitution
1.0.0).
-->

# cardano-keri Constitution

## Core Principles

### I. Design Before Implementation
Every feature starts in the design loop (`discussion.md`, `docs/`): the
on-chain model, trust assumptions, and invariants are written down and
vetted before any validator or library code lands. Adversarial
cross-model analyses (`vetting/`, `claude/`, `codex/`) are part of the
design record: superseded analyses are annotated, never deleted.
Per-issue specifications live in `specs/`.

### II. On-Chain / Off-Chain Parity
Every on-chain rule (Aiken) has an off-chain counterpart (Haskell) and
vice versa. Cross-layer test vectors are generated, never hand-written:
`offchain/` `gen-vectors` is the single source, and the Aiken tests
consume its output verbatim. A change on one side of the boundary is
incomplete until the other side and the vectors are regenerated in the
same PR.

### III. Protocol Strings and Layouts Are Frozen
Domain-separation strings (e.g. `"cardano-keri/value-write/v1"`),
message layouts, and serialization choices (canonical CBOR,
blake2b_256, Ed25519) are protocol surface. They change only by
introducing a new versioned identifier alongside regenerated vectors —
never silently, even pre-deployment.

### IV. Test-First
RED before GREEN: behavior changes start from a failing test. CI must
*execute* tests, not merely compile them — `aiken check` for on-chain,
the `unit-tests` suite for off-chain. A PR that weakens or skips a
failing test is rejected, not merged.

### V. Public-Repo Hygiene (NON-NEGOTIABLE)
No confidential third-party material and no negotiation notes may enter
the repository — tree, history, or PR refs. Meeting material lives
outside the repository (private archive). Anything intended for the
docs site must survive the question: "may an anonymous visitor read
this?"

### VI. The Chain Projects the KEL (NON-NEGOTIABLE)
**Precedence.** The corollaries below were written against the deployed V1
family on 2026-08-11. Where a corollary and the accepted Lean model disagree,
the Lean governs (principle VII) and the disagreement is an escalation under
principle VIII, never a silent edit of either. The first such escalation, the
convicted registry leaf against "no tombstones, ever", is entry 1 of the
[Lean correspondence register](https://github.com/lambdasistemi/cardano-keri/issues/435);
it was ruled on 2026-09-11 and produced the amended corollary below. Entry 2,
ruled on 2026-10-30, removed the owner exit and produced the amended corollary
on duplicate projections.

The chain projects the KEL; it never originates identity state. Every
identity-state fact written on chain must have a key-event preimage:
a signed KERI event whose exact bytes the transaction carries and the
validators check. A validator may reflect, gate, and refuse — it
may not pronounce. A proposed output asserting something about an
identity which no key event expresses is a wrong design, not an
unfinished one.

**Corollary — tombstones are allowed under conformance** (amended
2026-09-11 and 2026-12-28; until the first of these this corollary read "no
tombstones, ever").
Terminality of conviction may be recorded as the registry's own lifecycle
state, a convicted leaf or a retired key, on one condition: every conviction
the validator accepts is a duplicity as the pinned specification defines it
(the Lean correspondence register, entry 3).
What is recorded is the projection's refusal to serve the identifier again,
not a verdict KERI would not pronounce, and the convict transaction in ledger
history remains the evidence. A terminal record written by a predicate that
does not conform is still a violation.

A registry with a witness fault bound also asks for the outgoing witness
minimum (principle XIV) before it records a conviction. Every conviction is
still a duplicity as KERI defines it. A duplicity without that evidence is not
denied: it is not recorded. **The accepted cost: an identity KERI would condemn
can survive in such a registry.** This replaces, by the operator's ruling of
2026-12-28, the aim taken up by the ruling of 2026-09-11 that no identity KERI
would condemn survives on Cardano because the predicate is narrower. The rest
of that ruling stands, and in a registry without a bound it stands in full.

**Corollary — duplicate projections are not forgeries** (amended
2026-12-08 to follow entry 2 of the Lean correspondence register; until
then this corollary relied on an owner close and said the checkpoint
stayed redeemable by the AID's real controller). A checkpoint
projecting a genuine, controller-signed event is a true projection of an
already-public fact, whoever posts it. Anyone who holds an identifier's
public signed inception and its witnesses' receipts can book it: the
booking checks those KERI signatures and no wallet signature. A registry
holds one checkpoint per identifier; the fold refuses a second request
for a registered identifier (`KeyAlreadyRegistered`), and that request
can only be returned to its refund address from its deadline.

**Someone other than the controller who books an identifier is a
benefactor.** The role exists because some entities will never act on
Cardano, among them the issuers of ACDC credentials such as GLEIF and
the qualified vLEI issuers. A benefactor registers such an identifier
and keeps its checkpoint current from what the entity already publishes,
its signed key event log and its witnesses' receipts, with no
participation from the entity: this is the projection this principle
opens with, made from evidence the benefactor gathers by itself
(principle XII). The benefactor gains no control over the identifier.
The checkpoint carries the keys of the signed key event log, only a
rotation signed by the controller's keys advances it, and nobody can
close it: a checkpoint is alive until it is convicted. The controller
loses nothing by it and can advance the checkpoint.

The benefactor pays the deposit and the fees on the controller's behalf.
The deposit has no exit for whoever paid it; it leaves the checkpoint
only at a conviction, to the convictor. There is nothing to redeem. The
booking also funds the freeze bond and the initial pool, and it names
the refund address, which is fixed for the life of the checkpoint: it
stays the first benefactor's, whoever tops the pool up or clears a
freeze later. What becomes of these funds when the controller forks its
own history is an unresolved design question,
[issue #672](https://github.com/lambdasistemi/cardano-keri/issues/672).

The deposit bears on that case only, a booking paid by someone other
than the controller. Taking an identifier over with a leaked historical
key, by a forked rotation built from an old state and registered or
advanced on chain, is the case of principle XIV and not of the deposit.
Registries created since
[PR #630](https://github.com/lambdasistemi/cardano-keri/pull/630)
enforce that principle; older registries do not.

**Corollary — consumers resolve by registry, not by existence** (amended
2026-12-08 to follow the accepted model; until then this corollary was
titled "consumers disambiguate by use, not by existence" and preferred,
among several projections of one AID, the one the controller had
advanced). A registry holds one checkpoint per identifier: the output at
the checkpoint validator's address that holds the registry's active
token for that identifier. A relying party selects the registry it
trusts and reads that checkpoint; it does not choose among candidates,
and an output without that token is no checkpoint of that registry.
Checkpoints of one identifier in different registries are separate
projections, each read under its own registry. Who registered a
checkpoint changes nothing for a consumer: one registered by a
benefactor advances on any rotation signed by the controller's keys, and
"frozen" names only the state of a checkpoint whose freeze bond has been
taken. The KEL decides and the chain reflects.

**Corollary — transaction context is NOT identity state.** Binding a
payee key hash, a refund address, or a spent `TxOutRef` originates
nothing about the identity: it names who this transaction pays and
which input it consumes. Such binding is always permitted and is
required where value leaves (the conviction settlement in
`checkpoint_register.ak` does it correctly: it pays the convictor key
hash its redeemer names and the refund address the datum carries).
This principle must never be read as an argument against binding
context — unbound context is the #219 defect class, not compliance
with the projection law.

### VII. Lean Is the Behavioral Authority (NON-NEGOTIABLE)
The accepted, revision-bound Lean model under `lean/` MUST govern every
layer that carries behavior: the simulators, the Aiken validators, the
Haskell builders and the `ckeri` command line, the generated vectors and
conformance expectations, the offered-API reference and the docs. An
implementation MUST preserve the model's states, transitions, guards,
accepted and refused outcomes, value flows, token identity and the
evidence each transition requires. Imported code and pinned dependencies
carry the same obligation as code written here.

A passing suite, an existing implementation, an owner's interpretation, a
previous merge or a published release MUST NOT replace the model as the
authority. Contributors MUST NOT change the Lean, its corpus or an expected
result merely to match an implementation. The operator alone corrects the
model, through principle VIII.

**Declared technical gaps.** The model may deliberately not enter an area
because it is too technical, too complicated or too costly to formalize:
cryptographic primitives, serialization, transaction assembly, script
budgets, network discovery. Such a gap MUST be declared in writing, in the
model's documentation and on the affected design page, before any
implementation relies on it. An undeclared gap is a divergence. Whatever the
Lean does state MUST be true of the implementation.

### VIII. Model Errors and Ambiguity Require User Stories (NON-NEGOTIABLE)
If the Lean appears wrong, contradictory, underspecified for the behavior
being claimed, or ambiguous, or if it conflicts with a bound upstream or
consumer model, the contributor MUST stop and escalate to the operator. No
owner may choose one reading silently, weaken a requirement, or build the
other way first.

The escalation is a user story and MUST carry: the actor, action and intended
outcome ("As a ..., I want ..., so that ..."); a concrete starting state and
action, the Lean result or the competing readings, and the implementation's
observed result; the exact model and implementation revisions, definitions,
tickets and evidence, with the limits of that evidence; the user-visible
consequence, the viable alternatives, and the decision needed.

Acceptance, merge and release of the affected behavior and of every claim
that depends on it MUST stay blocked until the operator rules. Independent,
settled work continues. Repairing code that contradicts clear Lean needs no
ruling. A representation choice that preserves observable behavior, and is
checked to, is not a model error.

The ruling MUST be recorded in the repository with its story, in the
[Lean correspondence register](https://github.com/lambdasistemi/cardano-keri/issues/435)
or its successor. The Lean, its statements and proofs, its mutant ledgers and
its exported corpus MUST be updated first; the simulators, the implementation,
the vectors, the docs and release compatibility are then aligned to that
revision. Code is touched last.

### IX. Verify the Whole Claimed Behavior
Every behavior-changing pull request MUST identify its user stories, the
exact Lean revision and definitions it implements, the implementation entry
points, and the executable checks and observations that connect them. The
mapping MUST cover success and the relevant refusals, including who can
supply every signature, receipt and other required input. A representation
refinement MUST explain and check that observable effects are preserved;
matching case names or counts is insufficient.

A lifecycle claim MUST exercise the connected transitions that produce its
starting and final states. Seeding a fixture in the final state, substituting
an asset under another policy, or checking one validator in isolation MUST
NOT be presented as evidence for the missing journey; such a fixture supports
only the narrower check it actually performs, and says so.

Each form of evidence establishes only its own proposition: a source
inspection, a source fact; a Lean proof, its stated theorem; a simulator
replay, the simulated cases; a devnet or preprod claim, the corresponding
transaction and script execution. They MUST NOT be substituted for one
another, and a check MUST be shown to detect a reachable defect at the
boundary it claims.

### X. Acceptance Preserves Evidence and Gaps
Review MUST bind the candidate commit, the model revision, the commands, the
actual results and the remaining coverage gaps. Green CI is necessary for a
merge and does not by itself establish correspondence; the reviewer MUST
inspect what each gate proves, with its positive and negative controls.

An unresolved contradiction or ambiguity MUST NOT be closed as an expected
gap, waived by an owner, or converted into a passing row. Missing evidence
stays unverified. An unmet consumer requirement stays unmet even when the
implementation conforms to a different model. Changing the scope of an
accepted story requires an explicit ruling, and a release MUST NOT claim a
story whose required effects or evidence are missing.

### XI. Apply the Rule to Previous Work
Principles VII to X apply to code and artifacts merged or released before
this amendment. When a retrospective check finds a discrepancy, contributors
MUST record the affected revisions and stories in the register, preserve the
original evidence, and hold dependent acceptance until resolution. A prior
closure or a published release exempts nothing.

Repairs are forward changes. Historical commits, tags, artifacts and receipts
MUST NOT be rewritten to conceal a mismatch. Resolution is the implementation
repair with its evidence, or an explicit ruling followed by the model-first
alignment of principle VIII. Publishing this amendment resolves none of the
entries already in the register.

### XII. Roles Meet Only on the Chain (NON-NEGOTIABLE)
The parties of the protocol are roles: the controller who operates an identity
and may register it, the benefactor who registers an identity it does not
control and keeps its checkpoint current (principle VI), the folder who
processes a registry's pending requests, the hunter who relays a rotation or a
freeze, the convictor, whoever returns an expired request, and the relying
party who reads. **There is no
communication between roles aside from the chain.** A step performed by one
role MUST NOT depend on anything another role hands over off chain: no file,
event, proof, datum, list or message. Whatever a later step needs from an
earlier one is on chain, put there by the transaction of the role that knows
it.

- **No layer-two mechanics.** This repository defines no off-chain protocol
  between parties: no channel, queue, negotiation or agreement whose result
  the chain is later asked to settle. Every step of the protocol is a
  transaction the validators judge by themselves.
- **The application mint carries the burden of proof.** Everything the
  application has to validate about a request is validated at booking,
  whether the controller or a benefactor books, before the approval is
  minted: the inception first, with
  its signatures and receipts, the refund binding, the bonds and the complete
  initial datum. A request on chain is already admitted and carries what its
  processing delivers.
- **The folder is a role of the registry.** The folder belongs to Singular,
  not to this application, and is completely ignorant of it: a folder holds
  the registry's identity, the public chain and its own wallet, and nothing of
  KERI. The fold is Singular's. This repository contributes only an
  application adapter, which recognises a pending request, spends it and burns
  its approval from public chain data; `ckeri` wraps Singular's fold and holds
  no fold logic of its own.
- **Evidence a role gathers by itself is not a message between roles.** Events
  of a KERI log that a benefactor, a hunter or a convictor obtains from the
  log's public witnesses are that role's own input. Where a step relies on such evidence,
  the model MUST declare it as a premise and name the transaction and the
  role that discharge it. A premise left opaque with no such declaration is a
  fault of the model.

A model, a validator, a builder or a command that makes one role wait on
another outside the chain violates this principle even when every check
passes. Where the accepted Lean disagrees with it, the disagreement is an
escalation under principle VIII and the Lean is corrected first; the first
such correction is
[issue #559](https://github.com/lambdasistemi/cardano-keri/issues/559).

### XIII. Consistent with Singular
The registry, its folder, its wallet and its ledger provider are Singular's.
This repository MUST stay consistent with the Singular command line and build
on its code instead of beside it: the same wallet, the same ledger-provider
interface, the same fold, the same rules for time and for settlement. What a
KERI user needs and Singular lacks is built in Singular. A difference from
Singular is a decision recorded in the register with its reason, never a
default.

### XIV. Joint witness confirmation for registry rotations

A registry MUST enforce its configured outgoing witness quorum on every ordinary
rotation, both during historical replay from inception and on live advance. The
transaction must supply receipts over the same signed rotation from enough
distinct witnesses in the authenticated predecessor roster and enough witnesses
in the resulting roster to satisfy the ordinary KERI receipt rule. The registry
determines the outgoing requirement independently of the candidate rotation.
This applies when the roster stays the same or only its threshold changes. A
complete handover can qualify when both quorums receipt it.

The creator fixes the historical witness fault bound F once at registry creation.
For N distinct witnesses in the authenticated predecessor roster, the outgoing
minimum is floor((N + F) / 2) + 1. This is the least M satisfying 2M > N + F.
The previous tally adds no further requirement. If at most F historical witness
keys can sign both branches, two qualifying quorums for that predecessor share
an honest witness. The assumption covers the lifetime of those keys. Progress
requires M available signers. A genuine handover may remain ineligible forever.

The outgoing minimum also binds a conviction (2026-12-28). A rival rotation
convicts only if the registry would have accepted it as the rotation from the
same predecessor: the same bound, the same authenticated predecessor roster,
with receipts over the rival's own signed bytes. In every conviction of such a
registry more than F historical witnesses have therefore signed both branches.
A rival that lacks these receipts has no effect as a conviction, even when it
proves a duplicity (principle VI states this cost).

Enrollment requires a nonempty inception witness roster and an inception tally
between one and the roster size, supported by distinct witness receipts. Every rotation from
inception through the claimed tip must qualify. Later evidence may complete a
missing quorum. Later witness additions cannot cure a witnessless inception.
A missing receipt leaves the proposed successor ineligible. Admission of a
prefix establishes only the history through its tip.

**A registry refuses an identifier whose inception can be replaced**
(2026-12-31). An identifier that is a public key which can rotate, code `D` and
the other transferable key codes, fixes only its first key: whoever holds that
key can sign another inception of the same identifier, with next keys and
witnesses of their own. No new registry registers one, with a witness fault
bound or without, whatever its inception promises. In a registry with a bound
every identifier is therefore the digest of its inception. Without a bound a key
that cannot rotate, code `B`, registers too; two inceptions of it can differ only
in what gives no one a key, a witness or a next event. Registries created before
[#1006](https://github.com/lambdasistemi/cardano-keri/issues/1006) is delivered
keep what they admit.

**A checkpoint can be suspended on a rotation it has not followed** (amended
2026-12-12 and 2026-12-30; until 2026-12-12 this paragraph said that conviction
requires separate evidence under principle VI). Anyone may present a rotation
with a number above the checkpoint's, signed by the keys whose digest the
checkpoint commits as next. Only a holder of those keys can produce it: the
controller, or a thief who has them. The chain cannot tell which, and does not
check that the rotation follows the checkpoint's event in the log. Presenting
it opens a suspension claim that the rotation lacks the outgoing quorum, which
the chain cannot check because the claimant chooses the receipts it shows; so
the claim locks the claimant's own bond, held in the checkpoint output for the
window. From the moment the claim is open, every consumer refuses the
checkpoint's keys: a rotation away from them has been signed, and the claim
decides only the ending. Until the claim settles, during the maturation window
or after it, anyone refutes it with any rotation that the registry would accept
without the claim, whatever its number; the checkpoint advances to that
rotation and the claimant loses the bond, a fixed part to the registry's
treasury and the rest to the refuter. Once the window has elapsed an unrefuted
claim may be settled: the checkpoint is suspended, its freeze bond is paid to
the claimant with the claimant's bond returned, and every consumer refuses it,
whether it reads the checkpoint's keys or content anchored in its log. The
reason is that nothing proves that the old keys were not stolen, and a rotation
without the outgoing quorum is one the registry cannot follow. Witnesses that
such a rotation cuts stay honest and stale and would otherwise keep confirming
the old keys. A suspension is not a conviction: the checkpoint is never retired
from the registry by it, and its deposit is not touched. Only the rotation a
suspension was settled on lifts it: whoever later shows its joint confirmation
lifts the suspension, the checkpoint follows it and the lifter posts the freeze
bond again, while the payout stays paid. A wider rule would
let an old key, confirmed by former witnesses that never saw the controller's
rotation, bring a suspended checkpoint back with a thief's keys. The price is
accepted: a checkpoint settled on a forged rotation stays suspended for good,
unless the forged rotation is itself confirmed or the checkpoint is convicted,
and while no rotation that the registry would accept has its confirmations,
nobody can answer such a claim: the controller's own answers it only once it
has them. A checkpoint settled on the controller's own rotation can be lifted
with that rotation's joint confirmation and the freeze bond posted again. The
claimant's bond and the window are security parameters, long enough that a false claim can be answered and large enough
that an answered one is unbearably expensive; their values are open
([#725](https://github.com/lambdasistemi/cardano-keri/issues/725)). The model
is `lean/CardanoKeri/Checkpoint.lean`, with the log model in
`lean/CardanoKeri/Freshness/`. Registries created before
[#997](https://github.com/lambdasistemi/cardano-keri/issues/997) is delivered
keep the earlier rule: only the claimed rotation, or one with a lower number,
refutes. Conviction for duplicity remains under principle VI, with the outgoing
minimum above.

This protection starts in newly created registries. Old registries are abandoned.
There is no migration, inherited admission, or policy epoch. A consumer seeking
this assurance must identify the new registry whose policy qualified the tip.
[Issue #627](https://github.com/lambdasistemi/cardano-keri/issues/627) settled
the design and [PR #630](https://github.com/lambdasistemi/cardano-keri/pull/630)
implements it in the validators, the builders and `ckeri`. The preprod
evidence of a registry created under it, its identity, its fault bound and its
transactions, is the subject of
[issue #629](https://github.com/lambdasistemi/cardano-keri/issues/629).
Affected authorization claims remain held under VIII until the register
records their release.
See [Joint Confirmed Witness Rotation, §11.5.2](https://raw.githubusercontent.com/SmithSamuelM/Papers/master/whitepapers/KERI_WP_2.x.web.pdf#page=101).

## Constraints

- On-chain: Aiken, Plutus v3; state anchored in MPFS tries
  (merkle-patricia-forestry).
- Off-chain: Haskell via haskell.nix (GHC 9.12 line), wasm-portable —
  no dependencies incompatible with a wasm32-wasi build of the core
  library.
- Identity model: KERI-style self-certifying AIDs with pre-rotation;
  bindings to CESR/vLEI follow the published CIPs and KERI specs, with
  deviations documented in `docs/design/`.

## Development Workflow

- Issue-backed PRs only; no direct pushes to `main`; merge commits (never
  rebase-merge, which recreates signed commits unsigned); Conventional
  Commits; one bisect-safe concern per commit.
- Every contributor and agent reads `AGENTS.md`, which points here, before
  planning, implementing, reviewing or accepting work. The pull request
  template's "Lean correspondence and constitution" section is the
  acceptance record: a behavior change supplies the story, model binding and
  checks; a governance-only change says why runtime behavior is unchanged.
- Nix-first CI on self-hosted `nixos` runners; the local gate mirrors
  CI and runs before every push.
- Docs are part of the deliverable: `mkdocs build --strict` and the
  link check gate every PR; the rendered site deploys from `main` to
  GitHub Pages.

## Governance

This constitution gates all spec/plan/tasks decisions: a plan that
violates a principle is reworked, not excepted. It records the operator's
instructions of 2026-09-11, 2026-10-30, 2026-11-24, 2026-12-03, 2026-12-08,
2026-12-12, 2026-12-28, 2026-12-30 and 2026-12-31 and supersedes conflicting repository guidance and
prior owner interpretations; an agent or reviewer cannot grant itself an
exception, and only a later explicit ruling amends it. Amendments are made
by PR stating the authority, the rationale, the affected principles and the
dependent guidance, with the sync impact report updated: a major version for
an incompatible change of principle, a minor version for a new or materially
expanded principle, a patch for a clarification. Per-issue specs defer to
this document on conflict. The open escalations live in the
[Lean correspondence register](https://github.com/lambdasistemi/cardano-keri/issues/435).

**Version**: 3.1.0 | **Ratified**: 2026-07-07 | **Last Amended**: 2026-12-31
