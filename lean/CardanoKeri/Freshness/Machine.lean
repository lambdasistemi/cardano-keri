import Lean.Data.Json

/-!
# Freshness of a checkpoint

The theorems about this machine live in `CardanoKeri/Freshness/Goals.lean`,
all proved. This library builds as `CardanoKeriFreshness`, outside the default
target; CI builds it and audits every declaration's axioms
(`scripts/check-lean-traceability.sh`).

One limit: this machine has a single log, so `refute` names the claimed
rotation and a move past it is `advance`, which ends the claim too; the
refutation by any confirmed rotation, which matters when a thief holds the next
keys, is stated by the suspension section of `CardanoKeri/Checkpoint.lean`.

The operator's rulings R1 to R19 of 2026-12-12 on #725 are the authority
(`docs/design/checkpoint-freshness.md` quotes them). Each constructor below
names the ruling that licenses it.

* **R1, the attack.** A key the controller rotated away from keeps signing
  under a checkpoint never advanced past the rotation. The controller may not
  know Cardano exists, so "the controller advances" is no defence.
* **R2, the consumer owns the risk.** Freshness is a parameter of each
  consumer (`Consumer.requirement`); a consumer that requires none accepts the
  risk. The checkpoint carries no freshness rule.
* **R3, R9, R10, the attestation.** One policy (`Action.mint`) reads the
  checkpoint and mints only when witness-signed, dated key-state replies from
  distinct witnesses of the checkpoint's list all equal the checkpoint's state:
  it attests that the checkpoint is right, never that it is wrong (R9). The
  token's name is the attested facts (`Attestation`), including the number of
  distinct witnesses verified; the policy sets no minimum (R10). The mint has
  an upper validity bound and no reply may be dated after it; the attested
  time is the oldest reply date. Consumers read the token as a reference
  input, so using it consumes nothing and whoever holds it does not matter;
  the holder can burn it. Because the name hashes the state, an advance after
  the mint makes the attestation stop matching.
* **R4, private witnesses for a willing controller.** The controller's agent
  reaches its own witnesses whatever their publicity (`Action.query` by the
  controller).
* **R5, two ways to consume.** As keys (`Action.spend`): a signature by the
  checkpoint's current key; freshness is compared against the latest
  establishment event. As anchors (`Action.consume`): content sealed in the
  log; freshness is compared against the latest event of any kind
  (`Comparison.latestEvent`). The establishment-only comparison
  (`Comparison.establishment`) is kept for anchors only so that the model can
  show what it misses.
* **R6, a stale authority never makes anything spendable.** An anchor is
  accepted only from the genuine log; staleness delays (drag) or withholds
  (starve).
* **R7, unwilling entities need public witnesses.** A third party obtains
  events and replies from the witnesses only while they are public
  (`State.witnessesPublic`); otherwise from the controller's agent, which
  serves the prefix it chooses (`Action.serve`) and no reply.
* **R10, witnesses that lag.** An event is accepted once `bt` distinct
  witnesses of the roster that accepts it receipt it (`Event.receipts`); the
  others may never see it. A witness knows the log up to the last event it
  receipted (`State.seen`) and an honest one reports exactly that, dated now.
  A witness the attacker holds signs anything (`Action.forge`).
* **R11 to R18, principle XIV, the suspension.** The registry advances
  only through establishment events jointly confirmed by the outgoing quorum
  of the previous roster under its fault bound (`Action.advance`). A genuine
  rotation without that quorum can never be followed, and the witnesses it
  cut stay honest and behind. Anyone who obtains the rotation following the
  checkpoint's establishment event, signed by the keys the checkpoint commits
  as next, opens a suspension claim (`Action.suspend`). The
  chain cannot check that the rotation lacks the outgoing quorum, since the
  suspender chooses the receipts it shows, so the claim locks a stake (R12),
  held in the checkpoint (R18).
  Until the claim settles, before or after the window has elapsed, anyone refutes it
  with the outgoing-quorum receipts over the same rotation, or by advancing
  past it; the stake is then slashed and
  paid to the refuter: the claim is a bet the other hunters can win. From the
  moment the claim is open the checkpoint is refused as keys, since the
  rotation proves them retired (R13); the bet decides only the ending, an
  advance past the rotation or a suspension. An unrefuted claim settles: the
  checkpoint is suspended, its freeze bond `B` is paid to the suspender with
  its stake returned, and
  every consumer refuses it, as keys and as anchors (R16, R17). A suspension
  is not a conviction: the checkpoint is never ended, its key never made terminal, by
  it. Whoever later shows the outgoing-quorum receipts over the rotation lifts
  it (R15): the checkpoint follows the rotation and the lifter re-posts `B`;
  the payout stays paid. The suspension shares only the bond `B` and its
  re-posting with the freeze of `CardanoKeri.Checkpoint`; unlike that freeze,
  its evidence is the rotation signed by the committed next keys, the
  suspender stakes its own bond, and `B` is paid only at a settlement, which
  can be submitted once the window has elapsed and only if no refutation came
  first. The deposit `D` is not touched. The suspender's stake is held
  in the checkpoint output while its claim is open (R18): a refutation pays it
  to the refuter, a settlement returns it to the suspender with `B`.

## Composition with `CardanoKeri.Checkpoint` (declared edge, not a theorem)

This machine and the compiled checkpoint machine share one object, the
checkpoint, and are not composed by a theorem in this slice. The
correspondence is a projection, with these known differences:

* `State.checkpoint` is the sequence number of the checkpoint's establishment
  event, `Checkpoint.Live.sn`. The checkpoint machine also counts key states
  in a numeric `Live.epoch`, which this machine does not carry: here the key
  state is read from the log at `checkpoint`.
* `Action.advance` corresponds to the checkpoint machine's rotation step,
  which has four constructors (`rotateKeepPaid`, `rotateKeepUnpaid`,
  `rotateDepositPaid`, `rotateDepositUnpaid`) under the joint witness profile
  (`WitnessProfile.joint`, principle XIV). Each of them installs one rotation;
  an advance here may cross several establishment events at once, which the
  checkpoint machine does as several rotation steps.
* `State.bondHeld` is `Checkpoint.Live.bHeld p = p.B`, which today holds
  exactly when `Live.frozen = false`.
* Consumption: the checkpoint machine has one consumability predicate,
  `Checkpoint.consumableState` (not frozen, not poisoned, mature), read by its
  consumers without distinguishing keys from anchors. Here a spend and an
  anchor read have separate guards; an open claim refuses keys but not
  anchors (R13). The consumer context (network, release, registry, the
  identifier's asset) of `CardanoKeri.ConsumerIdentity` is not modeled here.
* `State.suspended`, `State.claim` and `State.stakeHeld` have no counterpart
  yet. The following slice adds them to `Checkpoint.Live` as their own state,
  beside `frozen`: the evidence variant (the rotation following `Live.sn`
  signed by the committed next keys, not a witnessed rotation), the
  suspender's stake held in the checkpoint output, the window, the refutation
  (outgoing-quorum receipts over that rotation, or a rotation step past it,
  until settlement), the settlement (pays `p.B` and returns the stake, as the
  freeze pays the hunter, but only after the window and with no pool
  condition), and the lifting (re-posts `p.B` through `bIn := p.B - bHeld`,
  as a rotation clearing a freeze does, and installs the rotation).
  `consumableState` gains the clauses that the checkpoint is not suspended and,
  for keys, that no claim is open. `Params.D` is untouched.
* The duplicity conviction (`Checkpoint.Action.convict`) is unrelated: it
  convicts the checkpoint, whose consuming fold then makes the key terminal in
  the registry; a suspension does neither.

What this model does not represent, by decision or as a declared premise
(`lean/EXTERNAL-PREMISES.md`, section "Checkpoint freshness"):

* One identifier in one registry. Registry and identifier are fixed, so the
  attestation's facts omit them.
* No forks. The log is the controller's one genuine log; a new event on a
  stale prefix is stopped by joint witness confirmation (principle XIV), whose
  rotation judgment is `JointWitnessRotation`'s subject. An advance only
  installs events of the log; this model keeps XIV's outgoing quorum.
* No cryptography. A key, a digest and a witness are numbers; a signature by a
  witness is the reply's `witness` field; the token name is the attestation
  itself (collision freedom of `blake2b_256`).
* A witness catches up only by receipting an event.
* Signing thresholds are collapsed to one key per establishment event.
* No progress is forced: that someone submits a settlement once a window has
  elapsed is an external premise; the model states only that it is enabled.
* The suspension claim's stake and window and the freeze bond are creation
  parameters (R14), positive at enrollment; their values are not ruled.
  Settlement returns the stake with `B` (R18).
-/

namespace CardanoKeri.Freshness
open Lean (ToJson FromJson)

/-- Chain and witness time: one clock. -/
abbrev Time := Nat
/-- KERI sequence numbers: the position of an event in the log. -/
abbrev Seq := Nat
/-- A controller signing key. -/
abbrev Key := Nat
/-- A witness, identified with its non-transferable key. -/
abbrev Witness := Nat
/-- An event's self-addressing digest (`d`). -/
abbrev Digest := Nat
/-- A credential issued or revoked through the log (a TEL event anchored by a seal). -/
abbrev Credential := Nat
/-- A delegated identifier whose event the log approves. -/
abbrev Child := Nat

/-- The key state an establishment event installs: the current key (`k`),
the pre-rotated next key (`n`, its digest collapsed to the key), the witness
list (`b`) and its receipt threshold (`bt`). -/
structure KeyState where
  key : Key
  next : Key
  witnesses : List Witness
  threshold : Nat
  deriving Repr, DecidableEq, ToJson, FromJson

/-- What an interaction event anchors (R5.2, R6): a delegation approval, or a
TEL event issuing or revoking a credential. -/
inductive Seal where
  | delegate (child : Child)
  | issue (credential : Credential)
  | revoke (credential : Credential)
  deriving Repr, DecidableEq, ToJson, FromJson

inductive Body where
  /-- Inception or rotation. -/
  | establishment (state : KeyState)
  /-- An interaction event; it leaves the keys unchanged (R7). -/
  | interaction (seals : List Seal)
  deriving Repr, DecidableEq, ToJson, FromJson

/-- One event of the controller's log, with the instant it was made and each
witness that receipted it with the instant it did (R10); receipts may arrive
later than the event (principle XIV: later evidence may complete a missing
quorum). -/
structure Event where
  said : Digest
  madeAt : Time
  body : Body
  receipts : List (Witness × Time)
  deriving Repr, DecidableEq, ToJson, FromJson

/-- The roles that act in this model (principle XII). The hunter stands for
every third party: a hunter (#718), a benefactor, a consumer gathering its own
evidence. The attacker holds leaked controller keys and compromised witness
keys. -/
inductive Party where
  | controller
  | hunter
  | attacker
  deriving Repr, DecidableEq, ToJson, FromJson

/-- The fields of a key-state reply (keripy `rpy`, route `/ksn/<witness>`)
that the policy reads (R3): the latest event's sequence number and digest, the
latest establishment event's sequence number, its key, next key and witnesses
and their threshold. -/
structure Facts where
  s : Seq
  d : Digest
  ee : Seq
  k : Key
  n : Key
  b : List Witness
  bt : Nat
  deriving Repr, DecidableEq, ToJson, FromJson

/-- A dated reply signed by `witness`. -/
structure Reply where
  witness : Witness
  dt : Time
  facts : Facts
  deriving Repr, DecidableEq, ToJson, FromJson

/-- A reply and the party that obtained it. -/
structure Held where
  holder : Party
  reply : Reply
  deriving Repr, DecidableEq, ToJson, FromJson

/-- The attested facts (R3, R10); the token's name is their digest. -/
structure Attestation where
  s : Seq
  d : Digest
  ee : Seq
  k : Key
  n : Key
  /-- The oldest `dt` among the verified replies. -/
  attestedAt : Time
  /-- The number of distinct witnesses verified. -/
  count : Nat
  deriving Repr, DecidableEq, ToJson, FromJson

/-- A minted attestation token and the party holding it. -/
structure Token where
  attestation : Attestation
  holder : Party
  deriving Repr, DecidableEq, ToJson, FromJson

/-- What an anchor consumer compares the attestation against (R5, R7). -/
inductive Comparison where
  /-- The latest establishment event only (`ee`, `k`, `n`). -/
  | establishment
  /-- The latest event of any kind as well (`s`, `d`). -/
  | latestEvent
  deriving Repr, DecidableEq, ToJson, FromJson

/-- A consumer's own freshness parameters (R2, R3, R10). -/
structure Requirement where
  minCount : Nat
  maxAge : Time
  deriving Repr, DecidableEq, ToJson, FromJson

/-- A consuming application, with its hard-coded parameters. `none` requires
no freshness (R2). A spend always compares the establishment event (R5.1);
`comparison` is read by anchor consumption only. -/
structure Consumer where
  id : Nat
  requirement : Option Requirement
  comparison : Comparison
  deriving Repr, DecidableEq, ToJson, FromJson

/-- What an anchor consumer asks of the log (R5.2). -/
inductive Query where
  /-- The log approves the delegated identifier. -/
  | delegated (child : Child)
  /-- The credential is issued and not revoked. -/
  | valid (credential : Credential)
  deriving Repr, DecidableEq, ToJson, FromJson

/-- How a consumer used the checkpoint. -/
inductive Use where
  /-- A spend signed by `signer`, submitted by `party` (R5.1). -/
  | keys (party : Party) (signer : Key)
  /-- Content anchored in the log up to `view`, presented by `party` (R5.2). -/
  | anchor (party : Party) (view : Seq) (query : Query)
  deriving Repr, DecidableEq, ToJson, FromJson

/-- A consumer's acceptance, recorded with the transaction's time, its upper
validity bound, the checkpoint's position and the attestation presented. -/
structure Acceptance where
  consumer : Consumer
  use : Use
  time : Time
  upper : Time
  checkpoint : Seq
  attestation : Option Attestation
  deriving Repr, DecidableEq, ToJson, FromJson

/-- A bonded claim that the rotation following the checkpoint's establishment
event is not jointly confirmed (R12). -/
structure Claim where
  suspender : Party
  rotation : Seq
  openedAt : Time
  bond : Nat
  deriving Repr, DecidableEq, ToJson, FromJson

/-- A bond slashed from a refuted suspender and paid to its refuter (R12). -/
structure Slash where
  suspender : Party
  refuter : Party
  amount : Nat
  deriving Repr, DecidableEq, ToJson, FromJson

structure State where
  now : Time
  /-- The controller's log; an event's sequence number is its index. -/
  kel : List Event
  /-- The sequence number of the establishment event the checkpoint holds. -/
  checkpoint : Seq
  /-- The registry's witness fault bound, fixed at its creation (principle XIV). -/
  faultBound : Nat
  /-- The maturation window of a suspension claim, fixed at creation (R12). -/
  window : Time
  /-- The bond a suspension claim locks, fixed at creation (R12). -/
  bond : Nat
  /-- The open suspension claim, if any (R12). -/
  claim : Option Claim
  /-- The suspender's stake, held in the checkpoint output while its claim is
  open (R18). -/
  stakeHeld : Nat
  /-- The freeze bond `B` the checkpoint holds; a settled suspension pays it to
  the suspender and lifting re-posts it (R17). -/
  freezeBond : Nat
  /-- The checkpoint holds its freeze bond. -/
  bondHeld : Bool
  /-- Freeze bonds paid to suspenders at settlement (R16, R17). -/
  payouts : List (Party × Nat)
  /-- The checkpoint is suspended (R11, R12): every consumer refuses it. -/
  suspended : Bool
  /-- The rotation a settled claim named, while the checkpoint stays suspended (R15). -/
  settled : Option Seq
  /-- Freeze bonds re-posted by lifters (R15, R17). -/
  reposts : List (Party × Nat)
  /-- Bonds slashed from refuted suspenders and paid to their refuters (R12). -/
  slashed : List Slash
  /-- The controller acts for Cardano (R4) or never does (R7). -/
  willing : Bool
  /-- The witnesses answer outsiders (R7). Off chain, and it can change. -/
  witnessesPublic : Bool
  /-- Every change of publicity with its instant, the registration's first (R7). -/
  publicity : List (Time × Bool)
  /-- The length of the prefix the controller's agent serves to outsiders. -/
  served : Nat
  /-- How much of the log each witness has: one past the last event it
  receipted (R10). A witness absent from the list has nothing. -/
  seen : List (Witness × Nat)
  leaked : List Key
  compromised : List Witness
  replies : List Held
  tokens : List Token
  accepted : List Acceptance
  deriving Repr, DecidableEq, ToJson, FromJson

/-- Every named way a step is refused. -/
inductive Refusal where
  | unwillingController
  | saidReused
  | notPreRotated
  | unlistedReceipt
  | duplicateReceipt
  | underReceipted
  | servedBeyondLog
  | keyNotInLog
  | witnessHasNoLog
  | privateWitnesses
  | witnessNotCompromised
  | notLaterEstablishment
  | notJointlyConfirmed
  | suspendedCheckpoint
  | notFollowingRotation
  | notCommittedKeys
  | claimOpen
  | keysRetired
  | notSuspended
  | noClaim
  | notClaimedRotation
  | eventNotInLog
  | windowOpen
  | withheld
  | expiredValidity
  | noReplies
  | replyNotHeld
  | duplicateWitness
  | unlistedWitness
  | disagreeingReplies
  | notCheckpointState
  | futureDated
  | noToken
  | cannotSign
  | notCheckpointKey
  | noAttestation
  | notMinted
  | notLatestEvent
  | tooFewWitnesses
  | tooOld
  | beyondLog
  | beforeCheckpoint
  | signedByLaterKeys
  | notAnchored
  deriving Repr, DecidableEq, ToJson, FromJson

inductive Action where
  /-- Time passes. -/
  | tick (by_ : Time)
  /-- The controller rotates, off chain (R1). The new key is the pre-rotated
  next key; `witnesses` and `threshold` are the new roster. Receipts may come
  from the new roster or the outgoing one (joint confirmation needs both); at
  least `threshold` of the new roster must receipt it (R10, principle XIV). The event takes the clock to a new instant. -/
  | rotate (said : Digest) (next : Key) (witnesses : List Witness) (threshold : Nat)
      (receipts : List Witness)
  /-- The controller anchors seals in an interaction event, off chain (R6),
  accepted by the current roster through `receipts` (R10). The event takes
  the clock to a new instant. -/
  | interact (said : Digest) (seals : List Seal) (receipts : List Witness)
  /-- Witnesses `ws` receipt the event at `i` late, now; each is one the roster
  that accepts that event may count (principle XIV, R10, R15). -/
  | receipt (i : Seq) (ws : List Witness)
  /-- The controller's agent serves the first `upTo` events to outsiders (R7). -/
  | serve (upTo : Nat)
  /-- The witnesses become public or private (R7). -/
  | setPublic (pub : Bool)
  /-- A controller key of the log reaches the attacker (R1). -/
  | leak (key : Key)
  /-- A witness key reaches the attacker. -/
  | compromise (w : Witness)
  /-- `party` obtains `w`'s dated key-state reply (R3, R4, R7, R10). -/
  | query (party : Party) (w : Witness)
  /-- The attacker signs any reply with a witness key it holds. -/
  | forge (w : Witness) (dt : Time) (facts : Facts)
  /-- `party` advances the checkpoint to a later establishment event (#718),
  each establishment event on the way jointly confirmed (principle XIV). -/
  | advance (party : Party) (to : Seq)
  /-- `party` presents the rotation following the checkpoint's establishment
  event, signed by the keys its next digest commits, and locks the bond: a
  claim that the rotation is not jointly confirmed (R11, R12). -/
  | suspend (party : Party) (rotation : Seq)
  /-- Before the claim settles, `party` shows the outgoing-quorum receipts over
  the claimed rotation `rotation`: the checkpoint advances to it, the claim
  fails and its stake is paid to the refuter (R12, R13, R15). -/
  | refute (party : Party) (rotation : Seq)
  /-- After the window, an unrefuted claim settles: the checkpoint is
  suspended (R12). -/
  | settle (party : Party)
  /-- `party` shows the outgoing-quorum receipts over the rotation a settled
  claim named and re-posts the freeze bond: the checkpoint follows
  the rotation and is no longer suspended; the settlement stays paid (R15). -/
  | lift (party : Party)
  /-- `party` mints an attestation from replies it holds, in a transaction
  whose upper validity bound is `upper` (R3, R9). -/
  | mint (party : Party) (upper : Time) (replies : List Reply)
  /-- The holder burns a token (R3). -/
  | burn (party : Party) (a : Attestation)
  /-- A spend against consumer `c`, signed by `signer`, submitted by `party`
  in a transaction with upper bound `upper`, with an attestation read by
  reference (R5.1). -/
  | spend (c : Consumer) (party : Party) (signer : Key) (upper : Time) (a : Option Attestation)
  /-- `party` presents the log up to `view` to consumer `c`, which answers
  `query` (R5.2). -/
  | consume (c : Consumer) (party : Party) (view : Seq) (query : Query) (upper : Time)
      (a : Option Attestation)
  deriving Repr, DecidableEq, ToJson, FromJson

/-! ## Reading the log -/

def Event.keyState? (e : Event) : Option KeyState :=
  match e.body with
  | .establishment ks => some ks
  | .interaction _ => none

def Event.seals (e : Event) : List Seal :=
  match e.body with
  | .establishment _ => []
  | .interaction ss => ss

/-- The latest establishment event of a log, with its sequence number. -/
def latestEstablishment (log : List Event) : Option (Seq × KeyState) :=
  log.zipIdx.foldl (fun acc (e, i) => match e.keyState? with
    | some ks => some (i, ks)
    | none => acc) none

/-- The key state installed by the event at `i`, if it is an establishment event. -/
def stateAt (log : List Event) (i : Seq) : Option KeyState :=
  log[i]?.bind Event.keyState?

/-- The first establishment event after `cp`. -/
def nextEstablishment (log : List Event) (cp : Seq) : Option Seq :=
  (List.range log.length).find? fun i => cp < i && (stateAt log i).isSome

/-- The log as it stood at time `τ`. -/
def logAsOf (log : List Event) (τ : Time) : List Event :=
  log.takeWhile (·.madeAt ≤ τ)

/-- The current key of the log. -/
def currentKey (log : List Event) : Option Key :=
  (latestEstablishment log).map (·.2.key)

/-- The current key of the log as it stood at `τ`. -/
def keyAt (log : List Event) (τ : Time) : Option Key :=
  currentKey (logAsOf log τ)

/-- The facts a log's tip yields. -/
def factsOf (log : List Event) : Option Facts := do
  let last ← log.getLast?
  let (ee, ks) ← latestEstablishment log
  pure { s := log.length - 1, d := last.said, ee, k := ks.key, n := ks.next, b := ks.witnesses,
         bt := ks.threshold }

/-- How much of the log a witness has. -/
def seenBy (seen : List (Witness × Nat)) (w : Witness) : Nat :=
  ((seen.find? (·.1 == w)).map (·.2)).getD 0

/-- Record that the witnesses in `ws` now have the first `n` events. -/
def receive (seen : List (Witness × Nat)) (ws : List Witness) (n : Nat) : List (Witness × Nat) :=
  ws.map (fun w => (w, max n (seenBy seen w))) ++ seen.filter (fun p => !ws.contains p.1)

/-- The witnesses that receipted an event. -/
def Event.receiptors (e : Event) : List Witness := e.receipts.map (·.1)

/-- The witnesses that had receipted an event by time `t`. -/
def Event.receiptorsBy (e : Event) (t : Time) : List Witness :=
  (e.receipts.filter (·.2 ≤ t)).map (·.1)

/-- An event is accepted by a roster: its receipts are distinct witnesses of
the roster, at least the threshold of them (R10). -/
def acceptedBy (ks : KeyState) (receipts : List Witness) : Except Refusal Unit := do
  unless receipts.all ks.witnesses.contains do throw .unlistedReceipt
  unless receipts.Nodup do throw .duplicateReceipt
  unless ks.threshold ≤ receipts.length do throw .underReceipted

/-- A rotation from roster `prev` to roster `new` is accepted: its receipts are
distinct witnesses of either roster, and at least the new threshold of them
belong to the new roster (R10, principle XIV). -/
def rotationAcceptedBy (prev new : KeyState) (receipts : List Witness) : Except Refusal Unit := do
  unless receipts.all (fun w => prev.witnesses.contains w || new.witnesses.contains w) do
    throw .unlistedReceipt
  unless receipts.Nodup do throw .duplicateReceipt
  unless new.threshold ≤ (receipts.filter new.witnesses.contains).length do throw .underReceipted

/-- Registration (principle XIV enrollment): a nonempty roster, a threshold
between one and its size, the inception accepted by it, a positive suspension
window and stake (R14) and a positive freeze bond, as `Checkpoint.Params` requires
(R17). -/
def enrolled (inception : KeyState) (receipts : List Witness) (window bond freezeBond : Nat) :
    Bool :=
  !inception.witnesses.isEmpty && 0 < inception.threshold &&
    inception.threshold ≤ inception.witnesses.length &&
    (match acceptedBy inception receipts with | .ok () => true | .error _ => false) &&
    0 < window && 0 < bond && 0 < freezeBond

def anchors (log : List Event) : List Seal :=
  log.flatMap Event.seals

def Query.holds : Query → List Event → Bool
  | .delegated c, log => (anchors log).contains (.delegate c)
  | .valid cr, log => (anchors log).contains (.issue cr) && !(anchors log).contains (.revoke cr)

/-- An establishment event lies strictly after `cp` and at or before `view`. -/
def laterEstablishment (log : List Event) (cp view : Seq) : Bool :=
  (List.range (view + 1)).any fun i => cp < i && (stateAt log i).isSome

def State.checkpointState (s : State) : Option KeyState := stateAt s.kel s.checkpoint

/-- Principle XIV: the least count whose double exceeds `N` plus the fault bound. -/
def outgoingQuorum (faultBound n : Nat) : Nat := (n + faultBound) / 2 + 1

/-- The establishment event at `j` carries receipts from the outgoing quorum
of the distinct witnesses of the key state before it (principle XIV). -/
def jointAt (log : List Event) (faultBound j : Seq) : Bool :=
  match log[j]?, latestEstablishment (log.take j) with
  | some e, some (_, prev) =>
    e.keyState?.isSome &&
      outgoingQuorum faultBound prev.witnesses.eraseDups.length ≤
        (prev.witnesses.eraseDups.filter e.receiptors.contains).length
  | _, _ => false

/-- The same, counting only receipts given by time `t`. -/
def jointBy (log : List Event) (faultBound j : Seq) (t : Time) : Bool :=
  match log[j]?, latestEstablishment (log.take j) with
  | some e, some (_, prev) =>
    e.keyState?.isSome &&
      outgoingQuorum faultBound prev.witnesses.eraseDups.length ≤
        (prev.witnesses.eraseDups.filter (e.receiptorsBy t).contains).length
  | _, _ => false

/-- Every establishment event after `cp` up to `to` is jointly confirmed. -/
def jointlyConfirmed (log : List Event) (faultBound cp to : Seq) : Bool :=
  (List.range (to + 1)).all fun j => !(cp < j && (stateAt log j).isSome) || jointAt log faultBound j

/-- The distinct witnesses listed by the key state at `cp`. -/
def listedAt (s : State) (cp : Seq) : List Witness :=
  ((stateAt s.kel cp).map (·.witnesses.eraseDups)).getD []

/-- How many witnesses listed at `cp` the attacker holds. -/
def compromisedListed (s : State) (cp : Seq) : Nat :=
  (listedAt s cp).countP (s.compromised.contains ·)

/-- How many witnesses listed at `cp` did not receipt the event at `i`: they
may still report the log as it stood before it (R10). -/
def behind (s : State) (cp i : Seq) : Nat :=
  match s.kel[i]? with
  | none => 0
  | some e => (listedAt s cp).countP (!e.receiptors.contains ·)

/-- How many witnesses listed at `cp` had not receipted the event at `i` by
time `t`, when that event had been made by then (R10); none otherwise. -/
def behindBy (s : State) (cp i : Seq) (t : Time) : Nat :=
  match s.kel[i]? with
  | none => 0
  | some e => if t < e.madeAt then 0 else (listedAt s cp).countP (!(e.receiptorsBy t).contains ·)

/-- Whether the witnesses were public at time `t`, by the publicity log (R7). -/
def publicAt (s : State) (t : Time) : Bool :=
  ((s.publicity.filter (·.1 ≤ t)).getLast?.map (·.2)).getD false

/-- For a spend: the witnesses listed at `cp` that did not receipt the next
establishment event (none if there is none yet). -/
def keysBehind (s : State) (cp : Seq) : Nat :=
  match nextEstablishment s.kel cp with
  | none => 0
  | some i => behind s cp i

/-- Whether `party` can obtain the log up to `upTo` (exclusive): the willing
controller has its own log; a third party reads the witnesses while they are
public and otherwise only what the controller's agent serves (R7). -/
def obtains (s : State) (p : Party) (upTo : Nat) : Bool :=
  match p with
  | .controller => s.willing
  | _ => s.witnessesPublic || upTo ≤ s.served

/-- Who can sign with `k`: the willing controller with its current key, the
attacker with a leaked key. -/
def canSign (s : State) (p : Party) (k : Key) : Bool :=
  match p with
  | .controller => s.willing && currentKey s.kel == some k
  | .hunter => false
  | .attacker => s.leaked.contains k

/-- The attestation names the checkpoint's establishment event. -/
def Attestation.namesState (a : Attestation) (cp : Seq) (ks : KeyState) : Bool :=
  a.ee == cp && a.k == ks.key && a.n == ks.next

/-- The attestation names the event at `view` as the latest of any kind. -/
def Attestation.namesLatest (a : Attestation) (log : List Event) (view : Seq) : Bool :=
  a.s == view && (log[view]?.map (·.said)) == some a.d

def oldest (r : Reply) (rs : List Reply) : Time :=
  rs.foldl (fun m x => min m x.dt) r.dt

/-- The attestation a mint certifies from its replies: the first reply's facts,
the oldest reply date and the number of replies (R3, R10). -/
def attestationOf (r : Reply) (rest : List Reply) : Attestation :=
  ⟨r.facts.s, r.facts.d, r.facts.ee, r.facts.k, r.facts.n, oldest r rest, rest.length + 1⟩

def acts (s : State) (p : Party) : Except Refusal Unit :=
  if p == .controller && !s.willing then throw .unwillingController else pure ()

/-- The consumer's freshness check, shared by both ways of consuming. -/
def fresh (s : State) (c : Consumer) (upper : Time) (a : Option Attestation)
    (latest : Attestation → Bool) : Except Refusal Unit :=
  match c.requirement with
  | none => pure ()
  | some r => do
    let some att := a | throw .noAttestation
    unless s.tokens.any (·.attestation == att) do throw .notMinted
    let some ks := s.checkpointState | throw .notCheckpointState
    unless att.namesState s.checkpoint ks do throw .notCheckpointState
    unless latest att do throw .notLatestEvent
    unless r.minCount ≤ att.count do throw .tooFewWitnesses
    unless upper ≤ att.attestedAt + r.maxAge do throw .tooOld

/-! ## The machine -/

def append (s : State) (said : Digest) (body : Body) (accepted : Except Refusal Unit)
    (receipts : List Witness) : Except Refusal State := do
  if s.kel.any (·.said == said) then throw .saidReused
  accepted
  let t := s.now + 1
  pure { s with now := t, kel := s.kel ++ [⟨said, t, body, receipts.map (·, t)⟩],
                seen := receive s.seen receipts (s.kel.length + 1) }

/-- The witnesses whose receipts on the event at `i` count: for a rotation the
outgoing and the new roster, otherwise the roster in force (R10, principle XIV). -/
def receiptRoster (log : List Event) (i : Seq) : List Witness :=
  match log[i]?.bind Event.keyState?, latestEstablishment (log.take i) with
  | some new, some (_, prev) => prev.witnesses ++ new.witnesses
  | some new, none => new.witnesses
  | none, some (_, prev) => if i < log.length then prev.witnesses else []
  | none, none => []

/-- Every observation takes its own instant: a reply, a receipt, a publicity
change or a transaction happens strictly after everything before it, so time
is the total order of the model and no two observations share an instant. -/
def State.next (s : State) : State := { s with now := s.now + 1 }

/-- The bond of an open claim, slashed from its suspender and paid to the
refuter (R12). -/
def slashOf (refuter : Party) : Option Claim → List Slash
  | some c => [⟨c.suspender, refuter, c.bond⟩]
  | none => []

def step (s : State) : Action → Except Refusal State
  | .tick by_ => pure { s with now := s.now + by_ }
  | .rotate said next witnesses threshold receipts => do
    let some (_, ks) := latestEstablishment s.kel | throw .notPreRotated
    let new : KeyState := ⟨ks.next, next, witnesses, threshold⟩
    append s said (.establishment new) (rotationAcceptedBy ks new receipts) receipts
  | .interact said seals receipts => do
    let some (_, ks) := latestEstablishment s.kel | throw .notPreRotated
    append s said (.interaction seals) (acceptedBy ks receipts) receipts
  | .receipt i ws => let s := s.next
    do
    let some e := s.kel[i]? | throw .eventNotInLog
    unless ws.all (receiptRoster s.kel i).contains do throw .unlistedReceipt
    unless ws.Nodup && ws.all (fun w => !e.receiptors.contains w) do throw .duplicateReceipt
    pure { s with kel := s.kel.set i { e with receipts := e.receipts ++ ws.map (·, s.now) },
                  seen := receive s.seen ws (i + 1) }
  | .serve upTo => do
    unless upTo ≤ s.kel.length do throw .servedBeyondLog
    pure { s with served := upTo }
  | .setPublic pub => let s := s.next
    pure { s with witnessesPublic := pub, publicity := s.publicity ++ [(s.now, pub)] }
  | .leak key => do
    unless s.kel.any (fun e => (e.keyState?.map (·.key)) == some key) do throw .keyNotInLog
    pure { s with leaked := s.leaked ++ [key] }
  | .compromise w => pure { s with compromised := s.compromised ++ [w] }
  | .query p w => let s := s.next
    do
    acts s p
    unless p == .controller || s.witnessesPublic do throw .privateWitnesses
    let some facts := factsOf (s.kel.take (seenBy s.seen w)) | throw .witnessHasNoLog
    pure { s with replies := s.replies ++ [⟨p, ⟨w, s.now, facts⟩⟩] }
  | .forge w dt facts => do
    unless s.compromised.contains w do throw .witnessNotCompromised
    pure { s with replies := s.replies ++ [⟨.attacker, ⟨w, dt, facts⟩⟩] }
  | .advance p to => let s := s.next
    do
    acts s p
    if s.suspended then throw .suspendedCheckpoint
    unless s.checkpoint < to && (stateAt s.kel to).isSome do throw .notLaterEstablishment
    unless jointlyConfirmed s.kel s.faultBound s.checkpoint to do throw .notJointlyConfirmed
    unless obtains s p (to + 1) do throw .withheld
    pure { s with checkpoint := to, claim := none, stakeHeld := 0, slashed := s.slashed ++ slashOf p s.claim }
  | .suspend p i => let s := s.next
    do
    acts s p
    if s.suspended then throw .suspendedCheckpoint
    if s.claim.isSome then throw .claimOpen
    unless nextEstablishment s.kel s.checkpoint == some i do throw .notFollowingRotation
    let some ks := s.checkpointState | throw .notFollowingRotation
    unless (stateAt s.kel i).map (·.key) == some ks.next do throw .notCommittedKeys
    unless obtains s p (i + 1) do throw .withheld
    pure { s with claim := some ⟨p, i, s.now, s.bond⟩, stakeHeld := s.bond }
  | .refute p i => let s := s.next
    do
    acts s p
    let some c := s.claim | throw .noClaim
    unless i == c.rotation do throw .notClaimedRotation
    unless jointAt s.kel s.faultBound c.rotation do throw .notJointlyConfirmed
    unless obtains s p (c.rotation + 1) do throw .withheld
    pure { s with checkpoint := c.rotation, claim := none, stakeHeld := 0,
                  slashed := s.slashed ++ slashOf p s.claim }
  | .settle p => let s := s.next
    do
    acts s p
    let some c := s.claim | throw .noClaim
    unless c.openedAt + s.window ≤ s.now do throw .windowOpen
    pure { s with claim := none, stakeHeld := 0, suspended := true, settled := some c.rotation,
                  bondHeld := false, payouts := s.payouts ++ [(c.suspender, s.freezeBond + c.bond)] }
  | .lift p => let s := s.next
    do
    acts s p
    unless s.suspended do throw .notSuspended
    let some i := s.settled | throw .notSuspended
    unless jointAt s.kel s.faultBound i do throw .notJointlyConfirmed
    unless obtains s p (i + 1) do throw .withheld
    pure { s with checkpoint := i, suspended := false, settled := none, bondHeld := true,
                  reposts := s.reposts ++ [(p, s.freezeBond)] }
  | .mint p upper rs => let s := s.next
    do
    acts s p
    unless s.now ≤ upper do throw .expiredValidity
    let r :: rest := rs | throw .noReplies
    unless rs.all (fun x => s.replies.contains ⟨p, x⟩) do throw .replyNotHeld
    unless (rs.map (·.witness)).Nodup do throw .duplicateWitness
    let some ks := s.checkpointState | throw .notCheckpointState
    unless rs.all (fun x => ks.witnesses.contains x.witness) do throw .unlistedWitness
    unless rs.all (fun x => x.facts == r.facts) do throw .disagreeingReplies
    let f := r.facts
    unless f.ee == s.checkpoint && f.k == ks.key && f.n == ks.next && f.b == ks.witnesses &&
        f.bt == ks.threshold do throw .notCheckpointState
    unless rs.all (fun x => x.dt ≤ upper) do throw .futureDated
    let att := attestationOf r rest
    pure { s with tokens := s.tokens ++ [⟨att, p⟩] }
  | .burn p a => let s := s.next
    do
    acts s p
    unless s.tokens.contains ⟨a, p⟩ do throw .noToken
    pure { s with tokens := s.tokens.erase ⟨a, p⟩ }
  | .spend c p signer upper a => let s := s.next
    do
    if s.suspended then throw .suspendedCheckpoint
    if s.claim.isSome then throw .keysRetired
    unless s.now ≤ upper do throw .expiredValidity
    unless canSign s p signer do throw .cannotSign
    let some ks := s.checkpointState | throw .notCheckpointKey
    unless ks.key == signer do throw .notCheckpointKey
    fresh s c upper a (fun _ => true)
    pure { s with accepted := s.accepted ++
      [⟨c, .keys p signer, s.now, upper, s.checkpoint, a⟩] }
  | .consume c p view q upper a => let s := s.next
    do
    acts s p
    if s.suspended then throw .suspendedCheckpoint
    unless s.now ≤ upper do throw .expiredValidity
    unless view < s.kel.length do throw .beyondLog
    unless s.checkpoint ≤ view do throw .beforeCheckpoint
    if laterEstablishment s.kel s.checkpoint view then throw .signedByLaterKeys
    unless obtains s p (view + 1) do throw .withheld
    unless q.holds (s.kel.take (view + 1)) do throw .notAnchored
    fresh s c upper a (fun att => match c.comparison with
      | .establishment => true
      | .latestEvent => att.namesLatest s.kel view)
    pure { s with accepted := s.accepted ++
      [⟨c, .anchor p view q, s.now, upper, s.checkpoint, a⟩] }

/-- A registered checkpoint at the controller's inception (made at time 0 and
receipted by `receipts`), published to outsiders, in a registry created with
`faultBound`, the suspension claims' `window` and `bond`, and the checkpoint's
freeze bond `freezeBond` (`B`). -/
def initial (said : Digest) (inception : KeyState) (receipts : List Witness)
    (faultBound window bond freezeBond : Nat) (willing witnessesPublic : Bool) : State where
  now := 0
  kel := [⟨said, 0, .establishment inception, receipts.map (·, 0)⟩]
  checkpoint := 0
  faultBound
  window
  bond
  freezeBond
  bondHeld := true
  payouts := []
  claim := none
  stakeHeld := 0
  suspended := false
  settled := none
  reposts := []
  slashed := []
  willing
  witnessesPublic
  publicity := [(0, witnessesPublic)]
  served := 1
  seen := receipts.map (·, 1)
  leaked := []
  compromised := []
  replies := []
  tokens := []
  accepted := []

/-- The states reachable from an enrolled registration (principle XIV, R14),
through accepted steps. -/
inductive Reach : State → Prop
  | initial (said : Digest) (inception : KeyState) (receipts : List Witness)
      (faultBound window bond freezeBond : Nat) (willing witnessesPublic : Bool)
      (enrollment : enrolled inception receipts window bond freezeBond = true) :
      Reach (initial said inception receipts faultBound window bond freezeBond willing
        witnessesPublic)
  | step {s s' : State} (a : Action) : Reach s → step s a = .ok s' → Reach s'

/-- Accepted steps from one state to another. -/
inductive Steps : State → State → Prop
  | refl (s : State) : Steps s s
  | tail {s t u : State} (a : Action) : Steps s t → step t a = .ok u → Steps s u

/-- Replay a trace from a state. -/
def replay (s : State) : List Action → Except Refusal State
  | [] => pure s
  | a :: rest => do replay (← step s a) rest

end CardanoKeri.Freshness
