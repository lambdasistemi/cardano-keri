import Lean.Data.Json

/-! The witness board: one entry per witness public key, holding the witness's
latest signed location record (requirements R1 to R7 of
`specs/720-witness-board/spec.md`, issue 720).

An entry is created by `enter` and replaced by `update`. A record is accepted only
when its signature verifies against the entry's key, when it names that key's own
identifier, and when its date is well formed. An update must also carry a strictly
later instant than the current record. The date is parsed, its offset applied and
the instants compared; text order is never used.

What the model does not state: Singular booking, the fold and the deposit; Ed25519
(the signature is an oracle predicate over the key and the record); CESR bytes (the
key is the text of the public key and the identifier is its non-transferable prefix);
removal of an entry (open question 3); one record per witness and scheme (open
question 1: the entry key is the single type `WitnessKey`, so the change stays local);
other `dt` forms than the one accepted by `parseDt` (open question 2). -/
open Lean

namespace CardanoKeri.WitnessBoard

/-- The witness public key as the lowercase hexadecimal text of its 32 bytes. One named
type, so a board keyed by witness and scheme changes this definition and its users
only. -/
abbrev WitnessKey := String

/-- The value of a lowercase hexadecimal digit. -/
def hexVal (c : Char) : Option Nat :=
  if '0' ≤ c ∧ c ≤ '9' then some (c.toNat - 48)
  else if 'a' ≤ c ∧ c ≤ 'f' then some (c.toNat - 87) else none

/-- The bytes of a hexadecimal text of even length. -/
def hexBytes : List Char → Option (List Nat)
  | [] => some []
  | [_] => none
  | a :: b :: rest => do
      let x ← hexVal a
      let y ← hexVal b
      let r ← hexBytes rest
      pure ((x * 16 + y) :: r)

/-- The 32 bytes of a key text, when it is exactly 64 lowercase hexadecimal digits. -/
def keyBytes (k : WitnessKey) : Option (List Nat) :=
  if k.length = 64 then hexBytes k.toList else none

/-- The lowercase hexadecimal text of bytes. -/
def hexOf (bs : List Nat) : String :=
  String.ofList (bs.flatMap fun b => ["0123456789abcdef".toList.getD (b / 16) '0',
    "0123456789abcdef".toList.getD (b % 16) '0'])

/-- The base64url alphabet. -/
def b64Alphabet : List Char := "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789-_".toList

/-- Four six-bit values for each group of three bytes. -/
def encodeGroups : List Nat → List Nat
  | x :: y :: z :: rest => [x / 4, (x % 4) * 16 + y / 16, (y % 16) * 4 + z / 64, z % 64] ++ encodeGroups rest
  | _ => []

/-- Three bytes for each group of four six-bit values. -/
def decodeGroups : List Nat → List Nat
  | a :: b :: c :: d :: rest => [a * 4 + b / 16, (b % 16) * 16 + c / 4, (c % 4) * 64 + d] ++ decodeGroups rest
  | _ => []

/-- The non-transferable KERI prefix of a witness key, as CESR fixed-size encoding makes
it: the 32 key bytes are pre-padded with one zero byte, written in base64url, and the
padding character is replaced by the derivation code `B`. A text that is not 64 lowercase
hexadecimal digits has no identifier. R1 requires the record's `eid` to be this
identifier. -/
def witnessId (k : WitnessKey) : Option String :=
  (keyBytes k).map fun bs =>
    String.ofList ('B' :: (encodeGroups (0 :: bs)).tail.map fun i => b64Alphabet.getD i 'A')

/-- The key of a witness identifier: the inverse of `witnessId`. An identifier that is not
`B` and 43 base64url characters, or whose padding byte is not zero, has no key. -/
def keyOfId (id : String) : Option WitnessKey :=
  match id.toList with
  | 'B' :: rest =>
      if rest.length = 43 then
        match rest.mapM fun c => b64Alphabet.findIdx? (· == c) with
        | some idx =>
            match decodeGroups (0 :: idx) with
            | 0 :: bs => some (hexOf bs)
            | _ => none
        | none => none
      else none
  | _ => none

/-- A signed location record (KERI `rpy` on `/loc/scheme`): the witness `eid`, the
`scheme`, the `url` (empty withdraws an address), the signed `dt`, and the signature. -/
structure Record where
  eid : String
  scheme : String
  url : String
  dt : String
  signature : String
  deriving DecidableEq, Repr, ToJson, FromJson

/-- What the validator verifies over bytes, taken as given: whether a signature
verifies against a key over a record. The model does not restate Ed25519. -/
structure Evidence where
  verifies : WitnessKey → Record → Bool

/-- The evidence of a finite table of verified pairs. -/
def Evidence.ofTable (table : List (WitnessKey × Record)) : Evidence :=
  ⟨fun k r => decide ((k, r) ∈ table)⟩

/-- A parsed `dt`: the calendar fields, the six fraction digits as microseconds, and
the offset as a sign and hours and minutes. -/
structure Dt where
  year : Nat
  month : Nat
  day : Nat
  hour : Nat
  minute : Nat
  second : Nat
  micro : Nat
  negative : Bool
  offsetHour : Nat
  offsetMinute : Nat
  deriving DecidableEq, Repr

/-- Proleptic Gregorian leap year. -/
def isLeap (y : Nat) : Bool := y % 4 == 0 && (y % 100 != 0 || y % 400 == 0)

/-- Days in a month of a leap or a common year. -/
def daysInMonthIn (leap : Bool) (m : Nat) : Nat :=
  match m with
  | 2 => if leap then 29 else 28
  | 4 => 30
  | 6 => 30
  | 9 => 30
  | 11 => 30
  | _ => 31

/-- Days in a month of the proleptic Gregorian calendar. -/
def daysInMonth (y m : Nat) : Nat := daysInMonthIn (isLeap y) m

/-- Days from `0000-01-01` to the first day of year `y`. -/
def daysBeforeYear (y : Nat) : Nat := 365 * y + (y + 3) / 4 - (y + 99) / 100 + (y + 399) / 400

/-- Days from the first day of year `y` to the first day of month `m`, for a leap or
common year. -/
def monthStartIn (leap : Bool) (m : Nat) : Nat :=
  match m with
  | 0 => 0
  | 1 => 0
  | 2 => 31
  | 3 => if leap then 60 else 59
  | 4 => if leap then 91 else 90
  | 5 => if leap then 121 else 120
  | 6 => if leap then 152 else 151
  | 7 => if leap then 182 else 181
  | 8 => if leap then 213 else 212
  | 9 => if leap then 244 else 243
  | 10 => if leap then 274 else 273
  | 11 => if leap then 305 else 304
  | _ => if leap then 335 else 334

/-- Days from `0000-01-01` to the given calendar day. -/
def daysFromEpoch (y m d : Nat) : Nat := daysBeforeYear y + monthStartIn (isLeap y) m + (d - 1)

/-- Length of year `y` in days. -/
def yearLength (y : Nat) : Nat := if isLeap y then 366 else 365

/-- The offset in microseconds, signed. -/
def Dt.offsetMicros (d : Dt) : Int :=
  (if d.negative then -1 else 1) * (((d.offsetHour * 60 + d.offsetMinute : Nat) : Int) * 60000000)

/-- The instant a parsed date denotes: microseconds since `0000-01-01T00:00:00Z` on the
proleptic Gregorian calendar, the offset applied. -/
def Dt.instant (d : Dt) : Int :=
  ((daysFromEpoch d.year d.month d.day * 86400000000
    + ((d.hour * 60 + d.minute) * 60 + d.second) * 1000000 + d.micro : Nat) : Int) - d.offsetMicros

/-- The value of a decimal digit character. -/
def digit (c : Char) : Option Nat :=
  if '0' ≤ c ∧ c ≤ '9' then some (c.toNat - 48) else none

/-- The value of a list of decimal digit characters, most significant first. -/
def digitsVal : List Char → Option Nat
  | [] => some 0
  | c :: cs => do
      let v ← digit c
      let rest ← digitsVal cs
      pure (v * 10 ^ cs.length + rest)

/-- The accepted `dt` form, exactly: `YYYY-MM-DDTHH:MM:SS.ffffff` and then `+HH:MM` or
`-HH:MM`. Six fraction digits, upper-case `T`, a numeric offset; month 1 to 12, a day
of that month, hour 0 to 23, minute 0 to 59, second 0 to 59, offset hour 0 to 23 and
offset minute 0 to 59. Any other text has no parse (open question 2). -/
def parseChars : List Char → Option Dt
  | [y1, y2, y3, y4, '-', m1, m2, '-', d1, d2, 'T', h1, h2, ':', i1, i2, ':', s1, s2, '.',
      f1, f2, f3, f4, f5, f6, sg, o1, o2, ':', p1, p2] => do
      let y ← digitsVal [y1, y2, y3, y4]
      let mo ← digitsVal [m1, m2]
      let d ← digitsVal [d1, d2]
      let h ← digitsVal [h1, h2]
      let mi ← digitsVal [i1, i2]
      let s ← digitsVal [s1, s2]
      let f ← digitsVal [f1, f2, f3, f4, f5, f6]
      let oh ← digitsVal [o1, o2]
      let om ← digitsVal [p1, p2]
      let neg ← (if sg = '+' then some false else if sg = '-' then some true else none)
      if 1 ≤ mo ∧ mo ≤ 12 ∧ 1 ≤ d ∧ d ≤ daysInMonth y mo ∧ h ≤ 23 ∧ mi ≤ 59 ∧ s ≤ 59
          ∧ oh ≤ 23 ∧ om ≤ 59 then
        some ⟨y, mo, d, h, mi, s, f, neg, oh, om⟩
      else none
  | _ => none

/-- The parse of a `dt` text. -/
def parseDt (text : String) : Option Dt := parseChars text.toList

/-- The instant a `dt` text denotes, when it is well formed. -/
def instantOf (text : String) : Option Int := (parseDt text).map Dt.instant

/-- The board: the entries by key. -/
abbrev Board := List (WitnessKey × Record)

/-- The entry of a key. -/
def Board.get (b : Board) (k : WitnessKey) : Option Record :=
  (b.find? (fun e => e.1 == k)).map (·.2)

/-- The board with the entry of a key replaced by a record. -/
def Board.replace (b : Board) (k : WitnessKey) (r : Record) : Board :=
  b.map fun e => if e.1 == k then (k, r) else e

/-- The board's moves: a witness enters, or a witness's entry is updated. -/
inductive Action where
  | enter (k : WitnessKey) (r : Record)
  | update (k : WitnessKey) (r : Record)
  deriving DecidableEq, Repr

/-- The named refusals (R7). -/
inductive Refusal where
  | alreadyOnBoard
  | notOnBoard
  | badSignature
  | otherWitness
  | malformedDate
  | notNewer
  deriving DecidableEq, Repr

/-- The text of a refusal name. -/
def Refusal.name : Refusal → String
  | .alreadyOnBoard => "already on board"
  | .notOnBoard => "not on board"
  | .badSignature => "signature does not verify"
  | .otherWitness => "names another witness"
  | .malformedDate => "malformed date"
  | .notNewer => "not newer"

/-- Whether a record satisfies R1 for a key: signature, identifier, date. -/
def recordRefusal (ev : Evidence) (k : WitnessKey) (r : Record) : Option Refusal :=
  if ev.verifies k r = false then some .badSignature
  else if witnessId k ≠ some r.eid then some .otherWitness
  else if (parseDt r.dt).isNone then some .malformedDate
  else none

/-- Whether a record's instant is strictly later than the current record's. The
current record of a reachable board always has a parse; an entry with none is never
replaced. -/
def newerThan (cur next : Record) : Bool :=
  match instantOf cur.dt, instantOf next.dt with
  | some c, some n => decide (c < n)
  | _, _ => false

/-- The functional step. Enter: R1 and R2. Update: R3, R4 and R5. Every refusal is a
named case (R7). A step on one key replaces or adds that key's entry only (R6). -/
def stepFn (ev : Evidence) (b : Board) : Action → Except Refusal Board
  | .enter k r =>
      if (b.get k).isSome then .error .alreadyOnBoard
      else match recordRefusal ev k r with
        | some why => .error why
        | none => .ok ((k, r) :: b)
  | .update k r =>
      match b.get k with
      | none => .error .notOnBoard
      | some cur =>
          match recordRefusal ev k r with
          | some why => .error why
          | none =>
              if newerThan cur r then
                .ok (b.replace k r)
              else .error .notNewer

/-- The refusal of a step, if it is refused. -/
def refusalOf : Except Refusal Board → Option Refusal
  | .error why => some why
  | .ok _ => none

/-- Reachable boards: the empty board, and any board a step accepts from a reachable
board. The function is the machine. -/
inductive Reach (ev : Evidence) : Board → Prop where
  | empty : Reach ev []
  | step (b b' : Board) (a : Action) : Reach ev b → stepFn ev b a = .ok b' → Reach ev b'

/-- A run of actions from a board: every step accepted. -/
inductive Run (ev : Evidence) : Board → List Action → Board → Prop where
  | nil (b : Board) : Run ev b [] b
  | cons (b b' b'' : Board) (a : Action) (as : List Action) :
      stepFn ev b a = .ok b' → Run ev b' as b'' → Run ev b (a :: as) b''

end CardanoKeri.WitnessBoard
