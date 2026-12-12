import Lean.Data.Json
import CardanoKeri.OobiBoardDate

/-! The OOBI board: addresses for identifiers, held on chain as entries (requirements R1
to R7 and the invariants of `specs/722-oobi-board/spec.md`, issue 722).

An entry is one output at the board address holding one board token and the deposit,
with a datum of target, OOBI, writer key and date. Entries are told apart by their own
identity (`EntryId`), never by token name or by the pair (target, writer key): two entries
may share both. The board is not a Singular registry (`specs/722-oobi-board/plan.md`).

The writer of an entry is a plain Cardano key named in the datum. It signs the mint, the
update and the burn, and the writer's half of a burn is paid to it. Nothing about a
checkpoint, a KERI introduction or a rotation is part of the machine: the board holds no
checkpoint and reads none, so no board step can change one.

Three steps move the board. A mint creates one or many entries, all or none (R1). An update
replaces the datum of one entry in place with a strictly later instant (R2). A burn removes
one entry and splits its deposit between the writer key and the treasury (R3). Every refusal
has a name (R6). A step names the entries it touches and no others (R4). Dates are
compared as instants (R5).

The open points of the specification are the fields of `Params`, and every guarantee is
stated for every value of them (R7): the deposit, whether witness address records are an
entry kind, and the function that gives a target's token-name prefix. That function is
opaque: the model never restates the hash.

What the model does not state: bytes (CBOR datums, token-name encoding, hash functions and
signatures: a signature is a decidable flag in `Evidence`, never restated); fees and
minimum ADA (an entry's value is its deposit; the writer pays the fee and any extra minimum
ADA a longer URL needs); the output reference of the recreated output of an update (the
model keeps the identity of the entry across it); what an OOBI serves and the hunter's
ranking (checked off chain against the checkpoint); the identity registry and its
checkpoints, which the board neither reads nor changes; what an entry claims about its
target, which is decided: an entry may name any identifier, the board reads no checkpoint (the
target's included), and an entry claims only that its writer key says the identifier's KEL
is served at the URL; that the deposit covers an entry output's minimum ADA, a condition on
the deployment; the odd deposit, which a deployment refuses, so the model takes the deposit
as even, by construction of `Params`. The writer's half of a burn is paid to a key, a single field of
`Burn`, and a burn that pays it to a key other than the writer key is refused. -/
open Lean

namespace CardanoKeri.OobiBoard

/-- A KERI identifier, as text. -/
abbrev Aid := String

/-- A Cardano key, as text: the writer of an entry, and the destination of the writer's
half of a burn. -/
abbrev Key := String

/-- The name of a board token, as text. -/
abbrev TokenName := String

/-- The identity of an entry: allocated once when it is minted, kept through its updates,
and never given again after it is burned. -/
abbrev EntryId := Nat

/-- The kind of an entry: an address entry written by its writer key, or, when the model
switch allows it, a witness's own signed address record that anyone may post. -/
inductive Kind where
  | address
  | witnessRecord
  deriving DecidableEq, Repr

/-- The text of a kind, for readers and for the corpus. -/
def Kind.name : Kind → String
  | .address => "address"
  | .witnessRecord => "witness record"

/-- The open points of the specification as parameters of the model (R7): the deposit in
lovelace, whether witness address records are an entry kind (off by default), and the
token-name prefix of a target, which is opaque. The deposit is even by construction: how an
odd deposit splits on a burn is an open question, so no parameter record has one. -/
structure Params where
  deposit : Nat
  deposit_even : deposit % 2 = 0
  witnessRecords : Bool
  prefixOf : Aid → String

/-- The datum of an entry: the target the OOBI is about, the OOBI, the writer key and the
date text. For a witness record the writer field holds the witness's own identifier. -/
structure Datum where
  target : Aid
  oobi : String
  writer : Key
  date : String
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
transaction, never an ordinary output), the amount paid as the writer's half and the key
whose payment credential that output carries. -/
structure Burn where
  tokenBurned : Bool
  donation : Nat
  toWriter : Nat
  destination : Key
  deriving DecidableEq, Repr

/-- The board's moves: mint one or many entries in one step, update an entry in place
with the recreated output, burn an entry as the transaction observes it. -/
inductive Action where
  | mint (outs : List Out)
  | update (ref : EntryId) (out : Out)
  | burn (ref : EntryId) (burn : Burn)
  deriving DecidableEq, Repr

/-- What a validator verifies over bytes, taken as given and never restated: whether the
transaction carries a key's signature, and whether a record carries its witness's own
signature. -/
structure Evidence where
  txSigned : Key → Bool
  witnessSigned : Datum → Bool

/-- The evidence of two finite tables. -/
def Evidence.ofTables (signers : List Key) (witness : List Datum) : Evidence :=
  ⟨fun k => decide (k ∈ signers), fun d => decide (d ∈ witness)⟩

/-- The named refusals (R6), in the order their guards are checked. -/
inductive Refusal where
  | witnessRecordsOff
  | wrongTokenPrefix
  | malformedDate
  | depositNotPaid
  | notAtBoard
  | writerDidNotSign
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
  | writerHalfElsewhere
  deriving DecidableEq, Repr

/-- The text of a refusal name. -/
def Refusal.name : Refusal → String
  | .witnessRecordsOff => "witness records are off"
  | .wrongTokenPrefix => "token name does not start with the target prefix"
  | .malformedDate => "malformed date"
  | .depositNotPaid => "deposit not paid"
  | .notAtBoard => "output not at the board address"
  | .writerDidNotSign => "the writer key did not sign"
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
  | .writerHalfElsewhere => "the writer's half is not paid to the writer key"

/-- Whether a name starts with a prefix. -/
def hasPrefix (name pre : String) : Bool := pre.toList.isPrefixOf name.toList

/-- Whether a date text denotes a strictly later instant than another (R2, R5). A text
that is not a well-formed date is never later and never earlier. -/
def newerThan (cur next : String) : Bool :=
  match instantOf cur, instantOf next with
  | some c, some n => decide (c < n)
  | _, _ => false

/-- The refusal of the writer's authentication for a datum of a kind, if any (R1, R2, R3).
An address entry carries the signature of the writer key its datum names. A witness record
is about its own witness and carries that witness's own signature; anyone may post it. -/
def authRefusal (ev : Evidence) (kind : Kind) (d : Datum) : Option Refusal :=
  match kind with
  | .witnessRecord =>
      if d.target ≠ d.writer then some .recordNotOfItsWitness
      else if ev.witnessSigned d = false then some .witnessDidNotSign
      else none
  | .address => if ev.txSigned d.writer then none else some .writerDidNotSign

/-- The refusal of one output of a mint, if any (R1). -/
def outRefusal (p : Params) (ev : Evidence) (o : Out) : Option Refusal :=
  if o.kind = .witnessRecord ∧ p.witnessRecords = false then some .witnessRecordsOff
  else if hasPrefix o.name (p.prefixOf o.datum.target) = false then some .wrongTokenPrefix
  else if (parseDt o.datum.date).isNone then some .malformedDate
  else if o.paid ≠ p.deposit then some .depositNotPaid
  else if o.atBoard = false then some .notAtBoard
  else authRefusal ev o.kind o.datum

/-- The first refusal among the outputs of a mint, if any (R1: all or nothing). -/
def mintRefusal (p : Params) (ev : Evidence) : List Out → Option Refusal
  | [] => none
  | o :: os =>
      match outRefusal p ev o with
      | some why => some why
      | none => mintRefusal p ev os

/-- The refusal of an update of an entry by a recreated output, if any (R2). -/
def updateRefusal (ev : Evidence) (e : Entry) (o : Out) : Option Refusal :=
  if o.kind ≠ e.kind then some .kindChanged
  else if o.name ≠ e.name then some .tokenChanged
  else if o.datum.target ≠ e.datum.target then some .targetChanged
  else if o.datum.writer ≠ e.datum.writer then some .writerChanged
  else if (parseDt o.datum.date).isNone then some .malformedDate
  else if o.paid ≠ e.deposit then some .depositChanged
  else if o.atBoard = false then some .notAtBoard
  else
    match authRefusal ev e.kind o.datum with
    | some why => some why
    | none => if newerThan e.datum.date o.datum.date then none else some .notNewer

/-- The refusal of a burn of an entry as the transaction observes it, if any (R3): the
board token is burned, the entry's writer key signed the transaction, the treasury donation
is half the deposit, the writer's half is the other half and it is paid to the writer key. -/
def burnRefusal (ev : Evidence) (e : Entry) (bu : Burn) : Option Refusal :=
  if e.kind = .witnessRecord then some .witnessRecordBurnOpen
  else if bu.tokenBurned = false then some .tokenKept
  else if ev.txSigned e.datum.writer = false then some .writerDidNotSign
  else if bu.donation ≠ e.deposit / 2 then some .donationNotHalf
  else if bu.toWriter ≠ e.deposit / 2 then some .writerNotPaidHalf
  else if bu.destination ≠ e.datum.writer then some .writerHalfElsewhere
  else none

/-- The functional step of the board: the next board or the named refusal. A step that
names entries changes those and no others (R4). -/
def stepFn (p : Params) (ev : Evidence) (b : Board) : Action → Except Refusal Board
  | .mint outs =>
      if outs.isEmpty then .error .emptyMint
      else
        match mintRefusal p ev outs with
        | some why => .error why
        | none => .ok (b.addAll outs)
  | .update r o =>
      match b.get r with
      | none => .error .noSuchEntry
      | some e =>
          match updateRefusal ev e o with
          | some why => .error why
          | none => .ok (b.replace r o.datum)
  | .burn r bu =>
      match b.get r with
      | none => .error .noSuchEntry
      | some e =>
          match burnRefusal ev e bu with
          | some why => .error why
          | none => .ok (b.remove r)

/-- The identities of the entries a step names: the new identities of a mint, the entry an
update or a burn is about (R4). -/
def touched (b : Board) : Action → List EntryId
  | .mint outs => (Board.fresh b.next outs).map (·.ref)
  | .update r _ => [r]
  | .burn r _ => [r]

/-- The refusal of a step, if it is refused. -/
def refusalOf {α : Type} : Except Refusal α → Option Refusal
  | .error why => some why
  | .ok _ => none

/-- Reachable boards: the empty board, and any board a step accepts from a reachable board,
with any evidence. The function is the machine. -/
inductive Reach (p : Params) : Board → Prop where
  | start : Reach p Board.empty
  | step (b b' : Board) (ev : Evidence) (a : Action) :
      Reach p b → stepFn p ev b a = .ok b' → Reach p b'

/-- A run of steps from a board, each with its evidence: every step accepted. -/
inductive Run (p : Params) : Board → List (Evidence × Action) → Board → Prop where
  | nil (b : Board) : Run p b [] b
  | cons (b b' b'' : Board) (ev : Evidence) (a : Action) (as : List (Evidence × Action)) :
      stepFn p ev b a = .ok b' → Run p b' as b'' → Run p b ((ev, a) :: as) b''

end CardanoKeri.OobiBoard
