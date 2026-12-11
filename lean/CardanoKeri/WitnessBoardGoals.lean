import CardanoKeri.WitnessBoardCalendar
import CardanoKeri.WitnessBoardIdentifier
import CardanoKeri.WitnessBoardSupport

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
  decide

/-- Given two texts of one instant at different offsets, one positive and one negative,
when both are parsed, then their instants are equal (R5). -/
theorem one_instant_at_two_offsets :
    instantOf "2026-12-11T10:00:00.000000+00:00"
      = instantOf "2026-12-11T11:00:00.000000+01:00" ∧
    instantOf "2026-12-11T10:00:00.000000+00:00"
      = instantOf "2026-12-11T09:00:00.000000-01:00" ∧
    (instantOf "2026-12-11T10:00:00.000000+00:00").isSome = true := by
  exact ⟨by decide, by decide, by decide⟩

/-- Given a text that sorts before another, when its offset puts it later, then text
order and instant order disagree: `09:30` at `-04:00` is `13:30` UTC, later than `10:00`
UTC, while its text sorts earlier (R5). -/
theorem text_order_and_instant_order_disagree :
    ∃ a b : String, a < b ∧ ∃ ia ib, instantOf a = some ia ∧ instantOf b = some ib ∧ ib < ia := by
  exact ⟨"2026-12-11T09:30:00.000000-04:00", "2026-12-11T10:00:00.000000+00:00", by decide,
    63964215000000000, 63964202400000000, by decide, by decide, by decide⟩

/-- Given two well-formed texts at the `+00:00` offset, when they are compared as texts
and as instants, then the two orders agree (the specification row "text order agrees
only at UTC"). -/
theorem text_order_is_instant_order_at_utc (a b : String) (da db : Dt)
    (ha : parseDt a = some da) (hb : parseDt b = some db)
    (ua : da.negative = false ∧ da.offsetHour = 0 ∧ da.offsetMinute = 0)
    (ub : db.negative = false ∧ db.offsetHour = 0 ∧ db.offsetMinute = 0) :
    a < b ↔ da.instant < db.instant := by
  have ra := parse_in_range a da ha
  have rb := parse_in_range b db hb
  rw [text_lt_iff_lex a b da db ha hb ua ub, instant_lt_iff_lex da db ra.1 rb.1 ua ub]

/-- Given a parsed date, when it was accepted, then every range check held. -/
theorem parsed_date_is_in_range (text : String) (d : Dt) (h : parseDt text = some d) :
    1 ≤ d.month ∧ d.month ≤ 12 ∧ 1 ≤ d.day ∧ d.day ≤ daysInMonth d.year d.month
      ∧ d.hour ≤ 23 ∧ d.minute ≤ 59 ∧ d.second ≤ 59 ∧ d.micro < 1000000
      ∧ d.offsetHour ≤ 23 ∧ d.offsetMinute ≤ 59 := by
  have r := parse_in_range text d h
  exact ⟨r.1.month.1, r.1.month.2, r.1.day.1, r.1.day.2, r.1.time.1, r.1.time.2.1, r.1.time.2.2.1,
    r.1.time.2.2.2, r.2.1, r.2.2⟩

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
  decide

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
  decide

/-! ### The witness identifier -/

/-- The witnesses observed on the network: the key (the 32 public key bytes in lowercase
hexadecimal) and the identifier each one is known by. Five GLEIF Root witnesses, six
Cardano Foundation sandbox witnesses and six preprod witnesses. -/
def observedWitnesses : List (String × String) := [
  ("392adf92d453adf19c599f8658d8611634ca690283b828c9e0b1377d2db2f992",
   "BDkq35LUU63xnFmfhljYYRY0ymkCg7goyeCxN30tsvmS"),
  ("b9af2d2b759834a1592ebb68934fe20055061b4e737604bbc4b2b6a552b327f0",
   "BLmvLSt1mDShWS67aJNP4gBVBhtOc3YEu8SytqVSsyfw"),
  ("7c73f020d2fe637102103141ed6ac5d108cd2eb6e47a18804320aa3647fe0d97",
   "BHxz8CDS_mNxAhAxQe1qxdEIzS625HoYgEMgqjZH_g2X"),
  ("6609c0f0338f2260b22a4eec663d66c0537a8509addce3236c3fe4df8d97a806",
   "BGYJwPAzjyJgsipO7GY9ZsBTeoUJrdzjI2w_5N-Nl6gG"),
  ("597a9375339f398456e32904eb5452247644ed8d66447798aad990d45a65e768",
   "BFl6k3UznzmEVuMpBOtUUiR2RO2NZkR3mKrZkNRaZedo"),
  ("0c4af6e0777972a23f1290d5015b53ec323ad878bc7d4537ee4cb08cee0bec8a",
   "BAxK9uB3eXKiPxKQ1QFbU-wyOth4vH1FN-5MsIzuC-yK"),
  ("68d2117d12e1fd4907cdf1705d3da11ee3f6b0a731faab7c4c1cb623f03cd5db",
   "BGjSEX0S4f1JB83xcF09oR7j9rCnMfqrfEwctiPwPNXb"),
  ("692b972f25206f67b65647682aab3853daff1129250b1ea74d5659cf627465e1",
   "BGkrly8lIG9ntlZHaCqrOFPa_xEpJQsep01WWc9idGXh"),
  ("fe0104c47e955a2f6481b40c831643b156fcabb3f5d4b5a732ea6ded8183f0a2",
   "BP4BBMR-lVovZIG0DIMWQ7FW_Kuz9dS1pzLqbe2Bg_Ci"),
  ("b3ac7e09ab3d530946a1e844d3e818eca0a72afd35a52bab2680717bff8ee9ba",
   "BLOsfgmrPVMJRqHoRNPoGOygpyr9NaUrqyaAcXv_jum6"),
  ("09bb991d2b15391f648c104e7aff07fab99d4d581a374eb6b156739ba729a014",
   "BAm7mR0rFTkfZIwQTnr_B_q5nU1YGjdOtrFWc5unKaAU"),
  ("18a5738f8bded1549df33fc09af84b83896a702ffd5985fdd24d37abe47f61da",
   "BBilc4-L3tFUnfM_wJr4S4OJanAv_VmF_dJNN6vkf2Ha"),
  ("bb244532275e733159a1aa7294b2320a349d86da956f7d7066444abcf7cdaa4c",
   "BLskRTInXnMxWaGqcpSyMgo0nYbalW99cGZESrz3zapM"),
  ("828abaf070a660d50380ecf84a4be5bb7d3aa3f358f8dad8b8a015864dd987d7",
   "BIKKuvBwpmDVA4Ds-EpL5bt9OqPzWPja2LigFYZN2YfX"),
  ("cdf924df177894847e9c68a639f98ebeed007084e7be3d7f43a86e130b0a8ac4",
   "BM35JN8XeJSEfpxopjn5jr7tAHCE5749f0OobhMLCorE"),
  ("88f5e6ee55d756e46ed031300ee070d25971ac7eed381a04c2ec427307a581cf",
   "BIj15u5V11bkbtAxMA7gcNJZcax-7TgaBMLsQnMHpYHP"),
  ("5dab6535bbf73e085e87184509e38ec3aebc5510bfea6d09ff1896d77b3dfb0c",
   "BF2rZTW79z4IXocYRQnjjsOuvFUQv-ptCf8Yltd7PfsM")]

/-- Given a key text that has an identifier, when the identifier is decoded, then the key
text comes back: the identifier names exactly one key. -/
theorem witness_identifier_round_trips (k id : String) (h : witnessId k = some id) :
    keyOfId id = some k := by
  exact witnessId_round_trip k id h

/-- Given every witness observed on the network, when its key is encoded and its
identifier decoded, then each gives the other: the encoding is the one the protocol
uses. -/
theorem observed_witness_identifiers_round_trip :
    ∀ p ∈ observedWitnesses, witnessId p.1 = some p.2 ∧ keyOfId p.2 = some p.1 := by
  decide +kernel

/-- Given a key text that is not exactly 64 lowercase hexadecimal digits (too short, too
long, upper case, a non-digit), when its identifier is asked for, then there is none, so
no record can name it. -/
theorem key_text_that_is_not_32_hex_bytes_has_no_identifier :
    witnessId "18a5738f" = none ∧
    witnessId "18a5738f8bded1549df33fc09af84b83896a702ffd5985fdd24d37abe47f61da00" = none ∧
    witnessId "18A5738F8BDED1549DF33FC09AF84B83896A702FFD5985FDD24D37ABE47F61DA" = none ∧
    witnessId "18a5738f8bded1549df33fc09af84b83896a702ffd5985fdd24d37abe47f61dg" = none ∧
    witnessId "" = none := by
  decide

/-! ### Entries -/

/-- Given a reachable board, when an entry is read, then its record verifies against
its key (invariant "entry verified by its key"; R1, R3). -/
theorem reachable_entry_verified_by_its_key (ev : Evidence) (b : Board)
    (reach : Reach ev b) (k : WitnessKey) (r : Record) (h : b.get k = some r) :
    ev.verifies k r = true := by
  exact ((reach_good ev b reach).1 k r h).1

/-- Given a reachable board, when an entry is read, then its record names its key's own
identifier (invariant "entry describes its witness"; R1, R3). -/
theorem reachable_entry_describes_its_witness (ev : Evidence) (b : Board)
    (reach : Reach ev b) (k : WitnessKey) (r : Record) (h : b.get k = some r) :
    witnessId k = some r.eid := by
  exact ((reach_good ev b reach).1 k r h).2.1

/-- Given a reachable board, when an entry is read, then its date is well formed
(R1, R3; the instant of every entry exists). -/
theorem reachable_entry_date_is_well_formed (ev : Evidence) (b : Board)
    (reach : Reach ev b) (k : WitnessKey) (r : Record) (h : b.get k = some r) :
    (parseDt r.dt).isSome = true := by
  exact ((reach_good ev b reach).1 k r h).2.2

/-- Given a reachable board, when its keys are listed, then no key appears twice: one
entry per witness key. -/
theorem reachable_board_has_one_entry_per_key (ev : Evidence) (b : Board)
    (reach : Reach ev b) : (b.map Prod.fst).Nodup := by
  exact (reach_good ev b reach).2

/-! ### Entering (R1, R2) -/

/-- Given a board, a key and a record, when the witness enters, then the step is
accepted exactly when the key is not on the board and the record satisfies R1, and the
record becomes the key's entry (R1, R2). -/
theorem enter_accepted_exactly_when_key_absent_and_record_valid (ev : Evidence) (b b' : Board)
    (k : WitnessKey) (r : Record) :
    stepFn ev b (.enter k r) = .ok b' ↔
      b.get k = none ∧ recordRefusal ev k r = none ∧ b' = (k, r) :: b := by
  exact enter_ok_iff ev b b' k r

/-- Given a key already on the board, when the witness enters again with any record,
then the step is refused `already on board` (R2). -/
theorem enter_on_board_refused (ev : Evidence) (b : Board) (k : WitnessKey) (r cur : Record)
    (h : b.get k = some cur) :
    stepFn ev b (.enter k r) = .error .alreadyOnBoard := by
  rw [enter_eq]
  simp [h]

/-- Given a record, when it satisfies R1 for a key, then it has a verifying signature, the
key's own identifier and a well-formed date, and the converse holds (R1). -/
theorem record_is_valid_exactly_when_signed_named_and_dated (ev : Evidence) (k : WitnessKey)
    (r : Record) :
    recordRefusal ev k r = none ↔
      ev.verifies k r = true ∧ witnessId k = some r.eid ∧ (parseDt r.dt).isSome = true := by
  exact recordRefusal_none_iff ev k r

/-- Given a key not on the board and a record signed by another key, when the witness
enters, then the step is refused `signature does not verify` (R1). -/
theorem enter_with_unverified_signature_refused (ev : Evidence) (b : Board) (k : WitnessKey)
    (r : Record) (absent : b.get k = none) (unsigned : ev.verifies k r = false) :
    stepFn ev b (.enter k r) = .error .badSignature := by
  rw [enter_eq]
  simp [absent, recordRefusal, unsigned]

/-- Given a verified record that names another witness, when the witness enters, then the
step is refused `names another witness` (R1). -/
theorem enter_naming_another_witness_refused (ev : Evidence) (b : Board) (k : WitnessKey)
    (r : Record) (absent : b.get k = none) (signed : ev.verifies k r = true)
    (other : witnessId k ≠ some r.eid) :
    stepFn ev b (.enter k r) = .error .otherWitness := by
  rw [enter_eq]
  simp [absent, recordRefusal, signed, other]

/-- Given a verified record naming its witness whose date has no parse, when the witness
enters, then the step is refused `malformed date` (the specification row "malformed date
refused"; R1). -/
theorem enter_with_malformed_date_refused (ev : Evidence) (b : Board) (k : WitnessKey)
    (r : Record) (absent : b.get k = none) (signed : ev.verifies k r = true)
    (named : witnessId k = some r.eid) (malformed : parseDt r.dt = none) :
    stepFn ev b (.enter k r) = .error .malformedDate := by
  rw [enter_eq]
  simp [absent, recordRefusal, signed, named, malformed]

/-! ### Updating (R3, R4, R5) -/

/-- Given a key not on the board, when its witness updates with any record, then the step
is refused `not on board` (R4). -/
theorem update_off_board_refused (ev : Evidence) (b : Board) (k : WitnessKey) (r : Record)
    (h : b.get k = none) : stepFn ev b (.update k r) = .error .notOnBoard := by
  unfold stepFn
  simp [h]

/-- Given an entry and a record satisfying R1 whose instant is strictly later, when the
witness updates, then the step is accepted and the record replaces the entry (the
specification row "newer instant replaces"; R3). -/
theorem newer_instant_replaces (ev : Evidence) (b : Board) (k : WitnessKey) (cur r : Record)
    (c n : Int) (present : b.get k = some cur) (valid : recordRefusal ev k r = none)
    (hc : instantOf cur.dt = some c) (hn : instantOf r.dt = some n) (later : c < n) :
    stepFn ev b (.update k r) = .ok (b.replace k r) := by
  unfold stepFn
  simp [present, valid, newerThan, hc, hn, later]

/-- Given an entry and a record satisfying R1 whose instant is earlier or the same, when
the witness updates, then the step is refused `not newer` (the specification row "older or
same instant refused"; R3). -/
theorem older_or_same_instant_refused (ev : Evidence) (b : Board) (k : WitnessKey)
    (cur r : Record) (c n : Int) (present : b.get k = some cur)
    (valid : recordRefusal ev k r = none)
    (hc : instantOf cur.dt = some c) (hn : instantOf r.dt = some n) (notLater : n ≤ c) :
    stepFn ev b (.update k r) = .error .notNewer := by
  unfold stepFn
  simp [present, valid, newerThan, hc, hn, Int.not_lt.2 notLater]

/-- Given an accepted update, when its entry is inspected, then the record satisfies R1
and its instant is strictly later than the replaced record's (R3). -/
theorem accepted_update_is_valid_and_later (ev : Evidence) (b b' : Board) (k : WitnessKey)
    (r : Record) (h : stepFn ev b (.update k r) = .ok b') :
    ∃ cur c n, b.get k = some cur ∧ recordRefusal ev k r = none ∧ instantOf cur.dt = some c
      ∧ instantOf r.dt = some n ∧ c < n ∧ b' = b.replace k r := by
  obtain ⟨cur, hg, hr, hn, rfl⟩ := (update_ok_iff ev b b' k r).1 h
  obtain ⟨c, n, hc, hn', hlt⟩ := (newerThan_iff _ _).1 hn
  exact ⟨cur, c, n, hg, hr, hc, hn', hlt, rfl⟩

/-- Given an entry, when the witness updates with a record that fails R1 on signature,
identifier or date, then the step is refused with that name (R3, R7). -/
theorem update_with_invalid_record_refused (ev : Evidence) (b : Board) (k : WitnessKey)
    (cur r : Record) (present : b.get k = some cur) (why : Refusal)
    (h : recordRefusal ev k r = some why) : stepFn ev b (.update k r) = .error why := by
  unfold stepFn
  simp [present, h]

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
  obtain ⟨e1, e2, e3, e4⟩ := same
  obtain ⟨hs, hi⟩ := instant
  have hp1 : (parseDt r₁.dt).isSome = true := by
    cases h : parseDt r₁.dt <;> simp_all [instantOf]
  have hp2 : (parseDt r₂.dt).isSome = true := by
    have : (instantOf r₂.dt).isSome = true := hi ▸ hs
    cases h : parseDt r₂.dt <;> simp_all [instantOf]
  have hr : recordRefusal ev k r₁ = recordRefusal ev k r₂ := by
    unfold recordRefusal
    have n1 : (parseDt r₁.dt).isNone = false := by simpa using hp1
    have n2 : (parseDt r₂.dt).isNone = false := by simpa using hp2
    simp [signed, e1, n1, n2]
  have hn : ∀ cur, newerThan cur r₁ = newerThan cur r₂ := by
    intro cur; unfold newerThan; rw [hi]
  constructor
  · rw [enter_eq, enter_eq, hr]
    by_cases hb : (b.get k).isSome = true
    · simp [hb, refusalOf]
    · cases recordRefusal ev k r₂ <;> simp [hb, refusalOf]
  · rw [update_eq, update_eq]
    cases hg : Board.get b k with
    | none => simp [refusalOf]
    | some cur =>
      dsimp only
      rw [hr, hn cur]
      cases recordRefusal ev k r₂ <;> by_cases hh : newerThan cur r₂ = true <;> simp [refusalOf, hh]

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
  exact run_climb ev b b' as run (reach_good ev b reach) k r h

/-- Given an accepted step on one key, when another key's entry is read, then it is
unchanged (the specification row "other entries untouched"; R6). -/
theorem other_entries_untouched (ev : Evidence) (b b' : Board) (a : Action) (k' : WitnessKey)
    (h : stepFn ev b a = .ok b')
    (other : (match a with | .enter k _ => k ≠ k' | .update k _ => k ≠ k')) :
    b'.get k' = b.get k' := by
  cases a with
  | enter k r =>
    obtain ⟨_, _, rfl⟩ := (enter_ok_iff ev b b' k r).1 h
    rw [get_cons]; simp [other]
  | update k r =>
    obtain ⟨cur, _, _, _, rfl⟩ := (update_ok_iff ev b b' k r).1 h
    rw [get_replace]; simp [other]

/-! ### Inversions -/

/-- Every accepted step is a guarded case: an enter of an absent key with a valid record,
or an update of a present key with a valid, strictly later record. -/
theorem every_accepted_step_is_a_guarded_case (ev : Evidence) (b b' : Board) (a : Action)
    (h : stepFn ev b a = .ok b') :
    (∃ k r, a = .enter k r ∧ b.get k = none ∧ recordRefusal ev k r = none
        ∧ b' = (k, r) :: b) ∨
    (∃ k r cur c n, a = .update k r ∧ b.get k = some cur ∧ recordRefusal ev k r = none
        ∧ instantOf cur.dt = some c ∧ instantOf r.dt = some n ∧ c < n ∧ b' = b.replace k r) := by
  cases a with
  | enter k r =>
    obtain ⟨hg, hr, hb⟩ := (enter_ok_iff ev b b' k r).1 h
    exact Or.inl ⟨k, r, rfl, hg, hr, hb⟩
  | update k r =>
    obtain ⟨cur, hg, hr, hn, hb⟩ := (update_ok_iff ev b b' k r).1 h
    obtain ⟨c, n, hc, hn', hlt⟩ := (newerThan_iff _ _).1 hn
    exact Or.inr ⟨k, r, cur, c, n, rfl, hg, hr, hc, hn', hlt, hb⟩

/-- Every refusal is reached: for each of the six names there is a board, an evidence and
a step refused with exactly that name. -/
theorem every_refusal_name_is_reachable :
    ∀ why : Refusal, ∃ (ev : Evidence) (b : Board) (a : Action),
      Reach ev b ∧ refusalOf (stepFn ev b a) = some why := by
  intro why
  have h1 : Reach allSigned [(exKey, exRecord)] :=
    Reach.step [] _ (.enter exKey exRecord) Reach.empty (by rfl)
  cases why
  · exact ⟨allSigned, [(exKey, exRecord)], .enter exKey exRecord, h1, by decide⟩
  · exact ⟨allSigned, [], .update exKey exRecord, Reach.empty, by decide⟩
  · exact ⟨noneSigned, [], .enter exKey exRecord, Reach.empty, by decide⟩
  · exact ⟨allSigned, [], .enter exKey { exRecord with eid := "BBBBB" }, Reach.empty, by decide⟩
  · exact ⟨allSigned, [], .enter exKey { exRecord with dt := "yesterday" }, Reach.empty, by decide⟩
  · exact ⟨allSigned, [(exKey, exRecord)], .update exKey exRecord, h1, by decide⟩

/-- Refusal names are distinct, so a refusal is told apart by its name (R7). -/
theorem refusal_names_are_distinct (x y : Refusal) (h : x.name = y.name) : x = y := by
  cases x <;> cases y <;> first | rfl | (exfalso; revert h; decide)

/-- A record that satisfies R1 for a key is refused by no guard, and a refused record is
refused by the first failing guard in the order signature, identifier, date. -/
theorem record_refusal_follows_guard_order (ev : Evidence) (k : WitnessKey) (r : Record) :
    (ev.verifies k r = false → recordRefusal ev k r = some .badSignature) ∧
    (ev.verifies k r = true → witnessId k ≠ some r.eid → recordRefusal ev k r = some .otherWitness) ∧
    (ev.verifies k r = true → witnessId k = some r.eid → parseDt r.dt = none →
      recordRefusal ev k r = some .malformedDate) := by
  refine ⟨fun h => ?_, fun h1 h2 => ?_, fun h1 h2 h3 => ?_⟩
  · simp [recordRefusal, h]
  · simp [recordRefusal, h1, h2]
  · simp [recordRefusal, h1, h2, h3]

end CardanoKeri.WitnessBoard

#print axioms CardanoKeri.WitnessBoard.unix_epoch_is_719528_days
#print axioms CardanoKeri.WitnessBoard.text_order_is_instant_order_at_utc
#print axioms CardanoKeri.WitnessBoard.instant_never_decreases_along_a_run
#print axioms CardanoKeri.WitnessBoard.every_refusal_name_is_reachable
