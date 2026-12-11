import Lean.Data.Json
import CardanoKeri.OobiBoardDate
import CardanoKeri.Duplicity

/-! The OOBI board: addresses for identifiers, held on chain as entries (requirements R1
to R7 and the invariants of `specs/722-oobi-board/spec.md`, issue 722).

An entry is one output at the board address holding one board token and the deposit,
with a datum of target, OOBI, writer and date. Entries are told apart by their own
identity (`EntryId`), never by token name or by the pair (target, writer): two entries may
share both. The board is not a Singular registry (`specs/722-oobi-board/plan.md`).

Three steps move the board. A mint creates one or many entries, all or none (R1). An update
replaces the datum of one entry in place with a strictly later instant (R2). A burn removes
one entry and splits its deposit between the writer and the treasury (R3). Every refusal
has a name (R6). A step names the entries it touches and no others (R4). Dates are
compared as instants (R5).

The open points of the specification are the fields of `Params`, and every guarantee is
stated for every value of them (R7): the writer rule, the deposit, whether witness
address records are an entry kind, and the function that gives a target's token-name
prefix. That function is opaque: the model never restates the hash.

The writer's checkpoint is a minimal view, from identifier to current keys, signing threshold and live
status, read by the board's steps and written by none of them. An `EnvMove` is an action
of the environment outside the board, such as the writer rotating its keys.

What the model does not state: bytes (CBOR datums, token-name encoding, hash functions,
signatures and the CESR forms: a signature is a decidable flag in `Evidence`, never
restated); fees and minimum ADA (an entry's value is its deposit; the writer pays the fee
and any extra minimum ADA a longer URL needs); the output reference of the recreated
output of an update (the model keeps the identity of the entry across it); what an OOBI
serves and the hunter's ranking (checked off chain against the checkpoint); the identity
registry and its checkpoints, beyond the current keys, signing threshold and live status of a writer; the odd
deposit, which is open: the model takes the deposit as even, by construction of\n`Params`; the writer's half of a burn under the introduction rule goes to a destination that\nthe writer's signed withdrawal names (a single field of `Burn`), and under the second rule to\nwhatever the signed transaction pays. -/
open Lean

namespace CardanoKeri.OobiBoard

/-- A KERI identifier, as text. -/
abbrev Aid := String

/-- A Cardano key, as text: the key a datum names under the second writer rule. -/
abbrev Key := String

/-- The identity of a KERI key as the repository's threshold evaluation takes it
(`CardanoKeri.Duplicity.Threshold.satisfied`): an abstract natural number. -/
abbrev KeriKey := Nat

/-- The name of a board token, as text. -/
abbrev TokenName := String

/-- The identity of an entry: allocated once when it is minted, kept through its updates,
and never given again after it is burned. -/
abbrev EntryId := Nat

/-- How a writer is authenticated, an open point of the specification (R7): a signed
introduction from the writer's own KERI identifier, checked against the writer's
checkpoint, or a Cardano key named in the datum, which must sign the transaction. -/
inductive WriterRule where
  | introduction
  | namedKey
  deriving DecidableEq, Repr

/-- The kind of an entry: an address entry written by its writer, or, when the model
switch allows it, a witness's own signed address record that anyone may post. -/
inductive Kind where
  | address
  | witnessRecord
  deriving DecidableEq, Repr

/-- The text of a kind, for readers and for the corpus. -/
def Kind.name : Kind → String
  | .address => "address"
  | .witnessRecord => "witness record"

/-- The open points of the specification as parameters of the model (R7): the writer rule,
the deposit in lovelace, whether witness address records are an entry kind (off by
default), and the token-name prefix of a target, which is opaque. The deposit is even
by construction: how an odd deposit splits on a burn is an open question, so no
parameter record has one. -/
structure Params where
  rule : WriterRule
  deposit : Nat
  deposit_even : deposit % 2 = 0
  witnessRecords : Bool
  prefixOf : Aid → String

/-- The datum of an entry: the target the OOBI is about, the OOBI, the writer, the date
text and, under the second writer rule, the Cardano key named as the writer's. -/
structure Datum where
  target : Aid
  oobi : String
  writer : Aid
  date : String
  key : Option Key
  deriving DecidableEq, Repr, ToJson, FromJson

/-- One entry of the board. -/
structure Entry where
  ref : EntryId
  kind : Kind
  name : TokenName
  datum : Datum
  deposit : Nat
  deriving DecidableEq, Repr

/-- The board: its live entries and the next identity to give. -/
structure Board where
  entries : List Entry
  next : Nat
  deriving DecidableEq, Repr

/-- The empty board. -/
def Board.empty : Board := ⟨[], 0⟩

/-- The entry of an identity, if live. -/
def Board.get (b : Board) (r : EntryId) : Option Entry :=
  b.entries.find? (fun e => e.ref == r)

/-- One output a transaction creates at the board: its kind, token name, datum, the value
paid into it and whether it sits at the board address (the last two are what a
validator observes of the output). -/
structure Out where
  kind : Kind
  name : TokenName
  datum : Datum
  paid : Nat
  atBoard : Bool
  deriving DecidableEq, Repr

/-- The entries a mint of outputs creates when the next identity is `n`: one per output,
in order, under consecutive identities. -/
def Board.fresh (n : Nat) : List Out → List Entry
  | [] => []
  | o :: os => ⟨n, o.kind, o.name, o.datum, o.paid⟩ :: Board.fresh (n + 1) os

/-- The board with one entry added under the next identity. -/
def Board.add (b : Board) (o : Out) : Board :=
  ⟨b.entries ++ [⟨b.next, o.kind, o.name, o.datum, o.paid⟩], b.next + 1⟩

/-- The board with every output of a mint added, in order. -/
def Board.addAll (b : Board) : List Out → Board
  | [] => b
  | o :: os => (b.add o).addAll os

/-- The board with the datum of one entry replaced. -/
def Board.replace (b : Board) (r : EntryId) (d : Datum) : Board :=
  ⟨b.entries.map fun e => if e.ref = r then { e with datum := d } else e, b.next⟩

/-- The board without one entry. -/
def Board.remove (b : Board) (r : EntryId) : Board :=
  ⟨b.entries.filter fun e => e.ref ≠ r, b.next⟩

/-- What a burn transaction does, as a validator observes it: whether the board token is
burned, the amount of the transaction's treasury donation (the donation field of the
transaction, never an ordinary output), the amount paid to the writer and the destination
that payment goes to. -/
structure Burn where
  tokenBurned : Bool
  donation : Nat
  toWriter : Nat
  destination : String
  deriving DecidableEq, Repr

/-- The board's moves: mint one or many entries in one step, update an entry in place
with the recreated output, burn an entry as the transaction observes it. -/
inductive Action where
  | mint (outs : List Out)
  | update (ref : EntryId) (out : Out)
  | burn (ref : EntryId) (burn : Burn)
  deriving DecidableEq, Repr

/-- What a writer signs to withdraw an entry under the introduction rule: the entry, the
date its datum carries at that moment and the destination of the writer's half. It is
a different message from the datum that published the entry, so the publication evidence
never authorizes a burn, and after an update it no longer matches. -/
structure Withdrawal where
  ref : EntryId
  date : String
  destination : String
  deriving DecidableEq, Repr

/-- The withdrawal message of an entry with a payment destination. -/
def Entry.withdrawal (e : Entry) (destination : String) : Withdrawal :=
  ⟨e.ref, e.datum.date, destination⟩

/-- What a validator verifies over bytes, taken as given and never restated: whether a
signature by a key over a datum was presented and verifies (the signed introduction that
publishes), whether a signature by a key over a withdrawal verifies (the writer's
authorization of a burn), whether the transaction carries a key's signature, and whether
a record carries its witness's own signature. -/
structure Evidence where
  verifies : KeriKey → Datum → Bool
  burnVerifies : KeriKey → Withdrawal → Bool
  txSigned : Key → Bool
  witnessSigned : Datum → Bool

/-- The evidence of four finite tables. -/
def Evidence.ofTables (verified : List (KeriKey × Datum))
    (burnVerified : List (KeriKey × Withdrawal))
    (signers : List Key) (witness : List Datum) : Evidence :=
  ⟨fun k d => decide ((k, d) ∈ verified), fun k w => decide ((k, w) ∈ burnVerified),
    fun k => decide (k ∈ signers), fun d => decide (d ∈ witness)⟩

/-- The checkpoint of a writer as the board reads it: its current keys in order, its
signing threshold in the repository's own form (a count, or weighted clauses) and whether
it is live. -/
structure Checkpoint where
  keys : List KeriKey
  threshold : Duplicity.Threshold
  live : Bool
  deriving DecidableEq, Repr, ToJson, FromJson

/-- Whether the keys whose signature is present satisfy a checkpoint's threshold, as the
repository's rule evaluates it over the current keys in order (`Threshold.satisfied`): a
key counts once however many times it signs, and a weighted rule counts weights, so one
key of a checkpoint may carry the rule alone and another may not. -/
def Checkpoint.met (c : Checkpoint) (ok : KeriKey → Bool) : Bool :=
  c.threshold.satisfied c.keys (c.keys.filter ok)

/-- The writers' checkpoints: identifier to checkpoint. -/
abbrev View := List (Aid × Checkpoint)

/-- The checkpoint of an identifier. -/
def View.get (v : View) (a : Aid) : Option Checkpoint :=
  (v.find? (fun e => e.1 == a)).map (·.2)

/-- What the environment outside the board does to the view: an identifier is booked with
keys and a threshold, rotates to new keys and a new threshold, or stops being live. -/
inductive EnvMove where
  | book (a : Aid) (keys : List KeriKey) (threshold : Duplicity.Threshold)
  | rotate (a : Aid) (keys : List KeriKey) (threshold : Duplicity.Threshold)
  | retire (a : Aid)
  deriving DecidableEq, Repr

/-- The view after an environment move. -/
def View.apply (v : View) : EnvMove → View
  | .book a ks t => if (v.get a).isSome then v else (a, ⟨ks, t, true⟩) :: v
  | .rotate a ks t => v.map fun e => if e.1 == a then (a, ⟨ks, t, e.2.live⟩) else e
  | .retire a => v.map fun e => if e.1 == a then (a, ⟨e.2.keys, e.2.threshold, false⟩) else e

/-- Whether a threshold is well formed for a roster of `n` keys, as the registry admits a
current rule (`onchain/lib/cardano_keri/checkpoint/threshold.ak`, `well_formed`, rules 4
to 12): a count lies between one and the number of keys; weighted clauses are admitted
(`Threshold.admitted`: no empty clause, positive denominators, every nested group
earnable, every clause totalling at least one), no weight exceeds one, and the widths of
the clauses add up to the number of keys. -/
def thresholdWellFormed (t : Duplicity.Threshold) (n : Nat) : Bool :=
  match t with
  | .count m => decide (1 ≤ m ∧ m ≤ n)
  | .weighted _ => t.admitted && t.weightsAtMostOne && decide (t.width = n)

/-- The named refusals (R6), in the order their guards are checked. -/
inductive Refusal where
  | witnessRecordsOff
  | wrongTokenPrefix
  | malformedDate
  | depositNotPaid
  | notAtBoard
  | unknownWriter
  | writerNotLive
  | belowThreshold
  | noNamedKey
  | namedKeyDidNotSign
  | recordNotOfItsWitness
  | witnessDidNotSign
  | emptyMint
  | noSuchEntry
  | kindChanged
  | tokenChanged
  | targetChanged
  | writerChanged
  | depositChanged
  | notNewer
  | witnessRecordBurnOpen
  | tokenKept
  | donationNotHalf
  | writerNotPaidHalf
  | emptyRoster
  | duplicateKey
  | thresholdNotWellFormed
  deriving DecidableEq, Repr

/-- The text of a refusal name. -/
def Refusal.name : Refusal → String
  | .witnessRecordsOff => "witness records are off"
  | .wrongTokenPrefix => "token name does not start with the target prefix"
  | .malformedDate => "malformed date"
  | .depositNotPaid => "deposit not paid"
  | .notAtBoard => "output not at the board address"
  | .unknownWriter => "writer has no checkpoint"
  | .writerNotLive => "writer is not live"
  | .belowThreshold => "signers do not satisfy the checkpoint's threshold"
  | .noNamedKey => "no Cardano key named in the datum"
  | .namedKeyDidNotSign => "the named key did not sign"
  | .recordNotOfItsWitness => "record is not of its own witness"
  | .witnessDidNotSign => "the witness did not sign the record"
  | .emptyMint => "nothing to mint"
  | .noSuchEntry => "no such entry"
  | .kindChanged => "kind changed"
  | .tokenChanged => "token changed"
  | .targetChanged => "target changed"
  | .writerChanged => "writer changed"
  | .depositChanged => "deposit changed"
  | .notNewer => "not a later instant"
  | .witnessRecordBurnOpen => "burn of a witness record is open"
  | .tokenKept => "the board token is not burned"
  | .donationNotHalf => "treasury donation is not half the deposit"
  | .writerNotPaidHalf => "writer is not paid half the deposit"
  | .emptyRoster => "a checkpoint has no keys"
  | .duplicateKey => "a checkpoint lists a key twice"
  | .thresholdNotWellFormed => "the threshold is not well formed for the keys"

/-- The refusal of a roster of keys and a threshold, if any: the registry admits only a
non-empty roster of distinct keys with a well-formed threshold (rules 1, 2, 4 to 12; the key
width of rule 3 is bytes, outside the model). -/
def rosterRefusal (keys : List KeriKey) (t : Duplicity.Threshold) : Option Refusal :=
  if keys.isEmpty then some .emptyRoster
  else if ¬ keys.Nodup then some .duplicateKey
  else if thresholdWellFormed t keys.length = false then some .thresholdNotWellFormed
  else none

/-- The refusal of an environment move, if any: booking or rotating to a roster the
registry would not admit. The writers' view is an abstraction of registry checkpoints, so
it holds only admitted ones. -/
def EnvMove.refusal : EnvMove → Option Refusal
  | .book _ ks t => rosterRefusal ks t
  | .rotate _ ks t => rosterRefusal ks t
  | .retire _ => none

/-- The view after an environment move, or the refusal of the move. -/
def View.step (v : View) (m : EnvMove) : Except Refusal View :=
  match m.refusal with
  | some why => .error why
  | none => .ok (v.apply m)

/-- A view holds only admitted checkpoints: a non-empty roster of distinct keys with a
well-formed threshold. -/
def View.Admitted (v : View) : Prop :=
  ∀ e ∈ v, e.2.keys.isEmpty = false ∧ e.2.keys.Nodup
    ∧ thresholdWellFormed e.2.threshold e.2.keys.length = true

/-- Whether a name starts with a prefix. -/
def hasPrefix (name pre : String) : Bool := pre.toList.isPrefixOf name.toList

/-- Whether a date text denotes a strictly later instant than another (R2, R5). A text
that is not a well-formed date is never later and never earlier. -/
def newerThan (cur next : String) : Bool :=
  match instantOf cur, instantOf next with
  | some c, some n => decide (c < n)
  | _, _ => false

/-- The refusal of a writer's introduction, if any: the writer's checkpoint must exist,
be live, and have its threshold satisfied by the current keys whose signatures are present. -/
def introductionRefusal (v : View) (writer : Aid) (ok : KeriKey → Bool) : Option Refusal :=
  match v.get writer with
  | none => some .unknownWriter
  | some c =>
      if c.live = false then some .writerNotLive
      else if c.met ok then none
      else some .belowThreshold

/-- The refusal of the second writer rule, if any: the datum must name a Cardano key and
the transaction must carry its signature. -/
def namedKeyRefusal (ev : Evidence) (key : Option Key) : Option Refusal :=
  match key with
  | none => some .noNamedKey
  | some k => if ev.txSigned k then none else some .namedKeyDidNotSign

/-- The refusal of the writer's authentication for a datum of a kind, if any (R1, R2, R3).
An address entry follows the selected writer rule: a signed introduction checked against
the writer's live checkpoint and its threshold, or the signature of the Cardano key named
in the datum. A witness record is about its own witness and carries that witness's own
signature; anyone may post it. -/
def authRefusal (p : Params) (ev : Evidence) (v : View) (kind : Kind) (d : Datum) :
    Option Refusal :=
  match kind with
  | .witnessRecord =>
      if d.target ≠ d.writer then some .recordNotOfItsWitness
      else if ev.witnessSigned d = false then some .witnessDidNotSign
      else none
  | .address =>
      match p.rule with
      | .introduction => introductionRefusal v d.writer (fun k => ev.verifies k d)
      | .namedKey => namedKeyRefusal ev d.key

/-- The refusal of the writer's authorization of a withdrawal, if any (R3). Evidence that
authorized a publication is never read here: under the introduction rule the signatures
must be over the withdrawal of this entry with this destination, and under the named-key
rule the named key must sign the burn transaction. -/
def burnAuthRefusal (p : Params) (ev : Evidence) (v : View) (e : Entry) (destination : String) :
    Option Refusal :=
  match p.rule with
  | .introduction =>
      introductionRefusal v e.datum.writer (fun k => ev.burnVerifies k (e.withdrawal destination))
  | .namedKey => namedKeyRefusal ev e.datum.key

/-- The refusal of one output of a mint, if any (R1). -/
def outRefusal (p : Params) (ev : Evidence) (v : View) (o : Out) : Option Refusal :=
  if o.kind = .witnessRecord ∧ p.witnessRecords = false then some .witnessRecordsOff
  else if hasPrefix o.name (p.prefixOf o.datum.target) = false then some .wrongTokenPrefix
  else if (parseDt o.datum.date).isNone then some .malformedDate
  else if o.paid ≠ p.deposit then some .depositNotPaid
  else if o.atBoard = false then some .notAtBoard
  else authRefusal p ev v o.kind o.datum

/-- The first refusal among the outputs of a mint, if any (R1: all or nothing). -/
def mintRefusal (p : Params) (ev : Evidence) (v : View) : List Out → Option Refusal
  | [] => none
  | o :: os =>
      match outRefusal p ev v o with
      | some why => some why
      | none => mintRefusal p ev v os

/-- The refusal of an update of an entry by a recreated output, if any (R2). -/
def updateRefusal (p : Params) (ev : Evidence) (v : View) (e : Entry) (o : Out) :
    Option Refusal :=
  if o.kind ≠ e.kind then some .kindChanged
  else if o.name ≠ e.name then some .tokenChanged
  else if o.datum.target ≠ e.datum.target then some .targetChanged
  else if o.datum.writer ≠ e.datum.writer ∨ o.datum.key ≠ e.datum.key then some .writerChanged
  else if (parseDt o.datum.date).isNone then some .malformedDate
  else if o.paid ≠ e.deposit then some .depositChanged
  else if o.atBoard = false then some .notAtBoard
  else
    match authRefusal p ev v e.kind o.datum with
    | some why => some why
    | none => if newerThan e.datum.date o.datum.date then none else some .notNewer

/-- The refusal of a burn of an entry as the transaction observes it, if any (R3): the
board token is burned, the writer authorized the withdrawal, the treasury donation is half
the deposit and the writer is paid the other half. -/
def burnRefusal (p : Params) (ev : Evidence) (v : View) (e : Entry) (bu : Burn) :
    Option Refusal :=
  if e.kind = .witnessRecord then some .witnessRecordBurnOpen
  else if bu.tokenBurned = false then some .tokenKept
  else
    match burnAuthRefusal p ev v e bu.destination with
    | some why => some why
    | none =>
        if bu.donation ≠ e.deposit / 2 then some .donationNotHalf
        else if bu.toWriter ≠ e.deposit / 2 then some .writerNotPaidHalf
        else none

/-- The functional step of the board: the next board or the named refusal. It reads the
view and never changes it. A step that names entries changes those and no others (R4). -/
def stepFn (p : Params) (ev : Evidence) (v : View) (b : Board) : Action → Except Refusal Board
  | .mint outs =>
      if outs.isEmpty then .error .emptyMint
      else
        match mintRefusal p ev v outs with
        | some why => .error why
        | none => .ok (b.addAll outs)
  | .update r o =>
      match b.get r with
      | none => .error .noSuchEntry
      | some e =>
          match updateRefusal p ev v e o with
          | some why => .error why
          | none => .ok (b.replace r o.datum)
  | .burn r bu =>
      match b.get r with
      | none => .error .noSuchEntry
      | some e =>
          match burnRefusal p ev v e bu with
          | some why => .error why
          | none => .ok (b.remove r)

/-- The identities of the entries a step names: the new identities of a mint, the entry an
update or a burn is about (R4). -/
def touched (b : Board) : Action → List EntryId
  | .mint outs => (Board.fresh b.next outs).map (·.ref)
  | .update r _ => [r]
  | .burn r _ => [r]

/-- The refusal of a step or of a move, if it is refused. -/
def refusalOf {α : Type} : Except Refusal α → Option Refusal
  | .error why => some why
  | .ok _ => none

/-- The board and the writers' view together. -/
structure World where
  board : Board
  view : View
  deriving DecidableEq, Repr

/-- A move of the world: a board step, or an environment move. -/
inductive Move where
  | board (a : Action)
  | env (m : EnvMove)
  deriving DecidableEq, Repr

/-- The functional step of the world. A board step leaves the view as it was; an
environment move is refused when it would book or rotate to a checkpoint the registry would
not admit. -/
def worldFn (p : Params) (ev : Evidence) (w : World) : Move → Except Refusal World
  | .board a => (stepFn p ev w.view w.board a).map fun b => { w with board := b }
  | .env m =>
      match w.view.step m with
      | .error why => .error why
      | .ok v => .ok { w with view := v }

/-- Reachable worlds: an empty board with any admitted view, and any world a step accepts from a
reachable world, with any evidence. The function is the machine. -/
inductive Reach (p : Params) : World → Prop where
  | start (v : View) (admitted : v.Admitted) : Reach p ⟨Board.empty, v⟩
  | step (w w' : World) (ev : Evidence) (m : Move) :
      Reach p w → worldFn p ev w m = .ok w' → Reach p w'

/-- A run of moves from a world, each with its evidence: every step accepted. -/
inductive Run (p : Params) : World → List (Evidence × Move) → World → Prop where
  | nil (w : World) : Run p w [] w
  | cons (w w' w'' : World) (ev : Evidence) (m : Move) (ms : List (Evidence × Move)) :
      worldFn p ev w m = .ok w' → Run p w' ms w'' → Run p w ((ev, m) :: ms) w''

end CardanoKeri.OobiBoard
