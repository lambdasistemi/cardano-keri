import CardanoKeri.CheckpointSuspensionDatumProofs
import CardanoKeri.CheckpointDatumVectors

/-! Vectors of the claimed and suspended checkpoint datums.

Accepted rows fix a state of the suspended machine, the AID and the key
material, and give the serialised datum, what the recorded reader returns and
the two consumer verdicts over the datum: keys (the version 2 decoder) and
anchored content. Refused rows give a serialised datum every reader refuses,
each a named change of a written datum. Checks run the actual decoders; they
are evidence over the listed inputs, not a proof over all inputs. -/
namespace CardanoKeri.CheckpointSuspensionDatum.Vectors
open Lean (Json toJson)
open CardanoKeri.Checkpoint
open CardanoKeri.Checkpoint.Suspension
open CardanoKeri.ConsumerIdentity
open CardanoKeri.ConsumerIdentity.Bytes
open CardanoKeri.ConsumerIdentity.Bytes.Vectors (toHex ofHex field str aidE aidE2 aidB)
open CardanoKeri.CheckpointDatum
open CardanoKeri.CheckpointDatum.Vectors (params key refundBytes simpleKeys richKeys natJson hexJson
  stateJson keysJson rows leaves mutateAt fieldControls paths replaceAt)

/-! ## Cases -/

def aidNumber (aid : String) : AID := pack (utf8 aid)

structure Accepted where
  id : String
  note : String
  aid : String
  state : SState
  keys : KeyMaterial
  now : Slot

def tipAt (sn epoch : Nat) (poisoned frozen : Bool) : Live :=
  ⟨sn, epoch, poisoned, frozen, 100, pack (refundBytes 57), 5000000, false⟩

def claim : Claim := ⟨pack (refundBytes 57), ⟨5, pack (key 9)⟩, 150, 22000000⟩

def largeClaim : Claim :=
  ⟨pack (refundBytes 70), ⟨18446744073709551622, pack (key 11)⟩, 1180591620717411303424, 22000000⟩

def rotation : Rotation := ⟨5, pack (key 9)⟩

def acceptedCases : List Accepted := [
  ⟨"claimed", "a claimed checkpoint past its juvenility window: no keys, anchored content still served",
    aidE, .checkpointClaimed (tipAt 4 2 false false) claim, simpleKeys, 200⟩,
  ⟨"claimed-juvenile", "the same checkpoint one slot before its juvenility window ends: neither is served",
    aidE, .checkpointClaimed (tipAt 4 2 false false) claim, simpleKeys, 109⟩,
  ⟨"claimed-poisoned", "a claimed checkpoint its current keys have poisoned: neither is served",
    aidE, .checkpointClaimed (tipAt 4 2 true false) claim, simpleKeys, 200⟩,
  ⟨"claimed-frozen", "a claimed checkpoint whose bond is frozen: neither is served",
    aidE, .checkpointClaimed (tipAt 4 2 false true) claim, simpleKeys, 200⟩,
  ⟨"claimed-large-numbers", "sequence numbers and opening slot beyond 2^64, weighted keys and witnesses",
    aidB, .checkpointClaimed (tipAt 18446744073709551621 3 false false) largeClaim, richKeys, 200⟩,
  ⟨"suspended", "a suspended checkpoint: neither keys nor anchored content",
    aidE, .checkpointSuspended (tipAt 4 2 false false) rotation, simpleKeys, 200⟩,
  ⟨"suspended-rich-keys", "a suspended checkpoint with weighted thresholds and witnesses",
    aidE2, .checkpointSuspended (tipAt 7 3 false false) ⟨9, pack (key 12)⟩, richKeys, 200⟩,
  ⟨"no-record", "a checkpoint with nothing recorded: the version 2 datum, keys and anchored content served",
    aidE, .base (.checkpointLive (tipAt 4 2 false false)), simpleKeys, 200⟩]

def live : Data := liveData (aidNumber aidE) simpleKeys (tipAt 4 2 false false)

def claimFields : List Data :=
  [.bytes (refundBytes 57), .int 5, .bytes (key 9), .int 150, .int 22000000]

def rotationFields : List Data := [.int 5, .bytes (key 9)]

def wrapped (form : Nat) (fields : List Data) : Data := .constr 2 [.constr form fields]

def claimedWith (c : Data) : Data := wrapped 0 [live, c]

def claimWith (i : Nat) (d : Data) : Data := claimedWith (.constr 0 (claimFields.set i d))

def suspendedWith (r : Data) : Data := wrapped 1 [live, r]

def rotationWith (i : Nat) (d : Data) : Data := suspendedWith (.constr 0 (rotationFields.set i d))

def writtenClaimed : Data := claimedWith (.constr 0 claimFields)

structure Refused where
  id : String
  note : String
  bytes : List Nat

def liveArity (fields : List Data → List Data) : Data :=
  match live with
  | .constr n fs => .constr n (fields fs)
  | other => other

def refusedData : List (String × String × Data) := [
  ("unknown-form", "a version 3 form that is neither claimed nor suspended",
    wrapped 2 [live, .constr 0 claimFields]),
  ("version-no-field", "version 3 without its field", .constr 2 []),
  ("version-two-fields", "version 3 with two fields",
    .constr 2 [.constr 0 [live, .constr 0 claimFields], .constr 0 [live, .constr 0 claimFields]]),
  ("version-4", "an unknown version constructor", .constr 3 [.constr 0 [live, .constr 0 claimFields]]),
  ("claimed-without-claim", "a claimed form holding only the live record", wrapped 0 [live]),
  ("claimed-three-fields", "a claimed form with an extra field",
    wrapped 0 [live, .constr 0 claimFields, .int 0]),
  ("convicted", "a convicted record in place of the live record",
    wrapped 0 [.constr 1 [.bytes (utf8 aidE), .int 4, .int 2], .constr 0 claimFields]),
  ("live-eight-fields", "a live record without its key material",
    wrapped 0 [liveArity (·.take 8), .constr 0 claimFields]),
  ("claim-four-fields", "a claim without its stake", claimedWith (.constr 0 (claimFields.take 4))),
  ("claim-six-fields", "a claim with an extra field", claimedWith (.constr 0 (claimFields ++ [.int 0]))),
  ("claim-list", "the claim as a list", claimedWith (.list claimFields)),
  ("claim-suspender-integer", "the suspender as an integer", claimWith 0 (.int 7)),
  ("claim-sn-negative", "a negative claimed sequence number", claimWith 1 (.int (-1))),
  ("claim-digest-integer", "the claimed digest as an integer", claimWith 2 (.int 7)),
  ("claim-opened-at-negative", "a negative opening slot", claimWith 3 (.int (-150))),
  ("claim-stake-negative", "a negative stake", claimWith 4 (.int (-1))),
  ("claim-holds-rotation", "a settled rotation in place of the claim", claimedWith (.constr 0 rotationFields)),
  ("rotation-holds-claim", "a claim in place of the settled rotation", suspendedWith (.constr 0 claimFields)),
  ("rotation-three-fields", "a rotation with an extra field",
    suspendedWith (.constr 0 (rotationFields ++ [.int 0]))),
  ("rotation-sn-negative", "a negative suspended sequence number", rotationWith 0 (.int (-1))),
  ("rotation-digest-integer", "the suspended digest as an integer", rotationWith 1 (.int 7))]

def refusedCases : List Refused :=
  refusedData.map (fun (id, note, d) => ⟨id, note, cbor d⟩) ++ [
    ⟨"trailing-byte", "a written datum followed by one more byte", cbor writtenClaimed ++ [0]⟩,
    ⟨"truncated", "a written datum missing its last byte", (cbor writtenClaimed).dropLast⟩]

/-! ## Readers over bytes -/

def recorded (bytes : List Nat) : Option (AID × SState) := (ofBytes? bytes).bind decodeRecorded

def keysAccepted (bytes : List Nat) (now : Slot) : Bool :=
  ((ofBytes? bytes).bind decodeData).any fun r => consumableStateB params now r.state

def anchorsAccepted (bytes : List Nat) (now : Slot) : Bool :=
  ((ofBytes? bytes).bind decodeAnchorData).any fun r => consumableStateB params now r.state

/-! ## Rendering -/

def rotationJson (r : Rotation) : List (String × Json) :=
  [("sn", natJson r.sn), ("digest", hexJson (unpack r.digest))]

def sstateJson : SState → Json
  | .base s => Json.mkObj [("form", "no-record"), ("state", stateJson s)]
  | .checkpointClaimed l c => Json.mkObj [("form", "claimed"), ("live", stateJson (.checkpointLive l)),
      ("claim", Json.mkObj ([("suspender", hexJson (unpack c.suspender))] ++ rotationJson c.rotation ++
        [("openedAt", natJson c.openedAt), ("stake", natJson c.stake)]))]
  | .checkpointSuspended l r => Json.mkObj [("form", "suspended"), ("live", stateJson (.checkpointLive l)),
      ("rotation", Json.mkObj (rotationJson r))]

def recordedJson : Option (AID × SState) → Json
  | none => Json.null
  | some (aid, s) => Json.mkObj [("aid", hexJson (unpack aid)), ("state", sstateJson s)]

def consumerJson (bytes : List Nat) (now : Slot) : Json := Json.mkObj [
  ("now", natJson now), ("keys", toJson (keysAccepted bytes now)),
  ("anchors", toJson (anchorsAccepted bytes now))]

def written (a : Accepted) : Except String Data :=
  match suspensionDatum (aidNumber a.aid) a.keys a.state with
  | some d => pure d
  | none => throw s!"{a.id}: no datum for this state"

def acceptedRow (a : Accepted) : Except String Json := do
  let bytes := cbor (← written a)
  pure (Json.mkObj [
    ("id", toJson a.id), ("note", toJson a.note),
    ("input", Json.mkObj [("aid", toJson a.aid), ("state", sstateJson a.state), ("keys", keysJson a.keys)]),
    ("datum", hexJson bytes),
    ("decoded", recordedJson (recorded bytes)),
    ("consumer", consumerJson bytes a.now)])

def refusedRow (r : Refused) : Except String Json :=
  pure (Json.mkObj [
    ("id", toJson r.id), ("note", toJson r.note), ("datum", hexJson r.bytes),
    ("decoded", recordedJson (recorded r.bytes)),
    ("consumer", consumerJson r.bytes 200)])

def table : Except String Json := do
  let accepted ← acceptedCases.mapM acceptedRow
  let refused ← refusedCases.mapM refusedRow
  pure (Json.mkObj [
    ("description", toJson ("Vectors of the claimed and suspended checkpoint datums: for each state, AID and " ++
      "key material, the serialised inline datum, what the recorded reader returns and the two consumer " ++
      "verdicts over the datum; and serialised datums every reader refuses.")),
    ("model", toJson "lean/CardanoKeri/CheckpointSuspensionDatum.lean"),
    ("params", Json.mkObj [("W", natJson params.W)]),
    ("layout", Json.mkObj [
      ("CheckpointDatum", toJson "V3 = constructor 2 [form]; a checkpoint with nothing recorded keeps V2 = constructor 1"),
      ("CheckpointClaimed", toJson "constructor 0 [live: CheckpointDatumV2.CheckpointLive, claim: Claim]"),
      ("CheckpointSuspended", toJson "constructor 1 [live: CheckpointDatumV2.CheckpointLive, rotation: Rotation]"),
      ("Claim", toJson "constructor 0 [suspender: bytes, sn: int, digest: bytes, opened_at: int, stake: int]"),
      ("Rotation", toJson "constructor 0 [sn: int, digest: bytes]"),
      ("pool", toJson "not in the datum: decoded as 0; the amount is held in the output's value")]),
    ("accepted", Json.arr accepted.toArray),
    ("refused", Json.arr refused.toArray)])

/-! ## Checking a committed table -/

/-- A committed accepted row equals the Lean's row for its id, and its own
committed datum bytes read back to its committed result and verdicts. -/
def verifyAccepted (row : Json) : Except String Unit := do
  let id ← str row ["id"]
  let some a := acceptedCases.find? (·.id == id) | throw s!"{id}: no such accepted case"
  unless row == (← acceptedRow a) do throw s!"{id}: differs from the Lean's row"
  let bytes ← ofHex (← str row ["datum"])
  unless recordedJson (recorded bytes) == (← field row ["decoded"]) do
    throw s!"{id}: the committed datum does not read back to the committed result"
  unless consumerJson bytes a.now == (← field row ["consumer"]) do
    throw s!"{id}: the committed datum does not get the committed verdicts"

/-- A committed refused row carries the Lean's bytes for its id, which every
reader refuses. -/
def verifyRefused (row : Json) : Except String Unit := do
  let id ← str row ["id"]
  let some r := refusedCases.find? (·.id == id) | throw s!"{id}: no such refused case"
  unless row == (← refusedRow r) do throw s!"{id}: differs from the Lean's row"
  let bytes ← ofHex (← str row ["datum"])
  unless (recorded bytes).isNone do throw s!"{id}: the committed datum is read"
  if keysAccepted bytes 200 || anchorsAccepted bytes 200 then
    throw s!"{id}: a consumer accepts the committed datum"

/-- Every node of every accepted datum, replaced by a node of another kind,
must be refused by the recorded reader. -/
def kindControls : Except String Nat := do
  let mut count := 0
  for a in acceptedCases do
    let d ← written a
    for p in paths d do
      if (decodeRecorded (replaceAt d p)).isSome then
        throw s!"{a.id}: changing the kind at {p} still decodes"
      count := count + 1
  pure count

def checkTable (j : Json) : Except String (Nat × Nat × Nat × Nat) := do
  let accepted ← rows j "accepted"
  let refused ← rows j "refused"
  unless accepted.size == acceptedCases.length do throw "accepted count differs from the Lean cases"
  unless refused.size == refusedCases.length do throw "refused count differs from the Lean cases"
  for row in accepted do verifyAccepted row
  for row in refused do verifyRefused row
  let fields := (← fieldControls accepted verifyAccepted) + (← fieldControls refused verifyRefused)
  pure (accepted.size, refused.size, fields, ← kindControls)

end CardanoKeri.CheckpointSuspensionDatum.Vectors
