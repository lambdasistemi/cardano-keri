import CardanoKeri.Checkpoint
import CardanoKeri.CheckpointTraceWire

/-! # Checkpoint suspension stories

One synthetic registry. Address 6 funds registration, 4 claims, 2 refutes
and 3 lifts. Interaction events separate the rotations at 2 and 4.
Each observation below starts with replay from absence. Probe inputs use
the same finite transaction fixtures as CheckpointTraceWire.
-/
namespace CardanoKeri.Checkpoint.Suspension.Scenarios
open Checkpoint

def p : SParams :=
  ⟨⟨100, 5, 2, 1, Nat.succ_pos _, Nat.succ_pos _⟩, 3, 11, 7, Nat.succ_pos _, Nat.succ_pos _, by decide⟩

def first : Rotation := ⟨2, 20⟩
def second : Rotation := ⟨4, 40⟩
def rival : Rotation := ⟨2, 21⟩
-- Rotations at sn 1, over the interaction event of the log: signed and
-- committing, then without a signature, then without the committed next keys.
def forkAtOne : Rotation := ⟨1, 10⟩
def unsignedAtOne : Rotation := ⟨1, 11⟩
def uncommittedAtOne : Rotation := ⟨1, 12⟩

structure EvidenceTable where
  receipts : Option Slot := some 1
  digest : Nat := 20
  mint : Bool := true
  following : Bool := true
  commitment : Bool := true
  signature : Bool := true
  deposit : Bool := false
  -- The rotation at 4 opens the next keys the tip committed: reused keys.
  reused : Bool := false
  -- Isolate the explicit sequence guards: grant the three opaque checks and the
  -- evidence at the tip's own sequence number.
  permissive : Bool := false
  deriving Lean.ToJson, Lean.FromJson

def EvidenceTable.read (table : EvidenceTable) : SEnv :=
  let tx : TraceWire.EnvTable := {
    rotationTo := if table.mint then
      [(0, 0, 1), (0, 0, 2), (0, 0, 3), (1, 2, 4)] ++
        (if table.permissive then [(0, 0, 0)] else []) else []
    depositAuthorized := if table.deposit then [1, 2] else []
    quorum := [0, 1]
    duplicityAt := [(1, 2)] }
  { env := tx.toEnv
    follows := fun epoch sn r => table.permissive || table.following &&
      ((epoch == 0 && sn == 0 && r.sn == 2) || (epoch == 1 && sn == 2 && r.sn == 4))
    opensNext := fun epoch sn r => table.permissive || table.commitment &&
      ((epoch == 0 && sn == 0 && (r == first || r == rival || r == forkAtOne ||
          r == unsignedAtOne || table.reused && r == second)) ||
       (epoch == 1 && sn == 2 && r == second))
    signed := fun r => table.permissive || table.signature && [first, rival, second, forkAtOne, uncommittedAtOne].contains r
    confirmation := fun epoch sn target => match epoch, sn, target with
      | 0, 0, 0 => if table.permissive then table.receipts.map (table.digest, ·) else none
      | 0, 0, 1 => table.receipts.map (table.digest, ·)
      | 0, 0, 2 => table.receipts.map (table.digest, ·)
      | 0, 0, 3 => some (30, 1)
      | 1, 2, 4 => some (40, 1)
      | _, _, _ => none }

def healthy : EvidenceTable := {}
def late : EvidenceTable := { receipts := some 9 }
def missing : EvidenceTable := { receipts := none }
def reusedKeys : EvidenceTable := { reused := true }
def booked : History := [(0, .base (.register 6 2))]
def claimed : History := booked ++ [(2, .suspend first 4)]
def settled : History := claimed ++ [(5, .settle)]
def advanced : History := booked ++ [(1, .base (.rotate 2 .keep 2))]
def emptyClaim : History := advanced ++ [(2, .suspend second 4)]
def emptySettled : History := emptyClaim ++ [(5, .settle)]
-- The claim on the rotation at 4 while the rotation at 2 has its receipts.
def reusedClaim : History := booked ++ [(2, .suspend second 4)]
def frozen : History := advanced ++ [(2, .base (.freeze 4 2))]
def tip : Live := ⟨0, 0, false, false, 0, 6, 2, false⟩
def moved : Live := ⟨2, 1, false, false, 0, 6, 0, false⟩
def lastTip : Live := ⟨4, 2, false, false, 0, 6, 0, false⟩
def bet : Claim := ⟨4, first, 2, 11⟩
def premium : Flow := { hunter := some { addr := 2, pool := 2 } }
def reusedBet : Claim := ⟨4, second, 2, 11⟩
def payout : SFlow :=
  { base := { hunter := some { addr := 4, b := 5 } }, stakeOut := some (4, 11) }

def conviction : Commitment :=
  { aid := 0, deployment := 0, keyState := ⟨1, 2⟩,
    evidence := (CheckpointConviction.Fixtures.comparison 0 1 2).rival, payee := 7,
    openedAt := 4, eligibleAfter := 5, expiresAt := 12, marker := 1 }

def run (table : EvidenceTable) (h : History) : Option SState :=
  replay p table.read 0 (.base .keyUnknown) h

/-- A refused prefix is a failed example, never a successful refusal. -/
def checkStep (table : EvidenceTable) (h : History) (t : Slot) (a : SAction)
    (expected : Option (SFlow × SState)) : Bool :=
  match run table h with
  | none => false
  | some s => stepFn p table.read a t s == expected

def balances (table : EvidenceTable) (h : History) (t : Slot) (a : SAction) : Bool :=
  match run table h with
  | none => false
  | some s => match stepFn p table.read a t s with
    | none => false
    | some (f, out) => s.held p + f.funded == out.held p + f.paid

def reads (h : History) (t : Slot) (keys anchors : Bool) : Bool :=
  (run healthy h).any fun s =>
    consumableKeys p t s == keys && consumableAnchors p t s == anchors

def refuted (a : SAction) (t : Slot) : Bool :=
  let h := claimed ++ [(t, a)]
  checkStep healthy claimed t a
      (some (⟨premium, 0, some (2, 4), 7⟩, .base (.checkpointLive moved))) &&
    checkStep healthy h 10 .settle none &&
    run healthy (h ++ [(11, .suspend second 4), (14, .settle)]) == some (.checkpointSuspended moved second)

/-- At slot 8 the claimed rotation is genuine but the receipts arrive at 9.
Both ways to collect the stake must wait for that same boundary. -/
def receiptClock (a : SAction) : Bool :=
  !(late.read.jointBy 8 tip first) && checkStep late claimed 8 a none &&
    late.read.jointBy 9 tip first && checkStep late claimed 9 a
      (some (⟨premium, 0, some (2, 4), 7⟩, .base (.checkpointLive moved)))

/-- The same duplicity proof against the tip at sn 2, with and without a claim. -/
def convictAt (slot : Slot) : Slot × SAction := (slot, .base (.convict 7 conviction))

/-- What the conviction of that tip pays with no claim: the freeze bond back to
the refund address (the pool is empty after the funded rotation) and the
deposit to the convictor. -/
def convictionPays : Flow :=
  { refund := some { addr := 6, b := 5 }, convictor := some { addr := 7, dreg := 100 } }

/-- One instance of `conviction_during_claim_returns_stake` and of
`claim_never_shields_duplicity`, evaluated at a claimed history. -/
def convictionInstance (h : History) (t : Slot) : Bool :=
  match run healthy h with
  | some (.checkpointClaimed l c) =>
      let act : SAction := .base (.convict 7 conviction)
      let alone := stepFn p healthy.read act t (.base (.checkpointLive l))
      alone.isSome &&
        stepFn p healthy.read act t (.checkpointClaimed l c) ==
          alone.map (fun (f, out) => ({ f with stakeOut := some (c.suspender, c.stake) }, out))
  | _ => false

/-- A registry world whose treasury already holds 2, to read the donation into. -/
def world : Singular.World :=
  { registry := { config := { root := .empty, minimumTip := 0, processTime := 0, retractTime := 0,
                              applicationPolicy := 0, activePolicy := 0 },
                  trie := [], held := [] },
    treasury := 2 }

def checks : List (String × Bool) := [
  -- The story of the ruling: a claim is open, a duplicity conviction arrives,
  -- the stake goes back to the suspender and the conviction pays what it pays
  -- with no claim.
  ("convictedWhileClaimed",
    checkStep healthy emptyClaim 5 (convictAt 5).2
      (some ({ base := convictionPays, stakeOut := some (4, 11) }, .base (.checkpointConvicted moved.hash))) &&
    checkStep healthy advanced 5 (convictAt 5).2
      (some ({ base := convictionPays }, .base (.checkpointConvicted moved.hash))) &&
    run healthy (emptyClaim ++ [convictAt 5]) ==
      some (.base (.checkpointConvicted moved.hash)) &&
    reads (emptyClaim ++ [convictAt 5]) 5 false false &&
    checkStep healthy emptyClaim 4 (convictAt 4).2 none &&
    checkStep healthy advanced 4 (convictAt 4).2 none),
  ("convictionInstance", convictionInstance emptyClaim 5 &&
    convictionInstance (emptyClaim ++ [(3, .base (.topUp 3))]) 5),
  ("base", checkStep healthy [] 0 (.base (.register 6 2))
    (some ({ base := { dregIn := 100, bIn := 5, poolIn := 2 } }, .base (.checkpointLive tip))) &&
    checkStep healthy booked 1 (.base (.rotate 2 .keep 2))
      (some ({ base := premium }, .base (.checkpointLive moved))) &&
    checkStep late booked 8 (.base (.rotate 2 .keep 2)) none),
  ("open", checkStep missing booked 2 (.suspend first 4)
      (some ({ stakeIn := 11 }, .checkpointClaimed tip bet)) &&
    checkStep healthy claimed 3 (.suspend first 2) none &&
    checkStep healthy booked 2 (.suspend first 4) (some ({ stakeIn := 11 }, .checkpointClaimed tip bet)) &&
    checkStep healthy settled 7 (.suspend first 2) none &&
    checkStep healthy frozen 4 (.suspend second 4) none),
  ("oldPosition", checkStep { permissive := true } booked 2 (.suspend ⟨0, 0⟩ 4) none),
  ("unsigned", checkStep { signature := false } booked 2 (.suspend first 4) none),
  ("uncommitted", checkStep { commitment := false } booked 2 (.suspend first 4) none),
  -- No script sees the log: a claim is accepted on a rotation that the log
  -- does not put first after the tip.
  ("followingUnread", checkStep { following := false } booked 2 (.suspend first 4)
    (some ({ stakeIn := 11 }, .checkpointClaimed tip bet))),
  -- Reused next keys: the claim on the rotation at 4 opens, and the confirmed
  -- rotation at 2 refutes it until it settles, after which it stays.
  ("reusedKeysRefutation", checkStep reusedKeys booked 2 (.suspend second 4)
      (some ({ stakeIn := 11 }, .checkpointClaimed tip reusedBet)) &&
    checkStep reusedKeys reusedClaim 3 (.refute second 2) none &&
    checkStep reusedKeys reusedClaim 3 (.base (.rotate 4 .keep 2)) none &&
    checkStep reusedKeys reusedClaim 3 (.refute first 2)
      (some (⟨premium, 0, some (2, 4), 7⟩, .base (.checkpointLive moved))) &&
    checkStep reusedKeys reusedClaim 8 (.refute first 2)
      (some (⟨premium, 0, some (2, 4), 7⟩, .base (.checkpointLive moved))) &&
    checkStep reusedKeys (reusedClaim ++ [(3, .refute first 2)]) 10 .settle none &&
    run reusedKeys (reusedClaim ++ [(3, .refute first 2), (4, .suspend second 4),
      (7, .settle)]) == some (.checkpointSuspended moved second)),
  ("reusedKeysRefused",
    checkStep { reused := true, receipts := none } reusedClaim 9 (.refute first 2) none &&
    checkStep { reused := true, receipts := some 9 } reusedClaim 8 (.refute first 2) none &&
    checkStep { reused := true, receipts := some 9 } reusedClaim 9 (.refute first 2)
      (some (⟨premium, 0, some (2, 4), 7⟩, .base (.checkpointLive moved))) &&
    checkStep { reused := true, digest := 21 } reusedClaim 3 (.refute first 2) none &&
    checkStep { reused := true, mint := false } reusedClaim 9 (.refute first 2) none &&
    checkStep reusedKeys reusedClaim 3 (.refute second 2) none &&
    checkStep healthy claimed 3 (.refute rival 2) none &&
    checkStep reusedKeys booked 3 (.refute first 2) none &&
    checkStep reusedKeys (reusedClaim ++ [(5, .settle)]) 6 (.refute first 2) none),
  -- The claimant at 4 refutes its own claim with the rotation at 2.
  ("reusedKeysSelfRefutation", (run reusedKeys reusedClaim).any fun s =>
    (stepFn p reusedKeys.read (.refute first 4) 3 s).any fun (f, _) =>
    (stepFn p reusedKeys.read (.base (.rotate 2 .keep 4)) 3 (.base (.checkpointLive tip))).any
      fun (plain, _) =>
      plain.receivedBy 4 == 2 && f.receivedBy 4 == plain.receivedBy 4 + (p.stake - p.treasuryAmount) &&
      plain.receivedBy 4 + p.stake == f.receivedBy 4 + p.treasuryAmount &&
      f.donation == 7 && (f.donate world).treasury == 9),
  ("stake", (run healthy claimed).any fun s =>
    s.stakeHeld == 11 && s.bHeld p == 5 && s.held p == 118),
  ("keys", reads booked 0 false false && reads booked 1 true true &&
    reads claimed 2 false true && reads settled 5 false false &&
    reads frozen 4 false false && reads (claimed ++ [(3, .base .poison)]) 3 false false),
  ("forgedSuspensionNeverSettles", refuted (.refute first 2) 3),
  ("lateRefutation", refuted (.refute first 2) 8),
  ("advanceRefutes", refuted (.base (.rotate 2 .keep 2)) 5 &&
    checkStep healthy claimed 3 (.base (.rotate 2 .deposit 2)) none &&
    checkStep { deposit := true } claimed 3 (.base (.rotate 2 .deposit 2))
      (some (⟨premium, 0, some (2, 4), 7⟩, .base (.checkpointLive moved)))),
  -- The claimant at 4 refutes its own claim, by either path. Beside what the
  -- same rotation pays it with no claim open, it gets back the stake less the treasury amount.
  ("selfRefutation", [SAction.refute first 4, .base (.rotate 2 .keep 4)].all fun a =>
    (run healthy claimed).any fun s =>
    (stepFn p healthy.read a 3 s).any fun (f, _) =>
    (stepFn p healthy.read (.base (.rotate 2 .keep 4)) 3 (.base (.checkpointLive tip))).any fun (plain, _) =>
      plain.receivedBy 4 == 2 && f.receivedBy 4 == plain.receivedBy 4 + (p.stake - p.treasuryAmount) &&
      plain.receivedBy 4 + p.stake == f.receivedBy 4 + p.treasuryAmount &&
      f.donation == 7 && (f.donate world).treasury == 9),
  -- An advance of a claimed checkpoint refutes whatever number it goes to, and
  -- the recorded digest is not compared.
  ("anyNumberAdvance", checkStep healthy claimed 3 (.base (.rotate 3 .keep 2))
      (some (⟨premium, 0, some (2, 4), 7⟩, .base (.checkpointLive { moved with sn := 3 }))) &&
    checkStep { digest := 21 } claimed 3 (.base (.rotate 2 .keep 2))
      (some (⟨premium, 0, some (2, 4), 7⟩, .base (.checkpointLive moved)))),
  ("wrongAdvance", checkStep { permissive := true } claimed 3 (.base (.rotate 0 .keep 2)) none &&
    checkStep missing claimed 9 (.base (.rotate 2 .keep 2)) none &&
    checkStep { mint := false } claimed 9 (.base (.rotate 2 .keep 2)) none &&
    checkStep healthy claimed 3 (.base (.rotate 5 .keep 2)) none),
  ("wrongRefutation", checkStep healthy claimed 3 (.refute rival 2) none &&
    checkStep { digest := 21 } claimed 3 (.refute first 2) none &&
    checkStep missing claimed 9 (.refute first 2) none &&
    checkStep { mint := false } claimed 9 (.refute first 2) none),
  ("maturity", checkStep missing claimed 4 .settle none &&
    checkStep missing claimed 5 .settle (some (payout, .checkpointSuspended tip first)) &&
    checkStep healthy claimed 8 .settle (some (payout, .checkpointSuspended tip first)) &&
    checkStep healthy settled 8 .settle none),
  ("settledValue", (run missing settled).any fun s =>
    s.stakeHeld == 0 && s.bHeld p == 0 && s.held p == 102 && s.withoutClaim == .checkpointLive tip),
  ("confirmed", !(late.read.jointBy 8 tip first) && late.read.jointBy 9 tip first &&
    late.read.jointBy 10 tip first && !(late.read.jointBy 10 tip rival) &&
    !(({ mint := false } : EvidenceTable).read.jointBy 10 tip first)),
  ("lateLift", checkStep late settled 8 (.lift first 3) none &&
    checkStep late settled 9 (.lift first 3)
      (some ({ base := { bIn := 5, hunter := some { addr := 3, pool := 2 } } },
        .base (.checkpointLive moved))) &&
    reads (settled ++ [(9, .lift first 3)]) 9 true true),
  ("wrongPhase", checkStep healthy booked 6 .settle none &&
    checkStep healthy claimed 3 (.lift first 2) none &&
    checkStep healthy settled 7 (.refute first 3) none),
  ("wrongLift", checkStep { digest := 21 } settled 8 (.lift rival 3) none &&
    checkStep healthy settled 8 (.lift rival 3) none &&
    checkStep { digest := 21 } settled 8 (.lift first 3) none &&
    checkStep missing settled 9 (.lift first 3) none),
  ("emptyPool", checkStep healthy emptyClaim 3 (.refute second 2)
      (some ({ stakeOut := some (2, 4), donation := 7 }, .base (.checkpointLive lastTip))) &&
    checkStep healthy emptyClaim 5 .settle (some (payout, .checkpointSuspended moved second)) &&
    checkStep healthy emptySettled 8 (.lift second 3)
      (some ({ base := { bIn := 5 } }, .base (.checkpointLive lastTip)))),
  ("reserved", checkStep healthy emptyClaim 3 (.base (.freeze 4 2)) none &&
    checkStep healthy emptySettled 7 (.base (.freeze 4 2)) none &&
    checkStep healthy emptySettled 7 (.base (.rotate 4 .keep 2)) none),
  ("noReopen", checkStep healthy (claimed ++ [(3, .refute first 2)]) 5 .settle none &&
    checkStep healthy (claimed ++ [(3, .base (.rotate 2 .keep 2))]) 5 .settle none),
  ("refuteClock", receiptClock (.refute first 2)),
  ("advanceClock", receiptClock (.base (.rotate 2 .keep 2))),
  ("topUpAmount", checkStep healthy claimed 3 (.base (.topUp 1)) none &&
    checkStep healthy claimed 3 (.base (.topUp 2))
      (some ({ base := { poolIn := 2 } }, .checkpointClaimed { tip with pool := 4, toppedUp := true } bet))),
  ("maintenance", run healthy (claimed ++ [(3, .base (.topUp 3)), (4, .base .poison)]) ==
      some (.checkpointClaimed { tip with pool := 5, toppedUp := true, poisoned := true } bet) &&
    run healthy (settled ++ [(6, .base .poison), (7, .base (.topUp 3))]) ==
      some (.checkpointSuspended { tip with pool := 5, toppedUp := true, poisoned := true } first)),
  ("duplicity", checkStep healthy emptySettled 6 (.base (.convict 7 conviction))
    (some ({ base := { refund := some { addr := 6 }, convictor := some { addr := 7, dreg := 100 } } },
      .base (.checkpointConvicted moved.hash)))),
  ("ordered", (run healthy (claimed ++ [(1, .refute first 2)])).isNone &&
    (run healthy (claimed ++ [(2, .refute first 2)])).isSome),
  ("balance", balances healthy booked 2 (.suspend first 4) &&
    balances reusedKeys reusedClaim 3 (.refute first 2) &&
    balances healthy claimed 3 (.refute first 2) && balances missing claimed 5 .settle &&
    balances late settled 9 (.lift first 3) &&
    balances healthy emptySettled 6 (.base (.convict 7 conviction)) &&
    balances healthy emptyClaim 5 (.base (.convict 7 conviction)))]

#guard checks.all Prod.snd
end CardanoKeri.Checkpoint.Suspension.Scenarios
