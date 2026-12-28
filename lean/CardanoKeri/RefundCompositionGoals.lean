import CardanoKeri.RefundCompositionProof
import CardanoKeri.RefundCompositionExample

/-! # The composed refund guarantee

One transaction can carry several steps that each owe an address a payment: a
request return of the application and the spend of a checkpoint (a conviction
pays the checkpoint's refund address its bond and pool and the convictor its
share; an advance or a freeze pays a hunter). Each step is stated alone. The
guarantee below composes them: whatever the transaction's steps owe an address in
all, its outputs pay.

The first stage found that the model did not give the guarantee: a transaction
that convicts a checkpoint and returns an expired request naming the same refund
address was accepted by every step when one output paid that address the larger
of the two amounts. The decision (2026-12-18) is that every payment names, in an
inline datum, the output reference of the input it repays, and each check counts
only the outputs that name its own input:

* a return of a request is paid by outputs naming the request
  (`Application.moneyRouted`, `Application.paidToNaming`);
* a checkpoint spend is paid, for every payment its flow makes (refund, hunter,
  convictor), by outputs naming the spent checkpoint (`FlowPaid`, a clause of
  `CarrierHistory.spend`, the edge the checkpoint validator's spend corresponds to);
* a spend of the suspended machine (a claim, a refutation, a settlement, a lift or a conviction of
  a claimed or suspended checkpoint) is paid, for every payment its flow makes (the three
  payments of the ordinary flow, the settlement's payment to the claimant, a refuter's share of the
  stake and the stake a conviction returns to the claimant), by outputs naming the spent
  checkpoint (`SFlowPaid`, a field of `CarriedSuspension`). One repayment datum encodes every one
  of these payments (`Interpretation.decodeRepayment`).

With that, the output of the reproduced transaction can name the request or the
checkpoint, not both. `RefundExample.reproduced_transaction_refused` states that
the transaction is refused for each datum the shared output may carry;
`RefundExample.reproduced_shape_paid_exactly_is_accepted` states that the same shape, one
conviction and one return sharing a refund address and each paid exactly what it owes in an output
naming its own input, is accepted and composed. The payments of a settlement and of a return are
refused when the settlement's is untagged or the two share an output
(`RefundExample.settlement_untagged_refused`,
`RefundExample.settlement_and_return_sharing_one_output_refused`), and so is the untagged stake a
conviction returns (`RefundExample.stake_return_untagged_refused`). A settlement itself shares no
transaction: the validator asks for one redeemer
(`SpendRefusals.settlement_with_another_number_of_redeemers_refused`). A conviction of a suspended
checkpoint composes with a return
(`RefundExample.suspended_conviction_and_return_paid_exactly_is_accepted`). -/
namespace CardanoKeri.Application.Custody

open SingularApplicationHeld
open Checkpoint

/-- A sum of zeros is zero. -/
private theorem sum_of_zeros (l : List Nat) (zeros : ∀ n ∈ l, n = 0) : l.sum = 0 := by
  induction l with
  | nil => rfl
  | cons head tail ih =>
    simp [ih fun n member => zeros n (List.mem_cons_of_mem _ member), zeros head List.mem_cons_self]

/-- An address no return names (read as a checkpoint address) is owed nothing by
the application's returns. -/
private theorem returnsOwed_of_unnamed (i : Interpretation) (release : PublishedRelease)
    (o : Observation) (address : Checkpoint.Addr)
    (unnamed : address ∉ (requiredRefunds i release o).filterMap fun entry => i.refundTo entry.1) :
    returnsOwed i release o address = 0 := by
  have none : ((requiredRefunds i release o).filter fun entry => i.refundTo entry.1 == some address) = [] := by
    rw [List.filter_eq_nil_iff]
    intro entry named equal
    exact unnamed (List.mem_filterMap.mpr ⟨entry, named, by simpa using equal⟩)
  simp [returnsOwed, none]

/-- A payment that is not to `address` pays it nothing. -/
private theorem paymentTo_of_other (address : Checkpoint.Addr) (q : Option Payment)
    (other : ∀ p, q = some p → p.addr ≠ address) : Suspension.paymentTo address q = 0 := by
  cases q with
  | none => rfl
  | some p => simp [Suspension.paymentTo, other p rfl]

/-- An address no payment of a flow of the suspended machine names, and no stake it returns, is
owed nothing by that flow. -/
private theorem sflowOwed_of_unnamed (flow : Suspension.SFlow) (address : Checkpoint.Addr)
    (unnamed : address ∉ sflowAddresses flow) : sflowOwed flow address = 0 := by
  unfold sflowAddresses at unnamed
  rw [List.mem_append, not_or] at unnamed
  obtain ⟨payments, stake⟩ := unnamed
  have named : ∀ q : Payment, q ∈ flowPayments flow.base → q.addr ≠ address := by
    intro q member equal
    exact payments (List.mem_map.mpr ⟨q, member, equal⟩)
  have refund : Suspension.paymentTo address flow.base.refund = 0 :=
    paymentTo_of_other address _ fun p h =>
      named p (by simp [flowPayments, h])
  have hunter : Suspension.paymentTo address flow.base.hunter = 0 :=
    paymentTo_of_other address _ fun p h =>
      named p (by simp [flowPayments, h])
  have convictor : Suspension.paymentTo address flow.base.convictor = 0 :=
    paymentTo_of_other address _ fun p h =>
      named p (by simp [flowPayments, h])
  have returned : ((flow.stakeOut.map fun (to, v) => if to = address then v else 0).getD 0) = 0 := by
    cases h : flow.stakeOut with
    | none => rfl
    | some pair =>
      obtain ⟨to, v⟩ := pair
      have : to ≠ address := fun equal => stake (by simp [h, equal])
      simp [this]
  unfold sflowOwed Suspension.SFlow.receivedBy
  rw [refund, hunter, convictor, returned]

/-- An address no step names is owed nothing by the transaction. -/
private theorem owed_of_unnamed (i : Interpretation) (release : PublishedRelease)
    (o : Observation) (flows : List Suspension.SFlow) (address : Checkpoint.Addr)
    (unnamed : address ∉ owedAddresses i release o flows) :
    owedInTransaction i release o flows address = 0 := by
  unfold owedAddresses at unnamed
  rw [List.mem_append, not_or] at unnamed
  unfold owedInTransaction
  rw [returnsOwed_of_unnamed i release o address unnamed.2, Nat.zero_add]
  apply sum_of_zeros
  intro n named
  obtain ⟨flow, member, rfl⟩ := List.mem_map.mp named
  exact sflowOwed_of_unnamed flow address fun found =>
    unnamed.1 (List.mem_flatMap.mpr ⟨flow, member, found⟩)

/-- The executable mirror of `ComposedRefundsPaid` decides it. -/
theorem composedRefundsPaidB_iff (i : Interpretation) (release : PublishedRelease)
    (o : Observation) (flows : List Suspension.SFlow) :
    composedRefundsPaidB i release o flows = true ↔ ComposedRefundsPaid i release o flows := by
  unfold composedRefundsPaidB ComposedRefundsPaid
  rw [List.all_eq_true]
  constructor
  · intro checked address
    by_cases named : address ∈ owedAddresses i release o flows
    · simpa using checked address named
    · rw [owed_of_unnamed i release o flows address named]
      exact Nat.zero_le _
  · intro paid address _
    simpa using paid address

/-- **The composed refund guarantee over every reachable transaction.**

Given any transaction of the ledger (`Transaction`), the checkpoint spends it
carries (a list of `CarriedSpend`, each a `CarrierHistory.spend` edge whose
transaction is this one, hence reachable from the deployment) and the spends of the suspended
machine it carries (a list of `CarriedSuspension`, each a step of the machine from a state it
reaches, spending an input of this transaction whose datum records that state), all naming
different spent outputs, when the application accepts the transaction's
observation, then every address some step owes is paid by the outputs at least
what all steps owe it (`ComposedRefundsPaid`). The lists are any length and each
carried spend has its own parameters and system environment, so spends of
checkpoints of different releases are in the domain.

**The statement extends the one before it.** With no suspension spend the statement is the
earlier one: the flows composed are those of the carried spends (`CarriedSpend.step` is the spend's
own flow, with no stake). Each suspension spend adds the flow of its step, which owes everything
the flow pays (`SFlow.receivedBy`): the same three payments and, besides, the stake it returns, so
the settlement's payment to the claimant and the stake of a claimed conviction are owed and
checked like a refund. The guarantee is the same one over more steps; nothing is narrowed. The
suspended machine is reached on its own history (`Suspension.Reachable`), not as an edge of a
`CarrierHistory`: the model has no system whose checkpoint state is the machine's.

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
    (spends : List (CarriedSpend i tx)) (suspensions : List (CarriedSuspension i tx)),
    (spends.map CarriedSpend.spent ++ suspensions.map CarriedSuspension.spent).Nodup →
    accepted i aenv rp cp release tx.observation = true →
    ComposedRefundsPaid i release tx.observation
      (spends.map CarriedSpend.step ++ suspensions.map CarriedSuspension.flow)

/-- **The composed refund guarantee holds.** Every transaction the model accepts, with any
number of checkpoint spends it carries at any registries or releases and any number of returns,
pays each address at least what all its steps owe it. -/
theorem refunds_composed_in_every_transaction : RefundsComposedInEveryTransaction :=
  fun _ _ _ _ _ _ _ tx spends suspensions distinct ok =>
    composed_refunds_paid tx spends suspensions distinct ok

/-- **Totals paid to an address do not compose.** Read as totals paid to an address by any
output, the conviction alone and the return alone are each satisfied by the one output that pays
the refund address its larger amount, while the two together are not (`ComposedRefundsPaid` over
the whole transaction fails). This is the double satisfaction the repayment datum removes: a check
that counts every output paying the address cannot see another check counting the same output. -/
theorem reproduced_steps_each_paid_alone :
    ∃ (i : Interpretation) (release : PublishedRelease) (o : Observation) (flow : Checkpoint.Flow),
      ComposedRefundsPaid i release {o with actions := []} [{ base := flow }] ∧
      ComposedRefundsPaid i release o [] ∧
      ¬ ComposedRefundsPaid i release o [{ base := flow }] := by
  obtain ⟨i, release, o, flow, conviction, returned, together⟩ := RefundExample.reproduced_step_verdicts
  exact ⟨i, release, o, flow, (composedRefundsPaidB_iff ..).mp conviction,
    (composedRefundsPaidB_iff ..).mp returned,
    fun paid => by simp [(composedRefundsPaidB_iff ..).mpr paid] at together⟩

#print axioms composedRefundsPaidB_iff
#print axioms refunds_composed_in_every_transaction
#print axioms RefundExample.reproduced_transaction_refused
#print axioms RefundExample.reproduced_shape_paid_exactly_is_accepted
#print axioms RefundExample.settlement_untagged_refused
#print axioms RefundExample.settlement_and_return_sharing_one_output_refused
#print axioms RefundExample.stake_return_untagged_refused
#print axioms RefundExample.suspended_conviction_and_return_paid_exactly_is_accepted
#print axioms reproduced_steps_each_paid_alone

end CardanoKeri.Application.Custody
