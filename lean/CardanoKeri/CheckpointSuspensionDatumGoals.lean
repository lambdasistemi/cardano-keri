import CardanoKeri.CheckpointSuspensionDatum
import CardanoKeri.CheckpointDatumGoals

/-! Statements of the claimed and suspended checkpoint datums. Each is a named
proposition; its proof is a theorem of the same name with `_holds`. -/
namespace CardanoKeri.CheckpointSuspensionDatum
open CardanoKeri.Checkpoint
open CardanoKeri.Checkpoint.Suspension
open CardanoKeri.ConsumerIdentity
open CardanoKeri.ConsumerIdentity.Bytes
open CardanoKeri.CheckpointDatum

/-- Given any state of the suspended machine that has an output; when its datum
is written and read; then the AID and the state's datum facts return. -/
def WrittenDecodes : Prop :=
  ∀ (aid : AID) (k : KeyMaterial) (s : SState) (d : Data),
    suspensionDatum aid k s = some d → decodeRecorded d = some (aid, datumFacts s)

/-- Given a datum the reader accepts; when inspected; then it is the datum
written for the decoded AID and state with some key material, and the state
holds only datum facts. -/
def AcceptsOnlyWritten : Prop :=
  ∀ (d : Data) (aid : AID) (s : SState), decodeRecorded d = some (aid, s) →
    ∃ k, suspensionDatum aid k s = some d ∧ datumFacts s = s

/-- Given an ordinary checkpoint state; when its datum is written; then it is
the version 2 datum, unchanged. -/
def OrdinaryUnchanged : Prop :=
  ∀ (aid : AID) (k : KeyMaterial) (s : State),
    suspensionDatum aid k (.ordinary s) = datum aid k s

/-- Given the datum of any state; when a consumer reads keys with the version 2
decoder; then its verdict is the model's: keys only from an ordinary
checkpoint, and none while claimed or suspended. -/
def KeysRead : Prop :=
  ∀ (p : SParams) (now : Slot) (aid : AID) (k : KeyMaterial) (s : SState) (d : Data),
    suspensionDatum aid k s = some d →
    ((decodeData d).any fun r => consumableStateB p.base now r.state) = consumableKeys p now s

/-- Given the datum of any state; when a consumer reads anchored content; then
its verdict is the model's: a claimed checkpoint still serves its anchors, a
suspended one serves nothing. -/
def AnchorsRead : Prop :=
  ∀ (p : SParams) (now : Slot) (aid : AID) (k : KeyMaterial) (s : SState) (d : Data),
    suspensionDatum aid k s = some d →
    ((decodeAnchorData d).any fun r => consumableStateB p.base now r.state) =
      consumableAnchors p now s

/-- Given a version 3 datum whose form is neither claimed nor suspended; when
read; then it is refused. -/
def UnknownFormRefused : Prop :=
  ∀ (j : Nat) (fields : List Data), 2 ≤ j →
    decodeRecorded (.constr 2 [.constr j fields]) = none

/-- Given key material whose byte strings hold bytes; when any state's datum is
written; then every byte string in it holds bytes, so its serialisation reads
back. -/
def WrittenBytewise : Prop :=
  ∀ (aid : AID) (k : KeyMaterial) (s : SState) (d : Data),
    suspensionDatum aid k s = some d → k.Bytewise → d.Bytewise

/-- Given any datum, AID and ordinary state; when the recorded decoder and the
version 2 decoder read the datum; then the first reads that ordinary state of
the AID exactly when the second reads the AID in that state. No datum is both
claimed or suspended for one and live for the other. -/
def OrdinaryAgrees : Prop :=
  ∀ (d : Data) (aid : AID) (s : State),
    decodeRecorded d = some (aid, .ordinary s) ↔ decodeData d = some ⟨aid, s⟩

end CardanoKeri.CheckpointSuspensionDatum
