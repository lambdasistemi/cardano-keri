import CardanoKeri.Signer.Acceptance

/-! # What a signer checks outside the inputs and the outputs

The two statements of `Signer/Statements.lean` read the inputs, the outputs, the mint, the scripts
that run and the treasury donation of a transaction. A Cardano transaction can also take money from
its payer through fields that are none of these: the deposit of a staking certificate, the deposit
of a governance proposal, and the collateral that a failed script gives up. The operator approved
this rule for them on 24 December 2026, in these words:

> When you sign a ckeri transaction, it may not contain staking certificates, governance proposals,
> votes or reward withdrawals, except those that the step itself needs. If part of the collateral
> comes back, it must come back to whoever paid it.

`NothingBesideTheStep` states the first sentence and `CollateralReturnsToItsOwner` the second.
**What the step itself needs is a list, step by step** (`neededWithdrawals`), and it is empty for
every step but one: the conviction of a checkpoint, whose validator asks for two withdrawals of no
lovelace, one for each observer script it makes run (`onchain/validators/checkpoint_register.ak:360-372`).
No step needs a certificate, a proposal or a vote, so those are refused without exception.

**An observation beside Singular's.** `Application.Observation` carries Singular's view of the assets
and has no field for any of this. `BesideOutputs` is a second observation of the same transaction,
which stands beside the first and changes neither it nor any step's acceptance; `SameTransaction`
says where the two meet: a withdrawal at a script's account belongs to a script the first one
shows running.

**What these definitions leave to whoever uses them.**

* `SameTransaction` ties the two observations by those withdrawals and by nothing else. It does not
  establish that the certificates, the collateral or the rest were read from the transaction whose
  inputs and outputs the first observation holds; whoever makes the two observations reads both from
  one body. It takes `script`, which credentials are scripts, as given: a predicate that answers
  "no" for all of them makes it hold of any two observations.
* `SignsWhole` takes the step's acceptance as any proposition and the step as its caller names it.
  It does not say that the acceptance is that step's, nor that the first observation shows that
  step: whoever uses it pairs the acceptance of `Signer/Acceptance.lean` with the step it is of. It
  says what is accepted, not that a signature is made.
* `BesideOutputs.collateralInputs` holds the outputs the collateral spends. When the transaction
  that made one of them is not at hand, there is no observation to judge, so nobody can say that the
  second statement holds: a rule that enforces it refuses a collateral return then.

**What the rule does not bound** is stated at the end of the module: the fee, and the collateral a
failed script gives up (`collateralGivenUp`), which the chain bounds from below only. -/

set_option autoImplicit false

namespace CardanoKeri.Signer

open Singular SingularApplicationHeld CardanoKeri.Application

/-! ## The second observation -/

/-- A staking certificate: its bytes, and the deposit it takes from the transaction. -/
structure StakingCertificate where
  bytes : Nat
  deposit : Nat
  deriving Repr, DecidableEq

/-- A governance proposal: its bytes, the deposit it takes, and the reward account the chain pays
that deposit back to. -/
structure GovernanceProposal where
  bytes : Nat
  deposit : Nat
  returnsTo : Nat
  deriving Repr, DecidableEq

/-- A withdrawal: the credential of the reward account, and the lovelace it brings. -/
structure RewardWithdrawal where
  account : Nat
  lovelace : Nat
  deriving Repr, DecidableEq

/-- What a transaction carries outside its inputs, outputs, mint and donation. The collateral
inputs are the outputs they spend, as `Observation.inputs` are. -/
structure BesideOutputs where
  certificates : List StakingCertificate := []
  proposals : List GovernanceProposal := []
  votes : List Nat := []
  withdrawals : List RewardWithdrawal := []
  collateralInputs : List ObservedOutput := []
  collateralReturn : Option ObservedOutput := none
  deriving Repr, DecidableEq

/-- The two observations are of one transaction: a withdrawal at a script's account makes that
script run, so it is one of the scripts the first observation shows. -/
def SameTransaction (script : Nat → Bool) (o : Observation) (b : BesideOutputs) : Prop :=
  ∀ w ∈ b.withdrawals, script w.account = true → w.account ∈ o.assets.invoked

/-! ## What each step needs -/

/-- The steps a person signs. A deployment publishes its scripts and then creates the
configuration; the registration of a checkpoint is the fold, an application step. -/
inductive SignedStep where
  | publishScript
  | application (action : Application.Action)
  | checkpoint (action : Checkpoint.Action)
  | commitmentOpen
  | commitmentReveal
  | commitmentSweep
  | attestationMint
  | attestationBurn

/-- The two observer scripts of a deployment that a conviction makes run. -/
structure Observers where
  enforcement : Nat
  entitlement : Nat
  deriving Repr, DecidableEq

/-- **The withdrawals each step needs, by name.** None, except the conviction's two empty ones: of
no lovelace, at the enforcement observer and at the entitlement observer. The ledger holds the
withdrawals of a transaction by account, so there is at most one of each. Every action has its own
line and there is no other case, so a new action does not compile until its needs are written. -/
def neededWithdrawals (v : Observers) : SignedStep → List RewardWithdrawal
  | .checkpoint (.convict _ _) => [⟨v.enforcement, 0⟩, ⟨v.entitlement, 0⟩]
  | .checkpoint (.register _ _) | .checkpoint (.rotate _ _ _) | .checkpoint .poison
  | .checkpoint (.freeze _ _) | .checkpoint (.topUp _) => []
  | .application (.createConfiguration _ _) => []
  | .application (.bookRegistration _) => []
  | .application (.foldRegistration _ _) => []
  | .application (.returnRegistration _) => []
  | .application (.foldTermination _ _ _) => []
  | .application (.bookTermination _ _ _ _) => []
  | .publishScript | .commitmentOpen | .commitmentReveal | .commitmentSweep
  | .attestationMint | .attestationBurn => []

/-! ## The two statements -/

/-- **Nothing beside the step**: no certificate, no proposal, no vote, and no withdrawal but
those the step needs. -/
def NothingBesideTheStep (v : Observers) (step : SignedStep) (b : BesideOutputs) : Prop :=
  b.certificates = [] ∧ b.proposals = [] ∧ b.votes = [] ∧
  ∀ w ∈ b.withdrawals, w ∈ neededWithdrawals v step

def nothingBesideTheStepB (v : Observers) (step : SignedStep) (b : BesideOutputs) : Bool :=
  b.certificates.isEmpty && b.proposals.isEmpty && b.votes.isEmpty &&
  b.withdrawals.all fun w => decide (w ∈ neededWithdrawals v step)

/-- The Bool mirror of `NothingBesideTheStep` agrees with it. -/
theorem nothingBesideTheStepB_iff (v : Observers) (step : SignedStep) (b : BesideOutputs) :
    nothingBesideTheStepB v step b = true ↔ NothingBesideTheStep v step b := by
  unfold nothingBesideTheStepB NothingBesideTheStep
  simp only [Bool.and_eq_true, List.isEmpty_iff, List.all_eq_true, decide_eq_true_eq, and_assoc]

/-- **The collateral comes back to whoever paid it**: a collateral return is at the full address of
every collateral input, and there is at least one: when nobody paid, no return can go to whoever
paid. Collateral of two owners admits no return. -/
def CollateralReturnsToItsOwner (b : BesideOutputs) : Prop :=
  ∀ back ∈ b.collateralReturn,
    b.collateralInputs ≠ [] ∧ ∀ paid ∈ b.collateralInputs, back.address = paid.address

def collateralReturnsToItsOwnerB (b : BesideOutputs) : Bool :=
  match b.collateralReturn with
  | some back =>
    !b.collateralInputs.isEmpty && b.collateralInputs.all fun paid => back.address == paid.address
  | none => true

/-- The Bool mirror of `CollateralReturnsToItsOwner` agrees with it. -/
theorem collateralReturnsToItsOwnerB_iff (b : BesideOutputs) :
    collateralReturnsToItsOwnerB b = true ↔ CollateralReturnsToItsOwner b := by
  unfold collateralReturnsToItsOwnerB CollateralReturnsToItsOwner
  cases b.collateralReturn <;> simp

instance (v : Observers) (step : SignedStep) (b : BesideOutputs) :
    Decidable (NothingBesideTheStep v step b) :=
  decidable_of_iff _ (nothingBesideTheStepB_iff v step b)

instance (b : BesideOutputs) : Decidable (CollateralReturnsToItsOwner b) :=
  decidable_of_iff _ (collateralReturnsToItsOwnerB_iff b)

/-! ## The signer's acceptance, completed

`accepts` is any acceptance of `Signer/Acceptance.lean`, unchanged: the signer signs when it holds
and the two statements hold of the rest of the same transaction. -/

/-- What the signer accepts of the whole transaction: `accepts` and `step` are the caller's (see the
head of this module). -/
def SignsWhole (accepts : Prop) (script : Nat → Bool) (v : Observers) (step : SignedStep)
    (o : Observation) (b : BesideOutputs) : Prop :=
  accepts ∧ SameTransaction script o b ∧ NothingBesideTheStep v step b ∧
    CollateralReturnsToItsOwner b

/-! ## What this buys -/

/-- The lovelace the certificates and the proposals take as deposits. -/
def depositsTaken (b : BesideOutputs) : Nat :=
  (b.certificates.map (·.deposit)).sum + (b.proposals.map (·.deposit)).sum

/-- The lovelace the withdrawals bring. -/
def withdrawn (b : BesideOutputs) : Nat := (b.withdrawals.map (·.lovelace)).sum

/-- The chain's balance of a transaction whose scripts pass: the inputs and the withdrawals pay the
outputs, the fee, the donation and the deposits. -/
def WholeBalance (o : Observation) (b : BesideOutputs) (fee : Nat) : Prop :=
  (o.inputs.map (·.lovelace)).sum + withdrawn b =
    (o.outputs.map (·.lovelace)).sum + fee + o.donation + depositsTaken b

/-- Every withdrawal a step needs is of no lovelace. -/
theorem needed_withdrawals_are_empty (v : Observers) (step : SignedStep) :
    ∀ w ∈ neededWithdrawals v step, w.lovelace = 0 := by
  intro w hw
  unfold neededWithdrawals at hw
  split at hw <;> simp at hw
  rcases hw with rfl | rfl <;> rfl

/-- **No money moves outside the inputs and the outputs.** A transaction with nothing beside its
step takes no deposit and brings no reward, so the chain's balance is the one the model's
statements are read with (`Singular`'s `observedBalance`): what they say the payer keeps is what
the payer keeps on the chain. -/
theorem nothing_beside_leaves_the_models_balance (v : Observers) (step : SignedStep)
    (o : Observation) (b : BesideOutputs) (fee : Nat) (clean : NothingBesideTheStep v step b)
    (balance : WholeBalance o b fee) :
    depositsTaken b = 0 ∧ withdrawn b = 0 ∧
      observedBalance o.inputs o.outputs fee o.donation = true := by
  obtain ⟨hc, hp, _, hw⟩ := clean
  have none : depositsTaken b = 0 := by simp [depositsTaken, hc, hp]
  have dry : withdrawn b = 0 := by
    unfold withdrawn
    have : b.withdrawals.map (·.lovelace) = b.withdrawals.map fun _ => 0 :=
      List.map_congr_left fun w h => needed_withdrawals_are_empty v step w (hw w h)
    rw [this, List.map_const', List.sum_replicate_nat, Nat.mul_zero]
  refine ⟨none, dry, ?_⟩
  unfold WholeBalance at balance
  rw [none, dry] at balance
  simpa [observedBalance] using balance

/-- What a failed script gives up: the collateral that does not come back. -/
def collateralGivenUp (b : BesideOutputs) : Nat :=
  (b.collateralInputs.map (·.lovelace)).sum - ((b.collateralReturn.map (·.lovelace)).getD 0)

/-- **Whose the collateral return is.** When all the collateral is the payer's, what comes back is at
the payer's address. The statement says who receives the return; it is no
balance of a failed transaction and does not say how much is given up. -/
theorem the_collateral_return_is_the_payers (b : BesideOutputs) (payer : Address)
    (posted : ∀ paid ∈ b.collateralInputs, returnsTo payer paid = true)
    (owned : CollateralReturnsToItsOwner b) :
    ∀ back ∈ b.collateralReturn, returnsTo payer back = true := by
  intro back hb
  obtain ⟨some_, all_⟩ := owned back hb
  obtain ⟨paid, hp⟩ := List.exists_mem_of_ne_nil _ some_
  have same := all_ paid hp
  have mine := posted paid hp
  simp only [returnsTo, beq_iff_eq] at mine ⊢
  exact same.trans mine

end CardanoKeri.Signer
