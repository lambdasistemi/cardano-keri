# Witness board mutant ledger (draft)

One single-edit mutant per guard of `lean/CardanoKeri/WitnessBoard.lean` and one per range
check of the date parser. A mutant is killed when the named theorem no longer builds in
`lean/CardanoKeri/WitnessBoardGoals.lean`. Results are filled in by the campaign run.

| id | edit | owning theorem | result |
|---|---|---|---|
| WB-01 | enter does not refuse a key already on the board | `enter_on_board_refused` | pending |
| WB-02 | update of an absent key is accepted as an entry | `update_off_board_refused` | pending |
| WB-03 | signature guard removed from the record check | `enter_with_unverified_signature_refused` | pending |
| WB-04 | identifier guard removed from the record check | `enter_naming_another_witness_refused` | pending |
| WB-05 | date guard removed from the record check | `enter_with_malformed_date_refused` | pending |
| WB-06 | an update with the same instant is accepted | `older_or_same_instant_refused` | pending |
| WB-07 | an update is accepted when its text sorts later | `newer_instant_replaces` | pending |
| WB-08 | the offset is not applied to the instant | `one_instant_at_two_offsets` | pending |
| WB-09 | an entry with no parse is replaced | `accepted_update_is_valid_and_later` | pending |
| WB-10 | an update replaces every entry | `other_entries_untouched` | pending |
| WB-11 | an enter files the record under its `eid` | `enter_accepted_exactly_when_key_absent_and_record_valid` | pending |
| WB-12 | a stale update is refused with another name | `older_or_same_instant_refused` | pending |
| WB-13 | month lower bound 0 | `every_range_check_refuses` | pending |
| WB-14 | month upper bound 13 | `every_range_check_refuses` | pending |
| WB-15 | day lower bound 0 | `every_range_check_refuses` | pending |
| WB-16 | day upper bound 31 for every month | `every_range_check_refuses` | pending |
| WB-17 | hour upper bound 24 | `every_range_check_refuses` | pending |
| WB-18 | minute upper bound 60 | `every_range_check_refuses` | pending |
| WB-19 | second upper bound 60 | `every_range_check_refuses` | pending |
| WB-20 | offset hour upper bound 24 | `every_range_check_refuses` | pending |
| WB-21 | offset minute upper bound 60 | `every_range_check_refuses` | pending |
| WB-22 | the century rule of the leap year dropped | `every_range_check_refuses` | pending |
| WB-23 | the 400-year rule of the leap year dropped | `every_range_check_refuses` | pending |
| WB-24 | the sign `-` is read as `+` | `one_instant_at_two_offsets` | pending |
| WB-25 | a lower-case `t` is accepted | `every_other_form_is_malformed` | pending |
