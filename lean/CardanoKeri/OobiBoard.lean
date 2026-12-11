import Lean.Data.Json
import CardanoKeri.OobiBoardDate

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

The writer's checkpoint is a minimal view, from identifier to current keys and live
status, read by the board's steps and written by none of them. An `EnvMove` is an action
of the environment outside the board, such as the writer rotating its keys.

What the model does not state: bytes (CBOR datums, token-name encoding, hash functions,
signatures and the CESR forms: a signature is a decidable flag in `Evidence`, never
restated); fees and minimum ADA (an entry's value is its deposit; the writer pays the fee
and any extra minimum ADA a longer URL needs); the output reference of the recreated
output of an update (the model keeps the identity of the entry across it); what an OOBI
serves and the hunter's ranking (checked off chain against the checkpoint); the identity
registry and its checkpoints, beyond the current keys and live status of a writer; the odd
deposit, which is open: the model takes the deposit as even (`Params.WellFormed`). -/
open Lean

namespace CardanoKeri.OobiBoard

/-- A KERI identifier, as text. -/
abbrev Aid := String

/-- A public key, as text. -/
abbrev Key := String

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
default), and the token-name prefix of a target, which is opaque. -/
structure Params where
  rule : WriterRule
  deposit : Nat
  witnessRecords : Bool
  prefixOf : Aid → String

/-- A parameter record is well formed when the deposit is even, so that the two halves of
a burn add up to it. The odd deposit is an open question. -/
def Params.WellFormed (p : Params) : Prop := p.deposit % 2 = 0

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

/-- The board's moves: mint one or many entries in one step, update an entry in place
with the recreated output, burn an entry with the two payments the transaction makes. -/
inductive Action where
  | mint (outs : List Out)
  | update (ref : EntryId) (out : Out)
  | burn (ref : EntryId) (toWriter toTreasury : Nat)
  deriving DecidableEq, Repr

/-- What a validator verifies over bytes, taken as given and never restated: whether a
signature by a key over a datum was presented and verifies (the signed introduction),
whether the transaction carries a key's signature, and whether a record carries its
witness's own signature. -/
structure Evidence where
  verifies : Key → Datum → Bool
  txSigned : Key → Bool
  witnessSigned : Datum → Bool

/-- The evidence of three finite tables. -/
def Evidence.ofTables (verified : List (Key × Datum)) (signers : List Key)
    (witness : List Datum) : Evidence :=
  ⟨fun k d => decide ((k, d) ∈ verified), fun k => decide (k ∈ signers),
    fun d => decide (d ∈ witness)⟩

/-- The checkpoint of a writer as the board reads it: its current keys and whether it is
live. -/
structure Checkpoint where
  keys : List Key
  live : Bool
  deriving DecidableEq, Repr, ToJson, FromJson

/-- The writers' checkpoints: identifier to checkpoint. -/
abbrev View := List (Aid × Checkpoint)

/-- The checkpoint of an identifier. -/
def View.get (v : View) (a : Aid) : Option Checkpoint :=
  (v.find? (fun e => e.1 == a)).map (·.2)

/-- What the environment outside the board does to the view: an identifier is booked with
keys, rotates to new keys, or stops being live. -/
inductive EnvMove where
  | book (a : Aid) (keys : List Key)
  | rotate (a : Aid) (keys : List Key)
  | retire (a : Aid)
  deriving DecidableEq, Repr

/-- The view after an environment move. -/
def View.apply (v : View) : EnvMove → View
  | .book a ks => if (v.get a).isSome then v else (a, ⟨ks, true⟩) :: v
  | .rotate a ks => v.map fun e => if e.1 == a then (a, ⟨ks, e.2.live⟩) else e
  | .retire a => v.map fun e => if e.1 == a then (a, ⟨e.2.keys, false⟩) else e

/-- The named refusals (R6), in the order their guards are checked. -/
inductive Refusal where
  | witnessRecordsOff
  | wrongTokenPrefix
  | malformedDate
  | depositNotPaid
  | notAtBoard
  | unknownWriter
  | writerNotLive
  | introductionNotSigned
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
  | wrongSplit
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
  | .introductionNotSigned => "introduction not signed by a current key"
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
  | .wrongSplit => "deposit not split in half"

/-- Whether a name starts with a prefix. -/
def hasPrefix (name pre : String) : Bool := pre.toList.isPrefixOf name.toList

/-- Whether a date text denotes a strictly later instant than another (R2, R5). A text
that is not a well-formed date is never later and never earlier. -/
def newerThan (cur next : String) : Bool :=
  match instantOf cur, instantOf next with
  | some c, some n => decide (c < n)
  | _, _ => false

/-- The refusal of the writer's authentication for a datum of a kind, if any (R1, R2, R3).
An address entry follows the selected writer rule: a signed introduction checked against
the keys of the writer's live checkpoint, or the signature of the Cardano key named in the
datum. A witness record is about its own witness and carries that witness's own signature;
anyone may post it. -/
def authRefusal (p : Params) (ev : Evidence) (v : View) (kind : Kind) (d : Datum) :
    Option Refusal :=
  match kind with
  | .witnessRecord =>
      if d.target ≠ d.writer then some .recordNotOfItsWitness
      else if ev.witnessSigned d = false then some .witnessDidNotSign
      else none
  | .address =>
      match p.rule with
      | .introduction =>
          match v.get d.writer with
          | none => some .unknownWriter
          | some c =>
              if c.live = false then some .writerNotLive
              else if c.keys.any (fun k => ev.verifies k d) then none
              else some .introductionNotSigned
      | .namedKey =>
          match d.key with
          | none => some .noNamedKey
          | some k => if ev.txSigned k then none else some .namedKeyDidNotSign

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

/-- The refusal of a burn of an entry with two payments, if any (R3). -/
def burnRefusal (p : Params) (ev : Evidence) (v : View) (e : Entry) (toWriter toTreasury : Nat) :
    Option Refusal :=
  if e.kind = .witnessRecord then some .witnessRecordBurnOpen
  else
    match authRefusal p ev v e.kind e.datum with
    | some why => some why
    | none =>
        if toWriter = e.deposit / 2 ∧ toTreasury = e.deposit / 2 then none else some .wrongSplit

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
  | .burn r toWriter toTreasury =>
      match b.get r with
      | none => .error .noSuchEntry
      | some e =>
          match burnRefusal p ev v e toWriter toTreasury with
          | some why => .error why
          | none => .ok (b.remove r)

/-- The identities of the entries a step names: the new identities of a mint, the entry an
update or a burn is about (R4). -/
def touched (b : Board) : Action → List EntryId
  | .mint outs => (Board.fresh b.next outs).map (·.ref)
  | .update r _ => [r]
  | .burn r _ _ => [r]

/-- The refusal of a step, if it is refused. -/
def refusalOf : Except Refusal Board → Option Refusal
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

/-- The functional step of the world. A board step leaves the view as it was. -/
def worldFn (p : Params) (ev : Evidence) (w : World) : Move → Except Refusal World
  | .board a => (stepFn p ev w.view w.board a).map fun b => { w with board := b }
  | .env m => .ok { w with view := w.view.apply m }

/-- Reachable worlds: an empty board with any view, and any world a step accepts from a
reachable world, with any evidence. The function is the machine. -/
inductive Reach (p : Params) : World → Prop where
  | start (v : View) : Reach p ⟨Board.empty, v⟩
  | step (w w' : World) (ev : Evidence) (m : Move) :
      Reach p w → worldFn p ev w m = .ok w' → Reach p w'

/-- A run of moves from a world, each with its evidence: every step accepted. -/
inductive Run (p : Params) : World → List (Evidence × Move) → World → Prop where
  | nil (w : World) : Run p w [] w
  | cons (w w' w'' : World) (ev : Evidence) (m : Move) (ms : List (Evidence × Move)) :
      worldFn p ev w m = .ok w' → Run p w' ms w'' → Run p w ((ev, m) :: ms) w''

end CardanoKeri.OobiBoard
