import CardanoKeri.Freshness.Machine

/-!
# Proof-side lemmas for the freshness theorems

Facts about the machine's helpers used by the proofs in `Goals.lean`. They state
no guarantee of their own. Most say that a helper does not read the clock, so a
guard evaluated on `s.next` (the observation's own instant) is the same guard
on `s`.
-/

namespace CardanoKeri.Freshness

@[simp] theorem State.next_now (s : State) : s.next.now = s.now + 1 := rfl
@[simp] theorem State.next_kel (s : State) : s.next.kel = s.kel := rfl
@[simp] theorem State.next_checkpoint (s : State) : s.next.checkpoint = s.checkpoint := rfl
@[simp] theorem State.next_faultBound (s : State) : s.next.faultBound = s.faultBound := rfl
@[simp] theorem State.next_window (s : State) : s.next.window = s.window := rfl
@[simp] theorem State.next_bond (s : State) : s.next.bond = s.bond := rfl
@[simp] theorem State.next_claim (s : State) : s.next.claim = s.claim := rfl
@[simp] theorem State.next_stakeHeld (s : State) : s.next.stakeHeld = s.stakeHeld := rfl
@[simp] theorem State.next_freezeBond (s : State) : s.next.freezeBond = s.freezeBond := rfl
@[simp] theorem State.next_bondHeld (s : State) : s.next.bondHeld = s.bondHeld := rfl
@[simp] theorem State.next_payouts (s : State) : s.next.payouts = s.payouts := rfl
@[simp] theorem State.next_suspended (s : State) : s.next.suspended = s.suspended := rfl
@[simp] theorem State.next_settled (s : State) : s.next.settled = s.settled := rfl
@[simp] theorem State.next_reposts (s : State) : s.next.reposts = s.reposts := rfl
@[simp] theorem State.next_slashed (s : State) : s.next.slashed = s.slashed := rfl
@[simp] theorem State.next_willing (s : State) : s.next.willing = s.willing := rfl
@[simp] theorem State.next_witnessesPublic (s : State) : s.next.witnessesPublic = s.witnessesPublic := rfl
@[simp] theorem State.next_publicity (s : State) : s.next.publicity = s.publicity := rfl
@[simp] theorem State.next_served (s : State) : s.next.served = s.served := rfl
@[simp] theorem State.next_seen (s : State) : s.next.seen = s.seen := rfl
@[simp] theorem State.next_leaked (s : State) : s.next.leaked = s.leaked := rfl
@[simp] theorem State.next_compromised (s : State) : s.next.compromised = s.compromised := rfl
@[simp] theorem State.next_replies (s : State) : s.next.replies = s.replies := rfl
@[simp] theorem State.next_tokens (s : State) : s.next.tokens = s.tokens := rfl
@[simp] theorem State.next_accepted (s : State) : s.next.accepted = s.accepted := rfl

@[simp] theorem obtains_next (s : State) (p : Party) (n : Nat) : obtains s.next p n = obtains s p n := rfl
@[simp] theorem canSign_next (s : State) (p : Party) (k : Key) : canSign s.next p k = canSign s p k := rfl
@[simp] theorem acts_next (s : State) (p : Party) : acts s.next p = acts s p := rfl
@[simp] theorem checkpointState_next (s : State) : s.next.checkpointState = s.checkpointState := rfl
@[simp] theorem fresh_next (s : State) (c : Consumer) (u : Time) (a : Option Attestation)
    (l : Attestation → Bool) : fresh s.next c u a l = fresh s c u a l := rfl

theorem acts_ok {s : State} {p : Party} (h : p = .controller → s.willing = true) :
    acts s p = .ok () := by
  cases p <;> simp_all [acts, pure, Except.pure]

theorem acts_refused {s : State} {p : Party} (h : ¬ (p = .controller → s.willing = true)) :
    acts s p = .error .unwillingController := by
  cases p <;> simp_all [acts]; rfl

end CardanoKeri.Freshness
