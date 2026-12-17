import CardanoKeri.Necessity.History

/-! Necessity of the attestation burn rule: a transaction may burn the attestation the signer chose
and no other asset.

The freshness machine cannot state the harm: its burn action removes exactly the named token
(`Freshness.burn_ok_iff`) and its state holds no other asset, so it neither permits nor refuses a
transaction that burns something else as well. At the level of transactions the model does accept one.
The output the conviction leaves for one holder carries two attestations; burning both is a
transaction of a reachable world, and each attestation policy's burn branch succeeds. -/

namespace CardanoKeri.Necessity.History
open Singular CardanoKeri CardanoKeri.Application CardanoKeri.Application.Custody
open SingularApplicationHeld SingularApplicationHeld.Assets

/-- The output of `convictionObs` that holds the two attestations, both at the key address 7. -/
def attested : ObservedOutput :=
  {cash 105 3 7 5 with assets := Attestation.Fixtures.convictionMint ⟨103, 0⟩ |>.map fun e => (e.1, 1)}

def chosen : TokenId :=
  Attestation.Fixtures.policies.enforcement.asset
    (.spend .convict Attestation.Fixtures.policies.script ⟨103, 0⟩)

def other : TokenId :=
  Attestation.Fixtures.policies.entitlement.asset
    (.spend .convict Attestation.Fixtures.policies.script ⟨103, 0⟩)

def burnObs := observation [attested] [cash 300 0 7 5] [(chosen, -1), (other, -1)] (invoked := [52, 53])

def burnWorld := after convictionWorld burnObs

theorem burnLedger : ValidLedger convictionWorld burnWorld burnObs 0 := by ledger

theorem burnReach : Reach burnWorld :=
  reachNeutral convictionReach burnObs 0 burnLedger (by decide) (by decide) (by decide)

/-- Given the reachable world after the conviction, when the holder of the two attestations burns the
chosen one and the other one in one transaction, then the ledger relation holds, the application
accepts it, and both attestation policies' burn branches succeed with no evidence. -/
theorem burning_the_chosen_attestation_admits_another :
    Reach convictionWorld ∧ attested ∈ convictionWorld.unspent ∧
    ValidLedger convictionWorld burnWorld burnObs 0 ∧ Reach burnWorld ∧ Accepted burnObs ∧
    (chosen, -1) ∈ burnObs.assets.mint ∧ (other, -1) ∈ burnObs.assets.mint ∧ other ≠ chosen ∧
    (∀ emptyName verified,
      Attestation.Fixtures.policies.enforcement.authorizes burnObs.assets emptyName verified [] = true ∧
      Attestation.Fixtures.policies.entitlement.authorizes burnObs.assets emptyName verified [] = true) := by
  refine ⟨convictionReach, by decide, burnLedger, burnReach, by decide, by decide, by decide,
    by decide, fun emptyName verified => ⟨?_, ?_⟩⟩
  · exact (Attestation.pure_burn_needs_no_evidence ..).2 (by decide)
  · exact (Attestation.pure_burn_needs_no_evidence ..).2 (by decide)

end CardanoKeri.Necessity.History
