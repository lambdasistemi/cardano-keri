import CardanoKeri.Signer.WholeAddress
import CardanoKeri.Signer.Protection
import CardanoKeri.ApplicationVectors
import CardanoKeri.RefundComposition

/-! # Returns and checkpoint payments at whole addresses, evaluated

The run's return: the request, 802, owes its refund address 16. The payment credential is 42; with stake
part 77 the address is written 4277, with stake part 78 it is written 4278. `judged` is the signer's whole
acceptance of the return, before and now. Every expected value is written here by hand.

| owed to | the payer | paid | before | now |
|---|---|---|---|---|
| 42 with 77 | 6 | 16 there | refused | accepted |
| 42 with 77 | 6 | 7 and 9 there | refused | accepted |
| 42 with 77 | 6 | 16 at 42 alone, or at 42 with 78 | refused | refused |
| 42 with 77 | 6 | 15 or 17 there | refused | refused |
| 42 with 77 | 42 with 77 | 17 there | refused | accepted: the payer's own |
| 42 with 77 | 42 with 78, or 42 alone | 17 there | refused | refused: a stranger's stake part |
| 42 alone | 42 with 77 | 17 there | accepted | accepted: the payer's key |
| 42 alone | 42 with 77 | 16 at 42 with 77 | accepted | refused: the one that disappears |
| 42 alone | 6 | 16 there; 17 there | accepted; refused | accepted; refused | -/

set_option autoImplicit false

namespace CardanoKeri.Signer.WholeAddressControls
open Singular SingularApplicationHeld CardanoKeri.Application CardanoKeri.Checkpoint
open CardanoKeri.Application.Custody CardanoKeri.Signer CardanoKeri.Signer.Run
open CardanoKeri.Application.Vectors (addressOf ledgerBytes)
open CardanoKeri.ConsumerIdentity.Bytes (pack)

/-- The run's request, with the refund address 42 with stake part 77. -/
def stakedData : RegistrationData := { data with refundAddress := 4277 }

theorem reads_as_the_run (raw : Nat)
    (h : (if raw == 700 then some (ApplicationDatum.registration stakedData) else none) ≠ none) :
    i.decode raw ≠ none := by
  by_cases h700 : raw == 700
  · have : raw = 700 := by simpa using h700
    subst this
    decide
  · simp [h700] at h

/-- The run's interpretation, reading that request. -/
def staked : Interpretation :=
  { i with
    decode := fun raw => if raw == 700 then some (.registration stakedData) else none
    decodersDisjoint := fun raw h => i.decodersDisjoint raw (reads_as_the_run raw h)
    repaymentDisjoint := by
      intro raw h
      obtain ⟨request, rest⟩ := i.repaymentDisjoint raw h
      refine ⟨?_, rest⟩
      exact Decidable.byContradiction fun c => reads_as_the_run raw c request
    requestNotCheckpoint := fun raw h => i.requestNotCheckpoint raw (reads_as_the_run raw h)
    requestNotRecorded := fun raw h => i.requestNotRecorded raw (reads_as_the_run raw h) }

/-- The run's return with the payer's change at `payer`, paying the outputs given. The request holds 17 and
the payer adds 10; the change is the rest, so the lovelace balances. -/
def returnPaying (payer : Address) (outputs : List ObservedOutput) : Observation :=
  { returnObs with
    inputs := [request, { returnFunds with
      credential := payer.paymentCredential, stakingCredential := payer.stakingCredential }]
    outputs := outputs ++ [{ cash 104 9 payer.paymentCredential
      (27 - (outputs.map (·.lovelace)).sum) with
      stakingCredential := payer.stakingCredential }] }

/-- An output that names the request 802: at payment credential 42, with a stake part or none. -/
def refundAt (index : Nat) (stake : Option Nat) (amount : Nat) : ObservedOutput :=
  { cash 104 index 42 amount with datum := .application 802, stakingCredential := stake }

/-- The signer's acceptance of a return, without what a booking must name: before, and now. -/
def judged (reading : Interpretation) (payer : Address) (outputs : List ObservedOutput) : Bool × Bool :=
  let o := returnPaying payer outputs
  (acceptedBefore reading aenv rp cp release o &&
      nothingButPaymentsBeforeB reading release runGenesis payer o &&
      onlyDeploymentScriptsB runScripts runScript o,
    applicationPaymentsAcceptedB reading aenv rp cp release runGenesis runScripts runScript payer o)

/-- **An honest return to an address with a stake part is accepted now**, in one payment or in two. -/
theorem honest_return_to_a_stake_part_accepted :
    judged staked (payerOf 6) [refundAt 0 (some 77) 16] = (false, true) ∧
    judged staked (payerOf 6) [refundAt 0 (some 77) 7, refundAt 1 (some 77) 9] = (false, true) := by
  signer_decide

/-- **Beside the whole address, or with another amount, it is refused.** -/
theorem return_beside_the_whole_address_refused :
    judged staked (payerOf 6) [refundAt 0 none 16] = (false, false) ∧
    judged staked (payerOf 6) [refundAt 0 (some 78) 16] = (false, false) ∧
    judged staked (payerOf 6) [refundAt 0 (some 77) 15] = (false, false) ∧
    judged staked (payerOf 6) [refundAt 0 (some 77) 17] = (false, false) := by
  signer_decide

/-- **The amount is free only at the payer's own address.** At the payer's whole address it is; at the
payer's payment credential with a stranger's stake part, 17 for 16 is refused and 16 accepted, whether
the payer's own address has another stake part or none. -/
theorem strangers_stake_part_gets_exactly_what_is_owed :
    judged staked ⟨42, some 77⟩ [refundAt 0 (some 77) 17] = (false, true) ∧
    judged staked ⟨42, some 78⟩ [refundAt 0 (some 77) 17] = (false, false) ∧
    judged staked ⟨42, some 78⟩ [refundAt 0 (some 77) 16] = (false, true) ∧
    judged staked (payerOf 42) [refundAt 0 (some 77) 17] = (false, false) ∧
    judged staked (payerOf 42) [refundAt 0 (some 77) 16] = (false, true) := by
  signer_decide

/-- **Owed to the payer's payment credential alone, the amount stays free, as before.** -/
theorem payers_key_alone_stays_free :
    judged i ⟨42, some 77⟩ [refundAt 0 none 17] = (true, true) ∧
    judged i ⟨42, some 77⟩ [refundAt 0 none 16] = (true, true) := by
  signer_decide

/-- **The one acceptance that disappears**: owed to the payer's payment credential alone, paid to the
payer's own address with its stake part. The application refuses it. -/
theorem paid_at_the_payers_stake_part_no_longer_accepted :
    judged i ⟨42, some 77⟩ [refundAt 0 (some 77) 16] = (true, false) ∧
    accepted i aenv rp cp release (returnPaying ⟨42, some 77⟩ [refundAt 0 (some 77) 16]) = false := by
  signer_decide

/-- **Owed to somebody else's payment credential alone, nothing changes.** -/
theorem plain_return_to_another_as_before :
    judged i (payerOf 6) [refundAt 0 none 16] = (true, true) ∧
    judged i (payerOf 6) [refundAt 0 none 17] = (false, false) ∧
    judged i (payerOf 6) [refundAt 0 (some 77) 16] = (false, false) := by
  signer_decide

/-- **The sums, by hand.** A payment of 16 at 42 with 77, beside 5 at 42 alone and 3 at 42 with 78, all
naming the request: the address with 77 is paid 16, the credential alone 5. -/
theorem sums_count_the_whole_address :
    let outputs := [refundAt 0 (some 77) 16, refundAt 1 none 5, refundAt 2 (some 78) 3]
    paidToNaming i outputs 4277 request.reference = 16 ∧
    paidToNaming i outputs 42 request.reference = 5 ∧
    paidNaming i outputs 4277 request.reference = 16 ∧
    paidNaming i outputs 42 request.reference = 5 ∧
    paidToAddressNaming i outputs 4277 request.reference = 16 ∧
    paidToAddressNaming i outputs 42 request.reference = 5 := by
  signer_decide

/-- **The totals of a whole transaction, by hand.** The same three payments: whatever they name, the
address with 77 is paid 16 and the credential alone 5, as the application totals them (`paidTo`) and as
the composed guarantee does (`paidToAddress`). -/
theorem totals_count_the_whole_address :
    let outputs := [refundAt 0 (some 77) 16, refundAt 1 none 5, refundAt 2 (some 78) 3]
    paidTo i outputs 4277 = 16 ∧ paidTo i outputs 42 = 5 ∧
    paidToAddress i outputs 4277 = 16 ∧ paidToAddress i outputs 42 = 5 := by
  signer_decide

/-! ## The concrete reading of an address

The transactions above run on a table of three addresses. The vectors read real ones: a Plutus `Address`,
serialised (`Vectors.addressOf`), and its ledger bytes on the test network (`Vectors.ledgerBytes`). Here
the serialised address, its two parts and its ledger bytes are all written out by hand. -/

/-- The 28 bytes of a payment credential, and those of a stake credential. -/
def paymentHash : List Nat := List.replicate 28 0x11
def stakeHash : List Nat := List.replicate 28 0x77

/-- A credential as Plutus serialises it: tag 121 for a key, 122 for a script, and the 28 bytes. -/
def credentialBytes (script : Bool) (hash : List Nat) : List Nat :=
  [0xd8, if script then 0x7a else 0x79, 0x9f, 0x58, 0x1c] ++ hash ++ [0xff]

/-- `None`, the stake part of an address that has none. -/
def noStakeBytes : List Nat := [0xd8, 0x7a, 0x80]

/-- `Inline(credential)`. -/
def inlineBytes (script : Bool) : List Nat :=
  [0xd8, 0x79, 0x9f] ++ credentialBytes script stakeHash ++ [0xff]

/-- `Pointer(1, 2, 3)`. -/
def pointerBytes : List Nat := [0xd8, 0x7a, 0x9f, 0x01, 0x02, 0x03, 0xff]

/-- An `Address` of a payment credential and the bytes of its stake part. -/
def addressBytes (script : Bool) (stake : List Nat) : List Nat :=
  [0xd8, 0x79, 0x9f] ++ credentialBytes script paymentHash ++ stake ++ [0xff]

/-- `Some(stake)`. -/
def someBytes (stake : List Nat) : List Nat := [0xd8, 0x79, 0x9f] ++ stake ++ [0xff]

/-- What the vectors read of a serialised address: its payment credential, its stake part, and the bytes
the ledger writes for it. -/
def readBytes (bytes : List Nat) : Nat × Option Nat × Option Nat :=
  let address := addressOf (pack bytes)
  (address.paymentCredential, address.stakingCredential, ledgerBytes address)

/-- **A real address is read as it is written.** Of a key or a script, with no stake part or with that of
a key or a script: the payment credential is the one written, alone; the stake part is the one written;
the ledger bytes are the header, the payment hash and the stake hash. A pointer is read as the stake
part it is, and has no ledger bytes. -/
theorem written_address_is_read :
    readBytes (addressBytes false noStakeBytes) =
      (pack (addressBytes false noStakeBytes), none, some (pack (0x60 :: paymentHash))) ∧
    readBytes (addressBytes true noStakeBytes) =
      (pack (addressBytes true noStakeBytes), none, some (pack (0x70 :: paymentHash))) ∧
    readBytes (addressBytes false (someBytes (inlineBytes false))) =
      (pack (addressBytes false noStakeBytes), some (pack (inlineBytes false)),
        some (pack (0x00 :: paymentHash ++ stakeHash))) ∧
    readBytes (addressBytes true (someBytes (inlineBytes false))) =
      (pack (addressBytes true noStakeBytes), some (pack (inlineBytes false)),
        some (pack (0x10 :: paymentHash ++ stakeHash))) ∧
    readBytes (addressBytes false (someBytes (inlineBytes true))) =
      (pack (addressBytes false noStakeBytes), some (pack (inlineBytes true)),
        some (pack (0x20 :: paymentHash ++ stakeHash))) ∧
    readBytes (addressBytes true (someBytes (inlineBytes true))) =
      (pack (addressBytes true noStakeBytes), some (pack (inlineBytes true)),
        some (pack (0x30 :: paymentHash ++ stakeHash))) ∧
    readBytes (addressBytes false (someBytes pointerBytes)) =
      (pack (addressBytes false noStakeBytes), some (pack pointerBytes), none) := by
  decide +kernel

/-- **No reading takes one number for a payment credential and for an address with a stake part.** The
reading under which 17 was accepted for a debt of 16 does not exist. -/
theorem no_number_stands_for_both (reading : Interpretation) (credential stake : Nat) :
    reading.addressOf credential ≠ ⟨credential, some stake⟩ := by
  intro both
  have alone := reading.addressOf_credential credential
  rw [both] at alone
  simp [both] at alone

/-- **The transactions of these controls balance**, in lovelace and in tokens. -/
theorem controls_balance :
    ([[refundAt 0 (some 77) 16], [refundAt 0 (some 77) 7, refundAt 1 (some 77) 9],
      [refundAt 0 (some 77) 15], [refundAt 0 (some 77) 17], [refundAt 0 none 16], [refundAt 0 none 17],
      [refundAt 0 (some 78) 16]].all fun outputs =>
        balancedB (returnPaying (payerOf 6) outputs) 0) = true := by
  signer_decide

/-! ## A fold of a request nobody booked

The request 95#3 commits as its initial datum 802, the repayment of the run's request, and as its holding
address 42 with stake part 78. No booking accepts it. A fold still delivers what it commits, and the old
sum counted that holding as the refund the run's return owes to 42. -/

def neverBookedData : RegistrationData :=
  { data with holdingAddress := ⟨42, some 78⟩, initialDatum := 802, deposit := 16,
              bookedAt := 5, processDeadline := 10, reclaimEnd := 10 }

/-- The run's interpretation, reading that request at 702. -/
def withNeverBooked : Interpretation :=
  { i with
    code := fun p => match p with
      | .registrationApproval _ _ _ 802 _ => [44]
      | other => i.code other
    decode := fun raw => if raw = 702 then some (.registration neverBookedData) else i.decode raw
    decodersDisjoint := by
      intro raw h
      by_cases hr : raw = 702
      · subst raw; decide
      · rw [if_neg hr] at h; exact i.decodersDisjoint raw h
    repaymentDisjoint := by
      intro raw h
      by_cases hr : raw = 702
      · subst raw; exact absurd (by decide : i.decodeRepayment 702 = none) h
      · rw [if_neg hr]; exact i.repaymentDisjoint raw h
    requestNotCheckpoint := by
      intro raw h
      by_cases hr : raw = 702
      · subst raw; decide
      · rw [if_neg hr] at h; exact i.requestNotCheckpoint raw h
    requestNotRecorded := fun _ _ => rfl }

def neverBookedApproval := registrationAsset withNeverBooked.hash withNeverBooked.code release neverBookedData

def returnBesideNeverBooked : Observation :=
  observation (redeemers := 5)
    [request, { request with
      reference := ⟨95, 3⟩, datum := .application 702, lovelace := 19, assets := [(neverBookedApproval, 1)] }]
    [{ refundAt 0 (some 78) 16 with assets := [(active, 1)] }, cash 104 1 42 18]
    [(approval, -1), (neverBookedApproval, -1), (active, 1)]
    [.returnRegistration request.reference, .foldRegistration ⟨95, 3⟩ 0] [record] [7, 8] ⟨6, 8⟩ 2

/-- **It was accepted and is refused now, and its folded request was never booked.** The payer is 42 with
no stake part, and the transaction balances. -/
theorem never_booked_request_no_longer_accepted :
    acceptedBefore withNeverBooked aenv rp cp release returnBesideNeverBooked = true ∧
    nothingButPaymentsBeforeB withNeverBooked release runGenesis (payerOf 42) returnBesideNeverBooked = true ∧
    accepted withNeverBooked aenv rp cp release returnBesideNeverBooked = false ∧
    foldedRequestsBookedB withNeverBooked returnBesideNeverBooked = false ∧
    initialStateDatum withNeverBooked rp cp neverBookedData neverBookedData.initialDatum = false ∧
    balancedB returnBesideNeverBooked 0 = true := by
  signer_decide

/-- **The run's own fold spends a booked request.** -/
theorem run_folds_a_booked_request : foldedRequestsBookedB i foldedObs = true := by
  signer_decide

/-- **The run is such a history**: the creation of the registry and the booking are accepted by the
application, and the world they leave holds the booked request the fold spends. -/
theorem run_is_an_application_history :
    ApplicationHistory i release requestWorld ∧ request ∈ requestWorld.unspent :=
  ⟨.step (.step (.initial initWorld (by decide)) ⟨99, openObs, 0, genesisLedger⟩
      fun _ => ⟨aenv, rp, cp, by decide⟩)
    ⟨100, regObs, 0, regLedger⟩ fun _ => ⟨aenv, rp, cp, by decide⟩, by decide⟩

/-- The run's codes, with a code of its own for the payload of the run's registration approval. The run
gives one code to every registration approval, so there the approval does not tell which payload it
approves, and "was booked" cannot be concluded from it. -/
def codeOfItsOwn (p : Preimage) : List Nat :=
  if p = bookedPayload then [4] else match p with
    | .registrationApproval .. => [44]
    | other => i.code other
where bookedPayload : Preimage :=
  .registrationApproval data.registry data.key data.holdingAddress data.initialDatum data.deposit

/-- The run's reading, with those codes. -/
def approving : Interpretation := { i with code := codeOfItsOwn }

private theorem approval_tells_its_payload (p : Preimage)
    (same : approving.hash (approving.code p) = approving.hash (approving.code codeOfItsOwn.bookedPayload)) :
    p = codeOfItsOwn.bookedPayload := by
  apply Decidable.byContradiction
  intro other
  change i.hash (codeOfItsOwn p) = i.hash (codeOfItsOwn codeOfItsOwn.bookedPayload) at same
  unfold codeOfItsOwn at same
  rw [if_neg other, if_pos rfl] at same
  cases p <;> simp [i, Run.code] at same

/-- **Every premise of `folded_requests_were_booked` holds together**, on one history: the creation, the
booking and the fold of the run, under the reading in which an approval tells its payload. The fold does
spend a request, so the conclusion says something of it. -/
theorem booked_history_is_not_empty :
    FoldedRequestsBooked approving foldedObs ∧
      (∃ index, Application.Action.foldRegistration request.reference index ∈ foldedObs.actions) ∧
      namedInput foldedObs request.reference = some request ∧
      decoded approving.decode request = some (.registration data) := by
  refine ⟨?_, ⟨1, by decide⟩, by decide, by decide⟩
  refine folded_requests_were_booked approving release (w := requestWorld) (w' := foldWorld)
    (.step (.step (.initial initWorld (by decide)) ⟨99, openObs, 0, genesisLedger⟩
      fun _ => ⟨aenv, rp, cp, by decide⟩)
      ⟨100, regObs, 0, regLedger⟩ fun _ => ⟨aenv, rp, cp, by decide⟩)
    ⟨102, foldedObs, 0, foldLedger⟩ aenv rp cp (by decide) ?_
  intro x mem d reads
  change x ∈ [request, genesisState, folderFunds] at mem
  simp only [List.mem_cons, List.not_mem_nil, or_false] at mem
  rcases mem with rfl | rfl | rfl
  · change some (ApplicationDatum.registration data) = some (.registration d) at reads
    cases reads
    exact approval_tells_its_payload
  · contradiction
  · contradiction

/-! ## A checkpoint step -/

/-- An output that names the checkpoint 103#0: at payment credential 42, with a stake part or none. -/
def checkpointRefundAt (index : Nat) (stake : Option Nat) (amount : Nat) : ObservedOutput :=
  { cash 1 index 42 amount with datum := .application 801, stakingCredential := stake }

/-- **An output reads as a payment to the address it is at**, with each stake part and with none. -/
theorem checkpoint_refund_reads_at_the_whole_address :
    paymentOf i ⟨103, 0⟩ (checkpointRefundAt 0 (some 77) 6) = some (4277, 6) ∧
    paymentOf i ⟨103, 0⟩ (checkpointRefundAt 0 (some 78) 6) = some (4278, 6) ∧
    paymentOf i ⟨103, 0⟩ (checkpointRefundAt 0 none 6) = some (42, 6) ∧
    paymentOf i ⟨103, 0⟩ (checkpointRefundAt 0 (some 79) 6) = none := by
  signer_decide

/-- What is left over of the outputs given, when the step owes 6 to 42 with 77. -/
def leftOver (outputs : List ObservedOutput) : List (Option (Nat × Nat)) :=
  unaccountedBy i ⟨103, 0⟩ (payerOf 6) (fun _ => false) [(4277, 6)] { returnObs with outputs := outputs }

/-- **One payment of the step accounts for one output**: made twice, with another amount, at another
stake part or at the payment credential alone, it is left over. -/
theorem one_payment_accounts_for_one_output :
    leftOver [checkpointRefundAt 0 (some 77) 6] = [] ∧
    leftOver [checkpointRefundAt 0 (some 77) 6, checkpointRefundAt 1 (some 77) 6] = [some (4277, 6)] ∧
    leftOver [checkpointRefundAt 0 (some 77) 7] = [some (4277, 7)] ∧
    leftOver [checkpointRefundAt 0 (some 78) 6] = [some (4278, 6)] ∧
    leftOver [checkpointRefundAt 0 none 6] = [some (42, 6)] := by
  signer_decide

end CardanoKeri.Signer.WholeAddressControls
