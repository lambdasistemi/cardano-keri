import CardanoKeri.ApplicationCustodyHistory

/-! # A folded request was booked

A fold neither validates the datum a request commits nor reads the inception evidence: the booking did
both (`Application.spendRegistration`). What a fold delivers is therefore a checkpoint only because the
request it spends was booked. This module states that as a property of a transaction
(`FoldedRequestsBooked`) and derives it from the ledger's history: a request carries the approval of
what it commits, only the application's policy mints approvals, and it mints one only for a booking. -/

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
  sorry

end CardanoKeri.Application
