import CardanoKeri.Signer.ShapeRun

/-! # Protection

What the signer's acceptance guarantees, for every step. A transaction the signer accepts, on a
ledger that balances its lovelace and its tokens:

1. places outside the payer's hands only what the step places, **with exactly the amount the step
   places**: every output that does not return to the payer is one the step places, holding the
   lovelace the step fixes for it (a booked request its `requestLovelace`, a checkpoint successor
   what its state holds, a payment exactly what the flow owes, a refund exactly what the return
   owes), not at least that;
2. leaves the payer exactly the rest: what the payer's outputs hold, in lovelace and in every
   token, is what the inputs and the mint hold less the fee, exactly the dues the step owes the
   treasury (the donation) and what the outputs that leave hold Because each of those holds exactly the step's amount, the payer receives
   exactly what the step does not place;
3. runs only the deployment's scripts: every minting policy, invoked script and spent script
   output belongs to the deployment.

Each statement has the same three parts. The first and the third are the two statements
themselves; the second is what they buy together with the balance. -/

set_option autoImplicit false

namespace CardanoKeri.Signer

open Singular SingularApplicationHeld
open CardanoKeri.Application CardanoKeri.Application.Custody CardanoKeri.Checkpoint

/-- What a list of outputs holds, in lovelace. -/
def lovelaceOf (outputs : List ObservedOutput) : Nat := (outputs.map (·.lovelace)).sum

/-- What a list of outputs holds of one token. -/
def quantityOf (outputs : List ObservedOutput) (asset : TokenId) : Nat :=
  (outputs.map (quantity · asset)).sum

/-- The outputs that return to the payer. -/
def toPayer (payer : Address) (o : Observation) : List ObservedOutput :=
  o.outputs.filter (returnsTo payer)

/-- The outputs that do not: what leaves the payer's hands. -/
def placedAway (payer : Address) (o : Observation) : List ObservedOutput :=
  o.outputs.filter fun x => !returnsTo payer x

/-- **The payer receives everything the step does not place, in lovelace.** The payer's outputs
hold what the inputs hold less the fee, exactly the step's dues and the outputs that leave. -/
def PayerKeepsTheRest (payer : Address) (o : Observation) (fee dues : Nat) : Prop :=
  lovelaceOf (o.inputs) = lovelaceOf (toPayer payer o) + lovelaceOf (placedAway payer o) +
    fee + dues

/-- The same, in every token: the payer's outputs hold what the inputs and the mint hold less
what leaves. -/
def PayerKeepsTheTokens (payer : Address) (o : Observation) : Prop :=
  ∀ asset : TokenId,
    Int.ofNat (quantityOf (toPayer payer o) asset) =
      Int.ofNat (quantityOf o.inputs asset) + SingularApplicationHeld.Assets.mintQty o.assets asset -
        Int.ofNat (quantityOf (placedAway payer o) asset)

/-- Every token is conserved by the transaction: what the inputs and the mint hold is what the
outputs hold. -/
def TokensBalanced (o : Observation) : Prop :=
  ∀ asset : TokenId,
    Int.ofNat (quantityOf o.inputs asset) + SingularApplicationHeld.Assets.mintQty o.assets asset =
      Int.ofNat (quantityOf o.outputs asset)

/-- The tokens the transaction names, in its inputs, its outputs or its mint. -/
def namedTokens (o : Observation) : List TokenId :=
  ((o.inputs ++ o.outputs).flatMap fun x => x.assets.map (·.1)) ++ o.assets.mint.map (·.1)

def tokensBalancedB (o : Observation) : Bool :=
  (namedTokens o).all fun asset =>
    Int.ofNat (quantityOf o.inputs asset) + SingularApplicationHeld.Assets.mintQty o.assets asset ==
      Int.ofNat (quantityOf o.outputs asset)

theorem sum_split {α : Type} (f : α → Nat) (p : α → Bool) (l : List α) :
    (l.map f).sum = ((l.filter p).map f).sum + ((l.filter fun x => !p x).map f).sum := by
  induction l with
  | nil => simp
  | cons a l ih =>
    cases h : p a <;> simp [List.filter, h, ih] <;> omega

theorem sum_zero (l : List Nat) (h : ∀ n ∈ l, n = 0) : l.sum = 0 := by
  induction l with
  | nil => rfl
  | cons a l ih =>
    simp [h a (List.mem_cons_self ..), ih fun n hn => h n (List.mem_cons_of_mem _ hn)]

theorem quantity_eq_zero {x : ObservedOutput} {asset : TokenId}
    (h : ∀ e ∈ x.assets, e.1 ≠ asset) : quantity x asset = 0 := by
  unfold quantity
  have : x.assets.filter (fun entry => entry.1 == asset) = [] :=
    List.filter_eq_nil_iff.mpr fun e he => by simpa using h e he
  simp [this]

theorem mintQty_eq_zero {v : SingularApplicationHeld.Assets.TxView} {asset : TokenId}
    (h : ∀ e ∈ v.mint, e.1 ≠ asset) : SingularApplicationHeld.Assets.mintQty v asset = 0 := by
  unfold SingularApplicationHeld.Assets.mintQty
  have : v.mint.filter (fun entry => entry.1 == asset) = [] :=
    List.filter_eq_nil_iff.mpr fun e he => by simpa using h e he
  simp [this]

/-- The Bool mirror of `TokensBalanced` agrees with it. -/
theorem tokensBalancedB_iff (o : Observation) : tokensBalancedB o = true ↔ TokensBalanced o := by
  unfold tokensBalancedB TokensBalanced
  simp only [List.all_eq_true, beq_iff_eq]
  constructor
  · intro h asset
    by_cases hn : asset ∈ namedTokens o
    · exact h asset hn
    · have hin : ∀ x ∈ o.inputs, ∀ e ∈ x.assets, e.1 ≠ asset := by
        intro x hx e he heq
        exact hn (by
          unfold namedTokens
          simp only [List.mem_append, List.mem_flatMap, List.mem_map]
          exact Or.inl ⟨x, Or.inl hx, e, he, heq⟩)
      have hout : ∀ x ∈ o.outputs, ∀ e ∈ x.assets, e.1 ≠ asset := by
        intro x hx e he heq
        exact hn (by
          unfold namedTokens
          simp only [List.mem_append, List.mem_flatMap, List.mem_map]
          exact Or.inl ⟨x, Or.inr hx, e, he, heq⟩)
      have hmint : ∀ e ∈ o.assets.mint, e.1 ≠ asset := by
        intro e he heq
        exact hn (by
          unfold namedTokens
          simp only [List.mem_append, List.mem_flatMap, List.mem_map]
          exact Or.inr ⟨e, he, heq⟩)
      have z1 : quantityOf o.inputs asset = 0 := by
        unfold quantityOf
        apply sum_zero
        intro n hn'
        obtain ⟨x, hx, rfl⟩ := List.mem_map.mp hn'
        exact quantity_eq_zero (hin x hx)
      have z2 : quantityOf o.outputs asset = 0 := by
        unfold quantityOf
        apply sum_zero
        intro n hn'
        obtain ⟨x, hx, rfl⟩ := List.mem_map.mp hn'
        exact quantity_eq_zero (hout x hx)
      rw [z1, z2, mintQty_eq_zero hmint]
      rfl
  · intro h asset _
    exact h asset


/-- The transaction balances: its lovelace (inputs equal outputs, fee and donation) and its
tokens. -/
def balancedB (o : Observation) (fee : Nat) : Bool :=
  observedBalance o.inputs o.outputs fee o.donation && tokensBalancedB o

/-- The ledger's balance gives the split of the payer's money, in lovelace and in tokens. -/
theorem payerKeepsTheRest_of_balanced (payer : Address) (o : Observation) (fee dues : Nat)
    (donation : DonationIs dues o) (balanced : balancedB o fee = true) :
    PayerKeepsTheRest payer o fee dues ∧ PayerKeepsTheTokens payer o := by
  unfold balancedB at balanced
  unfold DonationIs at donation
  rw [Bool.and_eq_true] at balanced
  obtain ⟨hl, ht⟩ := balanced
  have hl' : lovelaceOf o.inputs = lovelaceOf o.outputs + fee + o.donation := by
    unfold observedBalance at hl
    simpa [lovelaceOf] using hl
  constructor
  · have split := sum_split (fun x : ObservedOutput => x.lovelace) (returnsTo payer) o.outputs
    unfold PayerKeepsTheRest toPayer placedAway
    unfold lovelaceOf at *
    omega
  · intro asset
    have h := (tokensBalancedB_iff o).mp ht asset
    have s := sum_split (fun x : ObservedOutput => quantity x asset) (returnsTo payer) o.outputs
    unfold toPayer placedAway
    unfold quantityOf at *
    simp only [Int.ofNat_eq_natCast] at *
    omega

/-- **Protection, application steps.** If the signer accepts an application transaction on a
balanced ledger, then every output that leaves the payer is placed by an action of the step
holding exactly the amount the action places, or is a refund; refunds to an address that is
not the payer's (`owedToPayer`) are exactly what is owed; the payer keeps exactly the rest; and only the deployment's scripts run. -/
theorem application_protection (i : Interpretation) (env : Application.Env)
    (rp : CardanoKeri.Registry.Params) (cp : CardanoKeri.Checkpoint.Params)
    (release : PublishedRelease) (genesis : GenesisAmounts) (d : Scripts) (script : Nat → Bool)
    (payer : Address) (o : Observation) (fee : Nat) (balanced : balancedB o fee = true)
    (accepts : ApplicationSignerAccepts i env rp cp release genesis d script payer o) :
    (∀ index x, o.outputs[index]? = some x → returnsTo payer x = false →
      (∃ a ∈ o.actions, ∃ amount, placement i release genesis o index x a = some amount ∧
        x.lovelace = amount) ∨ isRefund i release o x = true) ∧
    (∀ entry ∈ requiredReturns i release o, owedToPayer i payer entry.2.1 = false →
      paidNaming i o.outputs entry.2.1 entry.1 = owedNaming (requiredReturns i release o) entry.1) ∧
    PayerKeepsTheRest payer o fee (requiredTreasury i release o) ∧ PayerKeepsTheTokens payer o ∧
    OnlyDeploymentScripts d script o := by
  obtain ⟨⟨_, ⟨hp1, hp2, hd⟩, hs⟩, _⟩ := accepts
  obtain ⟨k, k'⟩ := payerKeepsTheRest_of_balanced payer o fee _ hd balanced
  refine ⟨?_, hp2, k, k', hs⟩
  intro index x hx hret
  rcases hp1 index x hx with h | h | h
  · rw [h] at hret
    exact absurd hret (by simp)
  · left
    obtain ⟨a, ha, hpl⟩ := List.any_eq_true.mp h
    exact ⟨a, ha, x.lovelace, beq_iff_eq.mp hpl, rfl⟩
  · exact Or.inr h

/-- If erasing one occurrence of each payment leaves nothing, every entry was one of the payments. -/
theorem erase_foldl_nil {α : Type} [BEq α] [LawfulBEq α] (qs : List α) :
    ∀ (rest : List (Option α)), qs.foldl (fun rest q => rest.erase (some q)) rest = [] →
      ∀ e ∈ rest, ∃ q ∈ qs, e = some q := by
  induction qs with
  | nil =>
    intro rest h e he
    simp at h
    simp [h] at he
  | cons q qs ih =>
    intro rest h e he
    by_cases eq : e = some q
    · exact ⟨q, List.mem_cons_self .., eq⟩
    · have : e ∈ rest.erase (some q) := (List.mem_erase_of_ne eq).mpr he
      obtain ⟨q', hq', e'⟩ := ih (rest.erase (some q)) h e this
      exact ⟨q', List.mem_cons_of_mem _ hq', e'⟩

/-- **Protection, checkpoint steps.** If the signer accepts a checkpoint spend on a balanced
ledger, then there is at most one successor, and every output that leaves the payer is that
successor holding exactly what its state holds, or exactly one payment of the step's flow, each
payment of the flow accounting for one output, of exactly its amount; the payer keeps exactly the
rest; and only the deployment's scripts run. -/
theorem checkpoint_protection (i : Interpretation) (rp : CardanoKeri.Registry.Params)
    (p : Checkpoint.Params) (env : SystemEnv)
    (token : TokenId) (aid : AID) {w w' : CandidateWorld} (tx : Transaction w w') (s : Sys)
    (old out : ObservedOutput) (action : Checkpoint.Action) (now : Slot) (flow : Flow)
    (state : Checkpoint.State) (release : PublishedRelease) (d : Scripts) (script : Nat → Bool)
    (payer : Address) (fee : Nat) (balanced : balancedB tx.observation fee = true)
    (accepts : CheckpointSignerAccepts i rp p env token aid tx s old out action now flow state
      release d script payer) :
    (tx.observation.outputs.filter
      (successor (releaseTerms i rp p) release token aid old state)).length ≤ 1 ∧
    (∀ x ∈ tx.observation.outputs, returnsTo payer x = false →
      (successor (releaseTerms i rp p) release token aid old state x = true ∧
        x.lovelace = state.heldValue ((releaseTerms i rp p).economicsOf release).checkpoint
          ((releaseTerms i rp p).economicsOf release).registry) ∨
      ∃ q ∈ flowPayments flow, paymentOf (releaseTerms i rp p) old.reference x = some q ∧
        x.lovelace = q.2) ∧
    PayerKeepsTheRest payer tx.observation fee (flowDonation flow) ∧
    PayerKeepsTheTokens payer tx.observation ∧
    OnlyDeploymentScripts d script tx.observation := by
  obtain ⟨_, ⟨hone, hnone, hd⟩, hs⟩ := accepts
  obtain ⟨k, k'⟩ := payerKeepsTheRest_of_balanced payer tx.observation fee _ hd balanced
  refine ⟨hone, ?_, k, k', hs⟩
  intro x hx hret
  by_cases hsucc : successor (releaseTerms i rp p) release token aid old state x = true
  · left
    refine ⟨hsucc, ?_⟩
    unfold successor at hsucc
    simp only [Bool.and_eq_true, beq_iff_eq] at hsucc
    exact hsucc.2
  · right
    have hmem : paymentOf (releaseTerms i rp p) old.reference x ∈
        (tx.observation.outputs.filter fun x => !returnsTo payer x &&
          !successor (releaseTerms i rp p) release token aid old state x).map
          (paymentOf (releaseTerms i rp p) old.reference) :=
      List.mem_map.mpr ⟨x, List.mem_filter.mpr ⟨hx, by simp [hret, hsucc]⟩, rfl⟩
    obtain ⟨q, hq, e⟩ := erase_foldl_nil (flowPayments flow) _ hnone _ hmem
    refine ⟨q, hq, e, ?_⟩
    unfold paymentOf at e
    split at e
    · simp at e
      obtain ⟨a, _, rfl⟩ := e
      rfl
    · simp at e

/-- **Protection, steps with a declared shape.** If every output either returns to the payer or
is one the step places, the payer keeps exactly the rest. Stated once for the commitment and
attestation steps, whose acceptance is a conjunction around `NothingButPaymentsOf`. -/
theorem placed_protection (placed : ObservedOutput → Bool) (payer : Address) (o : Observation)
    (fee : Nat) (balanced : balancedB o fee = true)
    (payments : NothingButPaymentsOf placed payer o) :
    (∀ x ∈ placedAway payer o, placed x = true) ∧ PayerKeepsTheRest payer o fee 0 ∧
      PayerKeepsTheTokens payer o := by
  obtain ⟨hout, hd⟩ := payments
  obtain ⟨k, k'⟩ := payerKeepsTheRest_of_balanced payer o fee 0 hd balanced
  refine ⟨fun x hx => ?_, k, k'⟩
  obtain ⟨hm, hn⟩ := List.mem_filter.mp hx
  rcases hout x hm with h | h
  · rw [h] at hn
    exact absurd hn (by simp)
  · exact h

/-- **Protection, opening a commitment.** The only output that leaves the payer is the one
commitment output, holding exactly the marker and the deposit. Whom it names is not asked here
(`Signer/CommitmentPayee.lean`): the signer's whole acceptance implies this one. -/
theorem commitmentOpen_protection (t : CommitmentTerms) (d : Scripts) (script : Nat → Bool)
    (payer : Address) (seed : OutRef) (o : Observation) (fee : Nat)
    (balanced : balancedB o fee = true)
    (accepts : CommitmentOpenPaymentsAccepted t d script payer seed o) :
    (∀ x ∈ placedAway payer o, ∃ facts, t.decode x.datum = some facts ∧
      placedCommitment t facts x = true) ∧
    PayerKeepsTheRest payer o fee 0 ∧ PayerKeepsTheTokens payer o ∧
    OnlyDeploymentScripts d script o := by
  obtain ⟨_, hp, hs⟩ := accepts
  obtain ⟨hplaced, k, k'⟩ := placed_protection _ payer o fee balanced hp
  refine ⟨fun x hx => ?_, k, k', hs⟩
  have h := hplaced x hx
  cases hd : t.decode x.datum with
  | none => simp [hd] at h
  | some facts =>
    simp only [hd] at h
    exact ⟨facts, rfl, h⟩

/-- **Protection, revealing a commitment.** The only output that leaves the payer is the exact
payout. -/
theorem commitmentReveal_protection (t : CommitmentTerms) (d : Scripts) (script : Nat → Bool)
    (payer : Address) (own : OutRef) (index : Nat) (o : Observation) (fee : Nat)
    (balanced : balancedB o fee = true)
    (accepts : CommitmentRevealSignerAccepts t d script payer own index o) :
    (∀ x ∈ placedAway payer o, placedPayout t payer.paymentCredential x = true) ∧
    PayerKeepsTheRest payer o fee 0 ∧ PayerKeepsTheTokens payer o ∧
    OnlyDeploymentScripts d script o := by
  obtain ⟨_, hp, hs⟩ := accepts
  obtain ⟨hplaced, k, k'⟩ := placed_protection _ payer o fee balanced hp
  exact ⟨hplaced, k, k', hs⟩

/-- **Protection, sweeping a commitment.** The only output that leaves the payer is the exact
payout. -/
theorem commitmentSweep_protection (t : CommitmentTerms) (d : Scripts) (script : Nat → Bool)
    (payer : Address) (own : OutRef) (index : Nat) (o : Observation) (fee : Nat)
    (balanced : balancedB o fee = true)
    (accepts : CommitmentSweepSignerAccepts t d script payer own index o) :
    (∀ x ∈ placedAway payer o, placedPayout t payer.paymentCredential x = true) ∧
    PayerKeepsTheRest payer o fee 0 ∧ PayerKeepsTheTokens payer o ∧
    OnlyDeploymentScripts d script o := by
  obtain ⟨_, hp, hs⟩ := accepts
  obtain ⟨hplaced, k, k'⟩ := placed_protection _ payer o fee balanced hp
  exact ⟨hplaced, k, k', hs⟩

/-- **Protection, minting an attestation.** Nothing leaves the payer: the attestation and the
change all return to the payer. -/
theorem attestationMint_protection (t : AttestationTerms) (d : Scripts) (script : Nat → Bool)
    (payer : Address) (o : Observation) (fee : Nat) (balanced : balancedB o fee = true)
    (accepts : AttestationMintSignerAccepts t d script payer o) :
    placedAway payer o = [] ∧ PayerKeepsTheRest payer o fee 0 ∧ PayerKeepsTheTokens payer o ∧
    OnlyDeploymentScripts d script o := by
  obtain ⟨_, hp, hs⟩ := accepts
  obtain ⟨hplaced, k, k'⟩ := placed_protection _ payer o fee balanced hp
  refine ⟨?_, k, k', hs⟩
  cases hl : placedAway payer o with
  | nil => rfl
  | cons x rest =>
    have := hplaced x (by rw [hl]; exact List.mem_cons_self ..)
    simp [placesNothing] at this

/-- **Protection, burning an attestation.** Nothing leaves the payer, and the one attestation the
signer chose is the only asset burnt: the payer keeps every other token it held. -/
theorem attestationBurn_protection (t : AttestationTerms) (d : Scripts) (script : Nat → Bool)
    (payer : Address) (chosen : Nat) (o : Observation) (fee : Nat)
    (balanced : balancedB o fee = true)
    (accepts : AttestationBurnSignerAccepts t d script payer chosen o) :
    placedAway payer o = [] ∧ o.assets.mint = [(⟨t.policy, chosen⟩, -1)] ∧
    PayerKeepsTheRest payer o fee 0 ∧ PayerKeepsTheTokens payer o ∧
    OnlyDeploymentScripts d script o := by
  obtain ⟨_, hb, hp, hs⟩ := accepts
  obtain ⟨hplaced, k, k'⟩ := placed_protection _ payer o fee balanced hp
  refine ⟨?_, hb, k, k', hs⟩
  cases hl : placedAway payer o with
  | nil => rfl
  | cons x rest =>
    have := hplaced x (by rw [hl]; exact List.mem_cons_self ..)
    simp [placesNothing] at this

end CardanoKeri.Signer
