import CardanoKeri.Checkpoint

/-! # Exploration: an earlier jointly confirmed rotation refutes a claim

This is an exploration for a decision and not an accepted model change. The
accepted suspension machine `CardanoKeri.Checkpoint.Suspension` is unchanged
and its statements stand as they are. This module is a variant beside it: it
wraps the accepted machine and adds one action, `refuteEarlier`. Every
accepted action runs the accepted step, so no accepted statement changes
meaning for an accepted action.

The story it answers. A controller reuses keys: rotation R1 commits again the
next keys that the checkpoint's tip committed, so a later rotation R2 is
signed by exactly the keys the checkpoint expects. The chain does not check
that a claimed rotation is the first establishment event after the tip
(`SEnv.follows`), only that it is later, opens the committed next keys and is
signed. A claim on R2 therefore passes, the receipts of R1 cannot be used
while it is open, and it settles.

The proposed rule. While a claim is open, a rotation that

* opens the tip's committed next keys and is signed (`opensNext`, `signed`),
* is strictly later than the tip and strictly earlier than the claimed
  rotation (`l.sn < r.sn < c.rotation.sn`), and
* is jointly confirmed (`SEnv.jointBy`)

refutes the claim: the checkpoint advances to it and the stake is paid as for
an ordinary refutation.

Both bounds are strict. The lower bound is not a new guard: it is the guard
`l.sn < sn'` of the ordinary advance that this action runs. The upper bound
is strict because a rotation at the claimed sequence number with another
event digest is a sibling of the claimed event, and two siblings are a
duplicity question for the conviction path, not an earlier event; the claimed
event itself is already refuted by the accepted `refute`.

Nothing here reads interaction events, so the rule works without `follows`. -/
namespace CardanoKeri.Checkpoint.EarlierRefutation
open Checkpoint Checkpoint.Suspension

/-- The claim check as the chain performs it: later than the tip, opens the
committed next keys, signed. It does not check that no establishment event
lies between the tip and the claimed rotation. -/
def chainSide (e : SEnv) : SEnv := { e with follows := fun _ _ _ => true }

inductive XAction where
  | accepted (action : SAction)
  | refuteEarlier (rotation : Rotation) (payee : Addr)
  deriving Repr

/-- The new refutation of an open claim by an earlier rotation. It spends the
claimed output, advances the checkpoint to `r` and splits the stake as every
refutation does. It needs no deposit intent, like `refute`. -/
def refuteEarlier (p : SParams) (e : SEnv) (t : Slot) (l : Live) (c : Claim)
    (r : Rotation) (payee : Addr) : Option (SFlow × SState) := do
  guard (decide (r.sn < c.rotation.sn) && e.opensNext l.epoch l.sn r && e.signed r && e.names l r)
  let (f, s) ← Checkpoint.stepFn p.base (e.snapshot t) (.rotate r.sn .keep payee) t (.present l)
  return (⟨f, 0, some (payee, c.stake - p.treasuryAmount), p.treasuryAmount⟩, .ordinary s)

def stepFn (p : SParams) (e : SEnv) (a : XAction) (t : Slot) (s : SState) :
    Option (SFlow × SState) :=
  match a, s with
  | .accepted a, s => Suspension.stepFn p e a t s
  | .refuteEarlier r who, .claimed l c => refuteEarlier p e t l c r who
  | .refuteEarlier .., _ => none

abbrev History := List (Slot × XAction)

def replay (p : SParams) (e : SEnv) : Slot → SState → History → Option SState
  | _, s, [] => some s
  | t, s, (u, a) :: rest => do
      guard (t ≤ u)
      let (_, next) ← stepFn p e a u s
      replay p e u next rest

def Reachable (p : SParams) (e : SEnv) (s : SState) : Prop :=
  ∃ h, replay p e 0 (.ordinary .absent) h = some s

end CardanoKeri.Checkpoint.EarlierRefutation
