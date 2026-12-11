/-! The date of an OOBI board entry (requirement R5 of `specs/722-oobi-board/spec.md`,
issue 722): the one accepted text form, the instant it denotes and nothing else.

The accepted form is exactly `YYYY-MM-DDTHH:MM:SS.ffffff` followed by `+HH:MM` or `-HH:MM`:
six fraction digits, an upper-case `T`, a numeric offset. Any other text has no parse. The
instant is the number of microseconds since `0000-01-01T00:00:00Z` on the proleptic
Gregorian calendar with the offset applied, so two texts of one instant are equal as
instants and text order is never used.

What this file does not model: other forms of the KERI `dt`, such as the `Z` suffix. -/
namespace CardanoKeri.OobiBoard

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

end CardanoKeri.OobiBoard
