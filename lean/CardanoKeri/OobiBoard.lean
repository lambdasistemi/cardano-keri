import Lean.Data.Json

/-! The OOBI board, a tip line: information about identifiers, held on chain as entries
(requirements R1 to R6 and the invariants of `specs/722-oobi-board/spec.md`, issue 722).

An entry is one output at the board address holding one board token and the deposit, with a
datum of a writer key and opaque content. The token name is meant as the full hash of the
target, and the content of an OOBI tip carries a target, a URL and a date; the model treats
the token name and the content as opaque texts that the board stores and never judges. Entries
are told apart by their own identity (`EntryId`), never by token name: several entries may
share one. The board is not a Singular registry (`specs/722-oobi-board/plan.md`).

The writer of an entry is a plain Cardano key named in the datum. It signs the mint, the update
and the burn, and the writer's half of a burn is paid to it. Nothing about a checkpoint, a KERI
introduction or a rotation is part of the machine: the board holds no checkpoint and reads
none, so no board step can change one.

Three steps move the board. A mint creates one or many entries, all or none (R1). An update
replaces the content of one entry in place (R2). A burn removes one entry and splits its deposit
between the writer key and the treasury (R3). Every refusal has a name (R5). A step names the
entries it touches and no others (R4).

The only parameter is the deposit, one even amount fixed at deployment (R6): a deployment with an
odd amount is refused by `deployFn`, so every `Params` has an even deposit and every guarantee is
stated for every one.

What the model does not state: bytes (CBOR datums, token-name encoding, the hash function and
signatures: a signature is a decidable flag in `Evidence`, never restated); fees and minimum ADA
(an entry's value is its deposit; that the deposit covers an entry output's minimum ADA is a
condition of the deployment; the writer pays the fee and any extra minimum ADA longer content
needs); the output reference of the recreated output of an update (the model keeps the identity
of the entry across it); what the content means, what a URL serves and the hunter's checks
(off chain); the identity registry and its checkpoints, which the board neither reads nor
changes; whether the content names the identifier whose hash is the token name. The writer's
half of a burn is paid to a key, a single field of `Burn`, and a burn that pays it to a key other
than the writer key is refused. -/
open Lean

namespace CardanoKeri.OobiBoard

/-- A Cardano key, as text: the writer of an entry, and the destination of the writer's half of
a burn. -/
abbrev Key := String

/-- The name of a board token, as text: meant as the full hash of the target, never read. -/
abbrev TokenName := String

/-- The identity of an entry: allocated once when it is minted, kept through its updates, and
never given again after it is burned. -/
abbrev EntryId := Nat

/-- The refusals (R5, R6), in the order their guards are checked. -/
inductive Refusal where
  | oddDeposit
  | notOneToken
  | depositNotPaid
  | notAtBoard
  | writerDidNotSign
  | emptyMint
  | noSuchEntry
  | tokenChanged
  | writerChanged
  | depositChanged
  | tokenKept
  | donationNotHalf
  | writerNotPaidHalf
  | writerHalfElsewhere
  deriving DecidableEq, Repr

/-- The text of a refusal name. -/
def Refusal.name : Refusal → String
  | .oddDeposit => "the deposit is odd"
  | .notOneToken => "the output does not hold exactly one board token"
  | .depositNotPaid => "deposit not paid"
  | .notAtBoard => "output not at the board address"
  | .writerDidNotSign => "the writer key did not sign"
  | .emptyMint => "nothing to mint"
  | .noSuchEntry => "no such entry"
  | .tokenChanged => "token changed"
  | .writerChanged => "writer changed"
  | .depositChanged => "deposit changed"
  | .tokenKept => "the board token is not burned"
  | .donationNotHalf => "treasury donation is not half the deposit"
  | .writerNotPaidHalf => "writer is not paid half the deposit"
  | .writerHalfElsewhere => "the writer's half is not paid to the writer key"

/-- The parameter of the model (R6): the deposit in lovelace, even by construction. How an odd
deposit would split is not asked: a deployment with one is refused. -/
structure Params where
  deposit : Nat
  deposit_even : deposit % 2 = 0

/-- The deployment of a board with a deposit: the parameters, or the refusal of an odd deposit
(R6). -/
def deployFn (deposit : Nat) : Except Refusal Params :=
  if h : deposit % 2 = 0 then .ok ⟨deposit, h⟩ else .error .oddDeposit

/-- The datum of an entry: the writer key and the content, which the board never interprets. -/
structure Datum where
  writer : Key
  content : String
  deriving DecidableEq, Repr, ToJson, FromJson

/-- One entry of the board. -/
structure Entry where
  ref : EntryId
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

/-- One output a transaction creates: its token name, datum, the number of board tokens it
holds, the value paid into it and whether it sits at the board address (the last three are what
a validator observes of the output). -/
structure Out where
  name : TokenName
  datum : Datum
  tokens : Nat
  paid : Nat
  atBoard : Bool
  deriving DecidableEq, Repr

/-- The entries a mint of outputs creates when the next identity is `n`: one per output, in
order, under consecutive identities. -/
def Board.fresh (n : Nat) : List Out → List Entry
  | [] => []
  | o :: os => ⟨n, o.name, o.datum, o.paid⟩ :: Board.fresh (n + 1) os

/-- The board with one entry added under the next identity. -/
def Board.add (b : Board) (o : Out) : Board :=
  ⟨b.entries ++ [⟨b.next, o.name, o.datum, o.paid⟩], b.next + 1⟩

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

/-- What a burn transaction does, as a validator observes it: whether the board token is burned,
the amount of the transaction's treasury donation (the donation field of the transaction, never
an ordinary output), the amount paid as the writer's half and the key whose payment credential
that output carries. -/
structure Burn where
  tokenBurned : Bool
  donation : Nat
  toWriter : Nat
  destination : Key
  deriving DecidableEq, Repr

/-- The board's moves: mint one or many entries in one step, update an entry in place with the
recreated output, burn an entry as the transaction observes it. -/
inductive Action where
  | mint (outs : List Out)
  | update (ref : EntryId) (out : Out)
  | burn (ref : EntryId) (burn : Burn)
  deriving DecidableEq, Repr

/-- What a validator verifies over bytes, taken as given and never restated: whether the
transaction carries a key's signature. -/
structure Evidence where
  txSigned : Key → Bool

/-- The evidence of a finite table of signers. -/
def Evidence.ofSigners (signers : List Key) : Evidence :=
  ⟨fun k => decide (k ∈ signers)⟩

/-- The refusal of the writer check for a writer key, if any (R1, R2, R3). -/
def writerRefusal (ev : Evidence) (writer : Key) : Option Refusal :=
  if ev.txSigned writer then none else some .writerDidNotSign

/-- The refusal of one output of a mint, if any (R1). -/
def outRefusal (p : Params) (ev : Evidence) (o : Out) : Option Refusal :=
  if o.tokens ≠ 1 then some .notOneToken
  else if o.paid ≠ p.deposit then some .depositNotPaid
  else if o.atBoard = false then some .notAtBoard
  else writerRefusal ev o.datum.writer

/-- The first refusal among the outputs of a mint, if any (R1: all or nothing). -/
def mintRefusal (p : Params) (ev : Evidence) : List Out → Option Refusal
  | [] => none
  | o :: os =>
      match outRefusal p ev o with
      | some why => some why
      | none => mintRefusal p ev os

/-- The refusal of an update of an entry by a recreated output, if any (R2): the token, the
writer key and the deposit stay, the output stays at the board address and the stored writer key
signs. The new content is not judged. -/
def updateRefusal (ev : Evidence) (e : Entry) (o : Out) : Option Refusal :=
  if o.name ≠ e.name ∨ o.tokens ≠ 1 then some .tokenChanged
  else if o.datum.writer ≠ e.datum.writer then some .writerChanged
  else if o.paid ≠ e.deposit then some .depositChanged
  else if o.atBoard = false then some .notAtBoard
  else writerRefusal ev e.datum.writer

/-- The refusal of a burn of an entry as the transaction observes it, if any (R3): the board
token is burned, the entry's writer key signed the transaction, the treasury donation is half the
deposit, the writer's half is the other half and it is paid to the writer key. -/
def burnRefusal (ev : Evidence) (e : Entry) (bu : Burn) : Option Refusal :=
  if bu.tokenBurned = false then some .tokenKept
  else if ev.txSigned e.datum.writer = false then some .writerDidNotSign
  else if bu.donation ≠ e.deposit / 2 then some .donationNotHalf
  else if bu.toWriter ≠ e.deposit / 2 then some .writerNotPaidHalf
  else if bu.destination ≠ e.datum.writer then some .writerHalfElsewhere
  else none

/-- The functional step of the board: the next board or the named refusal. A step that names
entries changes those and no others (R4). -/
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

/-- The identities of the entries a step names: the new identities of a mint, the entry an update
or a burn is about (R4). -/
def touched (b : Board) : Action → List EntryId
  | .mint outs => (Board.fresh b.next outs).map (·.ref)
  | .update r _ => [r]
  | .burn r _ => [r]

/-- The refusal of a step, if it is refused. -/
def refusalOf {α : Type} : Except Refusal α → Option Refusal
  | .error why => some why
  | .ok _ => none

/-- Reachable boards: the empty board, and any board a step accepts from a reachable board, with
any evidence. The function is the machine. -/
inductive Reach (p : Params) : Board → Prop where
  | start : Reach p Board.empty
  | step (b b' : Board) (ev : Evidence) (a : Action) :
      Reach p b → stepFn p ev b a = .ok b' → Reach p b'

end CardanoKeri.OobiBoard
