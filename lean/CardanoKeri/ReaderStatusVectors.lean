import CardanoKeri.ReaderStatus
import CardanoKeri.CheckpointDatumVectors
import CardanoKeri.CheckpointSuspensionDatumProofs

/-! Vectors of the reader's status (#353).

One context (the transferable identifier of `consumer-identity-vectors.json`
in its base registry) and, per row, the evidence a reader holds and the answer
the Lean classifier gives: the status, the custody it read, the leaf it
replayed from the registry's history, the holder it names and, for that
holder, the consumer predicate's verdict. The
interpretation is the concrete one: the identity bytes of #489, the version
2 datum decoder of #498 and the recorded decoder of the claimed and suspended
datums, so outputs carry real asset names and datum bytes.

A chain point is an identity; rows use small numbers. The checks run the
actual classifier; they are evidence over the listed rows, not a proof over
all evidence. -/
namespace CardanoKeri.ReaderStatus.Vectors
open Lean (Json toJson)
open CardanoKeri.Checkpoint
open CardanoKeri.Checkpoint.Suspension (SState Claim Rotation)
open CardanoKeri.ConsumerIdentity
open CardanoKeri.ConsumerIdentity.Bytes
open CardanoKeri.ConsumerIdentity.Bytes.Vectors (toHex ofHex field str policyHex txHex aidE aidE2 aidB)
open CardanoKeri.CheckpointDatum
open CardanoKeri.CheckpointDatum.Vectors (simpleKeys refundBytes natJson hexJson)

/-! ## The context -/

/-- Twenty-eight bytes of a script hash or credential. -/
def hash28 (seed : Nat) : List Nat := (List.range 28).map fun n => (seed * 17 + n * 5) % 256

/-- A 32-byte transaction id. -/
def txId (seed : Nat) : List Nat := (List.range 32).map fun n => (seed * 13 + n * 3) % 256

def release (statePolicy : Nat) : AH.PublishedRelease :=
  { applicationPolicy := pack (hash28 1), applicationCredential := pack (hash28 2),
    stateProgram := pack (hash28 3), statePolicy := statePolicy }

/-- The context of every row: the base registry of the identity vectors and
their transferable identifier, with a full release and checkpoint credential. -/
def contextFor (aid : String) : Except String Context := do
  let base ← ConsumerIdentity.Bytes.Vectors.context ⟨policyHex, ConsumerIdentity.Bytes.Vectors.applicationHex, txHex, 0, aid⟩
  pure { base with release := release base.release.statePolicy,
                   checkpointCredential := pack (hash28 4) }

def params : Params := { D := 3, B := 2, P := 1, W := 10, hD := by decide, hB := by decide }

/-- The concrete interpretation. Its law is `baseAgrees_holds` on the
`Data` both decoders read from the same bytes. -/
def i : RecordedInterpretation where
  toIdentityInterpretation := CheckpointDatum.interpretation
  decodeRecorded _ r := (ofBytes? (unpack r)).bind CheckpointSuspensionDatum.decodeRecorded
  base := by
    intro release raw aid s
    show (ofBytes? (unpack raw)).bind CheckpointSuspensionDatum.decodeRecorded =
        some (aid, .base s) ↔
      (ofBytes? (unpack raw)).bind CheckpointDatum.decodeData = some ⟨aid, s⟩
    cases ofBytes? (unpack raw) with
    | none => simp
    | some d => exact CheckpointSuspensionDatum.baseAgrees_holds d aid s

/-! ## Outputs and observations -/

def refund : Addr := pack (refundBytes 57)

def mature : Live := ⟨7, 3, false, false, 100, refund, 0, false⟩

/-- A checkpoint output of `c` carrying the datum of `state` written for `aid`. -/
def checkpointOutput (c : Context) (aid : AID) (state : State) (tx : Nat) :
    Except String AH.ObservedOutput := do
  let some d := datum aid simpleKeys state | throw "no datum for this state"
  pure { reference := ⟨pack (txId tx), 0⟩, credential := c.checkpointCredential,
         lovelace := 5000000, datum := .application (raw d),
         assets := [(representativeAsset i c, 1)] }

/-- A checkpoint output of `c` carrying the recorded datum of `state` written
for `aid`, claimed and suspended forms included. -/
def recordedOutput (c : Context) (aid : AID) (state : SState) (tx : Nat) :
    Except String AH.ObservedOutput := do
  let some d := CheckpointSuspensionDatum.suspensionDatum aid simpleKeys state
    | throw "no datum for this state"
  pure { reference := ⟨pack (txId tx), 0⟩, credential := c.checkpointCredential,
         lovelace := 5000000, datum := .application (raw d),
         assets := [(representativeAsset i c, 1)] }

/-- The claimed rotation of the claimed and suspended rows. -/
def claimedRotation : Rotation := ⟨9, pack (txId 9)⟩

def claim : Claim := ⟨refund, claimedRotation, 150, 2⟩

/-- The termination request of `c`'s key. -/
def requestOutput (c : Context) (tx : Nat) : AH.ObservedOutput :=
  { reference := ⟨pack (txId tx), 1⟩, credential := c.release.applicationCredential,
    lovelace := 2000000, datum := .empty,
    assets := [(representativeAsset i c, 1),
      (SingularApplicationHeld.terminationApproval i.hash i.code c.release (registryAsset i c)
        (i.keyOf c.aid), 1)] }

def environment (c : Context) : Environment :=
  { network := c.network, release := some c.release,
    checkpointCredential := some c.checkpointCredential }

/-- The point every row asks at, and another point. -/
def here : ChainPoint := 7001
def elsewhere : ChainPoint := 6990

def holdingAt (c : Context) (holders : List AH.ObservedOutput) : HoldingObservation :=
  { point := here, asset := representativeAsset i c, holders }

/-- A registration of `key`. -/
def registers (key : Singular.Key) : KeyChange := .register key

/-- A termination of `key`. -/
def terminates (key : Singular.Key) : KeyChange := .terminate key

/-- A complete history of `c`'s registry through the asked point. -/
def historyAt (c : Context) (folds : List (List KeyChange)) : HistoryObservation :=
  { point := here, registry := registryAsset i c, complete := true, folds }

structure Case where
  id : String
  note : String
  now : Slot
  evidence : Evidence

def cases : Except String (List Case) := do
  let c ← contextFor aidE
  let other ← contextFor aidE2
  let third ← contextFor aidB
  let rival ← ConsumerIdentity.Bytes.Vectors.context ⟨policyHex, ConsumerIdentity.Bytes.Vectors.applicationHex, txHex, 1, aidE⟩
  let live ← checkpointOutput c c.aid (.checkpointLive mature) 1
  let frozen ← checkpointOutput c c.aid (.checkpointLive { mature with frozen := true }) 1
  let poisoned ← checkpointOutput c c.aid (.checkpointLive { mature with poisoned := true }) 1
  let convicted ← checkpointOutput c c.aid (.checkpointConvicted ⟨3, 7⟩) 2
  let request := requestOutput c 3
  let foreignDatum ← checkpointOutput c other.aid (.checkpointLive mature) 1
  let foreignPending ← checkpointOutput c other.aid (.checkpointConvicted ⟨3, 7⟩) 2
  let claimed ← recordedOutput c c.aid (.checkpointClaimed mature claim) 5
  let suspended ← recordedOutput c c.aid (.checkpointSuspended mature claimedRotation) 6
  let foreignClaimed ← recordedOutput c other.aid (.checkpointClaimed mature claim) 5
  let foreignSuspended ← recordedOutput c other.aid (.checkpointSuspended mature claimedRotation) 6
  let claimedPoisoned ← recordedOutput c c.aid (.checkpointClaimed { mature with poisoned := true } claim) 5
  let suspendedPoisoned ← recordedOutput c c.aid
    (.checkpointSuspended { mature with poisoned := true } claimedRotation) 6
  let k := i.keyOf c.aid
  let k2 := i.keyOf other.aid
  let k3 := i.keyOf third.aid
  -- Histories of the registry: the other identifier registered first in each.
  let unknownHistory := [[registers k2], [terminates k2]]
  let activeHistory := [[registers k2], [registers k]]
  let terminalHistory := [[registers k2], [registers k], [registers k3, terminates k]]
  let ev (holding : Option HoldingObservation) (history : Option HistoryObservation) : Evidence :=
    { point := here, environment := environment c, holding, history }
  let held (os : List AH.ObservedOutput) := some (holdingAt c os)
  let told (folds : List (List KeyChange)) := some (historyAt c folds)
  let part (folds : List (List KeyChange)) := some { historyAt c folds with complete := false }
  let row (id note : String) (evidence : Evidence) (now : Slot := 200) : Case :=
    { id, note, now, evidence }
  pure [
    row "checkpoint-live-holding-only" "one live checkpoint holds the asset; no history"
      (ev (held [live]) none),
    row "checkpoint-live-with-history" "one live checkpoint holds the asset and the history registers the key"
      (ev (held [live]) (told activeHistory)),
    row "checkpoint-live-young" "a live checkpoint read before its juvenility window ends: checkpoint live, not eligible"
      (ev (held [live]) none) 105,
    row "checkpoint-live-frozen" "a live checkpoint whose bond is frozen: checkpoint live, not eligible"
      (ev (held [frozen]) none),
    row "checkpoint-live-poisoned" "a live checkpoint its current keys have poisoned: checkpoint live, not eligible"
      (ev (held [poisoned]) none),
    row "checkpoint-live-history-observed-elsewhere" "a live checkpoint here and a history through another point that terminates the key: the history establishes nothing here"
      (ev (held [live]) (some { historyAt c terminalHistory with point := elsewhere })),
    row "checkpoint-convicted-convicted-output" "the convicted checkpoint holds the asset; no history"
      (ev (held [convicted]) none),
    row "checkpoint-convicted-convicted-output-with-history" "the convicted checkpoint holds the asset and the history registers the key"
      (ev (held [convicted]) (told activeHistory)),
    row "checkpoint-convicted-termination-request" "the termination request holds the asset; no history"
      (ev (held [request]) none),
    row "checkpoint-convicted-termination-request-with-history" "the termination request holds the asset and the history registers the key"
      (ev (held [request]) (told activeHistory)),
    row "checkpoint-live-incomplete-history" "a live checkpoint and a history that misses the fold that registered the key: the holder decides alone"
      (ev (held [live]) (some { historyAt c [[registers k2]] with complete := false })),
    row "checkpoint-live-incomplete-history-starting-late" "a live checkpoint and a history that starts after the registrations, so its first fold terminates another key it never saw registered: a registry before it makes it replay, so a gap and not a contradiction"
      (ev (held [live]) (part [[terminates k2]])),
    row "checkpoint-live-incomplete-history-registering-the-key" "a live checkpoint and an incomplete history that holds the key's registration and another key's registration and termination"
      (ev (held [live]) (part [[registers k2], [registers k, terminates k2]])),
    row "checkpoint-live-history-of-another-registry" "a live checkpoint and the complete history of another registry that terminates the key: it replays, and establishes nothing here"
      (ev (held [live]) (some { historyAt c terminalHistory with registry := registryAsset i rival })),
    row "checkpoint-live-incomplete-history-observed-elsewhere" "a live checkpoint here and an incomplete history through another point that terminates the key: it replays, and establishes nothing here"
      (ev (held [live]) (some { historyAt c [[terminates k]] with point := elsewhere, complete := false })),
    row "checkpoint-convicted-convicted-output-incomplete-history" "the convicted checkpoint and an incomplete history that terminates another key"
      (ev (held [convicted]) (part [[terminates k3], [registers k2]])),
    row "checkpoint-convicted-termination-request-incomplete-history" "the termination request and a history that is not complete: the holder decides alone"
      (ev (held [request]) (some { historyAt c [[registers k2]] with complete := false })),
    row "terminal-history-and-no-holder" "the history registers the key and a later fold terminates it beside another registration; no output holds the asset"
      (ev (held []) (told terminalHistory)),
    row "terminal-history-only" "the history terminates the key; no holding observation"
      (ev none (told terminalHistory)),
    row "terminal-holding-observed-elsewhere" "the history terminates the key here and a live checkpoint was seen at another point: the holding establishes nothing here"
      (ev (some { holdingAt c [live] with point := elsewhere }) (told terminalHistory)),
    row "never-registered-history-and-no-holder" "the history registers and terminates another identifier only; no output holds the asset"
      (ev (held []) (told unknownHistory)),
    row "never-registered-history-only" "the history never names the key; no holding observation"
      (ev none (told unknownHistory)),
    row "never-registered-no-fold" "the registry was created and has no fold yet; no output holds the asset"
      (ev (held []) (told [])),
    row "no-evidence" "neither observation is established" (ev none none),
    row "missing-token-alone" "no output holds the asset and no history is established: neither terminal nor never registered"
      (ev (held []) none),
    row "wrong-network" "a live checkpoint, on another network than the context's"
      { ev (held [live]) none with environment := { environment c with network := 1 } },
    row "unknown-release" "a live checkpoint, the release unresolved"
      { ev (held [live]) none with environment := { environment c with release := none } },
    row "other-release" "a live checkpoint, another release resolved"
      { ev (held [live]) none with environment :=
          { environment c with release := some { c.release with applicationPolicy := pack (hash28 9) } } },
    row "unresolved-checkpoint-credential" "a live checkpoint, the checkpoint credential unresolved"
      { ev (held [live]) none with environment := { environment c with checkpointCredential := none } },
    row "holding-observed-elsewhere" "a live checkpoint seen at another point than the asked one"
      (ev (some { holdingAt c [live] with point := elsewhere }) none),
    row "holding-of-another-asset" "the holders of another registry's asset for the same identifier"
      (ev (some { holdingAt c [live] with asset := representativeAsset i rival }) none),
    row "history-observed-elsewhere" "no holder here and a history through another point that terminates the key"
      (ev (held []) (some { historyAt c terminalHistory with point := elsewhere })),
    row "history-of-another-registry" "no holder here and the history of another registry that terminates the key"
      (ev (held []) (some { historyAt c terminalHistory with registry := registryAsset i rival })),
    row "history-starting-late" "no holder here and a history that misses the fold that registered the key: not complete"
      (ev (held []) (some { historyAt c [[registers k2]] with complete := false })),
    row "history-missing-a-fold" "no holder here and a history without the fold that terminated the key: not complete"
      (ev (held []) (some { historyAt c activeHistory with complete := false })),
    row "history-terminating-an-unregistered-key" "no holder here and a history whose first fold terminates the key: no accepted fold does that"
      (ev (held []) (told [[registers k2], [terminates k]])),
    row "history-registering-twice" "no holder here and a history that registers the key twice before terminating it"
      (ev (held []) (told [[registers k], [registers k], [terminates k]])),
    row "history-terminating-twice" "no holder here and a history that terminates the key twice"
      (ev (held []) (told [[registers k], [terminates k], [terminates k]])),
    row "history-registering-a-terminal-key" "a history that registers the key again after terminating it"
      (ev (held []) (told [[registers k], [terminates k], [registers k]])),
    row "history-with-an-empty-fold" "no holder here and a history with a fold that makes no change"
      (ev (held []) (told [[registers k], [], [terminates k]])),
    row "live-holder-broken-history" "a live checkpoint beside a complete history whose replay fails: a contradiction, whatever the holder shows"
      (ev (held [live]) (told [[registers k2], [terminates k]])),
    row "request-holder-broken-history" "the termination request beside a complete history that registers the key twice"
      (ev (held [request]) (told [[registers k], [registers k]])),
    row "live-holder-incomplete-history-with-an-empty-fold" "a live checkpoint beside an incomplete history of one fold that makes no change: no registry before it makes it replay"
      (ev (held [live]) (part [[]])),
    row "request-holder-incomplete-history-with-an-empty-fold" "the termination request beside an incomplete history with a fold that makes no change"
      (ev (held [request]) (part [[registers k2], []])),
    row "convicted-holder-incomplete-history-with-an-empty-fold" "the convicted checkpoint beside an incomplete history with a fold that makes no change"
      (ev (held [convicted]) (part [[], [registers k2]])),
    row "live-holder-incomplete-history-registering-twice" "a live checkpoint beside an incomplete history whose one fold registers another key twice"
      (ev (held [live]) (part [[registers k2, registers k2]])),
    row "live-holder-incomplete-history-terminating-twice" "a live checkpoint beside an incomplete history that terminates another key twice"
      (ev (held [live]) (part [[terminates k2], [terminates k2]])),
    row "live-holder-incomplete-history-registering-a-terminated-key" "a live checkpoint beside an incomplete history that registers another key after terminating it"
      (ev (held [live]) (part [[terminates k2], [registers k2]])),
    row "live-holder-incomplete-history-terminating-the-key" "a live checkpoint beside an incomplete history that terminates the identifier's key: the two contradict"
      (ev (held [live]) (part [[terminates k]])),
    row "request-holder-incomplete-history-terminating-the-key" "the termination request beside an incomplete history that registers and terminates the identifier's key"
      (ev (held [request]) (part [[registers k], [terminates k]])),
    row "incomplete-history-with-an-empty-fold-and-no-holder" "no holder here and an incomplete history with a fold that makes no change"
      (ev (held []) (part [[]])),
    row "live-holder-broken-history-of-another-registry" "a live checkpoint and the complete history of another registry with a fold that makes no change: no registry has that history, whatever it names"
      (ev (held [live]) (some { historyAt c [[]] with registry := registryAsset i rival })),
    row "live-holder-broken-history-observed-elsewhere" "a live checkpoint here and an incomplete history through another point whose fold registers a key twice"
      (ev (held [live]) (some { historyAt c [[registers k2, registers k2]] with point := elsewhere, complete := false })),
    row "request-holder-broken-complete-history-observed-elsewhere" "the termination request here and a history through another point that says it is complete and starts with a termination"
      (ev (held [request]) (some { historyAt c [[terminates k2]] with point := elsewhere })),
    row "two-holders" "two outputs hold the asset"
      (ev (held [live, { live with reference := ⟨pack (txId 4), 0⟩ }]) none),
    row "holder-quantity-two" "the one holder holds the asset twice"
      (ev (held [{ live with assets := [(representativeAsset i c, 2)] }]) none),
    row "holder-of-another-asset" "the one listed holder holds another registry's asset, not this one"
      (ev (held [{ live with assets := [(representativeAsset i rival, 1)] }]) none),
    row "holder-at-another-credential" "a live datum and the asset, not at the checkpoint credential"
      (ev (held [{ live with credential := pack (hash28 7) }]) none),
    row "holder-malformed-datum" "the holder's datum is a checkpoint datum missing its last byte"
      (ev (held [{ live with datum := match live.datum with
        | .application r => .application (pack (unpack r).dropLast)
        | d => d }]) none),
    row "holder-without-datum" "the holder at the checkpoint credential carries no datum"
      (ev (held [{ live with datum := .empty }]) none),
    row "holder-of-another-identifier" "the holder's datum is a live datum of another identifier"
      (ev (held [foreignDatum]) none),
    row "convicted-holder-of-another-identifier" "the holder's datum is a convicted datum of another identifier"
      (ev (held [foreignPending]) none),
    row "request-with-another-approval" "the termination request's shape with the approval of another identifier's key"
      (ev (held [{ request with assets := [(representativeAsset i c, 1),
        (SingularApplicationHeld.terminationApproval i.hash i.code c.release (registryAsset i c)
          k2, 1)] }]) none),
    row "request-without-approval" "an output at the application credential with the asset and no termination approval"
      (ev (held [{ request with assets := [(representativeAsset i c, 1)] }]) none),
    row "request-with-datum" "the termination request's assets under a datum"
      (ev (held [{ request with datum := live.datum }]) none),
    row "request-at-another-credential" "the termination request's shape, not at the application credential"
      (ev (held [{ request with credential := pack (hash28 7) }]) none),
    row "live-holder-terminal-history" "a live checkpoint against a history that terminates the key"
      (ev (held [live]) (told terminalHistory)),
    row "live-holder-unregistered-history" "a live checkpoint against a history that never registers the key"
      (ev (held [live]) (told unknownHistory)),
    row "convicted-holder-terminal-history" "the convicted checkpoint against a history that terminates the key"
      (ev (held [convicted]) (told terminalHistory)),
    row "request-holder-terminal-history" "the termination request against a history that terminates the key"
      (ev (held [request]) (told terminalHistory)),
    row "registered-history-and-no-holder" "the history registers the key and never terminates it, and no output holds the asset"
      (ev (held []) (told activeHistory)),
    row "registered-history-only" "the history registers the key; no holding observation: checkpoint live or checkpoint convicted is not decided"
      (ev none (told activeHistory)),
    row "checkpoint-claimed-holding-only" "one checkpoint with an open claim holds the asset; no history"
      (ev (held [claimed]) none),
    row "checkpoint-claimed-poisoned" "a claimed checkpoint its current keys have poisoned: claimed, and the consumer refuses it"
      (ev (held [claimedPoisoned]) none),
    row "checkpoint-claimed-with-history" "one claimed checkpoint holds the asset and the history registers the key"
      (ev (held [claimed]) (told activeHistory)),
    row "checkpoint-claimed-incomplete-history" "a claimed checkpoint and a history that misses the fold that registered the key: the holder decides alone"
      (ev (held [claimed]) (part [[registers k2]])),
    row "claimed-holder-terminal-history" "a claimed checkpoint against a history that terminates the key"
      (ev (held [claimed]) (told terminalHistory)),
    row "claimed-holder-of-another-identifier" "the holder's datum is a claimed datum of another identifier"
      (ev (held [foreignClaimed]) none),
    row "claimed-holder-at-another-credential" "a claimed datum and the asset, not at the checkpoint credential"
      (ev (held [{ claimed with credential := pack (hash28 7) }]) none),
    row "claimed-holder-quantity-two" "the one claimed holder holds the asset twice"
      (ev (held [{ claimed with assets := [(representativeAsset i c, 2)] }]) none),
    row "claimed-and-live-holders" "a claimed and a live checkpoint both hold the asset"
      (ev (held [claimed, live]) none),
    row "checkpoint-suspended-holding-only" "one suspended checkpoint holds the asset; no history"
      (ev (held [suspended]) none),
    row "checkpoint-suspended-poisoned" "a suspended checkpoint its current keys have poisoned: suspended, and the consumer refuses it"
      (ev (held [suspendedPoisoned]) none),
    row "checkpoint-suspended-with-history" "one suspended checkpoint holds the asset and the history registers the key"
      (ev (held [suspended]) (told activeHistory)),
    row "checkpoint-suspended-incomplete-history" "a suspended checkpoint and a history that misses the fold that registered the key: the holder decides alone"
      (ev (held [suspended]) (part [[registers k2]])),
    row "suspended-holder-terminal-history" "a suspended checkpoint against a history that terminates the key"
      (ev (held [suspended]) (told terminalHistory)),
    row "suspended-holder-of-another-identifier" "the holder's datum is a suspended datum of another identifier"
      (ev (held [foreignSuspended]) none),
    row "suspended-holder-at-another-credential" "a suspended datum and the asset, not at the checkpoint credential"
      (ev (held [{ suspended with credential := pack (hash28 7) }]) none),
    row "suspended-holder-quantity-two" "the one suspended holder holds the asset twice"
      (ev (held [{ suspended with assets := [(representativeAsset i c, 2)] }]) none),
    row "suspended-and-live-holders" "a suspended and a live checkpoint both hold the asset"
      (ev (held [suspended, live]) none)]

/-! ## Rendering -/

def tokenJson (t : Singular.TokenId) : Json :=
  Json.mkObj [("policy", hexJson (unpack t.policy)), ("name", hexJson (unpack t.name))]

def referenceJson (r : Singular.OutRef) : Json :=
  Json.mkObj [("transactionId", hexJson (unpack r.tx)), ("outputIndex", natJson r.index)]

def releaseJson (r : AH.PublishedRelease) : Json := Json.mkObj [
  ("applicationPolicy", hexJson (unpack r.applicationPolicy)),
  ("applicationCredential", hexJson (unpack r.applicationCredential)),
  ("stateProgram", hexJson (unpack r.stateProgram)),
  ("statePolicy", hexJson (unpack r.statePolicy))]

def datumJson : SingularApplicationHeld.OutputDatum → Json
  | .application r => Json.mkObj [("application", hexJson (unpack r))]
  | .empty => toJson "empty"
  | .root r => Json.mkObj [("root", natJson r)]
  | .configuration _ => toJson "configuration"
  | .locator seed application => Json.mkObj [("locator", Json.mkObj [
      ("seed", referenceJson seed), ("application", hexJson (unpack application))])]

def outputJson (o : AH.ObservedOutput) : Json := Json.mkObj [
  ("reference", referenceJson o.reference), ("credential", hexJson (unpack o.credential)),
  ("lovelace", natJson o.lovelace), ("datum", datumJson o.datum),
  ("assets", Json.arr (o.assets.map fun (t, q) => Json.mkObj [
    ("policy", hexJson (unpack t.policy)), ("name", hexJson (unpack t.name)),
    ("quantity", natJson q)]).toArray)]

def leafJson : Singular.Leaf → Json
  | .unknown => "unknown"
  | .known .active => "active"
  | .known .terminal => "terminal"
  | .known .absent => "absent"

def statusJson (status : Status) : Json := toJson status.word

def liveFields (l : Live) : List (String × Json) := [("sn", natJson l.sn), ("epoch", natJson l.epoch),
  ("poisoned", toJson l.poisoned), ("frozen", toJson l.frozen), ("bornAt", natJson l.bornAt),
  ("refundTo", hexJson (unpack l.refundTo)), ("toppedUp", toJson l.toppedUp)]

def rotationFields (r : Rotation) : List (String × Json) :=
  [("sn", natJson r.sn), ("digest", hexJson (unpack r.digest))]

def custodyJson : Custody → Json
  | .notEstablished => "not-established"
  | .noHolder => "no-holder"
  | .checkpointLive l => Json.mkObj [("checkpoint-live", Json.mkObj (liveFields l))]
  | .checkpointClaimed l k => Json.mkObj [("checkpoint-claimed", Json.mkObj (liveFields l ++ [("claim",
      Json.mkObj ([("suspender", hexJson (unpack k.suspender))] ++ rotationFields k.rotation ++
        [("openedAt", natJson k.openedAt), ("stake", natJson k.stake)]))]))]
  | .checkpointSuspended l r => Json.mkObj [("checkpoint-suspended",
      Json.mkObj (liveFields l ++ [("rotation", Json.mkObj (rotationFields r))]))]
  | .checkpointConvicted h => Json.mkObj [("checkpoint-convicted", Json.mkObj [("sn", natJson h.sn),
      ("epoch", natJson h.epoch)])]
  | .terminationRequest => "termination-request"
  | .inconsistent => "inconsistent"

def optionJson {α : Type} (f : α → Json) : Option α → Json
  | some a => f a
  | none => Json.null

def environmentJson (e : Environment) : Json := Json.mkObj [
  ("network", natJson e.network), ("release", optionJson releaseJson e.release),
  ("checkpointCredential", optionJson (fun n => hexJson (unpack n)) e.checkpointCredential)]

def changeJson : KeyChange → Json
  | .register key => Json.mkObj [("register", hexJson (unpack key))]
  | .terminate key => Json.mkObj [("terminate", hexJson (unpack key))]

def evidenceJson (ev : Evidence) : Json := Json.mkObj [
  ("point", natJson ev.point), ("environment", environmentJson ev.environment),
  ("holding", optionJson (fun h => Json.mkObj [("point", natJson h.point),
    ("asset", tokenJson h.asset), ("holders", Json.arr (h.holders.map outputJson).toArray)])
    ev.holding),
  ("history", optionJson (fun h => Json.mkObj [("point", natJson h.point),
    ("registry", tokenJson h.registry), ("complete", toJson h.complete),
    ("folds", Json.arr (h.folds.map fun changes =>
      Json.arr (changes.map changeJson).toArray).toArray)]) ev.history)]

def contextJson (aid : String) (c : Context) : Json := Json.mkObj [
  ("network", natJson c.network), ("release", releaseJson c.release),
  ("seed", referenceJson c.seed), ("aid", toJson aid),
  ("checkpointCredential", hexJson (unpack c.checkpointCredential))]

/-- The reader's answer on one evidence value: the status, the two readings,
the holder it names and the consumer predicate's verdict on that holder. -/
def answerJson (c : Context) (now : Slot) (ev : Evidence) : Json := Json.mkObj [
  ("status", statusJson (classify i c ev)),
  ("custody", custodyJson (holdingCustody i c ev)),
  ("leaf", optionJson leafJson (establishedLeaf i c ev)),
  ("admitsHolder", toJson (historyAdmitsHolder i c ev)),
  ("holder", optionJson (fun o => referenceJson o.reference) (holder i c ev)),
  ("eligible", optionJson (fun o => toJson (consumableHoldingB i c ev.environment params now o))
    (holder i c ev))]

def rowJson (c : Context) (k : Case) : Json := Json.mkObj [
  ("id", toJson k.id), ("note", toJson k.note), ("now", natJson k.now),
  ("evidence", evidenceJson k.evidence), ("answer", answerJson c k.now k.evidence)]

def table : Except String Json := do
  let c ← contextFor aidE
  let rows := (← cases).map (rowJson c)
  pure (Json.mkObj [
    ("description", toJson ("Vectors of the reader's status: for one context, the evidence a reader " ++
      "holds at a chain point and the answer: one of seven statuses, the custody read, the leaf " ++
      "replayed from the registry's history, the holder named and the consumer predicate's verdict " ++
      "on that holder.")),
    ("model", toJson "lean/CardanoKeri/ReaderStatus.lean"),
    ("identity", toJson "lean/consumer-identity-vectors.json: state policy, seed and the representative asset of the identifier"),
    ("datums", toJson "lean/checkpoint-datum-vectors.json: the version 2 checkpoint datum layout; lean/checkpoint-suspension-datum-vectors.json: the claimed and suspended forms"),
    ("singular", toJson "9607477bd9f70a24d04d847bb428f80e3c19f13b"),
    ("layout", Json.mkObj [
      ("point", toJson "the identity of a chain point; compared for equality only, never ordered or subtracted"),
      ("holding", toJson "null when not established; otherwise every unspent output holding the named asset at the named point"),
      ("history", toJson "null when the reader holds none; otherwise the named registry's folds through the named point, in order, each fold the list of its changes (register or terminate, with the key); complete is true when the folds are all of them from the registry's creation, false for a history that starts late or misses a fold"),
      ("answer.leaf", toJson "the leaf of the identifier's key replayed from a complete history: unknown, active or terminal; null when no leaf is established"),
      ("answer.admitsHolder", toJson "false when the history of the registry through the point refuses a holder: no members before its folds, none for a complete history, make them replay and leave the key active; true otherwise, and with no such history"),
      ("datum", toJson "empty, or the inline datum bytes of an application datum"),
      ("answer.custody", toJson "not-established, no-holder, checkpoint-live with the datum facts, checkpoint-claimed with the datum facts and the claim, checkpoint-suspended with the datum facts and the settled rotation, checkpoint-convicted with the key state, termination-request or inconsistent"),
      ("answer.holder", toJson "the reference of the one recognised holder, or null"),
      ("answer.eligible", toJson "the consumer predicate on that holder at the row's slot, or null")]),
    ("context", contextJson aidE c),
    ("derived", Json.mkObj [
      ("key", hexJson (unpack (i.keyOf c.aid))),
      ("registryAsset", tokenJson (registryAsset i c)),
      ("representativeAsset", tokenJson (representativeAsset i c)),
      ("terminationApproval", tokenJson (SingularApplicationHeld.terminationApproval i.hash i.code
        c.release (registryAsset i c) (i.keyOf c.aid)))]),
    ("params", Json.mkObj [("W", natJson params.W)]),
    ("statuses", toJson ([Status.checkpointLive, .checkpointClaimed, .checkpointSuspended, .checkpointConvicted, .keyTerminal, .neverRegistered,
      .readUnavailable].map Status.word)),
    ("rows", Json.arr rows.toArray)])

/-! ## Reading a scenario -/

def natOf (j : Json) (path : List String) : Except String Nat := do
  match ← field j path with
  | .str text => match text.toNat? with
    | some n => pure n
    | none => throw s!"not-a-number {path}"
  | n => Lean.fromJson? n

def bytesOf (j : Json) (path : List String) : Except String Nat := do
  pure (pack (← ofHex (← str j path)))

def tokenOf (j : Json) (path : List String) : Except String Singular.TokenId := do
  pure ⟨← bytesOf j (path ++ ["policy"]), ← bytesOf j (path ++ ["name"])⟩

def referenceOf (j : Json) (path : List String) : Except String Singular.OutRef := do
  pure ⟨← bytesOf j (path ++ ["transactionId"]), ← natOf j (path ++ ["outputIndex"])⟩

def releaseOf (j : Json) : Except String AH.PublishedRelease := do
  pure { applicationPolicy := ← bytesOf j ["applicationPolicy"],
         applicationCredential := ← bytesOf j ["applicationCredential"],
         stateProgram := ← bytesOf j ["stateProgram"], statePolicy := ← bytesOf j ["statePolicy"] }

def optionOf {α : Type} (j : Json) (path : List String) (f : Json → Except String α) :
    Except String (Option α) := do
  match ← field j path with
  | .null => pure none
  | found => pure (some (← f found))

def datumOf (j : Json) : Except String SingularApplicationHeld.OutputDatum := do
  match j with
  | .str "empty" => pure .empty
  | found => pure (.application (← bytesOf found ["application"]))

def outputOf (j : Json) : Except String AH.ObservedOutput := do
  let assets ← match ← field j ["assets"] with
    | .arr entries => entries.toList.mapM fun e => do
        pure ((← tokenOf e []), ← natOf e ["quantity"])
    | _ => throw "assets-not-a-list"
  pure { reference := ← referenceOf j ["reference"], credential := ← bytesOf j ["credential"],
         lovelace := ← natOf j ["lovelace"], datum := ← datumOf (← field j ["datum"]), assets }

def changeOf (j : Json) : Except String KeyChange := do
  match j.getObjVal? "register", j.getObjVal? "terminate" with
  | .ok _, .error _ => pure (.register (← bytesOf j ["register"]))
  | .error _, .ok _ => pure (.terminate (← bytesOf j ["terminate"]))
  | _, _ => throw "change-neither-register-nor-terminate"

def evidenceOf (j : Json) : Except String Evidence := do
  let environment : Environment := {
    network := ← natOf j ["environment", "network"],
    release := ← optionOf j ["environment", "release"] releaseOf,
    checkpointCredential := ← optionOf j ["environment", "checkpointCredential"]
      fun found => do pure (pack (← ofHex (← str found []))) }
  let holding ← optionOf j ["holding"] fun h => do
    let holders ← match ← field h ["holders"] with
      | .arr entries => entries.toList.mapM outputOf
      | _ => throw "holders-not-a-list"
    pure ({ point := ← natOf h ["point"], asset := ← tokenOf h ["asset"], holders } :
      HoldingObservation)
  let history ← optionOf j ["history"] fun h => do
    let folds ← match ← field h ["folds"] with
      | .arr entries => entries.toList.mapM fun fold => match fold with
        | .arr changes => changes.toList.mapM changeOf
        | _ => throw "fold-not-a-list"
      | _ => throw "folds-not-a-list"
    let complete : Bool ← Lean.fromJson? (← field h ["complete"])
    pure ({ point := ← natOf h ["point"], registry := ← tokenOf h ["registry"], complete, folds } :
      HistoryObservation)
  pure { point := ← natOf j ["point"], environment, holding, history }

def contextOf (j : Json) : Except String Context := do
  let aid ← str j ["aid"]
  unless ConsumerIdentity.Bytes.Vectors.qualifiedAid aid do throw s!"not-a-qualified-aid {aid}"
  pure { network := ← natOf j ["network"], release := ← releaseOf (← field j ["release"]),
         seed := ← referenceOf j ["seed"], aid := aidOfCesr aid,
         checkpointCredential := ← bytesOf j ["checkpointCredential"] }

/-- Answer one scenario: `{context, now, evidence}`, in the layout of the
table. The juvenility window is the table's. -/
def run (j : Json) : Except String Json := do
  pure (answerJson (← contextOf (← field j ["context"])) (← natOf j ["now"])
    (← evidenceOf (← field j ["evidence"])))

/-! ## Checking a committed table -/

def rowsOf (j : Json) : Except String (Array Json) := do
  match ← field j ["rows"] with
  | .arr a => pure a
  | _ => throw "no rows"

/-- The classifier's answer on the row's own committed evidence equals the
row's committed answer. -/
def answersRow (c : Context) (row : Json) : Except String Unit := do
  let id ← str row ["id"]
  let ev ← evidenceOf (← field row ["evidence"])
  unless answerJson c (← natOf row ["now"]) ev == (← field row ["answer"]) do
    throw s!"{id}: the committed evidence does not get the committed answer"

/-- A committed row equals the Lean's row of its id, and its own committed
evidence gets its committed answer. -/
def verifyRow (c : Context) (row : Json) : Except String Unit := do
  let id ← str row ["id"]
  let some k := (← cases).find? (·.id == id) | throw s!"{id}: no such case"
  unless row == rowJson c k do throw s!"{id}: differs from the Lean's row"
  answersRow c row

/-- Every leaf of every committed row except the free-text `id` and `note`,
changed in turn, must fail its row's verification. -/
def fieldControls (c : Context) (rs : Array Json) : Except String Nat := do
  let mut count := 0
  for row in rs do
    for path in CheckpointDatum.Vectors.leaves row [] do
      if path == ["id"] || path == ["note"] then continue
      match verifyRow c (CheckpointDatum.Vectors.mutateAt row path) with
      | .ok () => throw s!"changing {path} of {← str row ["id"]} still verifies"
      | .error _ => count := count + 1
  pure count

/-- The rows of each status, which must each be at least one. -/
def statusCounts (rs : Array Json) : Except String (List (String × Nat)) := do
  let names := [Status.checkpointLive, .checkpointClaimed, .checkpointSuspended, .checkpointConvicted, .keyTerminal, .neverRegistered,
    .readUnavailable].map Status.word
  let counted ← names.mapM fun name => do
    let n := (← rs.toList.filterM fun row => do pure ((← str row ["answer", "status"]) == name)).length
    if n == 0 then throw s!"no row is answered {name}"
    pure (name, n)
  unless (counted.map (·.2)).sum == rs.size do throw "a row has a status outside the seven"
  pure counted

def checkTable (j : Json) : Except String (Nat × List (String × Nat) × Nat) := do
  let committed ← rowsOf j
  unless j == (← table) do throw "committed table differs from the Lean's table"
  let c ← contextOf (← field j ["context"])
  unless decide (c = (← contextFor aidE)) do throw "the committed context does not read back"
  unless committed.size == (← cases).length do throw "row count differs from the Lean cases"
  for row in committed do verifyRow c row
  pure (committed.size, ← statusCounts committed, ← fieldControls c committed)

end CardanoKeri.ReaderStatus.Vectors
