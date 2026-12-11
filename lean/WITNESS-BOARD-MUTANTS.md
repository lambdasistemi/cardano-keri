# Witness board mutant ledger

One single-edit mutant per guard of `lean/CardanoKeri/WitnessBoard.lean`, per range check of
the date parser, per step of the instant and per step of the identifier derivation. The run is
`node lean/witness-board-mutants.mjs` (inside `nix shell .#lean nixpkgs#nodejs`): it applies one
edit at a time, builds the support modules and elaborates `WitnessBoardGoals.lean`, restores the
model, and reports the declarations that no longer build. A mutant is **killed** when at least one
declaration of a guarantee or of a lemma that a guarantee uses fails to build; a mutant whose edit does not
apply, or whose model does not build, is not counted.

- Ended by: the finite list of 37 edits was exhausted. Killed: 37 of the 37 edits run.
- Control: the unmutated tree builds with no failing declaration (the control can report a
  survivor, so a clean run is information).
- Runner SHA-256: `b71488c7f26e7f137962d2c6859ec4a86ea7e3ec23443118db03b33320339b95`
- Goals SHA-256 at the run: `f61cef41ace823e6f4198ed1a6f74171f25b2749efafd36e8d0b938974f4f39a`
- Kill columns: "guarantee" lists the declarations of `WitnessBoardGoals.lean` that fail; "lemma
  module" lists failing lemmas in `WitnessBoardSupport`, `WitnessBoardCalendar` or
  `WitnessBoardIdentifier`. The guarantees of the first group are elaborated with the text-order,
  date-range and identifier theorems stated with their proofs replaced, so those three are
  reported through the lemma they rest on (a failing lemma means the theorem built on it no longer
  builds). Mutants marked * run the whole of `WitnessBoardGoals.lean`.
- Honest limits: a finite list of single edits; mutants of the proof lemmas themselves, of the
  JSON driver and of the simulator are outside it (the simulator has its own controls in
  `simulator/witness-board-*-gate.mjs --selftest`). An edit that the compiler rejects is a setup
  failure and is replaced, not counted. Equivalent mutants are possible; none was identified.

| id | edit | guarantee that fails | lemma module that fails | result |
|---|---|---|---|---|
| WB-01 | enter does not refuse a key already on the board | `every_refusal_name_is_reachable` | `support module: enter_eq`, `support module: enter_ok_iff` | KILLED |
| WB-02 | update of an absent key is accepted as an entry | `every_refusal_name_is_reachable`, `update_off_board_refused` | `support module: update_eq`, `support module: update_ok_iff` | KILLED |
| WB-03 | signature guard removed from the record check | `enter_with_unverified_signature_refused`, `every_refusal_name_is_reachable`, `record_refusal_follows_guard_order` | `support module: recordRefusal_none_iff` | KILLED |
| WB-04 | identifier guard removed from the record check | `enter_naming_another_witness_refused`, `every_refusal_name_is_reachable`, `record_refusal_follows_guard_order` | `support module: recordRefusal_none_iff` | KILLED |
| WB-05 | date guard removed from the record check | `enter_with_malformed_date_refused`, `every_refusal_name_is_reachable`, `record_refusal_follows_guard_order` | `support module: recordRefusal_none_iff` | KILLED |
| WB-06 | an update with the same instant is accepted | `every_refusal_name_is_reachable`, `newer_instant_replaces`, `older_or_same_instant_refused` | `support module: newerThan_iff` | KILLED |
| WB-07 | an update is accepted when its text sorts later | `newer_instant_replaces`, `older_or_same_instant_refused`, `outcome_depends_on_the_instant_only` | `support module: newerThan_iff` | KILLED |
| WB-08 | the offset is not applied to the instant | `one_instant_at_two_offsets`, `text_order_and_instant_order_disagree` | `calendar module: instant_lt_iff_lex` | KILLED |
| WB-09 | an entry with no parse is replaced | none | `support module: newerThan_iff` | KILLED |
| WB-10 | an update replaces every entry | none | `support module: get_replace`, `support module: keys_replace` | KILLED |
| WB-11 | an enter files the record under its identifier | `every_refusal_name_is_reachable` | `support module: enter_eq`, `support module: enter_ok_iff` | KILLED |
| WB-12 | a stale update is refused with another name | `every_refusal_name_is_reachable`, `older_or_same_instant_refused` | `support module: update_eq` | KILLED |
| WB-13 | month lower bound 0 | `every_range_check_refuses` | `calendar module: parse_in_range` | KILLED |
| WB-14 | month upper bound 13 | `every_range_check_refuses` | `calendar module: parse_in_range` | KILLED |
| WB-15 | day lower bound 0 | `every_range_check_refuses` | `calendar module: parse_in_range` | KILLED |
| WB-16 | day upper bound 31 for every month | `every_range_check_refuses` | `calendar module: parse_in_range` | KILLED |
| WB-17 | hour upper bound 24 | `every_range_check_refuses` | `calendar module: parse_in_range` | KILLED |
| WB-18 | minute upper bound 60 | `every_range_check_refuses` | `calendar module: parse_in_range` | KILLED |
| WB-19 | second upper bound 60 | `every_range_check_refuses` | `calendar module: parse_in_range` | KILLED |
| WB-20 | offset hour upper bound 24 | `every_range_check_refuses` | `calendar module: parse_in_range` | KILLED |
| WB-21 | offset minute upper bound 60 | `every_range_check_refuses` | `calendar module: parse_in_range` | KILLED |
| WB-22 | the century rule of the leap year dropped | `every_range_check_refuses` | `calendar module: yearLength_eq` | KILLED |
| WB-23 | the 400-year rule of the leap year dropped | `every_range_check_refuses` | `calendar module: yearLength_eq` | KILLED |
| WB-24 | the sign - is read as + | `one_instant_at_two_offsets`, `text_order_and_instant_order_disagree` | `calendar module: parse_shape` | KILLED |
| WB-25 | any character in the place of T | `every_other_form_is_malformed` | `calendar module: parse_shape` | KILLED |
| WB-26 | any character in the place of the offset sign | `every_other_form_is_malformed` | `calendar module: parse_shape` | KILLED |
| WB-27 | any character in the place of the offset colon | none | `calendar module: parse_shape` | KILLED |
| WB-28 | March starts one day late in a common year | none | `calendar module: month_gap` | KILLED |
| WB-29 | the century count of the year formula is off by one | none | `calendar module: daysBeforeYear_succ` | KILLED |
| WB-30 | the offset sign of the instant is inverted | `one_instant_at_two_offsets`, `text_order_and_instant_order_disagree` | none | KILLED |
| WB-31 | the instant ignores the fraction | none | `calendar module: instant_lt_iff_lex` | KILLED |
| WB-32 | the instant ignores the second | none | `calendar module: instant_lt_iff_lex` | KILLED |
| WB-33* | the derivation code of the identifier is D | `key_text_that_is_not_32_hex_bytes_has_no_identifier` | `identifier module: witnessId_round_trip` | KILLED |
| WB-34* | the key bytes are not pre-padded before the base64 encoding | `key_text_that_is_not_32_hex_bytes_has_no_identifier` | `identifier module: witnessId_round_trip` | KILLED |
| WB-35* | the last two characters of the alphabet are + and / | `every_refusal_name_is_reachable`, `observed_witness_identifiers_round_trip` | none | KILLED |
| WB-36* | a key text of any length has an identifier | `observedWitnesses` | `identifier module: witnessId_round_trip` | KILLED |
| WB-37* | upper-case hexadecimal digits are read | `one_instant_at_two_offsets`, `text_order_is_instant_order_at_utc` | `identifier module: hexVal_inj`, `identifier module: hexVal_lt` | KILLED |
