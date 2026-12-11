import CardanoKeri.OobiBoardCalendar
import CardanoKeri.OobiBoardSupport

/-! Guarantees of the OOBI board (`CardanoKeri.OobiBoard`), one theorem per invariant row of
`specs/722-oobi-board/spec.md`, then the inversions. Each comment is a story: Given, When,
Then. Requirement ids R1 to R7 are those of the specification. Every guarantee is stated for
every parameter record `p` (R7): every writer rule, every deposit, both values of the
witness-record switch and every prefix function. The ledger of single-guard mutants is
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

/-- Given a parameter record, a view, a kind and a datum, when the writer is checked, then
there is no refusal exactly when the datum is authenticated under the selected rule: a
witness record about its own witness carries that witness's signature; an address entry
carries, under the introduction rule, signatures of the keys of its writer's live checkpoint
that satisfy the checkpoint's threshold, and under the named-key rule, the signature of the
key it names (R1, R2, R3, R7). -/
theorem writer_is_authenticated_exactly_when_the_selected_rule_accepts
    (p : Params) (ev : Evidence) (v : View) (kind : Kind) (d : Datum) :
    authRefusal p ev v kind d = none ↔ Authenticated p ev v kind d := by
  exact authRefusal_none_iff p ev v kind d

/-- Given a live checkpoint of two keys with a count threshold of two, when a datum names its
writer, then a signature of one key is refused `signers do not satisfy the checkpoint's
threshold` and the signatures of both are accepted (R1, R2, R3, R7). -/
theorem one_key_of_a_two_of_two_checkpoint_is_refused :
    authRefusal (exampleParams .introduction false)
        (Evidence.ofTables [(1, exampleDatum "EAAA" "EAAA" exampleDate)] [] [] [])
        [("EAAA", ⟨[1, 2], .count 2, true⟩)] .address (exampleDatum "EAAA" "EAAA" exampleDate)
      = some .belowThreshold ∧
    authRefusal (exampleParams .introduction false)
        (Evidence.ofTables [(1, exampleDatum "EAAA" "EAAA" exampleDate),
          (2, exampleDatum "EAAA" "EAAA" exampleDate)] [] [] [])
        [("EAAA", ⟨[1, 2], .count 2, true⟩)] .address (exampleDatum "EAAA" "EAAA" exampleDate)
      = none := by
  decide

/-- Given a live checkpoint of two keys weighted one and one half, when a datum names its
writer, then the signature of the first key alone is accepted and the signature of the
second key alone is refused: the threshold counts weights, not signatures (R1, R2, R3, R7). -/
theorem the_heavy_key_of_a_weighted_checkpoint_speaks_for_it_and_the_light_key_does_not :
    authRefusal (exampleParams .introduction false)
        (Evidence.ofTables [(1, exampleDatum "EAAA" "EAAA" exampleDate)] [] [] [])
        [("EAAA", ⟨[1, 2], .weighted [[.key ⟨1, 1⟩, .key ⟨1, 2⟩]], true⟩)] .address
        (exampleDatum "EAAA" "EAAA" exampleDate) = none ∧
    authRefusal (exampleParams .introduction false)
        (Evidence.ofTables [(2, exampleDatum "EAAA" "EAAA" exampleDate)] [] [] [])
        [("EAAA", ⟨[1, 2], .weighted [[.key ⟨1, 1⟩, .key ⟨1, 2⟩]], true⟩)] .address
        (exampleDatum "EAAA" "EAAA" exampleDate) = some .belowThreshold := by
  decide

/-- Given the introduction rule and a live checkpoint, when the keys whose signature is
present do not satisfy its threshold, then a datum that names the writer is refused
`signers do not satisfy the checkpoint's threshold` (R1, R2, R3, R7). -/
theorem signers_that_do_not_satisfy_the_threshold_refused (p : Params)
    (rule : p.rule = .introduction) (ev : Evidence) (v : View) (d : Datum) (c : Checkpoint)
    (present : v.get d.writer = some c) (live : c.live = true)
    (few : c.threshold.satisfied c.keys (c.keys.filter (fun k => ev.verifies k d)) = false) :
    authRefusal p ev v .address d = some .belowThreshold := by
  unfold authRefusal
  rw [rule]
  simp only [introductionRefusal, present, live]
  have : c.met (fun k => ev.verifies k d) = false := few
  simp [this]

/-! ### Entries found, written and kept (R1, R2, R3, R7) -/

/-- Given a reachable world, when an entry is read, then its token name starts with the
prefix of its datum's target (invariant "entry found by its target"; R1). -/
theorem reachable_entry_found_by_its_target (p : Params) (w : World) (reach : Reach p w)
    (e : Entry) (h : e ∈ w.board.entries) :
    hasPrefix e.name (p.prefixOf e.datum.target) = true := by
  exact ((reach_good p w reach).1 e h).1

/-- Given a reachable world, when an entry is read, then its date is well formed
(invariant "malformed date refused"; R1, R2). -/
theorem reachable_entry_date_is_well_formed (p : Params) (w : World) (reach : Reach p w)
    (e : Entry) (h : e ∈ w.board.entries) :
    (parseDt e.datum.date).isSome = true := by
  exact ((reach_good p w reach).1 e h).2.1

/-- Given a reachable world, when an entry is read, then it holds the deposit (invariant
"deposit kept while the entry lives"; R1, R2). -/
theorem reachable_entry_holds_the_deposit (p : Params) (w : World) (reach : Reach p w)
    (e : Entry) (h : e ∈ w.board.entries) : e.deposit = p.deposit := by
  exact ((reach_good p w reach).1 e h).2.2.1

/-- Given a reachable world, when its entries are listed, then no identity appears twice and
every identity is below the next one to give: two entries are never confused, whatever their
token names, targets and writers. -/
theorem reachable_entries_have_distinct_identities (p : Params) (w : World)
    (reach : Reach p w) :
    (w.board.entries.map (·.ref)).Nodup ∧ ∀ e ∈ w.board.entries, e.ref < w.board.next := by
  exact ⟨(reach_good p w reach).2.1, (reach_good p w reach).2.2⟩

/-- Given a reachable world, when an entry is a witness record, then the witness-record
switch is on and the record is about its own witness (R7). -/
theorem reachable_witness_record_only_when_switched_on (p : Params) (w : World)
    (reach : Reach p w) (e : Entry) (h : e ∈ w.board.entries) (kind : e.kind = .witnessRecord) :
    p.witnessRecords = true ∧ e.datum.target = e.datum.writer := by
  exact ((reach_good p w reach).1 e h).2.2.2 kind

/-- Given an accepted step, when the writers it names are read, then each is authenticated
for its datum under the selected rule: every minted output, the recreated output of an
update (checked as the entry's kind), and the withdrawal of a burned entry (invariant "entry
written by its writer"; R1, R2, R3). -/
theorem accepted_step_names_an_authenticated_writer (p : Params) (ev : Evidence) (v : View)
    (b b' : Board) (a : Action) (h : stepFn p ev v b a = .ok b') :
    match a with
    | .mint outs => ∀ o ∈ outs, Authenticated p ev v o.kind o.datum
    | .update r o => ∃ e, b.get r = some e ∧ Authenticated p ev v e.kind o.datum
    | .burn r bu => ∃ e, b.get r = some e ∧ BurnAuthorized p ev v e bu.destination := by
  cases a with
  | mint outs =>
    obtain ⟨_, hall, _⟩ := (mint_ok_iff p ev v b b' outs).1 h
    intro o ho
    exact ((outRefusal_none_iff p ev v o).1 (hall o ho)).2.2.2.2.2
  | update r o =>
    obtain ⟨e, hg, hu, _⟩ := (update_ok_iff p ev v b b' r o).1 h
    exact ⟨e, hg, ((updateRefusal_none_iff p ev v e o).1 hu).2.2.2.2.2.2.2.2.1⟩
  | burn r bu =>
    obtain ⟨e, hg, hu, _⟩ := (burn_ok_iff p ev v b b' r bu).1 h
    exact ⟨e, hg, ((burnRefusal_none_iff p ev v e bu).1 hu).2.2.1⟩

/-! ### Minting (R1) -/

/-- Given outputs, when they are minted, then the step is accepted exactly when there is at
least one and every output passes its checks, and the board gains them (R1). -/
theorem mint_accepted_exactly_when_every_output_is_valid (p : Params) (ev : Evidence)
    (v : View) (b b' : Board) (outs : List Out) :
    stepFn p ev v b (.mint outs) = .ok b' ↔
      outs ≠ [] ∧ (∀ o ∈ outs, outRefusal p ev v o = none) ∧ b' = b.addAll outs := by
  exact mint_ok_iff p ev v b b' outs

/-- Given an output, when it is checked, then it has no refusal exactly when it is a witness
record only with the switch on, its token name starts with its target's prefix, its date is
well formed, it pays the deposit, it sits at the board address and its writer is
authenticated (R1). -/
theorem output_is_valid_exactly_when_every_check_holds (p : Params) (ev : Evidence)
    (v : View) (o : Out) :
    outRefusal p ev v o = none ↔
      (o.kind = .witnessRecord → p.witnessRecords = true)
      ∧ hasPrefix o.name (p.prefixOf o.datum.target) = true
      ∧ (parseDt o.datum.date).isSome = true
      ∧ o.paid = p.deposit ∧ o.atBoard = true
      ∧ Authenticated p ev v o.kind o.datum := by
  exact outRefusal_none_iff p ev v o

/-- Given an accepted mint, when the board is read, then it has the entries it had and, after
them, one entry per output under consecutive new identities, and the next identity moves
past them (R1, R4). -/
theorem mint_adds_exactly_its_outputs (b : Board) (outs : List Out) :
    (b.addAll outs).entries = b.entries ++ Board.fresh b.next outs
      ∧ (b.addAll outs).next = b.next + outs.length := by
  exact addAll_entries b outs

/-- Given several outputs of which one is refused, when they are minted in one step, then
the step is refused and the board is the one it was: all or nothing (R1). -/
theorem mint_is_all_or_nothing (p : Params) (ev : Evidence) (v : View) (b : Board)
    (outs : List Out) (o : Out) (member : o ∈ outs) (why : Refusal)
    (refused : outRefusal p ev v o = some why) :
    ∃ why', stepFn p ev v b (.mint outs) = .error why' := by
  cases hs : stepFn p ev v b (.mint outs) with
  | error why' => exact ⟨why', rfl⟩
  | ok b' =>
    exfalso
    obtain ⟨_, hall, _⟩ := (mint_ok_iff p ev v b b' outs).1 hs
    have := hall o member
    rw [refused] at this
    cases this

/-- Given no output, when a mint is made, then it is refused `nothing to mint` (R1, R6). -/
theorem mint_of_nothing_refused (p : Params) (ev : Evidence) (v : View) (b : Board) :
    stepFn p ev v b (.mint []) = .error .emptyMint := by
  simp [stepFn]

/-- Given an output whose token name does not start with its target's prefix, when it is
minted, then the step is refused `token name does not start with the target prefix`
(story 8; R1). -/
theorem mint_with_wrong_token_prefix_refused (p : Params) (ev : Evidence) (v : View)
    (b : Board) (o : Out) (switch : o.kind = .witnessRecord → p.witnessRecords = true)
    (wrong : hasPrefix o.name (p.prefixOf o.datum.target) = false) :
    stepFn p ev v b (.mint [o]) = .error .wrongTokenPrefix := by
  exact mint_single_refused p ev v b o _ (outRefusal_of_prefix p ev v o switch wrong)

/-- Given an output with the right prefix whose date has no parse, when it is minted, then
the step is refused `malformed date` (story 15, invariant "malformed date refused"; R1). -/
theorem mint_with_malformed_date_refused (p : Params) (ev : Evidence) (v : View)
    (b : Board) (o : Out) (switch : o.kind = .witnessRecord → p.witnessRecords = true)
    (prefixed : hasPrefix o.name (p.prefixOf o.datum.target) = true)
    (malformed : parseDt o.datum.date = none) :
    stepFn p ev v b (.mint [o]) = .error .malformedDate := by
  exact mint_single_refused p ev v b o _ (outRefusal_of_date p ev v o switch prefixed malformed)

/-- Given a well-formed output that does not pay the deposit, when it is minted, then the
step is refused `deposit not paid` (story 9, invariant "deposit kept while the entry
lives"; R1). -/
theorem mint_without_the_deposit_refused (p : Params) (ev : Evidence) (v : View)
    (b : Board) (o : Out) (switch : o.kind = .witnessRecord → p.witnessRecords = true)
    (prefixed : hasPrefix o.name (p.prefixOf o.datum.target) = true)
    (dated : (parseDt o.datum.date).isSome = true) (unpaid : o.paid ≠ p.deposit) :
    stepFn p ev v b (.mint [o]) = .error .depositNotPaid := by
  exact mint_single_refused p ev v b o _ (outRefusal_of_deposit p ev v o switch prefixed dated unpaid)

/-- Given a well-formed output that pays the deposit but sits elsewhere than at the board
address, when it is minted, then the step is refused `output not at the board address`
(R1). -/
theorem mint_off_the_board_address_refused (p : Params) (ev : Evidence) (v : View)
    (b : Board) (o : Out) (switch : o.kind = .witnessRecord → p.witnessRecords = true)
    (prefixed : hasPrefix o.name (p.prefixOf o.datum.target) = true)
    (dated : (parseDt o.datum.date).isSome = true) (paid : o.paid = p.deposit)
    (elsewhere : o.atBoard = false) :
    stepFn p ev v b (.mint [o]) = .error .notAtBoard := by
  exact mint_single_refused p ev v b o _
    (outRefusal_of_board p ev v o switch prefixed dated paid elsewhere)

/-- Given a well-formed output at the board address that pays the deposit and whose writer
is refused by the selected rule, when it is minted, then the step is refused with that
name: nobody mints for a writer it cannot speak as (invariant "entry written by its
writer"; R1). -/
theorem mint_by_an_unauthenticated_writer_refused (p : Params) (ev : Evidence) (v : View)
    (b : Board) (o : Out) (switch : o.kind = .witnessRecord → p.witnessRecords = true)
    (prefixed : hasPrefix o.name (p.prefixOf o.datum.target) = true)
    (dated : (parseDt o.datum.date).isSome = true) (paid : o.paid = p.deposit)
    (atBoard : o.atBoard = true) (why : Refusal)
    (refused : authRefusal p ev v o.kind o.datum = some why) :
    stepFn p ev v b (.mint [o]) = .error why := by
  exact mint_single_refused p ev v b o _
    (outRefusal_of_auth p ev v o switch prefixed dated paid atBoard why refused)

/-- Given a witness record while the switch is off, when it is minted, then the step is
refused `witness records are off` (R7). -/
theorem witness_record_refused_when_switched_off (p : Params) (ev : Evidence) (v : View)
    (b : Board) (o : Out) (kind : o.kind = .witnessRecord) (off : p.witnessRecords = false) :
    stepFn p ev v b (.mint [o]) = .error .witnessRecordsOff := by
  exact mint_single_refused p ev v b o _ (outRefusal_of_switch p ev v o kind off)

/-- Given a witness record about its own witness, with the switch on and every other
check passed, when anyone posts it, then it is accepted whatever the writer rule, whatever
the view and whoever signed the transaction: the witness's own signature is the only
authority (story 14; R7). -/
theorem anyone_posts_a_signed_witness_record (p : Params) (ev : Evidence) (v : View)
    (b : Board) (o : Out) (kind : o.kind = .witnessRecord) (on : p.witnessRecords = true)
    (own : o.datum.target = o.datum.writer) (signed : ev.witnessSigned o.datum = true)
    (prefixed : hasPrefix o.name (p.prefixOf o.datum.target) = true)
    (dated : (parseDt o.datum.date).isSome = true) (paid : o.paid = p.deposit)
    (atBoard : o.atBoard = true) :
    stepFn p ev v b (.mint [o]) = .ok (b.addAll [o]) := by
  refine (mint_ok_iff p ev v b _ [o]).2 ⟨by simp, ?_, rfl⟩
  intro o' ho'
  have : o' = o := by simpa using ho'
  subst this
  refine (outRefusal_none_iff p ev v o').2 ⟨fun _ => on, prefixed, dated, paid, atBoard, ?_⟩
  exact Or.inl ⟨kind, own, signed⟩

/-- Given a reachable world and two outputs for one target and one writer under one token
name, when they are minted in one step, then both entries live side by side under two
identities: the board does not keep one entry per key (story 12; R1, R4). -/
theorem two_entries_for_one_pair_live_side_by_side (p : Params) (w : World)
    (reach : Reach p w) (ev : Evidence) (b' : Board) (o₁ o₂ : Out)
    (same : o₁.name = o₂.name ∧ o₁.datum.target = o₂.datum.target
      ∧ o₁.datum.writer = o₂.datum.writer)
    (h : stepFn p ev w.view w.board (.mint [o₁, o₂]) = .ok b') :
    ∃ e₁ e₂, b'.get w.board.next = some e₁ ∧ b'.get (w.board.next + 1) = some e₂
      ∧ e₁.ref ≠ e₂.ref ∧ e₁.name = e₂.name ∧ e₁.datum.target = e₂.datum.target
      ∧ e₁.datum.writer = e₂.datum.writer ∧ e₁.datum = o₁.datum ∧ e₂.datum = o₂.datum := by
  obtain ⟨_, _, rfl⟩ := (mint_ok_iff p ev w.view w.board b' [o₁, o₂]).1 h
  have g' := good_mint p ev w.view w.board _ [o₁, o₂] (reach_good p w reach) h
  obtain ⟨he, _⟩ := addAll_entries w.board [o₁, o₂]
  have m1 : (⟨w.board.next, o₁.kind, o₁.name, o₁.datum, o₁.paid⟩ : Entry)
      ∈ (w.board.addAll [o₁, o₂]).entries := by
    rw [he]; simp [Board.fresh]
  have m2 : (⟨w.board.next + 1, o₂.kind, o₂.name, o₂.datum, o₂.paid⟩ : Entry)
      ∈ (w.board.addAll [o₁, o₂]).entries := by
    rw [he]; simp [Board.fresh]
  exact ⟨_, _, get_of_mem m1 g'.2.1, get_of_mem m2 g'.2.1,
    show w.board.next ≠ w.board.next + 1 by omega, same.1, same.2.1, same.2.2, rfl, rfl⟩

/-! ### Updating (R2, R4, R5) -/

/-- Given an update, when it is checked, then it has no refusal exactly when the recreated
output keeps the entry's kind, token, target, writer and named key, has a well-formed date,
keeps the deposit, sits at the board address, has its writer authenticated and denotes a
strictly later instant (R2). -/
theorem update_is_valid_exactly_when_every_check_holds (p : Params) (ev : Evidence)
    (v : View) (e : Entry) (o : Out) :
    updateRefusal p ev v e o = none ↔
      o.kind = e.kind ∧ o.name = e.name ∧ o.datum.target = e.datum.target
      ∧ o.datum.writer = e.datum.writer ∧ o.datum.key = e.datum.key
      ∧ (parseDt o.datum.date).isSome = true ∧ o.paid = e.deposit ∧ o.atBoard = true
      ∧ Authenticated p ev v e.kind o.datum ∧ newerThan e.datum.date o.datum.date = true := by
  exact updateRefusal_none_iff p ev v e o

/-- Given an update, when it is accepted, then it names a live entry, passes every check and
replaces the entry's datum in place (R2). -/
theorem update_accepted_exactly_when_the_entry_is_live_and_every_check_holds
    (p : Params) (ev : Evidence) (v : View) (b b' : Board) (r : EntryId) (o : Out) :
    stepFn p ev v b (.update r o) = .ok b' ↔
      ∃ e, b.get r = some e ∧ updateRefusal p ev v e o = none ∧ b' = b.replace r o.datum := by
  exact update_ok_iff p ev v b b' r o

/-- Given an identity that is not live, when an update names it, then the step is refused
`no such entry` (R2). -/
theorem update_of_a_missing_entry_refused (p : Params) (ev : Evidence) (v : View) (b : Board)
    (r : EntryId) (o : Out) (h : b.get r = none) :
    stepFn p ev v b (.update r o) = .error .noSuchEntry := by
  simp [stepFn, h]

/-- Given an entry and a recreated output that keeps its kind, token, target, writer and
named key, pays its deposit, sits at the board address, has its writer authenticated and
whose instant is strictly later, when the writer updates, then the step is accepted and the
output's datum becomes the entry (invariant "later instant replaces"; R2). -/
theorem later_instant_replaces (p : Params) (ev : Evidence) (v : View) (b : Board)
    (r : EntryId) (o : Out) (e : Entry) (c n : Int) (present : b.get r = some e)
    (same : o.kind = e.kind ∧ o.name = e.name ∧ o.datum.target = e.datum.target
      ∧ o.datum.writer = e.datum.writer ∧ o.datum.key = e.datum.key)
    (paid : o.paid = e.deposit) (atBoard : o.atBoard = true)
    (writer : authRefusal p ev v e.kind o.datum = none)
    (hc : instantOf e.datum.date = some c) (hn : instantOf o.datum.date = some n)
    (later : c < n) :
    stepFn p ev v b (.update r o) = .ok (b.replace r o.datum) := by
  have hparse : (parseDt o.datum.date).isSome = true := by
    unfold instantOf at hn
    cases hp : parseDt o.datum.date <;> simp_all
  refine (update_ok_iff p ev v b _ r o).2 ⟨e, present, ?_, rfl⟩
  exact (updateRefusal_none_iff p ev v e o).2
    ⟨same.1, same.2.1, same.2.2.1, same.2.2.2.1, same.2.2.2.2, hparse, paid, atBoard,
      (authRefusal_none_iff p ev v e.kind o.datum).1 writer,
      (newerThan_iff _ _).2 ⟨c, n, hc, hn, later⟩⟩

/-- Given the same case with an instant that is earlier or the same, when the writer
updates, then the step is refused `not a later instant` (story 5, story 6, invariant
"older or same instant refused"; R2). -/
theorem older_or_same_instant_refused (p : Params) (ev : Evidence) (v : View) (b : Board)
    (r : EntryId) (o : Out) (e : Entry) (c n : Int) (present : b.get r = some e)
    (same : o.kind = e.kind ∧ o.name = e.name ∧ o.datum.target = e.datum.target
      ∧ o.datum.writer = e.datum.writer ∧ o.datum.key = e.datum.key)
    (paid : o.paid = e.deposit) (atBoard : o.atBoard = true)
    (writer : authRefusal p ev v e.kind o.datum = none)
    (hc : instantOf e.datum.date = some c) (hn : instantOf o.datum.date = some n)
    (notLater : n ≤ c) :
    stepFn p ev v b (.update r o) = .error .notNewer := by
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
  have h4 : ¬ (o.datum.writer ≠ e.datum.writer ∨ o.datum.key ≠ e.datum.key) := by
    simp [same.2.2.2.1, same.2.2.2.2]
  have h5 : ¬ ((parseDt o.datum.date).isNone = true) := by
    cases hp : parseDt o.datum.date <;> simp_all
  have h6 : ¬ (o.paid ≠ e.deposit) := by simp [paid]
  have h7 : ¬ (o.atBoard = false) := by simp [atBoard]
  have key : updateRefusal p ev v e o = some .notNewer := by
    unfold updateRefusal
    rw [if_neg h1, if_neg h2, if_neg h3, if_neg h4, if_neg h5, if_neg h6, if_neg h7, writer]
    simp [hnot]
  exact update_refused p ev v b r o e _ present key

/-- Given an entry and an update whose writer is refused by the selected rule, when the
update is made, then the step is refused with that name, whatever else the update changes
for the better: nobody updates another's entry (story 7; R2). -/
theorem update_by_an_unauthenticated_writer_refused (p : Params) (ev : Evidence)
    (v : View) (b : Board) (r : EntryId) (o : Out) (e : Entry) (present : b.get r = some e)
    (same : o.kind = e.kind ∧ o.name = e.name ∧ o.datum.target = e.datum.target
      ∧ o.datum.writer = e.datum.writer ∧ o.datum.key = e.datum.key)
    (dated : (parseDt o.datum.date).isSome = true)
    (paid : o.paid = e.deposit) (atBoard : o.atBoard = true) (why : Refusal)
    (refused : authRefusal p ev v e.kind o.datum = some why) :
    stepFn p ev v b (.update r o) = .error why := by
  have h1 : ¬ (o.kind ≠ e.kind) := by simp [same.1]
  have h2 : ¬ (o.name ≠ e.name) := by simp [same.2.1]
  have h3 : ¬ (o.datum.target ≠ e.datum.target) := by simp [same.2.2.1]
  have h4 : ¬ (o.datum.writer ≠ e.datum.writer ∨ o.datum.key ≠ e.datum.key) := by
    simp [same.2.2.2.1, same.2.2.2.2]
  have h5 : ¬ ((parseDt o.datum.date).isNone = true) := by
    cases hp : parseDt o.datum.date <;> simp_all
  have h6 : ¬ (o.paid ≠ e.deposit) := by simp [paid]
  have h7 : ¬ (o.atBoard = false) := by simp [atBoard]
  have key : updateRefusal p ev v e o = some why := by
    unfold updateRefusal
    rw [if_neg h1, if_neg h2, if_neg h3, if_neg h4, if_neg h5, if_neg h6, if_neg h7, refused]
  exact update_refused p ev v b r o e _ present key

/-- Given an update that changes the target, the writer or the named key, when it is made,
then it is refused `target changed` or `writer changed` (invariant "target and writer
fixed"; R2). -/
theorem update_cannot_change_target_or_writer (p : Params) (ev : Evidence) (v : View)
    (b : Board) (r : EntryId) (o : Out) (e : Entry) (present : b.get r = some e)
    (kind : o.kind = e.kind) (name : o.name = e.name)
    (changed : o.datum.target ≠ e.datum.target ∨ o.datum.writer ≠ e.datum.writer
      ∨ o.datum.key ≠ e.datum.key) :
    stepFn p ev v b (.update r o) = .error .targetChanged
      ∨ stepFn p ev v b (.update r o) = .error .writerChanged := by
  by_cases ht : o.datum.target ≠ e.datum.target
  · left
    have h1 : ¬ (o.kind ≠ e.kind) := by simp [kind]
    have h2 : ¬ (o.name ≠ e.name) := by simp [name]
    have key : updateRefusal p ev v e o = some .targetChanged := by
      unfold updateRefusal
      rw [if_neg h1, if_neg h2, if_pos ht]
    exact update_refused p ev v b r o e _ present key
  · right
    have h1 : ¬ (o.kind ≠ e.kind) := by simp [kind]
    have h2 : ¬ (o.name ≠ e.name) := by simp [name]
    have hw : o.datum.writer ≠ e.datum.writer ∨ o.datum.key ≠ e.datum.key := by
      rcases changed with h | h | h
      · exact absurd h ht
      · exact Or.inl h
      · exact Or.inr h
    have key : updateRefusal p ev v e o = some .writerChanged := by
      unfold updateRefusal
      rw [if_neg h1, if_neg h2, if_neg ht, if_pos hw]
    exact update_refused p ev v b r o e _ present key

/-- Given an accepted update, when its entry is read, then the entry has the same identity,
kind, token name, target, writer, named key and deposit as before, and a datum whose date
is a strictly later instant (invariants "target and writer fixed", "deposit kept while the
entry lives", "instant never decreases"; R2). -/
theorem accepted_update_keeps_what_is_fixed_and_moves_the_instant (p : Params)
    (ev : Evidence) (v : View) (b b' : Board) (r : EntryId) (o : Out)
    (h : stepFn p ev v b (.update r o) = .ok b') :
    ∃ e e' c n, b.get r = some e ∧ b'.get r = some e' ∧ e'.ref = e.ref ∧ e'.kind = e.kind
      ∧ e'.name = e.name ∧ e'.datum.target = e.datum.target ∧ e'.datum.writer = e.datum.writer
      ∧ e'.datum.key = e.datum.key ∧ e'.deposit = e.deposit
      ∧ instantOf e.datum.date = some c ∧ instantOf e'.datum.date = some n ∧ c < n := by
  obtain ⟨e, hg, hu, rfl⟩ := (update_ok_iff p ev v b b' r o).1 h
  obtain ⟨hk, hn, ht, hw, hky, _, hpaid, _, _, hnew⟩ := (updateRefusal_none_iff p ev v e o).1 hu
  obtain ⟨c, n, hc, hn', hlt⟩ := (newerThan_iff _ _).1 hnew
  refine ⟨e, { e with datum := o.datum }, c, n, hg, get_replace b r o.datum e hg, rfl, ?_, ?_,
    ?_, ?_, ?_, ?_, hc, hn', hlt⟩
  · rfl
  · rfl
  · exact ht
  · exact hw
  · exact hky
  · rfl

/-- Given two outputs that differ only in the text of the date, when both texts denote one
instant and the signatures verify alike, then minting and updating with either give the
same verdict and the same refusal name: the outcome depends on the instant only
(invariant "dates compared as instants"; R5). -/
theorem outcome_depends_on_the_instant_only (p : Params) (ev : Evidence) (v : View)
    (b : Board) (r : EntryId) (o₁ o₂ : Out)
    (same : o₁.kind = o₂.kind ∧ o₁.name = o₂.name ∧ o₁.paid = o₂.paid
      ∧ o₁.atBoard = o₂.atBoard ∧ o₁.datum.target = o₂.datum.target
      ∧ o₁.datum.oobi = o₂.datum.oobi ∧ o₁.datum.writer = o₂.datum.writer
      ∧ o₁.datum.key = o₂.datum.key)
    (signed : (∀ k, ev.verifies k o₁.datum = ev.verifies k o₂.datum)
      ∧ ev.witnessSigned o₁.datum = ev.witnessSigned o₂.datum)
    (instant : (instantOf o₁.datum.date).isSome = true
      ∧ instantOf o₁.datum.date = instantOf o₂.datum.date) :
    refusalOf (stepFn p ev v b (.mint [o₁])) = refusalOf (stepFn p ev v b (.mint [o₂])) ∧
    refusalOf (stepFn p ev v b (.update r o₁)) = refusalOf (stepFn p ev v b (.update r o₂)) := by
  obtain ⟨k1, k2, k3, k4, k5, k6, k7, k8⟩ := same
  obtain ⟨sg, ws⟩ := signed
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
  have hf : (fun k => ev.verifies k o₁.datum) = fun k => ev.verifies k o₂.datum := funext sg
  have hauth : ∀ kind, authRefusal p ev v kind o₁.datum = authRefusal p ev v kind o₂.datum := by
    intro kind
    unfold authRefusal introductionRefusal namedKeyRefusal
    rw [k5, k7, k8, ws, hf]
  have hout : outRefusal p ev v o₁ = outRefusal p ev v o₂ := by
    unfold outRefusal
    rw [k1, k2, k3, k4, k5, n1, n2, hauth o₂.kind]
  have hupd : ∀ e, updateRefusal p ev v e o₁ = updateRefusal p ev v e o₂ := by
    intro e
    have hnew : newerThan e.datum.date o₁.datum.date = newerThan e.datum.date o₂.datum.date := by
      unfold newerThan
      rw [hi]
    unfold updateRefusal
    rw [k1, k5, k7, k8, k2, k3, k4, n1, n2, hauth e.kind, hnew]
  constructor
  · rw [refusalOf_mint_single, refusalOf_mint_single, hout]
  · rw [refusalOf_update, refusalOf_update]
    cases b.get r with
    | none => rfl
    | some e => exact hupd e

/-! ### Burning (R3) -/

/-- Given a burn, when it is accepted, then it names a live address entry, the board token
is burned, the writer authorized the withdrawal of this entry, the transaction's treasury
donation is half of the entry's deposit, the writer is paid the other half, and the entry is
gone (R3). -/
theorem burn_accepted_exactly_when_the_writer_authorizes_and_the_split_is_even
    (p : Params) (ev : Evidence) (v : View) (b b' : Board) (r : EntryId) (bu : Burn) :
    stepFn p ev v b (.burn r bu) = .ok b' ↔
      ∃ e, b.get r = some e ∧ e.kind = .address ∧ bu.tokenBurned = true
        ∧ BurnAuthorized p ev v e bu.destination
        ∧ bu.donation = e.deposit / 2 ∧ bu.toWriter = e.deposit / 2 ∧ b' = b.remove r := by
  rw [burn_ok_iff]
  constructor
  · rintro ⟨e, hg, hu, hb⟩
    obtain ⟨a1, a2, a3, a4, a5⟩ := (burnRefusal_none_iff p ev v e bu).1 hu
    exact ⟨e, hg, a1, a2, a3, a4, a5, hb⟩
  · rintro ⟨e, hg, a1, a2, a3, a4, a5, hb⟩
    exact ⟨e, hg, (burnRefusal_none_iff p ev v e bu).2 ⟨a1, a2, a3, a4, a5⟩, hb⟩

/-- Given an accepted burn of an entry, when the payments are read, then the treasury
donation and the payment to the writer are each half of the entry's deposit (invariant
"burn splits the deposit"; R3). -/
theorem burn_splits_the_deposit_in_half (p : Params) (ev : Evidence) (v : View)
    (b b' : Board) (r : EntryId) (bu : Burn)
    (h : stepFn p ev v b (.burn r bu) = .ok b') :
    ∃ e, b.get r = some e ∧ bu.donation = e.deposit / 2 ∧ bu.toWriter = e.deposit / 2 := by
  obtain ⟨e, hg, hu, _⟩ := (burn_ok_iff p ev v b b' r bu).1 h
  obtain ⟨_, _, _, a4, a5⟩ := (burnRefusal_none_iff p ev v e bu).1 hu
  exact ⟨e, hg, a4, a5⟩

/-- Given a reachable world and an accepted burn, when the donation and the payment to the
writer are added, then they are exactly the deposit: nothing is kept back and nothing is
created (invariant "burn splits the deposit"; R3, R7). -/
theorem burn_pays_out_exactly_the_deposit (p : Params) (w : World) (reach : Reach p w)
    (ev : Evidence) (b' : Board) (r : EntryId) (bu : Burn)
    (h : stepFn p ev w.view w.board (.burn r bu) = .ok b') :
    bu.donation + bu.toWriter = p.deposit := by
  obtain ⟨e, hg, hu, _⟩ := (burn_ok_iff p ev w.view w.board b' r bu).1 h
  obtain ⟨_, _, _, a4, a5⟩ := (burnRefusal_none_iff p ev w.view e bu).1 hu
  have hm := (get_some hg).1
  have hd := ((reach_good p w reach).1 e hm).2.2.1
  have he := p.deposit_even
  omega

/-- Given a burn that does not burn the board token, when it is made, then it is refused
`the board token is not burned`: the entry cannot be withdrawn while its token stays (R3). -/
theorem burn_that_keeps_the_token_refused (p : Params) (ev : Evidence) (v : View) (b : Board)
    (r : EntryId) (bu : Burn) (e : Entry) (present : b.get r = some e)
    (address : e.kind = .address) (kept : bu.tokenBurned = false) :
    stepFn p ev v b (.burn r bu) = .error .tokenKept := by
  have key : burnRefusal p ev v e bu = some .tokenKept := by
    unfold burnRefusal
    rw [if_neg (by rw [address]; simp), if_pos kept]
  exact burn_refused p ev v b r bu e _ present key

/-- Given a burn of an address entry that burns the token, is authorized by the writer and
whose treasury donation is not half of the deposit, when it is made, then it is refused
`treasury donation is not half the deposit`: the treasury half paid as an ordinary output is
no donation (story 11; invariant "burn splits the deposit"; R3). -/
theorem burn_with_the_donation_not_half_refused (p : Params) (ev : Evidence) (v : View)
    (b : Board) (r : EntryId) (bu : Burn) (e : Entry) (present : b.get r = some e)
    (address : e.kind = .address) (burned : bu.tokenBurned = true)
    (writer : burnAuthRefusal p ev v e bu.destination = none)
    (wrong : bu.donation ≠ e.deposit / 2) :
    stepFn p ev v b (.burn r bu) = .error .donationNotHalf := by
  have key : burnRefusal p ev v e bu = some .donationNotHalf := by
    unfold burnRefusal
    rw [if_neg (by rw [address]; simp), if_neg (by simp [burned]), writer]
    simp [wrong]
  exact burn_refused p ev v b r bu e _ present key

/-- Given the same case with the right donation and a payment to the writer that is not half
of the deposit, when the burn is made, then it is refused `writer is not paid half the
deposit` (story 11; invariant "burn splits the deposit"; R3). -/
theorem burn_paying_the_writer_other_than_half_refused (p : Params) (ev : Evidence)
    (v : View) (b : Board) (r : EntryId) (bu : Burn) (e : Entry)
    (present : b.get r = some e) (address : e.kind = .address)
    (burned : bu.tokenBurned = true) (writer : burnAuthRefusal p ev v e bu.destination = none)
    (donated : bu.donation = e.deposit / 2) (wrong : bu.toWriter ≠ e.deposit / 2) :
    stepFn p ev v b (.burn r bu) = .error .writerNotPaidHalf := by
  have key : burnRefusal p ev v e bu = some .writerNotPaidHalf := by
    unfold burnRefusal
    rw [if_neg (by rw [address]; simp), if_neg (by simp [burned]), writer]
    simp [donated, wrong]
  exact burn_refused p ev v b r bu e _ present key

/-- Given a burn of an address entry that burns the token whose writer did not authorize the
withdrawal, when it is made with any payments, then it is refused with that name: only the
writer burns (story 11; invariant "only the writer burns"; R3). -/
theorem burn_by_someone_else_refused (p : Params) (ev : Evidence) (v : View) (b : Board)
    (r : EntryId) (bu : Burn) (e : Entry) (present : b.get r = some e)
    (address : e.kind = .address) (burned : bu.tokenBurned = true) (why : Refusal)
    (refused : burnAuthRefusal p ev v e bu.destination = some why) :
    stepFn p ev v b (.burn r bu) = .error why := by
  have key : burnRefusal p ev v e bu = some why := by
    unfold burnRefusal
    rw [if_neg (by rw [address]; simp), if_neg (by simp [burned]), refused]
  exact burn_refused p ev v b r bu e _ present key

/-- Given a burn that burns the token whose evidence holds only the signatures that published
the entry, under the introduction rule, when it is made, then it is refused: the evidence of
a publication never authorizes a burn (story 11; R3). -/
theorem burn_with_only_the_publication_evidence_refused (p : Params)
    (rule : p.rule = .introduction) (ev : Evidence) (v : View) (b : Board) (r : EntryId)
    (bu : Burn) (e : Entry) (present : b.get r = some e) (address : e.kind = .address)
    (burned : bu.tokenBurned = true) (published : ∀ k, ev.burnVerifies k (e.withdrawal bu.destination) = false) :
    ∃ why, stepFn p ev v b (.burn r bu) = .error why := by
  cases hs : stepFn p ev v b (.burn r bu) with
  | error why => exact ⟨why, rfl⟩
  | ok b' =>
    exfalso
    obtain ⟨e', hg, hu, _⟩ := (burn_ok_iff p ev v b b' r bu).1 hs
    rw [present] at hg
    cases hg
    obtain ⟨_, _, hauth, _⟩ := (burnRefusal_none_iff p ev v e bu).1 hu
    obtain ⟨_, hrule⟩ := hauth
    rcases hrule with ⟨_, hmeet⟩ | ⟨hkey, _⟩
    · obtain ⟨c, _, _, hm⟩ := hmeet
      have hmeet' : c.threshold.satisfied c.keys
          (c.keys.filter (fun k => ev.burnVerifies k (e.withdrawal bu.destination))) = true := hm
      have hnone : c.keys.filter (fun k => ev.burnVerifies k (e.withdrawal bu.destination)) = [] := by
        apply List.filter_eq_nil_iff.2
        intro k _
        simp [published k]
      rw [hnone, threshold_unsatisfied_by_no_signer] at hmeet'
      cases hmeet'
    · rw [rule] at hkey; cases hkey

/-- Given two evidences that agree on the withdrawal signatures and on the transaction's
signatures, when a burn is made, then the outcome is the same whatever the evidence says of
signatures over datums and of witnesses: a burn reads no publication evidence (R3). -/
theorem burn_reads_no_publication_evidence (p : Params) (ev ev' : Evidence) (v : View)
    (b : Board) (r : EntryId) (bu : Burn)
    (withdrawal : ev.burnVerifies = ev'.burnVerifies) (transaction : ev.txSigned = ev'.txSigned) :
    stepFn p ev v b (.burn r bu) = stepFn p ev' v b (.burn r bu) := by
  have hb : ∀ e, burnRefusal p ev v e bu = burnRefusal p ev' v e bu := by
    intro e
    unfold burnRefusal burnAuthRefusal namedKeyRefusal
    rw [withdrawal, transaction]
  simp only [stepFn, hb]

/-- Given a signature of a live one-key checkpoint over the withdrawal of an entry with a
destination, when the withdrawal is checked, then it is authorized for that entry, that date
of its datum and that destination, and for no other entry, no other date and no other
destination: a withdrawal signed before an update does not survive it (R3). -/
theorem a_withdrawal_authorizes_only_this_entry_this_date_and_this_destination :
    burnAuthRefusal (exampleParams .introduction false)
      (Evidence.ofTables [] [(1, exampleEntry.withdrawal "addrW")] [] [])
      [("EAAA", ⟨[1], .count 1, true⟩)] exampleEntry "addrW" = none ∧
    burnAuthRefusal (exampleParams .introduction false)
      (Evidence.ofTables [] [(1, exampleEntry.withdrawal "addrW")] [] [])
      [("EAAA", ⟨[1], .count 1, true⟩)] exampleEntry "addrElsewhere" = some .belowThreshold ∧
    burnAuthRefusal (exampleParams .introduction false)
      (Evidence.ofTables [] [(1, exampleEntry.withdrawal "addrW")] [] [])
      [("EAAA", ⟨[1], .count 1, true⟩)] { exampleEntry with ref := 1 } "addrW"
        = some .belowThreshold ∧
    burnAuthRefusal (exampleParams .introduction false)
      (Evidence.ofTables [] [(1, exampleEntry.withdrawal "addrW")] [] [])
      [("EAAA", ⟨[1], .count 1, true⟩)]
      { exampleEntry with datum := { exampleEntry.datum with date := "2026-12-12T10:00:00.000000+00:00" } }
        "addrW" = some .belowThreshold := by
  decide

/-- Given a burn of a witness record, when it is made with any observation, then the step is
refused `burn of a witness record is open`: the question of who may burn it is not decided
(R3, R6). -/
theorem burn_of_a_witness_record_refused (p : Params) (ev : Evidence) (v : View)
    (b : Board) (r : EntryId) (bu : Burn) (e : Entry)
    (present : b.get r = some e) (record : e.kind = .witnessRecord) :
    stepFn p ev v b (.burn r bu) = .error .witnessRecordBurnOpen := by
  have key : burnRefusal p ev v e bu = some .witnessRecordBurnOpen := by
    unfold burnRefusal
    rw [if_pos record]
  exact burn_refused p ev v b r bu e _ present key

/-- Given an identity that is not live, when a burn names it, then the step is refused `no
such entry` (R3). -/
theorem burn_of_a_missing_entry_refused (p : Params) (ev : Evidence) (v : View) (b : Board)
    (r : EntryId) (bu : Burn) (h : b.get r = none) :
    stepFn p ev v b (.burn r bu) = .error .noSuchEntry := by
  simp [stepFn, h]

/-- Given an accepted burn, when the board is read, then the entry is gone (R3). -/
theorem burned_entry_is_gone (p : Params) (ev : Evidence) (v : View) (b b' : Board)
    (r : EntryId) (bu : Burn) (h : stepFn p ev v b (.burn r bu) = .ok b') : b'.get r = none := by
  obtain ⟨e, hg, hu, rfl⟩ := (burn_ok_iff p ev v b b' r bu).1 h
  unfold Board.get Board.remove
  apply List.find?_eq_none.2
  intro x hx
  have := (List.mem_filter.1 hx).2
  simpa using this

/-! ### Other entries, instants and checkpoints (R4) -/

/-- Given an accepted step, when an entry the step does not name is read, then it is on the
board after exactly when it was before, identical: a step changes the entries it names and
no others (invariant "other entries untouched"; R4). -/
theorem other_entries_untouched (p : Params) (ev : Evidence) (v : View) (b b' : Board)
    (a : Action) (h : stepFn p ev v b a = .ok b') (e : Entry) (other : e.ref ∉ touched b a) :
    e ∈ b'.entries ↔ e ∈ b.entries := by
  exact frame p ev v b b' a h e other

/-- Given a reachable world and a run of accepted moves, when an entry is live at the start
and an entry of its identity is live at the end, then the date of the end entry is the same
text or a strictly later instant: an instant never goes down, and strictly increases on
every update (invariant "instant never decreases"; R2). -/
theorem instant_never_decreases_along_a_run (p : Params) (w w' : World)
    (reach : Reach p w) (ms : List (Evidence × Move)) (run : Run p w ms w')
    (e : Entry) (live : e ∈ w.board.entries) (e' : Entry) (later : e' ∈ w'.board.entries)
    (same : e'.ref = e.ref) : Climb e.datum.date e'.datum.date := by
  exact run_climb p w w' ms run (reach_good p w reach) e live e' later same

/-- Given an accepted board step, when the view is read, then it is the one the step found:
the board touches no checkpoint (invariant "no checkpoint changes"). -/
theorem board_steps_never_change_the_view (p : Params) (ev : Evidence) (w w' : World)
    (a : Action) (h : worldFn p ev w (.board a) = .ok w') : w'.view = w.view := by
  obtain ⟨b', _, rfl⟩ := (worldFn_board_ok p ev w w' a).1 h
  rfl

/-- Given an environment move, when the board is read, then it is the one the move found:
what the writer does outside the board does not edit the board. -/
theorem environment_moves_never_change_the_board (p : Params) (ev : Evidence) (w w' : World)
    (m : EnvMove) (h : worldFn p ev w (.env m) = .ok w') : w'.board = w.board := by
  obtain ⟨v', _, rfl⟩ := (worldFn_env_ok p ev w w' m).1 h
  rfl

/-- Given a reachable world, when its writers' view is read, then it holds only admitted
checkpoints: each a non-empty roster of distinct keys with a threshold well formed for it,
as the registry admits a current rule (`threshold.ak`, `well_formed`) (R7). -/
theorem reachable_view_holds_only_admitted_checkpoints (p : Params) (w : World)
    (reach : Reach p w) : w.view.Admitted := by
  exact reach_admitted p w reach

/-- Given a reachable world and a writer with a checkpoint, when its keys are read, then no
key appears twice: a key contributes once to the threshold, whichever rule applies (R7). -/
theorem reachable_checkpoint_has_distinct_keys (p : Params) (w : World) (reach : Reach p w)
    (a : Aid) (c : Checkpoint) (h : w.view.get a = some c) : c.keys.Nodup := by
  have hadm := reach_admitted p w reach
  unfold View.get at h
  cases hf : List.find? (fun e => e.1 == a) w.view with
  | none => rw [hf] at h; simp at h
  | some x =>
    rw [hf] at h
    have hc : x.2 = c := by simpa using h
    have hm := List.mem_of_find?_eq_some hf
    have := (hadm x hm).2.1
    rw [hc] at this
    exact this

/-- Given the registry's rules for a current threshold, when a writer is booked with a roster
that has a repeated key, no key, a count of zero or above the number of keys, a clause
partition that does not match the keys or a clause that totals less than one, then the
environment move is refused with its name; and a roster of distinct keys with a count in
range, or with clauses that partition the keys and total at least one, is booked (R7). -/
theorem booking_refuses_a_roster_the_registry_would_not_admit :
    refusalOf (View.step [] (.book "EAAA" [1, 1] (.count 2))) = some .duplicateKey ∧
    refusalOf (View.step [] (.book "EAAA" [] (.count 1))) = some .emptyRoster ∧
    refusalOf (View.step [] (.book "EAAA" [1, 2] (.count 0))) = some .thresholdNotWellFormed ∧
    refusalOf (View.step [] (.book "EAAA" [1, 2] (.count 3))) = some .thresholdNotWellFormed ∧
    refusalOf (View.step [] (.book "EAAA" [1, 2] (.weighted [[.key ⟨1, 1⟩]])))
      = some .thresholdNotWellFormed ∧
    refusalOf (View.step [] (.book "EAAA" [1, 2] (.weighted [[.key ⟨1, 4⟩, .key ⟨1, 4⟩]])))
      = some .thresholdNotWellFormed ∧
    refusalOf (View.step [] (.book "EAAA" [1] (.weighted [[.key ⟨3, 2⟩]])))
      = some .thresholdNotWellFormed ∧
    (View.step [] (.book "EAAA" [1, 2] (.count 2))).toOption = some [("EAAA", ⟨[1, 2], .count 2, true⟩)] ∧
    (View.step [] (.book "EAAA" [1, 2] (.weighted [[.key ⟨1, 1⟩, .key ⟨1, 2⟩]]))).toOption
      = some [("EAAA", ⟨[1, 2], .weighted [[.key ⟨1, 1⟩, .key ⟨1, 2⟩]], true⟩)] := by
  decide

/-- Given a writer with a checkpoint, when it rotates to a roster the registry would not
admit, then the rotation is refused with its name and the view is unchanged (R7). -/
theorem rotation_refuses_a_roster_the_registry_would_not_admit :
    refusalOf (View.step [("EAAA", (⟨[1, 2], .count 2, true⟩ : Checkpoint))]
      (.rotate "EAAA" [3, 3] (.count 2))) = some .duplicateKey ∧
    (View.step [("EAAA", (⟨[1, 2], .count 2, true⟩ : Checkpoint))]
      (.rotate "EAAA" [3, 4] (.count 2))).toOption = some [("EAAA", ⟨[3, 4], .count 2, true⟩)] := by
  decide

/-- Given the introduction rule and a live writer, when the writer rotates to keys and a
threshold, none of those keys having signed a datum that names the writer, then that datum
is refused `signers do not satisfy the checkpoint's threshold`: the old keys can no longer
update (story 13; R7). -/
theorem old_keys_cannot_authenticate_after_rotation (p : Params)
    (rule : p.rule = .introduction) (ev : Evidence) (v : View) (a : Aid) (c : Checkpoint)
    (present : v.get a = some c) (live : c.live = true) (ks : List KeriKey)
    (t : Duplicity.Threshold) (d : Datum)
    (named : d.writer = a) (unsigned : ∀ k ∈ ks, ev.verifies k d = false) :
    authRefusal p ev (v.apply (.rotate a ks t)) .address d = some .belowThreshold := by
  have hnil : ks.filter (fun k => ev.verifies k d) = [] :=
    List.filter_eq_nil_iff.2 (fun k hk => by simp [unsigned k hk])
  have hmet : (⟨ks, t, true⟩ : Checkpoint).met (fun k => ev.verifies k d) = false := by
    unfold Checkpoint.met
    simp only [hnil]
    exact threshold_unsatisfied_by_no_signer t ks
  unfold authRefusal
  rw [rule]
  simp only [introductionRefusal, named, view_get_rotate v a c ks t present, live, hmet]
  simp

/-! ### Inversions -/

/-- Every accepted step is a guarded case: a mint of at least one output each of which
passes, an update of a live entry that passes every check, or a burn of a live address
entry that burns its token, whose writer authorized the withdrawal and whose donation and payment to the
writer are halves. -/
theorem every_accepted_step_is_a_guarded_case (p : Params) (ev : Evidence) (v : View)
    (b b' : Board) (a : Action) (h : stepFn p ev v b a = .ok b') :
    (∃ outs, a = .mint outs ∧ outs ≠ [] ∧ (∀ o ∈ outs, outRefusal p ev v o = none)
        ∧ b' = b.addAll outs) ∨
    (∃ r o e c n, a = .update r o ∧ b.get r = some e ∧ updateRefusal p ev v e o = none
        ∧ instantOf e.datum.date = some c ∧ instantOf o.datum.date = some n ∧ c < n
        ∧ b' = b.replace r o.datum) ∨
    (∃ r bu e, a = .burn r bu ∧ b.get r = some e ∧ e.kind = .address ∧ bu.tokenBurned = true
        ∧ BurnAuthorized p ev v e bu.destination ∧ bu.donation = e.deposit / 2
        ∧ bu.toWriter = e.deposit / 2 ∧ b' = b.remove r) := by
  cases a with
  | mint outs =>
    obtain ⟨hne, hall, hb⟩ := (mint_ok_iff p ev v b b' outs).1 h
    exact Or.inl ⟨outs, rfl, hne, hall, hb⟩
  | update r o =>
    obtain ⟨e, hg, hu, hb⟩ := (update_ok_iff p ev v b b' r o).1 h
    have hn := ((updateRefusal_none_iff p ev v e o).1 hu).2.2.2.2.2.2.2.2.2
    obtain ⟨c, n, hc, hn', hlt⟩ := (newerThan_iff _ _).1 hn
    exact Or.inr (Or.inl ⟨r, o, e, c, n, rfl, hg, hu, hc, hn', hlt, hb⟩)
  | burn r bu =>
    obtain ⟨e, hg, hu, hb⟩ := (burn_ok_iff p ev v b b' r bu).1 h
    obtain ⟨a1, a2, a3, a4, a5⟩ := (burnRefusal_none_iff p ev v e bu).1 hu
    exact Or.inr (Or.inr ⟨r, bu, e, rfl, hg, a1, a2, a3, a4, a5, hb⟩)

/-- Every refusal is reached: for each of the named refusals there are parameters, evidence,
a reachable world and a move, a board step or an environment move, refused with exactly
that name. -/
theorem every_refusal_name_is_reachable :
    ∀ why : Refusal, ∃ (p : Params) (ev : Evidence) (w : World) (m : Move),
      Reach p w ∧ refusalOf (worldFn p ev w m) = some why := by
  open Examples in
  intro why
  cases why
  · exact ⟨pOff, ev0, w0, .board (.mint [oWitness]), reach_w0 _, by decide⟩
  · exact ⟨pI, ev0, w0, .board (.mint [{ oGood with name := "ZZZZ01" }]), reach_w0 _, by decide⟩
  · exact ⟨pI, ev0, w0, .board (.mint [{ oGood with datum := { d0 with date := "x" } }]),
      reach_w0 _, by decide⟩
  · exact ⟨pI, ev0, w0, .board (.mint [{ oGood with paid := 1 }]), reach_w0 _, by decide⟩
  · exact ⟨pI, ev0, w0, .board (.mint [{ oGood with atBoard := false }]), reach_w0 _, by decide⟩
  · exact ⟨pI, ev0, w0, .board (.mint [{ oGood with datum := { d0 with writer := "EZZZ" } }]),
      reach_w0 _, by decide⟩
  · exact ⟨pI, ev0, w0, .board (.mint [{ oGood with datum := { d0 with writer := "EBBB" } }]),
      reach_w0 _, by decide⟩
  · exact ⟨pI, evNone, w0, .board (.mint [oGood]), reach_w0 _, by decide⟩
  · exact ⟨pK, ev0, w0, .board (.mint [oGood]), reach_w0 _, by decide⟩
  · exact ⟨pK, evNone, w0, .board (.mint [{ oGood with datum := { d0 with key := some "ck" } }]),
      reach_w0 _, by decide⟩
  · exact ⟨pI, ev0, w0,
      .board (.mint [{ oWitness with datum := { d0 with writer := "EBBB" } }]),
      reach_w0 _, by decide⟩
  · exact ⟨pI, evNone, w0, .board (.mint [oWitness]), reach_w0 _, by decide⟩
  · exact ⟨pI, ev0, w0, .board (.mint []), reach_w0 _, by decide⟩
  · exact ⟨pI, ev0, w0, .board (.update 0 oGood), reach_w0 _, by decide⟩
  · exact ⟨pI, ev0, w1, .board (.update 0 { oGood with kind := .witnessRecord }), reach_w1, by decide⟩
  · exact ⟨pI, ev0, w1, .board (.update 0 { oGood with name := "EAAA02" }), reach_w1, by decide⟩
  · exact ⟨pI, ev0, w1,
      .board (.update 0 { oGood with datum := { d0 with target := "EXXX" } }), reach_w1, by decide⟩
  · exact ⟨pI, ev0, w1,
      .board (.update 0 { oGood with datum := { d0 with writer := "EBBB" } }), reach_w1, by decide⟩
  · exact ⟨pI, ev0, w1, .board (.update 0 { oGood with paid := 5 }), reach_w1, by decide⟩
  · exact ⟨pI, ev0, w1, .board (.update 0 oGood), reach_w1, by decide⟩
  · exact ⟨pI, ev0, w2, .board (.burn 0 ⟨true, 1000000, 1000000, "dest"⟩), reach_w2, by decide⟩
  · exact ⟨pI, ev0, w1, .board (.burn 0 ⟨false, 1000000, 1000000, "dest"⟩), reach_w1, by decide⟩
  · exact ⟨pI, ev0, w1, .board (.burn 0 ⟨true, 0, 1000000, "dest"⟩), reach_w1, by decide⟩
  · exact ⟨pI, ev0, w1, .board (.burn 0 ⟨true, 1000000, 0, "dest"⟩), reach_w1, by decide⟩
  · exact ⟨pI, ev0, w0, .env (.book "EZ" [] (.count 1)), reach_w0 _, by decide⟩
  · exact ⟨pI, ev0, w0, .env (.book "EZ" [1, 1] (.count 2)), reach_w0 _, by decide⟩
  · exact ⟨pI, ev0, w0, .env (.book "EZ" [1, 2] (.count 3)), reach_w0 _, by decide⟩

/-- Refusal names are distinct, so a refusal is told apart by its name (R6). -/
theorem refusal_names_are_distinct (x y : Refusal) (h : x.name = y.name) : x = y := by
  cases x <;> cases y <;> first | rfl | (exfalso; revert h; decide)

/-- An output is refused by the first failing check in the order switch, token prefix, date,
deposit, board address, writer. -/
theorem output_refusal_follows_guard_order (p : Params) (ev : Evidence) (v : View) (o : Out) :
    (o.kind = .witnessRecord → p.witnessRecords = false →
      outRefusal p ev v o = some .witnessRecordsOff) ∧
    ((o.kind = .witnessRecord → p.witnessRecords = true) →
      hasPrefix o.name (p.prefixOf o.datum.target) = false →
      outRefusal p ev v o = some .wrongTokenPrefix) ∧
    ((o.kind = .witnessRecord → p.witnessRecords = true) →
      hasPrefix o.name (p.prefixOf o.datum.target) = true → parseDt o.datum.date = none →
      outRefusal p ev v o = some .malformedDate) ∧
    ((o.kind = .witnessRecord → p.witnessRecords = true) →
      hasPrefix o.name (p.prefixOf o.datum.target) = true →
      (parseDt o.datum.date).isSome = true → o.paid ≠ p.deposit →
      outRefusal p ev v o = some .depositNotPaid) := by
  exact ⟨fun hk hw => outRefusal_of_switch p ev v o hk hw,
    fun s w => outRefusal_of_prefix p ev v o s w,
    fun s pr d => outRefusal_of_date p ev v o s pr d,
    fun s pr d u => outRefusal_of_deposit p ev v o s pr d u⟩

end CardanoKeri.OobiBoard

#print axioms CardanoKeri.OobiBoard.unix_epoch_is_719528_days
#print axioms CardanoKeri.OobiBoard.text_order_is_instant_order_at_utc
#print axioms CardanoKeri.OobiBoard.instant_never_decreases_along_a_run
#print axioms CardanoKeri.OobiBoard.every_refusal_name_is_reachable
#print axioms CardanoKeri.OobiBoard.outcome_depends_on_the_instant_only
