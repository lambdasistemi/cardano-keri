//// Theorem stories and clause tables of the freshness consumer check (#731), over the library of
//// `cardano_keri/freshness`. Each story names the Lean theorem of
//// `lean/CardanoKeri/Freshness/Goals.lean` it exhibits and is written Given / When / Then. The verdicts of the
//// oracle itself are in `freshness_vectors` (the Lean `step` cells, generated); the tables here are the
//// theorems' own statements.

use aiken/builtin
use aiken/collection/list
use aiken/primitive/bytearray
use cardano/address.{Address, VerificationKey}
use cardano/assets
use cardano/transaction.{InlineDatum, NoDatum, Output}
use cardano_keri/checkpoint/datum.{CheckpointLive, KeyMaterial, write}
use cardano_keri/checkpoint/threshold.{Unweighted}
use cardano_keri/freshness.{
  Accepted, Attestation, Comparison, Establishment, Keys, LatestEvent,
  NoAttestation, NotCheckpointState, NotLatestEvent, NotMinted,
  PresentedAttestation, Refused, Requirement, TooFewWitnesses, TooOld, Verdict,
  attestation_name, fresh, serialise_attestation, wallet_fresh,
  wallet_requirement,
}
use cardano_keri/freshness_vectors as vec

// ---------------------------------------------------------------------
// The world of the stories
// ---------------------------------------------------------------------

const policy: ByteArray =
  #"a7a7a7a7a7a7a7a7a7a7a7a7a7a7a7a7a7a7a7a7a7a7a7a7a7a7a7a7"

const registry: ByteArray =
  #"b8b8b8b8b8b8b8b8b8b8b8b8b8b8b8b8b8b8b8b8b8b8b8b8b8b8b8b8b8b8b8b8"

const aid: ByteArray = "EAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA"

/// One key digest standing for the Lean `Key` n.
fn key(n: Int) -> ByteArray {
  builtin.integer_to_bytearray(True, 32, n)
}

fn threshold_data(m: Int) -> Data {
  let t: Data = Unweighted(m)
  t
}

fn keys(n: Int) -> Keys {
  Keys { digests: [key(n)], threshold: threshold_data(1) }
}

/// The version 2 Live datum of a checkpoint at `sn`, holding `cur` and `next`.
fn checkpoint(sn: Int, cur: Int, next: Int) -> Data {
  write(
    CheckpointLive {
      aid,
      sn,
      epoch: 0,
      poisoned: False,
      frozen: False,
      born_at: 0,
      refund_to: #"00",
      topped_up: False,
      keys: KeyMaterial {
        cur_keys: [key(cur)],
        cur_threshold: Unweighted(1),
        next_keys: [key(next)],
        next_threshold: Unweighted(1),
        witnesses: [],
        toad: 0,
      },
    },
  )
}

/// The attestation of the stories: latest event 4, establishment event 3, keys 11 and 12, oldest reply at
/// `attested_at`, three witnesses.
fn facts(ee: Int) -> PresentedAttestation {
  PresentedAttestation {
    registry,
    aid,
    attestation: Attestation {
      s: 4,
      d: key(404),
      ee,
      k: keys(11),
      n: keys(12),
      attested_at: 1_000_000,
      count: 3,
    },
  }
}

fn held_token(p: PresentedAttestation, holder: Int, with_datum: Bool) -> Output {
  Output {
    address: Address {
      payment_credential: VerificationKey(
        builtin.blake2b_224(builtin.integer_to_bytearray(True, 1, holder)),
      ),
      stake_credential: None,
    },
    value: assets.from_asset(policy, attestation_name(p), 1),
    datum: if with_datum {
      InlineDatum(checkpoint(0, 0, 0))
    } else {
      NoDatum
    },
    reference_script: None,
  }
}

fn require(min_count: Int, max_age: Int) -> Option<Requirement> {
  Some(Requirement { min_count, max_age })
}

fn run(
  requirement: Option<Requirement>,
  comparison: Comparison,
  upper: Int,
  presented: Option<PresentedAttestation>,
  cp: Data,
  held: List<Output>,
) -> Verdict {
  fresh(policy, registry, requirement, comparison, upper, presented, cp, held)
}

// ---------------------------------------------------------------------
// fresh_ok_iff and fresh_refusals: the clause table
// ---------------------------------------------------------------------

/// The seven clauses of Lean `fresh` as flags: requirement present (otherwise accepted outright), attestation
/// presented, minted, checkpoint decodes as Live, names the checkpoint, is the latest event, count suffices,
/// not too old.
type Clauses {
  required: Bool,
  presented: Bool,
  minted: Bool,
  decodes: Bool,
  names: Bool,
  latest: Bool,
  enough: Bool,
  young: Bool,
}

/// Every one of the 2^8 flag combinations.
fn all_clauses() -> List<Clauses> {
  let bools = [True, False]
  list.flat_map(
    bools,
    fn(required) {
      list.flat_map(
        bools,
        fn(presented) {
          list.flat_map(
            bools,
            fn(minted) {
              list.flat_map(
                bools,
                fn(decodes) {
                  list.flat_map(
                    bools,
                    fn(names) {
                      list.flat_map(
                        bools,
                        fn(latest) {
                          list.flat_map(
                            bools,
                            fn(enough) {
                              list.map(
                                bools,
                                fn(young) {
                                  Clauses {
                                    required,
                                    presented,
                                    minted,
                                    decodes,
                                    names,
                                    latest,
                                    enough,
                                    young,
                                  }
                                },
                              )
                            },
                          )
                        },
                      )
                    },
                  )
                },
              )
            },
          )
        },
      )
    },
  )
}

/// The inputs realising a flag combination. Establishment 3, keys 11/12; the oldest reply is at 1_000_000 and the
/// window is 60_000 ms, so an upper bound of 1_060_000 is young and 1_060_001 is too old. For the latest-event
/// comparison the log entry at view 4 has said 404; an unnamed latest event is a different said.
fn realise(c: Clauses) -> Verdict {
  let sn = if c.names {
    3
  } else {
    2
  }
  let cp = if c.decodes {
    checkpoint(sn, 11, 12)
  } else {
    write_convicted()
  }
  let p = facts(3)
  let held = if c.minted {
    [held_token(p, 0, False)]
  } else {
    []
  }
  let comparison = LatestEvent {
    view: 4,
    said: Some(
      if c.latest {
        key(404)
      } else {
        key(405)
      },
    ),
  }
  run(
    if c.required {
      require(
        if c.enough {
          3
        } else {
          4
        },
        60_000,
      )
    } else {
      None
    },
    comparison,
    if c.young {
      1_060_000
    } else {
      1_060_001
    },
    if c.presented {
      Some(p)
    } else {
      None
    },
    cp,
    held,
  )
}

/// A convicted datum: a checkpoint that decodes as no Live checkpoint (Lean `checkpointState = none`).
fn write_convicted() -> Data {
  datum.write(datum.CheckpointConvicted { aid, sn: 3, epoch: 0 })
}

/// Lean `fresh_ok_iff`: the right-hand side of the equivalence, as stated.
fn ok_iff(c: Clauses) -> Bool {
  !c.required || c.presented && c.minted && c.decodes && c.names && c.latest && c.enough && c.young
}

/// Lean `fresh_refusals` read as a chain: the clause that fails is the refusal when every clause before it holds;
/// the order is the Lean's.
fn expected_refusal(c: Clauses) -> Verdict {
  if !c.required {
    Accepted
  } else if !c.presented {
    Refused(NoAttestation)
  } else if !c.minted {
    Refused(NotMinted)
  } else if !c.decodes {
    Refused(NotCheckpointState)
  } else if !c.names {
    Refused(NotCheckpointState)
  } else if !c.latest {
    Refused(NotLatestEvent)
  } else if !c.enough {
    Refused(TooFewWitnesses)
  } else if !c.young {
    Refused(TooOld)
  } else {
    Accepted
  }
}

// Given any combination of the clauses of `fresh`; when the library judges the inputs realising it; then it
// accepts exactly when the Lean equivalence says (fresh_ok_iff).
test fresh_ok_iff_over_every_clause_combination() {
  list.length(all_clauses()) == 256 && list.all(
    all_clauses(),
    fn(c) { realise(c) == Accepted == ok_iff(c) },
  )
}

// Given any combination, when several clauses fail, then the refusal is the first failing clause in the Lean order
// and every refusal appears (fresh_refusals; refusal-order).
test fresh_refusals_first_failing_clause_in_lean_order() {
  list.all(all_clauses(), fn(c) { realise(c) == expected_refusal(c) })
}

// Given the 256 combinations, then each of the six refusals and the accepted verdict is realised by at least one
// (the check cannot pass on a table that never refuses).
test every_refusal_is_realised() {
  let verdicts = list.map(all_clauses(), realise)
  list.all(
    [
      Accepted,
      Refused(NoAttestation),
      Refused(NotMinted),
      Refused(NotCheckpointState),
      Refused(NotLatestEvent),
      Refused(TooFewWitnesses),
      Refused(TooOld),
    ],
    fn(v) { list.has(verdicts, v) },
  )
}

// ---------------------------------------------------------------------
// no-requirement-accepts
// ---------------------------------------------------------------------

// Given a consumer with no requirement; when it is presented nothing, a garbage checkpoint and no token; then it
// accepts.
test no_requirement_accepts_with_nothing() {
  let garbage: Data = builtin.i_data(7)
  run(None, Establishment, 0, None, garbage, []) == Accepted && run(
    None,
    LatestEvent { view: 9, said: None },
    999_999_999,
    Some(facts(0)),
    write_convicted(),
    [],
  ) == Accepted
}

// ---------------------------------------------------------------------
// one_attestation_two_maximum_ages
// ---------------------------------------------------------------------

// Given one attestation held on chain; when two consumers with the same minimum count and different maximum ages
// judge it at the same upper bound; then the larger accepts and the smaller refuses as too old.
test one_attestation_two_maximum_ages() {
  let p = facts(3)
  let held = [held_token(p, 0, False)]
  let cp = checkpoint(3, 11, 12)
  let patient = run(
    require(2, 600_000),
    Establishment,
    1_300_000,
    Some(p),
    cp,
    held,
  )
  let strict = run(
    require(2, 60_000),
    Establishment,
    1_300_000,
    Some(p),
    cp,
    held,
  )
  patient == Accepted && strict == Refused(TooOld)
}

// ---------------------------------------------------------------------
// attestation_stops_matching_after_advance
// ---------------------------------------------------------------------

// Given an attestation accepted at the checkpoint it names; when the checkpoint advances to the next
// establishment event (new position, the next keys now current); then the same attestation, still held, is refused
// as not naming the checkpoint state.
test attestation_stops_matching_after_advance() {
  let p = facts(3)
  let held = [held_token(p, 0, False)]
  let before = checkpoint(3, 11, 12)
  let after = checkpoint(5, 12, 13)
  run(require(2, 600_000), Establishment, 1_200_000, Some(p), before, held) == Accepted && run(
    require(2, 600_000),
    Establishment,
    1_200_000,
    Some(p),
    after,
    held,
  ) == Refused(NotCheckpointState)
}

// ---------------------------------------------------------------------
// mismatched_attestation_refused_by_spend / _by_consume
// ---------------------------------------------------------------------

// Given a consumer requiring freshness and an attestation whose establishment event is not the checkpoint's;
// when it spends (establishment comparison) or consumes (latest-event comparison), token held or not; then it is
// refused, whatever the other facts.
test mismatched_attestation_refused_by_spend_and_consume() {
  let positions = [0, 1, 2, 4, 5, 9, 1_000]
  list.all(
    positions,
    fn(ee) {
      let p = facts(ee)
      let cp = checkpoint(3, 11, 12)
      let comparisons = [
        Establishment,
        LatestEvent { view: 4, said: Some(key(404)) },
      ]
      list.all(
        comparisons,
        fn(comparison) {
          list.all(
            [[], [held_token(p, 0, False)]],
            fn(held) {
              when
                run(
                  require(0, 1_000_000_000),
                  comparison,
                  1_000_000,
                  Some(p),
                  cp,
                  held,
                )
              is {
                Refused(_) -> True
                Accepted -> False
              }
            },
          )
        },
      )
    },
  )
}

// ---------------------------------------------------------------------
// fresh_acceptance_needs_a_token
// ---------------------------------------------------------------------

// Given a consumer requiring freshness and an attestation that otherwise satisfies every clause; when no output
// holds the token (none, only tokens of other attestations, a token of zero quantity); then it is refused as not
// minted; when one does, in any position, it accepts.
test fresh_acceptance_needs_a_token() {
  let p = facts(3)
  let other = PresentedAttestation {
    ..p,
    attestation: Attestation { ..p.attestation, count: 4 },
  }
  let zero = Output {
    ..held_token(p, 0, False),
    value: assets.from_asset(policy, attestation_name(p), 0),
  }
  let elsewhere = Output {
    ..held_token(p, 0, False),
    value: assets.from_asset(
      #"a8a8a8a8a8a8a8a8a8a8a8a8a8a8a8a8a8a8a8a8a8a8a8a8a8a8a8a8",
      attestation_name(p),
      1,
    ),
  }
  let cp = checkpoint(3, 11, 12)
  let judge = fn(held) {
    run(require(2, 600_000), Establishment, 1_200_000, Some(p), cp, held)
  }
  judge([]) == Refused(NotMinted) && judge([held_token(other, 0, False)]) == Refused(
    NotMinted,
  ) && judge([zero]) == Refused(NotMinted) && judge([elsewhere]) == Refused(
    NotMinted,
  ) && judge([held_token(p, 0, False)]) == Accepted && judge(
    [held_token(other, 0, False), held_token(p, 1, True)],
  ) == Accepted && judge([held_token(p, 2, False), held_token(other, 0, False)]) == Accepted
}

// ---------------------------------------------------------------------
// spend_keeps_tokens / spend_ignores_holder: reading consumes nothing
// ---------------------------------------------------------------------

// Given an accepted check; when the token's output is held by any party, with or without a datum, once or twice,
// before or after others; then the verdict is the same and the outputs are what they were (the check only reads
// them).
test spend_ignores_holder_and_keeps_tokens() {
  let p = facts(3)
  let cp = checkpoint(3, 11, 12)
  let holders = [0, 1, 2, 3, 200]
  let judge = fn(held) {
    run(require(2, 600_000), Establishment, 1_200_000, Some(p), cp, held)
  }
  list.all(
    holders,
    fn(h) {
      list.all(
        [True, False],
        fn(with_datum) {
          let token = held_token(p, h, with_datum)
          let before = [token]
          judge(before) == Accepted && before == [token] && judge(
            [token, token],
          ) == Accepted && judge([held_token(p, 9, False), token]) == Accepted
        },
      )
    },
  ) && judge([]) == Refused(NotMinted)
}

// ---------------------------------------------------------------------
// wallet-consumer
// ---------------------------------------------------------------------

// Given a window in minutes; when the wallet entry point judges; then it is `fresh` with no minimum count, the
// window in milliseconds and the establishment comparison.
test wallet_consumer_is_fresh_with_the_window() {
  let p = facts(3)
  let held = [held_token(p, 0, False)]
  let cp = checkpoint(3, 11, 12)
  let windows = [0, 1, 5, 60, 1_440]
  wallet_requirement(5) == Requirement { min_count: 0, max_age: 300_000 } && list.all(
    windows,
    fn(w) {
      list.all(
        [999_999, 1_000_000, 1_000_000 + w * 60_000, 1_000_001 + w * 60_000],
        fn(upper) {
          wallet_fresh(policy, registry, w, upper, Some(p), cp, held) == run(
            require(0, w * 60_000),
            Establishment,
            upper,
            Some(p),
            cp,
            held,
          )
        },
      )
    },
  ) && wallet_fresh(policy, registry, 5, 1_300_000, Some(p), cp, held) == Accepted && wallet_fresh(
    policy,
    registry,
    5,
    1_300_001,
    Some(p),
    cp,
    held,
  ) == Refused(TooOld) && wallet_fresh(policy, registry, 5, 0, None, cp, held) == Refused(
    NoAttestation,
  )
}

// Given the wallet consumer and facts that name the checkpoint and are young enough; when no output holds their
// token, then refused as not minted; when the attestation has a single witness, then accepted, since the wallet
// requires no minimum, where a consumer requiring two refuses it as too few.
test wallet_consumer_needs_the_token_and_no_minimum_count() {
  let p = facts(3)
  let single = PresentedAttestation {
    ..p,
    attestation: Attestation { ..p.attestation, count: 1 },
  }
  let cp = checkpoint(3, 11, 12)
  wallet_fresh(policy, registry, 5, 1_200_000, Some(p), cp, []) == Refused(
    NotMinted,
  ) && wallet_fresh(
    policy,
    registry,
    5,
    1_200_000,
    Some(p),
    cp,
    [held_token(single, 0, False)],
  ) == Refused(NotMinted) && wallet_fresh(
    policy,
    registry,
    5,
    1_200_000,
    Some(single),
    cp,
    [held_token(single, 0, False)],
  ) == Accepted && run(
    require(2, 600_000),
    Establishment,
    1_200_000,
    Some(single),
    cp,
    [held_token(single, 0, False)],
  ) == Refused(TooFewWitnesses)
}

// ---------------------------------------------------------------------
// The checkpoint is read as a Live datum, totally
// ---------------------------------------------------------------------

// Given a checkpoint datum that is not a version 2 Live datum or is malformed anywhere (including inside the key
// material); when judged; then the refusal is "no checkpoint state", never an abort.
test checkpoint_that_does_not_decode_is_not_checkpoint_state() {
  let p = facts(3)
  let held = [held_token(p, 0, False)]
  let live: Data = checkpoint(3, 11, 12)
  let bad_live: Data = builtin.constr_data(
    1,
    [
      builtin.constr_data(
        0,
        [
          builtin.b_data(aid),
          builtin.i_data(3),
          builtin.i_data(0),
          builtin.constr_data(0, []),
          builtin.constr_data(0, []),
          builtin.i_data(0),
          builtin.b_data(#"00"),
          builtin.constr_data(0, []),
          builtin.i_data(99),
        ],
      ),
    ],
  )
  let Pair(_, live_fields) = builtin.un_constr_data(live)
  let retired_layout: Data = builtin.constr_data(0, live_fields)
  let garbage = [
    builtin.i_data(7),
    builtin.b_data(#"abcd"),
    builtin.list_data([live]),
    builtin.constr_data(2, [live]),
    builtin.constr_data(1, []),
    builtin.constr_data(1, [live, live]),
    bad_live,
    retired_layout,
    write_convicted(),
  ]
  list.all(
    garbage,
    fn(cp) {
      run(
        require(0, 1_000_000_000),
        Establishment,
        1_000_000,
        Some(p),
        cp,
        held,
      ) == Refused(NotCheckpointState)
    },
  ) && run(
    require(0, 1_000_000_000),
    Establishment,
    1_000_000,
    Some(p),
    live,
    held,
  ) == Accepted
}

// Given a convicted checkpoint at the attestation's own position and facts that name empty key sets, as a
// reader that invented key material for it would produce; when judged with the token held; then refused as not naming
// the checkpoint state: a convicted checkpoint is no checkpoint state whatever the facts say, whatever form the
// empty key sets take.
test a_convicted_checkpoint_names_no_facts() {
  let p = facts(3)
  let thresholds = [
    builtin.i_data(0),
    builtin.i_data(1),
    threshold_data(0),
    threshold_data(1),
    builtin.list_data([]),
    builtin.b_data(#""),
  ]
  list.all(
    thresholds,
    fn(threshold) {
      let empty = Keys { digests: [], threshold }
      let degenerate = PresentedAttestation {
        ..p,
        attestation: Attestation { ..p.attestation, k: empty, n: empty },
      }
      run(
        require(0, 1_000_000_000),
        Establishment,
        1_000_000,
        Some(degenerate),
        write_convicted(),
        [held_token(degenerate, 0, False)],
      ) == Refused(NotCheckpointState)
    },
  )
}

// Given an attestation that is otherwise accepted; when its establishment position, its current keys, its next-key
// digests, either threshold, its identifier or its registry differs from the checkpoint's, one at a time; then each
// is refused as not naming the checkpoint state (Attestation.namesState is the conjunction of all of them).
test every_way_of_not_naming_the_checkpoint_is_refused() {
  let p = facts(3)
  let a = p.attestation
  let other_threshold = Keys {
    digests: [key(11)],
    threshold: threshold_data(2),
  }
  let variants = [
    PresentedAttestation { ..p, attestation: Attestation { ..a, ee: 2 } },
    PresentedAttestation { ..p, attestation: Attestation { ..a, k: keys(13) } },
    PresentedAttestation { ..p, attestation: Attestation { ..a, n: keys(14) } },
    PresentedAttestation {
      ..p,
      attestation: Attestation { ..a, k: other_threshold },
    },
    PresentedAttestation {
      ..p,
      attestation: Attestation {
        ..a,
        n: Keys { digests: [key(12)], threshold: threshold_data(2) },
      },
    },
    PresentedAttestation {
      ..p,
      attestation: Attestation {
        ..a,
        k: Keys { ..a.k, digests: [key(11), key(11)] },
      },
    },
    PresentedAttestation {
      ..p,
      aid: "EBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBB",
    },
    PresentedAttestation { ..p, registry: key(1) },
  ]
  let cp = checkpoint(3, 11, 12)
  run(
    require(0, 1_000_000_000),
    Establishment,
    1_000_000,
    Some(p),
    cp,
    [held_token(p, 0, False)],
  ) == Accepted && list.all(
    variants,
    fn(v) {
      run(
        require(0, 1_000_000_000),
        Establishment,
        1_000_000,
        Some(v),
        cp,
        [held_token(v, 0, False)],
      ) == Refused(NotCheckpointState)
    },
  )
}

// Given an attestation that otherwise satisfies every clause and a consumer comparing the latest event; when the
// view is not the attestation's `s`, or the log's said at the view is not its `d`, or there is no event there; then
// refused as not the latest event; when both agree, accepted.
test every_way_of_not_being_the_latest_event_is_refused() {
  let p = facts(3)
  let cp = checkpoint(3, 11, 12)
  let held = [held_token(p, 0, False)]
  let judge = fn(comparison) {
    run(require(0, 1_000_000_000), comparison, 1_000_000, Some(p), cp, held)
  }
  judge(LatestEvent { view: 4, said: Some(key(404)) }) == Accepted && list.all(
    [
      LatestEvent { view: 5, said: Some(key(404)) },
      LatestEvent { view: 3, said: Some(key(404)) },
      LatestEvent { view: 4, said: Some(key(405)) },
      LatestEvent { view: 4, said: None },
    ],
    fn(c) { judge(c) == Refused(NotLatestEvent) },
  ) && judge(Establishment) == Accepted
}

// Given an attestation for another registry or another identifier; when judged against the consumer's registry
// and the checkpoint's identifier; then it is refused as not naming the checkpoint state.
test attestation_for_another_registry_or_identifier_is_refused() {
  let p = facts(3)
  let other_registry = PresentedAttestation { ..p, registry: key(1) }
  let other_aid = PresentedAttestation {
    ..p,
    aid: "EBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBB",
  }
  let cp = checkpoint(3, 11, 12)
  run(
    require(0, 1_000_000_000),
    Establishment,
    1_000_000,
    Some(other_registry),
    cp,
    [held_token(other_registry, 0, False)],
  ) == Refused(NotCheckpointState) && run(
    require(0, 1_000_000_000),
    Establishment,
    1_000_000,
    Some(other_aid),
    cp,
    [held_token(other_aid, 0, False)],
  ) == Refused(NotCheckpointState)
}

// ---------------------------------------------------------------------
// token-name-agreement: the name of the facts
// ---------------------------------------------------------------------

// Given the facts of an attestation; when the name is computed; then it is 32 bytes and every field of the record
// changes it: each vector of the name table (one field changed from the base) differs from every other.
test every_field_of_the_encoding_changes_the_name() {
  let names = list.map(vec.name_rows(), fn(r) { attestation_name(r.facts) })
  list.length(names) == list.length(list.unique(names)) && list.all(
    names,
    fn(n) { builtin.length_of_bytearray(n) == 32 },
  ) && list.length(names) >= 17
}

// Given the name of facts; when the holder, the datum or the position of the token output vary; then the name is
// a function of the facts alone (the same facts always give the same name).
test the_name_is_a_function_of_the_facts() {
  let p = facts(3)
  attestation_name(p) == attestation_name(facts(3)) && attestation_name(p) != attestation_name(
    facts(2),
  )
}

// The serialised record opens with the constructor and the version tag, so that no other record of this protocol
// shares a name with an attestation (the independent vectors pin the whole bytes; this pins the opening).
test the_record_opens_with_the_version_tag() {
  let opening = #"d8799f582563617264616e6f2d6b6572692f66726573686e6573732d6174746573746174696f6e2f7631"
  bytearray.take(serialise_attestation(facts(3)), 42) == opening
}

// A domain-separated name: the facts are not the name of anything else (a different domain would not collide).
test the_name_depends_on_the_domain_tag() {
  let p = facts(3)
  attestation_name(p) != builtin.blake2b_256(
    builtin.serialise_data(builtin.constr_data(0, [builtin.b_data(p.registry)])),
  )
}
