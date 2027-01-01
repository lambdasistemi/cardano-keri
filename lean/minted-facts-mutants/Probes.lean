/-! Probes of the minted-facts mutants. The runner appends this file to the module, mutated or not. -/

namespace CardanoKeri.MintedFacts.Probes
open CardanoKeri.MintedFacts.Examples (policy holding minting)

#eval IO.println s!"PROBE two-facts-two-names {decide (policy.asset 7 ≠ policy.asset 8)}"
#eval IO.println s!"PROBE held-presents-nothing {!(policy.presented holding.assets 7)}"
#eval IO.println s!"PROBE another-fact-presents-nothing {!(policy.presented minting.assets 8)}"

end CardanoKeri.MintedFacts.Probes

#print axioms CardanoKeri.MintedFacts.burned_fact_was_minted_earlier
#print axioms CardanoKeri.MintedFacts.presented_fact_was_checked
#print axioms CardanoKeri.MintedFacts.unmoved_fact_is_not_presented
