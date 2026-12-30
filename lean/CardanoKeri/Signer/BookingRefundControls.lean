import CardanoKeri.Signer.BookingRefund
import CardanoKeri.Signer.Protection
import CardanoKeri.Signer.WholeAddressControls

/-! # Bookings judged one by one

Transactions that book, each judged by the validator (`accepted`), by the signer without what a booking
must name (`applicationPaymentsAcceptedB`) and by the signer (`applicationSignerAcceptsB`). Every refused
row passes the first two, so nothing but the refund address refuses it. In every row the payer funds the
transaction and takes the change, and the checkpoint datum a request commits records the refund address
that request names. -/

set_option autoImplicit false
set_option maxRecDepth 20000
set_option maxHeartbeats 4000000

namespace CardanoKeri.Signer.BookingRefundControls
open Singular SingularApplicationHeld CardanoKeri.Application CardanoKeri.Checkpoint
open CardanoKeri.Signer CardanoKeri.Signer.Run CardanoKeri.Signer.WholeAddressControls

/-! ## The reading: two requests, each with its own refund address -/

/-- Payment credential 42 with stake part 77 or 78, and 6 with 77, written 4277, 4278 and 677. -/
def written (raw : Nat) : Address :=
  if raw = 4277 then ⟨42, some 77⟩ else if raw = 4278 then ⟨42, some 78⟩
  else if raw = 677 then ⟨6, some 77⟩ else ⟨raw, none⟩

/-- The number of an address, which is also its ledger bytes here. -/
def number : Address → Option Nat
  | ⟨c, none⟩ => if c = 4277 ∨ c = 4278 ∨ c = 677 then none else some c
  | ⟨c, some s⟩ => if c = 42 ∧ s = 77 then some 4277 else if c = 42 ∧ s = 78 then some 4278
    else if c = 6 ∧ s = 77 then some 677 else none

/-- The run's request, refunding `raw`. -/
def firstData (raw : Nat) : RegistrationData := { data with refundAddress := raw }
/-- A second request, for the key 12, refunding `raw`. -/
def secondData (raw : Nat) : RegistrationData :=
  { data with key := 12, refundAddress := raw, initialDatum := 776 }

def requests (first second : Nat) : Nat → Option ApplicationDatum
  | 700 => some (.registration (firstData first))
  | 702 => some (.registration (secondData second))
  | _ => none

/-- The initial state of `aid`, recording the refund address `raw`. -/
def committed (aid raw : Nat) : CardanoKeri.ConsumerIdentity.DecodedDatum :=
  ⟨aid, .checkpointLive ⟨0, 0, false, false, 1, raw, 0, false⟩⟩

theorem requests_are_two (first second raw : Nat) (h : requests first second raw ≠ none) :
    raw = 700 ∨ raw = 702 := by
  unfold requests at h
  split at h
  · exact Or.inl rfl
  · exact Or.inr rfl
  · contradiction

/-- The run's interpretation, where the two requests refund `first` and `second`, their two approvals
differ, and the datum each commits records its own refund address. Datum 779 is the run's convicted
checkpoint. -/
def reading (first second : Nat) : Interpretation :=
  { i with
    code := fun p => match p with
      | .registrationApproval _ 12 _ _ _ => [44]
      | other => i.code other
    decode := requests first second
    decodeCheckpoint := fun raw => if raw = 777 then some (committed 11 first)
      else if raw = 776 then some (committed 12 second)
      else if raw = 779 then i.decodeCheckpoint 779 else none
    addressOf := written
    addressOf_plain := by intro raw; unfold written; grind
    addressOf_credential := by intro raw; unfold written; grind
    ledgerBytes := number
    ledgerBytes_injective := by
      rintro ⟨c, _ | s⟩ ⟨c', _ | s'⟩ bytes h h' <;> unfold number at h h' <;> grind
    decodersDisjoint := by
      intro raw h
      rcases requests_are_two first second raw h with rfl | rfl <;> decide
    repaymentDisjoint := by
      intro raw h
      have old := i.repaymentDisjoint raw h
      have one : raw ≠ 700 := fun same => h (by subst same; decide)
      have two : raw ≠ 702 := fun same => h (by subst same; decide)
      have three : raw ≠ 777 := fun same => h (by subst same; decide)
      have four : raw ≠ 776 := fun same => h (by subst same; decide)
      have five : raw ≠ 779 := fun same => h (by subst same; decide)
      refine ⟨?_, old.2.1, by simp [three, four, five], old.2.2.2⟩
      exact Decidable.byContradiction fun c =>
        (requests_are_two first second raw c).elim one two
    requestNotCheckpoint := by
      intro raw h
      rcases requests_are_two first second raw h with rfl | rfl <;> rfl
    requestNotRecorded := fun _ _ => rfl }

/-! ## The transactions -/

/-- An output of the payer: at both parts of its address. -/
def owned (payer : Address) (x : ObservedOutput) : ObservedOutput :=
  { x with credential := payer.paymentCredential, stakingCredential := payer.stakingCredential }

/-- The two requests do not depend on the refund addresses: only what their datums decode to does. -/
def secondApproval := registrationAsset i.hash (reading 0 0).code release (secondData 0)
def secondAttestation (index : Nat) := aenv.bookingAsset release index (secondData 0)
def secondRequest (ref : OutRef) : ObservedOutput :=
  { request with reference := ref, datum := .application 702, assets := [(secondApproval, 1)] }

/-- The run's booking, paid by `payer`. -/
def oneBooking (payer : Address) : Observation :=
  { regObs with
    inputs := [owned payer bookerFunds]
    outputs := [request, owned payer { cash 100 1 0 13 with assets := [(bookingAttestation, 1)] }] }

/-- Two bookings, two keys, two approvals and two attestations, paid by `payer`. -/
def twoBookings (payer : Address) (actions : List Application.Action) : Observation :=
  observation (redeemers := 3) [owned payer (cash 91 0 0 50)]
    [request, secondRequest ⟨100, 1⟩, owned payer { cash 100 2 0 16 with
      assets := [(bookingAttestation, 1), (secondAttestation 1, 1)] }]
    [(approval, 1), (secondApproval, 1), (bookingAttestation, 1), (secondAttestation 1, 1)]
    actions [record] [7, 51] ⟨0, 1⟩

/-- The second request is folded and the first is booked, paid by `payer`. -/
def foldAndBooking (payer : Address) (actions : List Application.Action) : Observation :=
  observation (redeemers := 6) [secondRequest ⟨95, 3⟩, owned payer bookerFunds]
    [request, { carrier with reference := ⟨100, 1⟩, datum := .application 776 },
      owned payer { cash 100 2 0 14 with assets := [(bookingAttestation, 1)] }]
    [(approval, 1), (bookingAttestation, 1), (secondApproval, -1), (active, 1)]
    actions [record] [7, 8, 51] ⟨0, 1⟩ 2

/-- The run's termination booking, paid by `payer`: it names no refund address. -/
def terminationBooking (payer : Address) : Observation :=
  { bookObs with
    inputs := [convicted, owned payer terminationFunds]
    outputs := [bookedRequest, owned payer (cash 200 1 0 10)] }

/-- Two bookings with a termination booking between them, paid by `payer`, with a fee of 1. -/
def bookingAfterTwoActions (payer : Address) : Observation :=
  let two := twoBookings payer []
  observation (redeemers := 4) (convicted :: two.inputs) (two.outputs ++ [{ bookedRequest with reference := ⟨100, 3⟩ }])
    (two.assets.mint ++ [(terminationToken, 1)])
    [.bookRegistration 0, .bookTermination convicted.reference 3 rid 11, .bookRegistration 1]
    [record] [7, 51] ⟨0, 1⟩

/-- The ledger's balance, the validator, the signer without what a booking must name, and the signer. -/
def judge (terms : Interpretation) (payer : Address) (o : Observation) (fee : Nat := 0) :
    Bool × Bool × Bool × Bool :=
  (balancedB o fee, accepted terms aenv rp cp release o,
    applicationPaymentsAcceptedB terms aenv rp cp release runGenesis runScripts runScript payer o,
    applicationSignerAcceptsB terms aenv rp cp release runGenesis runScripts runScript payer o)

def passes : Bool × Bool × Bool × Bool := (true, true, true, true)
/-- Refused for the refund address alone. -/
def refused : Bool × Bool × Bool × Bool := (true, true, true, false)

/-! ## One booking -/

/-- **The signer's own booking is accepted**, with a stake part and without, and so is a benefactor's:
the identifier's key belongs to 42, the payer is 6 and the refund goes to 6. -/
theorem own_refund_accepted :
    judge (reading 42 0) (payerOf 42) (oneBooking (payerOf 42)) = passes ∧
    judge (reading 4277 0) ⟨42, some 77⟩ (oneBooking ⟨42, some 77⟩) = passes ∧
    judge (reading 6 0) (payerOf 6) (oneBooking (payerOf 6)) = passes := by
  decide

/-- **A booking that refunds any other address is refused**: somebody else's, the payer's key with a
stranger's stake part, with another stake part than the payer's or with none, and another payment
credential with the payer's stake part. -/
theorem another_refund_refused :
    judge (reading 42 0) (payerOf 6) (oneBooking (payerOf 6)) = refused ∧
    judge (reading 4278 0) (payerOf 42) (oneBooking (payerOf 42)) = refused ∧
    judge (reading 4278 0) ⟨42, some 77⟩ (oneBooking ⟨42, some 77⟩) = refused ∧
    judge (reading 42 0) ⟨42, some 77⟩ (oneBooking ⟨42, some 77⟩) = refused ∧
    judge (reading 677 0) ⟨42, some 77⟩ (oneBooking ⟨42, some 77⟩) = refused := by
  decide

/-! ## A booking beside other actions -/

/-- **Every booking of the transaction is read**, whatever its place among the actions. -/
theorem every_booking_is_read :
    judge (reading 42 42) (payerOf 42)
      (twoBookings (payerOf 42) [.bookRegistration 0, .bookRegistration 1]) = passes ∧
    judge (reading 42 6) (payerOf 42)
      (twoBookings (payerOf 42) [.bookRegistration 0, .bookRegistration 1]) = refused ∧
    judge (reading 42 6) (payerOf 42)
      (twoBookings (payerOf 42) [.bookRegistration 1, .bookRegistration 0]) = refused ∧
    judge (reading 6 42) (payerOf 42)
      (twoBookings (payerOf 42) [.bookRegistration 0, .bookRegistration 1]) = refused ∧
    judge (reading 6 42) (payerOf 42)
      (twoBookings (payerOf 42) [.bookRegistration 1, .bookRegistration 0]) = refused := by
  decide

/-- **A booking after two other actions is read**: the third action books the request that refunds 6. -/
theorem booking_after_two_actions_is_read :
    judge (reading 42 42) (payerOf 42) (bookingAfterTwoActions (payerOf 42)) 1 = passes ∧
    judge (reading 42 6) (payerOf 42) (bookingAfterTwoActions (payerOf 42)) 1 = refused := by
  decide

/-- **A booking beside a fold is read, before it and after it, and the fold is not**: the request folded
here refunds 42 in the first two rows, where the booking refunds the payer 6. -/
theorem booking_beside_a_fold_is_read :
    judge (reading 6 42) (payerOf 6)
      (foldAndBooking (payerOf 6) [.foldRegistration ⟨95, 3⟩ 1, .bookRegistration 0]) = passes ∧
    judge (reading 6 42) (payerOf 6)
      (foldAndBooking (payerOf 6) [.bookRegistration 0, .foldRegistration ⟨95, 3⟩ 1]) = passes ∧
    judge (reading 42 6) (payerOf 6)
      (foldAndBooking (payerOf 6) [.foldRegistration ⟨95, 3⟩ 1, .bookRegistration 0]) = refused ∧
    judge (reading 42 6) (payerOf 6)
      (foldAndBooking (payerOf 6) [.bookRegistration 0, .foldRegistration ⟨95, 3⟩ 1]) = refused := by
  decide

/-- **A transaction that books no registration is accepted as before**: the run's return and fold, paid
by 6, of a request that refunds 42, and its termination booking, which names no refund address. -/
theorem no_booking_accepted :
    judge (reading 42 0) (payerOf 6) returnObs = passes ∧
    judge (reading 42 0) (payerOf 6) foldedObs = passes ∧
    judge i (payerOf 6) (terminationBooking (payerOf 6)) 1 = passes := by
  decide

/-! ## The requirement read by hand, without its Bool form -/

/-- **Refused rows, from the definition**: the first booking, the second, and one that follows a fold. -/
theorem another_refund_refused_by_the_definition :
    ¬ BookingsRefundSigner (reading 42 0) (payerOf 6) (oneBooking (payerOf 6)) ∧
    ¬ BookingsRefundSigner (reading 42 0) ⟨42, some 77⟩ (oneBooking ⟨42, some 77⟩) ∧
    ¬ BookingsRefundSigner (reading 677 0) ⟨42, some 77⟩ (oneBooking ⟨42, some 77⟩) ∧
    ¬ BookingsRefundSigner (reading 42 6) (payerOf 42)
      (twoBookings (payerOf 42) [.bookRegistration 0, .bookRegistration 1]) ∧
    ¬ BookingsRefundSigner (reading 42 6) (payerOf 6)
      (foldAndBooking (payerOf 6) [.foldRegistration ⟨95, 3⟩ 1, .bookRegistration 0]) := by
  refine ⟨?_, ?_, ?_, ?_, ?_⟩ <;> intro all
  · exact absurd (all 0 request (firstData 42) (by decide) (by decide) (by decide)) (by decide)
  · exact absurd (all 0 request (firstData 42) (by decide) (by decide) (by decide)) (by decide)
  · exact absurd (all 0 request (firstData 677) (by decide) (by decide) (by decide)) (by decide)
  · exact absurd (all 1 (secondRequest ⟨100, 1⟩) (secondData 6) (by decide) (by decide) (by decide))
      (by decide)
  · exact absurd (all 0 request (firstData 42) (by decide) (by decide) (by decide)) (by decide)

/-- **Accepted rows, from the definition**: a staked payer's own booking and a benefactor's. -/
theorem own_refund_accepted_by_the_definition :
    BookingsRefundSigner (reading 4277 0) ⟨42, some 77⟩ (oneBooking ⟨42, some 77⟩) ∧
    BookingsRefundSigner (reading 6 0) (payerOf 6) (oneBooking (payerOf 6)) := by
  constructor <;>
  · intro index output found books here reads
    change Application.Action.bookRegistration index ∈ [Application.Action.bookRegistration 0] at books
    simp only [List.mem_singleton, Application.Action.bookRegistration.injEq] at books
    subst books
    change some request = some output at here
    cases here
    cases reads
    decide

/-! ## What the accepted booking leads to -/

/-- **The staked signer's booking is paid back to the signer, by hand.** The request it leaves is the one
the later return spends; that return, paid by 6, is accepted, and 16 of the request's 17 are at the whole
address 42 with 77, naming it. The datum committed at booking records the bytes of that address. -/
theorem return_of_the_staked_booking_pays_sixteen :
    let later := returnPaying (payerOf 6) [refundAt 0 (some 77) 16]
    (oneBooking ⟨42, some 77⟩).outputs[0]? = some request ∧
    namedInput later request.reference = some request ∧
    accepted (reading 4277 0) aenv rp cp release later = true ∧
    ((later.outputs.filter fun x => x.address == (⟨42, some 77⟩ : Address) &&
      (reading 4277 0).repays x == some request.reference).map (·.lovelace)).sum = 16 ∧
    (reading 4277 0).ledgerBytes ⟨42, some 77⟩ = some 4277 ∧
    (reading 4277 0).decodeCheckpoint 777 = some (committed 11 4277) := by
  decide

/-! ## The refused booking is a transaction of the ledger -/

/-- The run's first world, with the booking's funds held by 6. -/
def fundedBySix : CandidateWorld :=
  { initWorld with unspent := initWorld.unspent.map fun x =>
      if x.reference == bookerFunds.reference then { x with credential := 6 } else x }

/-- **The ledger takes the booking the signer refuses**: 6 pays, 42 is refunded, after the run's own
creation of the registry. -/
theorem refused_booking_is_a_ledger_step :
    ValidLedger fundedBySix (after fundedBySix openObs) openObs 0 ∧
    ValidLedger (after fundedBySix openObs) (after (after fundedBySix openObs) (oneBooking (payerOf 6)))
      (oneBooking (payerOf 6)) 0 :=
  ⟨by ledger, by ledger⟩

end CardanoKeri.Signer.BookingRefundControls
