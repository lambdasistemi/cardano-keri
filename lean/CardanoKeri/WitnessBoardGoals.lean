import CardanoKeri.WitnessBoard

/-! Guarantees of the witness board (`CardanoKeri.WitnessBoard`), one theorem per
invariant row of `specs/720-witness-board/spec.md`, then the inversions. Each
comment is a story: Given, When, Then. Requirement ids R1 to R7 are those of the
specification. The ledger of single-guard mutants is `lean/WITNESS-BOARD-MUTANTS.md`. -/
namespace CardanoKeri.WitnessBoard

/-! ### The date: grammar and instant -/

/-- Given the calendar epoch, when the text of the Unix epoch is parsed, then its
instant is the 719528 days between `0000-01-01` and `1970-01-01` in microseconds. -/
theorem unix_epoch_is_719528_days :
    instantOf "1970-01-01T00:00:00.000000+00:00" = some (719528 * 86400000000) := by
  sorry

/-- Given two texts of one instant at different offsets, when both are parsed, then
their instants are equal (R5). -/
theorem one_instant_at_two_offsets :
    instantOf "2026-12-11T10:00:00.000000+00:00"
      = instantOf "2026-12-11T11:00:00.000000+01:00" ∧
    (instantOf "2026-12-11T10:00:00.000000+00:00").isSome = true := by
  sorry

/-- Given a text that sorts before another, when its offset puts it later, then text
order and instant order disagree: `09:30` at `-04:00` is `13:30` UTC, later than `10:00`
UTC, while its text sorts earlier (R5). -/
theorem text_order_and_instant_order_disagree :
    ∃ a b : String, a < b ∧ ∃ ia ib, instantOf a = some ia ∧ instantOf b = some ib ∧ ib < ia := by
  sorry

/-- Given two well-formed texts at the `+00:00` offset, when they are compared as texts
and as instants, then the two orders agree (the specification row "text order agrees
only at UTC"). -/
theorem text_order_is_instant_order_at_utc (a b : String) (da db : Dt)
    (ha : parseDt a = some da) (hb : parseDt b = some db)
    (ua : da.negative = false ∧ da.offsetHour = 0 ∧ da.offsetMinute = 0)
    (ub : db.negative = false ∧ db.offsetHour = 0 ∧ db.offsetMinute = 0) :
    a < b ↔ da.instant < db.instant := by
  sorry

/-- Given a parsed date, when it was accepted, then every range check held. -/
theorem parsed_date_is_in_range (text : String) (d : Dt) (h : parseDt text = some d) :
    1 ≤ d.month ∧ d.month ≤ 12 ∧ 1 ≤ d.day ∧ d.day ≤ daysInMonth d.year d.month
      ∧ d.hour ≤ 23 ∧ d.minute ≤ 59 ∧ d.second ≤ 59 ∧ d.micro < 1000000
      ∧ d.offsetHour ≤ 23 ∧ d.offsetMinute ≤ 59 := by
  sorry

/-- Given dates that break one range each (month 00 and 13, day 00 and 32, 30 February,
29 February of a common year, hour 24, minute 60, second 60, offset hour 24, offset
minute 60), when each is parsed, then none parses; 29 February of a leap year and the
end of the day do. -/
theorem every_range_check_refuses :
    parseDt "2026-00-11T10:00:00.000000+00:00" = none ∧
    parseDt "2026-13-11T10:00:00.000000+00:00" = none ∧
    parseDt "2026-12-00T10:00:00.000000+00:00" = none ∧
    parseDt "2026-12-32T10:00:00.000000+00:00" = none ∧
    parseDt "2026-02-30T10:00:00.000000+00:00" = none ∧
    parseDt "2026-02-29T10:00:00.000000+00:00" = none ∧
    parseDt "1900-02-29T10:00:00.000000+00:00" = none ∧
    parseDt "2026-12-11T24:00:00.000000+00:00" = none ∧
    parseDt "2026-12-11T10:60:00.000000+00:00" = none ∧
    parseDt "2026-12-11T10:00:60.000000+00:00" = none ∧
    parseDt "2026-12-11T10:00:00.000000+24:00" = none ∧
    parseDt "2026-12-11T10:00:00.000000+00:60" = none ∧
    (parseDt "2028-02-29T10:00:00.000000+00:00").isSome = true ∧
    (parseDt "2000-02-29T10:00:00.000000+00:00").isSome = true ∧
    (parseDt "2026-12-31T23:59:59.999999-23:59").isSome = true := by
  sorry

/-- Given texts outside the accepted form (`Z`, a lower-case `t`, five or seven fraction
digits, no fraction, a space for the `T`, no offset, a non-digit, a missing separator,
trailing text), when each is parsed, then none parses. -/
theorem every_other_form_is_malformed :
    parseDt "2026-12-11T10:00:00.000000Z" = none ∧
    parseDt "2026-12-11t10:00:00.000000+00:00" = none ∧
    parseDt "2026-12-11T10:00:00.00000+00:00" = none ∧
    parseDt "2026-12-11T10:00:00.0000000+00:00" = none ∧
    parseDt "2026-12-11T10:00:00+00:00" = none ∧
    parseDt "2026-12-11 10:00:00.000000+00:00" = none ∧
    parseDt "2026-12-11T10:00:00.000000" = none ∧
    parseDt "2026-12-11T10:0x:00.000000+00:00" = none ∧
    parseDt "2026-12-11T10:00:00.000000+0000" = none ∧
    parseDt "2026-12-11T10:00:00.000000*00:00" = none ∧
    parseDt "2026/12/11T10:00:00.000000+00:00" = none ∧
    parseDt "2026-12-11T10:00:00.000000+00:00 " = none ∧
    parseDt "" = none := by
  sorry

/-! ### Entries -/

/-- Given a reachable board, when an entry is read, then its record verifies against
its key (invariant "entry verified by its key"; R1, R3). -/
theorem reachable_entry_verified_by_its_key (ev : Evidence) (b : Board)
    (reach : Reach ev b) (k : WitnessKey) (r : Record) (h : b.get k = some r) :
    ev.verifies k r = true := by
  sorry

/-- Given a reachable board, when an entry is read, then its record names its key's own
identifier (invariant "entry describes its witness"; R1, R3). -/
theorem reachable_entry_describes_its_witness (ev : Evidence) (b : Board)
    (reach : Reach ev b) (k : WitnessKey) (r : Record) (h : b.get k = some r) :
    r.eid = witnessId k := by
  sorry

/-- Given a reachable board, when an entry is read, then its date is well formed
(R1, R3; the instant of every entry exists). -/
theorem reachable_entry_date_is_well_formed (ev : Evidence) (b : Board)
    (reach : Reach ev b) (k : WitnessKey) (r : Record) (h : b.get k = some r) :
    (parseDt r.dt).isSome = true := by
  sorry

/-- Given a reachable board, when its keys are listed, then no key appears twice: one
entry per witness key. -/
theorem reachable_board_has_one_entry_per_key (ev : Evidence) (b : Board)
    (reach : Reach ev b) : (b.map Prod.fst).Nodup := by
  sorry

/-! ### Entering (R1, R2) -/

/-- Given a board, a key and a record, when the witness enters, then the step is
accepted exactly when the key is not on the board and the record satisfies R1, and the
record becomes the key's entry (R1, R2). -/
theorem enter_accepted_exactly_when_key_absent_and_record_valid (ev : Evidence) (b b' : Board)
    (k : WitnessKey) (r : Record) :
    stepFn ev b (.enter k r) = .ok b' ↔
      b.get k = none ∧ recordRefusal ev k r = none ∧ b' = (k, r) :: b := by
  sorry

/-- Given a key already on the board, when the witness enters again with any record,
then the step is refused `already on board` (R2). -/
theorem enter_on_board_refused (ev : Evidence) (b : Board) (k : WitnessKey) (r cur : Record)
    (h : b.get k = some cur) :
    stepFn ev b (.enter k r) = .error .alreadyOnBoard := by
  sorry

/-- Given a record, when it satisfies R1 for a key, then it has a verifying signature, the
key's own identifier and a well-formed date, and the converse holds (R1). -/
theorem record_is_valid_exactly_when_signed_named_and_dated (ev : Evidence) (k : WitnessKey)
    (r : Record) :
    recordRefusal ev k r = none ↔
      ev.verifies k r = true ∧ r.eid = witnessId k ∧ (parseDt r.dt).isSome = true := by
  sorry

/-- Given a key not on the board and a record signed by another key, when the witness
enters, then the step is refused `signature does not verify` (R1). -/
theorem enter_with_unverified_signature_refused (ev : Evidence) (b : Board) (k : WitnessKey)
    (r : Record) (absent : b.get k = none) (unsigned : ev.verifies k r = false) :
    stepFn ev b (.enter k r) = .error .badSignature := by
  sorry

/-- Given a verified record that names another witness, when the witness enters, then the
step is refused `names another witness` (R1). -/
theorem enter_naming_another_witness_refused (ev : Evidence) (b : Board) (k : WitnessKey)
    (r : Record) (absent : b.get k = none) (signed : ev.verifies k r = true)
    (other : r.eid ≠ witnessId k) :
    stepFn ev b (.enter k r) = .error .otherWitness := by
  sorry

/-- Given a verified record naming its witness whose date has no parse, when the witness
enters, then the step is refused `malformed date` (the specification row "malformed date
refused"; R1). -/
theorem enter_with_malformed_date_refused (ev : Evidence) (b : Board) (k : WitnessKey)
    (r : Record) (absent : b.get k = none) (signed : ev.verifies k r = true)
    (named : r.eid = witnessId k) (malformed : parseDt r.dt = none) :
    stepFn ev b (.enter k r) = .error .malformedDate := by
  sorry

/-! ### Updating (R3, R4, R5) -/

/-- Given a key not on the board, when its witness updates with any record, then the step
is refused `not on board` (R4). -/
theorem update_off_board_refused (ev : Evidence) (b : Board) (k : WitnessKey) (r : Record)
    (h : b.get k = none) : stepFn ev b (.update k r) = .error .notOnBoard := by
  sorry

/-- Given an entry and a record satisfying R1 whose instant is strictly later, when the
witness updates, then the step is accepted and the record replaces the entry (the
specification row "newer instant replaces"; R3). -/
theorem newer_instant_replaces (ev : Evidence) (b : Board) (k : WitnessKey) (cur r : Record)
    (c n : Int) (present : b.get k = some cur) (valid : recordRefusal ev k r = none)
    (hc : instantOf cur.dt = some c) (hn : instantOf r.dt = some n) (later : c < n) :
    stepFn ev b (.update k r) = .ok (b.replace k r) := by
  sorry

/-- Given an entry and a record satisfying R1 whose instant is earlier or the same, when
the witness updates, then the step is refused `not newer` (the specification row "older or
same instant refused"; R3). -/
theorem older_or_same_instant_refused (ev : Evidence) (b : Board) (k : WitnessKey)
    (cur r : Record) (c n : Int) (present : b.get k = some cur)
    (valid : recordRefusal ev k r = none)
    (hc : instantOf cur.dt = some c) (hn : instantOf r.dt = some n) (notLater : n ≤ c) :
    stepFn ev b (.update k r) = .error .notNewer := by
  sorry

/-- Given an accepted update, when its entry is inspected, then the record satisfies R1
and its instant is strictly later than the replaced record's (R3). -/
theorem accepted_update_is_valid_and_later (ev : Evidence) (b b' : Board) (k : WitnessKey)
    (r : Record) (h : stepFn ev b (.update k r) = .ok b') :
    ∃ cur c n, b.get k = some cur ∧ recordRefusal ev k r = none ∧ instantOf cur.dt = some c
      ∧ instantOf r.dt = some n ∧ c < n ∧ b' = b.replace k r := by
  sorry

/-- Given an entry, when the witness updates with a record that fails R1 on signature,
identifier or date, then the step is refused with that name (R3, R7). -/
theorem update_with_invalid_record_refused (ev : Evidence) (b : Board) (k : WitnessKey)
    (cur r : Record) (present : b.get k = some cur) (why : Refusal)
    (h : recordRefusal ev k r = some why) : stepFn ev b (.update k r) = .error why := by
  sorry

/-- Given two records that differ only in the text of `dt`, when both texts denote one
instant and the signatures verify alike, then entering and updating with either gives the
same verdict and the same refusal name: the outcome depends on the instant only (the
specification row "dates compared as instants"; R5). -/
theorem outcome_depends_on_the_instant_only (ev : Evidence) (b : Board) (k : WitnessKey)
    (r₁ r₂ : Record) (same : r₁.eid = r₂.eid ∧ r₁.scheme = r₂.scheme ∧ r₁.url = r₂.url
      ∧ r₁.signature = r₂.signature)
    (signed : ev.verifies k r₁ = ev.verifies k r₂)
    (instant : (instantOf r₁.dt).isSome = true ∧ instantOf r₁.dt = instantOf r₂.dt) :
    refusalOf (stepFn ev b (.enter k r₁)) = refusalOf (stepFn ev b (.enter k r₂)) ∧
    refusalOf (stepFn ev b (.update k r₁)) = refusalOf (stepFn ev b (.update k r₂)) := by
  sorry

/-! ### Over a run (R3, R6) -/

/-- Given a reachable board and a run of accepted steps, when a key has an entry before,
then it has one after, and the entry is the same record or has a strictly later instant:
an instant never goes down, and strictly increases on every change (the specification row
"instant never decreases"). -/
theorem instant_never_decreases_along_a_run (ev : Evidence) (b b' : Board) (as : List Action)
    (reach : Reach ev b) (run : Run ev b as b') (k : WitnessKey) (r : Record)
    (h : b.get k = some r) :
    ∃ r', b'.get k = some r' ∧
      (r' = r ∨ ∃ c n, instantOf r.dt = some c ∧ instantOf r'.dt = some n ∧ c < n) := by
  sorry

/-- Given an accepted step on one key, when another key's entry is read, then it is
unchanged (the specification row "other entries untouched"; R6). -/
theorem other_entries_untouched (ev : Evidence) (b b' : Board) (a : Action) (k' : WitnessKey)
    (h : stepFn ev b a = .ok b')
    (other : (match a with | .enter k _ => k ≠ k' | .update k _ => k ≠ k')) :
    b'.get k' = b.get k' := by
  sorry

/-! ### Inversions -/

/-- Every accepted step is a guarded case: an enter of an absent key with a valid record,
or an update of a present key with a valid, strictly later record. -/
theorem every_accepted_step_is_a_guarded_case (ev : Evidence) (b b' : Board) (a : Action)
    (h : stepFn ev b a = .ok b') :
    (∃ k r, a = .enter k r ∧ b.get k = none ∧ recordRefusal ev k r = none
        ∧ b' = (k, r) :: b) ∨
    (∃ k r cur c n, a = .update k r ∧ b.get k = some cur ∧ recordRefusal ev k r = none
        ∧ instantOf cur.dt = some c ∧ instantOf r.dt = some n ∧ c < n ∧ b' = b.replace k r) := by
  sorry

/-- Every refusal is reached: for each of the six names there is a board, an evidence and
a step refused with exactly that name. -/
theorem every_refusal_name_is_reachable :
    ∀ why : Refusal, ∃ (ev : Evidence) (b : Board) (a : Action),
      Reach ev b ∧ refusalOf (stepFn ev b a) = some why := by
  sorry

/-- Refusal names are distinct, so a refusal is told apart by its name (R7). -/
theorem refusal_names_are_distinct (x y : Refusal) (h : x.name = y.name) : x = y := by
  sorry

/-- A record that satisfies R1 for a key is refused by no guard, and a refused record is
refused by the first failing guard in the order signature, identifier, date. -/
theorem record_refusal_follows_guard_order (ev : Evidence) (k : WitnessKey) (r : Record) :
    (ev.verifies k r = false → recordRefusal ev k r = some .badSignature) ∧
    (ev.verifies k r = true → r.eid ≠ witnessId k → recordRefusal ev k r = some .otherWitness) ∧
    (ev.verifies k r = true → r.eid = witnessId k → parseDt r.dt = none →
      recordRefusal ev k r = some .malformedDate) := by
  sorry

end CardanoKeri.WitnessBoard

#print axioms CardanoKeri.WitnessBoard.unix_epoch_is_719528_days
#print axioms CardanoKeri.WitnessBoard.text_order_is_instant_order_at_utc
#print axioms CardanoKeri.WitnessBoard.instant_never_decreases_along_a_run
#print axioms CardanoKeri.WitnessBoard.every_refusal_name_is_reachable
