import CardanoKeri.Signer.Protection

/-! # What the signer reads as a payment is what the step counts as a payment

A step pays an address only through outputs that name the input the step spends: the application
counts a refund in `paidToNaming`, a checkpoint spend counts its flow in `paidToAddressNaming`
(`FlowPaid`, `SFlowPaid`). The signer's statements read a payment the same way
(`paymentNaming`): no token, no stake credential, exactly the repayment datum naming the spent
input. This module states that the two readings agree.

For each kind of payment the signer reads, the step's check that counts it:

| payment | read by the signer | counted by the step |
|---|---|---|
| the refund of a return | `isRefund`, `paidNaming` | `paidToNaming` in `moneyRouted` |
| the refund, hunter and convictor payments of a checkpoint spend | `flowPayments`, `paymentOf` | `paidToAddressNaming` in `FlowPaid` |
| the settlement of a claim and the stake a claim or its conviction returns | `sflowPayments`, `paymentOf` | `paidToAddressNaming` in `SFlowPaid` |

Every theorem here is about what the signer's payment statement says of the outputs it lets leave
the payer, and about what the step's check counts. The step's own acceptance is a conjunct of the
signer's acceptance (`Acceptance.lean`): the lower bound on what is paid comes from it, the upper
bound from the signer's statement. -/

set_option autoImplicit false

namespace CardanoKeri.Signer

open Singular SingularApplicationHeld CardanoKeri.Application CardanoKeri.Checkpoint
open CardanoKeri.Application.Custody

/-! ## The payments of the suspended machine

A spend of the suspended machine pays its flow's payments (refund, hunter, convictor: the
settlement of a claim is the hunter's payment of the freeze bond to the claimant) and returns a
stake (`stakeOut`).

**The signer accepts no suspended spend yet.** `SpendAccepted` is the premises of
`CarrierHistory.spend`, an ordinary checkpoint step; the suspended machine's spends are not edges of
that history, so no `*SignerAccepts` definition accepts a transaction that carries one. What is
stated here is the bridge a signer statement for them will use: the payment reading is generic over
the payment list and the successor test (`unaccountedBy`), and this list owes every address what
`sflowOwed` owes it (`sflowPayments_owe_what_the_flow_owes`). A follow-up of issue 754 tracks the
signer's acceptance of the suspended spends. -/

/-- The payments a flow of the suspended machine owes, as address and amount. -/
def sflowPayments (flow : Suspension.SFlow) : List (Nat × Nat) :=
  Signer.flowPayments flow.base ++ (flow.stakeOut.map fun entry => (entry.1, entry.2)).toList

/-! ## Sums over lists -/

/-- Sums over a filter grow with the test. -/
theorem sum_filter_le {α : Type} (p q : α → Bool) (f : α → Nat) (h : ∀ a, p a = true → q a = true)
    (l : List α) : ((l.filter p).map f).sum ≤ ((l.filter q).map f).sum := by
  induction l with
  | nil => simp
  | cons a l ih =>
    by_cases hp : p a = true
    · have hq := h a hp
      simp [List.filter_cons, hp, hq]
      omega
    · by_cases hq : q a = true
      · simp [List.filter_cons, hp, hq]
        omega
      · simp [List.filter_cons, hp, hq]
        omega

/-- Erasing one occurrence lowers a sum by at most that occurrence. -/
theorem sum_le_erase {α : Type} [BEq α] [LawfulBEq α] (f : α → Nat) (x : α) (l : List α) :
    (l.map f).sum ≤ ((l.erase x).map f).sum + f x := by
  induction l with
  | nil => simp
  | cons y l ih =>
    by_cases e : y = x
    · subst e
      simp
      omega
    · have ne : (y == x) = false := beq_eq_false_iff_ne.mpr e
      simp [List.erase_cons, ne]
      omega

/-- A sum over a filter is a sum of the value where the test holds and nothing elsewhere. -/
theorem sum_filter_eq {α : Type} (c : α → Bool) (f : α → Nat) (l : List α) :
    ((l.filter c).map f).sum = (l.map fun a => if c a = true then f a else 0).sum := by
  induction l with
  | nil => simp
  | cons a l ih =>
    by_cases h : c a = true
    · simp [List.filter_cons, h, ih]
    · simp [List.filter_cons, h, ih]

/-- What a payment read as nothing, or as another address, adds to the sum for an address. -/
def toAddress (address : Nat) : Option (Nat × Nat) → Nat
  | some q => if q.1 == address then q.2 else 0
  | none => 0

/-- If erasing one occurrence of each payment leaves nothing, what the entries hold for an address
is at most what the payments owe it. -/
theorem erase_foldl_sum_le (address : Nat) (payments : List (Nat × Nat)) :
    ∀ rest : List (Option (Nat × Nat)),
      payments.foldl (fun rest q => rest.erase (some q)) rest = [] →
      (rest.map (toAddress address)).sum ≤
        ((payments.filter fun q => q.1 == address).map (·.2)).sum := by
  induction payments with
  | nil =>
    intro rest h
    simp at h
    simp [h]
  | cons q payments ih =>
    intro rest h
    have step := ih (rest.erase (some q)) h
    have erased := sum_le_erase (toAddress address) (some q) rest
    by_cases e : (q.1 == address) = true
    · simp [List.filter_cons, e, toAddress] at step erased ⊢
      omega
    · simp [List.filter_cons, e, toAddress] at step erased ⊢
      omega

/-! ## What a payment is -/

/-- A payment of a return is at the address the return owes and names the request it spends; it
carries no token and no stake credential. -/
theorem isRefund_names_its_return (i : Interpretation) (release : PublishedRelease)
    (o : Observation) (x : ObservedOutput) (refund : isRefund i release o x = true) :
    ∃ entry ∈ requiredReturns i release o,
      x.credential = entry.2.1 ∧ i.repays x = some entry.1 ∧ x.assets = [] ∧
        x.stakingCredential = none := by
  unfold isRefund at refund
  obtain ⟨entry, member, held⟩ := List.any_eq_true.mp refund
  simp only [Bool.and_eq_true, beq_iff_eq, paymentNaming] at held
  obtain ⟨credential, ⟨assets, staking⟩, repays⟩ := held
  exact ⟨entry, member, credential.symm, repays, assets, staking⟩

/-- A payment read for a checkpoint is at an address in the form the flow names it, holds the
amount the output holds, names the checkpoint, and carries no token and no stake credential. -/
theorem paymentOf_names_the_checkpoint (i : Interpretation) (ref : OutRef) (x : ObservedOutput)
    (q : Nat × Nat) (read : paymentOf i ref x = some q) :
    i.refundTo x.credential = some q.1 ∧ q.2 = x.lovelace ∧ i.repays x = some ref ∧
      x.assets = [] ∧ x.stakingCredential = none := by
  unfold paymentOf at read
  split at read
  · rename_i tagged
    simp only [paymentNaming, Bool.and_eq_true, beq_iff_eq] at tagged
    obtain ⟨⟨assets, staking⟩, repays⟩ := tagged
    cases hr : i.refundTo x.credential with
    | none => rw [hr] at read; simp at read
    | some address =>
      rw [hr] at read
      simp only [Option.map_some, Option.some.injEq] at read
      subst read
      exact ⟨rfl, rfl, repays, assets, staking⟩
  · simp at read

/-- An output that does not name the checkpoint, or carries a token or a stake credential, reads
as no payment. -/
theorem paymentOf_requires_the_tag (i : Interpretation) (ref : OutRef) (x : ObservedOutput)
    (untagged : paymentNaming i ref x = false) : paymentOf i ref x = none := by
  unfold paymentOf
  simp [untagged]

/-! ## The application's refunds -/

/-- **A refund the signer lets leave the payer is one the return's own check counts.** When the
signer's payment statement holds, every return whose refund address is not the payer's has what it
owes paid in payments naming its request, and those payments are among the outputs `moneyRouted`
counts for that request (`paidToNaming`). -/
theorem refund_payments_are_counted_by_the_return (i : Interpretation) (release : PublishedRelease)
    (genesis : GenesisAmounts) (payer : Address) (o : Observation)
    (holds : NothingButPayments i release genesis payer o) :
    ∀ entry ∈ requiredReturns i release o, entry.2.1 ≠ payer.paymentCredential →
      owedNaming (requiredReturns i release o) entry.1 ≤
        paidToNaming i o.outputs entry.2.1 entry.1 := by
  intro entry member elsewhere
  rw [← holds.2.1 entry member elsewhere]
  unfold paidNaming paidToNaming
  refine sum_filter_le (fun x => x.credential == entry.2.1 && paymentNaming i entry.1 x)
    (fun x => x.credential == entry.2.1 && i.repays x == some entry.1) (·.lovelace) ?_ o.outputs
  intro x tagged
  simp only [Bool.and_eq_true, paymentNaming] at tagged ⊢
  exact ⟨tagged.1, tagged.2.2⟩

/-! ## The signer's full acceptance pays every payee

The two theorems below are about the signer's *whole* acceptance, not its payment statement: the
statement skips an output that returns to the payer, so a payer who is also a payee is paid by the
step's own check, a conjunct of the acceptance. -/

/-- **The signer's acceptance of a return pays every refund address, the payer's own included.**
Every return of an accepted application transaction has what it owes paid in outputs naming its
request: the `moneyRouted` check of the step, whoever the payer is. -/
theorem application_acceptance_pays_every_payee (i : Interpretation) (env : Application.Env)
    (rp : CardanoKeri.Registry.Params) (cp : CardanoKeri.Checkpoint.Params)
    (release : PublishedRelease) (genesis : GenesisAmounts) (d : Scripts) (script : Nat → Bool)
    (payer : Address) (o : Observation)
    (accepts : ApplicationSignerAccepts i env rp cp release genesis d script payer o) :
    ∀ entry ∈ requiredReturns i release o,
      owedNaming (requiredReturns i release o) entry.1 ≤
        paidToNaming i o.outputs entry.2.1 entry.1 := by
  have routed := accepts.1
  unfold accepted at routed
  simp only [Bool.and_eq_true] at routed
  have money := routed.1.1.2
  unfold moneyRouted at money
  simp only [Bool.and_eq_true, List.all_eq_true, decide_eq_true_eq] at money
  intro entry member
  exact money.1 entry member

/-- **The signer's acceptance of a checkpoint spend pays every payee of its flow, the payer's own
included.** The refund, the hunter and the convictor are each paid, at least what the flow owes
them, by outputs naming the spent checkpoint: the `FlowPaid` check of the step, whoever the payer
is. -/
theorem checkpoint_acceptance_pays_every_payee (i : Interpretation)
    (rp : CardanoKeri.Registry.Params) (p : Checkpoint.Params) (env : SystemEnv)
    (token : TokenId) (aid : AID) {w w' : CandidateWorld} (tx : Transaction w w') (s : Sys)
    (old out : ObservedOutput) (action : Checkpoint.Action) (now : Slot) (flow : Flow)
    (state : Checkpoint.State) (release : PublishedRelease) (d : Scripts) (script : Nat → Bool)
    (payer : Address)
    (accepts : CheckpointSignerAccepts i rp p env token aid tx s old out action now flow state
      release d script payer) :
    FlowPaid (releaseTerms i rp p) tx.observation.outputs old.reference flow :=
  accepts.1.2.2.2.2.2.2.2.1

/-! ## The checkpoint spends' payments -/

/-- The signer's list of payments of an ordinary flow owes every address what the step's check
owes it. -/
theorem flowPayments_owe_what_the_flow_owes (flow : Checkpoint.Flow) (address : Checkpoint.Addr) :
    (((Signer.flowPayments flow).filter fun q => q.1 == address).map (·.2)).sum =
      Custody.flowOwed flow address := by
  unfold Signer.flowPayments Custody.flowOwed Custody.flowPayments Custody.paymentTotal
  generalize [flow.refund, flow.hunter, flow.convictor].filterMap id = payments
  induction payments with
  | nil => simp
  | cons q payments ih =>
    by_cases e : (q.addr == address) = true
    · simp [List.filter_cons, e] at ih ⊢
      omega
    · simp [List.filter_cons, e] at ih ⊢
      omega

/-- The signer's list of payments of a flow of the suspended machine owes every address what the
step's check owes it: the flow's payments and the stake it returns (`sflowOwed`). -/
theorem sflowPayments_owe_what_the_flow_owes (flow : Suspension.SFlow)
    (address : Checkpoint.Addr) :
    (((sflowPayments flow).filter fun q => q.1 == address).map (·.2)).sum =
      Custody.sflowOwed flow address := by
  have base := flowPayments_owe_what_the_flow_owes flow.base address
  have owed : Custody.flowOwed flow.base address =
      Suspension.paymentTo address flow.base.refund + Suspension.paymentTo address flow.base.hunter +
        Suspension.paymentTo address flow.base.convictor := by
    have one : ∀ q : Option Checkpoint.Payment,
        (((q.toList.filter fun p => p.addr == address).map Custody.paymentTotal)).sum =
          Suspension.paymentTo address q := by
      intro q
      cases q with
      | none => simp [Suspension.paymentTo]
      | some p =>
        by_cases e : p.addr = address
        · simp [Suspension.paymentTo, Suspension.paymentValue, Payment?.dreg, Payment?.b,
            Payment?.pool, Custody.paymentTotal, e]
        · simp [Suspension.paymentTo, e]
    have listed : [flow.base.refund, flow.base.hunter, flow.base.convictor].filterMap id =
        flow.base.refund.toList ++ flow.base.hunter.toList ++ flow.base.convictor.toList := by
      cases flow.base.refund <;> cases flow.base.hunter <;> cases flow.base.convictor <;> rfl
    unfold Custody.flowOwed Custody.flowPayments
    rw [listed]
    simp only [List.filter_append, List.map_append, List.sum_append_nat, one]
  unfold sflowPayments Custody.sflowOwed Suspension.SFlow.receivedBy
  rw [List.filter_append, List.map_append, List.sum_append_nat, base, owed]
  cases flow.stakeOut with
  | none => simp
  | some entry =>
    obtain ⟨a, v⟩ := entry
    by_cases e : a = address
    · simp [e]
    · simp [e]

/-- **Every output the signer lets leave the payer for a payment is one the step counts.** If
nothing is left unaccounted after the payer's outputs, the successor and the payments, then every
other output is a payment of the list, at that address and amount, naming the spent checkpoint, with
no token and no stake credential. -/
theorem payments_are_counted_by_the_spend (i : Interpretation) (ref : OutRef) (payer : Address)
    (isSuccessor : ObservedOutput → Bool) (payments : List (Nat × Nat)) (o : Observation)
    (holds : unaccountedBy i ref payer isSuccessor payments o = []) :
    ∀ x ∈ o.outputs, returnsTo payer x = false → isSuccessor x = false →
      ∃ q ∈ payments, i.refundTo x.credential = some q.1 ∧ x.lovelace = q.2 ∧
        i.repays x = some ref ∧ x.assets = [] ∧ x.stakingCredential = none := by
  intro x member notPayer notSuccessor
  have listed : paymentOf i ref x ∈
      (o.outputs.filter fun x => !returnsTo payer x && !isSuccessor x).map (paymentOf i ref) :=
    List.mem_map.mpr ⟨x, List.mem_filter.mpr ⟨member, by simp [notPayer, notSuccessor]⟩, rfl⟩
  obtain ⟨q, inList, read⟩ := erase_foldl_nil payments _ holds _ listed
  obtain ⟨address, amount, repays, assets, staking⟩ := paymentOf_names_the_checkpoint i ref x q read
  exact ⟨q, inList, address, amount.symm, repays, assets, staking⟩

/-- **The payments the signer lets leave the payer are at most what the flow owes.** Whatever the
spend's outputs pay an address, in outputs that are neither the payer's nor the successor, the
flow owes it at least that much. The lower bound is the step's own `FlowPaid`. -/
theorem payments_are_at_most_owed (i : Interpretation) (ref : OutRef) (payer : Address)
    (isSuccessor : ObservedOutput → Bool) (payments : List (Nat × Nat)) (o : Observation)
    (holds : unaccountedBy i ref payer isSuccessor payments o = []) (address : Nat) :
    (((o.outputs.filter fun x => !returnsTo payer x && !isSuccessor x &&
        i.refundTo x.credential == some address).map (·.lovelace)).sum) ≤
      (((payments.filter fun q => q.1 == address).map (·.2)).sum) := by
  have counted := payments_are_counted_by_the_spend i ref payer isSuccessor payments o holds
  have bound := erase_foldl_sum_le address payments _ holds
  refine Nat.le_trans (Nat.le_of_eq ?_) bound
  have swap : (fun x : ObservedOutput => (!returnsTo payer x && !isSuccessor x) &&
      (i.refundTo x.credential == some address)) = fun x =>
      (i.refundTo x.credential == some address) && (!returnsTo payer x && !isSuccessor x) :=
    funext fun x => Bool.and_comm _ _
  rw [swap, ← List.filter_filter, sum_filter_eq, List.map_map]
  have kept : ∀ x ∈ o.outputs.filter (fun x => !returnsTo payer x && !isSuccessor x),
      (if (i.refundTo x.credential == some address) = true then x.lovelace else 0) =
        (toAddress address ∘ paymentOf i ref) x := by
    intro x hx
    obtain ⟨member, test⟩ := List.mem_filter.mp hx
    simp only [Bool.and_eq_true, Bool.not_eq_true'] at test
    obtain ⟨q, _, address', amount, repays, assets, staking⟩ :=
      counted x member test.1 test.2
    have read : paymentOf i ref x = some (q.1, x.lovelace) := by
      unfold paymentOf
      have tagged : paymentNaming i ref x = true := by
        simp [paymentNaming, repays, assets, staking]
      simp [tagged, address']
    simp only [Function.comp, read, toAddress]
    by_cases e : (q.1 == address) = true
    · have : (i.refundTo x.credential == some address) = true := by
        rw [address']; simpa using e
      simp [e, this]
    · have : (i.refundTo x.credential == some address) = false := by
        rw [address']; simpa using e
      simp [e, this]
  have rewritten : ((o.outputs.filter fun x => !returnsTo payer x && !isSuccessor x).map
      fun a => if (i.refundTo a.credential == some address) = true then a.lovelace else 0) =
      ((o.outputs.filter fun x => !returnsTo payer x && !isSuccessor x).map
        (toAddress address ∘ paymentOf i ref)) :=
    List.map_congr_left kept
  rw [rewritten]

/-- The checkpoint spend of an ordinary flow, stated for the signer's own statement. -/
theorem checkpoint_payments_are_counted (i : Interpretation) (release : PublishedRelease)
    (token : TokenId) (aid : AID) (payer : Address) (old : ObservedOutput) (flow : Flow)
    (state : Checkpoint.State) (o : Observation)
    (holds : CheckpointNothingButPayments i release token aid payer old flow state o) :
    ∀ x ∈ o.outputs, returnsTo payer x = false →
      successor i release token aid old state x = false →
      ∃ q ∈ Signer.flowPayments flow, i.refundTo x.credential = some q.1 ∧
        x.lovelace = q.2 ∧ i.repays x = some old.reference ∧ x.assets = [] ∧
        x.stakingCredential = none := by
  have held := holds.2.1
  unfold unaccounted at held
  exact payments_are_counted_by_the_spend i old.reference payer
    (successor i release token aid old state) _ o held

end CardanoKeri.Signer
