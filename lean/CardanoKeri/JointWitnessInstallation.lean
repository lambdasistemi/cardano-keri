import CardanoKeri.JointWitnessRotation
import CardanoKeri.CheckpointSystemWire

namespace CardanoKeri.JointWitnessRotation
open Duplicity Checkpoint

/-- Registration starts at the same protected initializer used by the public
certificate interpreter. There is no initial ledger snapshot supplied by a caller. -/
abbrev genesis (r : Registry) := (SystemWire.Machine.init r.deployment r.policy).certified.state

/-- The non-witness transaction premises for one writer sequence. The type
computes its entire list of edges, each spent state and the final state.
The fold receipt contains the executed fold and its reachable funded input.
The local Step supplies the attested rotation, timing, deposits and payouts.
Neither constructor assumes a system edge, reachability or profile acceptance. -/
inductive LedgerInputs (r : Registry) (p : Params) (env : SystemEnv) (aid : AID) :
    EventHistory → List (Sys × Sys) → Sys → Type where
  | register (e : SignedEvent) (ws : List Nat) (now refund pool : Nat) (flow : Flow) (st : State)
      {rp re cfg} (receipt : CardanoKeri.Registry.FoldReceipt rp re cfg)
      (booking : Singular.RegistrationBooking) (origin : Origin)
      (funding : BookedFacts p rp booking now refund pool)
      (delivery : DeliveredOrigin receipt booking aid origin)
      (economics : Step p (env aid) (.register refund pool) now .keyUnknown flow st)
      (opening : (env aid).initialHistory aid booking.request.datum = some (.inception e ws))
      (bound : origin.inception = .inception e ws) :
      LedgerInputs r p env aid (.inception e ws)
        [(genesis r, (genesis r).installOrigin aid st origin)]
        ((genesis r).installOrigin aid st origin)
  | rotate {prev edges before} (earlier : LedgerInputs r p env aid prev edges before)
      (e : SignedEvent) (live : Live) (now payee : Nat) (op : BondOp) (flow : Flow) (st : State)
      (spent : before.states aid = .checkpointLive live)
      (economics : Step p (env aid) (.rotate e.event.sn op payee) now (.checkpointLive live) flow st)
      (opening : (env aid).rotationWriter aid live.epoch live.sn e.event.sn = some e) :
      LedgerInputs r p env aid (.rotation prev e)
        ((before, before.set aid st (some (.rotation prev e)) (st.producingSpend (env aid))) :: edges)
        (before.set aid st (some (.rotation prev e)) (st.producingSpend (env aid)))

/-- Given matching, funded ledger inputs for every establishment event, when
the history qualifies on replay, then the actual protected genesis, registration
and local system edges install that exact writer. Conversely, an execution
ending with that writer in that protected deployment qualifies on replay. -/
theorem connected_installation_iff {r p env aid h edges s} (inputs : LedgerInputs r p env aid h edges s) :
    (replay r aid h).isSome ↔
      SystemHistory p env r.deployment edges s ∧ SysReach p env s ∧
      s.deployment = r.deployment ∧ s.witnessProfile = .joint r.policy ∧
      s.writers aid = some h := by
  constructor
  · intro ok
    induction inputs with
    | register e ws now refund pool flow st receipt booking origin funding delivery economics opening bound =>
      have installed := (registration_iff_enroll r (genesis r) (env aid) aid
        booking.request.datum e ws rfl opening).mpr ok
      have edge : SysStep p env (genesis r) ((genesis r).installOrigin aid st origin) :=
        .register ⟨aid, now, refund, pool, flow, st, _, _, _, receipt, booking, origin,
          rfl, rfl, economics, delivery, ⟨funding, bound ▸ installed⟩, rfl⟩
      exact ⟨.step (.init (.joint r.policy)) edge,
        .step (.init r.deployment (.joint r.policy)) edge, rfl, rfl,
        by simp [Sys.installOrigin, Sys.set, bound]⟩
    | @rotate prev edges before earlier e live now payee op flow st spent economics opening ih =>
      have qualified : (WitnessProfile.joint r.policy).qualified aid (.rotation prev e) = true := by
        simpa [replay_exact] using ok
      obtain ⟨previousOK, accepted⟩ := Bool.and_eq_true_iff.mp qualified
      obtain ⟨path, reach, deployment, policy, stored⟩ :=
        ih (by simp [replay_exact, previousOK])
      obtain ⟨other, found, _, epoch, sn⟩ := live_has_authenticated_writer reach spent
      rw [stored] at found
      cases found
      have history : before.rotationHistory (env aid) aid e.event.sn = some (.rotation prev e) := by
        simp [Sys.rotationHistory, stored, spent, epoch, sn, opening,
          EventHistory.datum_commitments, policy, accepted]
      have writer : before.localWriter (env aid) aid (.rotate e.event.sn op payee) =
          some (some (.rotation prev e)) := by simp [Sys.localWriter, history]
      have edge : SysStep p env before
          (before.set aid st (some (.rotation prev e)) (st.producingSpend (env aid))) := by
        apply SysStep.local
        refine ⟨aid, .rotate e.event.sn op payee, now, flow, st, ?_, spent ▸ economics,
          ⟨rfl, by simp [writer]⟩, ?_⟩
        · intro _ _ impossible; cases impossible
        · simp [writer, Sys.retireRevealed, Action.revealed]
      exact ⟨.step path edge, .step reach edge, deployment, policy, by simp [Sys.set]⟩
  · rintro ⟨_, reach, deployment, policy, stored⟩
    have result := stored_writer_replays reach stored r deployment policy
    cases checked : replay r aid h <;> simp_all

end CardanoKeri.JointWitnessRotation
