grammar: 1
family: checkpoint

story: 14
title: "Two hunters race"
goal: "Both hunters see the rotation. If the pool covers P, the first advance wins and is paid; the second fails on the spent input. If it does not, the first freeze wins B; the second finds nothing to take."
params:
  D: 1000
  B: 5
  P: 2
  W: 10
atoms: ["14.both-see-the-rotation", "14.if-the-pool-covers-p", "14.the-first-advance-wins-and", "14.the-second-fails-on-the", "14.if-it-does-not", "14.the-first-freeze-wins-b", "14.the-second-finds-nothing-to"]
step:
  slot: 0
  who: alice
  say: "Registered with a pool of 3: one premium and a little."
  action:
    register:
      refund: 1
      pool0: 3
  expect:
    ok: true
    verdict: juvenile
    modelResult:
      flow:
        dregIn: 1000
        bIn: 5
        poolIn: 3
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
            pool: 3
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
          pool: 3
          toppedUp: false
    flow:
      dregIn: 1000
      bIn: 5
      poolIn: 3
      refund: null
      hunter: null
      convictor: null
    exhibits: [T3_epoch_local, T6_component_conservation, T6_dreg_enters_only_at_birth, T6_dreg_never_a_fee, T6_refund_is_registration_address, T7_step_iff_stepFn, T7_trace_iff_replay, T8_key_unknown_only_registers, T9_juvenility_is_consumer_only, at_most_one_topUp_between_rotations, consumableStateB_iff, local_progress_unless_checkpoint_convicted_or_key_terminal, registration_pool_at_least_premium]
step:
  slot: 12
  who: hal
  say: "Alice rotates. Hal lands it first and is paid."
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
      epoch: 1
      sn: 1
      pool: 1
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
            pool: 1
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
          pool: 1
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
  slot: 12
  who: rival
  say: "The rival's advance finds the input spent: the checkpoint is already at epoch 1, sequence 1, and his evidence names epoch 0."
  action:
    rotate:
      sn': 1
      op: keep
      payee: 7
  expect:
    ok: false
    reason: no-witnessed-rotation
    verdict: consumable
    modelResult: null
    exhibits: [T10_bonds_are_observable, T7_step_iff_stepFn, T9_juvenility_is_consumer_only, consumableStateB_iff]
step:
  slot: 20
  who: hal
  say: "Alice rotates again; the pool (1) no longer covers P. Hal freezes first and takes B."
  evidence:
    add: [{"rotationTo":[1,1,2]}]
  action:
    freeze:
      sn': 2
      payee: 2
  expect:
    ok: true
    live:
      frozen: true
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
            pool: 1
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
          pool: 1
          toppedUp: false
    exhibits: [T10_bonds_are_observable, T15_b_leaves_only_by_freeze, T15_freeze_makes_inert, T16_payments_are_named, T1_sn_monotone, T1_sn_monotone_all, T1_trace_sn_monotone, T3_epoch_local, T5_freeze_enabled, T6_component_conservation, T6_dreg_never_a_fee, T6_dreg_never_moves_between_checkpoint_live_states, T6_frozen_flips_only_by_rotation_or_freeze, T6_refund_fixed, T6_refund_fixed_along_trace, T6_refund_is_registration_address, T7_step_iff_stepFn, T7_trace_iff_replay, T8_freeze_and_convict_actors_are_proof, T9_juvenility_is_consumer_only, at_most_one_topUp_between_rotations, commitment_survives_freeze, consumableStateB_iff, local_progress_unless_checkpoint_convicted_or_key_terminal, step_from_checkpoint_live_keeps_refund, topped_up_kept_by_poison_and_freeze, trace_poison_fold, trace_sn_monotone_all]
step:
  slot: 20
  who: rival
  say: "The rival's freeze finds nothing to take."
  action:
    freeze:
      sn': 2
      payee: 7
  expect:
    ok: false
    reason: freeze-bond-missing
    verdict: frozen
    modelResult: null
    exhibits: [T10_bonds_are_observable, T7_step_iff_stepFn, T8_freeze_and_convict_actors_are_proof, T9_juvenility_is_consumer_only, consumableStateB_iff]
fork:
  id: topup
  at: 2
  title: "The rival tops up the pool and wins the next rotation"
  step:
    slot: 12
    who: rival
    say: "The rival adds to the pool instead: now it covers the premium again."
    action:
      topUp:
        x: 5
    expect:
      ok: true
      live:
        pool: 6
      flow:
        dregIn: 0
        bIn: 0
        poolIn: 5
        refund: null
        hunter: null
        convictor: null
      verdict: consumable
      modelResult:
        flow:
          dregIn: 0
          bIn: 0
          poolIn: 5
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
              pool: 6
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
            pool: 6
            toppedUp: true
      exhibits: [T10_bonds_are_observable, T14_pool_increases_only_by_topup, T1_sn_monotone, T1_sn_monotone_all, T1_trace_sn_monotone, T3_epoch_local, T4_current_key_thief_cannot_rotate_or_freeze, T6_component_conservation, T6_dreg_never_a_fee, T6_dreg_never_moves_between_checkpoint_live_states, T6_refund_fixed, T6_refund_fixed_along_trace, T6_refund_is_registration_address, T7_step_iff_stepFn, T7_trace_iff_replay, T9_juvenility_is_consumer_only, at_most_one_topUp_between_rotations, commitment_survives_topUp, consumableStateB_iff, step_from_checkpoint_live_keeps_refund, topUp_adds_at_least_premium, topped_up_set_only_by_topUp, trace_poison_fold, trace_sn_monotone_all]
  step:
    slot: 20
    who: rival
    say: "Alice rotates again; the rival lands it first this time and is paid."
    evidence:
      add: [{"rotationTo":[1,1,2]}]
    action:
      rotate:
        sn': 2
        op: keep
        payee: 7
    expect:
      ok: true
      live:
        epoch: 2
        sn: 2
        pool: 4
      flow:
        dregIn: 0
        bIn: 0
        poolIn: 0
        refund: null
        hunter:
          addr: 7
          dreg: 0
          b: 0
          pool: 2
        convictor: null
      verdict: consumable
      modelResult:
        flow:
          dregIn: 0
          bIn: 0
          poolIn: 0
          refund: null
          hunter:
            addr: 7
            dreg: 0
            b: 0
            pool: 2
          convictor: null
        state:
          checkpointLive:
            l:
              sn: 2
              epoch: 2
              poisoned: false
              frozen: false
              bornAt: 0
              refundTo: 1
              pool: 4
              toppedUp: false
      state:
        checkpointLive:
          l:
            sn: 2
            epoch: 2
            poisoned: false
            frozen: false
            bornAt: 0
            refundTo: 1
            pool: 4
            toppedUp: false
      exhibits: [T10_bonds_are_observable, T14_pool_decreases_only_by_premium, T16_payments_are_named, T1_rotate_strict, T1_sn_monotone, T1_sn_monotone_all, T1_trace_sn_monotone, T2_epoch_only_by_rotation, T3_epoch_local, T3_rotation_clears, T5_every_bond_option, T5_keep_is_rotated, T5_keep_needs_no_intent, T6_component_conservation, T6_dreg_never_a_fee, T6_dreg_never_moves_between_checkpoint_live_states, T6_refund_fixed, T6_refund_fixed_along_trace, T6_refund_is_registration_address, T6_relayer_cannot_park_age_or_close, T7_step_iff_stepFn, T7_trace_iff_replay, T9_juvenility_is_consumer_only, at_most_one_topUp_between_rotations, consumableStateB_iff, local_progress_unless_checkpoint_convicted_or_key_terminal, rotation_clears_topped_up, rotation_voids_commitment, step_from_checkpoint_live_keeps_refund, topped_up_cleared_only_by_rotation, topped_up_moves_only_on_evidence, trace_poison_fold, trace_sn_monotone_all]
fork:
  id: backwards
  at: 4
  title: "A transaction dated before the last — refused"
  step:
    slot: 19
    who: rival
    say: "A transaction dated before the last accepted one is refused: the chain does not go backwards."
    action:
      topUp:
        x: 1
    expect:
      ok: false
      reason: slot-regression
      verdict: frozen
      exhibits: [T10_bonds_are_observable]
