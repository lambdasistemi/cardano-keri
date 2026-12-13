import CardanoKeri.Freshness.Machine

/-!
# Freshness stories as replayed traces

Each story is a registration, a trunk of accepted steps and the forks played
from its last state, each with the refusal it must meet. The `#guard` lines
replay them at build time: a changed outcome fails the build. These are the
concrete reachable witnesses the existential theorems of `Goals.lean` name.

Numbers are fixture labels: digests in the hundreds, keys in the tens,
witnesses from 1.
-/

namespace CardanoKeri.Freshness.Scenarios
open CardanoKeri.Freshness

/-- Requires no freshness (R2). -/
def lenient : Consumer := ⟨1, none, .latestEvent⟩
/-- Two witnesses, at most 3 old. -/
def strict : Consumer := ⟨2, some ⟨2, 3⟩, .establishment⟩
/-- Two witnesses, at most 10 old. -/
def patient : Consumer := ⟨3, some ⟨2, 10⟩, .establishment⟩
/-- An anchor consumer comparing the latest event: two witnesses, at most 5 old (R7). -/
def anchorLatest : Consumer := ⟨4, some ⟨2, 5⟩, .latestEvent⟩
/-- An anchor consumer comparing only the establishment event: two witnesses, at most 5 old. -/
def anchorEstablishment : Consumer := ⟨5, some ⟨2, 5⟩, .establishment⟩
/-- Four witnesses, at most 10 old. -/
def fourWitnesses : Consumer := ⟨6, some ⟨4, 10⟩, .establishment⟩
/-- Five witnesses, at most 10 old. -/
def fiveWitnesses : Consumer := ⟨7, some ⟨5, 10⟩, .establishment⟩

structure Story where
  name : String
  said : Digest
  inception : KeyState
  receipts : List Witness
  /-- The registry's fault bound (principle XIV). -/
  faultBound : Nat := 0
  /-- The suspension claims' window and bond (R12). -/
  window : Time := 10
  bond : Nat := 5
  /-- The checkpoint's freeze bond `B`, paid at settlement and re-posted by a lifter (R17). -/
  freezeBond : Nat := 50
  willing : Bool
  witnessesPublic : Bool
  trunk : List Action
  /-- Steps refused at the trunk's last state, with the refusal each meets. -/
  forks : List (Action × Refusal)

def Story.start (st : Story) : State :=
  initial st.said st.inception st.receipts st.faultBound st.window st.bond st.freezeBond
    st.willing st.witnessesPublic

/-- The registration is one `Reach.initial` admits. -/
def Story.registered (st : Story) : Bool :=
  enrolled st.inception st.receipts st.window st.bond st.freezeBond

def Story.final (st : Story) : Except Refusal State := replay st.start st.trunk

def Story.forksHold (st : Story) : Bool :=
  match st.final with
  | .ok s => st.forks.all fun (a, r) => match step s a with
    | .error e => e == r
    | .ok _ => false
  | .error _ => false

def Story.trunkAccepted (st : Story) : Bool :=
  match st.final with
  | .ok _ => true
  | .error _ => false

def reply (w : Witness) (dt : Time) (f : Facts) : Reply := ⟨w, dt, f⟩

/-! ## 1. A leaked old key against a stale checkpoint (R1, R2, R5.1)

A controller that does not know Cardano exists (unwilling) rotates from key 10
to key 11. Nobody advances the checkpoint. Key 10 leaks. A consumer that
requires no freshness accepts the attacker's spend; a consumer that requires
two witnesses at most 3 old refuses it. -/

def roster3 : List Witness := [1, 2, 3]

def staleKeyBase : Story where
  name := ""
  said := 100
  inception := ⟨10, 11, roster3, 2⟩
  receipts := roster3
  willing := false
  witnessesPublic := true
  trunk := []
  forks := []

def staleKeyPrefix : List Action :=
  [.rotate 101 12 roster3 2 roster3, .tick 5, .leak 10]

/-- An honest reply after the rotation names it. -/
def honestAfterRotation : Reply := ⟨1, 7, ⟨1, 101, 1, 11, 12, roster3, 2⟩⟩
/-- A reply forged with a compromised witness key, naming the stale state. -/
def forgedStale : Reply := ⟨1, 6, ⟨0, 100, 0, 10, 11, roster3, 2⟩⟩
def forgedAttestation : Attestation := ⟨0, 100, 0, 10, 11, 6, 1⟩

def staleKey : Story := { staleKeyBase with
  name := "leaked-old-key-stale-checkpoint"
  trunk := staleKeyPrefix ++ [.spend lenient .attacker 10 100 none]
  forks := [
    (.spend strict .attacker 10 100 none, .noAttestation),
    (.mint .attacker 100 [honestAfterRotation], .replyNotHeld)] }

/-- The attacker gets an honest reply: it names the rotation, so the mint refuses (R9). -/
def staleKeyHonestReply : Story := { staleKeyBase with
  name := "honest-reply-names-the-rotation"
  trunk := staleKeyPrefix ++ [.query .attacker 1]
  forks := [(.mint .attacker 100 [honestAfterRotation], .notCheckpointState)] }

/-- With one witness key the attacker mints a one-witness attestation; the
strict consumer requires two. -/
def staleKeyOneForgery : Story := { staleKeyBase with
  name := "one-compromised-witness"
  trunk := staleKeyPrefix ++ [.compromise 1, .forge 1 6 forgedStale.facts,
    .mint .attacker 100 [forgedStale]]
  forks := [(.spend strict .attacker 10 100 (some forgedAttestation), .tooFewWitnesses)] }

/-- A hunter advances the checkpoint: key 10 no longer signs for anyone. -/
def staleKeyAdvanced : Story := { staleKeyBase with
  name := "hunter-advances-past-the-rotation"
  trunk := staleKeyPrefix ++ [.advance .hunter 1]
  forks := [(.spend lenient .attacker 10 100 none, .notCheckpointKey)] }

/-- A competitor opens a suspension claim on the healthy checkpoint with a rotation the
registry can follow. Within the window the hunter shows the outgoing-quorum
receipts: the checkpoint advances to the rotation, the claim fails and the
competitor's bond is paid to the hunter (R12, R13). -/
def healthyClaimRefuted : Story := { staleKeyBase with
  name := "healthy-checkpoint-claim-refuted"
  trunk := staleKeyPrefix ++ [.suspend .attacker 1, .refute .hunter 1]
  forks := [
    (.settle .hunter, .noClaim),
    (.spend lenient .attacker 10 100 none, .notCheckpointKey)] }

/-- While the claim is open the old key is refused, before the bet ends (R13). -/
def healthyClaimOpen : Story := { staleKeyBase with
  name := "claim-open-keys-refused"
  trunk := staleKeyPrefix ++ [.suspend .attacker 1]
  forks := [(.spend lenient .attacker 10 7 none, .keysRetired)] }

/-- A competitor claims a healthy checkpoint, withholding the receipts, and
takes down the only public source of them: the witnesses stop answering
outsiders, so no hunter can refute. The willing controller refutes on chain
with its own witnesses' receipts and takes the bond (R14). -/
def endpointBase : Story where
  name := ""
  said := 200
  inception := ⟨20, 21, roster3, 2⟩
  receipts := roster3
  willing := true
  witnessesPublic := true
  trunk := []
  forks := []

def endpointDown : Story := { endpointBase with
  name := "endpoint-down-no-hunter-refutes"
  trunk := [.rotate 201 22 roster3 2 roster3, .suspend .attacker 1, .setPublic false]
  forks := [(.refute .hunter 1, .withheld)] }

def endpointDownControllerRefutes : Story := { endpointBase with
  name := "endpoint-down-controller-refutes"
  trunk := endpointDown.trunk ++ [.refute .controller 1]
  forks := [(.settle .hunter, .noClaim)] }

/-- The same claim, refuted by advancing past the rotation (R12). -/
def healthyClaimAdvanced : Story := { staleKeyBase with
  name := "healthy-checkpoint-claim-refuted-by-advance"
  trunk := staleKeyPrefix ++ [.suspend .attacker 1, .advance .hunter 1]
  forks := [
    (.settle .hunter, .noClaim),
    (.spend lenient .attacker 10 100 none, .notCheckpointKey)] }

/-- Nobody refutes before the settlement: the healthy checkpoint is suspended (R12,
the ground as worded). -/
def healthyClaimUnrefuted : Story := { staleKeyBase with
  name := "healthy-checkpoint-suspended-without-a-refuter"
  trunk := staleKeyPrefix ++ [.suspend .attacker 1, .tick 10, .settle .hunter]
  forks := [
    (.refute .hunter 1, .noClaim),
    (.advance .hunter 1, .suspendedCheckpoint)] }

/-- Later the hunter shows the outgoing-quorum receipts: the checkpoint is
lifted at the rotation and the hunter re-posts the freeze bond; the
suspender keeps the payout and the old key still signs for nobody (R15). -/
def healthyLifted : Story := { staleKeyBase with
  name := "healthy-checkpoint-lifted-after-settlement"
  trunk := healthyClaimUnrefuted.trunk ++ [.lift .hunter]
  forks := [
    (.spend lenient .attacker 10 20 none, .notCheckpointKey),
    (.lift .hunter, .notSuspended)] }

/-- After the window but before anyone settles, the hunter still refutes: the
settlement transaction, not the deadline, ends refutation (R15). -/
def lateRefutation : Story := { staleKeyBase with
  name := "late-refutation-before-settlement"
  trunk := staleKeyPrefix ++ [.suspend .attacker 1, .tick 10, .refute .hunter 1]
  forks := [(.settle .hunter, .noClaim)] }

/-- A willing controller with private witnesses, witness 3 receipting the
inception late: it mints from the replies of 1 and 3 it holds. A list naming
witness 2, whose reply it does not hold, is refused: a mint counts only the
replies it receives, held before it (R3, R4). -/
def heldFacts : Facts := ⟨0, 100, 0, 10, 11, roster3, 2⟩
def mintHeld : Story := { staleKeyBase with
  name := "mint-counts-only-held-replies"
  receipts := [1, 2]
  willing := true
  witnessesPublic := false
  trunk := [.query .controller 1, .receipt 0 [3], .query .controller 3,
    .mint .controller 4 [⟨1, 1, heldFacts⟩, ⟨3, 3, heldFacts⟩]]
  forks := [(.mint .controller 5 [⟨1, 1, heldFacts⟩, ⟨2, 5, heldFacts⟩], .replyNotHeld)] }

/-- An attacker claims a suspension of a healthy checkpoint, hiding the
outgoing-quorum receipts; a hunter presents them and the claim never settles
(R19). -/
def forgedSuspension : Story := { staleKeyBase with
  name := "forged-suspension-never-settles"
  trunk := staleKeyPrefix ++ [.suspend .attacker 1, .refute .hunter 1, .tick 20]
  forks := [
    (.settle .hunter, .noClaim),
    (.suspend .attacker 1, .notFollowingRotation)] }

/-- A reply forged with a compromised witness key reports another roster: the
mint compares it with the checkpoint's and refuses (R9). -/
def forgedRoster : Story := { staleKeyBase with
  name := "forged-roster-refused"
  trunk := staleKeyPrefix ++ [.compromise 1, .forge 1 6 ⟨0, 100, 0, 10, 11, [88], 2⟩]
  forks := [(.mint .attacker 7 [⟨1, 6, ⟨0, 100, 0, 10, 11, [88], 2⟩⟩], .notCheckpointState)] }

/-- A complete handover receipted by both rosters: outgoing witnesses 1 and 2,
incoming 4 and 5. The registry follows it (principle XIV, R11). -/
def handover : Story := { staleKeyBase with
  name := "handover-with-both-quorums"
  trunk := [.rotate 101 12 [4, 5, 6] 2 [1, 2, 4, 5], .advance .hunter 1]
  forks := [(.suspend .hunter 1, .notFollowingRotation)] }

/-! ## 2. Witnesses that lag (R10)

Twelve witnesses with threshold eight. The rotation keeps the roster and
witnesses 9 to 12 never receipt it. Their honest replies, dated now, still
name the old state. The attacker mints an attestation counting those four; a
consumer requiring four accepts the leaked key, one requiring five refuses. -/

def roster12 : List Witness := List.range' 1 12
def laggingFacts : Facts := ⟨0, 500, 0, 50, 51, roster12, 8⟩
def laggingReplies : List Reply := [(9, 7), (10, 8), (11, 9), (12, 10)].map fun (w, t) => reply w t laggingFacts
def laggingAttestation : Attestation := ⟨0, 500, 0, 50, 51, 7, 4⟩

def lagging : Story where
  name := "four-lagging-witnesses"
  said := 500
  inception := ⟨50, 51, roster12, 8⟩
  receipts := roster12
  willing := false
  witnessesPublic := true
  trunk := [.rotate 501 52 roster12 8 (List.range' 1 8), .tick 5, .leak 50,
    .query .attacker 9, .query .attacker 10, .query .attacker 11, .query .attacker 12,
    .mint .attacker 100 laggingReplies,
    .spend fourWitnesses .attacker 50 17 (some laggingAttestation)]
  forks := [(.spend fiveWitnesses .attacker 50 17 (some laggingAttestation), .tooFewWitnesses)]

/-- The rotation replaces the whole roster: witnesses 1 to 5 are cut and never
see it. Their five honest stale replies satisfy a consumer requiring all five
witnesses the checkpoint lists. -/
def replacedFacts : Facts := ⟨0, 600, 0, 60, 61, [1, 2, 3, 4, 5], 4⟩
def replacedAttestation : Attestation := ⟨0, 600, 0, 60, 61, 7, 5⟩

def replacedRoster : Story where
  name := "rotation-replaces-the-roster"
  said := 600
  inception := ⟨60, 61, [1, 2, 3, 4, 5], 4⟩
  receipts := [1, 2, 3, 4, 5]
  willing := false
  witnessesPublic := true
  trunk := [.rotate 601 62 [6, 7, 8, 9, 10] 4 [6, 7, 8, 9], .tick 5, .leak 60,
    .query .attacker 1, .query .attacker 2, .query .attacker 3, .query .attacker 4,
    .query .attacker 5,
    .mint .attacker 100 ([1, 2, 3, 4, 5].map fun w => reply w (w + 6) replacedFacts),
    .spend fiveWitnesses .attacker 60 17 (some replacedAttestation)]
  forks := [(.advance .hunter 1, .notJointlyConfirmed)]

/-- The registry cannot follow the rotation. The hunter claims the checkpoint
suspended with it; nobody can refute the claim. -/
def replacedRosterClaimed : Story := { replacedRoster with
  name := "rotation-replaces-the-roster-claimed"
  trunk := replacedRoster.trunk ++ [.suspend .hunter 1]
  forks := [
    (.spend fiveWitnesses .attacker 60 17 (some replacedAttestation), .keysRetired),
    (.refute .hunter 1, .notJointlyConfirmed),
    (.advance .hunter 1, .notJointlyConfirmed),
    (.settle .hunter, .windowOpen)] }

/-- After the window the claim settles: the checkpoint is suspended as
superseded and the old key signs for nobody (R11, R12). -/
def replacedRosterSuspended : Story := { replacedRoster with
  name := "rotation-replaces-the-roster-suspended"
  trunk := replacedRoster.trunk ++ [.suspend .hunter 1, .tick 10, .settle .hunter]
  forks := [
    (.lift .hunter, .notJointlyConfirmed),
    (.spend fiveWitnesses .attacker 60 17 (some replacedAttestation), .suspendedCheckpoint),
    (.spend lenient .attacker 60 7 none, .suspendedCheckpoint),
    (.consume lenient .hunter 0 (.valid 7) 7 none, .suspendedCheckpoint),
    (.advance .hunter 1, .suspendedCheckpoint)] }

/-- Later the cut witnesses 1 to 3 receipt the handover after all: the outgoing
quorum is complete and the suspension is lifted (principle XIV: later evidence
may complete a missing quorum; R15). -/
def lateReceiptsLift : Story := { replacedRoster with
  name := "late-receipts-lift-the-suspension"
  trunk := replacedRoster.trunk ++ [.suspend .hunter 1, .tick 10, .settle .hunter,
    .receipt 1 [1, 2, 3], .lift .hunter]
  forks := [(.spend fiveWitnesses .attacker 60 100 (some replacedAttestation), .notCheckpointKey)] }

/-! ## 3. One attestation, two consumers (R3, R4)

A willing controller with private witnesses obtains three replies through its
own agent, mints once at time 0 and spends at time 5 with two consumers whose
maximum ages differ. -/

def reuseBase : Story where
  name := ""
  said := 200
  inception := ⟨20, 21, roster3, 2⟩
  receipts := roster3
  willing := true
  witnessesPublic := false
  trunk := []
  forks := []

def reuseFacts : Facts := ⟨0, 200, 0, 20, 21, roster3, 2⟩
def reuseReplies : List Reply := roster3.map fun w => reply w w reuseFacts
def reuseAttestation : Attestation := ⟨0, 200, 0, 20, 21, 1, 3⟩

def reusePrefix : List Action :=
  [.query .controller 1, .query .controller 2, .query .controller 3,
   .mint .controller 4 reuseReplies, .tick 5]

def reuse : Story := { reuseBase with
  name := "one-attestation-two-maximum-ages"
  trunk := reusePrefix ++ [.spend patient .controller 20 11 (some reuseAttestation)]
  forks := [
    (.spend strict .controller 20 11 (some reuseAttestation), .tooOld),
    (.query .hunter 1, .privateWitnesses)] }

/-! ## 4. An attestation stops matching once the checkpoint advances (R3, R9) -/

def advancedFacts : Facts := ⟨1, 201, 1, 21, 22, roster3, 2⟩
def advancedReplies : List Reply := [1, 2].map fun w => reply w (w + 11) advancedFacts
def advancedAttestation : Attestation := ⟨1, 201, 1, 21, 22, 12, 2⟩

def advanced : Story := { reuseBase with
  name := "advance-retires-the-attestation"
  trunk := reusePrefix ++ [.rotate 201 22 roster3 2 roster3, .advance .controller 1,
    .query .controller 1, .query .controller 2, .mint .controller 14 advancedReplies,
    .spend patient .controller 21 22 (some advancedAttestation)]
  forks := [(.spend patient .controller 21 22 (some reuseAttestation), .notCheckpointState)] }

/-! ## 5. An unwilling authority with public witnesses (R5.2, R6, R7)

The authority issues credential 7, revokes it in an interaction event, rotates,
then approves delegate 9. A hunter reads its public witnesses. -/

def roster5 : List Witness := [1, 2, 3, 4, 5]

def authorityBase : Story where
  name := ""
  said := 300
  inception := ⟨30, 31, roster5, 4⟩
  receipts := roster5
  willing := false
  witnessesPublic := true
  trunk := []
  forks := []

def revokedFacts : Facts := ⟨2, 302, 0, 30, 31, roster5, 4⟩
def revokedReplies : List Reply := [1, 2].map fun w => reply w (w + 15) revokedFacts
def revokedAttestation : Attestation := ⟨2, 302, 0, 30, 31, 16, 2⟩

def authorityRevocation : List Action :=
  [.interact 301 [.issue 7] roster5, .tick 3, .interact 302 [.revoke 7] roster5, .tick 10,
   .query .hunter 1, .query .hunter 2, .mint .hunter 18 revokedReplies]

/-- The establishment-only consumer accepts a credential revoked ten instants
earlier: the attestation is young and names the unchanged keys. -/
def missedRevocation : Story := { authorityBase with
  name := "establishment-only-misses-the-revocation"
  trunk := authorityRevocation ++
    [.consume anchorEstablishment .hunter 1 (.valid 7) 21 (some revokedAttestation)]
  forks := [
    (.consume anchorLatest .hunter 1 (.valid 7) 21 (some revokedAttestation), .notLatestEvent),
    (.consume anchorLatest .hunter 2 (.valid 7) 21 (some revokedAttestation), .notAnchored),
    (.spend lenient .controller 30 21 none, .cannotSign)] }

/-- The stale checkpoint cannot read the delegation made under the new keys
(starve) until the hunter advances it. -/
def starvedDelegation : Story := { authorityBase with
  name := "stale-authority-starves-a-delegation"
  trunk := authorityRevocation ++ [.rotate 303 32 roster5 4 roster5,
    .interact 304 [.delegate 9] roster5,
    .advance .hunter 3, .consume lenient .hunter 4 (.delegated 9) 22 none] }

def starvedBeforeAdvance : Story := { authorityBase with
  name := "delegation-refused-before-the-advance"
  trunk := authorityRevocation ++ [.rotate 303 32 roster5 4 roster5,
    .interact 304 [.delegate 9] roster5]
  forks := [
    (.consume lenient .hunter 4 (.delegated 9) 22 none, .signedByLaterKeys),
    (.advance .controller 3, .unwillingController)] }

/-! ## 6. The same authority with private witnesses (R7)

Its agent serves the log up to the issuance and withholds the revocation. A
hundred instants later a consumer requiring no freshness still accepts the
revoked credential; a consumer requiring freshness accepts nothing, since no
third party obtains a reply. -/

def privateBase : Story where
  name := ""
  said := 400
  inception := ⟨40, 41, roster3, 2⟩
  receipts := roster3
  willing := false
  witnessesPublic := false
  trunk := []
  forks := []

def privatePrefix : List Action :=
  [.interact 401 [.issue 7] roster3, .serve 2, .interact 402 [.revoke 7] roster3, .tick 100]

def privateAuthority : Story := { privateBase with
  name := "private-witnesses-unbounded-drag"
  trunk := privatePrefix ++ [.consume lenient .hunter 1 (.valid 7) 103 none]
  forks := [
    (.consume lenient .hunter 2 (.valid 7) 104 none, .withheld),
    (.query .hunter 1, .privateWitnesses),
    (.consume anchorLatest .hunter 1 (.valid 7) 104 none, .noAttestation)] }

def publicFacts : Facts := ⟨2, 402, 0, 40, 41, roster3, 2⟩
def publicAttestation : Attestation := ⟨2, 402, 0, 40, 41, 104, 2⟩

/-- The witnesses turn public: the hunter reads the revocation and attests it. -/
def privateTurnsPublic : Story := { privateBase with
  name := "public-witnesses-bound-the-drag"
  trunk := privatePrefix ++ [.setPublic true, .query .hunter 1, .query .hunter 2,
    .mint .hunter 106 ([1, 2].map fun w => reply w (w + 103) publicFacts)]
  forks := [
    (.consume anchorLatest .hunter 2 (.valid 7) 107 (some publicAttestation), .notAnchored),
    (.consume anchorLatest .hunter 1 (.valid 7) 107 (some publicAttestation), .notLatestEvent)] }

def all : List Story :=
  [staleKey, staleKeyHonestReply, staleKeyOneForgery, staleKeyAdvanced, lagging, replacedRoster,
   replacedRosterClaimed, replacedRosterSuspended, healthyClaimOpen, healthyClaimRefuted,
   healthyClaimAdvanced, endpointDown, endpointDownControllerRefutes, healthyLifted,
   healthyClaimUnrefuted, lateRefutation, forgedRoster, handover, lateReceiptsLift,
   forgedSuspension, mintHeld,
   reuse, advanced, missedRevocation, starvedDelegation, starvedBeforeAdvance, privateAuthority,
   privateTurnsPublic]

#guard all.all Story.registered
#guard all.all Story.trunkAccepted
#guard all.all Story.forksHold
#guard all.length = 28

/-! Controls: the checks return `false` on a wrong expectation. -/
#guard !({ staleKey with forks := [(Action.spend strict .attacker 10 7 none, .tooOld)] }).forksHold
#guard !({ staleKey with trunk := staleKey.trunk ++ [Action.spend strict .attacker 10 7 none] }).trunkAccepted
#guard !({ staleKey with receipts := [1] }).registered
#guard !({ staleKey with window := 0 }).registered
#guard !({ staleKey with bond := 0 }).registered
#guard !({ staleKey with freezeBond := 0 }).registered
#guard !({ staleKey with inception := ⟨10, 11, [], 0⟩, receipts := [] }).registered
#guard !({ staleKey with inception := ⟨10, 11, roster3, 0⟩ }).registered

end CardanoKeri.Freshness.Scenarios
