grammar: 1
family: checkpoint

story: 11
title: "Treasury eligibility: local Checkpoint steps"
goal: "Explore the lifecycle eligibility clause. The exact-holding journey above also checks the treasury’s fixed identity context and follows actual termination completion."
params:
  D: 1000
  B: 5
  P: 2
  W: 10
atoms: ["11.checkpoint-live", "11.the-freeze-bond-held", "11.not-poisoned", "11.born-at-least-w-slots", "11.the-signature-on-the-payment", "11.later-when-validity-ships-within", "11.on-key-unknown", "11.frozen", "11.poisoned", "11.juvenile", "11.key-terminal", "11.checkpoint-convicted"]
step:
  slot: 0
  who: treasury
  say: "Key unknown: the treasury fails closed."
  expect:
    verdict: not-checkpoint-live
step:
  slot: 0
  who: alice
  say: "Registered: juvenile for W slots."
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
  slot: 10
  who: treasury
  say: "Born at 0, W = 10: consumable at slot 10."
  expect:
    verdict: consumable
step:
  slot: 12
  who: hal
  say: "Hal lands Alice’s first rotation and takes the premium: the pool is empty."
  evidence:
    add: [{"rotationTo":[0,0,1]}]
  action:
    rotate:
      sn': 1
      op: keep
      payee: 2
  expect:
    ok: true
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
  slot: 12
  who: hal
  say: "Frozen: the freeze bond is missing."
  evidence:
    add: [{"rotationTo":[1,1,2]}]
  action:
    freeze:
      sn': 2
      payee: 2
  expect:
    ok: true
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
  slot: 15
  who: friend
  say: "A sponsor tops up the frozen checkpoint: the pool grows, the checkpoint stays frozen. Nothing but Alice’s next keys can make it consumable again."
  action:
    topUp:
      x: 5
  expect:
    ok: true
    verdict: frozen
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
            frozen: true
            bornAt: 0
            refundTo: 1
            pool: 5
            toppedUp: true
    state:
      checkpointLive:
        l:
          sn: 1
          epoch: 1
          poisoned: false
          frozen: true
          bornAt: 0
          refundTo: 1
          pool: 5
          toppedUp: true
    flow:
      dregIn: 0
      bIn: 0
      poolIn: 5
      refund: null
      hunter: null
      convictor: null
    exhibits: [T10_bonds_are_observable, T10_inert_without_next_keys, T14_pool_increases_only_by_topup, T1_sn_monotone, T1_sn_monotone_all, T1_trace_sn_monotone, T3_epoch_local, T6_component_conservation, T6_dreg_never_a_fee, T6_dreg_never_moves_between_checkpoint_live_states, T6_refund_fixed, T6_refund_fixed_along_trace, T6_refund_is_registration_address, T7_step_iff_stepFn, T7_trace_iff_replay, T9_juvenility_is_consumer_only, at_most_one_topUp_between_rotations, commitment_survives_topUp, consumableStateB_iff, step_from_checkpoint_live_keeps_refund, topUp_adds_at_least_premium, topped_up_set_only_by_topUp, trace_poison_fold, trace_sn_monotone_all]
step:
  slot: 20
  who: alice
  say: "Unfrozen by a depositing rotation: consumable at once (juvenility is untouched by a deposit)."
  evidence:
    add: [{"depositAuthorized":[2]}]
  action:
    rotate:
      sn': 2
      op: deposit
      payee: 1
  expect:
    ok: true
    verdict: consumable
    modelResult:
      flow:
        dregIn: 0
        bIn: 5
        poolIn: 0
        refund: null
        hunter:
          addr: 1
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
            pool: 3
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
          pool: 3
          toppedUp: false
    flow:
      dregIn: 0
      bIn: 5
      poolIn: 0
      refund: null
      hunter:
        addr: 1
        dreg: 0
        b: 0
        pool: 2
      convictor: null
    exhibits: [T10_bonds_are_observable, T10_only_deposit_restores, T14_pool_decreases_only_by_premium, T15_b_returns_only_by_deposit, T16_payments_are_named, T1_rotate_strict, T1_sn_monotone, T1_sn_monotone_all, T1_trace_sn_monotone, T2_epoch_only_by_rotation, T3_epoch_local, T3_rotation_clears, T5_every_bond_option, T6_component_conservation, T6_deposit_requires_new_keys, T6_dreg_never_a_fee, T6_dreg_never_moves_between_checkpoint_live_states, T6_frozen_flips_only_by_rotation_or_freeze, T6_refund_fixed, T6_refund_fixed_along_trace, T6_refund_is_registration_address, T7_step_iff_stepFn, T7_trace_iff_replay, T9_juvenility_is_consumer_only, at_most_one_topUp_between_rotations, consumableStateB_iff, local_progress_unless_checkpoint_convicted_or_key_terminal, rotation_clears_topped_up, rotation_voids_commitment, step_from_checkpoint_live_keeps_refund, topped_up_cleared_only_by_rotation, topped_up_moves_only_on_evidence, trace_poison_fold, trace_sn_monotone_all]
step:
  slot: 30
  who: treasury
  say: "Still consumable."
  expect:
    verdict: consumable
step:
  slot: 30
  who: alice
  say: "Poisoned: fails closed."
  evidence:
    add: [{"quorum":[2]}]
  action: poison
  expect:
    ok: true
    verdict: poisoned
    modelResult:
      flow:
        dregIn: 0
        bIn: 0
        poolIn: 0
        refund: null
        hunter: null
        convictor: null
      state:
        checkpointLive:
          l:
            sn: 2
            epoch: 2
            poisoned: true
            frozen: false
            bornAt: 0
            refundTo: 1
            pool: 3
            toppedUp: false
    state:
      checkpointLive:
        l:
          sn: 2
          epoch: 2
          poisoned: true
          frozen: false
          bornAt: 0
          refundTo: 1
          pool: 3
          toppedUp: false
    flow:
      dregIn: 0
      bIn: 0
      poolIn: 0
      refund: null
      hunter: null
      convictor: null
    exhibits: [T10_bonds_are_observable, T10_current_quorum_never_restores, T1_sn_monotone, T1_sn_monotone_all, T1_trace_sn_monotone, T3_epoch_local, T3_only_poison_sets, T4_current_key_thief_cannot_rotate_or_freeze, T4_current_quorum_only_poisons, T5_poison_enabled, T6_component_conservation, T6_dreg_never_a_fee, T6_dreg_never_moves_between_checkpoint_live_states, T6_refund_fixed, T6_refund_fixed_along_trace, T6_refund_is_registration_address, T7_step_iff_stepFn, T7_trace_iff_replay, T9_juvenility_is_consumer_only, at_most_one_topUp_between_rotations, commitment_survives_poison, consumableStateB_iff, local_progress_unless_checkpoint_convicted_or_key_terminal, step_from_checkpoint_live_keeps_refund, topped_up_kept_by_poison_and_freeze, trace_poison_fold, trace_sn_monotone_all]
step:
  slot: 50
  who: treasury
  say: "Consumable. What the treasury cannot know: whether Alice rotated on KERI an hour ago and no hunter has landed it yet. That is why the pool exists."
  expect:
    verdict: poisoned
step:
  slot: 50
  who: cora
  say: "Conviction leaves the checkpoint convicted, and a convicted checkpoint fails closed. The connected exact-holding journey above continues through the matching consuming fold."
  evidence:
    add: [{"duplicityAt":[3,3]}]
  action:
    convict:
      payee: 3
      commitment:
        aid: 0
        deployment: 0
        keyState:
          epoch: 2
          sn: 2
        evidence:
          event:
            aid: 0
            sn: 2
            kind: rotation
            priorDigest: 0
            keys: [0]
            threshold:
              count:
                required: 1
            nextKeys: [1]
            nextThreshold:
              count:
                required: 1
            cuts: []
            adds: []
            witnessThreshold: 0
            extension: []
            eventDigest: "sibling/0/2"
          structureVerified: true
          signatures: [{"signer":0,"event":{"aid":0,"sn":2,"kind":"rotation","priorDigest":0,"keys":[0],"threshold":{"count":{"required":1}},"nextKeys":[1],"nextThreshold":{"count":{"required":1}},"cuts":[],"adds":[],"witnessThreshold":0,"extension":[],"eventDigest":"sibling/0/2"},"verified":true}]
          receipts: []
        payee: 3
        openedAt: 49
        eligibleAfter: 50
        expiresAt: 67
        marker: 1
  expect:
    ok: false
    reason: no-duplicity-proof
    verdict: poisoned
    modelResult: null
    exhibits: [T10_bonds_are_observable, T12_convict_exact, T7_step_iff_stepFn, T8_freeze_and_convict_actors_are_proof, T9_juvenility_is_consumer_only, consumableStateB_iff]
