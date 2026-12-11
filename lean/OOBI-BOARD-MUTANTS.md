# OOBI board mutant ledger

One single-edit mutant per guard of `lean/CardanoKeri/OobiBoard.lean` and per range check and
step of the date of `lean/CardanoKeri/OobiBoardDate.lean`. The run is
`node lean/oobi-board-mutants.mjs` (inside `nix shell .#lean nixpkgs#nodejs`) and this page is
`node lean/oobi-board-mutants-ledger.mjs <run logs>`. The runner applies one edit at a time,
builds the model and the support modules, elaborates `OobiBoardGoals.lean` and names each failing
declaration qualified by its file; the unedited tree is the control.

- A mutant is **killed** when at least one declaration fails to build, named by file and
  declaration. An edit that does not apply once, or a model that does not build, is not counted.
- The column "owner" is the theorem the mutant is expected to redden; "guarantee that fails" is
  what the run observed in `OobiBoardGoals.lean`; "other declaration" is a failing declaration of
  another module.
- No run yet: every row is pending.
- Runner SHA-256: `bb287c98c5dc5dbdd1fae0d8b864b08a189ecf7418c7c01e7b0a42612888a1c1`
- Goals SHA-256 at this page: `755a9e62fd43c5d42ff09841424978b05fe1f3b2868ccaa4167e05c1fa445405`
- Limits: a finite list of single edits; mutants of the proof lemmas, of the JSON driver and of
  the simulator are outside it (the simulator has its own controls in
  `simulator/oobi-board-*-gate.mjs --selftest`). Equivalent mutants are possible.

| id | edit | owner | guarantee that fails | other declaration | result |
|---|---|---|---|---|---|
| OB-01 | a mint of no output is accepted | `mint_of_nothing_refused` | pending | pending | pending |
| OB-02 | the witness-record switch is ignored on a mint | `witness_record_refused_when_switched_off` | pending | pending | pending |
| OB-03 | the token-name prefix is not checked on a mint | `mint_with_wrong_token_prefix_refused` | pending | pending | pending |
| OB-04 | the token-name prefix is taken from the writer, not the target | `output_is_valid_exactly_when_every_check_holds` | pending | pending | pending |
| OB-05 | the date is not checked on a mint | `mint_with_malformed_date_refused` | pending | pending | pending |
| OB-06 | the deposit is not checked on a mint | `mint_without_the_deposit_refused` | pending | pending | pending |
| OB-07 | a mint that pays more than the deposit is accepted | `output_is_valid_exactly_when_every_check_holds` | pending | pending | pending |
| OB-08 | the board address is not checked on a mint | `mint_off_the_board_address_refused` | pending | pending | pending |
| OB-09 | the writer is not authenticated on a mint | `mint_by_an_unauthenticated_writer_refused` | pending | pending | pending |
| OB-10 | a mint checks its first output only | `mint_is_all_or_nothing` | pending | pending | pending |
| OB-11 | a mint does not move the next identity | `reachable_entries_have_distinct_identities` | pending | pending | pending |
| OB-12 | an update of an identity that is not live is accepted | `update_of_a_missing_entry_refused` | pending | pending | pending |
| OB-13 | an update may change the kind | `update_is_valid_exactly_when_every_check_holds` | pending | pending | pending |
| OB-14 | an update may change the token name | `update_is_valid_exactly_when_every_check_holds` | pending | pending | pending |
| OB-15 | an update may change the target | `update_cannot_change_target_or_writer` | pending | pending | pending |
| OB-16 | an update may change the writer | `update_cannot_change_target_or_writer` | pending | pending | pending |
| OB-17 | an update may change the named key | `update_cannot_change_target_or_writer` | pending | pending | pending |
| OB-18 | the date is not checked on an update | `update_is_valid_exactly_when_every_check_holds` | pending | pending | pending |
| OB-19 | an update may change the deposit | `update_is_valid_exactly_when_every_check_holds` | pending | pending | pending |
| OB-20 | the board address is not checked on an update | `update_is_valid_exactly_when_every_check_holds` | pending | pending | pending |
| OB-21 | the writer is not authenticated on an update | `update_by_an_unauthenticated_writer_refused` | pending | pending | pending |
| OB-22 | an update authenticates the old datum, not the new one | `update_by_an_unauthenticated_writer_refused` | pending | pending | pending |
| OB-23 | an update with the same instant is accepted | `older_or_same_instant_refused` | pending | pending | pending |
| OB-24 | an update is accepted when its text sorts later | `later_instant_replaces` | pending | pending | pending |
| OB-25 | a stale update is refused with another name | `older_or_same_instant_refused` | pending | pending | pending |
| OB-26 | an update replaces every entry | `other_entries_untouched` | pending | pending | pending |
| OB-27 | an update resets the deposit of its entry | `accepted_update_keeps_what_is_fixed_and_moves_the_instant` | pending | pending | pending |
| OB-28 | a witness record may be burned | `burn_of_a_witness_record_refused` | pending | pending | pending |
| OB-29 | the writer is not authorized on a burn | `burn_by_someone_else_refused` | pending | pending | pending |
| OB-30 | a burn may pay the writer less than half | `burn_paying_the_writer_other_than_half_refused` | pending | pending | pending |
| OB-31 | a burn may donate less than half to the treasury | `burn_with_the_donation_not_half_refused` | pending | pending | pending |
| OB-32 | a burn may keep the board token | `burn_that_keeps_the_token_refused` | pending | pending | pending |
| OB-33 | a burn leaves the entry on the board | `burned_entry_is_gone` | pending | pending | pending |
| OB-34 | a burn removes every other entry | `other_entries_untouched` | pending | pending | pending |
| OB-35 | a witness record may be about another identifier | `writer_is_authenticated_exactly_when_the_selected_rule_accepts` | pending | pending | pending |
| OB-36 | a witness record needs no signature of its witness | `anyone_posts_a_signed_witness_record` | pending | pending | pending |
| OB-37 | a writer that is not live is authenticated | `writer_is_authenticated_exactly_when_the_selected_rule_accepts` | pending | pending | pending |
| OB-38 | a writer with no checkpoint is authenticated | `writer_is_authenticated_exactly_when_the_selected_rule_accepts` | pending | pending | pending |
| OB-39 | an introduction signed by no key is authenticated | `signers_that_do_not_satisfy_the_threshold_refused` | pending | pending | pending |
| OB-40 | the named key is not required to sign | `writer_is_authenticated_exactly_when_the_selected_rule_accepts` | pending | pending | pending |
| OB-41 | a datum that names no key is authenticated under the named-key rule | `writer_is_authenticated_exactly_when_the_selected_rule_accepts` | pending | pending | pending |
| OB-42 | a rotation keeps the old keys | `old_keys_cannot_authenticate_after_rotation` | pending | pending | pending |
| OB-43 | a board step changes the view | `board_steps_never_change_the_view` | pending | pending | pending |
| OB-44 | an environment move changes the board | `environment_moves_never_change_the_board` | pending | pending | pending |
| OB-45 | the signing threshold is ignored: one signing key suffices | `one_key_of_a_two_of_two_checkpoint_is_refused` | pending | pending | pending |
| OB-46 | the weights of a threshold are counted as signatures | `the_heavy_key_of_a_weighted_checkpoint_speaks_for_it_and_the_light_key_does_not` | pending | pending | pending |
| OB-47 | every key of the checkpoint counts as signing | `one_key_of_a_two_of_two_checkpoint_is_refused` | pending | pending | pending |
| OB-48 | a burn reads the evidence that published the entry | `burn_reads_no_publication_evidence` | pending | pending | pending |
| OB-49 | a withdrawal does not name the payment destination | `a_withdrawal_authorizes_only_this_entry_this_date_and_this_destination` | pending | pending | pending |
| OB-50 | a withdrawal does not name the entry | `a_withdrawal_authorizes_only_this_entry_this_date_and_this_destination` | pending | pending | pending |
| OB-51 | a withdrawal does not name the date of the datum | `a_withdrawal_authorizes_only_this_entry_this_date_and_this_destination` | pending | pending | pending |
| OB-52 | the treasury donation is not checked on a burn | `burn_with_the_donation_not_half_refused` | pending | pending | pending |
| OB-53 | the payment to the writer is not checked on a burn | `burn_paying_the_writer_other_than_half_refused` | pending | pending | pending |
| OB-54 | a rotation keeps the old threshold | `old_keys_cannot_authenticate_after_rotation` | pending | pending | pending |
| OB-55 | a roster with a repeated key is booked | `booking_refuses_a_roster_the_registry_would_not_admit` | pending | pending | pending |
| OB-56 | a roster with no key is booked | `booking_refuses_a_roster_the_registry_would_not_admit` | pending | pending | pending |
| OB-57 | a count of zero is booked | `booking_refuses_a_roster_the_registry_would_not_admit` | pending | pending | pending |
| OB-58 | a count above the number of keys is booked | `booking_refuses_a_roster_the_registry_would_not_admit` | pending | pending | pending |
| OB-59 | a weighted rule that is not admitted is booked | `booking_refuses_a_roster_the_registry_would_not_admit` | pending | pending | pending |
| OB-60 | a weighted rule whose clauses do not partition the keys is booked | `booking_refuses_a_roster_the_registry_would_not_admit` | pending | pending | pending |
| OB-61 | a weight above one is booked | `booking_refuses_a_roster_the_registry_would_not_admit` | pending | pending | pending |
| OB-62 | a rotation to a roster the registry would not admit is accepted | `rotation_refuses_a_roster_the_registry_would_not_admit` | pending | pending | pending |
| OB-63 | a booking of a roster the registry would not admit is accepted | `booking_refuses_a_roster_the_registry_would_not_admit` | pending | pending | pending |
| OB-D01 | month lower bound 0 | `every_range_check_refuses` | pending | pending | pending |
| OB-D02 | month upper bound 13 | `every_range_check_refuses` | pending | pending | pending |
| OB-D03 | day lower bound 0 | `every_range_check_refuses` | pending | pending | pending |
| OB-D04 | day upper bound 31 for every month | `every_range_check_refuses` | pending | pending | pending |
| OB-D05 | hour upper bound 24 | `every_range_check_refuses` | pending | pending | pending |
| OB-D06 | minute upper bound 60 | `every_range_check_refuses` | pending | pending | pending |
| OB-D07 | second upper bound 60 | `every_range_check_refuses` | pending | pending | pending |
| OB-D08 | offset hour upper bound 24 | `every_range_check_refuses` | pending | pending | pending |
| OB-D09 | offset minute upper bound 60 | `every_range_check_refuses` | pending | pending | pending |
| OB-D10 | the century rule of the leap year dropped | `every_range_check_refuses` | pending | pending | pending |
| OB-D11 | the 400-year rule of the leap year dropped | `every_range_check_refuses` | pending | pending | pending |
| OB-D12 | the sign - is read as + | `one_instant_at_two_offsets` | pending | pending | pending |
| OB-D13 | any character in the place of T | `every_other_form_is_malformed` | pending | pending | pending |
| OB-D14 | any character in the place of the offset sign | `every_other_form_is_malformed` | pending | pending | pending |
| OB-D15 | any character in the place of the offset colon | `every_other_form_is_malformed` | pending | pending | pending |
| OB-D16 | March starts one day late in a common year | `every_month_starts_one_day_after_the_one_before_it_ends` | pending | pending | pending |
| OB-D17 | the century count of the year formula is off by one | `text_order_is_instant_order_at_utc` | pending | pending | pending |
| OB-D18 | the offset is not applied to the instant | `one_instant_at_two_offsets` | pending | pending | pending |
| OB-D19 | the offset sign of the instant is inverted | `one_instant_at_two_offsets` | pending | pending | pending |
| OB-D20 | the instant ignores the fraction | `text_order_is_instant_order_at_utc` | pending | pending | pending |
| OB-D21 | the instant ignores the second | `text_order_is_instant_order_at_utc` | pending | pending | pending |
| OB-D22 | the digit range starts below 0 | `every_other_form_is_malformed` | pending | pending | pending |
| OB-D23 | the digit range ends above 9 | `every_other_form_is_malformed` | pending | pending | pending |
