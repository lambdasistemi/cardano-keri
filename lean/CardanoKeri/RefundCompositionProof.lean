import CardanoKeri.RefundComposition

/-! # The proof of the composed refund guarantee

What the transaction owes an address is the sum of what its returns owe it and
what each checkpoint spend's flow owes it, ordinary or of the suspended machine. Each of those
owes is bounded by what the outputs naming one input pay the address: a return by the outputs
naming its request (`moneyRouted`, summed over the returns of one request), a spend by the
outputs naming its checkpoint (`FlowPaid`, `SFlowPaid`). Outputs that name different inputs
are different outputs, so the bounds add up to at most what all the outputs pay
the address, provided the inputs are different: the spent checkpoints are
(hypothesis), and a request is never a checkpoint (`requestNotCheckpoint`) nor a recorded
checkpoint of the suspended machine (`requestNotRecorded`). -/
namespace CardanoKeri.Application.Custody

open SingularApplicationHeld
open Singular (OutRef)
open Checkpoint

/-! ## Sums -/

theorem sum_zero_of {α : Type} (l : List α) (f : α → Nat) (zeros : ∀ x ∈ l, f x = 0) :
    (l.map f).sum = 0 := by
  induction l with
  | nil => rfl
  | cons x t ih =>
    simp [ih fun y hy => zeros y (List.mem_cons_of_mem _ hy), zeros x List.mem_cons_self]

theorem sum_split {α : Type} (l : List α) (p : α → Bool) (f : α → Nat) :
    (l.map f).sum = ((l.filter p).map f).sum + ((l.filter fun x => !p x).map f).sum := by
  induction l with
  | nil => simp
  | cons x t ih =>
    by_cases h : p x = true
    · simp [List.filter_cons, h, ih] <;> omega
    · simp [List.filter_cons, h, ih] <;> omega

theorem sum_filter_mono {α : Type} (l : List α) (p q : α → Bool) (f : α → Nat)
    (h : ∀ x, q x = true → p x = true) :
    ((l.filter q).map f).sum ≤ ((l.filter p).map f).sum := by
  induction l with
  | nil => simp
  | cons x t ih =>
    by_cases hq : q x = true
    · have hp := h x hq
      simp [List.filter_cons, hq, hp] <;> omega
    · by_cases hp : p x = true
      · simp [List.filter_cons, hq, hp] <;> omega
      · simp [List.filter_cons, hq, hp] <;> omega

theorem sum_map_le {α : Type} (l : List α) (f g : α → Nat) (h : ∀ x ∈ l, f x ≤ g x) :
    (l.map f).sum ≤ (l.map g).sum := by
  induction l with
  | nil => simp
  | cons x t ih =>
    simp only [List.map_cons, List.sum_cons]
    have head := h x List.mem_cons_self
    have rest := ih fun y hy => h y (List.mem_cons_of_mem _ hy)
    omega

theorem sum_map_add {α : Type} (l : List α) (f g : α → Nat) :
    (l.map fun x => f x + g x).sum = (l.map f).sum + (l.map g).sum := by
  induction l with
  | nil => simp
  | cons x t ih => simp only [List.map_cons, List.sum_cons, ih]; omega

/-- At most one of a list of different references is the one named. -/
theorem sum_single (rs : List OutRef) (nd : rs.Nodup) (b : Option OutRef) (v : Nat) :
    (rs.map fun r => if b = some r then v else 0).sum ≤ v := by
  induction rs with
  | nil => simp
  | cons r t ih =>
    obtain ⟨notin, ndt⟩ := List.nodup_cons.mp nd
    simp only [List.map_cons, List.sum_cons]
    by_cases hb : b = some r
    · have zero : (t.map fun r' => if b = some r' then v else 0).sum = 0 := by
        apply sum_zero_of
        intro r' member
        have : b ≠ some r' := by
          intro same
          rw [hb] at same
          cases same
          exact notin member
        simp [this]
      rw [if_pos hb, zero]
      omega
    · have := ih ndt
      rw [if_neg hb]
      omega

/-! ## What outputs pay -/

theorem naming_cons (i : Interpretation) (x : ObservedOutput) (t : List ObservedOutput)
    (address : Checkpoint.Addr) (ref : OutRef) :
    paidToAddressNaming i (x :: t) address ref =
      (if i.ledgerBytes x.address == some address && i.repays x == some ref then x.lovelace else 0) +
        paidToAddressNaming i t address ref := by
  unfold paidToAddressNaming
  simp only [List.filter_cons]
  split <;> simp_all

theorem paid_cons (i : Interpretation) (x : ObservedOutput) (t : List ObservedOutput)
    (address : Checkpoint.Addr) :
    paidToAddress i (x :: t) address =
      (if i.ledgerBytes x.address == some address then x.lovelace else 0) +
        paidToAddress i t address := by
  unfold paidToAddress
  simp only [List.filter_cons]
  split <;> simp_all

/-- Outputs naming different references are different outputs: what they pay an address adds up to
at most what all the outputs pay it. -/
theorem sum_naming_le (i : Interpretation) (address : Checkpoint.Addr) (rs : List OutRef)
    (nd : rs.Nodup) (outs : List ObservedOutput) :
    (rs.map (paidToAddressNaming i outs address)).sum ≤ paidToAddress i outs address := by
  induction outs with
  | nil =>
    have : (rs.map (paidToAddressNaming i [] address)).sum = 0 :=
      sum_zero_of _ _ fun _ _ => by simp [paidToAddressNaming]
    simp [this]
  | cons x t ih =>
    have split : (rs.map (paidToAddressNaming i (x :: t) address)).sum =
        (rs.map fun r => if i.ledgerBytes x.address == some address && i.repays x == some r
          then x.lovelace else 0).sum + (rs.map (paidToAddressNaming i t address)).sum := by
      rw [List.map_congr_left (fun r _ => naming_cons i x t address r), sum_map_add]
    have single : (rs.map fun r => if i.ledgerBytes x.address == some address &&
          i.repays x == some r then x.lovelace else 0).sum ≤
        (if i.ledgerBytes x.address == some address then x.lovelace else 0) := by
      by_cases credential : (i.ledgerBytes x.address == some address) = true
      · have := sum_single rs nd (i.repays x) x.lovelace
        simp only [credential, Bool.true_and, if_true]
        simpa using this
      · have zero : (rs.map fun r => if i.ledgerBytes x.address == some address &&
            i.repays x == some r then x.lovelace else 0).sum = 0 :=
          sum_zero_of _ _ fun r _ => by
            simp only [credential, Bool.false_and, Bool.false_eq_true, if_false]
        rw [zero]
        exact Nat.zero_le _
    rw [split, paid_cons]
    omega

/-- The outputs paying an address in outputs naming a reference, counted by credential, are among
the outputs that the interpretation reads as paying that address. -/
theorem paidToNaming_le_named (i : Interpretation) (outs : List ObservedOutput) (credential : Nat)
    (address : Checkpoint.Addr) (read : i.refundTo credential = some address) (ref : OutRef) :
    paidToNaming i outs credential ref ≤ paidToAddressNaming i outs address ref := by
  unfold paidToNaming paidToAddressNaming
  apply sum_filter_mono
  intro x h
  simp only [Bool.and_eq_true, beq_iff_eq] at h ⊢
  exact ⟨by rw [h.1]; exact read, h.2⟩

/-! ## What the returns owe -/

theorem spentRequest_inv {i : Interpretation} {release : PublishedRelease} {o : Observation}
    {ref : OutRef} {input : ObservedOutput} {data : RegistrationData} {p : ApplicationParameters}
    (h : spentRequest i release o ref = some (input, data, p)) :
    namedInput o ref = some input ∧ decoded i.decode input = some (.registration data) := by
  unfold spentRequest at h
  cases hn : namedInput o ref with
  | none => simp [hn] at h
  | some named =>
    cases hd : decoded i.decode named with
    | none => simp [hn, hd] at h
    | some d =>
      cases d with
      | live => simp [hn, hd] at h
      | registration d' =>
        cases hc : configurationOf i release d'.registry o with
        | none => simp [hn, hd, hc] at h
        | some c =>
          simp [hn, hd, hc] at h
          obtain ⟨rfl, rfl, _⟩ := h
          exact ⟨rfl, hd⟩

theorem mem_requiredReturns {i : Interpretation} {release : PublishedRelease} {o : Observation}
    {e : OutRef × Nat × Nat} (member : e ∈ requiredReturns i release o) :
    ∃ input data p, spentRequest i release o e.1 = some (input, data, p) := by
  unfold requiredReturns at member
  obtain ⟨a, _, found⟩ := List.mem_filterMap.mp member
  cases a with
  | returnRegistration ref =>
    simp only at found
    cases hs : spentRequest i release o ref with
    | none => simp [hs] at found
    | some triple =>
      obtain ⟨input, data, p⟩ := triple
      simp [hs] at found
      subst found
      exact ⟨input, data, p, hs⟩
  | _ => simp at found

theorem returnsOwed_eq (i : Interpretation) (release : PublishedRelease) (o : Observation)
    (address : Checkpoint.Addr) :
    returnsOwed i release o address =
      (((requiredReturns i release o).filter fun e => i.refundTo e.2.1 == some address).map
        (·.2.2)).sum := by
  unfold returnsOwed requiredRefunds
  rw [List.filter_map, List.map_map]
  rfl

/-- What `moneyRouted` says of each return, read from an accepted observation. -/
theorem return_paid_by_naming {i : Interpretation} {env : Env} {rp : Registry.Params}
    {cp : Checkpoint.Params} {release : PublishedRelease} {o : Observation}
    (ok : accepted i env rp cp release o = true) :
    ∀ e ∈ requiredReturns i release o,
      ((((requiredReturns i release o).filter fun other => other.1 == e.1).map (·.2.2)).sum ≤
        paidToNaming i o.outputs e.2.1 e.1) := by
  simp only [accepted, Bool.and_eq_true] at ok
  obtain ⟨⟨⟨⟨_, _⟩, money⟩, _⟩, _⟩ := ok
  simp only [moneyRouted, Bool.and_eq_true, List.all_eq_true, decide_eq_true_eq] at money
  exact money.1

/-! ## Grouping the returns by request -/

/-- A list whose members are bounded group by group is bounded by one bound for each different key.
(The returns of one request are summed by `moneyRouted`; two returns of it share one bound.) -/
theorem group_bound {α : Type} (key : α → OutRef) (amt : α → Nat) (B : OutRef → Nat) :
    ∀ (n : Nat) (E : List α), E.length ≤ n →
      (∀ e ∈ E, ((E.filter fun e' => key e' == key e).map amt).sum ≤ B (key e)) →
      ∃ R : List OutRef, R.Nodup ∧ (∀ r ∈ R, ∃ e ∈ E, key e = r) ∧
        (E.map amt).sum ≤ (R.map B).sum := by
  intro n
  induction n with
  | zero =>
    intro E hl _
    have : E = [] := List.eq_nil_of_length_eq_zero (by omega)
    subst this
    exact ⟨[], by simp, by simp, by simp⟩
  | succ n ih =>
    intro E hl bound
    cases E with
    | nil => exact ⟨[], by simp, by simp, by simp⟩
    | cons h t =>
      let others := (h :: t).filter fun e => !(key e == key h)
      have shorter : others.length ≤ n := by
        have : others = t.filter fun e => !(key e == key h) := by
          simp [others, List.filter_cons]
        rw [this]
        have := List.length_filter_le (fun e => !(key e == key h)) t
        simp only [List.length_cons] at hl
        omega
      have differs : ∀ e ∈ others, (key e == key h) = false := by
        intro e member
        have := (List.mem_filter.mp member).2
        simpa using this
      have bound' : ∀ e ∈ others,
          ((others.filter fun e' => key e' == key e).map amt).sum ≤ B (key e) := by
        intro e member
        have same : others.filter (fun e' => key e' == key e) =
            (h :: t).filter (fun e' => key e' == key e) := by
          simp only [others, List.filter_filter]
          apply List.filter_congr
          intro e' _
          by_cases same : (key e' == key e) = true
          · have eq : key e' = key e := by simpa using same
            have ne : (key e == key h) = false := differs e member
            have : (key e' == key h) = false := by rw [eq]; exact ne
            simp [same, this]
          · simp [same]
        rw [same]
        exact bound e ((List.mem_filter.mp member).1)
      obtain ⟨R, nodup, source, total⟩ := ih others shorter bound'
      refine ⟨key h :: R, ?_, ?_, ?_⟩
      · refine List.nodup_cons.mpr ⟨?_, nodup⟩
        intro inside
        obtain ⟨e, member, eq⟩ := source _ inside
        have := differs e member
        rw [eq] at this
        simp at this
      · intro r inside
        rcases List.mem_cons.mp inside with rfl | inside
        · exact ⟨h, List.mem_cons_self, rfl⟩
        · obtain ⟨e, member, eq⟩ := source r inside
          exact ⟨e, (List.mem_filter.mp member).1, eq⟩
      · rw [sum_split (h :: t) (fun e => key e == key h) amt]
        have head := bound h List.mem_cons_self
        simp only [List.map_cons, List.sum_cons]
        have : ((h :: t).filter fun x => !(key x == key h)) = others := rfl
        rw [this]
        omega

/-! ## The composed guarantee -/

/-- A request the transaction returns is not a checkpoint it spends: they are different outputs, so
different references (`requestNotCheckpoint`). -/
theorem return_not_spend {i : Interpretation} {release : PublishedRelease} {w w' : CandidateWorld}
    {tx : Transaction w w'} (s : CarriedSpend i tx) (e : OutRef × Nat × Nat)
    (member : e ∈ requiredReturns i release tx.observation) : e.1 ≠ s.spent := by
  intro same
  obtain ⟨input, data, p, found⟩ := mem_requiredReturns member
  obtain ⟨named, decodes⟩ := spentRequest_inv found
  have named' := s.edge.input
  have spentEq : s.old.reference = e.1 := same.symm
  rw [spentEq, named] at named'
  have equal : input = s.old := Option.some.inj named'
  subst equal
  have request : ∃ raw, s.old.datum = OutputDatum.application raw ∧ i.decode raw ≠ none := by
    unfold decoded at decodes
    cases hd : s.old.datum <;> simp [hd] at decodes
    case application raw => exact ⟨raw, rfl, by simp [decodes]⟩
  obtain ⟨raw, datum, isRequest⟩ := request
  have checkpoint := carrier_datum s.past
  unfold checkpointDatum at checkpoint
  rw [datum] at checkpoint
  simp only at checkpoint
  rw [i.requestNotCheckpoint raw isRequest] at checkpoint
  cases checkpoint

/-- A request the transaction returns is not a checkpoint of the suspended machine it spends: the
spent output's datum records a state (`decodeRecorded`) and a request records none
(`requestNotRecorded`). -/
theorem return_not_suspended {i : Interpretation} {release : PublishedRelease}
    {w w' : CandidateWorld} {tx : Transaction w w'} (s : CarriedSuspension i tx)
    (e : OutRef × Nat × Nat) (member : e ∈ requiredReturns i release tx.observation) :
    e.1 ≠ s.spent := by
  intro same
  obtain ⟨input, data, p, found⟩ := mem_requiredReturns member
  obtain ⟨named, decodes⟩ := spentRequest_inv found
  have named' := s.input
  have spentEq : s.old.reference = e.1 := same.symm
  rw [spentEq, named] at named'
  have equal : input = s.old := Option.some.inj named'
  subst equal
  have request : ∃ raw, s.old.datum = OutputDatum.application raw ∧ i.decode raw ≠ none := by
    unfold decoded at decodes
    cases hd : s.old.datum <;> simp [hd] at decodes
    case application raw => exact ⟨raw, rfl, by simp [decodes]⟩
  obtain ⟨raw, datum, isRequest⟩ := request
  obtain ⟨raw', datum', recorded⟩ := s.datum
  rw [datum] at datum'
  cases datum'
  rw [i.requestNotRecorded raw isRequest] at recorded
  cases recorded

/-- A carried ordinary spend contributes the flow it pays, no stake: what it owes an address is what
the ordinary flow owes it. -/
theorem sflowOwed_step (flow : Checkpoint.Flow) (address : Checkpoint.Addr) :
    sflowOwed { base := flow } address = flowOwed flow address := by
  unfold sflowOwed Suspension.SFlow.receivedBy flowOwed flowPayments paymentTotal
  cases flow.refund <;> cases flow.hunter <;> cases flow.convictor <;>
    simp [Suspension.paymentTo, Suspension.paymentValue, Payment?.dreg, Payment?.b, Payment?.pool,
      List.filter_cons] <;>
    (repeat' split) <;> simp_all <;> omega

/-- **The composed refund guarantee.** Every address is owed by the transaction's steps (its
returns, the flows of its carried spends and the flows of its carried suspension spends) at most
what its outputs pay it. -/
theorem composed_refunds_paid {i : Interpretation} {aenv : Application.Env} {rp : Registry.Params}
    {cp : Checkpoint.Params} {release : PublishedRelease} {w w' : CandidateWorld}
    (tx : Transaction w w') (spends : List (CarriedSpend i tx))
    (suspensions : List (CarriedSuspension i tx))
    (distinct : (spends.map CarriedSpend.spent ++ suspensions.map CarriedSuspension.spent).Nodup)
    (ok : accepted i aenv rp cp release tx.observation = true) :
    ComposedRefundsPaid i release tx.observation
      (spends.map CarriedSpend.step ++ suspensions.map CarriedSuspension.flow) := by
  intro address
  unfold owedInTransaction
  -- The carried steps: each flow is paid by the outputs naming its checkpoint.
  have spendsLe : ((spends.map CarriedSpend.step).map (sflowOwed · address)).sum ≤
      ((spends.map CarriedSpend.spent).map
        (paidToAddressNaming i tx.observation.outputs address)).sum := by
    rw [List.map_map, List.map_map]
    apply sum_map_le
    intro s _
    exact Nat.le_trans (Nat.le_of_eq (sflowOwed_step s.flow address)) (s.edge.paid address)
  have suspensionsLe : ((suspensions.map CarriedSuspension.flow).map (sflowOwed · address)).sum ≤
      ((suspensions.map CarriedSuspension.spent).map
        (paidToAddressNaming i tx.observation.outputs address)).sum := by
    rw [List.map_map, List.map_map]
    apply sum_map_le
    intro s _
    exact s.paid address
  -- The returns of the address, grouped by request.
  let returns := requiredReturns i release tx.observation
  let owedHere := returns.filter fun e => i.refundTo e.2.1 == some address
  have bound : ∀ e ∈ owedHere, ((owedHere.filter fun e' => e'.1 == e.1).map (·.2.2)).sum ≤
      paidToAddressNaming i tx.observation.outputs address e.1 := by
    intro e member
    obtain ⟨inReturns, readBool⟩ := List.mem_filter.mp member
    have read : i.refundTo e.2.1 = some address := by simpa using readBool
    calc ((owedHere.filter fun e' => e'.1 == e.1).map (·.2.2)).sum
        ≤ ((returns.filter fun other => other.1 == e.1).map (·.2.2)).sum := by
          simp only [owedHere, List.filter_filter]
          apply sum_filter_mono
          intro x hx
          simp only [Bool.and_eq_true] at hx
          exact hx.1
      _ ≤ paidToNaming i tx.observation.outputs e.2.1 e.1 := return_paid_by_naming ok e inReturns
      _ ≤ _ := paidToNaming_le_named i tx.observation.outputs e.2.1 address read e.1
  obtain ⟨refs, nodup, source, total⟩ :=
    group_bound (fun e => e.1) (fun e => e.2.2)
      (paidToAddressNaming i tx.observation.outputs address) owedHere.length owedHere (Nat.le_refl _) bound
  have apart : ∀ r ∈ refs,
      ∀ r' ∈ spends.map CarriedSpend.spent ++ suspensions.map CarriedSuspension.spent, r ≠ r' := by
    intro r inRefs r' inSpent same
    obtain ⟨e, member, key⟩ := source r inRefs
    have returned := (List.mem_filter.mp member).1
    rcases List.mem_append.mp inSpent with ordinary | suspended
    · obtain ⟨s, _, rfl⟩ := List.mem_map.mp ordinary
      exact return_not_spend s e returned (key.trans same)
    · obtain ⟨s, _, rfl⟩ := List.mem_map.mp suspended
      exact return_not_suspended s e returned (key.trans same)
  have different : (refs ++ (spends.map CarriedSpend.spent ++ suspensions.map CarriedSuspension.spent)).Nodup :=
    List.nodup_append.mpr ⟨nodup, distinct, apart⟩
  have outputsPay := sum_naming_le i address _ different tx.observation.outputs
  simp only [List.map_append, List.sum_append_nat] at outputsPay ⊢
  have owedEq : returnsOwed i release tx.observation address = (owedHere.map (·.2.2)).sum :=
    returnsOwed_eq i release tx.observation address
  omega

end CardanoKeri.Application.Custody
