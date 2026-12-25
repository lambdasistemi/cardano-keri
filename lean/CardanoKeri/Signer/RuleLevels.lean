import CardanoKeri.Signer.OutsideControls

/-! # Which rows of the rule refuse, and which warn

The operator ruled on 24 December 2026: what can take the signer's money refuses, what can waste it
warns, and a signer may make a rule stricter and never weaker. The fee, and the collateral a failed
script gives up, go to the chain and to no person: above 10 ADA of fee, and above 15 ADA of
collateral at risk, the signer is warned before the passphrase is asked, and may still sign.

`level` gives each row its level by name, so that no row changes its level without this file.
How a signer asks for a stricter level is not designed here; `stricter_never_admits_a_refused`
is what any such choice has to keep. -/

set_option autoImplicit false

namespace CardanoKeri.Signer

open Singular SingularApplicationHeld CardanoKeri.Application

/-- What a reported row does: it stops the signing, or it is shown and stops nothing. -/
inductive Level where
  | refuses
  | warns
  deriving Repr, DecidableEq

/-- The rows of the rule on what lies outside the outputs. -/
inductive Row where
  | certificates
  | proposals
  | votes
  | withdrawals
  | collateralReturn
  | highFee
  | collateralAtRisk
  deriving Repr, DecidableEq

/-- **The level of each row.** -/
def level : Row → Level
  | .certificates | .proposals | .votes | .withdrawals | .collateralReturn => .refuses
  | .highFee | .collateralAtRisk => .warns

/-- Every row, so that a statement about all of them can be evaluated. -/
def allRows : List Row :=
  [.certificates, .proposals, .votes, .withdrawals, .collateralReturn, .highFee, .collateralAtRisk]

instance (p : Row → Prop) [DecidablePred p] : Decidable (∀ r, p r) :=
  decidable_of_iff (∀ r ∈ allRows, p r)
    ⟨fun h r => h r (by cases r <;> decide), fun h r _ => h r⟩

/-- The fee above which the signer is warned: 10 ADA. -/
def feeWarnedAbove : Nat := 10000000

/-- The collateral at risk above which the signer is warned: 15 ADA. -/
def collateralWarnedAbove : Nat := 15000000

/-- When a row is reported, for a transaction of a fee. -/
def Reported (v : Observers) (step : SignedStep) (b : BesideOutputs) (fee : Nat) : Row → Prop
  | .certificates => b.certificates ≠ []
  | .proposals => b.proposals ≠ []
  | .votes => b.votes ≠ []
  | .withdrawals => ∃ w ∈ b.withdrawals, w ∉ neededWithdrawals v step
  | .collateralReturn => ¬ CollateralReturnsToItsOwner b
  | .highFee => feeWarnedAbove < fee
  | .collateralAtRisk => collateralWarnedAbove < collateralGivenUp b

instance (v : Observers) (step : SignedStep) (b : BesideOutputs) (fee : Nat) (r : Row) :
    Decidable (Reported v step b fee r) := by
  cases r <;> unfold Reported <;> infer_instance

/-- Under a choice of levels the transaction is not refused: no reported row refuses. -/
def Admitted (levels : Row → Level) (v : Observers) (step : SignedStep) (b : BesideOutputs)
    (fee : Nat) : Prop :=
  ∀ r, Reported v step b fee r → levels r ≠ .refuses

/-- One choice of levels is at least as strict as another: what the second refuses it refuses. -/
def AtLeastAsStrict (stricter levels : Row → Level) : Prop :=
  ∀ r, levels r = .refuses → stricter r = .refuses

instance (stricter levels : Row → Level) : Decidable (AtLeastAsStrict stricter levels) := by
  unfold AtLeastAsStrict; infer_instance

/-- **The levels are those of the approved rule**: a transaction is not refused exactly when the
two statements hold of it, whatever its fee and whatever its collateral at risk. -/
theorem admitted_iff_the_two_statements (v : Observers) (step : SignedStep) (b : BesideOutputs)
    (fee : Nat) :
    Admitted level v step b fee ↔
      NothingBesideTheStep v step b ∧ CollateralReturnsToItsOwner b := by
  constructor
  · intro h
    refine ⟨⟨?_, ?_, ?_, ?_⟩, ?_⟩
    · exact Decidable.byContradiction fun c => h .certificates c rfl
    · exact Decidable.byContradiction fun c => h .proposals c rfl
    · exact Decidable.byContradiction fun c => h .votes c rfl
    · intro w hw
      exact Decidable.byContradiction fun c => h .withdrawals ⟨w, hw, c⟩ rfl
    · exact Decidable.byContradiction fun c => h .collateralReturn c rfl
  · rintro ⟨⟨hc, hp, hv, hw⟩, hr⟩ r reported
    cases r with
    | certificates => exact absurd hc reported
    | proposals => exact absurd hp reported
    | votes => exact absurd hv reported
    | withdrawals => obtain ⟨w, member, extra⟩ := reported; exact absurd (hw w member) extra
    | collateralReturn => exact absurd hr reported
    | highFee => decide
    | collateralAtRisk => decide

/-- **A stricter level never makes a refused transaction pass.** -/
theorem stricter_never_admits_a_refused (stricter levels : Row → Level)
    (h : AtLeastAsStrict stricter levels) (v : Observers) (step : SignedStep) (b : BesideOutputs)
    (fee : Nat) (refused : ¬ Admitted levels v step b fee) : ¬ Admitted stricter v step b fee :=
  fun admitted => refused fun r reported hr => admitted r reported (h r hr)

/-! ## A step that pays what it has to is not warned

The chain sets no highest fee: a builder may write any fee the inputs cover, and the row is there
for that. What a step has to pay is bounded by the size of a transaction, the units its scripts may
use and the scripts it may read. Under the parameters read on preprod on 24 November 2026: 16384
bytes at 44 lovelace and the fixed 155381; 17500000 units of memory at 0.0577 and 10000000000 steps
at 0.0000721, both whole amounts; and 204800 bytes of reference scripts, in eight parts of 25600
bytes, the first at 15 lovelace a byte and each next one a fifth dearer. A change of these parameters
reopens the two amounts. -/

/-- What `parts` parts of 25600 bytes of reference scripts cost, times five to the power `parts`. -/
def referenceScriptsScaled : Nat → Nat
  | 0 => 0
  | parts + 1 => 5 * referenceScriptsScaled parts + 5 * (25600 * 15 * 6 ^ parts)

/-- The most a step has to pay at those parameters: the least fee the chain accepts for the largest
transaction. It is no limit on what a builder writes. -/
def mostAStepHasToPay : Nat :=
  (16384 * 44 + 155381) + (17500000 * 577 / 10000 + 10000000000 * 721 / 10000000) +
    referenceScriptsScaled 8 / 5 ^ 8

/-- **No warning up to what a step has to pay.** A transaction whose fee is no more than that, and
whose collateral at risk is no more than one and a half times its fee rounded up, is not warned of.
Both are premises: the chain bounds neither from above. -/
theorem no_warning_up_to_what_a_step_has_to_pay (v : Observers) (step : SignedStep)
    (b : BesideOutputs) (fee : Nat) (hf : fee ≤ mostAStepHasToPay)
    (hc : collateralGivenUp b ≤ (3 * fee + 1) / 2) :
    ¬ Reported v step b fee .highFee ∧ ¬ Reported v step b fee .collateralAtRisk := by
  have top : mostAStepHasToPay = 8942675 := by decide
  simp only [Reported, feeWarnedAbove, collateralWarnedAbove]
  omega

namespace Outside

open CardanoKeri.Signer.Run

/-! ## Transactions that are warned of, and not refused -/

/-- The rows that refuse are the five that can take the money, and no other. -/
theorem the_rows_that_refuse :
    allRows.filter (fun r => level r = .refuses) =
      [.certificates, .proposals, .votes, .withdrawals, .collateralReturn] := by decide

/-- A choice that only warns of a certificate, or of anything else the rule refuses, is not a
stricter one; the rule itself is as strict as itself, and refusing every row is stricter. -/
theorem a_weaker_choice_is_not_stricter :
    ¬ AtLeastAsStrict (fun r => if r = .certificates then .warns else level r) level ∧
    ¬ AtLeastAsStrict (fun _ => .warns) level ∧
    AtLeastAsStrict level level ∧ AtLeastAsStrict (fun _ => .refuses) level := by decide

/-- The booking of the run with collateral of twenty ADA and no return. -/
def wastefulBeside : BesideOutputs where
  collateralInputs := [{bookerFunds with lovelace := 20000000}]

/-- **A warning stops nothing**: with a fee of a thousand ADA, or with twenty ADA of collateral at
risk, the row is reported and the transaction is not refused. -/
theorem warned_and_not_refused :
    Reported observers booking bookingBeside 1000000000 .highFee ∧
    Admitted level observers booking bookingBeside 1000000000 ∧
    Reported observers booking wastefulBeside 0 .collateralAtRisk ∧
    Admitted level observers booking wastefulBeside 0 := by
  simp only [admitted_iff_the_two_statements]
  decide

/-- The amounts themselves are not warned of: a row is reported above them. -/
theorem the_amounts_themselves_are_not_warned :
    let atTheAmount := {wastefulBeside with
      collateralInputs := [{bookerFunds with lovelace := 15000000}]}
    let above := {wastefulBeside with
      collateralInputs := [{bookerFunds with lovelace := 15000001}]}
    ¬ Reported observers booking bookingBeside 10000000 .highFee ∧
    Reported observers booking bookingBeside 10000001 .highFee ∧
    ¬ Reported observers booking atTheAmount 0 .collateralAtRisk ∧
    Reported observers booking above 0 .collateralAtRisk := by decide

/-- What comes back is not at risk: twenty ADA of collateral with six coming back is under the
amount, and with four coming back is above it. -/
theorem what_comes_back_is_not_at_risk :
    let back (n : Nat) := {wastefulBeside with
      collateralReturn := some {bookerFunds with lovelace := n}}
    ¬ Reported observers booking (back 6000000) 0 .collateralAtRisk ∧
    Reported observers booking (back 4000000) 0 .collateralAtRisk := by decide

/-- A signer who turns the warning of a high fee into a refusal refuses that booking, and one who
is no weaker than the rule still refuses a certificate. -/
theorem a_stricter_signer_refuses_more :
    let mine : Row → Level := fun r => if r = .highFee then .refuses else level r
    AtLeastAsStrict mine level ∧
    ¬ Admitted mine observers booking bookingBeside 1000000000 ∧
    ¬ Admitted mine observers booking {bookingBeside with certificates := [⟨builder, 2⟩]} 0 := by
  refine ⟨?_, ?_, ?_⟩
  · intro r h
    cases r <;> simp_all [level]
  · intro h
    exact h .highFee (by decide) (by decide)
  · intro h
    exact h .certificates (by decide) (by decide)

end Outside

end CardanoKeri.Signer
