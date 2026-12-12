import CardanoKeri.OobiBoardCalendar
import CardanoKeri.OobiBoardSupport

/-! Guarantees of the OOBI board (`CardanoKeri.OobiBoard`), one theorem per invariant row of
`specs/722-oobi-board/spec.md`, then the inversions. Each comment is a story: Given, When,
Then. Requirement ids R1 to R7 are those of the specification. Every guarantee is stated for
every parameter record `p` (R7): every deposit, both values of the witness-record switch
and every prefix function. The ledger of single-guard mutants is
`lean/OOBI-BOARD-MUTANTS.md`. -/
namespace CardanoKeri.OobiBoard

/-! ### The date: grammar and instant (R5) -/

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
    parseDt "2026-12-11T10:00:00.00000/+00:00" = none ∧
    parseDt "2026-12-11T10:00:00.00000:+00:00" = none ∧
    parseDt "202/-12-11T10:00:00.000000+00:00" = none ∧
    parseDt "" = none := by
  decide

/-- Given the last day of each month of a common year, of a leap year and of a year, when
each is compared with the first day of the next month at the same time, then the two
instants are exactly one day apart: every month starts where the one before ends (R5). -/
theorem every_month_starts_one_day_after_the_one_before_it_ends :
    ∀ pair ∈ ([("2026-01-31", "2026-02-01"), ("2026-02-28", "2026-03-01"),
      ("2026-03-31", "2026-04-01"), ("2026-04-30", "2026-05-01"), ("2026-05-31", "2026-06-01"),
      ("2026-06-30", "2026-07-01"), ("2026-07-31", "2026-08-01"), ("2026-08-31", "2026-09-01"),
      ("2026-09-30", "2026-10-01"), ("2026-10-31", "2026-11-01"), ("2026-11-30", "2026-12-01"),
      ("2026-12-31", "2027-01-01"), ("2028-02-28", "2028-02-29"), ("2028-02-29", "2028-03-01"),
      ("1900-02-28", "1900-03-01"), ("2000-02-28", "2000-02-29")] : List (String × String)),
      (instantOf (pair.1 ++ "T00:00:00.000000+00:00")).map (· + 86400000000)
        = instantOf (pair.2 ++ "T00:00:00.000000+00:00") := by
  decide

/-! ### The writer -/

/-- Given an evidence, a kind and a datum, when the writer is checked, then there is no
refusal exactly when the datum is authenticated: an address entry carries the signature of
the writer key its datum names, a witness record about its own witness carries that
witness's signature (R1, R2, R3). -/
theorem writer_is_authenticated_exactly_when_its_key_signs
    (ev : Evidence) (kind : Kind) (d : Datum) :
    authRefusal ev kind d = none ↔ Authenticated ev kind d := by
  exact authRefusal_none_iff ev kind d

/-- Given an address entry whose datum names a writer key, when the transaction carries
the signature of a different key only, then the datum is refused `the writer key did not
sign`; when it carries the writer key's signature, it is accepted (R1, R2, R3). -/
theorem only_the_named_writer_key_authenticates_an_address :
    authRefusal (Evidence.ofTables ["other"] []) .address (exampleDatum "EAAA" "ck" exampleDate)
      = some .writerDidNotSign ∧
    authRefusal (Evidence.ofTables ["ck"] []) .address (exampleDatum "EAAA" "ck" exampleDate)
      = none ∧
    authRefusal (Evidence.ofTables ["other", "ck"] []) .address
      (exampleDatum "EAAA" "ck" exampleDate) = none := by
  decide

/-! ### The board holds no checkpoint (invariant "no checkpoint changes")

The board is a list of entries and the next identity to give. `stepFn` takes the parameters,
the evidence of the transaction, the board and the action, and gives the next board or a
refusal: no checkpoint, no registry state and no introduction appears in its type or in a
definition it uses. A board step therefore cannot read or change a checkpoint, by
construction.

An entry may name any identifier (decided): the target's checkpoint is not read either, so
the only conditions on a target are the prefix of the token name and the writer key's
signature. An entry claims only that its writer key says the identifier's KEL is served at
the URL. The deposit is the deployment's one even amount for every entry; that it covers an
entry output's minimum ADA is a condition of the deployment, outside the model. -/

/-! ### Entries found, written and kept (R1, R2, R3, R7) -/

/-- Given a reachable board, when an entry is read, then its token name starts with the
prefix of its datum's target (invariant "entry found by its target"; R1). -/
theorem reachable_entry_found_by_its_target (p : Params) (b : Board) (reach : Reach p b)
    (e : Entry) (h : e ∈ b.entries) :
    hasPrefix e.name (p.prefixOf e.datum.target) = true := by
  exact ((reach_good p b reach).1 e h).1

/-- Given a reachable board, when an entry is read, then its date is well formed
(invariant "malformed date refused"; R1, R2). -/
theorem reachable_entry_date_is_well_formed (p : Params) (b : Board) (reach : Reach p b)
    (e : Entry) (h : e ∈ b.entries) :
    (parseDt e.datum.date).isSome = true := by
  exact ((reach_good p b reach).1 e h).2.1

/-- Given a reachable board, when an entry is read, then it holds the deposit (invariant
"deposit kept while the entry lives"; R1, R2). -/
theorem reachable_entry_holds_the_deposit (p : Params) (b : Board) (reach : Reach p b)
    (e : Entry) (h : e ∈ b.entries) : e.deposit = p.deposit := by
  exact ((reach_good p b reach).1 e h).2.2.1

/-- Given a reachable board, when its entries are listed, then no identity appears twice and
every identity is below the next one to give: two entries are never confused, whatever their
token names, targets and writers. -/
theorem reachable_entries_have_distinct_identities (p : Params) (b : Board)
    (reach : Reach p b) :
    (b.entries.map (·.ref)).Nodup ∧ ∀ e ∈ b.entries, e.ref < b.next := by
  exact ⟨(reach_good p b reach).2.1, (reach_good p b reach).2.2⟩

/-- Given a reachable board, when an entry is a witness record, then the witness-record
switch is on and the record is about its own witness (R7). -/
theorem reachable_witness_record_only_when_switched_on (p : Params) (b : Board)
    (reach : Reach p b) (e : Entry) (h : e ∈ b.entries) (kind : e.kind = .witnessRecord) :
    p.witnessRecords = true ∧ e.datum.target = e.datum.writer := by
  exact ((reach_good p b reach).1 e h).2.2.2 kind

/-- Given an accepted step, when the writers it names are read, then each is authenticated
for its datum: every minted output, the recreated output of an update (checked as the
entry's kind), and the burn of an entry, which the entry's writer key signed and whose
writer half is paid to that key (invariant "entry
written by its writer"; R1, R2, R3). -/
theorem accepted_step_names_an_authenticated_writer (p : Params) (ev : Evidence)
    (b b' : Board) (a : Action) (h : stepFn p ev b a = .ok b') :
    match a with
    | .mint outs => ∀ o ∈ outs, Authenticated ev o.kind o.datum
    | .update r o => ∃ e, b.get r = some e ∧ Authenticated ev e.kind o.datum
    | .burn r bu =>
      ∃ e, b.get r = some e ∧ ev.txSigned e.datum.writer = true
        ∧ bu.destination = e.datum.writer := by
  cases a with
  | mint outs =>
    obtain ⟨_, hall, _⟩ := (mint_ok_iff p ev b b' outs).1 h
    intro o ho
    exact ((outRefusal_none_iff p ev o).1 (hall o ho)).2.2.2.2.2
  | update r o =>
    obtain ⟨e, hg, hu, _⟩ := (update_ok_iff p ev b b' r o).1 h
    exact ⟨e, hg, ((updateRefusal_none_iff ev e o).1 hu).2.2.2.2.2.2.2.1⟩
  | burn r bu =>
    obtain ⟨e, hg, hu, _⟩ := (burn_ok_iff p ev b b' r bu).1 h
    obtain ⟨_, _, a3, _, _, a6⟩ := (burnRefusal_none_iff ev e bu).1 hu
    exact ⟨e, hg, a3, a6⟩

/-! ### Minting (R1) -/

/-- Given outputs, when they are minted, then the step is accepted exactly when there is at
least one and every output passes its checks, and the board gains them (R1). -/
theorem mint_accepted_exactly_when_every_output_is_valid (p : Params) (ev : Evidence)
    (b b' : Board) (outs : List Out) :
    stepFn p ev b (.mint outs) = .ok b' ↔
      outs ≠ [] ∧ (∀ o ∈ outs, outRefusal p ev o = none) ∧ b' = b.addAll outs := by
  exact mint_ok_iff p ev b b' outs

/-- Given an output, when it is checked, then it has no refusal exactly when it is a witness
record only with the switch on, its token name starts with its target's prefix, its date is
well formed, it pays the deposit, it sits at the board address and its writer is
authenticated (R1). -/
theorem output_is_valid_exactly_when_every_check_holds (p : Params) (ev : Evidence)
    (o : Out) :
    outRefusal p ev o = none ↔
      (o.kind = .witnessRecord → p.witnessRecords = true)
      ∧ hasPrefix o.name (p.prefixOf o.datum.target) = true
      ∧ (parseDt o.datum.date).isSome = true
      ∧ o.paid = p.deposit ∧ o.atBoard = true
      ∧ Authenticated ev o.kind o.datum := by
  exact outRefusal_none_iff p ev o

/-- Given an accepted mint, when the board is read, then it has the entries it had and, after
them, one entry per output under consecutive new identities, and the next identity moves
past them (R1, R4). -/
theorem mint_adds_exactly_its_outputs (b : Board) (outs : List Out) :
    (b.addAll outs).entries = b.entries ++ Board.fresh b.next outs
      ∧ (b.addAll outs).next = b.next + outs.length := by
  exact addAll_entries b outs

/-- Given several outputs of which one is refused, when they are minted in one step, then
the step is refused and the board is the one it was: all or nothing (R1). -/
theorem mint_is_all_or_nothing (p : Params) (ev : Evidence) (b : Board)
    (outs : List Out) (o : Out) (member : o ∈ outs) (why : Refusal)
    (refused : outRefusal p ev o = some why) :
    ∃ why', stepFn p ev b (.mint outs) = .error why' := by
  cases hs : stepFn p ev b (.mint outs) with
  | error why' => exact ⟨why', rfl⟩
  | ok b' =>
    exfalso
    obtain ⟨_, hall, _⟩ := (mint_ok_iff p ev b b' outs).1 hs
    have := hall o member
    rw [refused] at this
    cases this

/-- Given no output, when a mint is made, then it is refused `nothing to mint` (R1, R6). -/
theorem mint_of_nothing_refused (p : Params) (ev : Evidence) (b : Board) :
    stepFn p ev b (.mint []) = .error .emptyMint := by
  simp [stepFn]

/-- Given an output whose token name does not start with its target's prefix, when it is
minted, then the step is refused `token name does not start with the target prefix`
(story 8; R1). -/
theorem mint_with_wrong_token_prefix_refused (p : Params) (ev : Evidence)
    (b : Board) (o : Out) (switch : o.kind = .witnessRecord → p.witnessRecords = true)
    (wrong : hasPrefix o.name (p.prefixOf o.datum.target) = false) :
    stepFn p ev b (.mint [o]) = .error .wrongTokenPrefix := by
  exact mint_single_refused p ev b o _ (outRefusal_of_prefix p ev o switch wrong)

/-- Given an output with the right prefix whose date has no parse, when it is minted, then
the step is refused `malformed date` (story 15, invariant "malformed date refused"; R1). -/
theorem mint_with_malformed_date_refused (p : Params) (ev : Evidence)
    (b : Board) (o : Out) (switch : o.kind = .witnessRecord → p.witnessRecords = true)
    (prefixed : hasPrefix o.name (p.prefixOf o.datum.target) = true)
    (malformed : parseDt o.datum.date = none) :
    stepFn p ev b (.mint [o]) = .error .malformedDate := by
  exact mint_single_refused p ev b o _ (outRefusal_of_date p ev o switch prefixed malformed)

/-- Given a well-formed output that does not pay the deposit, when it is minted, then the
step is refused `deposit not paid` (story 9, invariant "deposit kept while the entry
lives"; R1). -/
theorem mint_without_the_deposit_refused (p : Params) (ev : Evidence)
    (b : Board) (o : Out) (switch : o.kind = .witnessRecord → p.witnessRecords = true)
    (prefixed : hasPrefix o.name (p.prefixOf o.datum.target) = true)
    (dated : (parseDt o.datum.date).isSome = true) (unpaid : o.paid ≠ p.deposit) :
    stepFn p ev b (.mint [o]) = .error .depositNotPaid := by
  exact mint_single_refused p ev b o _ (outRefusal_of_deposit p ev o switch prefixed dated unpaid)

/-- Given a well-formed output that pays the deposit but sits elsewhere than at the board
address, when it is minted, then the step is refused `output not at the board address`
(R1). -/
theorem mint_off_the_board_address_refused (p : Params) (ev : Evidence)
    (b : Board) (o : Out) (switch : o.kind = .witnessRecord → p.witnessRecords = true)
    (prefixed : hasPrefix o.name (p.prefixOf o.datum.target) = true)
    (dated : (parseDt o.datum.date).isSome = true) (paid : o.paid = p.deposit)
    (elsewhere : o.atBoard = false) :
    stepFn p ev b (.mint [o]) = .error .notAtBoard := by
  exact mint_single_refused p ev b o _
    (outRefusal_of_board p ev o switch prefixed dated paid elsewhere)

/-- Given a well-formed output at the board address that pays the deposit and whose writer
is refused by the writer check, when it is minted, then the step is refused with that
name: nobody mints for a writer it cannot speak as (invariant "entry written by its
writer"; R1). -/
theorem mint_by_an_unauthenticated_writer_refused (p : Params) (ev : Evidence)
    (b : Board) (o : Out) (switch : o.kind = .witnessRecord → p.witnessRecords = true)
    (prefixed : hasPrefix o.name (p.prefixOf o.datum.target) = true)
    (dated : (parseDt o.datum.date).isSome = true) (paid : o.paid = p.deposit)
    (atBoard : o.atBoard = true) (why : Refusal)
    (refused : authRefusal ev o.kind o.datum = some why) :
    stepFn p ev b (.mint [o]) = .error why := by
  exact mint_single_refused p ev b o _
    (outRefusal_of_auth p ev o switch prefixed dated paid atBoard why refused)

/-- Given a well-formed address output at the board address that pays the deposit, when the
transaction does not carry the signature of the writer key its datum names, then the mint is
refused `the writer key did not sign` (story 7 for a mint; invariant "entry written by its
writer"; R1). -/
theorem mint_not_signed_by_the_writer_key_refused (p : Params) (ev : Evidence)
    (b : Board) (o : Out) (kind : o.kind = .address)
    (prefixed : hasPrefix o.name (p.prefixOf o.datum.target) = true)
    (dated : (parseDt o.datum.date).isSome = true) (paid : o.paid = p.deposit)
    (atBoard : o.atBoard = true) (unsigned : ev.txSigned o.datum.writer = false) :
    stepFn p ev b (.mint [o]) = .error .writerDidNotSign := by
  refine mint_by_an_unauthenticated_writer_refused p ev b o ?_ prefixed dated paid atBoard _ ?_
  · intro h; rw [kind] at h; cases h
  · rw [kind]; simp [authRefusal, unsigned]

/-- Given a witness record while the switch is off, when it is minted, then the step is
refused `witness records are off` (R7). -/
theorem witness_record_refused_when_switched_off (p : Params) (ev : Evidence)
    (b : Board) (o : Out) (kind : o.kind = .witnessRecord) (off : p.witnessRecords = false) :
    stepFn p ev b (.mint [o]) = .error .witnessRecordsOff := by
  exact mint_single_refused p ev b o _ (outRefusal_of_switch p ev o kind off)

/-- Given a witness record about its own witness, with the switch on and every other
check passed, when anyone posts it, then it is accepted whoever signed the transaction: the
witness's own signature is the only authority (story 14; R7). -/
theorem anyone_posts_a_signed_witness_record (p : Params) (ev : Evidence)
    (b : Board) (o : Out) (kind : o.kind = .witnessRecord) (on : p.witnessRecords = true)
    (own : o.datum.target = o.datum.writer) (signed : ev.witnessSigned o.datum = true)
    (prefixed : hasPrefix o.name (p.prefixOf o.datum.target) = true)
    (dated : (parseDt o.datum.date).isSome = true) (paid : o.paid = p.deposit)
    (atBoard : o.atBoard = true) :
    stepFn p ev b (.mint [o]) = .ok (b.addAll [o]) := by
  refine (mint_ok_iff p ev b _ [o]).2 ⟨by simp, ?_, rfl⟩
  intro o' ho'
  have : o' = o := by simpa using ho'
  subst this
  refine (outRefusal_none_iff p ev o').2 ⟨fun _ => on, prefixed, dated, paid, atBoard, ?_⟩
  exact Or.inl ⟨kind, own, signed⟩

/-- Given a reachable board and two outputs for one target and one writer under one token
name, when they are minted in one step, then both entries live side by side under two
identities: the board does not keep one entry per key (story 12; R1, R4). -/
theorem two_entries_for_one_pair_live_side_by_side (p : Params) (b : Board)
    (reach : Reach p b) (ev : Evidence) (b' : Board) (o₁ o₂ : Out)
    (same : o₁.name = o₂.name ∧ o₁.datum.target = o₂.datum.target
      ∧ o₁.datum.writer = o₂.datum.writer)
    (h : stepFn p ev b (.mint [o₁, o₂]) = .ok b') :
    ∃ e₁ e₂, b'.get b.next = some e₁ ∧ b'.get (b.next + 1) = some e₂
      ∧ e₁.ref ≠ e₂.ref ∧ e₁.name = e₂.name ∧ e₁.datum.target = e₂.datum.target
      ∧ e₁.datum.writer = e₂.datum.writer ∧ e₁.datum = o₁.datum ∧ e₂.datum = o₂.datum := by
  obtain ⟨_, _, rfl⟩ := (mint_ok_iff p ev b b' [o₁, o₂]).1 h
  have g' := good_mint p ev b _ [o₁, o₂] (reach_good p b reach) h
  obtain ⟨he, _⟩ := addAll_entries b [o₁, o₂]
  have m1 : (⟨b.next, o₁.kind, o₁.name, o₁.datum, o₁.paid⟩ : Entry)
      ∈ (b.addAll [o₁, o₂]).entries := by
    rw [he]; simp [Board.fresh]
  have m2 : (⟨b.next + 1, o₂.kind, o₂.name, o₂.datum, o₂.paid⟩ : Entry)
      ∈ (b.addAll [o₁, o₂]).entries := by
    rw [he]; simp [Board.fresh]
  exact ⟨_, _, get_of_mem m1 g'.2.1, get_of_mem m2 g'.2.1,
    show b.next ≠ b.next + 1 by omega, same.1, same.2.1, same.2.2, rfl, rfl⟩

/-! ### Updating (R2, R4, R5) -/

/-- Given an update, when it is checked, then it has no refusal exactly when the recreated
output keeps the entry's kind, token, target and writer, has a well-formed date,
keeps the deposit, sits at the board address, has its writer authenticated and denotes a
strictly later instant (R2). -/
theorem update_is_valid_exactly_when_every_check_holds (ev : Evidence)
    (e : Entry) (o : Out) :
    updateRefusal ev e o = none ↔
      o.kind = e.kind ∧ o.name = e.name ∧ o.datum.target = e.datum.target
      ∧ o.datum.writer = e.datum.writer
      ∧ (parseDt o.datum.date).isSome = true ∧ o.paid = e.deposit ∧ o.atBoard = true
      ∧ Authenticated ev e.kind o.datum ∧ newerThan e.datum.date o.datum.date = true := by
  exact updateRefusal_none_iff ev e o

/-- Given an update, when it is accepted, then it names a live entry, passes every check and
replaces the entry's datum in place (R2). -/
theorem update_accepted_exactly_when_the_entry_is_live_and_every_check_holds
    (p : Params) (ev : Evidence) (b b' : Board) (r : EntryId) (o : Out) :
    stepFn p ev b (.update r o) = .ok b' ↔
      ∃ e, b.get r = some e ∧ updateRefusal ev e o = none ∧ b' = b.replace r o.datum := by
  exact update_ok_iff p ev b b' r o

/-- Given an identity that is not live, when an update names it, then the step is refused
`no such entry` (R2). -/
theorem update_of_a_missing_entry_refused (p : Params) (ev : Evidence) (b : Board)
    (r : EntryId) (o : Out) (h : b.get r = none) :
    stepFn p ev b (.update r o) = .error .noSuchEntry := by
  simp [stepFn, h]

/-- Given an entry and a recreated output that keeps its kind, token, target and
writer, pays its deposit, sits at the board address, has its writer authenticated and
whose instant is strictly later, when the writer updates, then the step is accepted and the
output's datum becomes the entry (invariant "later instant replaces"; R2). -/
theorem later_instant_replaces (p : Params) (ev : Evidence) (b : Board)
    (r : EntryId) (o : Out) (e : Entry) (c n : Int) (present : b.get r = some e)
    (same : o.kind = e.kind ∧ o.name = e.name ∧ o.datum.target = e.datum.target
      ∧ o.datum.writer = e.datum.writer)
    (paid : o.paid = e.deposit) (atBoard : o.atBoard = true)
    (writer : authRefusal ev e.kind o.datum = none)
    (hc : instantOf e.datum.date = some c) (hn : instantOf o.datum.date = some n)
    (later : c < n) :
    stepFn p ev b (.update r o) = .ok (b.replace r o.datum) := by
  have hparse : (parseDt o.datum.date).isSome = true := by
    unfold instantOf at hn
    cases hp : parseDt o.datum.date <;> simp_all
  refine (update_ok_iff p ev b _ r o).2 ⟨e, present, ?_, rfl⟩
  exact (updateRefusal_none_iff ev e o).2
    ⟨same.1, same.2.1, same.2.2.1, same.2.2.2, hparse, paid, atBoard,
      (authRefusal_none_iff ev e.kind o.datum).1 writer,
      (newerThan_iff _ _).2 ⟨c, n, hc, hn, later⟩⟩

/-- Given the same case with an instant that is earlier or the same, when the writer
updates, then the step is refused `not a later instant` (story 5, story 6, invariant
"older or same instant refused"; R2). -/
theorem older_or_same_instant_refused (p : Params) (ev : Evidence) (b : Board)
    (r : EntryId) (o : Out) (e : Entry) (c n : Int) (present : b.get r = some e)
    (same : o.kind = e.kind ∧ o.name = e.name ∧ o.datum.target = e.datum.target
      ∧ o.datum.writer = e.datum.writer)
    (paid : o.paid = e.deposit) (atBoard : o.atBoard = true)
    (writer : authRefusal ev e.kind o.datum = none)
    (hc : instantOf e.datum.date = some c) (hn : instantOf o.datum.date = some n)
    (notLater : n ≤ c) :
    stepFn p ev b (.update r o) = .error .notNewer := by
  have hparse : (parseDt o.datum.date).isSome = true := by
    unfold instantOf at hn
    cases hp : parseDt o.datum.date <;> simp_all
  have hnot : newerThan e.datum.date o.datum.date = false := by
    unfold newerThan
    rw [hc, hn]
    simp [Int.not_lt.2 notLater]
  have h1 : ¬ (o.kind ≠ e.kind) := by simp [same.1]
  have h2 : ¬ (o.name ≠ e.name) := by simp [same.2.1]
  have h3 : ¬ (o.datum.target ≠ e.datum.target) := by simp [same.2.2.1]
  have h4 : ¬ (o.datum.writer ≠ e.datum.writer) := by simp [same.2.2.2]
  have h5 : ¬ ((parseDt o.datum.date).isNone = true) := by
    cases hp : parseDt o.datum.date <;> simp_all
  have h6 : ¬ (o.paid ≠ e.deposit) := by simp [paid]
  have h7 : ¬ (o.atBoard = false) := by simp [atBoard]
  have key : updateRefusal ev e o = some .notNewer := by
    unfold updateRefusal
    rw [if_neg h1, if_neg h2, if_neg h3, if_neg h4, if_neg h5, if_neg h6, if_neg h7, writer]
    simp [hnot]
  exact update_refused p ev b r o e _ present key

/-- Given an entry and an update whose writer is refused by the writer check, when the
update is made, then the step is refused with that name, whatever else the update changes
for the better: nobody updates another's entry (story 7; R2). -/
theorem update_by_an_unauthenticated_writer_refused (p : Params) (ev : Evidence)
    (b : Board) (r : EntryId) (o : Out) (e : Entry) (present : b.get r = some e)
    (same : o.kind = e.kind ∧ o.name = e.name ∧ o.datum.target = e.datum.target
      ∧ o.datum.writer = e.datum.writer)
    (dated : (parseDt o.datum.date).isSome = true)
    (paid : o.paid = e.deposit) (atBoard : o.atBoard = true) (why : Refusal)
    (refused : authRefusal ev e.kind o.datum = some why) :
    stepFn p ev b (.update r o) = .error why := by
  have h1 : ¬ (o.kind ≠ e.kind) := by simp [same.1]
  have h2 : ¬ (o.name ≠ e.name) := by simp [same.2.1]
  have h3 : ¬ (o.datum.target ≠ e.datum.target) := by simp [same.2.2.1]
  have h4 : ¬ (o.datum.writer ≠ e.datum.writer) := by simp [same.2.2.2]
  have h5 : ¬ ((parseDt o.datum.date).isNone = true) := by
    cases hp : parseDt o.datum.date <;> simp_all
  have h6 : ¬ (o.paid ≠ e.deposit) := by simp [paid]
  have h7 : ¬ (o.atBoard = false) := by simp [atBoard]
  have key : updateRefusal ev e o = some why := by
    unfold updateRefusal
    rw [if_neg h1, if_neg h2, if_neg h3, if_neg h4, if_neg h5, if_neg h6, if_neg h7, refused]
  exact update_refused p ev b r o e _ present key

/-- Given an address entry and an update that keeps everything fixed and names a later
instant, when the transaction does not carry the signature of the entry's writer key, then
the update is refused `the writer key did not sign`: a key that is not the writer cannot
update the entry (story 7; invariant "entry written by its writer"; R2). -/
theorem update_signed_by_another_key_refused (p : Params) (ev : Evidence)
    (b : Board) (r : EntryId) (o : Out) (e : Entry) (present : b.get r = some e)
    (address : e.kind = .address)
    (same : o.kind = e.kind ∧ o.name = e.name ∧ o.datum.target = e.datum.target
      ∧ o.datum.writer = e.datum.writer)
    (dated : (parseDt o.datum.date).isSome = true)
    (paid : o.paid = e.deposit) (atBoard : o.atBoard = true)
    (unsigned : ev.txSigned e.datum.writer = false) :
    stepFn p ev b (.update r o) = .error .writerDidNotSign := by
  refine update_by_an_unauthenticated_writer_refused p ev b r o e present same dated paid
    atBoard _ ?_
  rw [address]; simp [authRefusal, same.2.2.2, unsigned]

/-- Given an update that changes the target or the writer, when it is made,
then it is refused `target changed` or `writer changed` (invariant "target and writer
fixed"; R2). -/
theorem update_cannot_change_target_or_writer (p : Params) (ev : Evidence)
    (b : Board) (r : EntryId) (o : Out) (e : Entry) (present : b.get r = some e)
    (kind : o.kind = e.kind) (name : o.name = e.name)
    (changed : o.datum.target ≠ e.datum.target ∨ o.datum.writer ≠ e.datum.writer) :
    stepFn p ev b (.update r o) = .error .targetChanged
      ∨ stepFn p ev b (.update r o) = .error .writerChanged := by
  by_cases ht : o.datum.target ≠ e.datum.target
  · left
    have h1 : ¬ (o.kind ≠ e.kind) := by simp [kind]
    have h2 : ¬ (o.name ≠ e.name) := by simp [name]
    have key : updateRefusal ev e o = some .targetChanged := by
      unfold updateRefusal
      rw [if_neg h1, if_neg h2, if_pos ht]
    exact update_refused p ev b r o e _ present key
  · right
    have h1 : ¬ (o.kind ≠ e.kind) := by simp [kind]
    have h2 : ¬ (o.name ≠ e.name) := by simp [name]
    have hw : o.datum.writer ≠ e.datum.writer := by
      rcases changed with h | h
      · exact absurd h ht
      · exact h
    have key : updateRefusal ev e o = some .writerChanged := by
      unfold updateRefusal
      rw [if_neg h1, if_neg h2, if_neg ht, if_pos hw]
    exact update_refused p ev b r o e _ present key

/-- Given an accepted update, when its entry is read, then the entry has the same identity,
kind, token name, target, writer and deposit as before, and a datum whose date
is a strictly later instant (invariants "target and writer fixed", "deposit kept while the
entry lives", "instant never decreases"; R2). -/
theorem accepted_update_keeps_what_is_fixed_and_moves_the_instant (p : Params)
    (ev : Evidence) (b b' : Board) (r : EntryId) (o : Out)
    (h : stepFn p ev b (.update r o) = .ok b') :
    ∃ e e' c n, b.get r = some e ∧ b'.get r = some e' ∧ e'.ref = e.ref ∧ e'.kind = e.kind
      ∧ e'.name = e.name ∧ e'.datum.target = e.datum.target ∧ e'.datum.writer = e.datum.writer
      ∧ e'.deposit = e.deposit
      ∧ instantOf e.datum.date = some c ∧ instantOf e'.datum.date = some n ∧ c < n := by
  obtain ⟨e, hg, hu, rfl⟩ := (update_ok_iff p ev b b' r o).1 h
  obtain ⟨hk, hn, ht, hw, _, hpaid, _, _, hnew⟩ := (updateRefusal_none_iff ev e o).1 hu
  obtain ⟨c, n, hc, hn', hlt⟩ := (newerThan_iff _ _).1 hnew
  refine ⟨e, { e with datum := o.datum }, c, n, hg, get_replace b r o.datum e hg, rfl, ?_, ?_,
    ?_, ?_, ?_, hc, hn', hlt⟩
  · rfl
  · rfl
  · exact ht
  · exact hw
  · rfl

/-- Given two outputs that differ only in the text of the date, when both texts denote one
instant and the witness signature is alike, then minting and updating with either give the
same verdict and the same refusal name: the outcome depends on the instant only
(invariant "dates compared as instants"; R5). -/
theorem outcome_depends_on_the_instant_only (p : Params) (ev : Evidence)
    (b : Board) (r : EntryId) (o₁ o₂ : Out)
    (same : o₁.kind = o₂.kind ∧ o₁.name = o₂.name ∧ o₁.paid = o₂.paid
      ∧ o₁.atBoard = o₂.atBoard ∧ o₁.datum.target = o₂.datum.target
      ∧ o₁.datum.oobi = o₂.datum.oobi ∧ o₁.datum.writer = o₂.datum.writer)
    (signed : ev.witnessSigned o₁.datum = ev.witnessSigned o₂.datum)
    (instant : (instantOf o₁.datum.date).isSome = true
      ∧ instantOf o₁.datum.date = instantOf o₂.datum.date) :
    refusalOf (stepFn p ev b (.mint [o₁])) = refusalOf (stepFn p ev b (.mint [o₂])) ∧
    refusalOf (stepFn p ev b (.update r o₁)) = refusalOf (stepFn p ev b (.update r o₂)) := by
  obtain ⟨k1, k2, k3, k4, k5, k6, k7⟩ := same
  have ws := signed
  obtain ⟨hs, hi⟩ := instant
  have hp1 : (parseDt o₁.datum.date).isSome = true := by
    unfold instantOf at hs
    cases hp : parseDt o₁.datum.date <;> simp_all
  have hp2 : (parseDt o₂.datum.date).isSome = true := by
    have h2 : (instantOf o₂.datum.date).isSome = true := hi ▸ hs
    unfold instantOf at h2
    cases hp : parseDt o₂.datum.date <;> simp_all
  have n1 : (parseDt o₁.datum.date).isNone = false := by
    cases hp : parseDt o₁.datum.date <;> simp_all
  have n2 : (parseDt o₂.datum.date).isNone = false := by
    cases hp : parseDt o₂.datum.date <;> simp_all
  have hauth : ∀ kind, authRefusal ev kind o₁.datum = authRefusal ev kind o₂.datum := by
    intro kind
    unfold authRefusal
    rw [k5, k7, ws]
  have hout : outRefusal p ev o₁ = outRefusal p ev o₂ := by
    unfold outRefusal
    rw [k1, k2, k3, k4, k5, n1, n2, hauth o₂.kind]
  have hupd : ∀ e, updateRefusal ev e o₁ = updateRefusal ev e o₂ := by
    intro e
    have hnew : newerThan e.datum.date o₁.datum.date = newerThan e.datum.date o₂.datum.date := by
      unfold newerThan
      rw [hi]
    unfold updateRefusal
    rw [k1, k5, k7, k2, k3, k4, n1, n2, hauth e.kind, hnew]
  constructor
  · rw [refusalOf_mint_single, refusalOf_mint_single, hout]
  · rw [refusalOf_update, refusalOf_update]
    cases b.get r with
    | none => rfl
    | some e => exact hupd e

/-! ### Burning (R3) -/

/-- Given a burn, when it is accepted, then it names a live address entry, the board token
is burned, the transaction carries the signature of the entry's writer key, the
transaction's treasury donation is half of the entry's deposit, the writer's half is the
other half and is paid to the writer key, and the entry is gone (R3). -/
theorem burn_accepted_exactly_when_the_writer_key_signs_and_the_split_is_even
    (p : Params) (ev : Evidence) (b b' : Board) (r : EntryId) (bu : Burn) :
    stepFn p ev b (.burn r bu) = .ok b' ↔
      ∃ e, b.get r = some e ∧ e.kind = .address ∧ bu.tokenBurned = true
        ∧ ev.txSigned e.datum.writer = true
        ∧ bu.donation = e.deposit / 2 ∧ bu.toWriter = e.deposit / 2
        ∧ bu.destination = e.datum.writer ∧ b' = b.remove r := by
  rw [burn_ok_iff]
  constructor
  · rintro ⟨e, hg, hu, hb⟩
    obtain ⟨a1, a2, a3, a4, a5, a6⟩ := (burnRefusal_none_iff ev e bu).1 hu
    exact ⟨e, hg, a1, a2, a3, a4, a5, a6, hb⟩
  · rintro ⟨e, hg, a1, a2, a3, a4, a5, a6, hb⟩
    exact ⟨e, hg, (burnRefusal_none_iff ev e bu).2 ⟨a1, a2, a3, a4, a5, a6⟩, hb⟩

/-- Given an accepted burn of an entry, when the payments are read, then the treasury
donation and the payment to the writer key are each half of the entry's deposit (invariant
"burn splits the deposit"; R3). -/
theorem burn_splits_the_deposit_in_half (p : Params) (ev : Evidence)
    (b b' : Board) (r : EntryId) (bu : Burn)
    (h : stepFn p ev b (.burn r bu) = .ok b') :
    ∃ e, b.get r = some e ∧ bu.donation = e.deposit / 2 ∧ bu.toWriter = e.deposit / 2
      ∧ bu.destination = e.datum.writer := by
  obtain ⟨e, hg, hu, _⟩ := (burn_ok_iff p ev b b' r bu).1 h
  obtain ⟨_, _, _, a4, a5, a6⟩ := (burnRefusal_none_iff ev e bu).1 hu
  exact ⟨e, hg, a4, a5, a6⟩

/-- Given a reachable board and an accepted burn, when the donation and the payment to the
writer key are added, then they are exactly the deposit: nothing is kept back and nothing
is created (invariant "burn splits the deposit"; R3, R7). -/
theorem burn_pays_out_exactly_the_deposit (p : Params) (b : Board) (reach : Reach p b)
    (ev : Evidence) (b' : Board) (r : EntryId) (bu : Burn)
    (h : stepFn p ev b (.burn r bu) = .ok b') :
    bu.donation + bu.toWriter = p.deposit := by
  obtain ⟨e, hg, hu, _⟩ := (burn_ok_iff p ev b b' r bu).1 h
  obtain ⟨_, _, _, a4, a5, _⟩ := (burnRefusal_none_iff ev e bu).1 hu
  have hm := (get_some hg).1
  have hd := ((reach_good p b reach).1 e hm).2.2.1
  have he := p.deposit_even
  omega

/-- Given a burn that does not burn the board token, when it is made, then it is refused
`the board token is not burned`: the entry cannot be withdrawn while its token stays (R3). -/
theorem burn_that_keeps_the_token_refused (p : Params) (ev : Evidence) (b : Board)
    (r : EntryId) (bu : Burn) (e : Entry) (present : b.get r = some e)
    (address : e.kind = .address) (kept : bu.tokenBurned = false) :
    stepFn p ev b (.burn r bu) = .error .tokenKept := by
  have key : burnRefusal ev e bu = some .tokenKept := by
    unfold burnRefusal
    rw [if_neg (by rw [address]; simp), if_pos kept]
  exact burn_refused p ev b r bu e _ present key

/-- Given a burn of an address entry that burns the token and is signed by the entry's
writer key, whose treasury donation is not half of the deposit, when it is made, then it is
refused `treasury donation is not half the deposit`: the treasury half paid as an ordinary
output is no donation (story 11; invariant "burn splits the deposit"; R3). -/
theorem burn_with_the_donation_not_half_refused (p : Params) (ev : Evidence)
    (b : Board) (r : EntryId) (bu : Burn) (e : Entry) (present : b.get r = some e)
    (address : e.kind = .address) (burned : bu.tokenBurned = true)
    (signed : ev.txSigned e.datum.writer = true)
    (wrong : bu.donation ≠ e.deposit / 2) :
    stepFn p ev b (.burn r bu) = .error .donationNotHalf := by
  have key : burnRefusal ev e bu = some .donationNotHalf := by
    unfold burnRefusal
    rw [if_neg (by rw [address]; simp), if_neg (by simp [burned]), if_neg (by simp [signed]),
      if_pos wrong]
  exact burn_refused p ev b r bu e _ present key

/-- Given the same case with the right donation and a payment to the writer key that is not
half of the deposit, when the burn is made, then it is refused `writer is not paid half the
deposit` (story 11; invariant "burn splits the deposit"; R3). -/
theorem burn_paying_the_writer_other_than_half_refused (p : Params) (ev : Evidence)
    (b : Board) (r : EntryId) (bu : Burn) (e : Entry)
    (present : b.get r = some e) (address : e.kind = .address)
    (burned : bu.tokenBurned = true) (signed : ev.txSigned e.datum.writer = true)
    (donated : bu.donation = e.deposit / 2) (wrong : bu.toWriter ≠ e.deposit / 2) :
    stepFn p ev b (.burn r bu) = .error .writerNotPaidHalf := by
  have key : burnRefusal ev e bu = some .writerNotPaidHalf := by
    unfold burnRefusal
    rw [if_neg (by rw [address]; simp), if_neg (by simp [burned]), if_neg (by simp [signed]),
      if_neg (by simp [donated]), if_pos wrong]
  exact burn_refused p ev b r bu e _ present key

/-- Given a burn of an address entry that burns the token, is signed by the entry's writer
key and splits the deposit in halves, whose writer half is paid to a key other than the
writer key, when it is made, then it is refused `the writer's half is not paid to the writer
key`: the writer's half goes to the writer and to no one else (story 13; invariant "burn
splits the deposit"; R3). -/
theorem burn_paying_the_writer_half_elsewhere_refused (p : Params) (ev : Evidence)
    (b : Board) (r : EntryId) (bu : Burn) (e : Entry)
    (present : b.get r = some e) (address : e.kind = .address)
    (burned : bu.tokenBurned = true) (signed : ev.txSigned e.datum.writer = true)
    (donated : bu.donation = e.deposit / 2) (paid : bu.toWriter = e.deposit / 2)
    (elsewhere : bu.destination ≠ e.datum.writer) :
    stepFn p ev b (.burn r bu) = .error .writerHalfElsewhere := by
  have key : burnRefusal ev e bu = some .writerHalfElsewhere := by
    unfold burnRefusal
    rw [if_neg (by rw [address]; simp), if_neg (by simp [burned]), if_neg (by simp [signed]),
      if_neg (by simp [donated]), if_neg (by simp [paid]), if_pos elsewhere]
  exact burn_refused p ev b r bu e _ present key

/-- Given a burn of an address entry that burns the token whose writer key did not sign the
transaction, when it is made with any payments, then it is refused `the writer key did not
sign`: only the writer burns (story 11; invariant "only the writer burns"; R3). -/
theorem burn_by_someone_else_refused (p : Params) (ev : Evidence) (b : Board)
    (r : EntryId) (bu : Burn) (e : Entry) (present : b.get r = some e)
    (address : e.kind = .address) (burned : bu.tokenBurned = true)
    (unsigned : ev.txSigned e.datum.writer = false) :
    stepFn p ev b (.burn r bu) = .error .writerDidNotSign := by
  have key : burnRefusal ev e bu = some .writerDidNotSign := by
    unfold burnRefusal
    rw [if_neg (by rw [address]; simp), if_neg (by simp [burned]), if_pos unsigned]
  exact burn_refused p ev b r bu e _ present key

/-- Given two evidences that agree on the transaction's signatures, when a burn is made,
then the outcome is the same whatever the evidence says of witnesses: a burn reads nothing
but the signatures of the transaction (R3). -/
theorem burn_reads_only_the_transaction_signatures (p : Params) (ev ev' : Evidence)
    (b : Board) (r : EntryId) (bu : Burn)
    (transaction : ev.txSigned = ev'.txSigned) :
    stepFn p ev b (.burn r bu) = stepFn p ev' b (.burn r bu) := by
  have hb : ∀ e, burnRefusal ev e bu = burnRefusal ev' e bu := by
    intro e
    unfold burnRefusal
    rw [transaction]
  simp only [stepFn, hb]

/-- Given a burn of a witness record, when it is made with any observation, then the step is
refused `burn of a witness record is open`: the question of who may burn it is not decided
(R3, R6). -/
theorem burn_of_a_witness_record_refused (p : Params) (ev : Evidence)
    (b : Board) (r : EntryId) (bu : Burn) (e : Entry)
    (present : b.get r = some e) (record : e.kind = .witnessRecord) :
    stepFn p ev b (.burn r bu) = .error .witnessRecordBurnOpen := by
  have key : burnRefusal ev e bu = some .witnessRecordBurnOpen := by
    unfold burnRefusal
    rw [if_pos record]
  exact burn_refused p ev b r bu e _ present key

/-- Given an identity that is not live, when a burn names it, then the step is refused `no
such entry` (R3). -/
theorem burn_of_a_missing_entry_refused (p : Params) (ev : Evidence) (b : Board)
    (r : EntryId) (bu : Burn) (h : b.get r = none) :
    stepFn p ev b (.burn r bu) = .error .noSuchEntry := by
  simp [stepFn, h]

/-- Given an accepted burn, when the board is read, then the entry is gone (R3). -/
theorem burned_entry_is_gone (p : Params) (ev : Evidence) (b b' : Board)
    (r : EntryId) (bu : Burn) (h : stepFn p ev b (.burn r bu) = .ok b') : b'.get r = none := by
  obtain ⟨e, hg, hu, rfl⟩ := (burn_ok_iff p ev b b' r bu).1 h
  unfold Board.get Board.remove
  apply List.find?_eq_none.2
  intro x hx
  have := (List.mem_filter.1 hx).2
  simpa using this

/-! ### Other entries and instants (R4) -/

/-- Given an accepted step, when an entry the step does not name is read, then it is on the
board after exactly when it was before, identical: a step changes the entries it names and
no others (invariant "other entries untouched"; R4). -/
theorem other_entries_untouched (p : Params) (ev : Evidence) (b b' : Board)
    (a : Action) (h : stepFn p ev b a = .ok b') (e : Entry) (other : e.ref ∉ touched b a) :
    e ∈ b'.entries ↔ e ∈ b.entries := by
  exact frame p ev b b' a h e other

/-- Given a reachable board and a run of accepted steps, when an entry is live at the start
and an entry of its identity is live at the end, then the date of the end entry is the same
text or a strictly later instant: an instant never goes down, and strictly increases on
every update (invariant "instant never decreases"; R2). -/
theorem instant_never_decreases_along_a_run (p : Params) (b b' : Board)
    (reach : Reach p b) (as : List (Evidence × Action)) (run : Run p b as b')
    (e : Entry) (live : e ∈ b.entries) (e' : Entry) (later : e' ∈ b'.entries)
    (same : e'.ref = e.ref) : Climb e.datum.date e'.datum.date := by
  exact run_climb p b b' as run (reach_good p b reach) e live e' later same

/-! ### Inversions -/

/-- Every accepted step is a guarded case: a mint of at least one output each of which
passes, an update of a live entry that passes every check, or a burn of a live address
entry that burns its token, is signed by the entry's writer key, splits the deposit in
halves and pays the writer's half to the writer key. -/
theorem every_accepted_step_is_a_guarded_case (p : Params) (ev : Evidence)
    (b b' : Board) (a : Action) (h : stepFn p ev b a = .ok b') :
    (∃ outs, a = .mint outs ∧ outs ≠ [] ∧ (∀ o ∈ outs, outRefusal p ev o = none)
        ∧ b' = b.addAll outs) ∨
    (∃ r o e c n, a = .update r o ∧ b.get r = some e ∧ updateRefusal ev e o = none
        ∧ instantOf e.datum.date = some c ∧ instantOf o.datum.date = some n ∧ c < n
        ∧ b' = b.replace r o.datum) ∨
    (∃ r bu e, a = .burn r bu ∧ b.get r = some e ∧ e.kind = .address ∧ bu.tokenBurned = true
        ∧ ev.txSigned e.datum.writer = true ∧ bu.donation = e.deposit / 2
        ∧ bu.toWriter = e.deposit / 2 ∧ bu.destination = e.datum.writer
        ∧ b' = b.remove r) := by
  cases a with
  | mint outs =>
    obtain ⟨hne, hall, hb⟩ := (mint_ok_iff p ev b b' outs).1 h
    exact Or.inl ⟨outs, rfl, hne, hall, hb⟩
  | update r o =>
    obtain ⟨e, hg, hu, hb⟩ := (update_ok_iff p ev b b' r o).1 h
    have hn := ((updateRefusal_none_iff ev e o).1 hu).2.2.2.2.2.2.2.2
    obtain ⟨c, n, hc, hn', hlt⟩ := (newerThan_iff _ _).1 hn
    exact Or.inr (Or.inl ⟨r, o, e, c, n, rfl, hg, hu, hc, hn', hlt, hb⟩)
  | burn r bu =>
    obtain ⟨e, hg, hu, hb⟩ := (burn_ok_iff p ev b b' r bu).1 h
    obtain ⟨a1, a2, a3, a4, a5, a6⟩ := (burnRefusal_none_iff ev e bu).1 hu
    exact Or.inr (Or.inr ⟨r, bu, e, rfl, hg, a1, a2, a3, a4, a5, a6, hb⟩)

/-- Every refusal is reached: for each of the named refusals there are parameters, evidence,
a reachable board and a step refused with exactly that name. -/
theorem every_refusal_name_is_reachable :
    ∀ why : Refusal, ∃ (p : Params) (ev : Evidence) (b : Board) (a : Action),
      Reach p b ∧ refusalOf (stepFn p ev b a) = some why := by
  open Examples in
  intro why
  cases why
  · exact ⟨pOff, ev0, b0, .mint [oWitness], reach_b0 _, by decide⟩
  · exact ⟨pOn, ev0, b0, .mint [{ oGood with name := "ZZZZ01" }], reach_b0 _, by decide⟩
  · exact ⟨pOn, ev0, b0, .mint [{ oGood with datum := { d0 with date := "x" } }],
      reach_b0 _, by decide⟩
  · exact ⟨pOn, ev0, b0, .mint [{ oGood with paid := 1 }], reach_b0 _, by decide⟩
  · exact ⟨pOn, ev0, b0, .mint [{ oGood with atBoard := false }], reach_b0 _, by decide⟩
  · exact ⟨pOn, evNone, b0, .mint [oGood], reach_b0 _, by decide⟩
  · exact ⟨pOn, ev0, b0, .mint [{ oWitness with datum := { oWitness.datum with writer := "EBBB" } }],
      reach_b0 _, by decide⟩
  · exact ⟨pOn, evNone, b0, .mint [oWitness], reach_b0 _, by decide⟩
  · exact ⟨pOn, ev0, b0, .mint [], reach_b0 _, by decide⟩
  · exact ⟨pOn, ev0, b0, .update 0 oGood, reach_b0 _, by decide⟩
  · exact ⟨pOn, ev0, b1, .update 0 { oGood with kind := .witnessRecord }, reach_b1, by decide⟩
  · exact ⟨pOn, ev0, b1, .update 0 { oGood with name := "EAAA02" }, reach_b1, by decide⟩
  · exact ⟨pOn, ev0, b1, .update 0 { oGood with datum := { d0 with target := "EXXX" } },
      reach_b1, by decide⟩
  · exact ⟨pOn, ev0, b1, .update 0 { oGood with datum := { d0 with writer := "other" } },
      reach_b1, by decide⟩
  · exact ⟨pOn, ev0, b1, .update 0 { oGood with paid := 5 }, reach_b1, by decide⟩
  · exact ⟨pOn, ev0, b1, .update 0 oGood, reach_b1, by decide⟩
  · exact ⟨pOn, ev0, b2, .burn 0 ⟨true, 1000000, 1000000, "ck"⟩, reach_b2, by decide⟩
  · exact ⟨pOn, ev0, b1, .burn 0 ⟨false, 1000000, 1000000, "ck"⟩, reach_b1, by decide⟩
  · exact ⟨pOn, ev0, b1, .burn 0 ⟨true, 0, 1000000, "ck"⟩, reach_b1, by decide⟩
  · exact ⟨pOn, ev0, b1, .burn 0 ⟨true, 1000000, 0, "ck"⟩, reach_b1, by decide⟩
  · exact ⟨pOn, ev0, b1, .burn 0 ⟨true, 1000000, 1000000, "other"⟩, reach_b1, by decide⟩

/-- Refusal names are distinct, so a refusal is told apart by its name (R6). -/
theorem refusal_names_are_distinct (x y : Refusal) (h : x.name = y.name) : x = y := by
  cases x <;> cases y <;> first | rfl | (exfalso; revert h; decide)

/-- An output is refused by the first failing check in the order switch, token prefix, date,
deposit, board address, writer. -/
theorem output_refusal_follows_guard_order (p : Params) (ev : Evidence) (o : Out) :
    (o.kind = .witnessRecord → p.witnessRecords = false →
      outRefusal p ev o = some .witnessRecordsOff) ∧
    ((o.kind = .witnessRecord → p.witnessRecords = true) →
      hasPrefix o.name (p.prefixOf o.datum.target) = false →
      outRefusal p ev o = some .wrongTokenPrefix) ∧
    ((o.kind = .witnessRecord → p.witnessRecords = true) →
      hasPrefix o.name (p.prefixOf o.datum.target) = true → parseDt o.datum.date = none →
      outRefusal p ev o = some .malformedDate) ∧
    ((o.kind = .witnessRecord → p.witnessRecords = true) →
      hasPrefix o.name (p.prefixOf o.datum.target) = true →
      (parseDt o.datum.date).isSome = true → o.paid ≠ p.deposit →
      outRefusal p ev o = some .depositNotPaid) := by
  exact ⟨fun hk hw => outRefusal_of_switch p ev o hk hw,
    fun s w => outRefusal_of_prefix p ev o s w,
    fun s pr d => outRefusal_of_date p ev o s pr d,
    fun s pr d u => outRefusal_of_deposit p ev o s pr d u⟩

end CardanoKeri.OobiBoard

#print axioms CardanoKeri.OobiBoard.unix_epoch_is_719528_days
#print axioms CardanoKeri.OobiBoard.text_order_is_instant_order_at_utc
#print axioms CardanoKeri.OobiBoard.instant_never_decreases_along_a_run
#print axioms CardanoKeri.OobiBoard.every_refusal_name_is_reachable
#print axioms CardanoKeri.OobiBoard.outcome_depends_on_the_instant_only
