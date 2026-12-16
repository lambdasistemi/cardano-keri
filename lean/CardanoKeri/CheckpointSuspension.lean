import CardanoKeri.Checkpoint

/-!
# Checkpoint suspension (#734, principle XIV, #725 R11–R19)

A duplicity conviction submitted while a claim is open is the ordinary
conviction of the same live checkpoint, and it also returns the claim's stake
to the suspender and ends the claim. A claim cannot shield duplicity.

One identifier in one new registry. Wrap the local checkpoint machine so
ordinary spends use its exact guards and payments. Separate constructors
make a pending stake and an already paid suspension mutually exclusive.
A freeze pays immediately for a witnessed rotation when the pool is low.
Suspension reserves that same B, regardless of pool, until settlement.
The stored Live is the tip before payout. Only the bond view marks B gone.

The suspender supplies the first following establishment (interactions may
intervene), its signatures and the opening stake in the claim transaction.
The three primitive checks below stand for prefix continuity, digest opening
against the installed next commitment, and signature verification over those
exact bytes. A rotation identity includes its event digest, even at equal sn.
The refuter, advancing party or lifter supplies receipts over those bytes to
the advance mint in their own spend. Its joint policy checks both rosters
using the registry's creation fault bound. These reads assume authentic
transaction decoding and collision-free names. No cooperation from the
claimant is needed. A settler reads the claim from the spent output.

As in Checkpoint, a slot abstracts ledger time. Only ordered accepted spends
change the history. Availability of a receipt is distinct from submission.
No claim about inclusion, network access, economic deterrence, serialization,
registry retirement, consumer token selection or deployed scripts is made.
One Freshness advance may correspond to several local rotations. Its first
rotation must clear the claim. See docs/design/checkpoint-freshness.md.
-/
namespace CardanoKeri.CheckpointSuspension
open Checkpoint

structure SParams where
  base : Params
  window : Nat
  stake : Value
  hwindow : 0 < window
  hstake : 0 < stake

structure Rotation where
  sn : Seq
  digest : Nat
  deriving Repr, DecidableEq

structure Claim where
  suspender : Addr
  rotation : Rotation
  openedAt : Slot
  stake : Value
  deriving Repr, DecidableEq

inductive SState where
  | ordinary (state : State)
  | claimed (live : Live) (claim : Claim)
  | suspended (live : Live) (rotation : Rotation)
  deriving Repr, DecidableEq

inductive SAction where
  | base (action : Action)
  | suspend (rotation : Rotation) (suspender : Addr)
  | refute (rotation : Rotation) (payee : Addr)
  | settle
  | lift (rotation : Rotation) (payee : Addr)
  deriving Repr

structure SFlow where
  base : Flow := {}
  stakeIn : Value := 0
  stakeOut : Option (Addr × Value) := none
  deriving Repr, DecidableEq

/-- Static reads describe potential transactions. A confirmation row names
the exact event in the advance or freeze evidence and the first slot with
joint receipts. This is a fixed history, like the single KEL in Freshness. -/
structure SEnv where
  env : Env
  follows : Epoch → Seq → Rotation → Bool
  opensNext : Epoch → Seq → Rotation → Bool
  signed : Rotation → Bool
  confirmation : Epoch → Seq → Seq → Option (Nat × Slot)

def SEnv.available (e : SEnv) (t : Slot) (epoch : Epoch) (sn target : Seq) : Bool :=
  (e.confirmation epoch sn target).any fun row => decide (row.2 ≤ t)

/-- Advance and freeze still require the original attestation in the spend.
Time can enable a read but cannot supply a missing mint. -/
def SEnv.snapshot (e : SEnv) (t : Slot) : Env :=
  let spend := fun kind epoch sn target =>
      if e.available t epoch sn target then e.env.advanceReads.spend kind epoch sn target
      else none
  { e.env with advanceReads := { e.env.advanceReads with spend } }

def SEnv.names (e : SEnv) (l : Live) (r : Rotation) : Bool :=
  (e.confirmation l.epoch l.sn r.sn).any fun row => row.1 == r.digest

def SEnv.jointBy (e : SEnv) (t : Slot) (l : Live) (r : Rotation) : Bool :=
  e.names l r && (e.snapshot t).rotationTo l.epoch l.sn r.sn

def SEnv.committedRotation (e : SEnv) (l : Live) (r : Rotation) : Bool :=
  decide (l.sn < r.sn) && e.follows l.epoch l.sn r &&
    e.opensNext l.epoch l.sn r && e.signed r

def SState.checkpoint : SState → State
  | .ordinary s => s
  | .claimed l _ | .suspended l _ => .present l

def SState.stakeHeld : SState → Value
  | .claimed _ c => c.stake
  | _ => 0

def SState.bHeld (p : SParams) : SState → Value
  | .suspended .. => 0
  | s => s.checkpoint.bHeld p.base

def SState.held (p : SParams) (s : SState) : Value :=
  s.checkpoint.dregHeld p.base + s.bHeld p + s.checkpoint.poolHeld + s.stakeHeld

def SFlow.funded (f : SFlow) : Value :=
  f.base.dregIn + f.base.bIn + f.base.poolIn + f.stakeIn

def paymentValue (q : Option Payment) : Value :=
  Payment?.dreg q + Payment?.b q + Payment?.pool q

def SFlow.paid (f : SFlow) : Value :=
  paymentValue f.base.refund + paymentValue f.base.hunter + paymentValue f.base.convictor +
    ((f.stakeOut.map Prod.snd).getD 0)

def consumableKeys (p : SParams) (t : Slot) : SState → Bool
  | .ordinary s => consumableStateB p.base t s
  | _ => false

def consumableAnchors (p : SParams) (t : Slot) : SState → Bool
  | .suspended .. => false
  | s => consumableStateB p.base t s.checkpoint

/-- The first rotation of an advance must itself refute the claim (R12).
An explicit refutation uses keep, so it needs no deposit intent. -/
def advance (p : SParams) (e : SEnv) (t : Slot) (l : Live) (c : Claim)
    (target : Seq) (op : BondOp) (payee : Addr) : Option (SFlow × SState) := do
  guard (target == c.rotation.sn && e.names l c.rotation)
  let (f, s) ← Checkpoint.stepFn p.base (e.snapshot t) (.rotate target op payee) t (.present l)
  return (⟨f, 0, some (payee, c.stake)⟩, .ordinary s)

/-- Top-up and poison change neither the tip nor the claim. -/
def maintain (p : SParams) (e : SEnv) (t : Slot) (l : Live) (a : Action)
    (wrap : Live → SState) : Option (SFlow × SState) := do
  let (f, .present next) ← Checkpoint.stepFn p.base (e.snapshot t) a t (.present l) | none
  return ({ base := f }, wrap next)

def stepFn (p : SParams) (e : SEnv) (a : SAction) (t : Slot) (s : SState) :
    Option (SFlow × SState) :=
  match a, s with
  | .base act, .ordinary st =>
      (Checkpoint.stepFn p.base (e.snapshot t) act t st).map fun (f, next) =>
        ({ base := f }, .ordinary next)
  | .suspend r who, .ordinary (.present l) =>
      if !l.frozen && e.committedRotation l r then
        some ({ stakeIn := p.stake }, .claimed l ⟨who, r, t, p.stake⟩)
      else none
  | .base (.rotate target op who), .claimed l c => advance p e t l c target op who
  | .refute r who, .claimed l c =>
      if r = c.rotation then advance p e t l c r.sn .keep who else none
  | .settle, .claimed l c =>
      if c.openedAt + p.window ≤ t then
        some ({ base := { hunter := some { addr := c.suspender, b := p.base.B } },
                stakeOut := some (c.suspender, c.stake) }, .suspended l c.rotation)
      else none
  | .lift r who, .suspended l settled => do
      guard (r == settled && e.names l r)
      let (f, .present next) ← Checkpoint.stepFn p.base (e.snapshot t)
        (.rotate r.sn .keep who) t (.present l) | none
      return ({ base := { f with bIn := p.base.B } }, .ordinary (.present next))
  | .base (.topUp x), .claimed l c => maintain p e t l (.topUp x) (.claimed · c)
  | .base .poison, .claimed l c => maintain p e t l .poison (.claimed · c)
  | .base (.topUp x), .suspended l r => maintain p e t l (.topUp x) (.suspended · r)
  | .base .poison, .suspended l r => maintain p e t l .poison (.suspended · r)
  | .base (.convict who commitment), .suspended l _ =>
      -- The ordinary refund reads zero B once settlement has paid it out.
      (Checkpoint.stepFn p.base (e.snapshot t) (.convict who commitment) t
        (.present { l with frozen := true })).map fun (f, next) => ({ base := f }, .ordinary next)
  | .base (.convict who commitment), .claimed l c =>
      -- The claim ends with its stake back; the conviction is the ordinary one.
      (Checkpoint.stepFn p.base (e.snapshot t) (.convict who commitment) t (.present l)).map
        fun (f, next) => ({ base := f, stakeOut := some (c.suspender, c.stake) }, .ordinary next)
  | _, _ => none

abbrev History := List (Slot × SAction)

def replay (p : SParams) (e : SEnv) : Slot → SState → History → Option SState
  | _, s, [] => some s
  | t, s, (u, a) :: rest => do
      guard (t ≤ u)
      let (_, next) ← stepFn p e a u s
      replay p e u next rest

def Reachable (p : SParams) (e : SEnv) (s : SState) : Prop :=
  ∃ h, replay p e 0 (.ordinary .absent) h = some s

end CardanoKeri.CheckpointSuspension
