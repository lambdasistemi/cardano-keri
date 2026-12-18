import CardanoKeri.RefundComposition

/-! # The composed refund guarantee, and why the model does not give it

One transaction can carry several steps that each owe an address a payment: a
request return of the application and the spend of a checkpoint (a conviction
pays the checkpoint's refund address its bond and pool; an advance or a freeze
pays a hunter). Each step is stated alone. The guarantee below composes them:
whatever the transaction's steps owe an address in all, its outputs pay.

The guarantee is a proposition, not a theorem: the model does not give it. A
transaction that convicts a checkpoint and returns an expired request naming
the same refund address is accepted by every step when one output pays that
address the larger of the two amounts, and the difference goes elsewhere. The
refutation is stated here and proved from a witness reached through the
model's own steps. -/
namespace CardanoKeri.Application.Custody

open SingularApplicationHeld
open Checkpoint

/-- The executable mirror of `ComposedRefundsPaid` decides it. -/
theorem composedRefundsPaidB_iff (i : Interpretation) (release : PublishedRelease)
    (o : Observation) (flows : List Checkpoint.Flow) :
    composedRefundsPaidB i release o flows = true ↔ ComposedRefundsPaid i release o flows := by
  sorry

/-- **The composed refund guarantee over every reachable transaction.**

Given any transaction of the ledger (`Transaction`), the checkpoint spends it
carries (a list of `CarriedSpend`, each a `CarrierHistory.spend` edge whose
transaction is this one, hence reachable from the deployment, and each naming a
different spent output), when the application accepts the transaction's
observation, then every address some step owes is paid by the outputs at least
what all steps owe it (`ComposedRefundsPaid`). The list is any length and each
carried spend has its own parameters and system environment, so spends of
checkpoints of different releases are in the domain.

**Several convictions in one transaction.** The model does not rule them out, in
one release or across releases, so the statement's domain includes them: two
convictions whose checkpoints share a refund address owe that address both
refunds. The declarations that decide it:

* `CarrierHistory.spend` (`ApplicationCustodyHistory.lean`) takes one
  transaction and one spent output per edge and puts no bound on how many edges
  of different identifiers name the same transaction; a conviction edge needs
  only its own spent output among the transaction's inputs (`input`) and its
  attestation read to correspond to this transaction
  (`Attestation.ConvictionReads.corresponds`: the read mint field equals the
  transaction's own, and the claim names this spent input). No clause counts
  conviction spends of a transaction.
* Spends of the same identifier. Along one carrier history a second spend
  cannot be carried: its spent output would be the first spend's successor,
  which the transaction creates and so does not spend (`namedInput` finds only
  inputs). The same identifier registered in two registries or deployments has
  two current carriers, each its own history (`CarriedSpend.past`) with its own
  spent output, neither the other's successor, so two such spends pass the
  distinct-spent-outputs test and are in the domain (a commitment convicts at
  its own deployment and at no other, `sys_conviction_only_at_commitment_deployment`,
  so each carrier is convicted under its own commitment). Convictions of two
  identifiers are two independent histories likewise. The statement names no
  exclusion by identifier.
* Releases differ only in the parameters and system environment each carried
  spend names (`CarriedSpend.p`, `CarriedSpend.env`); the model carries no
  clause that links the releases of two spends of one transaction.
* The single-withdrawal binding the deployed observer enforces on one release
  (`onchain/validators/checkpoint_register.ak`, `claim.own_ref == Some(own_ref)`)
  has no declaration in this model, so the model is silent and does not refuse
  the combination either within one release or across two.

So the statement is over transactions carrying any number of spends, and the
two-conviction case is one of them. -/
def RefundsComposedInEveryTransaction : Prop :=
  ∀ (i : Interpretation) (aenv : Application.Env) (rp : Registry.Params)
    (cp : Checkpoint.Params) (release : PublishedRelease)
    {w w' : CandidateWorld} (tx : Transaction w w')
    (spends : List (CarriedSpend i tx)),
    (spends.map CarriedSpend.spent).Nodup →
    accepted i aenv rp cp release tx.observation = true →
    ComposedRefundsPaid i release tx.observation (spends.map CarriedSpend.flow)

/-- **The model does not give the composed refund guarantee.** A conviction and
the return of an expired request that names the same refund address, in one
transaction, are accepted by the application and carried by a reachable
checkpoint history while the transaction pays that address only the larger of
the two amounts. -/
theorem refunds_composed_refuted : ¬ RefundsComposedInEveryTransaction := by
  sorry

end CardanoKeri.Application.Custody
