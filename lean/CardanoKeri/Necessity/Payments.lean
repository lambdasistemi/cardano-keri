import CardanoKeri.Necessity.Edits

/-! **Nothing but the step's payments is necessary.** For each step of the application the
model accepts, at a reachable world, a transaction that takes value out of the payer's change
and leaves it at the application address, with no token and no datum, and no request or
approval for it. The application accepts it, the registry's ledger history takes it, and the
statement fails. Each theorem carries its positive control: the same transaction without the
diversion is accepted and satisfies the statement.

The outputs added here are never spendable again by an application step
(`Escape.tokenless_application_input_refused`). -/

namespace CardanoKeri.Necessity

open Singular SingularApplicationHeld
open CardanoKeri.Application CardanoKeri.Necessity.History

set_option maxRecDepth 20000
set_option maxHeartbeats 4000000

/-- At a reachable world, one transaction the application accepts and that satisfies the
statement, and the same transaction with part of the payer's change left elsewhere: also
accepted, also a reachable ledger step, and violating it. -/
def PaymentNeeded (kind : Application.Action → Bool) : Prop :=
  ∃ (before next next' : CandidateWorld) (honest altered : Observation) (fee : Nat)
    (payer : Address) (stray : ObservedOutput),
    Reach before ∧ Reach next' ∧
    ValidLedger before next honest fee ∧ ValidLedger before next' altered fee ∧
    Accepted honest ∧ NothingButPayments i release payer honest ∧
    Accepted altered ∧ altered.actions.any kind = true ∧
    altered.actions = honest.actions ∧ altered.inputs = honest.inputs ∧
    (∃ funding ∈ altered.inputs, funding.address = payer) ∧
    stray ∈ altered.outputs ∧ stray.address ≠ payer ∧ plain stray = true ∧ 0 < stray.lovelace ∧
    paidTo altered.outputs payer.paymentCredential + stray.lovelace =
      paidTo honest.outputs payer.paymentCredential ∧
    ¬ NothingButPayments i release payer altered ∧
    (∀ other : Address, other.paymentCredential ≠ release.applicationCredential →
      ¬ NothingButPayments i release other altered)

/-- The diversion of the run: three lovelace to the application address. -/
def diverted : Edit := divert release.applicationCredential 3

private def strayOutput (tx index : Nat) : ObservedOutput := ⟨⟨tx, index⟩, 71, 3, .empty, [], none⟩

/-- A bare output at the application address is neither placed nor a refund, so only a payer
at that address could make the statement hold. -/
theorem stray_needs_an_application_payer {o : Observation} {tx index : Nat}
    (at_ : o.outputs[index]? = some (strayOutput tx index))
    (unplaced : o.actions.any (places i release o index (strayOutput tx index)) = false)
    (noRefund : isRefund i release o (strayOutput tx index) = false)
    (other : Address) (elsewhere : other.paymentCredential ≠ release.applicationCredential) :
    ¬ NothingButPayments i release other o := by
  intro holds
  rcases holds.1 index _ at_ with back | placed | refund
  · have same : (⟨71, none⟩ : Address) = other := by simpa [returnsTo, strayOutput] using back
    exact elsewhere (same ▸ rfl)
  · rw [unplaced] at placed; exact Bool.noConfusion placed
  · rw [noRefund] at refund; exact Bool.noConfusion refund

private def isCreate : Application.Action → Bool
  | .createConfiguration .. => true
  | _ => false
private def isBooking : Application.Action → Bool
  | .bookRegistration _ => true
  | _ => false
private def isFold : Application.Action → Bool
  | .foldRegistration .. => true
  | _ => false
private def isReturn : Application.Action → Bool
  | .returnRegistration _ => true
  | _ => false
private def isTerminationBooking : Application.Action → Bool
  | .bookTermination .. => true
  | _ => false
private def isTerminatingFold : Application.Action → Bool
  | .foldTermination .. => true
  | _ => false

private def payerOf (credential : Nat) : Address := ⟨credential, none⟩

/-- Creating a registry's configuration. The registry's own genesis also takes it. -/
theorem createConfiguration_admits_diverted_payment : PaymentNeeded isCreate := by
  refine ⟨initWorld, genesisWorld, genesisAfter (diverted.apply openObs), openObs,
    diverted.apply openObs, 0, payerOf 42, strayOutput 99 4, initReach,
    reachGenesis _ (by ledger) (by decide) (by decide) (by decide) (by decide),
    genesisLedger, by ledger, openAccepted, by decide, by decide, by decide, rfl, rfl,
    by decide, by decide, by decide, rfl, by decide, by decide, by decide,
    stray_needs_an_application_payer (tx := 99) (index := 4) rfl (by decide) (by decide)⟩

/-- Booking a registration. -/
theorem bookRegistration_admits_diverted_payment : PaymentNeeded isBooking := by
  refine ⟨genesisWorld, requestWorld, after genesisWorld (diverted.apply regObs), regObs,
    diverted.apply regObs, 0, payerOf 42, strayOutput 100 2, genesisReach,
    reachNeutral genesisReach _ 0 (by ledger) (by decide) (by decide) (by decide),
    regLedger, by ledger, regAccepted, by decide, by decide, by decide, rfl, rfl,
    by decide, by decide, by decide, rfl, by decide, by decide, by decide,
    stray_needs_an_application_payer (tx := 100) (index := 2) rfl (by decide) (by decide)⟩

/-- Folding a registration; the registry's fold takes the same transaction
(`fold_admits_diverted_payment_registry`). The payer is the folder. -/
theorem fold_admits_diverted_payment : PaymentNeeded isFold := by
  refine ⟨requestWorld, foldWorld, foldAfter requestWorld (diverted.applyFold foldObs), foldedObs,
    diverted.apply foldedObs, 0, payerOf 6, strayOutput 102 3, requestReach,
    reachFold requestReach _ (by ledger) List.mem_cons_self (by decide) rfl,
    foldLedger, by ledger, foldAccepted, by decide, by decide, by decide, rfl, rfl,
    by decide, by decide, by decide, rfl, by decide, by decide, by decide,
    stray_needs_an_application_payer (tx := 102) (index := 3) rfl (by decide) (by decide)⟩

theorem fold_admits_diverted_payment_registry :
    fold .none i.hash i.code commit release (diverted.applyFold foldObs) = true := by decide

/-- Returning an expired request. The payer is the returner. -/
theorem return_admits_diverted_payment : PaymentNeeded isReturn := by
  refine ⟨requestWorld, after requestWorld returnObs,
    after requestWorld (diverted.apply returnObs), returnObs,
    diverted.apply returnObs, 0, payerOf 6, strayOutput 104 2, requestReach,
    reachNeutral requestReach _ 0 (by ledger) (by decide) (by decide) (by decide),
    returnLedger, by ledger, returnAccepted, by decide, by decide, by decide, rfl, rfl,
    by decide, by decide, by decide, rfl, by decide, by decide, by decide,
    stray_needs_an_application_payer (tx := 104) (index := 2) rfl (by decide) (by decide)⟩

/-- Booking a termination of a convicted checkpoint. The payer is the booker. -/
theorem bookTermination_admits_diverted_payment : PaymentNeeded isTerminationBooking := by
  refine ⟨convictionWorld, bookingWorld, after convictionWorld (diverted.apply bookObs), bookObs,
    diverted.apply bookObs, 1, payerOf 7, strayOutput 200 2, convictionReach,
    reachNeutral convictionReach _ 1 (by ledger) (by decide) (by decide) (by decide),
    bookingLedger, by ledger, bookAccepted, by decide, by decide, by decide, rfl, rfl,
    by decide, by decide, by decide, rfl, by decide, by decide, by decide,
    stray_needs_an_application_payer (tx := 200) (index := 2) rfl (by decide) (by decide)⟩

/-- The checkpoint validator's release of the pending output still accepts the altered
booking. -/
theorem bookTermination_diverted_releases :
    pendingReleased i release rid convicted (diverted.apply bookObs) = true := by decide

/-- A terminating fold; the registry's fold takes the same transaction
(`terminatingFold_admits_diverted_payment_registry`). The payer is the folder. -/
theorem terminatingFold_admits_diverted_payment : PaymentNeeded isTerminatingFold := by
  refine ⟨bookingWorld, foldAfter bookingWorld terminatingObs,
    foldAfter bookingWorld (diverted.applyFold terminatingObs), terminatedObs,
    diverted.apply terminatedObs, 0, payerOf 6, strayOutput 201 2, bookingReach,
    reachFold bookingReach _ (by ledger) List.mem_cons_self (by decide) rfl,
    terminatingLedger, by ledger, terminatingAccepted, by decide, by decide, by decide, rfl, rfl,
    by decide, by decide, by decide, rfl, by decide, by decide, by decide,
    stray_needs_an_application_payer (tx := 201) (index := 2) rfl (by decide) (by decide)⟩

theorem terminatingFold_admits_diverted_payment_registry :
    fold .none i.hash i.code commit release (diverted.applyFold terminatingObs) = true := by decide

end CardanoKeri.Necessity
