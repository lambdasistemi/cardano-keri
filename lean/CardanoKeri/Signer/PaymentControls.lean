import CardanoKeri.Signer.Controls

/-! # Controls for the fields of a payment

A payment of a step repays one input: it carries no token, is at the whole address it is owed to, stake
part included, and carries exactly the repayment datum that names that input (`paymentNaming`,
`isRefund` and `paymentOf`, `Statements.lean`). Each field has its
own control on the same transactions, so that a signer that relaxed one test still refuses
by another's: the payment is made without a datum, with the repayment datum of another input,
with a token, or with a stake credential the owed address does not have. The payment is then not the one the step owes, and the
transaction is not nothing but the step's payments.

Three kinds of payment, each on the transaction of the run that pays it:

* a refund of a return (`returnObs`: the request, 802, owes its refund address 16);
* the hunter's payment of a rotation (`rotationOfFive`: the carrier, 800, owes the hunter 1);
* the conviction's refund and the convictor's payment (`convictionObs`: the advanced
  checkpoint, 801, owes address 42 six and the convictor three).

Each tagged payment of the right amount is the payment (`isRefund`, `paymentOf`). -/

set_option autoImplicit false

namespace CardanoKeri.Signer

open Singular SingularApplicationHeld CardanoKeri.Application CardanoKeri.Checkpoint
open CardanoKeri.Application.Custody CardanoKeri.Signer.Run CardanoKeri.Signer.Shapes
open CardanoKeri.Checkpoint.Examples

/-! ## A return's refund -/

/-- The refund output of the run's return, naming the request. -/
def refundOutput : ObservedOutput := {cash 104 0 42 16 with datum := .application 802}

/-- The refund without a datum. -/
def refundNoDatum : Observation := {returnObs with outputs := [cash 104 0 42 16, cash 104 1 6 11]}
/-- The refund carrying the repayment datum of another input: the carrier (800). -/
def refundOtherDatum : Observation :=
  {returnObs with outputs := [{cash 104 0 42 16 with datum := .application 800}, cash 104 1 6 11]}
/-- The refund at an address with a stake credential. -/
def refundWithStake : Observation :=
  {returnObs with outputs := [{refundOutput with stakingCredential := some 77}, cash 104 1 6 11]}

/-- A refund output of the right amount that names the request is the return's payment. -/
theorem tagged_refund_is_a_payment :
    isRefund i release returnObs refundOutput = true ∧
    NothingButPayments i release runGenesis (payerOf 6) returnObs := by
  signer_decide

/-- A refund made without a datum, with another input's repayment datum, or with a stake
credential is not the return's payment. (The refund with a token is `returnWithToken`.) -/
theorem refund_needs_its_request_tag :
    isRefund i release refundNoDatum (cash 104 0 42 16) = false ∧
    isRefund i release refundOtherDatum {cash 104 0 42 16 with datum := .application 800} = false ∧
    isRefund i release refundWithStake {refundOutput with stakingCredential := some 77} = false := by
  signer_decide

/-- The transactions that pay the refund so are refused. -/
theorem refund_without_its_tag_is_refused :
    ¬ NothingButPayments i release runGenesis (payerOf 6) refundNoDatum ∧
    ¬ NothingButPayments i release runGenesis (payerOf 6) refundOtherDatum ∧
    ¬ NothingButPayments i release runGenesis (payerOf 6) refundWithStake := by
  signer_decide

/-! ## The hunter's payment of a rotation -/

/-- The hunter's payment of the run's rotation, naming the carrier it spends. -/
def hunterPayment : ObservedOutput := {cash 103 1 6 1 with datum := .application 800}

/-- The hunter's payment without a datum. -/
def paymentWithoutDatum : Observation :=
  {rotationOfFive with outputs := [advanced, cash 103 1 6 1,
    {cash 103 2 5 10 with assets := [(advanceAsset, 1)]}]}
/-- The hunter's payment carrying the repayment datum of another input: the advanced checkpoint
(801), which the rotation does not spend. -/
def paymentWithOtherDatum : Observation :=
  {rotationOfFive with outputs := [advanced, {cash 103 1 6 1 with datum := .application 801},
    {cash 103 2 5 10 with assets := [(advanceAsset, 1)]}]}
/-- The hunter's payment at an address with a stake credential. -/
def paymentWithStake : Observation :=
  {rotationOfFive with outputs := [advanced, {hunterPayment with stakingCredential := some 77},
    {cash 103 2 5 10 with assets := [(advanceAsset, 1)]}]}

/-- A hunter's payment of the right amount that names the carrier is the flow's payment. -/
theorem tagged_payment_is_a_payment :
    paymentOf (releaseTerms i rp Checkpoint.Examples.p) carrier.reference hunterPayment =
      some (6, 1) ∧
    CheckpointNothingButPayments (releaseTerms i rp Checkpoint.Examples.p) release active 11
      (payerOf 5) carrier rotatedFlow (.checkpointLive rotatedLive) rotationOfFive := by
  signer_decide

/-- A payment made without a datum, with another input's repayment datum, with a token or with a
stake credential reads as no payment of the carrier. -/
theorem payment_needs_its_checkpoint_tag :
    paymentOf (releaseTerms i rp Checkpoint.Examples.p) carrier.reference (cash 103 1 6 1) = none ∧
    paymentOf (releaseTerms i rp Checkpoint.Examples.p) carrier.reference
      {cash 103 1 6 1 with datum := .application 801} = none ∧
    paymentOf (releaseTerms i rp Checkpoint.Examples.p) carrier.reference
      {hunterPayment with assets := [(alien, 1)]} = none ∧
    paymentOf (releaseTerms i rp Checkpoint.Examples.p) carrier.reference
      {hunterPayment with stakingCredential := some 77} = none := by
  signer_decide

/-- The transactions that pay the hunter so are not nothing but the step's payments. -/
theorem checkpoint_payment_without_its_tag_is_refused :
    ¬ CheckpointNothingButPayments (releaseTerms i rp Checkpoint.Examples.p) release active 11
        (payerOf 5) carrier rotatedFlow (.checkpointLive rotatedLive) paymentWithoutDatum ∧
    ¬ CheckpointNothingButPayments (releaseTerms i rp Checkpoint.Examples.p) release active 11
        (payerOf 5) carrier rotatedFlow (.checkpointLive rotatedLive) paymentWithOtherDatum ∧
    ¬ CheckpointNothingButPayments (releaseTerms i rp Checkpoint.Examples.p) release active 11
        (payerOf 5) carrier rotatedFlow (.checkpointLive rotatedLive) paymentWithStake := by
  signer_decide

/-! ## The conviction's refund and convictor -/

/-- The conviction with the refund made without a datum. -/
def convictionRefundWithoutDatum : Observation :=
  {convictionObs with outputs := [convicted, cash 105 1 42 6,
    {cash 105 2 7 3 with datum := .application 801},
    {cash 105 3 7 5 with assets := convictionMint.map fun entry => (entry.1, 1)}]}
/-- The conviction paid by another payer (8), with the convictor's payment made without a datum. -/
def convictorPaymentWithoutDatum : Observation :=
  {convictionObs with outputs := [convicted, {cash 105 1 42 6 with datum := .application 801},
    cash 105 2 7 3, {cash 105 3 8 5 with assets := convictionMint.map fun entry => (entry.1, 1)}]}
/-- The same, with the convictor's payment naming the carrier it did not spend (800). -/
def convictorPaymentOtherDatum : Observation :=
  {convictionObs with outputs := [convicted, {cash 105 1 42 6 with datum := .application 801},
    {cash 105 2 7 3 with datum := .application 800},
    {cash 105 3 8 5 with assets := convictionMint.map fun entry => (entry.1, 1)}]}

/-- The conviction's refund and the convictor's payment each need the tag naming the checkpoint
the conviction spends. -/
theorem conviction_payments_need_their_checkpoint_tag :
    ¬ CheckpointNothingButPayments (releaseTerms i rp Checkpoint.Examples.p) release active 11
        (payerOf 7) advanced convictFlow (.checkpointConvicted rotatedLive.hash)
        convictionRefundWithoutDatum ∧
    ¬ CheckpointNothingButPayments (releaseTerms i rp Checkpoint.Examples.p) release active 11
        (payerOf 8) advanced convictFlow (.checkpointConvicted rotatedLive.hash)
        convictorPaymentWithoutDatum ∧
    ¬ CheckpointNothingButPayments (releaseTerms i rp Checkpoint.Examples.p) release active 11
        (payerOf 8) advanced convictFlow (.checkpointConvicted rotatedLive.hash)
        convictorPaymentOtherDatum := by
  signer_decide

/-! ## The payer is a payee

The payment statement does not judge an output that returns to the payer, so a payer who is also
the payee of the step is paid by the step's own check alone. For each ordinary kind, on the run's
transaction with the payer made the payee: tagged, the step's payment check holds and so does the
statement; with the tag removed, the statement still holds and the step's check fails, so the
signer's full acceptance (`application_acceptance_pays_every_payee`,
`checkpoint_acceptance_pays_every_payee`) refuses it. -/

/-- The return paid to its own payer: the refund and the change both at the refund address 42. -/
def returnToPayerTagged : Observation :=
  {returnObs with outputs := [refundOutput, cash 104 1 42 11]}
/-- ... with the refund made without a datum. -/
def returnToPayerUntagged : Observation :=
  {returnObs with outputs := [cash 104 0 42 16, cash 104 1 42 11]}

/-- A refund address that is the payer is paid by an output naming the request, or the signer
refuses. -/
theorem refund_to_the_payer_needs_the_tag :
    appAccepts (payerOf 42) runScripts runScript returnToPayerTagged ∧
    NothingButPayments i release runGenesis (payerOf 42) returnToPayerUntagged ∧
    OnlyDeploymentScripts runScripts runScript returnToPayerUntagged ∧
    ¬ appAccepts (payerOf 42) runScripts runScript returnToPayerUntagged := by
  signer_decide

/-- The run's rotation with the hunter's payment, to the payer (6), made without a datum. -/
def hunterToPayerUntagged : Observation :=
  {advanceObs with outputs := [advanced, cash 103 1 6 1,
    {cash 103 2 6 10 with assets := [(advanceAsset, 1)]}]}

/-- A hunter who is the payer is paid by an output naming the carrier, or the signer refuses. -/
theorem hunter_who_is_the_payer_needs_the_tag :
    CheckpointNothingButPayments (releaseTerms i rp Checkpoint.Examples.p) release active 11
      (payerOf 6) carrier rotatedFlow (.checkpointLive rotatedLive) advanceObs ∧
    FlowPaid (releaseTerms i rp Checkpoint.Examples.p) advanceObs.outputs carrier.reference
      rotatedFlow ∧
    CheckpointNothingButPayments (releaseTerms i rp Checkpoint.Examples.p) release active 11
      (payerOf 6) carrier rotatedFlow (.checkpointLive rotatedLive) hunterToPayerUntagged ∧
    ¬ FlowPaid (releaseTerms i rp Checkpoint.Examples.p) hunterToPayerUntagged.outputs
      carrier.reference rotatedFlow := by
  refine ⟨by signer_decide, flowPaid_of_payments (by signer_decide), by signer_decide, ?_⟩
  intro paid
  have := paid 6
  revert this
  decide

/-- The run's conviction with the convictor's payment, to the payer (7), made without a datum. -/
def convictorToPayerUntagged : Observation :=
  {convictionObs with outputs := [convicted, {cash 105 1 42 6 with datum := .application 801},
    cash 105 2 7 3, {cash 105 3 7 5 with assets := convictionMint.map fun entry => (entry.1, 1)}]}

/-- A convictor who is the payer is paid by an output naming the checkpoint, or the signer
refuses. -/
theorem convictor_who_is_the_payer_needs_the_tag :
    CheckpointNothingButPayments (releaseTerms i rp Checkpoint.Examples.p) release active 11
      (payerOf 7) advanced convictFlow (.checkpointConvicted rotatedLive.hash) convictionObs ∧
    FlowPaid (releaseTerms i rp Checkpoint.Examples.p) convictionObs.outputs advanced.reference
      convictFlow ∧
    CheckpointNothingButPayments (releaseTerms i rp Checkpoint.Examples.p) release active 11
      (payerOf 7) advanced convictFlow (.checkpointConvicted rotatedLive.hash)
      convictorToPayerUntagged ∧
    ¬ FlowPaid (releaseTerms i rp Checkpoint.Examples.p) convictorToPayerUntagged.outputs
      advanced.reference convictFlow := by
  refine ⟨by signer_decide, flowPaid_of_payments (by signer_decide), by signer_decide, ?_⟩
  intro paid
  have := paid 7
  revert this
  decide

/-- The run's conviction paid by the refund address (42): the refund, the convictor's payment
and the change, which holds the minted attestation, back to 42. -/
def convictionRefundeeTagged : Observation :=
  {convictionObs with outputs := [convicted, {cash 105 1 42 6 with datum := .application 801},
    {cash 105 2 7 3 with datum := .application 801},
    {cash 105 3 42 5 with assets := convictionMint.map fun entry => (entry.1, 1)}]}
/-- ... with the refund made without a datum. -/
def convictionRefundeeUntagged : Observation :=
  {convictionObs with outputs := [convicted, cash 105 1 42 6,
    {cash 105 2 7 3 with datum := .application 801},
    {cash 105 3 42 5 with assets := convictionMint.map fun entry => (entry.1, 1)}]}

/-- A conviction's refund address that is the payer is paid by an output naming the checkpoint, or
the signer refuses. -/
theorem conviction_refund_to_the_payer_needs_the_tag :
    CheckpointNothingButPayments (releaseTerms i rp Checkpoint.Examples.p) release active 11
      (payerOf 42) advanced convictFlow (.checkpointConvicted rotatedLive.hash)
      convictionRefundeeTagged ∧
    FlowPaid (releaseTerms i rp Checkpoint.Examples.p) convictionRefundeeTagged.outputs
      advanced.reference convictFlow ∧
    CheckpointNothingButPayments (releaseTerms i rp Checkpoint.Examples.p) release active 11
      (payerOf 42) advanced convictFlow (.checkpointConvicted rotatedLive.hash)
      convictionRefundeeUntagged ∧
    ¬ FlowPaid (releaseTerms i rp Checkpoint.Examples.p) convictionRefundeeUntagged.outputs
      advanced.reference convictFlow := by
  refine ⟨by signer_decide, flowPaid_of_payments (by signer_decide), by signer_decide, ?_⟩
  intro paid
  have := paid 42
  revert this
  decide

/-! ## Two returns to one address, and a payment at another address -/

/-- A second request of the same registration, held by the same funds. -/
def secondRequest : ObservedOutput := {request with reference := ⟨95, 3⟩}

/-- Two returns, to the same refund address (42), each paid 16 in an output of its own, naming its
own request (802 and 803). -/
def twoReturnsPaidEach : Observation :=
  observation (redeemers := 3) [request, secondRequest, returnFunds]
    [{cash 104 0 42 16 with datum := .application 802},
      {cash 104 1 42 16 with datum := .application 803}, cash 104 2 6 10]
    [(approval, -2)] [.returnRegistration request.reference, .returnRegistration secondRequest.reference]
    [record] [7] ⟨6, 8⟩
/-- ... the second request's 16 paid in an output that names the first. -/
def twoReturnsPaidOnce : Observation :=
  {twoReturnsPaidEach with outputs := [{cash 104 0 42 16 with datum := .application 802},
    {cash 104 1 42 16 with datum := .application 802}, cash 104 2 6 10]}

/-- Each return is paid what it owes through outputs naming its own request: two payments of 16
that both name the first request pay the first 32 and the second nothing. -/
theorem returns_to_one_address_are_paid_request_by_request :
    NothingButPayments i release runGenesis (payerOf 6) twoReturnsPaidEach ∧
    ¬ NothingButPayments i release runGenesis (payerOf 6) twoReturnsPaidOnce := by
  signer_decide

/-- The refund address 42 is paid nothing by a payment that names the request and sits at the
payer's address (5): the return is not paid at its address. -/
def refundPaidAtThePayer : Observation :=
  {returnObs with outputs := [{cash 104 0 42 0 with datum := .application 802},
    {cash 104 1 5 27 with datum := .application 802}]}

/-- A payment that names the request counts at the address it sits at. -/
theorem refund_is_counted_at_its_address :
    ¬ NothingButPayments i release runGenesis (payerOf 5) refundPaidAtThePayer := by
  signer_decide

/-- The return's refund, and a second payment that names the same request at an address that is
neither the return's nor the payer's. -/
def refundNamedAtAStranger : Observation :=
  {returnObs with outputs := [refundOutput, {cash 104 1 9 11 with datum := .application 802}]}

/-- A payment that names the request but sits at another address is no payment of the return: it
is placed by nothing and returns to nobody. -/
theorem tagged_output_elsewhere_is_refused :
    ¬ NothingButPayments i release runGenesis (payerOf 6) refundNamedAtAStranger := by
  signer_decide

/-- The run's return, with the payer's change carrying the request's repayment datum too. -/
def changeNamingTheRequest : Observation :=
  {returnObs with outputs := [refundOutput, {cash 104 1 6 11 with datum := .application 802}]}

/-- A payment that names the request counts toward the refund address only where it sits: the
payer's change (6) carries the request's datum, still returns to the payer, and the refund address
(42) is paid its 16, not 27. -/
theorem payers_change_naming_the_request_is_not_counted_at_the_refund_address :
    NothingButPayments i release runGenesis (payerOf 6) changeNamingTheRequest ∧
    paidNaming i changeNamingTheRequest.outputs 42 request.reference = 16 := by
  signer_decide

end CardanoKeri.Signer
