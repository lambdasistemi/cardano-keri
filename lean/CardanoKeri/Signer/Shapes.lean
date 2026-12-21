import CardanoKeri.Signer.Statements

/-! # The transaction shapes the model does not have

The accepted model gives no transaction to the commitment steps (open, reveal, sweep) or to the
freshness attestation steps (mint, burn): the commitment history keeps a checkpoint across any
transaction that leaves it unspent, and the freshness machine acts on tokens, not on
transactions. A signer's statements are about a whole transaction, so each of these steps is
given here the transaction shape the statements need.

**These shapes are assumptions the model makes, not proved facts.** Each one transcribes what
the deployed validator itself checks about the transaction, and every field cites the validator
file and line it comes from. A check the validator makes that an `Application.Observation`
cannot express is listed under *not transcribed* in the step's note, and the signer's
statements are silent about it.

Files below are under `onchain/`: `bounty` is `lib/cardano_keri/bounty_commitment.ak`,
`bounty validator` is `validators/bounty_commitment.ak`, `attestation` is
`validators/freshness_attestation.ak` and `burns` is `lib/cardano_keri/burns.ak`.

The validity interval of the observation is `[lower, upper)`: the earliest slot the transaction
can be in is `lower` and the latest is `upper - 1` (`bounty:398-422`). -/

set_option autoImplicit false

namespace CardanoKeri.Signer

open Singular SingularApplicationHeld CardanoKeri.Application

/-! ## The commitment program -/

/-- What the commitment validator reads from a commitment datum (`bounty:486-496`, the scope
`bounty:633`, `:677`, `:679`, `:711`, `:722`, the payee `:653`, `:688`). -/
structure CommitmentFacts where
  /-- The marker's asset name, derived from the opening seed (`bounty:626`). -/
  marker : Nat
  /-- The payee's key hash (`bounty:619`, `:688`). -/
  payee : Nat
  /-- The raw upper endpoint of the opening interval, stored verbatim (`bounty:633`). -/
  commitUpper : Nat
  /-- First slot of eligibility (`bounty:677`). -/
  eligibleAfter : Nat
  /-- Last slot of the commitment's life (`bounty:679`, `:711`). -/
  expiresAt : Nat
  /-- The checkpoint policy a sweep must leave untouched (`bounty:722`). -/
  checkpointPolicy : Nat
  deriving Repr, DecidableEq

/-- The applied commitment program: one script hash serves as the marker's policy and as the
credential of the commitment output (`bounty validator:1-9`). -/
structure CommitmentTerms where
  /-- The applied script hash: policy id and payment credential. -/
  policy : Nat
  /-- The exact deposit a commitment holds (`bounty:644`, `:686`, `:717`). -/
  deposit : Nat
  /-- The marker name derived from the opening seed (`bounty:243`, used at `:626`). -/
  markerOf : OutRef → Nat
  /-- The inline commitment datum an output carries, if it carries one (`bounty:486-496`). -/
  decode : OutputDatum → Option CommitmentFacts

/-- The whole mint map under a policy, as name and quantity (`bounty:637`, `:545`). -/
def mintUnder (o : Observation) (policy : Nat) : List (Nat × Int) :=
  (o.assets.mint.filter fun entry => entry.1.policy == policy).map fun entry => (entry.1.name, entry.2)

/-- The outputs at a script credential (`bounty:559-563`). -/
def scriptOutputs (o : Observation) (policy : Nat) : List ObservedOutput :=
  o.outputs.filter fun x => x.credential == policy

/-- The interval denotes at least one slot (`bounty:434-452`). -/
def nonEmpty (o : Observation) : Bool := decide (o.interval.lower < o.interval.upper)

/-- The commitment output a step places: at the script, no stake credential, exactly the marker
and the deposit, carrying the datum. The validator leaves the stake credential free
(`bounty:640-649`); the signer does not. -/
def placedCommitment (t : CommitmentTerms) (d : CommitmentFacts) (x : ObservedOutput) : Bool :=
  x.credential == t.policy && x.stakingCredential == none &&
    exactAssets x [(⟨t.policy, d.marker⟩, 1)] && x.lovelace == t.deposit &&
    t.decode x.datum == some d

/-- The payout of a reveal or a sweep: a datum-free, lovelace-only enterprise payout to the key,
of exactly the deposit (`bounty:518-533`). -/
def placedPayout (t : CommitmentTerms) (pkh : Nat) (x : ObservedOutput) : Bool :=
  x.credential == pkh && x.stakingCredential == none && x.assets == [] &&
    x.datum == .empty && x.lovelace == t.deposit

/-- **Opening a commitment** (`bounty validator:29-44`, `bounty:612-655`).

Transcribed: the seed is spent (`:624`); the one script output carries the datum, exactly the
marker and the deposit (`:639-647`); the marker derives from the seed (`:626`); the interval
denotes a slot (`:630`) and its upper endpoint is stored (`:633`); the whole mint under the
policy is the marker, once (`:637`).

Not transcribed: the well-formedness of the parameters and of the datum (`:621-622`), that the
output carries no reference script (`:648`, the observation has no such field), and the payee's
signature (`:653`, the observation has no signatories). -/
def commitmentOpenAccepts (t : CommitmentTerms) (seed : OutRef) (o : Observation) : Bool :=
  match scriptOutputs o t.policy with
  | [out] =>
    match t.decode out.datum with
    | some d =>
      o.inputs.any (·.reference == seed) && d.marker == t.markerOf seed && nonEmpty o &&
        d.commitUpper == o.interval.upper && mintUnder o t.policy == [(d.marker, 1)] &&
        exactAssets out [(⟨t.policy, d.marker⟩, 1)] && out.lovelace == t.deposit
    | none => false
  | _ => false

/-- **Revealing a commitment** (`bounty validator:63-64`, `bounty:660-692`).

Transcribed: the spent commitment holds exactly its marker and the deposit (`:571-600`); the
interval denotes a slot, every slot of it at or after the eligibility (`:677`) and at or before
the expiry (`:679`); exactly one marker is burnt and nothing else is minted under the policy
(`:545`, `:680`); no output holds an asset of the policy (`:549-551`, `:681`); the payout at
`index` is exact (`:682-687`).

Not transcribed: the redeemer's own reference and nonce (`:674-675`), the payee's signature
(`:688`), the payout's reference script (`:532`), and the enforcement observer's evidence
coupling (`bounty:658-659`). -/
def commitmentRevealAccepts (t : CommitmentTerms) (own : OutRef) (index : Nat) (o : Observation) :
    Bool :=
  match o.inputs.find? (·.reference == own) with
  | some input =>
    match t.decode input.datum with
    | some d =>
      input.credential == t.policy && exactAssets input [(⟨t.policy, d.marker⟩, 1)] &&
        input.lovelace == t.deposit && nonEmpty o && d.eligibleAfter ≤ o.interval.lower &&
        o.interval.upper ≤ d.expiresAt + 1 && mintUnder o t.policy == [(d.marker, -1)] &&
        o.outputs.all (fun x => (x.assets.filter fun a => a.1.policy == t.policy).isEmpty) &&
        (match o.outputs[index]? with
          | some payout => placedPayout t d.payee payout
          | none => false)
    | none => false
  | none => false

/-- **Sweeping an expired commitment** (`bounty validator:65`, `bounty:697-726`).

Transcribed: as a reveal, with the interval strictly after the expiry (`:711`, `:474-479`), the
payout to the recipient the redeemer names (`:714-719`) and no mint under the checkpoint policy
(`:722`).

Not transcribed: the recipient's signature (`:720`), the payout's reference script (`:532`). -/
def commitmentSweepAccepts (t : CommitmentTerms) (own : OutRef) (index recipient : Nat)
    (o : Observation) : Bool :=
  match o.inputs.find? (·.reference == own) with
  | some input =>
    match t.decode input.datum with
    | some d =>
      input.credential == t.policy && exactAssets input [(⟨t.policy, d.marker⟩, 1)] &&
        input.lovelace == t.deposit && nonEmpty o && d.expiresAt < o.interval.lower &&
        mintUnder o t.policy == [(d.marker, -1)] &&
        o.outputs.all (fun x => (x.assets.filter fun a => a.1.policy == t.policy).isEmpty) &&
        (match o.outputs[index]? with
          | some payout => placedPayout t recipient payout
          | none => false) &&
        (mintUnder o d.checkpointPolicy).isEmpty
    | none => false
  | none => false

/-! ## The freshness attestation policy -/

/-- The applied attestation policy (`attestation:24-27`). -/
structure AttestationTerms where
  /-- The policy id of the attestation tokens. -/
  policy : Nat
  /-- The verdict the mint branch reads from the transaction's reference inputs and validity
  range (`attestation:35-41`, `freshness_mint.mint_verdict`): the name of the attested facts if
  the replies pass, nothing if they are refused (`:49`). It is a premise of this shape, not
  modelled here. -/
  verdict : Observation → Option Nat

/-- Every entry strictly negative, and at least one entry (`burns:8-13`). -/
def allBurns (entries : List (Nat × Int)) : Bool :=
  !entries.isEmpty && entries.all fun entry => decide (entry.2 < 0)

/-- **Minting an attestation** (`attestation:28-52`, mint branch).

Transcribed: the verdict is a mint (`:44`) and the whole mint under the policy is exactly one
unit of the one name of the attested facts (`:45-46`). Where the token goes is free in the
validator; the signer's statement places it (`NothingButPayments`: it returns to the payer).

Not transcribed: the replies the redeemer carries (`:33-41`), which the verdict stands for. -/
def attestationMintAccepts (t : AttestationTerms) (o : Observation) : Bool :=
  match t.verdict o with
  | some name => mintUnder o t.policy == [(name, 1)]
  | none => false

/-- **Burning attestations** (`attestation:30-31`): every quantity under the policy is negative,
so several tokens may be burnt in one transaction (`burns:8-13`). -/
def attestationBurnAccepts (t : AttestationTerms) (o : Observation) : Bool :=
  allBurns (mintUnder o t.policy)

/-- The burn the signer chose: the one attestation, once, and nothing else minted or burnt in
the transaction. The validator accepts any all-negative mint under the policy
(`attestation:30`), so this is the signer's own statement of its step, the one the shipped
burn rule (`rules/attestation-burn-only-chosen.shacl.ttl`) checks. -/
def BurnsOnlyChosen (t : AttestationTerms) (chosen : Nat) (o : Observation) : Prop :=
  o.assets.mint = [(⟨t.policy, chosen⟩, -1)]

def burnsOnlyChosenB (t : AttestationTerms) (chosen : Nat) (o : Observation) : Bool :=
  o.assets.mint == [(⟨t.policy, chosen⟩, -1)]

/-- The Bool mirror of `BurnsOnlyChosen` agrees with it. -/
theorem burnsOnlyChosenB_iff (t : AttestationTerms) (chosen : Nat) (o : Observation) :
    burnsOnlyChosenB t chosen o = true ↔ BurnsOnlyChosen t chosen o := by
  unfold burnsOnlyChosenB BurnsOnlyChosen
  exact beq_iff_eq

/-! ## Nothing but the step's payments, for the steps with a shape -/

/-- Every output is the payer's or one the step places, and the step owes the treasury nothing:
its donation is zero. -/
def NothingButPaymentsOf (placed : ObservedOutput → Bool) (payer : Address) (o : Observation) :
    Prop :=
  (∀ x ∈ o.outputs, returnsTo payer x = true ∨ placed x = true) ∧ DonationIs 0 o

def nothingButPaymentsOfB (placed : ObservedOutput → Bool) (payer : Address) (o : Observation) :
    Bool :=
  (o.outputs.all fun x => returnsTo payer x || placed x) && donationIsB 0 o

/-- The Bool mirror of `NothingButPaymentsOf` agrees with it. -/
theorem nothingButPaymentsOfB_iff (placed : ObservedOutput → Bool) (payer : Address)
    (o : Observation) :
    nothingButPaymentsOfB placed payer o = true ↔ NothingButPaymentsOf placed payer o := by
  unfold nothingButPaymentsOfB NothingButPaymentsOf
  simp only [Bool.and_eq_true, List.all_eq_true, Bool.or_eq_true, donationIsB, DonationIs, beq_iff_eq]

/-- An attestation step places no output: the minted token and the change all return to the
payer. -/
def placesNothing : ObservedOutput → Bool := fun _ => false

end CardanoKeri.Signer
