grammar: 1
family: checkpoint

story: 3
title: "The pool runs dry, so Hal freezes her instead"
goal: "As Hal, when Alice's pool cannot pay me, I want to take the freeze bond and freeze her checkpoint on its old keys, so that no consumer trusts a stale key state and Alice comes back to pay."
params:
  D: 1000
  B: 5
  P: 2
  W: 10
atoms: ["3.exactly-the-advance-predicate-on", "3.that-the-pool-is-below", "3.that-the-checkpoint-is-not", "3.already-unconsumable", "3.nothing-to-freeze", "3.then-it-pays-b-to", "3.and-sets-only-the-frozen-bit"]
step:
  slot: 0
  who: alice
  say: "Registered with one premium in the pool, the least a registration accepts (P = 2)."
  action:
    register:
      refund: 1
      pool0: 2
  expect:
    ok: true
    verdict: juvenile
    modelResult:
      flow:
        dregIn: 1000
        bIn: 5
        poolIn: 2
        refund: null
        hunter: null
        convictor: null
      state:
        checkpointLive:
          l:
            sn: 0
            epoch: 0
            poisoned: false
            frozen: false
            bornAt: 0
            refundTo: 1
            pool: 2
            toppedUp: false
    state:
      checkpointLive:
        l:
          sn: 0
          epoch: 0
          poisoned: false
          frozen: false
          bornAt: 0
          refundTo: 1
          pool: 2
          toppedUp: false
    flow:
      dregIn: 1000
      bIn: 5
      poolIn: 2
      refund: null
      hunter: null
      convictor: null
    exhibits: [T3_epoch_local, T6_component_conservation, T6_dreg_enters_only_at_birth, T6_dreg_never_a_fee, T6_refund_is_registration_address, T7_step_iff_stepFn, T7_trace_iff_replay, T8_key_unknown_only_registers, T9_juvenility_is_consumer_only, at_most_one_topUp_between_rotations, consumableStateB_iff, local_progress_unless_checkpoint_convicted_or_key_terminal, registration_pool_at_least_premium]
step:
  slot: 12
  who: alice
  say: "Alice rotates on KERI; her witnesses receipt it."
  evidence:
    add: [{"rotationTo":[0,0,1]}]
  expect:
    verdict: consumable
step:
  slot: 12
  who: hal
  say: "Hal lands it and is paid the premium. The pool is empty now."
  action:
    rotate:
      sn': 1
      op: keep
      payee: 2
  expect:
    ok: true
    live:
      pool: 0
    verdict: consumable
    modelResult:
      flow:
        dregIn: 0
        bIn: 0
        poolIn: 0
        refund: null
        hunter:
          addr: 2
          dreg: 0
          b: 0
          pool: 2
        convictor: null
      state:
        checkpointLive:
          l:
            sn: 1
            epoch: 1
            poisoned: false
            frozen: false
            bornAt: 0
            refundTo: 1
            pool: 0
            toppedUp: false
    state:
      checkpointLive:
        l:
          sn: 1
          epoch: 1
          poisoned: false
          frozen: false
          bornAt: 0
          refundTo: 1
          pool: 0
          toppedUp: false
    flow:
      dregIn: 0
      bIn: 0
      poolIn: 0
      refund: null
      hunter:
        addr: 2
        dreg: 0
        b: 0
        pool: 2
      convictor: null
    exhibits: [T10_bonds_are_observable, T14_pool_decreases_only_by_premium, T16_payments_are_named, T1_rotate_strict, T1_sn_monotone, T1_sn_monotone_all, T1_trace_sn_monotone, T2_epoch_only_by_rotation, T3_epoch_local, T3_rotation_clears, T5_every_bond_option, T5_keep_is_rotated, T5_keep_needs_no_intent, T6_component_conservation, T6_dreg_never_a_fee, T6_dreg_never_moves_between_checkpoint_live_states, T6_refund_fixed, T6_refund_fixed_along_trace, T6_refund_is_registration_address, T6_relayer_cannot_park_age_or_close, T7_step_iff_stepFn, T7_trace_iff_replay, T9_juvenility_is_consumer_only, at_most_one_topUp_between_rotations, consumableStateB_iff, local_progress_unless_checkpoint_convicted_or_key_terminal, rotation_clears_topped_up, rotation_voids_commitment, step_from_checkpoint_live_keeps_refund, trace_poison_fold, trace_sn_monotone_all]
step:
  slot: 20
  who: alice
  say: "Alice rotates again on KERI; her witnesses receipt it. The checkpoint has not seen it."
  evidence:
    add: [{"rotationTo":[1,1,2]}]
  expect:
    verdict: consumable
step:
  slot: 20
  who: hal
  say: "Hal submits the same evidence he would use to advance, but as a freeze. The chain pays B to Hal and sets only the frozen bit in the datum. The old keys stay."
  action:
    freeze:
      sn': 2
      payee: 2
  expect:
    ok: true
    live:
      sn: 1
      epoch: 1
      poisoned: false
      bornAt: 0
      refundTo: 1
      pool: 0
      frozen: true
    verdict: frozen
    modelResult:
      flow:
        dregIn: 0
        bIn: 0
        poolIn: 0
        refund: null
        hunter:
          addr: 2
          dreg: 0
          b: 5
          pool: 0
        convictor: null
      state:
        checkpointLive:
          l:
            sn: 1
            epoch: 1
            poisoned: false
            frozen: true
            bornAt: 0
            refundTo: 1
            pool: 0
            toppedUp: false
    state:
      checkpointLive:
        l:
          sn: 1
          epoch: 1
          poisoned: false
          frozen: true
          bornAt: 0
          refundTo: 1
          pool: 0
          toppedUp: false
    flow:
      dregIn: 0
      bIn: 0
      poolIn: 0
      refund: null
      hunter:
        addr: 2
        dreg: 0
        b: 5
        pool: 0
      convictor: null
    exhibits: [T10_bonds_are_observable, T15_b_leaves_only_by_freeze, T15_freeze_makes_inert, T16_payments_are_named, T1_sn_monotone, T1_sn_monotone_all, T1_trace_sn_monotone, T3_epoch_local, T5_freeze_enabled, T6_component_conservation, T6_dreg_never_a_fee, T6_dreg_never_moves_between_checkpoint_live_states, T6_frozen_flips_only_by_rotation_or_freeze, T6_refund_fixed, T6_refund_fixed_along_trace, T6_refund_is_registration_address, T7_step_iff_stepFn, T7_trace_iff_replay, T8_freeze_and_convict_actors_are_proof, T9_juvenility_is_consumer_only, at_most_one_topUp_between_rotations, commitment_survives_freeze, consumableStateB_iff, local_progress_unless_checkpoint_convicted_or_key_terminal, step_from_checkpoint_live_keeps_refund, topped_up_kept_by_poison_and_freeze, trace_poison_fold, trace_sn_monotone_all]
step:
  slot: 20
  who: treasury
  say: "Alice sees her identity refused by the treasury and learns why: the freeze bond is missing. The conviction bond was never touched."
  expect:
    verdict: frozen
fork:
  id: second-freeze
  at: 4
  title: "A second freeze"
  step:
    slot: 20
    who: hal
    say: "A second freeze finds nothing to take."
    action:
      freeze:
        sn': 2
        payee: 2
    expect:
      ok: false
      reason: freeze-bond-missing
      verdict: frozen
      modelResult: null
      exhibits: [T10_bonds_are_observable, T7_step_iff_stepFn, T8_freeze_and_convict_actors_are_proof, T9_juvenility_is_consumer_only, consumableStateB_iff]
