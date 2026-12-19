import CardanoKeri.Freshness

/-! # The freshness machine accepts a burn the signer did not choose

A willing controller holds two freshness attestations. The machine's burn action names one of
them (`Freshness.burn_ok_iff`) and accepts either, so it admits a burn of the one the signer did
not choose, leaving the chosen one held. It also accepts the two burns one after the other. The
machine has no transaction, so it cannot say whether one transaction may do both; the deployed
policy accepts such a transaction (`attestation burn`, `freshness_attestation.ak:30`), which
`Signer/ShapeRefusals.lean` states for the transcribed shape.

These two results are why the signer's burn carries the statement `BurnsOnlyChosen`
(`Signer/Shapes.lean`): the machine and the policy both leave the choice open. They are brought
in from the necessity study (`explore/rdf-nothing-but-payments`, `Necessity/Burn.lean` at
2659e018). -/

set_option autoImplicit false

namespace CardanoKeri.Signer.Burn
open CardanoKeri.Freshness CardanoKeri.Freshness.Scenarios

/-- The state after the run of `mintHeld` and one more mint from the second witness's reply. -/
def trace : List Action := mintHeld.trunk ++ [.mint .controller 5 [⟨3, 3, heldFacts⟩]]

def held : State := (replay mintHeld.start trace).toOption.getD mintHeld.start

def chosen : Attestation := ⟨0, 100, 0, 10, 11, 1, 2⟩
def other : Attestation := ⟨0, 100, 0, 10, 11, 3, 1⟩

theorem reach_replay : ∀ (actions : List Action) {s t : State},
    Reach s → replay s actions = .ok t → Reach t
  | [], _, _, reach, run => by cases run; exact reach
  | a :: rest, s, t, reach, run => by
    simp only [replay, bind, Except.bind] at run
    split at run
    · cases run
    · rename_i u accepted
      exact reach_replay rest (.step a reach accepted) run

theorem heldReach : Reach held :=
  reach_replay trace (s := mintHeld.start)
    (.initial _ _ _ _ _ _ _ _ _ (by decide)) rfl

/-- Given a reachable state where the controller holds both attestations, when it burns the one
that was not chosen, then the machine accepts and the chosen one is still held. -/
theorem another_may_be_burnt_instead :
    Reach held ∧ (⟨chosen, .controller⟩ : Token) ∈ held.tokens ∧
    (⟨other, .controller⟩ : Token) ∈ held.tokens ∧ other ≠ chosen ∧
    ∃ after, step held (.burn .controller other) = .ok after ∧
      (⟨chosen, .controller⟩ : Token) ∈ after.tokens ∧
      (⟨other, .controller⟩ : Token) ∉ after.tokens :=
  ⟨heldReach, by decide, by decide, by decide, _, rfl, by decide, by decide⟩

/-- Given the same state, when the controller burns the chosen one and then the other, then both
steps are accepted and no attestation is held. -/
theorem both_may_be_burnt :
    ∃ first after, step held (.burn .controller chosen) = .ok first ∧
      step first (.burn .controller other) = .ok after ∧ Reach after ∧ after.tokens = [] :=
  ⟨_, _, rfl, rfl, .step (.burn .controller other)
    (.step (.burn .controller chosen) heldReach rfl) rfl, by decide⟩

end CardanoKeri.Signer.Burn
