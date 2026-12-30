grammar: 1
family: checkpoint

story: 9
title: "Cora convicts"
goal: "As Cora, I want an accepted rival comparison to leave the checkpoint convicted, with its custody, receive the conviction bond, and enable a later consuming fold to make the key terminal."
params:
  D: 1000
  B: 5
  P: 2
  W: 10
atoms: ["9.same-sequence", "9.same-identifier", "9.prior-next-keys", "9.rival-signing-threshold", "9.rival-receipt-threshold", "9.complete-content-conflict"]
step:
  slot: 0
  who: alice
  say: "Registered, bonded."
  action:
    register:
      refund: 1
      pool0: 12
  expect:
    ok: true
    verdict: juvenile
    modelResult:
      flow:
        dregIn: 1000
        bIn: 5
        poolIn: 12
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
            pool: 12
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
          pool: 12
          toppedUp: false
    flow:
      dregIn: 1000
      bIn: 5
      poolIn: 12
      refund: null
      hunter: null
      convictor: null
    exhibits: [T3_epoch_local, T6_component_conservation, T6_dreg_enters_only_at_birth, T6_dreg_never_a_fee, T6_refund_is_registration_address, T7_step_iff_stepFn, T7_trace_iff_replay, T8_key_unknown_only_registers, T9_juvenility_is_consumer_only, at_most_one_topUp_between_rotations, consumableStateB_iff, local_progress_unless_checkpoint_convicted_or_key_terminal, registration_pool_at_least_premium]
step:
  slot: 1
  who: alice
  say: "Alice lands her first rotation. The checkpoint now carries the previous commitments for validating a sibling rotation."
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
      sn: 1
      epoch: 1
      pool: 10
    verdict: juvenile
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
            pool: 10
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
          pool: 10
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
  who: alice
  say: "Alice has poisoned the epoch (Mallory has the keys). A conviction does not care which state the checkpoint is in."
  evidence:
    add: [{"quorum":[1]}]
  action: poison
  expect:
    ok: true
    live:
      poisoned: true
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
            sn: 1
            epoch: 1
            poisoned: true
            frozen: false
            bornAt: 0
            refundTo: 1
            pool: 10
            toppedUp: false
    state:
      checkpointLive:
        l:
          sn: 1
          epoch: 1
          poisoned: true
          frozen: false
          bornAt: 0
          refundTo: 1
          pool: 10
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
  slot: 12
  who: cora
  say: "Cora supplies a conflicting rotation at sequence 1. The rival satisfies the previous commitments and its own signing and receipt rules. Its next keys differ from the writer’s. Cora holds a commitment naming this key state, this evidence and herself, opened by a transaction whose validity range ended in the slot before; the poison that landed since leaves it as it was, and the conviction reveals it. The checkpoint enters checkpoint-convicted custody, keeping its token and key state. D goes to Cora; B and the pool return to the refund address. The registry key remains active until the later consuming fold."
  evidence:
    add: [{"duplicityAt":[1,1]}]
  action:
    convict:
      payee: 3
      commitment:
        aid: 0
        deployment: 0
        keyState:
          epoch: 1
          sn: 1
        evidence:
          event:
            aid: 0
            sn: 1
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
            eventDigest: "sibling/0/1"
          structureVerified: true
          signatures: [{"signer":0,"event":{"aid":0,"sn":1,"kind":"rotation","priorDigest":0,"keys":[0],"threshold":{"count":{"required":1}},"nextKeys":[1],"nextThreshold":{"count":{"required":1}},"cuts":[],"adds":[],"witnessThreshold":0,"extension":[],"eventDigest":"sibling/0/1"},"verified":true}]
          receipts: []
        payee: 3
        openedAt: 11
        eligibleAfter: 12
        expiresAt: 29
        marker: 1
  expect:
    ok: true
    state:
      checkpointConvicted:
        h:
          epoch: 1
          sn: 1
    flow:
      dregIn: 0
      bIn: 0
      poolIn: 0
      refund:
        addr: 1
        dreg: 0
        b: 5
        pool: 10
      hunter: null
      convictor:
        addr: 3
        dreg: 1000
        b: 0
        pool: 0
    verdict: not-checkpoint-live
    modelResult:
      flow:
        dregIn: 0
        bIn: 0
        poolIn: 0
        refund:
          addr: 1
          dreg: 0
          b: 5
          pool: 10
        hunter: null
        convictor:
          addr: 3
          dreg: 1000
          b: 0
          pool: 0
      state:
        checkpointConvicted:
          h:
            epoch: 1
            sn: 1
    exhibits: [T10_bonds_are_observable, T12_convict_exact, T16_payments_are_named, T1_sn_monotone_all, T4_current_key_thief_cannot_rotate_or_freeze, T4_poisoned_blocks_quorum_and_freeze, T4_poisoned_nonrotation_inert, T5_convict_enabled, T6_component_conservation, T6_conviction_refunds_registration_address, T6_dreg_never_a_fee, T7_step_iff_stepFn, T7_trace_iff_replay, T8_freeze_and_convict_actors_are_proof, T9_juvenility_is_consumer_only, at_most_one_topUp_between_rotations, consumableStateB_iff, convict_requires_entitlement, checkpoint_convicted_consumer_refused, checkpoint_convicted_custody_observations, checkpoint_convicted_only_by_conviction, reachable_checkpoint_convicted, step_from_checkpoint_live_keeps_refund, trace_to_checkpoint_convicted, trace_sn_monotone_all]
fork:
  id: noproof
  at: 2
  title: "Cora without the second rotation"
  step:
    slot: 12
    who: cora
    say: "Without a second receipted rotation at the tip’s sequence there is no conviction."
    action:
      convict:
        payee: 3
        commitment:
          aid: 0
          deployment: 0
          keyState:
            epoch: 1
            sn: 1
          evidence:
            event:
              aid: 0
              sn: 1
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
              eventDigest: "sibling/0/1"
            structureVerified: true
            signatures: [{"signer":0,"event":{"aid":0,"sn":1,"kind":"rotation","priorDigest":0,"keys":[0],"threshold":{"count":{"required":1}},"nextKeys":[1],"nextThreshold":{"count":{"required":1}},"cuts":[],"adds":[],"witnessThreshold":0,"extension":[],"eventDigest":"sibling/0/1"},"verified":true}]
            receipts: []
          payee: 3
          openedAt: 11
          eligibleAfter: 12
          expiresAt: 29
          marker: 1
    expect:
      ok: false
      reason: no-duplicity-proof
      verdict: poisoned
      modelResult: null
      exhibits: [T10_bonds_are_observable, T12_convict_exact, T7_step_iff_stepFn, T8_freeze_and_convict_actors_are_proof, T9_juvenility_is_consumer_only, consumableStateB_iff]
fork:
  id: terminal
  at: 3
  title: "A convicted checkpoint refuses local actions"
  step:
    slot: 12
    who: alice
    say: "A convicted checkpoint refuses a local rotation."
    evidence:
      add: [{"rotationTo":[0,0,1]}]
    action:
      rotate:
        sn': 1
        op: deposit
        payee: 1
    expect:
      ok: false
      reason: checkpoint-convicted
      verdict: not-checkpoint-live
      modelResult: null
      exhibits: [T7_step_iff_stepFn, T9_juvenility_is_consumer_only, consumableStateB_iff, checkpoint_convicted_consumer_refused, checkpoint_convicted_custody_observations, checkpoint_convicted_has_no_local_exit, checkpoint_convicted_step_impossible, reachable_checkpoint_convicted, trace_from_checkpoint_convicted, trace_to_checkpoint_convicted]
  step:
    slot: 12
    who: friend
    say: "A convicted checkpoint refuses a top-up."
    action:
      topUp:
        x: 1
    expect:
      ok: false
      reason: checkpoint-convicted
      verdict: not-checkpoint-live
      modelResult: null
      exhibits: [T7_step_iff_stepFn, T9_juvenility_is_consumer_only, consumableStateB_iff, checkpoint_convicted_consumer_refused, checkpoint_convicted_custody_observations, checkpoint_convicted_has_no_local_exit, checkpoint_convicted_step_impossible, reachable_checkpoint_convicted, trace_from_checkpoint_convicted, trace_to_checkpoint_convicted]
fork:
  id: sequence-zero
  at: 0
  title: "Inception is not an ordinary rotation"
  step:
    slot: 0
    who: cora
    say: "Lean refuses conviction at a never-rotated checkpoint because it has no preceding commitments. Evidence that the on-chain validator refuses this spend is still outstanding."
    evidence:
      add: [{"duplicityAt":[0,0]}]
    action:
      convict:
        payee: 3
        commitment:
          aid: 0
          deployment: 0
          keyState:
            epoch: 0
            sn: 0
          evidence:
            event:
              aid: 0
              sn: 0
              kind: inception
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
              eventDigest: "sibling/0/0"
            structureVerified: true
            signatures: [{"signer":0,"event":{"aid":0,"sn":0,"kind":"inception","priorDigest":0,"keys":[0],"threshold":{"count":{"required":1}},"nextKeys":[1],"nextThreshold":{"count":{"required":1}},"cuts":[],"adds":[],"witnessThreshold":0,"extension":[],"eventDigest":"sibling/0/0"},"verified":true}]
            receipts: []
          payee: 3
          openedAt: 0
          eligibleAfter: 1
          expiresAt: 18
          marker: 1
    expect:
      ok: false
      reason: no-duplicity-proof
      verdict: juvenile
      modelResult: null
      exhibits: [T10_bonds_are_observable, T12_convict_exact, T7_step_iff_stepFn, T8_freeze_and_convict_actors_are_proof, T9_juvenility_is_consumer_only, consumableStateB_iff]
fork:
  id: copier
  at: 2
  title: "Mallory copies Cora’s evidence"
  step:
    slot: 12
    who: mallory
    say: "Mallory sees Cora’s evidence and submits the same conviction paying herself. The only commitment over this output and this evidence names Cora, so the conviction is refused."
    evidence:
      add: [{"duplicityAt":[1,1]}]
    action:
      convict:
        payee: 4
        commitment:
          aid: 0
          deployment: 0
          keyState:
            epoch: 1
            sn: 1
          evidence:
            event:
              aid: 0
              sn: 1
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
              eventDigest: "sibling/0/1"
            structureVerified: true
            signatures: [{"signer":0,"event":{"aid":0,"sn":1,"kind":"rotation","priorDigest":0,"keys":[0],"threshold":{"count":{"required":1}},"nextKeys":[1],"nextThreshold":{"count":{"required":1}},"cuts":[],"adds":[],"witnessThreshold":0,"extension":[],"eventDigest":"sibling/0/1"},"verified":true}]
            receipts: []
          payee: 3
          openedAt: 11
          eligibleAfter: 12
          expiresAt: 29
          marker: 1
    expect:
      ok: false
      reason: commitment-not-entitling
      verdict: poisoned
      modelResult: null
      exhibits: [T10_bonds_are_observable, T12_convict_exact, T7_step_iff_stepFn, T8_freeze_and_convict_actors_are_proof, T9_juvenility_is_consumer_only, consumableStateB_iff]
fork:
  id: same-slot
  at: 2
  title: "A commitment opened in the conviction’s slot"
  step:
    slot: 12
    who: cora
    say: "A commitment whose opening transaction is valid up to this very slot is not yet eligible: whoever sees the evidence first cannot open a commitment and convict in one block."
    evidence:
      add: [{"duplicityAt":[1,1]}]
    action:
      convict:
        payee: 3
        commitment:
          aid: 0
          deployment: 0
          keyState:
            epoch: 1
            sn: 1
          evidence:
            event:
              aid: 0
              sn: 1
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
              eventDigest: "sibling/0/1"
            structureVerified: true
            signatures: [{"signer":0,"event":{"aid":0,"sn":1,"kind":"rotation","priorDigest":0,"keys":[0],"threshold":{"count":{"required":1}},"nextKeys":[1],"nextThreshold":{"count":{"required":1}},"cuts":[],"adds":[],"witnessThreshold":0,"extension":[],"eventDigest":"sibling/0/1"},"verified":true}]
            receipts: []
          payee: 3
          openedAt: 12
          eligibleAfter: 13
          expiresAt: 30
          marker: 1
    expect:
      ok: false
      reason: commitment-not-entitling
      verdict: poisoned
      modelResult: null
      exhibits: [T10_bonds_are_observable, T12_convict_exact, T7_step_iff_stepFn, T8_freeze_and_convict_actors_are_proof, T9_juvenility_is_consumer_only, consumableStateB_iff]
fork:
  id: topped-up
  at: 2
  title: "A top-up keeps Cora’s commitment"
  step:
    slot: 12
    who: friend
    say: "Before Cora’s conviction lands, someone tops up the pool. The top-up changes the pool; the key state Cora’s commitment names stays."
    action:
      topUp:
        x: 2
    expect:
      ok: true
      verdict: poisoned
      exhibits: [T10_bonds_are_observable, T14_pool_increases_only_by_topup, T1_sn_monotone, T1_sn_monotone_all, T1_trace_sn_monotone, T3_epoch_local, T4_current_key_thief_cannot_rotate_or_freeze, T4_poisoned_blocks_quorum_and_freeze, T4_poisoned_nonrotation_inert, T6_component_conservation, T6_dreg_never_a_fee, T6_dreg_never_moves_between_checkpoint_live_states, T6_refund_fixed, T6_refund_fixed_along_trace, T6_refund_is_registration_address, T7_step_iff_stepFn, T7_trace_iff_replay, T9_juvenility_is_consumer_only, at_most_one_topUp_between_rotations, commitment_survives_topUp, consumableStateB_iff, step_from_checkpoint_live_keeps_refund, topUp_adds_at_least_premium, topped_up_set_only_by_topUp, trace_poison_fold, trace_sn_monotone_all]
  step:
    slot: 12
    who: cora
    say: "Cora’s commitment names the key state, not the output the top-up spent: her conviction is accepted and D goes to her. The refund address receives B and the pool, top-up included."
    evidence:
      add: [{"duplicityAt":[1,1]}]
    action:
      convict:
        payee: 3
        commitment:
          aid: 0
          deployment: 0
          keyState:
            epoch: 1
            sn: 1
          evidence:
            event:
              aid: 0
              sn: 1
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
              eventDigest: "sibling/0/1"
            structureVerified: true
            signatures: [{"signer":0,"event":{"aid":0,"sn":1,"kind":"rotation","priorDigest":0,"keys":[0],"threshold":{"count":{"required":1}},"nextKeys":[1],"nextThreshold":{"count":{"required":1}},"cuts":[],"adds":[],"witnessThreshold":0,"extension":[],"eventDigest":"sibling/0/1"},"verified":true}]
            receipts: []
          payee: 3
          openedAt: 11
          eligibleAfter: 12
          expiresAt: 29
          marker: 1
    expect:
      ok: true
      state:
        checkpointConvicted:
          h:
            epoch: 1
            sn: 1
      flow:
        dregIn: 0
        bIn: 0
        poolIn: 0
        refund:
          addr: 1
          dreg: 0
          b: 5
          pool: 12
        hunter: null
        convictor:
          addr: 3
          dreg: 1000
          b: 0
          pool: 0
      verdict: not-checkpoint-live
      modelResult:
        flow:
          dregIn: 0
          bIn: 0
          poolIn: 0
          refund:
            addr: 1
            dreg: 0
            b: 5
            pool: 12
          hunter: null
          convictor:
            addr: 3
            dreg: 1000
            b: 0
            pool: 0
        state:
          checkpointConvicted:
            h:
              epoch: 1
              sn: 1
      exhibits: [T10_bonds_are_observable, T12_convict_exact, T16_payments_are_named, T1_sn_monotone_all, T4_current_key_thief_cannot_rotate_or_freeze, T4_poisoned_blocks_quorum_and_freeze, T4_poisoned_nonrotation_inert, T5_convict_enabled, T6_component_conservation, T6_conviction_refunds_registration_address, T6_dreg_never_a_fee, T7_step_iff_stepFn, T7_trace_iff_replay, T8_freeze_and_convict_actors_are_proof, T9_juvenility_is_consumer_only, at_most_one_topUp_between_rotations, consumableStateB_iff, convict_requires_entitlement, checkpoint_convicted_consumer_refused, checkpoint_convicted_custody_observations, checkpoint_convicted_only_by_conviction, reachable_checkpoint_convicted, step_from_checkpoint_live_keeps_refund, topped_up_moves_only_on_evidence, trace_to_checkpoint_convicted, trace_sn_monotone_all]
fork:
  id: rotated
  at: 2
  title: "A rotation voids Cora’s commitment"
  step:
    slot: 12
    who: alice
    say: "Before Cora’s conviction lands, Alice rotates to sequence 2. Only the holder of the next keys can do this. The checkpoint now carries another key state."
    evidence:
      add: [{"rotationTo":[1,1,2]}]
    action:
      rotate:
        sn': 2
        op: keep
        payee: 2
    expect:
      ok: true
      state:
        checkpointLive:
          l:
            sn: 2
            epoch: 2
            poisoned: false
            frozen: false
            bornAt: 0
            refundTo: 1
            pool: 8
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
              sn: 2
              epoch: 2
              poisoned: false
              frozen: false
              bornAt: 0
              refundTo: 1
              pool: 8
              toppedUp: false
      exhibits: [T10_bonds_are_observable, T14_pool_decreases_only_by_premium, T16_payments_are_named, T1_rotate_strict, T1_sn_monotone, T1_sn_monotone_all, T1_trace_sn_monotone, T2_epoch_only_by_rotation, T3_epoch_local, T3_only_rotation_clears, T3_rotation_clears, T4_poisoned_blocks_quorum_and_freeze, T5_every_bond_option, T5_keep_is_rotated, T5_keep_needs_no_intent, T6_component_conservation, T6_dreg_never_a_fee, T6_dreg_never_moves_between_checkpoint_live_states, T6_refund_fixed, T6_refund_fixed_along_trace, T6_refund_is_registration_address, T6_relayer_cannot_park_age_or_close, T7_step_iff_stepFn, T7_trace_iff_replay, T9_juvenility_is_consumer_only, at_most_one_topUp_between_rotations, consumableStateB_iff, local_progress_unless_checkpoint_convicted_or_key_terminal, rotation_clears_topped_up, rotation_voids_commitment, step_from_checkpoint_live_keeps_refund, trace_poison_fold, trace_sn_monotone_all]
  step:
    slot: 12
    who: cora
    say: "Cora’s commitment names the key state before the rotation. Even with a proof against the new key state on the table, it entitles nothing now: her conviction is refused. A conviction of the new key state needs a commitment that names it."
    evidence:
      add: [{"duplicityAt":[1,1]},{"duplicityAt":[2,2]}]
    action:
      convict:
        payee: 3
        commitment:
          aid: 0
          deployment: 0
          keyState:
            epoch: 1
            sn: 1
          evidence:
            event:
              aid: 0
              sn: 1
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
              eventDigest: "sibling/0/1"
            structureVerified: true
            signatures: [{"signer":0,"event":{"aid":0,"sn":1,"kind":"rotation","priorDigest":0,"keys":[0],"threshold":{"count":{"required":1}},"nextKeys":[1],"nextThreshold":{"count":{"required":1}},"cuts":[],"adds":[],"witnessThreshold":0,"extension":[],"eventDigest":"sibling/0/1"},"verified":true}]
            receipts: []
          payee: 3
          openedAt: 11
          eligibleAfter: 12
          expiresAt: 29
          marker: 1
    expect:
      ok: false
      reason: commitment-not-entitling
      verdict: consumable
      modelResult: null
      exhibits: [T10_bonds_are_observable, T12_convict_exact, T7_step_iff_stepFn, T8_freeze_and_convict_actors_are_proof, T9_juvenility_is_consumer_only, consumableStateB_iff]
