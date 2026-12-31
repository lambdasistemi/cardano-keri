import CardanoKeri.CheckpointDatum

/-! The checkpoint inline datum of the suspended machine.

A checkpoint with nothing recorded keeps the version 2 datum, byte for byte. A claimed or
suspended checkpoint carries a new version constructor, so every reader of
version 2 refuses it.

Layout (constructor indices and field order are protocol surface):

* `CheckpointDatum` constructor 2, with one field: the form.
* Claimed (form constructor 0, two fields): the live record, the claim.
* Suspended (form constructor 1, two fields): the live record, the settled
  rotation.
* The live record is the version 2 `Live` record, constructor 0 with its nine
  fields.
* The claim (constructor 0, five fields): `suspender`, `sn`, `digest`,
  `opened_at`, `stake`. `sn` and `digest` name the claimed rotation, which a
  settlement records as the only one that lifts it; no refutation reads them.
* The rotation (constructor 0, two fields): `sn`, `digest`.

The suspender is the address bytes, as `refund_to`; the digest is the bytes of
the event digest. Both travel through the same numeral as the AID. As for
version 2, the decoder refuses every shape error, checks that the numbers it
reads are non-negative and that byte strings hold bytes, and checks neither the
widths of the key material nor of the digest: those are the validator's
obligation when it writes. -/
namespace CardanoKeri.CheckpointSuspensionDatum
open CardanoKeri.Checkpoint
open CardanoKeri.Checkpoint.Suspension
open CardanoKeri.ConsumerIdentity
open CardanoKeri.ConsumerIdentity.Bytes
open CardanoKeri.CheckpointDatum

/-- The state a datum carries: the pool is an amount held in the value. -/
def datumFacts : SState → SState
  | .base s => .base s.datumFacts
  | .checkpointClaimed l c => .checkpointClaimed { l with pool := 0 } c
  | .checkpointSuspended l r => .checkpointSuspended { l with pool := 0 } r

/-- The version 2 `Live` record of a live checkpoint. -/
def liveData (aid : AID) (k : KeyMaterial) (l : Live) : Data :=
  .constr 0 [.bytes (unpack aid), .int l.sn, .int l.epoch, boolData l.poisoned,
    boolData l.frozen, .int l.bornAt, .bytes (unpack l.refundTo), boolData l.toppedUp,
    keyMaterialData k]

def claimData (c : Claim) : Data :=
  .constr 0 [.bytes (unpack c.suspender), .int c.rotation.sn, .bytes (unpack c.rotation.digest),
    .int c.openedAt, .int c.stake]

def rotationData (r : Rotation) : Data :=
  .constr 0 [.int r.sn, .bytes (unpack r.digest)]

/-- The datum of a checkpoint state of the suspended machine that has an
output, for the AID it carries and its key material. -/
def suspensionDatum (aid : AID) (k : KeyMaterial) : SState → Option Data
  | .base s => datum aid k s
  | .checkpointClaimed l c => some (.constr 2 [.constr 0 [liveData aid k l, claimData c]])
  | .checkpointSuspended l r => some (.constr 2 [.constr 1 [liveData aid k l, rotationData r]])

/-- The live record, read with exactly the checks of the version 2 decoder. -/
def live? (d : Data) : Option (AID × Live) :=
  match decodeData (.constr 1 [d]) with
  | some ⟨aid, .checkpointLive l⟩ => some (aid, l)
  | _ => none

def claim? : Data → Option Claim
  | .constr 0 [suspender, sn, digest, openedAt, stake] => do
    let suspender ← byteString? suspender
    let sn ← nat? sn
    let digest ← byteString? digest
    let openedAt ← nat? openedAt
    let stake ← nat? stake
    pure ⟨pack suspender, ⟨sn, pack digest⟩, openedAt, stake⟩
  | _ => none

def rotation? : Data → Option Rotation
  | .constr 0 [sn, digest] => do
    let sn ← nat? sn
    let digest ← byteString? digest
    pure ⟨sn, pack digest⟩
  | _ => none

/-- Every form of a checkpoint datum, as the scripts and the builders read it. -/
def decodeRecorded : Data → Option (AID × SState)
  | .constr 2 [.constr 0 [live, claim]] => do
    let (aid, l) ← live? live
    let c ← claim? claim
    pure (aid, .checkpointClaimed l c)
  | .constr 2 [.constr 1 [live, rotation]] => do
    let (aid, l) ← live? live
    let r ← rotation? rotation
    pure (aid, .checkpointSuspended l r)
  | d => (decodeData d).map fun x => (x.aid, .base x.state)

/-- The consumer's read of anchored content: checkpoints with nothing recorded and claimed ones,
never a suspended one. Its read of keys is `decodeData`, version 2 only. -/
def decodeAnchorData (d : Data) : Option DecodedDatum :=
  match decodeRecorded d with
  | some (_, .checkpointSuspended ..) => none
  | some (aid, s) => some ⟨aid, s.withoutClaim⟩
  | none => none

end CardanoKeri.CheckpointSuspensionDatum
