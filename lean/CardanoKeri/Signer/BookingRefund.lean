import CardanoKeri.Signer.WholeAddress

/-! # A booking the signer accepts refunds the signer

A booking locks the payer's deposit, registration cost and tip in a request, and what comes back goes to
the refund address the request names. The validators accept any refund address: whoever books may give the
refund away. A signer who is shown such a booking would pay for somebody else's refund, so the signer
accepts a booking only when the request names the signer's own address, payment credential and stake part
(`BookingsRefundSigner`, a conjunct of `ApplicationSignerAccepts`).

* What it gives: the request the booking leaves names the payer
  (`accepted_booking_names_the_signer`), an accepted return of that same output pays the payer's whole
  address (`return_of_a_signed_booking_pays_the_signer`), and the checkpoint datum the booking commits
  records the payer's own refund address (`signed_booking_commits_the_signers_refund_bytes`).
* What it costs, against the acceptance without it (`ApplicationPaymentsAccepted`): transactions that book
  nothing are judged the same (`without_a_booking_nothing_changes`), nothing is gained
  (`the_booking_requirement_only_refuses`) and exactly the bookings that refund another address are lost
  (`exactly_the_bookings_that_refund_another_are_lost`).

It does not say whose key the identifier is: who books for somebody else's identifier and refunds
themselves is accepted. `payer` is the address given to the signer as its own; nothing here says who
signs. A termination booking names no refund address. What a later conviction pays is not claimed. -/

set_option autoImplicit false

namespace CardanoKeri.Signer
open Singular SingularApplicationHeld CardanoKeri.Application

/-- An accepted booking left its request at the index the action names: the output is there and decodes to
a registration the booking check accepts. -/
theorem booked_output_of_accepted {i : Interpretation} {env : Application.Env}
    {rp : CardanoKeri.Registry.Params} {cp : CardanoKeri.Checkpoint.Params} {release : PublishedRelease}
    {o : Observation} (ok : accepted i env rp cp release o = true) {index : Nat}
    (books : Application.Action.bookRegistration index ∈ o.actions) :
    ∃ output, o.outputs[index]? = some output ∧
      bookRegistration i env rp cp release o output = true := by
  unfold accepted at ok
  simp only [Bool.and_eq_true] at ok
  have one := List.all_eq_true.mp ok.1.1.1.2 _ books
  simp only [Application.action] at one
  split at one
  · rename_i output here
    simp only [Bool.and_eq_true] at one
    exact ⟨output, here, one.2⟩
  · contradiction

/-- **A booking the signer accepts names the signer's own address, the whole of it, as the refund
address.** The request is there, at the index the booking names, and it decodes. -/
theorem accepted_booking_names_the_signer (i : Interpretation) (env : Application.Env)
    (rp : CardanoKeri.Registry.Params) (cp : CardanoKeri.Checkpoint.Params)
    (release : PublishedRelease) (genesis : GenesisAmounts) (d : Scripts) (script : Nat → Bool)
    (payer : Address) (o : Observation)
    (accepts : ApplicationSignerAccepts i env rp cp release genesis d script payer o) (index : Nat)
    (books : Application.Action.bookRegistration index ∈ o.actions) :
    ∃ output data, o.outputs[index]? = some output ∧
      decoded i.decode output = some (.registration data) ∧ i.addressOf data.refundAddress = payer := by
  obtain ⟨output, here, ok⟩ := booked_output_of_accepted accepts.1.1 books
  obtain ⟨data, _, reads, _⟩ := booking_inversion i env rp cp release o ok
  exact ⟨output, data, here, reads, accepts.2 index output data books here reads⟩

/-- **An accepted return of a signed booking pays the signer.** Given a booking the signer accepted, the
request it left, and a later transaction the application accepts that spends that same output and returns
it. Then the outputs at the signer's whole address that name the request hold at least what the request
held less the minimum tip of the configuration the return reads. -/
theorem return_of_a_signed_booking_pays_the_signer (i : Interpretation)
    (env env' : Application.Env) (rp rp' : CardanoKeri.Registry.Params)
    (cp cp' : CardanoKeri.Checkpoint.Params) (release : PublishedRelease) (genesis : GenesisAmounts)
    (d : Scripts) (script : Nat → Bool) (payer : Address) (booking later : Observation)
    (signed : ApplicationSignerAccepts i env rp cp release genesis d script payer booking)
    {index : Nat} {request : ObservedOutput} {data : RegistrationData} {c : Configuration}
    (books : Application.Action.bookRegistration index ∈ booking.actions)
    (left_ : booking.outputs[index]? = some request)
    (reads : decoded i.decode request = some (.registration data))
    (accepts : accepted i env' rp' cp' release later = true)
    (spends : namedInput later request.reference = some request)
    (returns : Application.Action.returnRegistration request.reference ∈ later.actions)
    (configured : configurationOf i release data.registry later = some c) :
    request.lovelace - c.parameters.minimumTip ≤
      ((later.outputs.filter fun x =>
        x.address == payer && i.repays x == some request.reference).map (·.lovelace)).sum := by
  have paid : request.lovelace - c.parameters.minimumTip ≤
      paidToNaming i later.outputs data.refundAddress request.reference :=
    return_is_paid_by_outputs_naming_request i env' rp' cp' release later accepts spends reads
      configured returns
  unfold paidToNaming at paid
  rw [signed.2 index request data books left_ reads] at paid
  exact paid

/-- **A signed booking commits the signer's own refund address to the checkpoint.** The datum the request
commits for its checkpoint decodes to the initial state of its key, whose recorded refund is the ledger
bytes of the signer's whole address. -/
theorem signed_booking_commits_the_signers_refund_bytes (i : Interpretation) (env : Application.Env)
    (rp : CardanoKeri.Registry.Params) (cp : CardanoKeri.Checkpoint.Params)
    (release : PublishedRelease) (genesis : GenesisAmounts) (d : Scripts) (script : Nat → Bool)
    (payer : Address) (o : Observation)
    (accepts : ApplicationSignerAccepts i env rp cp release genesis d script payer o) (index : Nat)
    (books : Application.Action.bookRegistration index ∈ o.actions) :
    ∃ output data bytes committed, o.outputs[index]? = some output ∧
      decoded i.decode output = some (.registration data) ∧ i.ledgerBytes payer = some bytes ∧
      i.decodeCheckpoint data.initialDatum = some committed ∧ i.keyOf committed.aid = data.key ∧
      committed.state = .checkpointLive ⟨0, 0, false, false, data.bookedAt, bytes, 0, false⟩ := by
  obtain ⟨output, here, ok⟩ := booked_output_of_accepted accepts.1.1 books
  obtain ⟨data, _, reads, _, _, _, _, _, _, _, _, _, _, initial⟩ :=
    booking_inversion i env rp cp release o ok
  obtain ⟨committed, bytes, _, decodes, refund, state, key, facts⟩ := initialStateDatum_inversion initial
  have own := accepts.2 index output data books here reads
  refine ⟨output, data, bytes, committed, here, reads, ?_, decodes, key, ?_⟩
  · rw [← own]
    exact refund
  · rw [facts]
    exact (initialState_facts state).1

/-- **A transaction that books nothing is judged as without the requirement.** -/
theorem without_a_booking_nothing_changes (i : Interpretation) (env : Application.Env)
    (rp : CardanoKeri.Registry.Params) (cp : CardanoKeri.Checkpoint.Params)
    (release : PublishedRelease) (genesis : GenesisAmounts) (d : Scripts) (script : Nat → Bool)
    (payer : Address) (o : Observation)
    (none_ : ∀ index, Application.Action.bookRegistration index ∉ o.actions) :
    ApplicationSignerAccepts i env rp cp release genesis d script payer o ↔
      ApplicationPaymentsAccepted i env rp cp release genesis d script payer o :=
  ⟨And.left, fun accepts => ⟨accepts, fun index _ _ books => absurd books (none_ index)⟩⟩

/-- **The requirement only refuses**: the signer accepts nothing it did not accept without it. -/
theorem the_booking_requirement_only_refuses (i : Interpretation) (env : Application.Env)
    (rp : CardanoKeri.Registry.Params) (cp : CardanoKeri.Checkpoint.Params)
    (release : PublishedRelease) (genesis : GenesisAmounts) (d : Scripts) (script : Nat → Bool)
    (payer : Address) (o : Observation)
    (accepts : ApplicationSignerAccepts i env rp cp release genesis d script payer o) :
    ApplicationPaymentsAccepted i env rp cp release genesis d script payer o :=
  accepts.1

/-- **Exactly the bookings that refund another address are lost**, in both directions. -/
theorem exactly_the_bookings_that_refund_another_are_lost (i : Interpretation) (env : Application.Env)
    (rp : CardanoKeri.Registry.Params) (cp : CardanoKeri.Checkpoint.Params)
    (release : PublishedRelease) (genesis : GenesisAmounts) (d : Scripts) (script : Nat → Bool)
    (payer : Address) (o : Observation) :
    (ApplicationPaymentsAccepted i env rp cp release genesis d script payer o ∧
      ¬ ApplicationSignerAccepts i env rp cp release genesis d script payer o) ↔
    (ApplicationPaymentsAccepted i env rp cp release genesis d script payer o ∧
      ∃ index output data, Application.Action.bookRegistration index ∈ o.actions ∧
        o.outputs[index]? = some output ∧ decoded i.decode output = some (.registration data) ∧
        i.addressOf data.refundAddress ≠ payer) := by
  constructor
  · rintro ⟨accepts, lost⟩
    refine ⟨accepts, Classical.byContradiction fun none_ => lost ⟨accepts, ?_⟩⟩
    intro index output data books here reads
    exact Classical.byContradiction fun other => none_ ⟨index, output, data, books, here, reads, other⟩
  · rintro ⟨accepts, index, output, data, books, here, reads, other⟩
    exact ⟨accepts, fun signed => other (signed.2 index output data books here reads)⟩

end CardanoKeri.Signer
