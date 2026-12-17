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

/-- The same holder burns only the other attestation; the chosen one returns in the change. -/
def insteadObs := observation [attested] [{cash 300 0 7 5 with assets := [(chosen, 1)]}]
  [(other, -1)] (invoked := [53])

def insteadWorld := after convictionWorld insteadObs

theorem insteadLedger : ValidLedger convictionWorld insteadWorld insteadObs 0 := by ledger

theorem insteadReach : Reach insteadWorld :=
  reachNeutral convictionReach insteadObs 0 insteadLedger (by decide) (by decide) (by decide)

/-- Given the same world, when the transaction burns the other attestation and keeps the chosen one,
then it is accepted as well: nothing in the model ties a burn to the unit the signer chose. -/
theorem burning_another_instead_is_accepted :
    Reach insteadWorld ∧ Accepted insteadObs ∧ (other, -1) ∈ insteadObs.assets.mint ∧
    (∀ q, (chosen, q) ∉ insteadObs.assets.mint) ∧
    (∀ emptyName verified,
      Attestation.Fixtures.policies.entitlement.authorizes insteadObs.assets emptyName verified [] = true) := by
  refine ⟨insteadReach, by decide, by decide, fun q member => ?_,
    fun emptyName verified => (Attestation.pure_burn_needs_no_evidence ..).2 (by decide)⟩
  have different : chosen ≠ other := by decide
  simp only [insteadObs, observation, List.mem_singleton, Prod.mk.injEq] at member
  exact different member.1

end CardanoKeri.Necessity.History
