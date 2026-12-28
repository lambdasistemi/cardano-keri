import CardanoKeri.Signer.CommitmentPayee
import CardanoKeri.Signer.ShapeRun
import CardanoKeri.Signer.Protection
import CardanoKeri.Signer.Refusals

/-! # Openings of a commitment judged one by one

Each opening is judged by the ledger's balance, by the validator (`commitmentOpenAccepts`), by the signer
without what a commitment must name (`commitmentOpenPaymentsAcceptedB`) and by the signer
(`commitmentOpenSignerAcceptsB`). Every refused row passes the first three, so nothing but the key the
commitment names refuses it. The run's opening (`openingObs`) is paid by 42 and names 9: it is the first
refused row. -/

set_option autoImplicit false
set_option maxRecDepth 20000
set_option maxHeartbeats 4000000

namespace CardanoKeri.Signer.CommitmentPayeeControls
open Singular SingularApplicationHeld CardanoKeri.Application
open CardanoKeri.Signer CardanoKeri.Signer.Run CardanoKeri.Signer.Shapes

/-- The run's commitment program where the datum names `payee`. -/
def naming (payee : Nat) : CommitmentTerms :=
  { commitmentTerms with
    decode := fun datum => (commitmentTerms.decode datum).map fun facts => { facts with payee := payee } }

/-- An opening of the run's commitment that spends `inputs` and leaves `change`. -/
def opening (inputs change : List ObservedOutput) : Observation :=
  observation (redeemers := 1) inputs (commitmentOutput :: change) [(markerToken, 1)]
    (invoked := [61]) (interval := ⟨10, 11⟩)

/-- The seed, under a payment credential and a stake part, with an amount. -/
def seedOf (credential : Nat) (stake : Option Nat) (lovelace : Nat) : ObservedOutput :=
  { openFunds with credential := credential, stakingCredential := stake, lovelace := lovelace }

def staked : Address := ⟨42, some 77⟩
def changeOf (index : Nat) (payer : Address) (lovelace : Nat) : ObservedOutput :=
  { cash 31 index payer.paymentCredential lovelace with stakingCredential := payer.stakingCredential }

/-- The payer 42 with stake part 77 pays from its own address and takes the change. -/
def stakedOpening : Observation := opening [seedOf 42 (some 77) 20] [changeOf 1 staked 15]
/-- The commitment as the second output of the transaction. -/
def secondCommitment : ObservedOutput := { commitmentOutput with reference := ⟨31, 1⟩ }
/-- The staked opening with the change first and the commitment second. -/
def changeFirst : Observation :=
  observation (redeemers := 1) [seedOf 42 (some 77) 20] [changeOf 0 staked 15, secondCommitment] [(markerToken, 1)]
    (invoked := [61]) (interval := ⟨10, 11⟩)
/-- One input of exactly the deposit, under 42 with another stake part than 77. -/
def paidFromAnotherStakePart : Observation := opening [seedOf 42 (some 78) 5] []
/-- One input of exactly the deposit, under 42, or under 6 with the stake part 77. -/
def paidByOne (credential : Nat) (stake : Option Nat) : Observation := opening [seedOf credential stake 5] []
/-- 6 owns the seed, of 3, and 42 adds an input of 2; there is no change. -/
def paidByTwo : List ObservedOutput := [seedOf 6 none 3, cash 33 0 42 2]

def judge (t : CommitmentTerms) (payer : Address) (o : Observation) : Bool × Bool × Bool × Bool :=
  (balancedB o 0, commitmentOpenAccepts t openSeed o,
    commitmentOpenPaymentsAcceptedB t scripts isScript payer openSeed o,
    commitmentOpenSignerAcceptsB t scripts isScript payer openSeed o)

def passes : Bool × Bool × Bool × Bool := (true, true, true, true)
/-- Refused for the key the commitment names alone. -/
def refused : Bool × Bool × Bool × Bool := (true, true, true, false)

/-! ## The payer pays the whole -/

/-- **The payer's own commitment is accepted**, with a stake part and without. -/
theorem own_commitment_accepted :
    judge (naming 42) (payerOf 42) openingObs = passes ∧
    judge (naming 42) staked stakedOpening = passes ∧
    judge (naming 42) staked changeFirst = passes := by
  decide

/-- **A commitment that names another key is refused**, wherever the commitment stands among the outputs.
The first row is the run's opening with its own terms. -/
theorem another_payee_refused :
    judge commitmentTerms (payerOf 42) openingObs = refused ∧
    judge (naming 9) staked stakedOpening = refused ∧
    judge (naming 9) staked changeFirst = refused := by
  decide

/-! ## Which inputs are the payer's -/

/-- **An input under the payer's payment credential pays, whatever its stake part**, and the stake part is
no payee: 77 is the payer's stake part, and a commitment that names it is refused. -/
theorem another_stake_part_pays_too :
    judge (naming 42) staked paidFromAnotherStakePart = passes ∧
    judge (naming 9) staked paidFromAnotherStakePart = refused ∧
    judge (naming 77) staked paidFromAnotherStakePart = refused ∧
    judge (naming 9) (payerOf 42) paidFromAnotherStakePart = refused := by
  decide

/-- **An input that shares only the payer's stake part is somebody else's**: 6 pays, and the commitment
may name 9. -/
theorem the_stake_part_alone_does_not_pay :
    judge (naming 9) staked (paidByOne 6 (some 77)) = passes := by
  decide

/-- **A signer who pays nothing is asked nothing**: 42 pays and 9 is named. The named key accepts, and so
does the signer 6, who is neither. -/
theorem who_pays_nothing_is_asked_nothing :
    judge (naming 9) (payerOf 9) (paidByOne 42 none) = passes ∧
    judge (naming 9) (payerOf 6) (paidByOne 42 none) = passes ∧
    judge (naming 9) (payerOf 42) (paidByOne 42 none) = refused := by
  decide

/-- **A part paid is paid**: 6 owns the seed and 42 adds to it. For the signer 42 the commitment must name
42, in either order of the inputs; for the signer 6 it must name 6. -/
theorem who_pays_a_part_is_named :
    judge (naming 6) (payerOf 42) (opening paidByTwo []) = refused ∧
    judge (naming 6) (payerOf 42) (opening paidByTwo.reverse []) = refused ∧
    judge (naming 42) (payerOf 42) (opening paidByTwo []) = passes ∧
    judge (naming 42) (payerOf 42) (opening paidByTwo.reverse []) = passes ∧
    judge (naming 42) (payerOf 6) (opening paidByTwo []) = refused ∧
    judge (naming 6) (payerOf 6) (opening paidByTwo []) = passes := by
  decide

/-! ## The reveal of the payer's own commitment -/

/-- A reveal of the commitment of an opening, whose payout is at index 1. -/
def revealPaying (payout : ObservedOutput) : Observation :=
  observation (redeemers := 2) [commitmentOutput, cash 40 0 42 3] [cash 50 0 42 3, payout] [(markerToken, -1)]
    (invoked := [61]) (interval := ⟨12, 14⟩)

/-- **The reveal of the commitment 42 opened pays the deposit at the key 42**, also when 42 opened it from
an address with a stake part. A payout to 9, or with that stake part, is refused by the validator. -/
theorem reveal_of_own_commitment :
    commitmentOutput ∈ stakedOpening.outputs ∧
    (revealPaying (cash 50 1 42 5)).inputs.find? (fun x => x.reference == commitmentOutput.reference) =
      some commitmentOutput ∧
    commitmentRevealAccepts (naming 42) commitmentOutput.reference 1 (revealPaying (cash 50 1 42 5)) = true ∧
    placedPayout (naming 42) 42 (cash 50 1 42 5) = true ∧
    commitmentRevealAccepts (naming 42) commitmentOutput.reference 1 (revealPaying (cash 50 1 9 5)) = false ∧
    commitmentRevealAccepts (naming 42) commitmentOutput.reference 1
      (revealPaying { cash 50 1 42 5 with stakingCredential := some 77 }) = false := by
  decide

/-! ## The requirement read by hand, without its Bool form -/

/-- **Refused rows, from the definition**: the run's opening, the commitment after the change, an input at
another stake part, and an input that is not the seed. -/
theorem another_payee_refused_by_the_definition :
    ¬ CommitmentNamesItsPayer commitmentTerms (payerOf 42) openingObs ∧
    ¬ CommitmentNamesItsPayer (naming 9) staked changeFirst ∧
    ¬ CommitmentNamesItsPayer (naming 9) staked paidFromAnotherStakePart ∧
    ¬ CommitmentNamesItsPayer (naming 6) (payerOf 42) (opening paidByTwo []) := by
  refine ⟨?_, ?_, ?_, ?_⟩ <;> intro names
  · exact absurd (names ⟨openFunds, by decide, rfl⟩ commitmentOutput (by decide)
      ⟨530, 9, 11, 11, 20, 52⟩ (by decide)) (by decide)
  · exact absurd (names ⟨seedOf 42 (some 77) 20, by decide, rfl⟩ secondCommitment (by decide)
      ⟨530, 9, 11, 11, 20, 52⟩ (by decide)) (by decide)
  · exact absurd (names ⟨seedOf 42 (some 78) 5, by decide, rfl⟩ commitmentOutput (by decide)
      ⟨530, 9, 11, 11, 20, 52⟩ (by decide)) (by decide)
  · exact absurd (names ⟨cash 33 0 42 2, by decide, rfl⟩ commitmentOutput (by decide)
      ⟨530, 6, 11, 11, 20, 52⟩ (by decide)) (by decide)

/-- **Accepted, from the definition**: nobody but 42 pays, and the signer is 6. The commitment names 9, so
without the question of who pays it would be refused. -/
theorem who_pays_nothing_is_asked_nothing_by_the_definition :
    CommitmentNamesItsPayer (naming 9) (payerOf 6) (paidByOne 42 none) ∧
    ¬ ∀ out ∈ scriptOutputs (paidByOne 42 none) (naming 9).policy, ∀ facts,
      (naming 9).decode out.datum = some facts → facts.payee = (payerOf 6).paymentCredential := by
  constructor
  · rintro ⟨x, spent, own⟩
    change x ∈ [seedOf 42 none 5] at spent
    rw [List.mem_singleton.mp spent] at own
    exact absurd own (by decide)
  · intro always
    exact absurd (always commitmentOutput (by decide) ⟨530, 9, 11, 11, 20, 52⟩ (by decide)) (by decide)

end CardanoKeri.Signer.CommitmentPayeeControls
