import CardanoKeri.ApplicationWholeAddress
import CardanoKeri.ApplicationBookedHistory
import CardanoKeri.Signer.PaymentControls

/-! # The signer reads a payment at the whole address it is owed to

The signer's statements read a payment only at an address with no stake part, while the validators
require the whole address the booking named, so an honest return to a refund address with a stake part
was refused. The signer now reads a payment at exactly the address it is owed to, stake part included.

Two things changed with it, and both are compared here with the model as it was, on the signer's
acceptance of an application transaction without what a booking must name (`ApplicationPaymentsAccepted`;
the rest of `ApplicationSignerAccepts` is compared in `Signer/BookingRefund.lean`):

* **what is accepted now and was not** pays a refund at a whole address with a stake part
  (`return_accepted_only_now_pays_a_whole_address`);
* **what was accepted and is not now** is one case (`return_no_longer_accepted_is_paid_at_the_payers_stake_part`):
  the refund is owed to the payer's payment credential alone and is paid, in whole or in part, to the
  payer's own address with its stake part. The application's validator refuses it; the model counted it,
  because it compared the payment credential alone.

Both that one case and `plain_returns_are_judged_as_before` ask that every request the transaction folds
was booked (`Application.FoldedRequestsBooked`), as every folded request of a ledger history was
(`Application.folded_requests_were_booked`). A request nobody could book commits any datum, a repayment
datum included, and the old sum counted the holding delivered for it as a refund at its payment
credential (`WholeAddressControls.never_booked_request_no_longer_accepted`). The new sum refuses that too.

A number stands for a payment credential or for an address with a stake part, never for both
(`Interpretation.addressOf_credential`). The comparisons are about transactions whose outputs, and
whose payer, are written with payment credentials (`WrittenWithCredentials`), as every transaction of
the ledger is.

For a checkpoint step the comparison is of the signer's payment statement
(`CheckpointNothingButPayments`). What the checkpoint's validator counts (`Custody.paidToAddressNaming`)
is not compared here: its index, amount and exactness belong to issue 778. -/

namespace CardanoKeri.Signer
open Singular SingularApplicationHeld CardanoKeri.Application
open CardanoKeri.Checkpoint (Flow)

/-! ## The model as it was -/

/-- What the application counted for a refund before: at the payment credential, whatever the stake
part. -/
def paidToNamingBefore (i : Interpretation) (outputs : List ObservedOutput) (address : Nat)
    (ref : OutRef) : Nat :=
  ((outputs.filter fun x => x.credential == address && i.repays x == some ref).map (·.lovelace)).sum

/-- `Application.moneyRouted` as it was. -/
def moneyRoutedBefore (i : Interpretation) (release : PublishedRelease) (o : Observation) : Bool :=
  let returns := requiredReturns i release o
  returns.all (fun entry =>
    ((returns.filter fun other => other.1 == entry.1).map (·.2.2)).sum ≤
      paidToNamingBefore i o.outputs entry.2.1 entry.1) &&
  requiredTreasury i release o ≤ o.donation

/-- `Application.accepted` as it was. -/
def acceptedBefore (i : Interpretation) (env : Application.Env) (rp : CardanoKeri.Registry.Params)
    (cp : CardanoKeri.Checkpoint.Params) (release : PublishedRelease) (o : Observation) : Bool :=
  recordsUnspent i release o && inputsCovered release o &&
    o.actions.all (action i env rp cp release o) && moneyRoutedBefore i release o &&
    mintClosed i release o && bookedOnce o

/-- A payment as the signer read it before: at an address with no stake part. -/
def paymentNamingBefore (i : Interpretation) (ref : OutRef) (x : ObservedOutput) : Bool :=
  x.assets == [] && x.stakingCredential == none && i.repays x == some ref

def isRefundBefore (i : Interpretation) (release : PublishedRelease) (o : Observation)
    (x : ObservedOutput) : Bool :=
  (requiredReturns i release o).any fun entry =>
    entry.2.1 == x.credential && paymentNamingBefore i entry.1 x

def paidNamingBefore (i : Interpretation) (outputs : List ObservedOutput) (address : Nat)
    (ref : OutRef) : Nat :=
  ((outputs.filter fun x => x.credential == address && paymentNamingBefore i ref x).map
    (·.lovelace)).sum

/-- `NothingButPayments` as it was. -/
def NothingButPaymentsBefore (i : Interpretation) (release : PublishedRelease)
    (genesis : GenesisAmounts) (payer : Address) (o : Observation) : Prop :=
  (∀ index x, o.outputs[index]? = some x →
    returnsTo payer x = true ∨ o.actions.any (places i release genesis o index x) = true ∨
      isRefundBefore i release o x = true) ∧
  (∀ entry ∈ requiredReturns i release o, entry.2.1 ≠ payer.paymentCredential →
    paidNamingBefore i o.outputs entry.2.1 entry.1 =
      owedNaming (requiredReturns i release o) entry.1) ∧
  DonationIs (requiredTreasury i release o) o

/-- The Bool form of `NothingButPaymentsBefore`, for evaluation. -/
def nothingButPaymentsBeforeB (i : Interpretation) (release : PublishedRelease)
    (genesis : GenesisAmounts) (payer : Address) (o : Observation) : Bool :=
  (o.outputs.zipIdx.all fun (x, index) =>
    returnsTo payer x || o.actions.any (places i release genesis o index x) ||
      isRefundBefore i release o x) &&
  ((requiredReturns i release o).all fun entry =>
    entry.2.1 == payer.paymentCredential ||
      paidNamingBefore i o.outputs entry.2.1 entry.1 ==
        owedNaming (requiredReturns i release o) entry.1) &&
  donationIsB (requiredTreasury i release o) o

/-- The Bool form of `NothingButPaymentsBefore` agrees with it. -/
theorem nothingButPaymentsBeforeB_iff (i : Interpretation) (release : PublishedRelease)
    (genesis : GenesisAmounts) (payer : Address) (o : Observation) :
    nothingButPaymentsBeforeB i release genesis payer o = true ↔
      NothingButPaymentsBefore i release genesis payer o := by
  unfold nothingButPaymentsBeforeB NothingButPaymentsBefore
  rw [Bool.and_eq_true, Bool.and_eq_true, and_assoc]
  refine and_congr ?_ (and_congr ?_ (donationIsB_iff _ o))
  · rw [zipIdx_all_iff o.outputs (fun x index => returnsTo payer x ||
      o.actions.any (places i release genesis o index x) || isRefundBefore i release o x)]
    simp only [Bool.or_eq_true, or_assoc]
  · simp only [List.all_eq_true, Bool.or_eq_true, beq_iff_eq]
    exact forall_congr' fun entry => forall_congr' fun _ => Decidable.or_iff_not_imp_left

/-- `ApplicationPaymentsAccepted` as it was. -/
def ApplicationSignerAcceptsBefore (i : Interpretation) (env : Application.Env)
    (rp : CardanoKeri.Registry.Params) (cp : CardanoKeri.Checkpoint.Params)
    (release : PublishedRelease) (genesis : GenesisAmounts) (d : Scripts) (script : Nat → Bool)
    (payer : Address) (o : Observation) : Prop :=
  acceptedBefore i env rp cp release o = true ∧
    NothingButPaymentsBefore i release genesis payer o ∧ OnlyDeploymentScripts d script o

/-- A checkpoint's payment as the signer read it before. -/
def paymentOfBefore (i : Interpretation) (ref : OutRef) (x : ObservedOutput) : Option (Nat × Nat) :=
  if paymentNamingBefore i ref x then (i.refundTo x.credential).map fun address =>
    (address, x.lovelace) else none

def unaccountedByBefore (i : Interpretation) (ref : OutRef) (payer : Address)
    (isSuccessor : ObservedOutput → Bool) (payments : List (Nat × Nat)) (o : Observation) :
    List (Option (Nat × Nat)) :=
  payments.foldl (fun rest q => rest.erase (some q))
    ((o.outputs.filter fun x => !returnsTo payer x && !isSuccessor x).map (paymentOfBefore i ref))

/-- The outputs and the payer are written with payment credentials: none of their credentials is a
number that stands for an address with a stake part. -/
def WrittenWithCredentials (i : Interpretation) (payer : Address) (o : Observation) : Prop :=
  i.addressOf payer.paymentCredential = ⟨payer.paymentCredential, none⟩ ∧
    ∀ x ∈ o.outputs, i.addressOf x.credential = ⟨x.credential, none⟩

/-! ## Supporting facts -/

private theorem sum_filter_mono {α : Type} (p q : α → Bool) (f : α → Nat) (l : List α)
    (h : ∀ a ∈ l, p a = true → q a = true) :
    ((l.filter p).map f).sum ≤ ((l.filter q).map f).sum := by
  induction l with
  | nil => exact Nat.le_refl _
  | cons a t ih =>
    have rest := ih fun b hb => h b (List.mem_cons_of_mem _ hb)
    have head := h a List.mem_cons_self
    cases hp : p a <;> cases hq : q a
    · simpa [List.filter_cons, hp, hq] using rest
    · simp only [List.filter_cons, hp, hq, Bool.false_eq_true, if_false, if_true, List.map_cons,
        List.sum_cons]
      omega
    · simp [hp, hq] at head
    · simp only [List.filter_cons, hp, hq, if_true, List.map_cons, List.sum_cons]
      omega

private theorem sum_filter_none {α : Type} (p : α → Bool) (f : α → Nat) (l : List α)
    (h : ∀ a ∈ l, p a = false) : ((l.filter p).map f).sum = 0 := by
  rw [List.filter_eq_nil_iff.mpr fun a mem => by simp [h a mem]]
  rfl

private theorem addressOf_unstaked (i : Interpretation) {raw : Nat}
    (plain : (i.addressOf raw).stakingCredential = none) : i.addressOf raw = ⟨raw, none⟩ := by
  have key := i.addressOf_plain raw plain
  cases h : i.addressOf raw
  simp_all

private theorem repays_datum {i : Interpretation} {x : ObservedOutput} {ref : OutRef}
    (names : i.repays x = some ref) :
    ∃ raw, x.datum = .application raw ∧ i.decodeRepayment raw ≠ none := by
  unfold Interpretation.repays at names
  split at names
  · rename_i raw is
    exact ⟨raw, is, by simp [names]⟩
  · contradiction

/-- **Nothing an action places is a repayment**, when the requests the transaction folds were booked. -/
private theorem placed_repays_nothing (i : Interpretation) (release : PublishedRelease)
    (genesis : GenesisAmounts) (o : Observation) (booked : FoldedRequestsBooked i o) (index : Nat)
    (x : ObservedOutput) (placed : o.actions.any (places i release genesis o index x) = true)
    (ref : OutRef) : i.repays x ≠ some ref := by
  intro names
  obtain ⟨raw, is, repayment⟩ := repays_datum names
  obtain ⟨noRequest, noConfiguration, noCheckpoint, _⟩ := i.repaymentDisjoint raw repayment
  obtain ⟨a, member, holds⟩ := List.any_eq_true.mp placed
  have state : ∀ registry, registryState release registry x = false := by
    intro registry; simp [registryState, is]
  have locator : ∀ registry seed, registryLocator i release registry seed x = false := by
    intro registry seed
    unfold registryLocator
    rw [is]
    simp only [Bool.and_eq_false_iff]
    exact Or.inr (by rfl)
  have request : decoded i.decode x = none := by simp [decoded, is, noRequest]
  have configuration : ∀ registry, configurationShape i release registry x = false := by
    intro registry; simp [configurationShape, configurationDatum, configurationDatumBy, is, noConfiguration]
  have termination : ∀ registry key,
      terminationShape .none i.hash i.code release x registry key = false := by
    intro registry key
    unfold terminationShape appGuard
    rw [is]
    simp only [none_beq_flip, Bool.false_eq_true, if_false, Bool.and_eq_false_iff]
    exact Or.inl (Or.inr (by rfl))
  unfold places placement at holds
  cases a with
  | createConfiguration seed at_ => simp [configuration, state, locator] at holds
  | bookRegistration at_ => simp [request] at holds
  | foldRegistration input holding =>
    dsimp only at holds
    split at holds
    · rename_i spent named
      split at holds
      · rename_i data reads
        split at holds
        · rename_i shape
          simp only [Bool.and_eq_true] at shape
          have delivers := shape.1.2
          simp only [delivered, Bool.and_eq_true, decide_eq_true_eq] at delivers
          have same := delivers.1.1.1.2
          rw [is] at same
          have eq : raw = data.initialDatum := by injection same
          have checkpoint := booked input holding member spent data named reads
          rw [← eq, noCheckpoint] at checkpoint
          contradiction
        · simp [state] at holds
      · simp at holds
    · simp at holds
  | returnRegistration input => simp at holds
  | foldTermination input registry key => simp [state] at holds
  | bookTermination input at_ registry key => simp [termination] at holds

/-- **Before, an output that names a return and has a stake part was the payer's.** -/
private theorem staked_repayment_was_the_payers {i : Interpretation} {release : PublishedRelease}
    {genesis : GenesisAmounts} {payer : Address} {o : Observation} (booked : FoldedRequestsBooked i o)
    (before : NothingButPaymentsBefore i release genesis payer o) {x : ObservedOutput}
    (member : x ∈ o.outputs) {ref : OutRef} (names : i.repays x = some ref)
    (staked : x.stakingCredential ≠ none) : x.address = payer := by
  obtain ⟨index, bound, at_⟩ := List.mem_iff_getElem.mp member
  have here : o.outputs[index]? = some x := by rw [List.getElem?_eq_getElem bound, at_]
  rcases before.1 index x here with own | placed | refund
  · simpa [returnsTo] using own
  · exact absurd names (placed_repays_nothing i release genesis o booked index x placed ref)
  · obtain ⟨entry, _, reads⟩ := List.any_eq_true.mp refund
    simp only [paymentNamingBefore, Bool.and_eq_true, beq_iff_eq] at reads
    exact absurd reads.2.1.2 staked

/-- The old reading of a refund is part of the new one. -/
private theorem isRefund_of_before {i : Interpretation} {release : PublishedRelease} {o : Observation}
    {x : ObservedOutput} (alone : i.addressOf x.credential = ⟨x.credential, none⟩)
    (refund : isRefundBefore i release o x = true) : isRefund i release o x = true := by
  obtain ⟨entry, owes, reads⟩ := List.any_eq_true.mp refund
  simp only [paymentNamingBefore, Bool.and_eq_true, beq_iff_eq] at reads
  refine List.any_eq_true.mpr ⟨entry, owes, ?_⟩
  simp only [paymentNaming, Bool.and_eq_true, beq_iff_eq]
  exact ⟨by rw [reads.1, alone]; simp only [ObservedOutput.address, reads.2.1.2], reads.2.1.1, reads.2.2⟩

private theorem count_foldl_erase (qs : List (Nat × Nat)) :
    ∀ (l : List (Option (Nat × Nat))) (a : Option (Nat × Nat)),
      (qs.foldl (fun rest q => rest.erase (some q)) l).count a = l.count a - (qs.map some).count a := by
  induction qs with
  | nil => intro l a; simp
  | cons q t ih =>
    intro l a
    rw [List.foldl_cons, ih, List.count_erase, List.map_cons, List.count_cons]
    omega

private theorem foldl_erase_nil_iff (qs : List (Nat × Nat)) (l : List (Option (Nat × Nat))) :
    qs.foldl (fun rest q => rest.erase (some q)) l = [] ↔
      ∀ a, l.count a ≤ (qs.map some).count a := by
  constructor
  · intro empty a
    have := count_foldl_erase qs l a
    rw [empty, List.count_nil] at this
    omega
  · intro bound
    apply List.eq_nil_iff_forall_not_mem.mpr
    intro a mem
    have positive := List.count_pos_iff.mpr mem
    rw [count_foldl_erase] at positive
    have := bound a
    omega

/-- What is accounted for reads as one of the payments. -/
private theorem read_of_accounted {read : ObservedOutput → Option (Nat × Nat)}
    {payments : List (Nat × Nat)} {kept : List ObservedOutput}
    (clear : payments.foldl (fun rest q => rest.erase (some q)) (kept.map read) = [])
    {x : ObservedOutput} (member : x ∈ kept) : ∃ q ∈ payments, read x = some q := by
  have bound := (foldl_erase_nil_iff _ _).mp clear (read x)
  have positive := List.count_pos_iff.mpr (List.mem_map_of_mem (f := read) member)
  obtain ⟨q, inside, eq⟩ := List.mem_map.mp (List.count_pos_iff.mp (Nat.lt_of_lt_of_le positive bound))
  exact ⟨q, inside, eq.symm⟩

/-- At an address with no stake part the two readings of a checkpoint's payment agree. -/
private theorem paymentOf_unstaked {i : Interpretation} (ref : OutRef) {x : ObservedOutput}
    (alone : i.addressOf x.credential = ⟨x.credential, none⟩) (plain : x.stakingCredential = none) :
    paymentOf i ref x = paymentOfBefore i ref x := by
  have here : x.address = i.addressOf x.credential := by
    rw [alone]; simp only [ObservedOutput.address, plain]
  unfold paymentOf paymentOfBefore paymentNaming paymentNamingBefore Interpretation.refundTo
  rw [here]
  simp [plain]

/-! ## A return -/

/-- **A return's payment is at exactly the address it is owed to.** -/
theorem refund_is_at_the_whole_address (i : Interpretation) (release : PublishedRelease)
    (o : Observation) (x : ObservedOutput) :
    isRefund i release o x = true ↔
      ∃ entry ∈ requiredReturns i release o,
        x.credential = (i.addressOf entry.2.1).paymentCredential ∧
        x.stakingCredential = (i.addressOf entry.2.1).stakingCredential ∧
        x.assets = [] ∧ i.repays x = some entry.1 := by
  unfold isRefund
  rw [List.any_eq_true]
  constructor
  · rintro ⟨entry, owes, reads⟩
    simp only [paymentNaming, Bool.and_eq_true, beq_iff_eq] at reads
    exact ⟨entry, owes, congrArg Address.paymentCredential reads.1.symm,
      congrArg Address.stakingCredential reads.1.symm, reads.2.1, reads.2.2⟩
  · rintro ⟨entry, owes, payment, stake, bare, names⟩
    refine ⟨entry, owes, ?_⟩
    simp only [paymentNaming, Bool.and_eq_true, beq_iff_eq]
    exact ⟨by simp only [ObservedOutput.address, payment, stake], bare, names⟩

/-- **Every address but the payer's own gets exactly what it is owed.** Given a transaction the signer
accepts and a refund owed to an address that is neither the payer's whole address nor the payer's
payment credential with no stake part: the payer's payment credential with a stranger's stake part is
such an address. Then the tagged outputs at that whole address hold exactly what the returns of the
request owe. -/
theorem refund_is_exactly_what_is_owed (i : Interpretation) (env : Application.Env)
    (rp : CardanoKeri.Registry.Params) (cp : CardanoKeri.Checkpoint.Params)
    (release : PublishedRelease) (genesis : GenesisAmounts) (d : Scripts) (script : Nat → Bool)
    (payer : Address) (o : Observation)
    (accepts : ApplicationSignerAccepts i env rp cp release genesis d script payer o)
    (entry : OutRef × Nat × Nat) (owes : entry ∈ requiredReturns i release o)
    (notPayer : i.addressOf entry.2.1 ≠ payer)
    (notPayersKey : i.addressOf entry.2.1 ≠ ⟨payer.paymentCredential, none⟩) :
    ((o.outputs.filter fun x => x.address == i.addressOf entry.2.1 && x.assets == [] &&
        i.repays x == some entry.1).map (·.lovelace)).sum =
      (((requiredReturns i release o).filter fun other => other.1 == entry.1).map (·.2.2)).sum := by
  have stranger : owedToPayer i payer entry.2.1 = false := by
    simp [owedToPayer, notPayer, notPayersKey]
  have exact_ := accepts.1.2.1.2.1 entry owes stranger
  unfold paidNaming paymentNaming owedNaming at exact_
  simpa only [Bool.and_assoc] using exact_

/-- **What the signer accepts now and did not accept before pays a refund at a whole address with a
stake part.** The payment names the request, is at the address the request names, and is exactly what
is owed when that address is not the payer's. -/
theorem return_accepted_only_now_pays_a_whole_address (i : Interpretation) (env : Application.Env)
    (rp : CardanoKeri.Registry.Params) (cp : CardanoKeri.Checkpoint.Params)
    (release : PublishedRelease) (genesis : GenesisAmounts) (d : Scripts) (script : Nat → Bool)
    (payer : Address) (o : Observation) (written : WrittenWithCredentials i payer o)
    (now : ApplicationPaymentsAccepted i env rp cp release genesis d script payer o)
    (notBefore : ¬ ApplicationSignerAcceptsBefore i env rp cp release genesis d script payer o) :
    ∃ entry ∈ requiredReturns i release o,
      (i.addressOf entry.2.1).stakingCredential ≠ none ∧
      (∃ x ∈ o.outputs, x.address = i.addressOf entry.2.1 ∧ i.repays x = some entry.1) ∧
      (owedToPayer i payer entry.2.1 = false →
        paidNaming i o.outputs entry.2.1 entry.1 =
          owedNaming (requiredReturns i release o) entry.1) := by
  apply Classical.byContradiction
  intro none_
  have untouched : ∀ entry ∈ requiredReturns i release o,
      (i.addressOf entry.2.1).stakingCredential ≠ none →
      ∀ x ∈ o.outputs, x.address = i.addressOf entry.2.1 → i.repays x ≠ some entry.1 :=
    fun entry owes staked x member here names => none_ ⟨entry, owes, staked, ⟨x, member, here, names⟩,
      now.2.1.2.1 entry owes⟩
  apply notBefore
  obtain ⟨ok, ⟨outputs, exact_, donation⟩, scripts⟩ := now
  unfold accepted at ok
  simp only [Bool.and_eq_true] at ok
  obtain ⟨⟨⟨⟨⟨unspent, covered⟩, acts⟩, routed⟩, closed⟩, once⟩ := ok
  unfold moneyRouted at routed
  simp only [Bool.and_eq_true, List.all_eq_true, decide_eq_true_eq] at routed
  have unpaid : ∀ entry ∈ requiredReturns i release o,
      (i.addressOf entry.2.1).stakingCredential ≠ none →
      paidToNaming i o.outputs entry.2.1 entry.1 = 0 := by
    intro entry owes staked
    apply sum_filter_none
    intro x member
    rw [Bool.eq_false_iff]
    intro counts
    simp only [Bool.and_eq_true, beq_iff_eq] at counts
    exact untouched entry owes staked x member counts.1 counts.2
  refine ⟨?_, ⟨?_, ?_, donation⟩, scripts⟩
  · unfold acceptedBefore moneyRoutedBefore
    simp only [Bool.and_eq_true, List.all_eq_true, decide_eq_true_eq]
    refine ⟨⟨⟨⟨⟨unspent, covered⟩, List.all_eq_true.mp acts⟩, ?_, routed.2⟩, closed⟩, once⟩
    intro entry owes
    refine Nat.le_trans (routed.1 entry owes) ?_
    by_cases plain : (i.addressOf entry.2.1).stakingCredential = none
    · apply sum_filter_mono
      intro x _ counts
      simp only [addressOf_unstaked i plain, Bool.and_eq_true, beq_iff_eq] at counts ⊢
      exact ⟨congrArg Address.paymentCredential counts.1, counts.2⟩
    · rw [unpaid entry owes plain]
      exact Nat.zero_le _
  · intro index x here
    rcases outputs index x here with own | placed | refund
    · exact Or.inl own
    · exact Or.inr (Or.inl placed)
    · refine Or.inr (Or.inr ?_)
      obtain ⟨entry, owes, reads⟩ := List.any_eq_true.mp refund
      simp only [paymentNaming, Bool.and_eq_true, beq_iff_eq] at reads
      have plain : (i.addressOf entry.2.1).stakingCredential = none := by
        apply Classical.byContradiction
        intro staked
        exact untouched entry owes staked x (List.mem_of_getElem? here) reads.1.symm reads.2.2
      have at_ := reads.1
      rw [addressOf_unstaked i plain] at at_
      refine List.any_eq_true.mpr ⟨entry, owes, ?_⟩
      simp only [paymentNamingBefore, Bool.and_eq_true, beq_iff_eq]
      exact ⟨congrArg Address.paymentCredential at_, ⟨reads.2.1,
        (congrArg Address.stakingCredential at_).symm⟩, reads.2.2⟩
  · intro entry owes other
    by_cases plain : (i.addressOf entry.2.1).stakingCredential = none
    · have address := addressOf_unstaked i plain
      have stranger : owedToPayer i payer entry.2.1 = false := by
        rw [Bool.eq_false_iff]
        intro own
        simp only [owedToPayer, address, Bool.or_eq_true, beq_iff_eq] at own
        rcases own with own | own <;> exact other (congrArg Address.paymentCredential own)
      rw [← exact_ entry owes stranger]
      unfold paidNamingBefore paidNaming
      congr 2
      apply List.filter_congr
      intro x _
      rw [Bool.eq_iff_iff]
      simp only [address, paymentNaming, paymentNamingBefore, Bool.and_eq_true, beq_iff_eq,
        ObservedOutput.address, Address.mk.injEq]
      constructor
      · rintro ⟨a, ⟨b, c⟩, d⟩; exact ⟨⟨a, c⟩, b, d⟩
      · rintro ⟨⟨a, c⟩, b, d⟩; exact ⟨a, ⟨b, c⟩, d⟩
    · have nothing := routed.1 entry owes
      rw [unpaid entry owes plain] at nothing
      have before : paidNamingBefore i o.outputs entry.2.1 entry.1 = 0 := by
        apply sum_filter_none
        intro x member
        rw [Bool.eq_false_iff]
        intro counts
        simp only [Bool.and_eq_true, beq_iff_eq] at counts
        apply plain
        rw [← counts.1, written.2 x member]
      rw [before]
      unfold owedNaming
      omega

/-- **One acceptance disappears, and no other.** Given a transaction whose folded requests were booked.
What the signer accepted before and does not accept now owes a refund to the payer's payment credential
alone, the payer's address has a stake part, an output that names the request is at that address of the
payer, and the outputs at the payment credential alone hold less than what is owed. -/
theorem return_no_longer_accepted_is_paid_at_the_payers_stake_part (i : Interpretation)
    (env : Application.Env) (rp : CardanoKeri.Registry.Params) (cp : CardanoKeri.Checkpoint.Params)
    (release : PublishedRelease) (genesis : GenesisAmounts) (d : Scripts) (script : Nat → Bool)
    (payer : Address) (o : Observation) (written : WrittenWithCredentials i payer o)
    (booked : FoldedRequestsBooked i o)
    (before : ApplicationSignerAcceptsBefore i env rp cp release genesis d script payer o)
    (notNow : ¬ ApplicationPaymentsAccepted i env rp cp release genesis d script payer o) :
    ∃ entry ∈ requiredReturns i release o,
      i.addressOf entry.2.1 = ⟨payer.paymentCredential, none⟩ ∧ payer.stakingCredential ≠ none ∧
      (∃ x ∈ o.outputs, x.address = payer ∧ i.repays x = some entry.1) ∧
      paidToNaming i o.outputs entry.2.1 entry.1 <
        owedNaming (requiredReturns i release o) entry.1 := by
  have own := fun {x : ObservedOutput} (member : x ∈ o.outputs) {ref : OutRef}
    (names : i.repays x = some ref) (staked : x.stakingCredential ≠ none) =>
      staked_repayment_was_the_payers booked before.2.1 member names staked
  obtain ⟨ok, ⟨outputs, exact_, donation⟩, scripts⟩ := before
  unfold acceptedBefore at ok
  simp only [Bool.and_eq_true] at ok
  obtain ⟨⟨⟨⟨⟨unspent, covered⟩, acts⟩, routed⟩, closed⟩, once⟩ := ok
  unfold moneyRoutedBefore at routed
  simp only [Bool.and_eq_true, List.all_eq_true, decide_eq_true_eq] at routed
  have payments : NothingButPayments i release genesis payer o := by
    refine ⟨?_, ?_, donation⟩
    · intro index x here
      rcases outputs index x here with own | placed | refund
      · exact Or.inl own
      · exact Or.inr (Or.inl placed)
      · exact Or.inr (Or.inr (isRefund_of_before (written.2 x (List.mem_of_getElem? here)) refund))
    · intro entry owes stranger
      have other : entry.2.1 ≠ payer.paymentCredential := by
        intro same
        simp [owedToPayer, same, written.1] at stranger
      rw [← exact_ entry owes other]
      unfold paidNaming paidNamingBefore
      congr 2
      apply List.filter_congr
      intro x member
      rw [Bool.eq_iff_iff]
      simp only [paymentNaming, paymentNamingBefore, Bool.and_eq_true, beq_iff_eq]
      constructor
      · rintro ⟨here, bare, names⟩
        have plain : x.stakingCredential = none := by
          apply Classical.byContradiction
          intro staked
          rw [own member names staked] at here
          simp [owedToPayer, ← here] at stranger
        have address := addressOf_unstaked i (raw := entry.2.1) (by rw [← here]; exact plain)
        rw [address] at here
        exact ⟨congrArg Address.paymentCredential here, ⟨bare, plain⟩, names⟩
      · rintro ⟨same, ⟨bare, plain⟩, names⟩
        refine ⟨?_, bare, names⟩
        rw [← same, written.2 x member]
        simp only [ObservedOutput.address, plain]
  have short : ∃ entry ∈ requiredReturns i release o,
      paidToNaming i o.outputs entry.2.1 entry.1 <
        owedNaming (requiredReturns i release o) entry.1 := by
    apply Classical.byContradiction
    intro none_
    apply notNow
    refine ⟨?_, payments, scripts⟩
    unfold accepted moneyRouted
    simp only [Bool.and_eq_true, List.all_eq_true, decide_eq_true_eq]
    refine ⟨⟨⟨⟨⟨unspent, covered⟩, List.all_eq_true.mp acts⟩, ?_, routed.2⟩, closed⟩, once⟩
    intro entry owes
    exact Nat.not_lt.mp fun less => none_ ⟨entry, owes, less⟩
  obtain ⟨entry, owes, less⟩ := short
  have enough := routed.1 entry owes
  have moved : ∃ x ∈ o.outputs, x.credential = entry.2.1 ∧ i.repays x = some entry.1 ∧
      x.address ≠ i.addressOf entry.2.1 := by
    apply Classical.byContradiction
    intro none_
    have all : paidToNamingBefore i o.outputs entry.2.1 entry.1 ≤
        paidToNaming i o.outputs entry.2.1 entry.1 := by
      apply sum_filter_mono
      intro x member counts
      simp only [Bool.and_eq_true, beq_iff_eq] at counts ⊢
      exact ⟨Classical.byContradiction fun ne => none_ ⟨x, member, counts.1, counts.2, ne⟩, counts.2⟩
    unfold owedNaming at less
    omega
  obtain ⟨x, member, same, names, elsewhere⟩ := moved
  have alone := written.2 x member
  rw [same] at alone
  have staked : x.stakingCredential ≠ none := by
    intro plain
    apply elsewhere
    rw [alone]
    simp only [ObservedOutput.address, plain, same]
  have here := own member names staked
  refine ⟨entry, owes, ?_, ?_, ⟨x, member, here, names⟩, less⟩
  · rw [alone, ← here, ← same]
    rfl
  · rw [← here]; exact staked

/-- **For a payer with no stake part, returns owed to addresses with no stake part are judged as
before**, by the signer's whole acceptance, when the folded requests were booked. -/
theorem plain_returns_are_judged_as_before (i : Interpretation) (env : Application.Env)
    (rp : CardanoKeri.Registry.Params) (cp : CardanoKeri.Checkpoint.Params)
    (release : PublishedRelease) (genesis : GenesisAmounts) (d : Scripts) (script : Nat → Bool)
    (payer : Address) (o : Observation) (written : WrittenWithCredentials i payer o)
    (booked : FoldedRequestsBooked i o) (plainPayer : payer.stakingCredential = none)
    (plain : ∀ entry ∈ requiredReturns i release o,
      (i.addressOf entry.2.1).stakingCredential = none) :
    ApplicationPaymentsAccepted i env rp cp release genesis d script payer o ↔
      ApplicationSignerAcceptsBefore i env rp cp release genesis d script payer o := by
  constructor
  · intro now
    apply Classical.byContradiction
    intro notBefore
    obtain ⟨entry, owes, staked, _⟩ := return_accepted_only_now_pays_a_whole_address i env rp cp release
      genesis d script payer o written now notBefore
    exact staked (plain entry owes)
  · intro before
    apply Classical.byContradiction
    intro notNow
    obtain ⟨_, _, _, staked, _⟩ := return_no_longer_accepted_is_paid_at_the_payers_stake_part i env rp cp
      release genesis d script payer o written booked before notNow
    exact staked plainPayer

/-- **A refund at the same payment credential with another stake part, or with none, is refused.**
Given an output that is not the payer's and that no action places, naming a returned request. When its
payment credential is the one a return of that request owes, and its stake part is the owed one of no
return of that request. Then the transaction is not nothing but the step's payments. -/
theorem refund_with_another_stake_part_refused (i : Interpretation) (release : PublishedRelease)
    (genesis : GenesisAmounts) (payer : Address) (o : Observation) (index : Nat) (x : ObservedOutput)
    (at_ : o.outputs[index]? = some x) (notPayer : returnsTo payer x = false)
    (notPlaced : o.actions.any (places i release genesis o index x) = false)
    (entry : OutRef × Nat × Nat) (_owes : entry ∈ requiredReturns i release o)
    (_names : i.repays x = some entry.1)
    (_sameKey : x.credential = (i.addressOf entry.2.1).paymentCredential)
    (otherStake : ∀ other ∈ requiredReturns i release o, i.repays x = some other.1 →
      x.stakingCredential ≠ (i.addressOf other.2.1).stakingCredential) :
    ¬ NothingButPayments i release genesis payer o := by
  intro only
  rcases only.1 index x at_ with own | placed | refund
  · simp [own] at notPayer
  · simp [placed] at notPlaced
  · obtain ⟨other, owes, _, stake, _, names⟩ := (refund_is_at_the_whole_address i release o x).mp refund
    exact otherStake other owes names stake

/-! ## A checkpoint step -/

/-- **What the signer reads as a checkpoint's payment, in both directions.** An output reads as the
payment of `amount` to the recorded address `owed` exactly when it is at the one whole address with
those ledger bytes, holds that amount and no token, and names the checkpoint. -/
theorem checkpoint_payment_is_at_the_whole_address (i : Interpretation) (ref : OutRef)
    (x : ObservedOutput) (owed amount : Nat) :
    paymentOf i ref x = some (owed, amount) ↔
      (∃ payee, i.ledgerBytes payee = some owed ∧ x.credential = payee.paymentCredential ∧
        x.stakingCredential = payee.stakingCredential) ∧
      x.lovelace = amount ∧ x.assets = [] ∧ i.repays x = some ref := by
  unfold paymentOf
  constructor
  · intro reads
    split at reads
    · rename_i names
      simp only [paymentNaming, Bool.and_eq_true, beq_iff_eq] at names
      obtain ⟨bytes, here, eq⟩ := Option.map_eq_some_iff.mp reads
      simp only [Prod.mk.injEq] at eq
      obtain ⟨rfl, amount_⟩ := eq
      exact ⟨⟨x.address, here, rfl, rfl⟩, amount_, names.1, names.2⟩
    · contradiction
  · rintro ⟨⟨payee, bytes, payment, stake⟩, amount_, bare, names⟩
    have here : x.address = payee := by simp only [ObservedOutput.address, payment, stake]
    simp [paymentNaming, bare, names, amount_, ← here ▸ bytes]

/-- **Each payment a flow owes accounts for one output, and every other output is refused.** The
outputs beyond the payer and the successor are accounted for exactly when each reading occurs among
them at most as often as the payments owe it: a payment made twice, with another amount, to another
address or owed by nothing is left over. -/
theorem accounted_iff_each_payment_is_owed (i : Interpretation) (ref : OutRef) (payer : Address)
    (isSuccessor : ObservedOutput → Bool) (payments : List (Nat × Nat)) (o : Observation) :
    unaccountedBy i ref payer isSuccessor payments o = [] ↔
      ∀ read : Option (Nat × Nat),
        ((o.outputs.filter fun x => !returnsTo payer x && !isSuccessor x).map
          (paymentOf i ref)).count read ≤ (payments.map some).count read := by
  exact foldl_erase_nil_iff _ _

/-- **No checkpoint step the signer's payment statement passed is refused by it now.** -/
theorem checkpoint_accounts_are_kept (i : Interpretation) (ref : OutRef) (payer : Address)
    (isSuccessor : ObservedOutput → Bool) (payments : List (Nat × Nat)) (o : Observation)
    (written : WrittenWithCredentials i payer o)
    (before : unaccountedByBefore i ref payer isSuccessor payments o = []) :
    unaccountedBy i ref payer isSuccessor payments o = [] := by
  unfold unaccountedBy
  unfold unaccountedByBefore at before
  rw [List.map_congr_left (g := paymentOfBefore i ref)]
  · exact before
  · intro x member
    obtain ⟨q, _, reads⟩ := read_of_accounted before member
    apply paymentOf_unstaked ref (written.2 x (List.mem_filter.mp member).1)
    unfold paymentOfBefore at reads
    split at reads
    · rename_i names
      simp only [paymentNamingBefore, Bool.and_eq_true, beq_iff_eq] at names
      exact names.1.2
    · contradiction

/-- **A checkpoint step passes now and did not before only for a payment at a whole address with a
stake part**, which the step owes: the address and the amount are those of one of its payments. -/
theorem checkpoint_accounted_only_now_pays_a_whole_address (i : Interpretation) (ref : OutRef)
    (payer : Address) (isSuccessor : ObservedOutput → Bool) (payments : List (Nat × Nat))
    (o : Observation) (written : WrittenWithCredentials i payer o)
    (now : unaccountedBy i ref payer isSuccessor payments o = [])
    (notBefore : unaccountedByBefore i ref payer isSuccessor payments o ≠ []) :
    ∃ x ∈ o.outputs, returnsTo payer x = false ∧ isSuccessor x = false ∧
      x.stakingCredential ≠ none ∧ x.assets = [] ∧ i.repays x = some ref ∧
      ∃ owed ∈ payments, i.ledgerBytes x.address = some owed.1 ∧ x.lovelace = owed.2 := by
  have staked : ∃ x ∈ o.outputs.filter (fun x => !returnsTo payer x && !isSuccessor x),
      x.stakingCredential ≠ none := by
    apply Classical.byContradiction
    intro none_
    apply notBefore
    unfold unaccountedByBefore
    unfold unaccountedBy at now
    rw [← List.map_congr_left (f := paymentOf i ref)]
    · exact now
    · intro x member
      exact paymentOf_unstaked ref (written.2 x (List.mem_filter.mp member).1)
        (Classical.byContradiction fun s => none_ ⟨x, member, s⟩)
  obtain ⟨x, member, staked⟩ := staked
  obtain ⟨q, owed, reads⟩ := read_of_accounted now member
  obtain ⟨inside, kept⟩ := List.mem_filter.mp member
  simp only [Bool.and_eq_true, Bool.not_eq_true'] at kept
  obtain ⟨⟨payee, bytes, payment, stake⟩, amount, bare, names⟩ :=
    (checkpoint_payment_is_at_the_whole_address i ref x q.1 q.2).mp reads
  have here : x.address = payee := by simp only [ObservedOutput.address, payment, stake]
  exact ⟨x, inside, kept.1, kept.2, staked, bare, names, q, owed, by rw [here]; exact bytes, amount⟩

end CardanoKeri.Signer
