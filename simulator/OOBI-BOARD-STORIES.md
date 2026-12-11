# OOBI board: the stories to play

The fifteen stories of `specs/722-oobi-board/spec.md`, each played on the simulator page
(`docs/simulator/oobi-board/index.html`) from the corpus the Lean driver emits. A story is a
trunk that ends where its meaning lands, with forks played from a step in the middle for the
refusals it teaches.

| story | what is played | guarantee it exhibits |
|---|---|---|
| 1 | A controller mints its own entry, target and writer the same, with its agent OOBI | `mint_accepted_exactly_when_every_output_is_valid` |
| 2 | A booked benefactor mints an entry for a target it does not control, with a witness OOBI | `mint_accepted_exactly_when_every_output_is_valid` |
| 3 | A writer mints three entries for three targets in one step | `mint_adds_exactly_its_outputs` |
| 4 | The writer updates its entry with a later date and a new OOBI | `later_instant_replaces` |
| 5 | An update with an older date is refused | `older_or_same_instant_refused` |
| 6 | An update with the same instant written at another offset is refused | `outcome_depends_on_the_instant_only` |
| 7 | An update by another writer is refused | `update_by_an_unauthenticated_writer_refused` |
| 8 | A mint whose token name does not start with the target prefix is refused | `mint_with_wrong_token_prefix_refused` |
| 9 | A mint without the deposit is refused | `mint_without_the_deposit_refused` |
| 10 | The writer burns its entry: half the deposit to the writer, half to the treasury | `burn_splits_the_deposit_in_half` |
| 11 | A burn by someone else, or with the wrong split, is refused | `burn_by_someone_else_refused`, `burn_with_the_wrong_split_refused` |
| 12 | Two entries for one pair live side by side; updating one leaves the other | `two_entries_for_one_pair_live_side_by_side`, `other_entries_untouched` |
| 13 | The writer rotates its keys; under the introduction rule the old keys can no longer update | `old_keys_cannot_authenticate_after_rotation` |
| 14 | With witness records on, anyone posts a witness's own signed address record | `anyone_posts_a_signed_witness_record` |
| 15 | A malformed date is refused | `mint_with_malformed_date_refused` |

The three switches of the specification are on the page: the writer rule (signed introduction or
named Cardano key), the deposit, and whether witness address records are an entry kind.
