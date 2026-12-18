import CardanoKeri.Signer.ShapeRun

/-! # Protection

What the signer's acceptance guarantees, for every step. A transaction the signer accepts, on a
ledger that balances its lovelace and its tokens:

1. places outside the payer's hands only what the step places, **with exactly the amount the step
   places**: every output that does not return to the payer is one the step places, holding the
   lovelace the step fixes for it (a booked request its `requestLovelace`, a checkpoint successor
   what its state holds, a payment exactly what the flow owes, a refund exactly what the return
   owes), not at least that;
2. leaves the payer exactly the rest: what the payer's outputs hold, in lovelace and in every
   token, is what the inputs and the mint hold less the fee, the donation and what the outputs
   that leave hold. Because each of those holds exactly the step's amount, the payer receives
   exactly what the step does not place;
3. runs only the deployment's scripts: every minting policy, invoked script and spent script
   output belongs to the deployment.

Each statement has the same three parts. The first and the third are the two statements
themselves; the second is what they buy together with the balance. -/

set_option autoImplicit false

namespace CardanoKeri.Signer

open Singular SingularApplicationHeld
open CardanoKeri.Application CardanoKeri.Application.Custody CardanoKeri.Checkpoint

/-- What a list of outputs holds, in lovelace. -/
def lovelaceOf (outputs : List ObservedOutput) : Nat := (outputs.map (·.lovelace)).sum

/-- What a list of outputs holds of one token. -/
def quantityOf (outputs : List ObservedOutput) (asset : TokenId) : Nat :=
  (outputs.map (quantity · asset)).sum

/-- The outputs that return to the payer. -/
def toPayer (payer : Address) (o : Observation) : List ObservedOutput :=
  o.outputs.filter (returnsTo payer)

/-- The outputs that do not: what leaves the payer's hands. -/
def placedAway (payer : Address) (o : Observation) : List ObservedOutput :=
  o.outputs.filter fun x => !returnsTo payer x

/-- **The payer receives everything the step does not place, in lovelace.** The payer's outputs
hold what the inputs hold less the fee, the donation and the outputs that leave. -/
def PayerKeepsTheRest (payer : Address) (o : Observation) (fee : Nat) : Prop :=
  lovelaceOf (o.inputs) = lovelaceOf (toPayer payer o) + lovelaceOf (placedAway payer o) +
    fee + o.donation

/-- The same, in every token: the payer's outputs hold what the inputs and the mint hold less
what leaves. -/
def PayerKeepsTheTokens (payer : Address) (o : Observation) : Prop :=
  ∀ asset : TokenId,
    Int.ofNat (quantityOf (toPayer payer o) asset) =
      Int.ofNat (quantityOf o.inputs asset) + SingularApplicationHeld.Assets.mintQty o.assets asset -
        Int.ofNat (quantityOf (placedAway payer o) asset)

/-- Every token is conserved by the transaction: what the inputs and the mint hold is what the
outputs hold. -/
def TokensBalanced (o : Observation) : Prop :=
  ∀ asset : TokenId,
    Int.ofNat (quantityOf o.inputs asset) + SingularApplicationHeld.Assets.mintQty o.assets asset =
      Int.ofNat (quantityOf o.outputs asset)

/-- The tokens the transaction names, in its inputs, its outputs or its mint. -/
def namedTokens (o : Observation) : List TokenId :=
  ((o.inputs ++ o.outputs).flatMap fun x => x.assets.map (·.1)) ++ o.assets.mint.map (·.1)

def tokensBalancedB (o : Observation) : Bool :=
  (namedTokens o).all fun asset =>
    Int.ofNat (quantityOf o.inputs asset) + SingularApplicationHeld.Assets.mintQty o.assets asset ==
      Int.ofNat (quantityOf o.outputs asset)

/-- The Bool mirror of `TokensBalanced` agrees with it. -/
theorem tokensBalancedB_iff (o : Observation) : tokensBalancedB o = true ↔ TokensBalanced o := by
  sorry

/-- The transaction balances: its lovelace (inputs equal outputs, fee and donation) and its
tokens. -/
def balancedB (o : Observation) (fee : Nat) : Bool :=
  observedBalance o.inputs o.outputs fee o.donation && tokensBalancedB o

/-- The ledger's balance gives the split of the payer's money, in lovelace and in tokens. -/
theorem payerKeepsTheRest_of_balanced (payer : Address) (o : Observation) (fee : Nat)
    (balanced : balancedB o fee = true) :
    PayerKeepsTheRest payer o fee ∧ PayerKeepsTheTokens payer o := by
  sorry

/-- **Protection, application steps.** If the signer accepts an application transaction on a
balanced ledger, then every output that leaves the payer is placed by an action of the step
holding exactly the amount the action places, or is a refund; refunds to others are exactly what
is owed; the payer keeps exactly the rest; and only the deployment's scripts run. -/
theorem application_protection (i : Interpretation) (env : Application.Env)
    (rp : CardanoKeri.Registry.Params) (cp : CardanoKeri.Checkpoint.Params)
    (release : PublishedRelease) (genesis : GenesisAmounts) (d : Scripts) (script : Nat → Bool)
    (payer : Address) (o : Observation) (fee : Nat) (balanced : balancedB o fee = true)
    (accepts : ApplicationSignerAccepts i env rp cp release genesis d script payer o) :
    (∀ index x, o.outputs[index]? = some x → returnsTo payer x = false →
      (∃ a ∈ o.actions, ∃ amount, placement i release genesis o index x a = some amount ∧
        x.lovelace = amount) ∨ isRefund i release o x = true) ∧
    (∀ entry ∈ requiredRefunds i release o, entry.1 ≠ payer.paymentCredential →
      paidTo (o.outputs.filter (isRefund i release o)) entry.1 =
        owed (requiredRefunds i release o) entry.1) ∧
    PayerKeepsTheRest payer o fee ∧ PayerKeepsTheTokens payer o ∧
    OnlyDeploymentScripts d script o := by
  sorry

/-- **Protection, checkpoint steps.** If the signer accepts a checkpoint spend on a balanced
ledger, then there is at most one successor, and every output that leaves the payer is that
successor holding exactly what its state holds, or exactly one payment of the step's flow, each
payment of the flow accounting for one output, of exactly its amount; the payer keeps exactly the
rest; and only the deployment's scripts run. -/
theorem checkpoint_protection (i : Interpretation) (rp : CardanoKeri.Registry.Params)
    (p : Checkpoint.Params) (env : SystemEnv)
    (token : TokenId) (aid : AID) {w w' : CandidateWorld} (tx : Transaction w w') (s : Sys)
    (old out : ObservedOutput) (action : Checkpoint.Action) (now : Slot) (flow : Flow)
    (state : Checkpoint.State) (release : PublishedRelease) (d : Scripts) (script : Nat → Bool)
    (payer : Address) (fee : Nat) (balanced : balancedB tx.observation fee = true)
    (accepts : CheckpointSignerAccepts i rp p env token aid tx s old out action now flow state
      release d script payer) :
    (tx.observation.outputs.filter
      (successor (releaseTerms i rp p) release token aid old state)).length ≤ 1 ∧
    (∀ x ∈ tx.observation.outputs, returnsTo payer x = false →
      (successor (releaseTerms i rp p) release token aid old state x = true ∧
        x.lovelace = state.heldValue ((releaseTerms i rp p).economicsOf release).checkpoint
          ((releaseTerms i rp p).economicsOf release).registry) ∨
      ∃ q ∈ flowPayments flow, paymentOf (releaseTerms i rp p) x = some q ∧ x.lovelace = q.2) ∧
    PayerKeepsTheRest payer tx.observation fee ∧ PayerKeepsTheTokens payer tx.observation ∧
    OnlyDeploymentScripts d script tx.observation := by
  sorry

/-- **Protection, steps with a declared shape.** If every output either returns to the payer or
is one the step places, the payer keeps exactly the rest. Stated once for the commitment and
attestation steps, whose acceptance is a conjunction around `NothingButPaymentsOf`. -/
theorem placed_protection (placed : ObservedOutput → Bool) (payer : Address) (o : Observation)
    (fee : Nat) (balanced : balancedB o fee = true)
    (payments : NothingButPaymentsOf placed payer o) :
    (∀ x ∈ placedAway payer o, placed x = true) ∧ PayerKeepsTheRest payer o fee ∧
      PayerKeepsTheTokens payer o := by
  sorry

/-- **Protection, opening a commitment.** The only output that leaves the payer is the one
commitment output, holding exactly the marker and the deposit. -/
theorem commitmentOpen_protection (t : CommitmentTerms) (d : Scripts) (script : Nat → Bool)
    (payer : Address) (seed : OutRef) (o : Observation) (fee : Nat)
    (balanced : balancedB o fee = true)
    (accepts : CommitmentOpenSignerAccepts t d script payer seed o) :
    (∀ x ∈ placedAway payer o, ∃ facts, t.decode x.datum = some facts ∧
      placedCommitment t facts x = true) ∧
    PayerKeepsTheRest payer o fee ∧ PayerKeepsTheTokens payer o ∧
    OnlyDeploymentScripts d script o := by
  sorry

/-- **Protection, revealing a commitment.** The only output that leaves the payer is the exact
payout. -/
theorem commitmentReveal_protection (t : CommitmentTerms) (d : Scripts) (script : Nat → Bool)
    (payer : Address) (own : OutRef) (index : Nat) (o : Observation) (fee : Nat)
    (balanced : balancedB o fee = true)
    (accepts : CommitmentRevealSignerAccepts t d script payer own index o) :
    (∀ x ∈ placedAway payer o, placedPayout t payer.paymentCredential x = true) ∧
    PayerKeepsTheRest payer o fee ∧ PayerKeepsTheTokens payer o ∧
    OnlyDeploymentScripts d script o := by
  sorry

/-- **Protection, sweeping a commitment.** The only output that leaves the payer is the exact
payout. -/
theorem commitmentSweep_protection (t : CommitmentTerms) (d : Scripts) (script : Nat → Bool)
    (payer : Address) (own : OutRef) (index : Nat) (o : Observation) (fee : Nat)
    (balanced : balancedB o fee = true)
    (accepts : CommitmentSweepSignerAccepts t d script payer own index o) :
    (∀ x ∈ placedAway payer o, placedPayout t payer.paymentCredential x = true) ∧
    PayerKeepsTheRest payer o fee ∧ PayerKeepsTheTokens payer o ∧
    OnlyDeploymentScripts d script o := by
  sorry

/-- **Protection, minting an attestation.** Nothing leaves the payer: the attestation and the
change all return to the payer. -/
theorem attestationMint_protection (t : AttestationTerms) (d : Scripts) (script : Nat → Bool)
    (payer : Address) (o : Observation) (fee : Nat) (balanced : balancedB o fee = true)
    (accepts : AttestationMintSignerAccepts t d script payer o) :
    placedAway payer o = [] ∧ PayerKeepsTheRest payer o fee ∧ PayerKeepsTheTokens payer o ∧
    OnlyDeploymentScripts d script o := by
  sorry

/-- **Protection, burning an attestation.** Nothing leaves the payer, and the one attestation the
signer chose is the only asset burnt: the payer keeps every other token it held. -/
theorem attestationBurn_protection (t : AttestationTerms) (d : Scripts) (script : Nat → Bool)
    (payer : Address) (chosen : Nat) (o : Observation) (fee : Nat)
    (balanced : balancedB o fee = true)
    (accepts : AttestationBurnSignerAccepts t d script payer chosen o) :
    placedAway payer o = [] ∧ o.assets.mint = [(⟨t.policy, chosen⟩, -1)] ∧
    PayerKeepsTheRest payer o fee ∧ PayerKeepsTheTokens payer o ∧
    OnlyDeploymentScripts d script o := by
  sorry

end CardanoKeri.Signer
