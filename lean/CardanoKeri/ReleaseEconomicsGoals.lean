import CardanoKeri.Application
import CardanoKeri.ConsumerGoals

namespace CardanoKeri.ConsumerIdentity
open CardanoKeri.Checkpoint

/-- Given a consumer running its release, when it checks a holding, then the Boolean
verdict agrees with eligibility at that release's checkpoint parameters. -/
theorem consumableForReleaseB_iff (i : Interpretation) (c : Context)
    (e : Environment) (now : Slot) (o : AH.ObservedOutput) :
    consumableForReleaseB i c e now o = true ↔
      consumableHolding i c e (c.economics i).checkpoint now o :=
  consumableHoldingB_iff i c e (c.economics i).checkpoint now o

/-- Given a selected release, when the configuration matches, then its observed
minimum tip is exactly the registry tip of the release. -/
theorem configBinding_release_tip {i : Interpretation} {c : Context}
    {abstractRegistry : Singular.TokenId → Nat} {cfg : Singular.Config}
    (ok : configBinding i c abstractRegistry cfg = true) :
    cfg.minimumTip = (c.economics i).registry.tip :=
  beq_iff_eq.mp (Bool.and_eq_true_iff.mp ok).2

/-- Given a joint registration, when it succeeds, then the booking used the selected
release's registry and checkpoint terms and the holding realizes its state at those terms. -/
theorem joint_registration_uses_release_economics {i : Interpretation} {c : Context}
    {abstractRegistry : Singular.TokenId → Nat} {commit : SingularApplicationHeld.TrieCommit}
    {q : RegistrationInput} {r : Registered}
    (ok : registerJoint i c abstractRegistry commit q = .ok r) :
    c.economics i = ⟨q.registryParams, q.checkpointParams⟩ ∧
      realizesForRelease i c r.checkpoint r.holding := by
  have sound := registerJoint_sound i c abstractRegistry commit q r ok
  have agreement := sound.2.2.2.2.2.1
  have terms : c.economics i = ⟨q.registryParams, q.checkpointParams⟩ :=
    of_decide_eq_true (Bool.and_eq_true_iff.mp (Bool.and_eq_true_iff.mp agreement).1).2
  obtain ⟨_, _, _, _, _, _, _, realized, _⟩ := sound.2.2.2.2.2.2
  exact ⟨terms, by simpa [realizesForRelease, terms] using realized⟩

end CardanoKeri.ConsumerIdentity

namespace CardanoKeri.Application
open Singular SingularApplicationHeld

/-- Given an accepted transaction, when it books at least one request, then the registry
and checkpoint parameters used for the booking are exactly the release's. -/
theorem accepted_booking_uses_release_economics
    {i : Interpretation} {env : Env} {rp : Registry.Params} {cp : Checkpoint.Params}
    {release : PublishedRelease} {o : Observation}
    (ok : accepted i env rp cp release o = true)
    (booking : ∃ a ∈ o.actions, a.booking?.isSome = true) :
    i.economicsOf release = ⟨rp, cp⟩ := by
  obtain ⟨a, mem, isBooking⟩ := booking
  simp only [accepted, Bool.and_eq_true] at ok
  have valid := List.all_eq_true.mp ok.1.1.1.2 a mem
  cases a <;> simp only [Action.booking?, Option.isSome] at isBooking
  all_goals first | contradiction | skip
  all_goals
    simp only [action] at valid
    split at valid <;> simp_all [Bool.and_eq_true]

/-- Given a booker and consumer running the same release for the same registry, when
the application accepts a booking, then both obtain the full registry and checkpoint terms. -/
theorem booking_and_consumer_agree_on_economics
    {i : Interpretation} {j : ConsumerIdentity.Interpretation} {env : Env}
    {rp : Registry.Params} {cp : Checkpoint.Params} {d : Deployment}
    {c : ConsumerIdentity.Context} {o : Observation}
    (sameInterpretation : i.economicsOf = j.economicsOf)
    (sameRegistry : Deployment.ofContext c = d)
    (ok : accepted i env rp cp d.release o = true)
    (booking : ∃ a ∈ o.actions, a.booking?.isSome = true) :
    c.economics j = ⟨rp, cp⟩ := by
  subst d
  rw [ConsumerIdentity.Context.economics, ← sameInterpretation]
  exact accepted_booking_uses_release_economics ok booking

end CardanoKeri.Application
