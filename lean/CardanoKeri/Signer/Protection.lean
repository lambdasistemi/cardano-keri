import CardanoKeri.Signer.ShapeRun

/-! # Protection

What the signer's acceptance guarantees, for every step. A transaction the signer accepts:

1. places outside the payer's hands only what the step places: every output that does not return
   to the payer is one the step places (or, for a return, a refund it owes), and the checkpoint's
   money leaves only as the payments of its flow;
2. leaves the payer everything the step does not place: given the ledger's balance of lovelace
   (inputs equal outputs, fee and donation), what the payer's outputs hold is what the inputs hold
   less the fee, the donation and what the placed outputs hold;
3. runs only the deployment's scripts: every minting policy, invoked script and spent script
   output belongs to the deployment.

Each statement has the same three parts. The first and the third are the two statements
themselves; the second is what they buy together with the ledger's balance. -/

set_option autoImplicit false

namespace CardanoKeri.Signer

open Singular SingularApplicationHeld
open CardanoKeri.Application CardanoKeri.Application.Custody CardanoKeri.Checkpoint

/-- What a list of outputs holds, in lovelace. -/
def lovelaceOf (outputs : List ObservedOutput) : Nat := (outputs.map (·.lovelace)).sum

/-- The outputs that return to the payer. -/
def toPayer (payer : Address) (o : Observation) : List ObservedOutput :=
  o.outputs.filter (returnsTo payer)

/-- The outputs that do not: what leaves the payer's hands. -/
def placedAway (payer : Address) (o : Observation) : List ObservedOutput :=
  o.outputs.filter fun x => !returnsTo payer x

/-- **The payer receives everything the step does not place.** The payer's outputs hold what the
inputs hold less the fee, the donation and the outputs that leave. This is the ledger's balance
and holds of any balanced transaction; with the statement of payments it says that the outputs
that leave are exactly the step's placements. -/
def PayerKeepsTheRest (payer : Address) (o : Observation) (fee : Nat) : Prop :=
  lovelaceOf (o.inputs) = lovelaceOf (toPayer payer o) + lovelaceOf (placedAway payer o) +
    fee + o.donation

/-- The ledger's balance gives the split of the payer's money. -/
theorem payerKeepsTheRest_of_balanced (payer : Address) (o : Observation) (fee : Nat)
    (balanced : observedBalance o.inputs o.outputs fee o.donation = true) :
    PayerKeepsTheRest payer o fee := by
  sorry

/-- **Protection, application steps.** If the signer accepts an application transaction, then
every output that leaves the payer is placed by an action of the step or owed as a refund; the
payer keeps the rest; and only the deployment's scripts run. -/
theorem application_protection (i : Interpretation) (env : Application.Env)
    (rp : CardanoKeri.Registry.Params) (cp : CardanoKeri.Checkpoint.Params)
    (release : PublishedRelease) (d : Scripts) (script : Nat → Bool) (payer : Address)
    (o : Observation) (fee : Nat)
    (balanced : observedBalance o.inputs o.outputs fee o.donation = true)
    (accepts : ApplicationSignerAccepts i env rp cp release d script payer o) :
    (∀ index x, o.outputs[index]? = some x → returnsTo payer x = false →
      o.actions.any (places i release o index x) = true ∨ isRefund i release o x = true) ∧
    (∀ entry ∈ requiredRefunds i release o, entry.1 ≠ payer.paymentCredential →
      paidTo (o.outputs.filter (isRefund i release o)) entry.1 =
        owed (requiredRefunds i release o) entry.1) ∧
    PayerKeepsTheRest payer o fee ∧ OnlyDeploymentScripts d script o := by
  sorry

/-- **Protection, checkpoint steps.** If the signer accepts a checkpoint spend, then every output
that leaves the payer is the one successor or a payment of the step's flow, each payment of the
flow accounting for one output; the payer keeps the rest; and only the deployment's scripts
run. -/
theorem checkpoint_protection (i : Interpretation) (p : Checkpoint.Params) (env : SystemEnv)
    (token : TokenId) (aid : AID) {w w' : CandidateWorld} (tx : Transaction w w') (s : Sys)
    (old out : ObservedOutput) (action : Checkpoint.Action) (now : Slot) (flow : Flow)
    (state : Checkpoint.State) (d : Scripts) (script : Nat → Bool) (payer : Address) (fee : Nat)
    (balanced : observedBalance tx.observation.inputs tx.observation.outputs fee
      tx.observation.donation = true)
    (accepts : CheckpointSignerAccepts i p env token aid tx s old out action now flow state d
      script payer) :
    (tx.observation.outputs.filter (successor (releaseTerms i p) token aid old state)).length ≤ 1 ∧
    (∀ x ∈ tx.observation.outputs, returnsTo payer x = false →
      successor (releaseTerms i p) token aid old state x = true ∨
        ∃ q ∈ flowPayments flow, paymentOf (releaseTerms i p) x = some q) ∧
    PayerKeepsTheRest payer tx.observation fee ∧ OnlyDeploymentScripts d script tx.observation := by
  sorry

/-- **Protection, steps with a declared shape.** If every output either returns to the payer or
is one the step places, the payer keeps the rest. Stated once for the commitment and attestation
steps, whose acceptance is a conjunction around `NothingButPaymentsOf`. -/
theorem placed_protection (placed : ObservedOutput → Bool) (payer : Address) (o : Observation)
    (fee : Nat) (balanced : observedBalance o.inputs o.outputs fee o.donation = true)
    (payments : NothingButPaymentsOf placed payer o) :
    (∀ x ∈ placedAway payer o, placed x = true) ∧ PayerKeepsTheRest payer o fee := by
  sorry

/-- **Protection, opening a commitment.** The only output that leaves the payer is the one
commitment output. -/
theorem commitmentOpen_protection (t : CommitmentTerms) (d : Scripts) (script : Nat → Bool)
    (payer : Address) (seed : OutRef) (o : Observation) (fee : Nat)
    (balanced : observedBalance o.inputs o.outputs fee o.donation = true)
    (accepts : CommitmentOpenSignerAccepts t d script payer seed o) :
    (∀ x ∈ placedAway payer o, ∃ facts, t.decode x.datum = some facts ∧
      placedCommitment t facts x = true) ∧
    PayerKeepsTheRest payer o fee ∧ OnlyDeploymentScripts d script o := by
  sorry

/-- **Protection, revealing a commitment.** The only output that leaves the payer is the exact
payout. -/
theorem commitmentReveal_protection (t : CommitmentTerms) (d : Scripts) (script : Nat → Bool)
    (payer : Address) (own : OutRef) (index : Nat) (o : Observation) (fee : Nat)
    (balanced : observedBalance o.inputs o.outputs fee o.donation = true)
    (accepts : CommitmentRevealSignerAccepts t d script payer own index o) :
    (∀ x ∈ placedAway payer o, placedPayout t payer.paymentCredential x = true) ∧
    PayerKeepsTheRest payer o fee ∧ OnlyDeploymentScripts d script o := by
  sorry

/-- **Protection, sweeping a commitment.** The only output that leaves the payer is the exact
payout. -/
theorem commitmentSweep_protection (t : CommitmentTerms) (d : Scripts) (script : Nat → Bool)
    (payer : Address) (own : OutRef) (index : Nat) (o : Observation) (fee : Nat)
    (balanced : observedBalance o.inputs o.outputs fee o.donation = true)
    (accepts : CommitmentSweepSignerAccepts t d script payer own index o) :
    (∀ x ∈ placedAway payer o, placedPayout t payer.paymentCredential x = true) ∧
    PayerKeepsTheRest payer o fee ∧ OnlyDeploymentScripts d script o := by
  sorry

/-- **Protection, minting an attestation.** Nothing leaves the payer: the attestation and the
change all return to the payer. -/
theorem attestationMint_protection (t : AttestationTerms) (d : Scripts) (script : Nat → Bool)
    (payer : Address) (o : Observation) (fee : Nat)
    (balanced : observedBalance o.inputs o.outputs fee o.donation = true)
    (accepts : AttestationMintSignerAccepts t d script payer o) :
    placedAway payer o = [] ∧ PayerKeepsTheRest payer o fee ∧ OnlyDeploymentScripts d script o := by
  sorry

/-- **Protection, burning an attestation.** Nothing leaves the payer, and the one attestation the
signer chose is the only asset burnt. -/
theorem attestationBurn_protection (t : AttestationTerms) (d : Scripts) (script : Nat → Bool)
    (payer : Address) (chosen : Nat) (o : Observation) (fee : Nat)
    (balanced : observedBalance o.inputs o.outputs fee o.donation = true)
    (accepts : AttestationBurnSignerAccepts t d script payer chosen o) :
    placedAway payer o = [] ∧ o.assets.mint = [(⟨t.policy, chosen⟩, -1)] ∧
    PayerKeepsTheRest payer o fee ∧ OnlyDeploymentScripts d script o := by
  sorry

end CardanoKeri.Signer
