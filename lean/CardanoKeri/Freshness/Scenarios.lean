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

structure Story where
  name : String
  start : State
  trunk : List Action
  /-- Steps refused at the trunk's last state, with the refusal each meets. -/
  forks : List (Action × Refusal)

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

/-! ## 1. A leaked old key against a stale checkpoint (R1, R2, R5.1)

A controller that does not know Cardano exists (unwilling) rotates from key 10
to key 11. Nobody advances the checkpoint. Key 10 leaks. A consumer that
requires no freshness accepts the attacker's spend; a consumer that requires
two witnesses at most 3 old refuses it whatever the attacker presents. -/

def staleKeyStart : State := initial 100 ⟨10, 11, [1, 2, 3]⟩ false true

def staleKeyPrefix : List Action :=
  [.rotate 101 12 [1, 2, 3], .tick 5, .leak 10]

/-- The attacker's reply from an honest witness names the rotation. -/
def honestAfterRotation : Reply := ⟨1, 6, ⟨1, 101, 1, 11, 12, [1, 2, 3]⟩⟩
/-- A reply forged with a compromised witness key, naming the stale state. -/
def forgedStale : Reply := ⟨1, 6, ⟨0, 100, 0, 10, 11, [1, 2, 3]⟩⟩
def forgedAttestation : Attestation := ⟨0, 100, 0, 10, 11, 6, 1⟩

def staleKey : Story where
  name := "leaked-old-key-stale-checkpoint"
  start := staleKeyStart
  trunk := staleKeyPrefix ++ [.spend lenient .attacker 10 7 none]
  forks := [
    (.spend strict .attacker 10 7 none, .noAttestation),
    (.mint .attacker 7 [honestAfterRotation], .replyNotHeld)]

/-- The attacker gets an honest reply: it names the rotation, so the mint refuses. -/
def staleKeyHonestReply : Story where
  name := "honest-reply-names-the-rotation"
  start := staleKeyStart
  trunk := staleKeyPrefix ++ [.query .attacker 1]
  forks := [(.mint .attacker 7 [honestAfterRotation], .notCheckpointState)]

/-- With one witness key the attacker mints a one-witness attestation; the
strict consumer requires two. -/
def staleKeyOneForgery : Story where
  name := "one-compromised-witness"
  start := staleKeyStart
  trunk := staleKeyPrefix ++ [.compromise 1, .forge 1 6 forgedStale.facts,
    .mint .attacker 7 [forgedStale]]
  forks := [(.spend strict .attacker 10 7 (some forgedAttestation), .tooFewWitnesses)]

/-- A hunter advances the checkpoint: key 10 no longer signs for anyone. -/
def staleKeyAdvanced : Story where
  name := "hunter-advances-past-the-rotation"
  start := staleKeyStart
  trunk := staleKeyPrefix ++ [.advance .hunter 1]
  forks := [(.spend lenient .attacker 10 7 none, .notCheckpointKey)]

/-! ## 2. One attestation, two consumers (R3)

A willing controller with private witnesses obtains three replies through its
own agent, mints once at time 0 and spends at time 5 with two consumers whose
maximum ages differ. -/

def reuseStart : State := initial 200 ⟨20, 21, [1, 2, 3]⟩ true false

def reply (w : Witness) (dt : Time) (f : Facts) : Reply := ⟨w, dt, f⟩
def reuseFacts : Facts := ⟨0, 200, 0, 20, 21, [1, 2, 3]⟩
def reuseReplies : List Reply := [1, 2, 3].map (reply · 0 reuseFacts)
def reuseAttestation : Attestation := ⟨0, 200, 0, 20, 21, 0, 3⟩

def reusePrefix : List Action :=
  [.query .controller 1, .query .controller 2, .query .controller 3,
   .mint .controller 1 reuseReplies, .tick 5]

def reuse : Story where
  name := "one-attestation-two-maximum-ages"
  start := reuseStart
  trunk := reusePrefix ++ [.spend patient .controller 20 6 (some reuseAttestation)]
  forks := [
    (.spend strict .controller 20 6 (some reuseAttestation), .tooOld),
    (.query .hunter 1, .privateWitnesses)]

/-! ## 3. An attestation stops matching once the checkpoint advances (R3) -/

def advancedFacts : Facts := ⟨1, 201, 1, 21, 22, [1, 2, 3]⟩
def advancedReplies : List Reply := [1, 2].map (reply · 6 advancedFacts)
def advancedAttestation : Attestation := ⟨1, 201, 1, 21, 22, 6, 2⟩

def advanced : Story where
  name := "advance-retires-the-attestation"
  start := reuseStart
  trunk := reusePrefix ++ [.rotate 201 22 [1, 2, 3], .advance .controller 1,
    .query .controller 1, .query .controller 2, .mint .controller 6 advancedReplies,
    .spend patient .controller 21 6 (some advancedAttestation)]
  forks := [(.spend patient .controller 21 6 (some reuseAttestation), .notCheckpointState)]

/-! ## 4. An unwilling authority with public witnesses (R5.2, R6, R7)

The authority issues credential 7, revokes it ten instants later in an
interaction event, rotates, then approves delegate 9. A hunter reads its
public witnesses. -/

def authorityStart : State := initial 300 ⟨30, 31, [1, 2, 3, 4, 5]⟩ false true

def revokedFacts : Facts := ⟨2, 302, 0, 30, 31, [1, 2, 3, 4, 5]⟩
def revokedReplies : List Reply := [1, 2].map (reply · 15 revokedFacts)
def revokedAttestation : Attestation := ⟨2, 302, 0, 30, 31, 15, 2⟩

def authorityRevocation : List Action :=
  [.interact 301 [.issue 7], .tick 3, .interact 302 [.revoke 7], .tick 10,
   .query .hunter 1, .query .hunter 2, .mint .hunter 15 revokedReplies]

/-- The establishment-only consumer accepts a credential revoked ten instants
earlier: the attestation is young and names the unchanged keys. -/
def missedRevocation : Story where
  name := "establishment-only-misses-the-revocation"
  start := authorityStart
  trunk := authorityRevocation ++
    [.consume anchorEstablishment .hunter 1 (.valid 7) 16 (some revokedAttestation)]
  forks := [
    (.consume anchorLatest .hunter 1 (.valid 7) 16 (some revokedAttestation), .notLatestEvent),
    (.consume anchorLatest .hunter 2 (.valid 7) 16 (some revokedAttestation), .notAnchored),
    (.spend lenient .controller 30 16 none, .cannotSign)]

/-- The stale checkpoint cannot read the delegation made under the new keys
(starve) until the hunter advances it. -/
def starvedDelegation : Story where
  name := "stale-authority-starves-a-delegation"
  start := authorityStart
  trunk := authorityRevocation ++ [.rotate 303 32 [1, 2, 3, 4, 5], .interact 304 [.delegate 9],
    .advance .hunter 3, .consume lenient .hunter 4 (.delegated 9) 17 none]
  forks := []

def starvedBeforeAdvance : Story where
  name := "delegation-refused-before-the-advance"
  start := authorityStart
  trunk := authorityRevocation ++ [.rotate 303 32 [1, 2, 3, 4, 5], .interact 304 [.delegate 9]]
  forks := [
    (.consume lenient .hunter 4 (.delegated 9) 17 none, .signedByLaterKeys),
    (.advance .controller 3, .unwillingController)]

/-! ## 5. The same authority with private witnesses (R7)

Its agent serves the log up to the issuance and withholds the revocation. A
hundred instants later a consumer requiring no freshness still accepts the
revoked credential; a consumer requiring freshness accepts nothing, since no
third party obtains a reply. -/

def privateStart : State := initial 400 ⟨40, 41, [1, 2, 3]⟩ false false

def privateAuthority : Story where
  name := "private-witnesses-unbounded-drag"
  start := privateStart
  trunk := [.interact 401 [.issue 7], .serve 2, .interact 402 [.revoke 7], .tick 100,
    .consume lenient .hunter 1 (.valid 7) 102 none]
  forks := [
    (.consume lenient .hunter 2 (.valid 7) 102 none, .withheld),
    (.query .hunter 1, .privateWitnesses),
    (.consume anchorLatest .hunter 1 (.valid 7) 102 none, .noAttestation)]

def publicFacts : Facts := ⟨2, 402, 0, 40, 41, [1, 2, 3]⟩
def publicAttestation : Attestation := ⟨2, 402, 0, 40, 41, 102, 2⟩

/-- The witnesses turn public: the hunter reads the revocation and attests it. -/
def privateTurnsPublic : Story where
  name := "public-witnesses-bound-the-drag"
  start := privateStart
  trunk := [.interact 401 [.issue 7], .serve 2, .interact 402 [.revoke 7], .tick 100,
    .setPublic true, .query .hunter 1, .query .hunter 2,
    .mint .hunter 102 ([1, 2].map (reply · 102 publicFacts))]
  forks := [
    (.consume anchorLatest .hunter 2 (.valid 7) 102 (some publicAttestation), .notAnchored),
    (.consume anchorLatest .hunter 1 (.valid 7) 102 (some publicAttestation), .notLatestEvent)]

def all : List Story :=
  [staleKey, staleKeyHonestReply, staleKeyOneForgery, staleKeyAdvanced, reuse, advanced,
   missedRevocation, starvedDelegation, starvedBeforeAdvance, privateAuthority,
   privateTurnsPublic]

#guard all.all Story.trunkAccepted
#guard all.all Story.forksHold
#guard all.length = 11

/-! Controls: the two checks return `false` on a wrong expectation. -/
#guard !({ staleKey with forks := [(Action.spend strict .attacker 10 7 none, .tooOld)] }).forksHold
#guard !({ staleKey with trunk := staleKey.trunk ++ [Action.spend strict .attacker 10 7 none] }).trunkAccepted

end CardanoKeri.Freshness.Scenarios
