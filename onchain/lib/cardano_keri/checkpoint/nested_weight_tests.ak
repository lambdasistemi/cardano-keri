//// Nested weights (a group of keys inside a weighted clause): a group consumes one key position per member in list order and
//// contributes its outer fraction once, when the weights of its signed members sum to at least one. The accept and refuse
//// cases follow the model's nested examples (`DuplicityExamples`); flat weights keep the bytes they always had.

use aiken/cbor
use cardano_keri/checkpoint/registration.{respell_threshold}
use cardano_keri/checkpoint/threshold.{
  DeclarationWidth, EmptyClause, Fraction, Group, Invalid, NonPositiveDen,
  OverUnityWeight, PartitionMismatch, Threshold, UnsatisfiableClause, Valid,
  Weight, Weighted, evaluate, next_declaration_well_formed, well_formed,
}

const k1: ByteArray =
  #"0101010101010101010101010101010101010101010101010101010101010101"

const k2: ByteArray =
  #"0202020202020202020202020202020202020202020202020202020202020202"

const k3: ByteArray =
  #"0303030303030303030303030303030303030303030303030303030303030303"

const half: Fraction = Fraction { num: 1, den: 2 }

// one group of two members worth half each, contributing half, beside a key worth half
fn nested() -> Threshold {
  Weighted(
    [[Group { outer: half, members: [half, half] }, Weight { num: 1, den: 2 }]],
  )
}

// ---------------------------------------------------------
// The wire: flat weights unchanged, a group is constructor 1
// ---------------------------------------------------------

test a_flat_weight_keeps_its_bytes() {
  cbor.serialise(
    Weighted([[Weight { num: 1, den: 2 }, Weight { num: 1, den: 2 }]]),
  ) == #"d87a9f9f9fd8799f0102ffd8799f0102ffffffff"
}

test a_group_weight_is_constructor_one_of_the_outer_fraction_and_the_member_list() {
  cbor.serialise(nested()) == #"d87a9f9f9fd87a9fd8799f0102ff9fd8799f0102ffd8799f0102ffffffd8799f0102ffffffff"
}

test the_nested_data_reads_back_as_the_threshold() {
  let data: Data = nested()
  expect back: Threshold = data
  back == nested()
}

test a_flat_data_reads_back_as_flat_weights() {
  let flat = Weighted([[Weight { num: 1, den: 2 }, Weight { num: 1, den: 2 }]])
  let data: Data = flat
  expect back: Threshold = data
  back == flat
}

// ---------------------------------------------------------
// Evaluation
// ---------------------------------------------------------

test the_whole_group_and_the_key_satisfy() {
  evaluate(nested(), 3, [0, 1, 2])
}

test the_group_without_its_second_member_is_insufficient() {
  !evaluate(nested(), 3, [0, 2])
}

test the_key_alone_is_insufficient() {
  !evaluate(nested(), 3, [2])
}

test the_group_alone_is_insufficient() {
  !evaluate(nested(), 3, [0, 1])
}

test signers_out_of_the_group_width_do_not_count() {
  !evaluate(nested(), 3, [0, 3, 4])
}

test a_group_is_at_its_positions_when_it_follows_a_key() {
  let t = Weighted(
    [[Weight { num: 1, den: 2 }, Group { outer: half, members: [half, half] }]],
  )
  evaluate(t, 3, [0, 1, 2]) && !evaluate(t, 3, [0, 1]) && !evaluate(
    t,
    3,
    [1, 2],
  )
}

test clauses_are_each_satisfied_with_groups_in_either() {
  let t = Weighted(
    [
      [Weight { num: 1, den: 1 }],
      [Group { outer: Fraction { num: 1, den: 1 }, members: [half, half] }],
    ],
  )
  evaluate(t, 3, [0, 1, 2]) && !evaluate(t, 3, [0, 1]) && !evaluate(
    t,
    3,
    [1, 2],
  )
}

test a_rule_whose_width_is_not_the_key_count_is_never_satisfied() {
  !evaluate(nested(), 2, [0, 1]) && !evaluate(nested(), 4, [0, 1, 2, 3])
}

test a_group_with_no_member_is_never_satisfied() {
  let t = Weighted(
    [[Group { outer: Fraction { num: 1, den: 1 }, members: [] }]],
  )
  !evaluate(t, 0, [])
}

test a_member_without_a_positive_denominator_never_authorizes() {
  let t = Weighted(
    [
      [
        Group {
          outer: Fraction { num: 1, den: 1 },
          members: [Fraction { num: 1, den: 0 }, half],
        },
      ],
    ],
  )
  !evaluate(t, 2, [0, 1])
}

// ---------------------------------------------------------
// Well-formedness and the declaration of next commitments
// ---------------------------------------------------------

test the_nested_example_is_well_formed_over_three_keys() {
  well_formed([k1, k2, k3], nested()) == Valid
}

test a_group_is_counted_by_its_members_in_the_width() {
  well_formed([k1, k2], nested()) == Invalid(PartitionMismatch)
}

test members_that_cannot_reach_one_are_refused() {
  let t = Weighted(
    [
      [
        Group {
          outer: Fraction { num: 1, den: 1 },
          members: [half, Fraction { num: 1, den: 4 }],
        },
      ],
    ],
  )
  well_formed([k1, k2], t) == Invalid(UnsatisfiableClause)
}

test a_clause_whose_outer_weights_cannot_reach_one_is_refused() {
  let t = Weighted(
    [
      [
        Group { outer: Fraction { num: 1, den: 4 }, members: [half, half] },
        Weight { num: 1, den: 2 },
      ],
    ],
  )
  well_formed([k1, k2, k3], t) == Invalid(UnsatisfiableClause)
}

test a_group_with_no_member_is_refused() {
  let t = Weighted(
    [[Group { outer: half, members: [] }, Weight { num: 1, den: 1 }]],
  )
  well_formed([k1], t) == Invalid(EmptyClause)
}

test an_over_unity_member_is_refused() {
  let t = Weighted(
    [
      [
        Group {
          outer: Fraction { num: 1, den: 1 },
          members: [Fraction { num: 3, den: 2 }, half],
        },
      ],
    ],
  )
  well_formed([k1, k2], t) == Invalid(OverUnityWeight)
}

test a_member_with_a_zero_denominator_is_refused() {
  let t = Weighted(
    [
      [
        Group {
          outer: Fraction { num: 1, den: 1 },
          members: [Fraction { num: 1, den: 0 }, half],
        },
      ],
    ],
  )
  well_formed([k1, k2], t) == Invalid(NonPositiveDen)
}

test a_declaration_of_next_commitments_may_hold_a_group() {
  next_declaration_well_formed([k1, k2, k3], nested()) == Valid
}

test a_declaration_wider_than_its_commitments_is_refused() {
  next_declaration_well_formed([k1, k2], nested()) == Invalid(DeclarationWidth)
}

// ---------------------------------------------------------
// The spelling of the threshold in the event
// ---------------------------------------------------------

test a_group_is_spelled_as_the_object_of_its_weight_to_its_members() {
  respell_threshold(nested()) == "[{\"1/2\":[\"1/2\",\"1/2\"]},\"1/2\"]"
}

test flat_weights_keep_their_spelling() {
  respell_threshold(
    Weighted([[Weight { num: 1, den: 2 }, Weight { num: 1, den: 2 }]]),
  ) == "[\"1/2\",\"1/2\"]"
}
