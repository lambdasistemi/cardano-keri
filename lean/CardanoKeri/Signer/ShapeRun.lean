import CardanoKeri.Signer.Edits

/-! # Honest transactions of the commitment and attestation steps

The model has no transaction for these steps, so the transactions here are built from the shapes
of `Signer/Shapes.lean`: each one satisfies the validator's checks as transcribed there, with its
funding and its change returning to the payer in the last output, so that the alterations of
`Signer/Edits.lean` apply to it as they do to the run's transactions. The numbers are finite and
chosen distinct: the application policy of the run is 7 and its credential 71, the commitment
program is 61, the attestation policy is 62, the foreign scripts are 900, 901 and 902.

The transactions are built to the shape the necessity study's devnet transactions have (the
opening, reveal and sweep of a commitment, and the mint and burn of freshness attestations).
Where a devnet transaction is the origin of a row, the fixture of the rule check records it. -/

set_option autoImplicit false

namespace CardanoKeri.Signer.Shapes

open Singular SingularApplicationHeld CardanoKeri.Application CardanoKeri.Signer
open CardanoKeri.Signer.Run

/-- The commitment program's terms: policy 61, deposit 5. The marker of an opening seed is the
seed's transaction number plus 500; a commitment datum is the application datum 800. -/
def commitmentTerms : CommitmentTerms where
  policy := 61
  deposit := 5
  markerOf := fun seed => 500 + seed.tx
  decode := fun datum => match datum with
    | .application 800 => some ⟨530, 9, 11, 11, 20, 52⟩
    | _ => none

/-- The attestation policy: 62. The verdict names the attestation 700 for every transaction. -/
def attestationTerms : AttestationTerms where
  policy := 62
  verdict := fun _ => some 700

/-- The scripts of the shapes' deployment: the commitment program and the attestation policy. -/
def scripts : Scripts := ⟨[61, 62], [61]⟩

/-- Which credentials of the shapes' transactions are scripts: the commitment program and the
foreign script. -/
def isScript (credential : Nat) : Bool := [61, 901].contains credential

/-! ## Opening, with the payer 42 and the payee 9 -/

def markerToken : TokenId := ⟨61, 530⟩

def openSeed : OutRef := ⟨30, 0⟩
def openFunds : ObservedOutput := ⟨openSeed, 42, 20, .empty, [], none⟩

def commitmentOutput : ObservedOutput :=
  ⟨⟨31, 0⟩, 61, 5, .application 800, [(markerToken, 1)], none⟩

/-- The opening: the seed is spent, one marker is minted into the one commitment output, and the
change returns to the payer. The interval upper endpoint 11 is the stored one. -/
def openingObs : Observation :=
  observation (redeemers := 1) [openFunds] [commitmentOutput, cash 31 1 42 15] [(markerToken, 1)]
    (invoked := [61]) (interval := ⟨10, 11⟩)

/-! ## Reveal and sweep, paid to the payee 9 who signs -/

def commitmentInput : ObservedOutput := commitmentOutput
def payeeFunds : ObservedOutput := cash 40 0 9 3

/-- The reveal: matured (eligible from 11) and unexpired (to 20), the marker burnt, the exact
payout at index 0, the change returning to the payee. -/
def revealObs : Observation :=
  observation (redeemers := 2) [commitmentInput, payeeFunds] [cash 50 0 9 5, cash 50 1 9 3] [(markerToken, -1)]
    (invoked := [61]) (interval := ⟨12, 14⟩)

/-- The sweep: strictly after the expiry 20, the payout at index 0 to the recipient 9. -/
def sweepObs : Observation :=
  observation (redeemers := 2) [commitmentInput, payeeFunds] [cash 51 0 9 5, cash 51 1 9 3] [(markerToken, -1)]
    (invoked := [61]) (interval := ⟨21, 22⟩)

/-! ## Attestations, with the payer 42 -/

def attestationToken (name : Nat) : TokenId := ⟨62, name⟩

def mintFunds : ObservedOutput := cash 60 0 42 10

/-- The mint of attestation 700: one unit, the token to the payer, the change to the payer. -/
def mintObs : Observation :=
  observation (redeemers := 1) [mintFunds]
    [{cash 61 0 42 2 with assets := [(attestationToken 700, 1)]}, cash 61 1 42 8]
    [(attestationToken 700, 1)] (invoked := [62])

/-- A holder of the attestations `names`, with funding. -/
def holding (names : List Nat) : List ObservedOutput :=
  [{cash 70 0 42 2 with assets := names.map fun name => (attestationToken name, 1)},
    cash 70 1 42 10]

/-- A burn of the attestations `names` out of the two the holder has: the attestations not burnt
return to the holder with the change, so that every token is conserved. -/
def burnOf (names : List Nat) : Observation :=
  observation (redeemers := 1) (holding [700, 701])
    [{cash 71 0 42 12 with assets :=
      ([700, 701].filter fun name => !names.contains name).map fun name =>
        (attestationToken name, 1)}]
    (names.map fun name => (attestationToken name, -1)) (invoked := [62])

/-- The attestation the signer chose is 700; the other one the controller holds is 701. -/
def burnChosenObs : Observation := burnOf [700]
/-- The other attestation burnt instead of the chosen one. -/
def burnOtherObs : Observation := burnOf [701]
/-- Both burnt in one transaction. -/
def burnBothObs : Observation := burnOf [700, 701]

end CardanoKeri.Signer.Shapes
