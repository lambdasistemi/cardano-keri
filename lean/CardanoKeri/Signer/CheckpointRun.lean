import CardanoKeri.Signer.Protection

/-! # The checkpoint witnesses, named

Each checkpoint row of `Signer/Refusals.lean` is about one transaction the necessity study
built: the spent checkpoint, the successor, the action, the flow, the funding. A row names its
witness here, so that a signer cannot satisfy it with a different transaction. The definitions
are those of the necessity study (`explore/rdf-nothing-but-payments`, `Necessity/Steps.lean` at
2659e018); the proofs that the model accepts each are not repeated, they are statements of
`Signer/Refusals.lean`. -/

set_option autoImplicit false

namespace CardanoKeri.Signer

open Singular SingularApplicationHeld
open CardanoKeri.Application CardanoKeri.Application.Custody
open CardanoKeri.Checkpoint CardanoKeri.Checkpoint.Examples
open CardanoKeri.Signer.Run

/-- The release terms of the rows that freeze: the premium is the whole pool, so the first
rotation drains it. -/
def p5 : Checkpoint.Params := { D := 3, B := 2, P := 5, W := 5, hD := by decide, hB := by decide }

/-- The attestation read of a transaction that also mints `extra`, for one advance kind. -/
def readsMint (kind : Attestation.Change) (extra : List (TokenId × Int)) (env : SystemEnv) :
    SystemEnv := fun aid =>
  { env aid with advanceReads := { (env aid).advanceReads with
      spend := fun k epoch sn next =>
        ((env aid).advanceReads.spend k epoch sn next).map fun read =>
          match k == kind with
          | true => { read with transaction :=
              { read.transaction with mint := read.transaction.mint ++ extra } }
          | false => read } }

/-- The conviction's read of a transaction that also mints `extra`. -/
def convictionReadsMint (extra : List (TokenId × Int)) (env : SystemEnv) : SystemEnv := fun aid =>
  { env aid with convictionReads := { (env aid).convictionReads with
      producingSpend := fun ref =>
        ((env aid).convictionReads.producingSpend ref).map fun read =>
          { read with transaction := { read.transaction with mint := read.transaction.mint ++ extra } } } }

/-- A controller who authorises the deposit of the next rotation. -/
def depositing (env : SystemEnv) : SystemEnv := fun aid =>
  { env aid with depositAuthorized := fun _ => true }

/-! ## The transactions -/

/-- The rotation when the premium is five: the whole pool goes to the relayer. -/
def drained : ObservedOutput := { advanced with lovelace := 9 }
def drainObs : Observation := observation (redeemers := 3) [carrier, relayerFunds]
  [drained, { cash 103 1 6 5 with datum := .application 800 }, { cash 103 2 6 10 with assets := [(advanceAsset, 1)] }]
  [(advanceAsset, 1)] (invoked := [54])

def frozen : ObservedOutput := ⟨⟨106, 0⟩, 111, 7, .application 782, [(active, 1)], none⟩
def freezeObs : Observation := observation (redeemers := 3) [drained, hunterFunds]
  [frozen, { cash 106 1 6 2 with datum := .application 801 }, { cash 106 2 6 10 with assets := [(freezeAsset, 1)] }]
  [(freezeAsset, 1)] (invoked := [54])

def toppedUp : ObservedOutput := ⟨⟨103, 0⟩, 111, 16, .application 780, [(active, 1)], none⟩
def topUpObs : Observation := observation (redeemers := 1) [carrier, relayerFunds] [toppedUp, cash 103 1 6 8] []

def rotatedFlow : Flow := { hunter := some { addr := 6, pool := 1 } }
def depositFlow : Flow := { bIn := 0, hunter := some { addr := 6, pool := 1 } }
def drainFlow : Flow := { hunter := some { addr := 6, pool := 5 } }
def freezeFlow : Flow := { hunter := some { addr := 6, b := 2 } }
def toppedUpLive : Live := { live with pool := 7, toppedUp := true }
def frozenLive : Live := ⟨1, 1, false, true, 1, 42, 0, false⟩
def convictFlow : Flow :=
  { refund := some { addr := 42, b := 2, pool := 4 }, convictor := some { addr := 7, dreg := 3 } }

/-- The checkpoint system after the drained rotation. -/
def drainedSys : Sys :=
  registered.set 11 (.checkpointLive { live with sn := 1, epoch := 1, pool := 0 })
    (some (.rotation origin.inception (Duplicity.writerFixture 11 1 .rotation)))

/-- The carrier history of the registration: the one output the fold creates. -/
def startEdges : List (Sys × Sys × ObservedOutput) := [(Sys.init deployment, registered, carrier)]

/-- ... after the run's rotation. -/
def rotationEdges : List (Sys × Sys × ObservedOutput) := (registered, rotated, advanced) :: startEdges

/-- ... after the drained rotation. -/
def drainedEdges : List (Sys × Sys × ObservedOutput) :=
  (registered, drainedSys, drained) :: startEdges

/-! ## The named witnesses -/

/-- The witness of one checkpoint row: everything the transaction, the spent checkpoint, the
history behind it and the payer are. `env` is the environment the spend is read in, `mintEnv` the one the
spend is read in when it also carries a foreign mint (the attestation read must see it). -/
structure CheckpointWitness where
  rp : CardanoKeri.Registry.Params
  p : Checkpoint.Params
  env : SystemEnv
  mintEnv : SystemEnv
  s : Sys
  edges : List (Sys × Sys × ObservedOutput)
  w : CandidateWorld
  old : ObservedOutput
  out : ObservedOutput
  action : Checkpoint.Action
  now : Slot
  flow : Flow
  state : Checkpoint.State
  obs : Observation
  identity : Nat
  fee : Nat
  payer : Address

/-- The run's rotation keeping the bond. -/
def keepWitness : CheckpointWitness where
  rp := Run.rp
  p := Checkpoint.Examples.p
  env := Examples.env
  mintEnv := readsMint .advance [(alien, 1)] Examples.env
  s := registered
  edges := startEdges
  w := foldWorld
  old := carrier
  out := advanced
  action := .rotate 1 .keep 6
  now := 3
  flow := rotatedFlow
  state := .checkpointLive rotatedLive
  obs := advanceObs
  identity := 103
  fee := 0
  payer := ⟨6, none⟩

/-- The run's rotation depositing the bond. -/
def depositWitness : CheckpointWitness :=
  { keepWitness with
    env := depositing Examples.env,
    mintEnv := depositing (readsMint .advance [(alien, 1)] Examples.env),
    action := .rotate 1 .deposit 6, flow := depositFlow }

/-- The run's top-up of two. -/
def topUpWitness : CheckpointWitness :=
  { keepWitness with
    mintEnv := Examples.env,
    out := toppedUp, action := .topUp 2, flow := { poolIn := 2 },
    state := .checkpointLive toppedUpLive, obs := topUpObs }

/-- The run's freeze, after a rotation that drained the pool (premium five). -/
def freezeWitness : CheckpointWitness :=
  { keepWitness with
    mintEnv := readsMint .freeze [(alien, 1)] Examples.env,
    p := p5, s := drainedSys, edges := drainedEdges,
    w := after foldWorld drainObs, old := drained, out := frozen, action := .freeze 2 6,
    now := 4, flow := freezeFlow, state := .checkpointLive frozenLive, obs := freezeObs,
    identity := 106 }

/-- The run's conviction, by the committed payee at address 7. -/
def convictWitness : CheckpointWitness :=
  { keepWitness with
    mintEnv := convictionReadsMint [(alien, 1)] Examples.env,
    s := committed, edges := rotationEdges, w := pledgeWorld, old := advanced,
    out := convicted, action := .convict 7 commitment, now := 5, flow := convictFlow,
    state := .checkpointConvicted rotatedLive.hash, obs := convictionObs, identity := 105,
    payer := ⟨7, none⟩ }

end CardanoKeri.Signer
