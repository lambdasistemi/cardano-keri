import CardanoKeri.ApplicationCustodyHistory
import SingularApplicationHeld.HistorySupplyProofs

/-! # A folded request was booked

A fold neither validates the datum a request commits nor reads the inception evidence: the booking did
both (`Application.spendRegistration`). What a fold delivers is therefore a checkpoint only because the
request it spends was booked. This module states that as a property of a transaction
(`FoldedRequestsBooked`) and derives it from the ledger's history: a request carries the approval of
what it commits, only the application's policy mints approvals, and it mints one only for a booking.

What the history gives back is a property of the payload the approval names: the datum it commits is a
checkpoint. It says nothing of the output that was booked, of when, or of the refund address: the
approval names none of these. -/

namespace CardanoKeri.Application
open Singular SingularApplicationHeld
open Custody (Transaction)

/-- Every request the transaction folds commits, as its initial datum, a checkpoint datum. This is what
the booking of the request checked (`initialStateDatum`). -/
def FoldedRequestsBooked (i : Interpretation) (o : Observation) : Prop :=
  ∀ ref index, Action.foldRegistration ref index ∈ o.actions →
    ∀ request data, namedInput o ref = some request →
      decoded i.decode request = some (.registration data) →
      (i.decodeCheckpoint data.initialDatum).isSome = true

/-- The Bool form of `FoldedRequestsBooked`, for evaluation. -/
def foldedRequestsBookedB (i : Interpretation) (o : Observation) : Bool :=
  o.actions.all fun a => match a with
    | .foldRegistration ref _ => match namedInput o ref with
      | some request => match decoded i.decode request with
        | some (.registration data) => (i.decodeCheckpoint data.initialDatum).isSome
        | _ => true
      | none => true
    | _ => true

/-- The Bool form agrees with it. -/
theorem foldedRequestsBookedB_iff (i : Interpretation) (o : Observation) :
    foldedRequestsBookedB i o = true ↔ FoldedRequestsBooked i o := by
  unfold foldedRequestsBookedB FoldedRequestsBooked
  rw [List.all_eq_true]
  constructor
  · intro h ref index member request data named reads
    have := h _ member
    simpa [named, reads] using this
  · intro h a member
    cases a <;> try rfl
    rename_i ref index
    dsimp only
    split
    · split
      · exact h ref index member _ _ ‹_› ‹_›
      · rfl
    · rfl

/-- The worlds a ledger reaches when the application's policy runs: it starts with no token of that
policy, and every transaction that mints or burns one is accepted by the application. -/
inductive ApplicationHistory (i : Interpretation) (release : PublishedRelease) :
    CandidateWorld → Prop where
  | initial (w : CandidateWorld)
      (none_ : ∀ output ∈ w.unspent, ∀ asset ∈ assetSupport [output],
        asset.policy ≠ release.applicationPolicy) : ApplicationHistory i release w
  | step {w w' : CandidateWorld} (past : ApplicationHistory i release w) (tx : Transaction w w')
      (policyRuns : (∃ entry ∈ tx.observation.assets.mint,
          entry.1.policy = release.applicationPolicy) →
        ∃ env rp cp, accepted i env rp cp release tx.observation = true) :
      ApplicationHistory i release w'

/-- **A token of the application's policy some output holds was minted by an accepted transaction.** -/
theorem held_token_was_minted (i : Interpretation) (release : PublishedRelease) {w : CandidateWorld}
    (past : ApplicationHistory i release w) {asset : TokenId}
    (own : asset.policy = release.applicationPolicy) (held : 0 < totalQuantity w.unspent asset) :
    ∃ o env rp cp, accepted i env rp cp release o = true ∧
      0 < SingularApplicationHeld.Assets.mintQty o.assets asset := by
  induction past with
  | initial w none_ =>
    have supported : asset ∈ assetSupport w.unspent := by
      apply Classical.byContradiction
      intro absent
      rw [HistoryProofs.total_absent _ _ absent] at held
      exact Nat.lt_irrefl 0 held
    obtain ⟨x, mem, inside⟩ := List.mem_flatMap.mp supported
    exact absurd own (none_ x mem asset (by simpa [assetSupport] using inside))
  | @step w w' past tx policyRuns ih =>
    by_cases before : 0 < totalQuantity w.unspent asset
    · exact ih before
    · have each := HistoryProofs.conserved_at _ _ _ tx.ledger.assetsConserved asset
      have minted : 0 < SingularApplicationHeld.Assets.mintQty tx.observation.assets asset := by
        simp only [Int.ofNat_eq_natCast] at each
        omega
      obtain ⟨q, inside, _⟩ := exists_pos_of_sum_pos minted
      obtain ⟨entry, kept, _⟩ := List.mem_map.mp inside
      obtain ⟨member, same⟩ := List.mem_filter.mp kept
      have eq := SingularApplicationHeld.Proofs.token_eq _ _ same
      obtain ⟨env, rp, cp, ok⟩ := policyRuns ⟨entry, member, by rw [eq]; exact own⟩
      exact ⟨tx.observation, env, rp, cp, ok, minted⟩

/-- **A folded request was booked.** Given a ledger history in which the application's policy runs, and
a next transaction whose actions pass the application's checks. When it folds a request. Then the
request commits a checkpoint datum: an accepted booking minted the approval the request carries, and
that approval names the datum. The approval's name is the hash of what it commits; `unique` says that
nothing else has that hash. -/
theorem folded_requests_were_booked (i : Interpretation) (release : PublishedRelease)
    {w w' : CandidateWorld} (past : ApplicationHistory i release w) (tx : Transaction w w')
    (env : Env) (rp : CardanoKeri.Registry.Params) (cp : CardanoKeri.Checkpoint.Params)
    (checked : tx.observation.actions.all (action i env rp cp release tx.observation) = true)
    (unique : ∀ request ∈ tx.observation.inputs, ∀ data : RegistrationData,
      decoded i.decode request = some (.registration data) →
      ∀ p, i.hash (i.code p) = i.hash (i.code (.registrationApproval data.registry data.key
          data.holdingAddress data.initialDatum data.deposit)) →
        p = .registrationApproval data.registry data.key data.holdingAddress data.initialDatum
          data.deposit) :
    FoldedRequestsBooked i tx.observation := by
  intro ref index folds request data named reads
  have checks := List.all_eq_true.mp checked _ folds
  simp only [action, named, reads] at checks
  have input := namedInput_mem named
  have shape : registrationShape .none i.hash i.code release request data = true := by
    unfold spendRegistration at checks
    split at checks
    · contradiction
    · simp only [Bool.and_eq_true] at checks
      exact checks.1.1.2
  have one : quantity request (registrationAsset i.hash i.code release data) = 1 := by
    simp only [registrationShape, appGuard, none_beq_flip, Bool.false_eq_true, if_false,
      Bool.and_eq_true] at shape
    exact exactAssets_single shape.1.2
  have present := tx.ledger.inputsPresent request input
  have held : 0 < totalQuantity w.unspent (registrationAsset i.hash i.code release data) := by
    have part := le_sum_of_mem' (List.mem_map_of_mem
      (f := fun output => quantity output (registrationAsset i.hash i.code release data)) present)
    unfold totalQuantity
    simp only [one] at part
    omega
  obtain ⟨o, env', rp', cp', ok, minted⟩ := held_token_was_minted i release past rfl held
  obtain ⟨at_, output, booked, member, placed, decodes, _, _, _, datum, _⟩ :=
    registration_approval_requires_inception i env' rp' cp' release o ok
      (unique request input data reads) minted
  have booking : bookRegistration i env' rp' cp' release o output = true := by
    unfold accepted at ok
    simp only [Bool.and_eq_true] at ok
    have act := List.all_eq_true.mp ok.1.1.1.2 _ member
    simp only [action, placed, Bool.and_eq_true] at act
    exact act.2
  have initial := booking_initial_state booking decodes
  rw [datum] at initial
  unfold initialStateDatum at initial
  split at initial
  · split at initial
    · rename_i d _ read _
      rw [read]; rfl
    · contradiction
  · contradiction

end CardanoKeri.Application
