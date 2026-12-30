import CardanoKeri.CheckpointSuspensionDatumGoals

/-! Proofs of the statements of the claimed and suspended checkpoint datums. -/
namespace CardanoKeri.CheckpointSuspensionDatum
open CardanoKeri.Checkpoint
open CardanoKeri.Checkpoint.Suspension
open CardanoKeri.ConsumerIdentity
open CardanoKeri.ConsumerIdentity.Bytes
open CardanoKeri.CheckpointDatum

/-- Given a live checkpoint; when its live record is read; then the AID and the
record without its pool return. -/
theorem live?_liveData (aid : AID) (k : KeyMaterial) (l : Live) :
    live? (liveData aid k l) = some (aid, { l with pool := 0 }) := by
  have h := decodeData_datum aid k (.checkpointLive l) (.constr 1 [liveData aid k l]) rfl
  simp [live?, h, State.datumFacts]

/-- Given a live record the reader accepts; when inspected; then it is the record
written for the decoded AID and checkpoint, whose pool is zero. -/
theorem live?_some {d : Data} {aid : AID} {l : Live} (h : live? d = some (aid, l)) :
    ∃ k, d = liveData aid k l ∧ l.pool = 0 := by
  unfold live? at h
  split at h
  case h_2 => simp at h
  case h_1 aid' l' read =>
    simp only [Option.some.injEq, Prod.mk.injEq] at h
    obtain ⟨rfl, rfl⟩ := h
    obtain ⟨k, written, facts⟩ := decodeData_complete _ _ read
    refine ⟨k, ?_, ?_⟩
    · simp only [datum, Option.some.injEq, Data.constr.injEq, true_and] at written
      exact ((List.cons.inj written).1).symm
    · simp only [State.datumFacts, State.checkpointLive.injEq] at facts
      exact (congrArg Live.pool facts).symm

/-- Given a claim; when written and read; then it returns. -/
theorem claim?_claimData (c : Claim) : claim? (claimData c) = some c := by
  simp [claimData, claim?, byteString?_unpack, nat?, pack_unpack]

/-- Given a rotation; when written and read; then it returns. -/
theorem rotation?_rotationData (r : Rotation) : rotation? (rotationData r) = some r := by
  simp [rotationData, rotation?, byteString?_unpack, nat?, pack_unpack]

/-- Given a claim the reader accepts; when inspected; then it is the written claim. -/
theorem claim?_some {d : Data} {c : Claim} (h : claim? d = some c) : d = claimData c := by
  unfold claim? at h
  split at h
  case h_2 => simp at h
  case h_1 =>
    simp only [bind, Option.bind_eq_some_iff, pure, Option.some.injEq] at h
    obtain ⟨sb, hsb, sn, hsn, db, hdb, oa, hoa, st, hst, rfl⟩ := h
    obtain ⟨rfl, bsb⟩ := byteString?_some hsb
    obtain ⟨rfl, bdb⟩ := byteString?_some hdb
    simp [claimData, unpack_pack sb bsb, unpack_pack db bdb, nat?_some hsn, nat?_some hoa,
      nat?_some hst]

/-- Given a rotation the reader accepts; when inspected; then it is the written rotation. -/
theorem rotation?_some {d : Data} {r : Rotation} (h : rotation? d = some r) :
    d = rotationData r := by
  unfold rotation? at h
  split at h
  case h_2 => simp at h
  case h_1 =>
    simp only [bind, Option.bind_eq_some_iff, pure, Option.some.injEq] at h
    obtain ⟨sn, hsn, db, hdb, rfl⟩ := h
    obtain ⟨rfl, bdb⟩ := byteString?_some hdb
    simp [rotationData, unpack_pack db bdb, nat?_some hsn]

/-- Given any state of the suspended machine that has an output; when its datum
is written and read; then the AID and the state's datum facts return. -/
theorem writtenDecodes_holds : WrittenDecodes := by
  intro aid k s d h
  cases s with
  | base st =>
    have read := decodeData_datum aid k st d h
    cases st <;> simp only [suspensionDatum, datum, Option.some.injEq, reduceCtorEq] at h <;>
      subst h <;> simp [decodeRecorded, read, datumFacts]
  | checkpointClaimed l c =>
    simp only [suspensionDatum, Option.some.injEq] at h
    subst h
    simp [decodeRecorded, live?_liveData, claim?_claimData, datumFacts]
  | checkpointSuspended l r =>
    simp only [suspensionDatum, Option.some.injEq] at h
    subst h
    simp [decodeRecorded, live?_liveData, rotation?_rotationData, datumFacts]

/-- Given a datum the reader accepts; when inspected; then it is the datum
written for the decoded AID and state, and the state holds only datum facts. -/
theorem acceptsOnlyWritten_holds : AcceptsOnlyWritten := by
  intro d aid s h
  unfold decodeRecorded at h
  split at h
  · simp only [bind, Option.bind_eq_some_iff, pure, Option.some.injEq, Prod.mk.injEq] at h
    obtain ⟨⟨a, l⟩, hl, c, hc, rfl, rfl⟩ := h
    obtain ⟨k, rfl, pool⟩ := live?_some hl
    obtain rfl := claim?_some hc
    refine ⟨k, rfl, ?_⟩
    cases l
    simp_all [datumFacts]
  · simp only [bind, Option.bind_eq_some_iff, pure, Option.some.injEq, Prod.mk.injEq] at h
    obtain ⟨⟨a, l⟩, hl, r, hr, rfl, rfl⟩ := h
    obtain ⟨k, rfl, pool⟩ := live?_some hl
    obtain rfl := rotation?_some hr
    refine ⟨k, rfl, ?_⟩
    cases l
    simp_all [datumFacts]
  · simp only [Option.map_eq_some_iff, Prod.mk.injEq] at h
    obtain ⟨x, hx, rfl, rfl⟩ := h
    obtain ⟨k, written, facts⟩ := decodeData_complete d x hx
    exact ⟨k, written, by simp [datumFacts, facts]⟩

/-- Given a base checkpoint state; when its datum is written; then it is
the version 2 datum, unchanged. -/
theorem baseUnchanged_holds : BaseUnchanged := fun _ _ _ => rfl

/-- Given a state; when the consumer predicate reads its datum facts; then the
verdict is that of the state: it never reads the pool. -/
theorem consumableStateB_datumFacts (p : Params) (now : Slot) (s : State) :
    consumableStateB p now s.datumFacts = consumableStateB p now s := by
  cases s <;> rfl

/-- Given the datum of any state; when a consumer reads keys with the version 2
decoder; then keys come only from a base checkpoint state, none while claimed or
suspended. -/
theorem keysRead_holds : KeysRead := by
  intro p now aid k s d h
  cases s with
  | base st =>
    rw [decodeData_datum aid k st d h]
    simp [consumableKeys, consumableStateB_datumFacts]
  | checkpointClaimed l c =>
    simp only [suspensionDatum, Option.some.injEq] at h
    subst h
    simp [decodeData, consumableKeys]
  | checkpointSuspended l r =>
    simp only [suspensionDatum, Option.some.injEq] at h
    subst h
    simp [decodeData, consumableKeys]

/-- Given the datum of any state; when a consumer reads anchored content; then a
claimed checkpoint still serves its anchors and a suspended one serves nothing. -/
theorem anchorsRead_holds : AnchorsRead := by
  intro p now aid k s d h
  have read := writtenDecodes_holds aid k s d h
  cases s with
  | base st =>
    simp [decodeAnchorData, read, datumFacts, consumableAnchors, SState.withoutClaim,
      consumableStateB_datumFacts]
  | checkpointClaimed l c =>
    simp [decodeAnchorData, read, datumFacts, consumableAnchors, SState.withoutClaim,
      consumableStateB]
  | checkpointSuspended l r =>
    simp [decodeAnchorData, read, datumFacts, consumableAnchors]

/-- Given a version 3 datum whose form is neither claimed nor suspended; when
read; then it is refused. -/
theorem unknownFormRefused_holds : UnknownFormRefused := by
  intro j fields hj
  match j, hj with
  | j + 2, _ => simp [decodeRecorded, decodeData]

/-- Given key material whose byte strings hold bytes; when any state's datum is
written; then every byte string in it holds bytes. -/
theorem writtenBytewise_holds : WrittenBytewise := by
  intro aid k s d h hk
  have live : ∀ l : Live, (liveData aid k l).Bytewise := fun l => by
    have whole := datum_bytewise aid k (.checkpointLive l) (.constr 1 [liveData aid k l]) rfl hk
    simpa [Data.Bytewise, itemsBytewise] using whole
  cases s with
  | base st => exact datum_bytewise aid k st d h hk
  | checkpointClaimed l c =>
    simp only [suspensionDatum, Option.some.injEq] at h
    subst h
    simp [Data.Bytewise, itemsBytewise, live, claimData, unpack_bytes]
  | checkpointSuspended l r =>
    simp only [suspensionDatum, Option.some.injEq] at h
    subst h
    simp [Data.Bytewise, itemsBytewise, live, rotationData, unpack_bytes]

/-- Given any datum, AID and ordinary state; when both decoders read it; then
the recorded decoder's ordinary reading is the version 2 reading. -/
theorem baseAgrees_holds : BaseAgrees := by
  intro d aid s
  unfold decodeRecorded
  split
  · rename_i live claim
    have unread : decodeData (.constr 2 [.constr 0 [live, claim]]) = none := by simp [decodeData]
    rw [unread]
    refine ⟨fun read => ?_, fun read => by cases read⟩
    cases hl : live? live with
    | none => simp [hl] at read
    | some pair => cases hc : claim? claim <;> simp [hl, hc] at read
  · rename_i live rotation
    have unread : decodeData (.constr 2 [.constr 1 [live, rotation]]) = none := by simp [decodeData]
    rw [unread]
    refine ⟨fun read => ?_, fun read => by cases read⟩
    cases hl : live? live with
    | none => simp [hl] at read
    | some pair => cases hr : rotation? rotation <;> simp [hl, hr] at read
  · cases decodeData d with
    | none => simp
    | some x =>
      rcases x with ⟨found, state⟩
      simp

#print axioms baseAgrees_holds
#print axioms writtenDecodes_holds
#print axioms acceptsOnlyWritten_holds
#print axioms baseUnchanged_holds
#print axioms keysRead_holds
#print axioms anchorsRead_holds
#print axioms unknownFormRefused_holds
#print axioms writtenBytewise_holds

end CardanoKeri.CheckpointSuspensionDatum
