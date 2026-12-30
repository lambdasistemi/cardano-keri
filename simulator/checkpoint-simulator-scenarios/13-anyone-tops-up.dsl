grammar: 1
family: checkpoint

story: 13
title: "Anyone tops up the pool"
goal: "As a friend of Alice, I want to pay for her maintenance."
params:
  D: 1000
  B: 5
  P: 2
  W: 10
atoms: ["13.add-value-to-the-pool", "13.the-datum-is-untouched-but", "13.no-signature", "13.once-per-key-state", "13.at-least-one-premium"]
step:
  slot: 0
  who: alice
  say: "Registered with one premium in the pool, the least a registration accepts."
  action:
    register:
      refund: 1
      pool0: 2
  expect:
    ok: true
    live:
      pool: 2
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
  slot: 3
  who: friend
  say: "A friend adds 7 to the pool. The datum is untouched but for the top-up mark; no signature; juvenility is not restarted."
  action:
    topUp:
      x: 7
  expect:
    ok: true
    live:
      bornAt: 0
      pool: 9
      sn: 0
      epoch: 0
      toppedUp: true
    verdict: juvenile
    modelResult:
      flow:
        dregIn: 0
        bIn: 0
        poolIn: 7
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
            pool: 9
            toppedUp: true
    state:
      checkpointLive:
        l:
          sn: 0
          epoch: 0
          poisoned: false
          frozen: false
          bornAt: 0
          refundTo: 1
          pool: 9
          toppedUp: true
    flow:
      dregIn: 0
      bIn: 0
      poolIn: 7
      refund: null
      hunter: null
      convictor: null
    exhibits: [T10_bonds_are_observable, T14_pool_increases_only_by_topup, T1_sn_monotone, T1_sn_monotone_all, T1_trace_sn_monotone, T3_epoch_local, T4_current_key_thief_cannot_rotate_or_freeze, T6_component_conservation, T6_dreg_never_a_fee, T6_dreg_never_moves_between_checkpoint_live_states, T6_refund_fixed, T6_refund_fixed_along_trace, T6_refund_is_registration_address, T7_step_iff_stepFn, T7_trace_iff_replay, T9_juvenility_is_consumer_only, at_most_one_topUp_between_rotations, commitment_survives_topUp, consumableStateB_iff, step_from_checkpoint_live_keeps_refund, topUp_adds_at_least_premium, topped_up_set_only_by_topUp, trace_poison_fold, trace_sn_monotone_all]
step:
  slot: 4
  who: mallory
  say: "Mallory holds stolen keys and wants the checkpoint busy, so that Alice’s recovery rotation keeps failing on a spent input. A stream of tiny top-ups would do it; but this key state is already topped up, so her second top-up is refused. Her next touch needs KERI evidence."
  action:
    topUp:
      x: 2
  expect:
    ok: false
    reason: already-topped-up
    verdict: juvenile
    modelResult: null
    exhibits: [T10_bonds_are_observable, T7_step_iff_stepFn, T9_juvenility_is_consumer_only, consumableStateB_iff, second_topUp_refused]
step:
  slot: 12
  who: hal
  say: "Hunters now have a reason to serve her. The rotation clears the top-up mark."
  evidence:
    add: [{"rotationTo":[0,0,1]}]
  action:
    rotate:
      sn': 1
      op: keep
      payee: 2
  expect:
    ok: true
    live:
      pool: 7
      toppedUp: false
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
            pool: 7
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
          pool: 7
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
    exhibits: [T10_bonds_are_observable, T14_pool_decreases_only_by_premium, T16_payments_are_named, T1_rotate_strict, T1_sn_monotone, T1_sn_monotone_all, T1_trace_sn_monotone, T2_epoch_only_by_rotation, T3_epoch_local, T3_rotation_clears, T5_every_bond_option, T5_keep_is_rotated, T5_keep_needs_no_intent, T6_component_conservation, T6_dreg_never_a_fee, T6_dreg_never_moves_between_checkpoint_live_states, T6_refund_fixed, T6_refund_fixed_along_trace, T6_refund_is_registration_address, T6_relayer_cannot_park_age_or_close, T7_step_iff_stepFn, T7_trace_iff_replay, T9_juvenility_is_consumer_only, at_most_one_topUp_between_rotations, consumableStateB_iff, local_progress_unless_checkpoint_convicted_or_key_terminal, rotation_clears_topped_up, rotation_voids_commitment, step_from_checkpoint_live_keeps_refund, topped_up_cleared_only_by_rotation, topped_up_moves_only_on_evidence, trace_poison_fold, trace_sn_monotone_all]
step:
  slot: 13
  who: friend
  say: "The new key state may be topped up once."
  action:
    topUp:
      x: 2
  expect:
    ok: true
    live:
      pool: 9
      toppedUp: true
    verdict: consumable
    modelResult:
      flow:
        dregIn: 0
        bIn: 0
        poolIn: 2
        refund: null
        hunter: null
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
            pool: 9
            toppedUp: true
    state:
      checkpointLive:
        l:
          sn: 1
          epoch: 1
          poisoned: false
          frozen: false
          bornAt: 0
          refundTo: 1
          pool: 9
          toppedUp: true
    flow:
      dregIn: 0
      bIn: 0
      poolIn: 2
      refund: null
      hunter: null
      convictor: null
    exhibits: [T10_bonds_are_observable, T14_pool_increases_only_by_topup, T1_sn_monotone, T1_sn_monotone_all, T1_trace_sn_monotone, T3_epoch_local, T4_current_key_thief_cannot_rotate_or_freeze, T6_component_conservation, T6_dreg_never_a_fee, T6_dreg_never_moves_between_checkpoint_live_states, T6_refund_fixed, T6_refund_fixed_along_trace, T6_refund_is_registration_address, T7_step_iff_stepFn, T7_trace_iff_replay, T9_juvenility_is_consumer_only, at_most_one_topUp_between_rotations, commitment_survives_topUp, consumableStateB_iff, step_from_checkpoint_live_keeps_refund, topUp_adds_at_least_premium, topped_up_set_only_by_topUp, trace_poison_fold, trace_sn_monotone_all]
fork:
  id: not-lovelace
  at: 1
  title: "Amounts that are not lovelace — refused by name"
  step:
    slot: 3
    who: friend
    say: "A negative amount is not lovelace: refused by name."
    action:
      topUp:
        x: -5
    expect:
      ok: false
      reason: invalid-nat
      verdict: juvenile
      exhibits: [T9_juvenility_is_consumer_only]
  step:
    slot: 3
    who: friend
    say: "Neither is a fraction."
    action:
      topUp:
        x: 2.5
    expect:
      ok: false
      reason: invalid-nat
      verdict: juvenile
      exhibits: [T9_juvenility_is_consumer_only]
fork:
  id: below-premium
  at: 0
  title: "A top-up below one premium"
  step:
    slot: 3
    who: friend
    say: "One lovelace is less than one premium: refused. A top-up refills at least one premium."
    action:
      topUp:
        x: 1
    expect:
      ok: false
      reason: top-up-below-premium
      verdict: juvenile
      modelResult: null
      exhibits: [T10_bonds_are_observable, T7_step_iff_stepFn, T9_juvenility_is_consumer_only, consumableStateB_iff]
fork:
  id: stranger-deposit
  at: 3
  title: "A stranger lands her rotation as a deposit"
  step:
    slot: 20
    who: rival
    say: "Ten slots later, past juvenility, Alice rotates again on KERI."
    evidence:
      add: [{"rotationTo":[1,1,2]}]
    expect:
      verdict: consumable
  step:
    slot: 20
    who: rival
    say: "A stranger lands it with deposit on a checkpoint whose bonds are full: it would bring nothing and pay him the premium like a keep — but a deposit is signed by the keys the rotation reveals, and nobody signed this one. Refused; the keep he may land carries no signature and resets nothing."
    action:
      rotate:
        sn': 2
        op: deposit
        payee: 7
    expect:
      ok: false
      verdict: consumable
      reason: deposit-not-authorized
      modelResult: null
      exhibits: [T10_bonds_are_observable, T7_step_iff_stepFn, T9_juvenility_is_consumer_only, consumableStateB_iff]
