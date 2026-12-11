# Witness board mutant ledger

One single-edit mutant per guard of `lean/CardanoKeri/WitnessBoard.lean`, per range check of
the date parser, per step of the instant and per step of the identifier derivation. The run is
`node lean/witness-board-mutants.mjs` (inside `nix shell .#lean nixpkgs#nodejs`) and this page is
`node lean/witness-board-mutants-ledger.mjs <run logs>`. The runner applies one edit at a time, builds
the model and the support modules, elaborates `WitnessBoardGoals.lean`, restores the model, and
names each failing declaration qualified by its file.

- A mutant is **killed** when at least one declaration fails to build, named by file and
  declaration. A kill counts for a theorem of `WitnessBoardGoals.lean` only when Lean elaborated
  that file and the error is inside that theorem; an error in a lemma module is listed under
  "lemma module", and the theorems of the goals file that rest on that lemma do not build then.
  An edit that does not apply, or a model that does not build, is not counted.
- Goals elaboration: the goals file is elaborated with four proofs replaced
  (`text_order_is_instant_order_at_utc`, `parsed_date_is_in_range`, `witness_identifier_round_trips`,
  `observed_witness_identifiers_round_trip`), because their proofs rest on lemma modules or take about a
  minute. Mutants marked * also build the whole file; when a lemma module fails, the whole-file
  build does not elaborate the goals file, and only the variant file speaks for the theorems.
- Ended by: the finite list of 37 edits was exhausted. Killed: 37 of the 37 edits run.
- Control: the unmutated tree builds with no failing declaration (the control can report a
  survivor, so a clean run is information).
- Runner SHA-256: `2cbc484a727f35abcf96f9767a35d3848f1904245ed9de01c313effa16be3a04`
- Goals SHA-256 at this page: `f61cef41ace823e6f4198ed1a6f74171f25b2749efafd36e8d0b938974f4f39a`
- Honest limits: a finite list of single edits; mutants of the proof lemmas themselves, of the
  JSON driver and of the simulator are outside it (the simulator has its own controls in
  `simulator/witness-board-*-gate.mjs --selftest`). Equivalent mutants are possible; none was identified.

| id | edit | guarantee that fails | lemma module that fails | other goals declaration | result |
|---|---|---|---|---|---|
| WB-01 | enter does not refuse a key already on the board | `every_refusal_name_is_reachable` | `Support:theorem enter_eq`, `Support:theorem enter_ok_iff` | none | killed |
| WB-02 | update of an absent key is accepted as an entry | `every_refusal_name_is_reachable`, `update_off_board_refused` | `Support:theorem update_eq`, `Support:theorem update_ok_iff` | none | killed |
| WB-03 | signature guard removed from the record check | `enter_with_unverified_signature_refused`, `every_refusal_name_is_reachable`, `record_refusal_follows_guard_order` | `Support:theorem recordRefusal_none_iff` | none | killed |
| WB-04 | identifier guard removed from the record check | `enter_naming_another_witness_refused`, `every_refusal_name_is_reachable`, `record_refusal_follows_guard_order` | `Support:theorem recordRefusal_none_iff` | none | killed |
| WB-05 | date guard removed from the record check | `enter_with_malformed_date_refused`, `every_refusal_name_is_reachable`, `record_refusal_follows_guard_order` | `Support:theorem recordRefusal_none_iff` | none | killed |
| WB-06 | an update with the same instant is accepted | `every_refusal_name_is_reachable`, `newer_instant_replaces`, `older_or_same_instant_refused` | `Support:theorem newerThan_iff` | none | killed |
| WB-07 | an update is accepted when its text sorts later | `newer_instant_replaces`, `older_or_same_instant_refused`, `outcome_depends_on_the_instant_only` | `Support:theorem newerThan_iff` | none | killed |
| WB-08 | the offset is not applied to the instant | `one_instant_at_two_offsets`, `text_order_and_instant_order_disagree` | `Calendar:theorem instant_lt_iff_lex` | none | killed |
| WB-09 | an entry with no parse is replaced | none | `Support:theorem newerThan_iff` | none | killed |
| WB-10 | an update replaces every entry | none | `Support:theorem get_replace`, `Support:theorem keys_replace` | none | killed |
| WB-11 | an enter files the record under its identifier | `every_refusal_name_is_reachable` | `Support:theorem enter_eq`, `Support:theorem enter_ok_iff` | none | killed |
| WB-12 | a stale update is refused with another name | `every_refusal_name_is_reachable`, `older_or_same_instant_refused` | `Support:theorem update_eq` | none | killed |
| WB-13 | month lower bound 0 | `every_range_check_refuses` | `Calendar:theorem parse_in_range` | none | killed |
| WB-14 | month upper bound 13 | `every_range_check_refuses` | `Calendar:theorem parse_in_range` | none | killed |
| WB-15 | day lower bound 0 | `every_range_check_refuses` | `Calendar:theorem parse_in_range` | none | killed |
| WB-16 | day upper bound 31 for every month | `every_range_check_refuses` | `Calendar:theorem parse_in_range` | none | killed |
| WB-17 | hour upper bound 24 | `every_range_check_refuses` | `Calendar:theorem parse_in_range` | none | killed |
| WB-18 | minute upper bound 60 | `every_range_check_refuses` | `Calendar:theorem parse_in_range` | none | killed |
| WB-19 | second upper bound 60 | `every_range_check_refuses` | `Calendar:theorem parse_in_range` | none | killed |
| WB-20 | offset hour upper bound 24 | `every_range_check_refuses` | `Calendar:theorem parse_in_range` | none | killed |
| WB-21 | offset minute upper bound 60 | `every_range_check_refuses` | `Calendar:theorem parse_in_range` | none | killed |
| WB-22 | the century rule of the leap year dropped | `every_range_check_refuses` | `Calendar:theorem yearLength_eq` | none | killed |
| WB-23 | the 400-year rule of the leap year dropped | `every_range_check_refuses` | `Calendar:theorem yearLength_eq` | none | killed |
| WB-24 | the sign - is read as + | `one_instant_at_two_offsets`, `text_order_and_instant_order_disagree` | `Calendar:theorem parse_shape` | none | killed |
| WB-25 | any character in the place of T | `every_other_form_is_malformed` | `Calendar:theorem parse_shape` | none | killed |
| WB-26 | any character in the place of the offset sign | `every_other_form_is_malformed` | `Calendar:theorem parse_shape` | none | killed |
| WB-27 | any character in the place of the offset colon | none | `Calendar:theorem parse_shape` | none | killed |
| WB-28 | March starts one day late in a common year | none | `Calendar:theorem month_gap` | none | killed |
| WB-29 | the century count of the year formula is off by one | none | `Calendar:theorem daysBeforeYear_succ` | none | killed |
| WB-30 | the offset sign of the instant is inverted | `one_instant_at_two_offsets`, `text_order_and_instant_order_disagree` | none | none | killed |
| WB-31 | the instant ignores the fraction | none | `Calendar:theorem instant_lt_iff_lex` | none | killed |
| WB-32 | the instant ignores the second | none | `Calendar:theorem instant_lt_iff_lex` | none | killed |
| WB-33* | the derivation code of the identifier is D | `every_refusal_name_is_reachable` | `Identifier:theorem witnessId_round_trip` | none | killed |
| WB-34* | the key bytes are not pre-padded before the base64 encoding | `every_refusal_name_is_reachable` | `Identifier:theorem witnessId_round_trip` | none | killed |
| WB-35* | the last two characters of the alphabet are + and / | `every_refusal_name_is_reachable`, `observed_witness_identifiers_round_trip` | none | none | killed |
| WB-36* | a key text of any length has an identifier | `key_text_that_is_not_32_hex_bytes_has_no_identifier` | `Identifier:theorem witnessId_round_trip` | none | killed |
| WB-37* | upper-case hexadecimal digits are read | `key_text_that_is_not_32_hex_bytes_has_no_identifier` | `Identifier:theorem hexVal_inj`, `Identifier:theorem hexVal_lt` | none | killed |
