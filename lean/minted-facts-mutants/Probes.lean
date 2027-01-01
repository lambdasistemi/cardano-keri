import CardanoKeri.MintedFacts

/-! Probes of the minted-facts mutants. The runner appends this file, without its imports, to the module, mutated or
not. On its own it is the unmutated baseline. -/

namespace CardanoKeri.MintedFacts.Probes
open CardanoKeri.MintedFacts.Examples

/-- The world a transaction of the example ledger starts from. -/
def startOf {before after : SingularApplicationHeld.CandidateWorld}
    (_ : CardanoKeri.Application.Custody.Transaction before after) := before

/-- The first premise of a declaration's type, computed: `h` is the declaration applied to a concrete instance and
is only read for its type. -/
def premise {P : Prop} [Decidable P] {Q : P → Prop} (_h : ∀ given : P, Q given) : Bool := decide P

/-- Deciding what is asked of each entry of a mint field, whatever the definition asks. -/
def eachEntry {α β : Type} {entries : List (α × β)} {R : α → β → Prop} [∀ a b, Decidable (R a b)] :
    Decidable (∀ a b, (a, b) ∈ entries → R a b) :=
  decidable_of_iff (∀ entry ∈ entries, R entry.1 entry.2)
    ⟨fun all a b member => all (a, b) member, fun all entry member => all entry.1 entry.2 member⟩

/-- No fact passes a check that refuses every fact. -/
instance (asset : Singular.TokenId) :
    Decidable (∃ f, policy.asset f = asset ∧ (fun _ : Nat => false) f = true) :=
  .isFalse fun ⟨_, _, passed⟩ => Bool.false_ne_true passed

instance (tx : SingularApplicationHeld.Assets.TxView) : Decidable (policy.accepts (fun _ => false) tx) := by
  unfold Policy.accepts
  exact eachEntry

#eval IO.println s!"PROBE two-facts-two-names {decide (policy.asset 7 ≠ policy.asset 8)}"
#eval IO.println s!"PROBE held-presents-nothing {!(policy.presented holding.assets 7)}"
#eval IO.println s!"PROBE another-fact-presents-nothing {!(policy.presented minting.assets 8)}"
#eval! IO.println s!"PROBE zero-net-is-no-burn {!(premise (burned_fact_was_minted_earlier policy (fun _ => true)
  (History.initial (startOf mintTx) (by decide)) mintTx 8 (fun _ _ same => same)))}"
#eval! IO.println s!"PROBE a-world-holding-a-fact-is-no-start {!(premise (History.initial (p := policy)
  (checked := checked) (startOf burnTx)))}"
#eval! IO.println s!"PROBE an-unchecked-mint-enters-no-history {!(premise (History.step (p := policy)
  (checked := fun _ => false) (History.initial (startOf mintTx) (by decide)) mintTx
  (by unfold Attestation.NetMintField; decide)))}"
#eval IO.println s!"PROBE an-unchecked-mint-is-not-accepted {!(decide (policy.accepts (fun _ => false) minting.assets))}"

end CardanoKeri.MintedFacts.Probes

#print axioms CardanoKeri.MintedFacts.held_fact_was_minted
#print axioms CardanoKeri.MintedFacts.burned_fact_was_minted_earlier
#print axioms CardanoKeri.MintedFacts.presented_fact_was_checked
#print axioms CardanoKeri.MintedFacts.unmoved_fact_is_not_presented
#print axioms CardanoKeri.MintedFacts.Examples.the_history_holds_the_fact
#print axioms CardanoKeri.MintedFacts.Examples.the_burned_fact_was_minted
#print axioms CardanoKeri.MintedFacts.Examples.only_movement_presents
