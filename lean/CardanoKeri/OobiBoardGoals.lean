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
    parseDt "" = none := by
  decide

/-! ### The writer -/

/-- Given a parameter record, a view, a kind and a datum, when the writer is checked, then
there is no refusal exactly when the datum is authenticated under the selected rule: a
witness record about its own witness carries that witness's signature; an address entry
carries, under the introduction rule, a signature of a current key of its writer's live
checkpoint, and under the named-key rule, the signature of the key it names (R1, R2, R3,
R7). -/
theorem writer_is_authenticated_exactly_when_the_selected_rule_accepts
    (p : Params) (ev : Evidence) (v : View) (kind : Kind) (d : Datum) :
    authRefusal p ev v kind d = none ↔ Authenticated p ev v kind d := by
  sorry

/-! ### Entries found, written and kept (R1, R2, R3, R7) -/

/-- Given a reachable world, when an entry is read, then its token name starts with the
prefix of its datum's target (invariant "entry found by its target"; R1). -/
theorem reachable_entry_found_by_its_target (p : Params) (w : World) (reach : Reach p w)
    (e : Entry) (h : e ∈ w.board.entries) :
    hasPrefix e.name (p.prefixOf e.datum.target) = true := by
  sorry

/-- Given a reachable world, when an entry is read, then its date is well formed
(invariant "malformed date refused"; R1, R2). -/
theorem reachable_entry_date_is_well_formed (p : Params) (w : World) (reach : Reach p w)
    (e : Entry) (h : e ∈ w.board.entries) :
    (parseDt e.datum.date).isSome = true := by
  sorry

/-- Given a reachable world, when an entry is read, then it holds the deposit (invariant
"deposit kept while the entry lives"; R1, R2). -/
theorem reachable_entry_holds_the_deposit (p : Params) (w : World) (reach : Reach p w)
    (e : Entry) (h : e ∈ w.board.entries) : e.deposit = p.deposit := by
  sorry

/-- Given a reachable world, when its entries are listed, then no identity appears twice and
every identity is below the next one to give: two entries are never confused, whatever their
token names, targets and writers. -/
theorem reachable_entries_have_distinct_identities (p : Params) (w : World)
    (reach : Reach p w) :
    (w.board.entries.map (·.ref)).Nodup ∧ ∀ e ∈ w.board.entries, e.ref < w.board.next := by
  sorry

/-- Given a reachable world, when an entry is a witness record, then the witness-record
switch is on and the record is about its own witness (R7). -/
theorem reachable_witness_record_only_when_switched_on (p : Params) (w : World)
    (reach : Reach p w) (e : Entry) (h : e ∈ w.board.entries) (kind : e.kind = .witnessRecord) :
    p.witnessRecords = true ∧ e.datum.target = e.datum.writer := by
  sorry

/-- Given an accepted step, when the writers it names are read, then each is authenticated
for its datum under the selected rule: every minted output, the recreated output of an
update (checked as the entry's kind), and the datum of a burned entry (invariant "entry
written by its writer"; R1, R2, R3). -/
theorem accepted_step_names_an_authenticated_writer (p : Params) (ev : Evidence) (v : View)
    (b b' : Board) (a : Action) (h : stepFn p ev v b a = .ok b') :
    match a with
    | .mint outs => ∀ o ∈ outs, Authenticated p ev v o.kind o.datum
    | .update r o => ∃ e, b.get r = some e ∧ Authenticated p ev v e.kind o.datum
    | .burn r _ _ => ∃ e, b.get r = some e ∧ Authenticated p ev v e.kind e.datum := by
  sorry

/-! ### Minting (R1) -/

/-- Given outputs, when they are minted, then the step is accepted exactly when there is at
least one and every output passes its checks, and the board gains them (R1). -/
theorem mint_accepted_exactly_when_every_output_is_valid (p : Params) (ev : Evidence)
    (v : View) (b b' : Board) (outs : List Out) :
    stepFn p ev v b (.mint outs) = .ok b' ↔
      outs ≠ [] ∧ (∀ o ∈ outs, outRefusal p ev v o = none) ∧ b' = b.addAll outs := by
  sorry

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
  sorry

/-- Given an accepted mint, when the board is read, then it has the entries it had and, after
them, one entry per output under consecutive new identities, and the next identity moves
past them (R1, R4). -/
theorem mint_adds_exactly_its_outputs (b : Board) (outs : List Out) :
    (b.addAll outs).entries = b.entries ++ Board.fresh b.next outs
      ∧ (b.addAll outs).next = b.next + outs.length := by
  sorry

/-- Given several outputs of which one is refused, when they are minted in one step, then
the step is refused and the board is the one it was: all or nothing (R1). -/
theorem mint_is_all_or_nothing (p : Params) (ev : Evidence) (v : View) (b : Board)
    (outs : List Out) (o : Out) (member : o ∈ outs) (why : Refusal)
    (refused : outRefusal p ev v o = some why) :
    ∃ why', stepFn p ev v b (.mint outs) = .error why' := by
  sorry

/-- Given no output, when a mint is made, then it is refused `nothing to mint` (R1, R6). -/
theorem mint_of_nothing_refused (p : Params) (ev : Evidence) (v : View) (b : Board) :
    stepFn p ev v b (.mint []) = .error .emptyMint := by
  sorry

/-- Given an output whose token name does not start with its target's prefix, when it is
minted, then the step is refused `token name does not start with the target prefix`
(story 8; R1). -/
theorem mint_with_wrong_token_prefix_refused (p : Params) (ev : Evidence) (v : View)
    (b : Board) (o : Out) (switch : o.kind = .witnessRecord → p.witnessRecords = true)
    (wrong : hasPrefix o.name (p.prefixOf o.datum.target) = false) :
    stepFn p ev v b (.mint [o]) = .error .wrongTokenPrefix := by
  sorry

/-- Given an output with the right prefix whose date has no parse, when it is minted, then
the step is refused `malformed date` (story 15, invariant "malformed date refused"; R1). -/
theorem mint_with_malformed_date_refused (p : Params) (ev : Evidence) (v : View)
    (b : Board) (o : Out) (switch : o.kind = .witnessRecord → p.witnessRecords = true)
    (prefixed : hasPrefix o.name (p.prefixOf o.datum.target) = true)
    (malformed : parseDt o.datum.date = none) :
    stepFn p ev v b (.mint [o]) = .error .malformedDate := by
  sorry

/-- Given a well-formed output that does not pay the deposit, when it is minted, then the
step is refused `deposit not paid` (story 9, invariant "deposit kept while the entry
lives"; R1). -/
theorem mint_without_the_deposit_refused (p : Params) (ev : Evidence) (v : View)
    (b : Board) (o : Out) (switch : o.kind = .witnessRecord → p.witnessRecords = true)
    (prefixed : hasPrefix o.name (p.prefixOf o.datum.target) = true)
    (dated : (parseDt o.datum.date).isSome = true) (unpaid : o.paid ≠ p.deposit) :
    stepFn p ev v b (.mint [o]) = .error .depositNotPaid := by
  sorry

/-- Given a well-formed output that pays the deposit but sits elsewhere than at the board
address, when it is minted, then the step is refused `output not at the board address`
(R1). -/
theorem mint_off_the_board_address_refused (p : Params) (ev : Evidence) (v : View)
    (b : Board) (o : Out) (switch : o.kind = .witnessRecord → p.witnessRecords = true)
    (prefixed : hasPrefix o.name (p.prefixOf o.datum.target) = true)
    (dated : (parseDt o.datum.date).isSome = true) (paid : o.paid = p.deposit)
    (elsewhere : o.atBoard = false) :
    stepFn p ev v b (.mint [o]) = .error .notAtBoard := by
  sorry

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
  sorry

/-- Given a witness record while the switch is off, when it is minted, then the step is
refused `witness records are off` (R7). -/
theorem witness_record_refused_when_switched_off (p : Params) (ev : Evidence) (v : View)
    (b : Board) (o : Out) (kind : o.kind = .witnessRecord) (off : p.witnessRecords = false) :
    stepFn p ev v b (.mint [o]) = .error .witnessRecordsOff := by
  sorry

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
  sorry

/-- Given two outputs for one target and one writer under one token name, when they are
minted in one step, then both entries live side by side under two identities: the board
does not keep one entry per key (story 12; R1, R4). -/
theorem two_entries_for_one_pair_live_side_by_side (p : Params) (ev : Evidence) (v : View)
    (b b' : Board) (o₁ o₂ : Out)
    (same : o₁.name = o₂.name ∧ o₁.datum.target = o₂.datum.target
      ∧ o₁.datum.writer = o₂.datum.writer)
    (h : stepFn p ev v b (.mint [o₁, o₂]) = .ok b') :
    ∃ e₁ e₂, b'.get b.next = some e₁ ∧ b'.get (b.next + 1) = some e₂
      ∧ e₁.ref ≠ e₂.ref ∧ e₁.name = e₂.name ∧ e₁.datum.target = e₂.datum.target
      ∧ e₁.datum.writer = e₂.datum.writer ∧ e₁.datum = o₁.datum ∧ e₂.datum = o₂.datum := by
  sorry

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
  sorry

/-- Given an update, when it is accepted, then it names a live entry, passes every check and
replaces the entry's datum in place (R2). -/
theorem update_accepted_exactly_when_the_entry_is_live_and_every_check_holds
    (p : Params) (ev : Evidence) (v : View) (b b' : Board) (r : EntryId) (o : Out) :
    stepFn p ev v b (.update r o) = .ok b' ↔
      ∃ e, b.get r = some e ∧ updateRefusal p ev v e o = none ∧ b' = b.replace r o.datum := by
  sorry

/-- Given an identity that is not live, when an update names it, then the step is refused
`no such entry` (R2). -/
theorem update_of_a_missing_entry_refused (p : Params) (ev : Evidence) (v : View) (b : Board)
    (r : EntryId) (o : Out) (h : b.get r = none) :
    stepFn p ev v b (.update r o) = .error .noSuchEntry := by
  sorry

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
  sorry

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
  sorry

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
  sorry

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
  sorry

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
  sorry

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
  sorry

/-! ### Burning (R3) -/

/-- Given a burn, when it is accepted, then it names a live address entry whose writer is
authenticated and the two payments are each half of the entry's deposit, and the entry is
gone (R3). -/
theorem burn_accepted_exactly_when_the_writer_is_authenticated_and_the_split_is_even
    (p : Params) (ev : Evidence) (v : View) (b b' : Board) (r : EntryId)
    (toWriter toTreasury : Nat) :
    stepFn p ev v b (.burn r toWriter toTreasury) = .ok b' ↔
      ∃ e, b.get r = some e ∧ e.kind = .address ∧ Authenticated p ev v e.kind e.datum
        ∧ toWriter = e.deposit / 2 ∧ toTreasury = e.deposit / 2 ∧ b' = b.remove r := by
  sorry

/-- Given an accepted burn of an entry, when the payments are read, then the writer and the
treasury each receive half of the entry's deposit (invariant "burn splits the deposit";
R3). -/
theorem burn_splits_the_deposit_in_half (p : Params) (ev : Evidence) (v : View)
    (b b' : Board) (r : EntryId) (toWriter toTreasury : Nat)
    (h : stepFn p ev v b (.burn r toWriter toTreasury) = .ok b') :
    ∃ e, b.get r = some e ∧ toWriter = e.deposit / 2 ∧ toTreasury = e.deposit / 2 := by
  sorry

/-- Given a reachable world, a well-formed parameter record and an accepted burn, when the
two payments are added, then they are exactly the deposit: nothing is kept back and nothing
is created (invariant "burn splits the deposit"; R3, R7). -/
theorem burn_pays_out_exactly_the_deposit (p : Params) (hp : p.WellFormed) (w : World)
    (reach : Reach p w) (ev : Evidence) (b' : Board) (r : EntryId) (toWriter toTreasury : Nat)
    (h : stepFn p ev w.view w.board (.burn r toWriter toTreasury) = .ok b') :
    toWriter + toTreasury = p.deposit := by
  sorry

/-- Given a burn of an entry whose writer is authenticated that pays the writer or the
treasury other than half of the deposit, when it is made, then it is refused `deposit not
split in half` (story 11; invariant "burn splits the deposit"; R3). -/
theorem burn_with_the_wrong_split_refused (p : Params) (ev : Evidence) (v : View)
    (b : Board) (r : EntryId) (toWriter toTreasury : Nat) (e : Entry)
    (present : b.get r = some e) (address : e.kind = .address)
    (writer : authRefusal p ev v e.kind e.datum = none)
    (wrong : toWriter ≠ e.deposit / 2 ∨ toTreasury ≠ e.deposit / 2) :
    stepFn p ev v b (.burn r toWriter toTreasury) = .error .wrongSplit := by
  sorry

/-- Given a burn of an address entry whose writer is refused by the selected rule, when it
is made with any payments, then it is refused with that name: only the writer burns
(story 11; invariant "only the writer burns"; R3). -/
theorem burn_by_someone_else_refused (p : Params) (ev : Evidence) (v : View) (b : Board)
    (r : EntryId) (toWriter toTreasury : Nat) (e : Entry) (present : b.get r = some e)
    (address : e.kind = .address) (why : Refusal)
    (refused : authRefusal p ev v e.kind e.datum = some why) :
    stepFn p ev v b (.burn r toWriter toTreasury) = .error why := by
  sorry

/-- Given a witness record, when it is burned with any payments, then the step is refused
`burn of a witness record is open`: the question of who may burn it is not decided (R3,
R6). -/
theorem burn_of_a_witness_record_refused (p : Params) (ev : Evidence) (v : View)
    (b : Board) (r : EntryId) (toWriter toTreasury : Nat) (e : Entry)
    (present : b.get r = some e) (record : e.kind = .witnessRecord) :
    stepFn p ev v b (.burn r toWriter toTreasury) = .error .witnessRecordBurnOpen := by
  sorry

/-- Given an identity that is not live, when a burn names it, then the step is refused `no
such entry` (R3). -/
theorem burn_of_a_missing_entry_refused (p : Params) (ev : Evidence) (v : View) (b : Board)
    (r : EntryId) (toWriter toTreasury : Nat) (h : b.get r = none) :
    stepFn p ev v b (.burn r toWriter toTreasury) = .error .noSuchEntry := by
  sorry

/-- Given an accepted burn, when the board is read, then the entry is gone (R3). -/
theorem burned_entry_is_gone (p : Params) (ev : Evidence) (v : View) (b b' : Board)
    (r : EntryId) (toWriter toTreasury : Nat)
    (h : stepFn p ev v b (.burn r toWriter toTreasury) = .ok b') : b'.get r = none := by
  sorry

/-! ### Other entries, instants and checkpoints (R4) -/

/-- Given an accepted step, when an entry the step does not name is read, then it is on the
board after exactly when it was before, identical: a step changes the entries it names and
no others (invariant "other entries untouched"; R4). -/
theorem other_entries_untouched (p : Params) (ev : Evidence) (v : View) (b b' : Board)
    (a : Action) (h : stepFn p ev v b a = .ok b') (e : Entry) (other : e.ref ∉ touched b a) :
    e ∈ b'.entries ↔ e ∈ b.entries := by
  sorry

/-- Given a reachable world and a run of accepted moves, when an entry is live at the start
and an entry of its identity is live at the end, then the date of the end entry is the same
text or a strictly later instant: an instant never goes down, and strictly increases on
every update (invariant "instant never decreases"; R2). -/
theorem instant_never_decreases_along_a_run (p : Params) (w w' : World)
    (reach : Reach p w) (ms : List (Evidence × Move)) (run : Run p w ms w')
    (e : Entry) (live : e ∈ w.board.entries) (e' : Entry) (later : e' ∈ w'.board.entries)
    (same : e'.ref = e.ref) : Climb e.datum.date e'.datum.date := by
  sorry

/-- Given an accepted board step, when the view is read, then it is the one the step found:
the board touches no checkpoint (invariant "no checkpoint changes"). -/
theorem board_steps_never_change_the_view (p : Params) (ev : Evidence) (w w' : World)
    (a : Action) (h : worldFn p ev w (.board a) = .ok w') : w'.view = w.view := by
  sorry

/-- Given an environment move, when the board is read, then it is the one the move found:
what the writer does outside the board does not edit the board. -/
theorem environment_moves_never_change_the_board (p : Params) (ev : Evidence) (w w' : World)
    (m : EnvMove) (h : worldFn p ev w (.env m) = .ok w') : w'.board = w.board := by
  sorry

/-- Given the introduction rule and a live writer, when the writer rotates to keys none of
which signed a datum, then that datum, which named the writer, is refused `introduction not
signed by a current key`: the old keys can no longer update (story 13; R7). -/
theorem old_keys_cannot_authenticate_after_rotation (p : Params)
    (rule : p.rule = .introduction) (ev : Evidence) (v : View) (a : Aid) (c : Checkpoint)
    (present : v.get a = some c) (live : c.live = true) (ks : List Key) (d : Datum)
    (named : d.writer = a) (unsigned : ∀ k ∈ ks, ev.verifies k d = false) :
    authRefusal p ev (v.apply (.rotate a ks)) .address d = some .introductionNotSigned := by
  sorry

/-! ### Inversions -/

/-- Every accepted step is a guarded case: a mint of at least one output each of which
passes, an update of a live entry that passes every check, or a burn of a live address
entry whose writer is authenticated and whose payments are halves. -/
theorem every_accepted_step_is_a_guarded_case (p : Params) (ev : Evidence) (v : View)
    (b b' : Board) (a : Action) (h : stepFn p ev v b a = .ok b') :
    (∃ outs, a = .mint outs ∧ outs ≠ [] ∧ (∀ o ∈ outs, outRefusal p ev v o = none)
        ∧ b' = b.addAll outs) ∨
    (∃ r o e c n, a = .update r o ∧ b.get r = some e ∧ updateRefusal p ev v e o = none
        ∧ instantOf e.datum.date = some c ∧ instantOf o.datum.date = some n ∧ c < n
        ∧ b' = b.replace r o.datum) ∨
    (∃ r tw tt e, a = .burn r tw tt ∧ b.get r = some e ∧ e.kind = .address
        ∧ Authenticated p ev v e.kind e.datum ∧ tw = e.deposit / 2 ∧ tt = e.deposit / 2
        ∧ b' = b.remove r) := by
  sorry

/-- Every refusal is reached: for each of the named refusals there are parameters, evidence,
a reachable world and a step refused with exactly that name. -/
theorem every_refusal_name_is_reachable :
    ∀ why : Refusal, ∃ (p : Params) (ev : Evidence) (w : World) (a : Action),
      Reach p w ∧ refusalOf (stepFn p ev w.view w.board a) = some why := by
  sorry

/-- Refusal names are distinct, so a refusal is told apart by its name (R6). -/
theorem refusal_names_are_distinct (x y : Refusal) (h : x.name = y.name) : x = y := by
  sorry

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
  sorry

end CardanoKeri.OobiBoard

#print axioms CardanoKeri.OobiBoard.unix_epoch_is_719528_days
#print axioms CardanoKeri.OobiBoard.text_order_is_instant_order_at_utc
#print axioms CardanoKeri.OobiBoard.instant_never_decreases_along_a_run
#print axioms CardanoKeri.OobiBoard.every_refusal_name_is_reachable
#print axioms CardanoKeri.OobiBoard.outcome_depends_on_the_instant_only
