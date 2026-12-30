import CardanoKeri.Signer.Shapes
import CardanoKeri.ApplicationCustodyExample

/-! # The signer's acceptance

The signer signs a transaction only when three things hold together: the step itself accepts it,
nothing but the step's payments leaves the payer's hands, and only the deployment's scripts run.
These are checks on the signer's side. No step's own acceptance changes and no validator
changes: every definition below is a conjunction around an acceptance that already exists, or
around the declared shape of `Signer/Shapes.lean`.

| step | the step's own acceptance |
|---|---|
| application steps (create configuration, book registration, fold, return, book termination, terminating fold) | `Application.accepted` |
| checkpoint register | the registry fold, so `Application.accepted` of the fold |
| checkpoint rotate (keep and deposit), freeze, top-up and convict | `SpendAccepted`, the premises of the custody history's `CarrierHistory.spend` |
| commitment open, reveal, sweep | the declared shapes `commitmentOpenAccepts`, `commitmentRevealAccepts`, `commitmentSweepAccepts` |
| attestation mint and burn | the declared shapes `attestationMintAccepts`, `attestationBurnAccepts` |

The application steps carry one more statement of the signer's own, `BookingsRefundSigner`: a booking
the signer accepts names the signer's own address as the refund address. The validators accept any.

The burn of an attestation carries one more statement of the signer's own, `BurnsOnlyChosen`:
the validator accepts any all-negative mint under its policy, and the signer's step is to burn
the attestation it chose. -/

set_option autoImplicit false

namespace CardanoKeri.Signer

open Singular SingularApplicationHeld
open CardanoKeri.Application CardanoKeri.Application.Custody
open CardanoKeri.Checkpoint CardanoKeri.Checkpoint.Examples

/-! ## Application steps (and the checkpoint's register, which is the registry fold) -/

/-- The signer's acceptance of an application transaction without what a booking must name: the step
accepts it, nothing but the step's payments leaves the payer, and only the deployment's scripts run. -/
def ApplicationPaymentsAccepted (i : Interpretation) (env : Application.Env) (rp : CardanoKeri.Registry.Params)
    (cp : CardanoKeri.Checkpoint.Params) (release : PublishedRelease) (genesis : GenesisAmounts)
    (d : Scripts)
    (script : Nat → Bool) (payer : Address) (o : Observation) : Prop :=
  accepted i env rp cp release o = true ∧ NothingButPayments i release genesis payer o ∧
    OnlyDeploymentScripts d script o

def applicationPaymentsAcceptedB (i : Interpretation) (env : Application.Env) (rp : CardanoKeri.Registry.Params)
    (cp : CardanoKeri.Checkpoint.Params) (release : PublishedRelease) (genesis : GenesisAmounts)
    (d : Scripts)
    (script : Nat → Bool) (payer : Address) (o : Observation) : Bool :=
  accepted i env rp cp release o && nothingButPaymentsB i release genesis payer o &&
    onlyDeploymentScriptsB d script o

/-- The Bool mirror of `ApplicationPaymentsAccepted` agrees with it. -/
theorem applicationPaymentsAcceptedB_iff (i : Interpretation) (env : Application.Env)
    (rp : CardanoKeri.Registry.Params) (cp : CardanoKeri.Checkpoint.Params)
    (release : PublishedRelease) (genesis : GenesisAmounts) (d : Scripts)
    (script : Nat → Bool) (payer : Address) (o : Observation) :
    applicationPaymentsAcceptedB i env rp cp release genesis d script payer o = true ↔
      ApplicationPaymentsAccepted i env rp cp release genesis d script payer o := by
  unfold applicationPaymentsAcceptedB ApplicationPaymentsAccepted
  rw [Bool.and_eq_true, Bool.and_eq_true, nothingButPaymentsB_iff, onlyDeploymentScriptsB_iff, and_assoc]

/-- **A booking the signer accepts names the signer's own address, the whole of it, as the refund
address.** Money a booking gets back returns to the address the request names, so every request the
transaction books names the payer's. A termination booking names no refund address. -/
def BookingsRefundSigner (i : Interpretation) (payer : Address) (o : Observation) : Prop :=
  ∀ index output data, Application.Action.bookRegistration index ∈ o.actions →
    o.outputs[index]? = some output → decoded i.decode output = some (.registration data) →
    i.addressOf data.refundAddress = payer

/-- What `BookingsRefundSigner` asks of one action. -/
def bookingRefundsSignerB (i : Interpretation) (payer : Address) (o : Observation) :
    Application.Action → Bool
  | .bookRegistration index => match o.outputs[index]? with
    | some output => match decoded i.decode output with
      | some (.registration data) => i.addressOf data.refundAddress == payer
      | _ => true
    | none => true
  | _ => true

def bookingsRefundSignerB (i : Interpretation) (payer : Address) (o : Observation) : Bool :=
  o.actions.all (bookingRefundsSignerB i payer o)

/-- The Bool mirror of `BookingsRefundSigner` agrees with it. -/
theorem bookingsRefundSignerB_iff (i : Interpretation) (payer : Address) (o : Observation) :
    bookingsRefundSignerB i payer o = true ↔ BookingsRefundSigner i payer o := by
  unfold bookingsRefundSignerB BookingsRefundSigner
  rw [List.all_eq_true]
  constructor
  · intro all index output data booked here reads
    have one := all _ booked
    simpa only [bookingRefundsSignerB, here, reads, beq_iff_eq] using one
  · intro each a member
    unfold bookingRefundsSignerB
    split
    · rename_i index
      split
      · rename_i output here
        split
        · rename_i data reads
          exact beq_iff_eq.mpr (each index output data member here reads)
        · rfl
      · rfl
    · rfl

/-- The signer accepts an application transaction. -/
def ApplicationSignerAccepts (i : Interpretation) (env : Application.Env) (rp : CardanoKeri.Registry.Params)
    (cp : CardanoKeri.Checkpoint.Params) (release : PublishedRelease) (genesis : GenesisAmounts)
    (d : Scripts)
    (script : Nat → Bool) (payer : Address) (o : Observation) : Prop :=
  ApplicationPaymentsAccepted i env rp cp release genesis d script payer o ∧
    BookingsRefundSigner i payer o

def applicationSignerAcceptsB (i : Interpretation) (env : Application.Env) (rp : CardanoKeri.Registry.Params)
    (cp : CardanoKeri.Checkpoint.Params) (release : PublishedRelease) (genesis : GenesisAmounts)
    (d : Scripts)
    (script : Nat → Bool) (payer : Address) (o : Observation) : Bool :=
  applicationPaymentsAcceptedB i env rp cp release genesis d script payer o &&
    bookingsRefundSignerB i payer o

/-- The Bool mirror of `ApplicationSignerAccepts` agrees with it. -/
theorem applicationSignerAcceptsB_iff (i : Interpretation) (env : Application.Env)
    (rp : CardanoKeri.Registry.Params) (cp : CardanoKeri.Checkpoint.Params)
    (release : PublishedRelease) (genesis : GenesisAmounts) (d : Scripts)
    (script : Nat → Bool) (payer : Address) (o : Observation) :
    applicationSignerAcceptsB i env rp cp release genesis d script payer o = true ↔
      ApplicationSignerAccepts i env rp cp release genesis d script payer o := by
  unfold applicationSignerAcceptsB ApplicationSignerAccepts
  rw [Bool.and_eq_true, applicationPaymentsAcceptedB_iff, bookingsRefundSignerB_iff]

/-! ## Checkpoint steps

The checkpoint model has a successor state and a money flow, and no transaction. The only
relation between a checkpoint step and a ledger transaction is the custody history's
`CarrierHistory.spend`. `SpendAccepted` is exactly the premises of that constructor. It names the
spent checkpoint, the successor output and, for rotation, freeze and conviction, the whole mint
field as the attestation read sees it. It constrains no other output, no other input and no
script run: that is what the two statements add. -/

/-- A checkpoint row is a journey of one release. `releaseTerms i rp p` is the interpretation `i` with
the terms of the registry `rp` and of the checkpoint `p`: the economics every checkpoint amount is
read from are those of the release being checked, not an example's. -/
def releaseTerms (i : Interpretation) (rp : CardanoKeri.Registry.Params) (p : Checkpoint.Params) :
    Interpretation :=
  { i with economicsOf := fun _ => ⟨rp, p⟩ }

/-- The premises of `CarrierHistory.spend`, for one transaction. -/
def SpendAccepted (i : Interpretation) (rp : CardanoKeri.Registry.Params) (p : Checkpoint.Params) (env : SystemEnv)
    (token : TokenId) (aid : AID) {w w' : CandidateWorld} (tx : Transaction w w') (s : Sys)
    (old out : ObservedOutput) (action : Checkpoint.Action) (now : Slot) (flow : Flow)
    (state : Checkpoint.State) : Prop :=
  namedInput tx.observation old.reference = some old ∧
  (tx.creates out ∧
    AdvanceCorrespondence (env aid) action (s.states aid) old tx.observation out.reference.index ∧
    ∀ key, state = .checkpointConvicted key →
      ((env aid).convictionSpend key.epoch key.sn).map Registry.Conviction.output =
        some out.reference ∧
      (env aid).convictionReads.corresponds old.reference out.reference old.credential
        tx.observation.assets) ∧
  Carries (releaseTerms i rp p) token aid out state ∧
  (∀ refund pool, action ≠ .register refund pool) ∧
  Step p (env aid) action now (s.states aid) flow state ∧
  s.revealOpen aid action ∧
  (s.localWriter (env aid) aid action).isSome = true ∧
  FlowPaid i tx.observation.outputs old.reference flow ∧
  (action.realizedBySpend = true → (∀ amount, action ≠ .topUp amount) → SuccessorAtScript old out) ∧
  (action.realizedBySpend = true →
    ∃ origin, s.origins aid = some origin ∧
      SuccessorHoldsItsState p origin.parameters token state out) ∧
  (action.realizedBySpend = true → ∃ d, i.deployedAt old.credential = some d) ∧
  (action.realizedBySpend = true → old.stakingCredential = none) ∧
  (action.realizedBySpend = true → SingularApplicationHeld.Assets.mintQty tx.observation.assets token = 0) ∧
  (∀ payee commitment, action = .convict payee commitment → Custody.tokenHolders tx.observation token = [out]) ∧
  (∀ amount, action = .topUp amount → Custody.scriptInputs tx.observation old.credential = [old]) ∧
  (∀ amount, action = .topUp amount → Custody.scriptOutputs tx.observation old.credential = [out])

/-- A flow is paid by the outputs naming its checkpoint when each of its payments' addresses is: an
address no payment names is owed nothing. The check a witness has to make is finite. -/
theorem flowPaid_of_payments {i : Interpretation} {outputs : List ObservedOutput}
    {ref : Singular.OutRef} {flow : Flow}
    (each : ∀ q ∈ Custody.flowPayments flow,
      flowOwed flow q.addr ≤ paidToAddressNaming i outputs q.addr ref) :
    FlowPaid i outputs ref flow := by
  intro address
  by_cases named : ∃ q ∈ Custody.flowPayments flow, q.addr = address
  · obtain ⟨q, hq, rfl⟩ := named
    exact each q hq
  · have none : ((Custody.flowPayments flow).filter fun q => q.addr == address) = [] := by
      apply List.filter_eq_nil_iff.mpr
      intro q hq
      simpa using fun e => named ⟨q, hq, e⟩
    simp [flowOwed, none]

/-- An accepted spend extends the carrier history: `SpendAccepted` asks for nothing less. -/
theorem SpendAccepted.extend {i rp p env token aid w w' old out action now flow state} {s : Sys}
    {tx : Transaction w w'} {edges}
    (accepted_ : SpendAccepted i rp p env token aid tx s old out action now flow state)
    (path : CarrierHistory p env (releaseTerms i rp p) token aid edges s w old) :
    ∃ s', CarrierHistory p env (releaseTerms i rp p) token aid ((s, s', out) :: edges) s' w' out := by
  obtain ⟨input, created, datum, ordinary, executed, opened, writer, paid, atScript, holdsState,
    deployed, unstaked, noMint, holder, scriptInput, scriptOutput⟩ := accepted_
  exact ⟨_, .spend path tx ⟨input, created, datum, ordinary, executed, opened, writer, rfl, paid,
    deployed, unstaked, atScript, holdsState, noMint, holder, scriptInput, scriptOutput⟩⟩

/-- The signer accepts a checkpoint spend. -/
def CheckpointSignerAccepts (i : Interpretation) (rp : CardanoKeri.Registry.Params)
    (p : Checkpoint.Params) (env : SystemEnv)
    (token : TokenId) (aid : AID) {w w' : CandidateWorld} (tx : Transaction w w') (s : Sys)
    (old out : ObservedOutput) (action : Checkpoint.Action) (now : Slot) (flow : Flow)
    (state : Checkpoint.State) (release : PublishedRelease) (d : Scripts) (script : Nat → Bool)
    (payer : Address) : Prop :=
  SpendAccepted i rp p env token aid tx s old out action now flow state ∧
  CheckpointNothingButPayments (releaseTerms i rp p) release token aid payer old flow state
    tx.observation ∧
  OnlyDeploymentScripts d script tx.observation

/-! ## Commitment steps -/

/-- The signer's acceptance of the opening of a commitment without what the commitment must name: the step
accepts it, only the one commitment output leaves the payer, and only the deployment's scripts run. -/
def CommitmentOpenPaymentsAccepted (t : CommitmentTerms) (d : Scripts) (script : Nat → Bool)
    (payer : Address) (seed : OutRef) (o : Observation) : Prop :=
  commitmentOpenAccepts t seed o = true ∧
  NothingButPaymentsOf (fun x => match t.decode x.datum with
    | some facts => placedCommitment t facts x
    | none => false) payer o ∧
  OnlyDeploymentScripts d script o

def commitmentOpenPaymentsAcceptedB (t : CommitmentTerms) (d : Scripts) (script : Nat → Bool)
    (payer : Address) (seed : OutRef) (o : Observation) : Bool :=
  commitmentOpenAccepts t seed o &&
  nothingButPaymentsOfB (fun x => match t.decode x.datum with
    | some facts => placedCommitment t facts x
    | none => false) payer o &&
  onlyDeploymentScriptsB d script o

/-- The Bool mirror of `CommitmentOpenPaymentsAccepted` agrees with it. -/
theorem commitmentOpenPaymentsAcceptedB_iff (t : CommitmentTerms) (d : Scripts)
    (script : Nat → Bool) (payer : Address) (seed : OutRef) (o : Observation) :
    commitmentOpenPaymentsAcceptedB t d script payer seed o = true ↔
      CommitmentOpenPaymentsAccepted t d script payer seed o := by
  unfold commitmentOpenPaymentsAcceptedB CommitmentOpenPaymentsAccepted
  rw [Bool.and_eq_true, Bool.and_eq_true, nothingButPaymentsOfB_iff, onlyDeploymentScriptsB_iff, and_assoc]

/-- **A commitment the signer pays for names the signer's own key.** The payout of a reveal and the reward
of a conviction go to the key a commitment names, so when an input of the transaction is under the signer's
payment credential, whatever its stake part, the commitment names that credential. A signer none of whose
inputs is spent is asked nothing. The payee is a key and has no stake part to compare. -/
def CommitmentNamesItsPayer (t : CommitmentTerms) (payer : Address) (o : Observation) : Prop :=
  (∃ x ∈ o.inputs, x.credential = payer.paymentCredential) →
    ∀ out ∈ scriptOutputs o t.policy, ∀ facts, t.decode out.datum = some facts →
      facts.payee = payer.paymentCredential

def commitmentNamesItsPayerB (t : CommitmentTerms) (payer : Address) (o : Observation) : Bool :=
  !(o.inputs.any fun x => x.credential == payer.paymentCredential) ||
    (scriptOutputs o t.policy).all fun out => match t.decode out.datum with
      | some facts => facts.payee == payer.paymentCredential
      | none => true

/-- The Bool mirror of `CommitmentNamesItsPayer` agrees with it. -/
theorem commitmentNamesItsPayerB_iff (t : CommitmentTerms) (payer : Address) (o : Observation) :
    commitmentNamesItsPayerB t payer o = true ↔ CommitmentNamesItsPayer t payer o := by
  unfold commitmentNamesItsPayerB CommitmentNamesItsPayer
  constructor
  · rintro holds ⟨x, spent, own⟩ out placed facts reads
    have pays : (o.inputs.any fun x => x.credential == payer.paymentCredential) = true :=
      List.any_eq_true.mpr ⟨x, spent, beq_iff_eq.mpr own⟩
    rw [pays, Bool.not_true, Bool.false_or, List.all_eq_true] at holds
    have one := holds out placed
    simpa only [reads, beq_iff_eq] using one
  · intro names
    cases pays : (o.inputs.any fun x => x.credential == payer.paymentCredential) with
    | false => rfl
    | true =>
      obtain ⟨x, spent, own⟩ := List.any_eq_true.mp pays
      rw [Bool.not_true, Bool.false_or, List.all_eq_true]
      intro out placed
      split
      · rename_i facts reads
        exact beq_iff_eq.mpr (names ⟨x, spent, beq_iff_eq.mp own⟩ out placed facts reads)
      · rfl

/-- The signer accepts the opening of a commitment. -/
def CommitmentOpenSignerAccepts (t : CommitmentTerms) (d : Scripts) (script : Nat → Bool)
    (payer : Address) (seed : OutRef) (o : Observation) : Prop :=
  CommitmentOpenPaymentsAccepted t d script payer seed o ∧ CommitmentNamesItsPayer t payer o

def commitmentOpenSignerAcceptsB (t : CommitmentTerms) (d : Scripts) (script : Nat → Bool)
    (payer : Address) (seed : OutRef) (o : Observation) : Bool :=
  commitmentOpenPaymentsAcceptedB t d script payer seed o && commitmentNamesItsPayerB t payer o

/-- The Bool mirror of `CommitmentOpenSignerAccepts` agrees with it. -/
theorem commitmentOpenSignerAcceptsB_iff (t : CommitmentTerms) (d : Scripts)
    (script : Nat → Bool) (payer : Address) (seed : OutRef) (o : Observation) :
    commitmentOpenSignerAcceptsB t d script payer seed o = true ↔
      CommitmentOpenSignerAccepts t d script payer seed o := by
  unfold commitmentOpenSignerAcceptsB CommitmentOpenSignerAccepts
  rw [Bool.and_eq_true, commitmentOpenPaymentsAcceptedB_iff, commitmentNamesItsPayerB_iff]

/-- The signer accepts the reveal of a commitment. The payee signs and is the payer; the step
places the payout. -/
def CommitmentRevealSignerAccepts (t : CommitmentTerms) (d : Scripts) (script : Nat → Bool)
    (payer : Address) (own : OutRef) (index : Nat) (o : Observation) : Prop :=
  commitmentRevealAccepts t own index o = true ∧
  NothingButPaymentsOf (placedPayout t payer.paymentCredential) payer o ∧
  OnlyDeploymentScripts d script o

def commitmentRevealSignerAcceptsB (t : CommitmentTerms) (d : Scripts) (script : Nat → Bool)
    (payer : Address) (own : OutRef) (index : Nat) (o : Observation) : Bool :=
  commitmentRevealAccepts t own index o &&
  nothingButPaymentsOfB (placedPayout t payer.paymentCredential) payer o &&
  onlyDeploymentScriptsB d script o

/-- The Bool mirror of `CommitmentRevealSignerAccepts` agrees with it. -/
theorem commitmentRevealSignerAcceptsB_iff (t : CommitmentTerms) (d : Scripts)
    (script : Nat → Bool) (payer : Address) (own : OutRef) (index : Nat) (o : Observation) :
    commitmentRevealSignerAcceptsB t d script payer own index o = true ↔
      CommitmentRevealSignerAccepts t d script payer own index o := by
  unfold commitmentRevealSignerAcceptsB CommitmentRevealSignerAccepts
  rw [Bool.and_eq_true, Bool.and_eq_true, nothingButPaymentsOfB_iff, onlyDeploymentScriptsB_iff, and_assoc]

/-- The signer accepts the sweep of an expired commitment. The recipient signs and is the payer;
the step places the payout. -/
def CommitmentSweepSignerAccepts (t : CommitmentTerms) (d : Scripts) (script : Nat → Bool)
    (payer : Address) (own : OutRef) (index : Nat) (o : Observation) : Prop :=
  commitmentSweepAccepts t own index payer.paymentCredential o = true ∧
  NothingButPaymentsOf (placedPayout t payer.paymentCredential) payer o ∧
  OnlyDeploymentScripts d script o

def commitmentSweepSignerAcceptsB (t : CommitmentTerms) (d : Scripts) (script : Nat → Bool)
    (payer : Address) (own : OutRef) (index : Nat) (o : Observation) : Bool :=
  commitmentSweepAccepts t own index payer.paymentCredential o &&
  nothingButPaymentsOfB (placedPayout t payer.paymentCredential) payer o &&
  onlyDeploymentScriptsB d script o

/-- The Bool mirror of `CommitmentSweepSignerAccepts` agrees with it. -/
theorem commitmentSweepSignerAcceptsB_iff (t : CommitmentTerms) (d : Scripts)
    (script : Nat → Bool) (payer : Address) (own : OutRef) (index : Nat) (o : Observation) :
    commitmentSweepSignerAcceptsB t d script payer own index o = true ↔
      CommitmentSweepSignerAccepts t d script payer own index o := by
  unfold commitmentSweepSignerAcceptsB CommitmentSweepSignerAccepts
  rw [Bool.and_eq_true, Bool.and_eq_true, nothingButPaymentsOfB_iff, onlyDeploymentScriptsB_iff, and_assoc]

/-! ## Attestation steps -/

/-- The signer accepts the mint of an attestation. The step places no output: the attestation
and the change all return to the payer. -/
def AttestationMintSignerAccepts (t : AttestationTerms) (d : Scripts) (script : Nat → Bool)
    (payer : Address) (o : Observation) : Prop :=
  attestationMintAccepts t o = true ∧ NothingButPaymentsOf placesNothing payer o ∧
    OnlyDeploymentScripts d script o

def attestationMintSignerAcceptsB (t : AttestationTerms) (d : Scripts) (script : Nat → Bool)
    (payer : Address) (o : Observation) : Bool :=
  attestationMintAccepts t o && nothingButPaymentsOfB placesNothing payer o &&
    onlyDeploymentScriptsB d script o

/-- The Bool mirror of `AttestationMintSignerAccepts` agrees with it. -/
theorem attestationMintSignerAcceptsB_iff (t : AttestationTerms) (d : Scripts)
    (script : Nat → Bool) (payer : Address) (o : Observation) :
    attestationMintSignerAcceptsB t d script payer o = true ↔
      AttestationMintSignerAccepts t d script payer o := by
  unfold attestationMintSignerAcceptsB AttestationMintSignerAccepts
  rw [Bool.and_eq_true, Bool.and_eq_true, nothingButPaymentsOfB_iff, onlyDeploymentScriptsB_iff, and_assoc]

/-- The signer accepts the burn of the attestation it chose, and of that one only. -/
def AttestationBurnSignerAccepts (t : AttestationTerms) (d : Scripts) (script : Nat → Bool)
    (payer : Address) (chosen : Nat) (o : Observation) : Prop :=
  attestationBurnAccepts t o = true ∧ BurnsOnlyChosen t chosen o ∧
    NothingButPaymentsOf placesNothing payer o ∧ OnlyDeploymentScripts d script o

def attestationBurnSignerAcceptsB (t : AttestationTerms) (d : Scripts) (script : Nat → Bool)
    (payer : Address) (chosen : Nat) (o : Observation) : Bool :=
  attestationBurnAccepts t o && burnsOnlyChosenB t chosen o &&
    nothingButPaymentsOfB placesNothing payer o && onlyDeploymentScriptsB d script o

/-- The Bool mirror of `AttestationBurnSignerAccepts` agrees with it. -/
theorem attestationBurnSignerAcceptsB_iff (t : AttestationTerms) (d : Scripts)
    (script : Nat → Bool) (payer : Address) (chosen : Nat) (o : Observation) :
    attestationBurnSignerAcceptsB t d script payer chosen o = true ↔
      AttestationBurnSignerAccepts t d script payer chosen o := by
  unfold attestationBurnSignerAcceptsB AttestationBurnSignerAccepts
  simp only [Bool.and_eq_true, burnsOnlyChosenB_iff, nothingButPaymentsOfB_iff,
    onlyDeploymentScriptsB_iff, and_assoc]

/-- Evaluate a statement about a concrete transaction through the Bool mirrors. -/
macro "signer_decide" : tactic =>
  `(tactic| first | decide | (simp only [← nothingButPaymentsB_iff, ← nothingButPaymentsOfB_iff,
      ← onlyDeploymentScriptsB_iff, ← checkpointNothingButPaymentsB_iff, ← burnsOnlyChosenB_iff,
      ← applicationSignerAcceptsB_iff, ← applicationPaymentsAcceptedB_iff,
      ← bookingsRefundSignerB_iff, ← commitmentOpenSignerAcceptsB_iff,
      ← commitmentOpenPaymentsAcceptedB_iff, ← commitmentNamesItsPayerB_iff,
      ← commitmentRevealSignerAcceptsB_iff, ← commitmentSweepSignerAcceptsB_iff,
      ← attestationMintSignerAcceptsB_iff, ← attestationBurnSignerAcceptsB_iff]; decide))

end CardanoKeri.Signer
