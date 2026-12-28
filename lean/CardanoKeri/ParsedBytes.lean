import CardanoKeri.CheckpointDatumGoals

/-! # What is read from bytes holds bytes

`Data` read from a list of bytes holds byte strings of bytes only, so writing it again and reading
it returns it (`ofBytes?_written_again`). The concrete reading of an address rests on this: the
payment credential of a whole address, written alone, reads as that credential with no stake part. -/

set_option autoImplicit false

namespace CardanoKeri.CheckpointDatum
open CardanoKeri.ConsumerIdentity.Bytes

theorem bytes_tail {b : Nat} {rest : List Nat} (h : Bytes (b :: rest)) : Bytes rest :=
  fun x hx => h x (List.mem_cons_of_mem _ hx)

theorem bytes_take {l : List Nat} (n : Nat) (h : Bytes l) : Bytes (l.take n) :=
  fun x hx => h x (List.mem_of_mem_take hx)

theorem bytes_drop {l : List Nat} (n : Nat) (h : Bytes l) : Bytes (l.drop n) :=
  fun x hx => h x (List.mem_of_mem_drop hx)

/-- The head of an item leaves bytes. -/
theorem readHead_bytes {bs r : List Nat} {m n : Nat} (h : Bytes bs)
    (read : readHead bs = some (m, n, r)) : Bytes r := by
  cases bs with
  | nil => simp [readHead] at read
  | cons b rest =>
    have ht := bytes_tail h
    have be : ∀ k v s, readBe k rest = some (v, s) → Bytes s := by
      intro k v s hs
      unfold readBe at hs
      split at hs
      · simp only [Option.some.injEq, Prod.mk.injEq] at hs
        exact hs.2 ▸ bytes_drop _ ht
      · simp at hs
    simp only [readHead] at read
    repeat' split at read
    all_goals first
      | (simp only [Option.some.injEq, Prod.mk.injEq] at read; exact read.2.2 ▸ ht)
      | (simp only [Option.map_eq_some_iff, Prod.mk.injEq] at read
         obtain ⟨⟨v, s⟩, hs, _, _, rfl⟩ := read
         exact be _ v s hs)
      | simp at read

theorem readChunks_bytes : ∀ (fuel : Nat) {bs : List Nat} {p : List Nat × List Nat}, Bytes bs →
    readChunks fuel bs = some p → Bytes p.1 ∧ Bytes p.2 := by
  intro fuel
  induction fuel with
  | zero => intro bs p _ read; simp [readChunks] at read
  | succ fuel ih =>
    intro bs p h read
    cases bs with
    | nil => simp [readChunks] at read
    | cons b rest =>
      simp only [readChunks] at read
      split at read
      · simp only [Option.some.injEq] at read
        subst read
        exact ⟨by intro x hx; simp at hx, bytes_tail h⟩
      · split at read
        · rename_i n r hr
          have hb := readHead_bytes h hr
          simp only [Option.map_eq_some_iff] at read
          obtain ⟨q, hq, rfl⟩ := read
          have := ih (bytes_drop n hb) hq
          exact ⟨bytes_append.mpr ⟨bytes_take n hb, this.1⟩, this.2⟩
        · simp at read

theorem readBstr_bytes {bs : List Nat} {p : List Nat × List Nat} (h : Bytes bs)
    (read : readBstr bs = some p) : Bytes p.1 ∧ Bytes p.2 := by
  cases bs with
  | nil => simp [readBstr] at read
  | cons b rest =>
    simp only [readBstr] at read
    split at read
    · exact readChunks_bytes _ (bytes_tail h) read
    · split at read
      · rename_i n r hr
        have hb := readHead_bytes h hr
        simp only [Option.some.injEq] at read
        subst read
        exact ⟨bytes_take n hb, bytes_drop n hb⟩
      · simp at read

/-- **What the parser returns holds bytes, and so does what it leaves**, for every one of its five
readers. -/
theorem parsed_bytes (fuel : Nat) :
    (∀ bs p, Bytes bs → parse fuel bs = some p → p.1.Bytewise ∧ Bytes p.2) ∧
    (∀ bs p, Bytes bs → parseUntilBreak fuel bs = some p → itemsBytewise p.1 ∧ Bytes p.2) ∧
    (∀ n bs p, Bytes bs → parseCount fuel n bs = some p → itemsBytewise p.1 ∧ Bytes p.2) ∧
    (∀ n bs p, Bytes bs → parseEntries fuel n bs = some p → entriesBytewise p.1 ∧ Bytes p.2) ∧
    (∀ bs p, Bytes bs → parseEntriesUntilBreak fuel bs = some p →
      entriesBytewise p.1 ∧ Bytes p.2) := by
  induction fuel with
  | zero =>
    refine ⟨?_, ?_, ?_, ?_, ?_⟩
    · intro bs p _ read; simp [parse] at read
    · intro bs p _ read; simp [parseUntilBreak] at read
    · intro n bs p h read
      cases n <;> simp [parseCount] at read
      subst read; exact ⟨trivial, h⟩
    · intro n bs p h read
      cases n <;> simp [parseEntries] at read
      subst read; exact ⟨trivial, h⟩
    · intro bs p _ read; simp [parseEntriesUntilBreak] at read
  | succ fuel ih =>
    obtain ⟨one, untilBreak, count, entries, entriesBreak⟩ := ih
    refine ⟨?_, ?_, ?_, ?_, ?_⟩
    · intro bs p h read
      cases bs with
      | nil => simp [parse] at read
      | cons b rest =>
        have ht := bytes_tail h
        rw [parse] at read
        by_cases c1 : b = 0x5f
        · rw [if_pos c1] at read
          obtain ⟨q, hq, rfl⟩ := Option.map_eq_some_iff.mp read
          exact readChunks_bytes _ ht hq
        rw [if_neg c1] at read
        by_cases c2 : b = 0x9f
        · rw [if_pos c2] at read
          obtain ⟨q, hq, rfl⟩ := Option.map_eq_some_iff.mp read
          exact untilBreak _ _ ht hq
        rw [if_neg c2] at read
        by_cases c3 : b = 0xbf
        · rw [if_pos c3] at read
          obtain ⟨q, hq, rfl⟩ := Option.map_eq_some_iff.mp read
          exact entriesBreak _ _ ht hq
        rw [if_neg c3] at read
        rcases hr : readHead (b :: rest) with _ | ⟨m, n, r⟩
        · rw [hr] at read; simp at read
        · rw [hr] at read
          dsimp only at read
          have hb := readHead_bytes h hr
          by_cases m0 : m = 0
          · rw [if_pos m0] at read; cases read; exact ⟨trivial, hb⟩
          rw [if_neg m0] at read
          by_cases m1 : m = 1
          · rw [if_pos m1] at read; cases read; exact ⟨trivial, hb⟩
          rw [if_neg m1] at read
          by_cases m2 : m = 2
          · rw [if_pos m2] at read
            by_cases long : n ≤ r.length
            · rw [if_pos long] at read; cases read
              exact ⟨bytes_take n hb, bytes_drop n hb⟩
            · rw [if_neg long] at read; cases read
          rw [if_neg m2] at read
          by_cases m4 : m = 4
          · rw [if_pos m4] at read
            obtain ⟨q, hq, rfl⟩ := Option.map_eq_some_iff.mp read
            exact count _ _ _ hb hq
          rw [if_neg m4] at read
          by_cases m5 : m = 5
          · rw [if_pos m5] at read
            obtain ⟨q, hq, rfl⟩ := Option.map_eq_some_iff.mp read
            exact entries _ _ _ hb hq
          rw [if_neg m5] at read
          by_cases m6 : m = 6
          · rw [if_pos m6] at read
            by_cases n2 : n = 2
            · rw [if_pos n2] at read
              obtain ⟨q, hq, rfl⟩ := Option.map_eq_some_iff.mp read
              exact ⟨trivial, (readBstr_bytes hb hq).2⟩
            rw [if_neg n2] at read
            by_cases n3 : n = 3
            · rw [if_pos n3] at read
              obtain ⟨q, hq, rfl⟩ := Option.map_eq_some_iff.mp read
              exact ⟨trivial, (readBstr_bytes hb hq).2⟩
            rw [if_neg n3] at read
            rcases hp : parse fuel r with _ | ⟨d, r'⟩
            · rw [hp] at read; dsimp only at read
              by_cases small : 121 ≤ n ∧ n < 128
              · rw [if_pos small] at read; cases read
              rw [if_neg small] at read
              by_cases large : 1280 ≤ n ∧ n < 1401
              · rw [if_pos large] at read; cases read
              rw [if_neg large] at read
              by_cases general : n = 102
              · rw [if_pos general] at read; cases read
              · rw [if_neg general] at read; cases read
            · have inner := one _ _ hb hp
              rw [hp] at read
              by_cases small : 121 ≤ n ∧ n < 128
              · rw [if_pos small] at read
                cases d <;> cases read
                exact ⟨by simpa only [Data.Bytewise] using inner.1, inner.2⟩
              rw [if_neg small] at read
              by_cases large : 1280 ≤ n ∧ n < 1401
              · rw [if_pos large] at read
                cases d <;> cases read
                exact ⟨by simpa only [Data.Bytewise] using inner.1, inner.2⟩
              rw [if_neg large] at read
              by_cases general : n = 102
              · rw [if_pos general] at read
                split at read
                · rename_i i fs r'' same
                  cases same; cases read
                  simp only [Data.Bytewise, itemsBytewise] at inner
                  exact ⟨by simpa only [Data.Bytewise] using inner.1.2.1, inner.2⟩
                · cases read
              · rw [if_neg general] at read; cases read
          · rw [if_neg m6] at read; cases read
    · intro bs p h read
      cases bs with
      | nil => simp [parseUntilBreak] at read
      | cons b rest =>
        rw [parseUntilBreak] at read
        split at read
        · simp only [Option.some.injEq] at read; subst read; exact ⟨trivial, bytes_tail h⟩
        split at read
        · rename_i d r hd
          have hd := one _ _ h hd
          simp only [Option.map_eq_some_iff] at read
          obtain ⟨q, hq, rfl⟩ := read
          have := untilBreak _ _ hd.2 hq
          exact ⟨⟨hd.1, this.1⟩, this.2⟩
        · simp at read
    · intro n bs p h read
      cases n with
      | zero => simp [parseCount] at read; subst read; exact ⟨trivial, h⟩
      | succ n =>
        rw [parseCount] at read
        split at read
        · rename_i d r hd
          have hd := one _ _ h hd
          simp only [Option.map_eq_some_iff] at read
          obtain ⟨q, hq, rfl⟩ := read
          have := count _ _ _ hd.2 hq
          exact ⟨⟨hd.1, this.1⟩, this.2⟩
        · simp at read
    · intro n bs p h read
      cases n with
      | zero => simp [parseEntries] at read; subst read; exact ⟨trivial, h⟩
      | succ n =>
        rw [parseEntries] at read
        split at read
        · rename_i k r1 hk
          have hk := one _ _ h hk
          split at read
          · rename_i v r2 hv
            have hv := one _ _ hk.2 hv
            simp only [Option.map_eq_some_iff] at read
            obtain ⟨q, hq, rfl⟩ := read
            have := entries _ _ _ hv.2 hq
            exact ⟨⟨hk.1, hv.1, this.1⟩, this.2⟩
          · simp at read
        · simp at read
    · intro bs p h read
      cases bs with
      | nil => simp [parseEntriesUntilBreak] at read
      | cons b rest =>
        rw [parseEntriesUntilBreak] at read
        split at read
        · simp only [Option.some.injEq] at read; subst read; exact ⟨trivial, bytes_tail h⟩
        split at read
        · rename_i k r1 hk
          have hk := one _ _ h hk
          split at read
          · rename_i v r2 hv
            have hv := one _ _ hk.2 hv
            simp only [Option.map_eq_some_iff] at read
            obtain ⟨q, hq, rfl⟩ := read
            have := entriesBreak _ _ hv.2 hq
            exact ⟨⟨hk.1, hv.1, this.1⟩, this.2⟩
          · simp at read
        · simp at read

/-- `Data` read from bytes is byte-wise. -/
theorem ofBytes?_bytewise {bs : List Nat} {d : Data} (h : Bytes bs) (read : ofBytes? bs = some d) :
    d.Bytewise := by
  unfold ofBytes? at read
  split at read
  · rename_i d' hp
    simp only [Option.some.injEq] at read
    subst read
    exact ((parsed_bytes _).1 _ _ h hp).1
  · simp at read

/-- **Byte-wise `Data`, carried as a number and read again, returns.** -/
theorem ofBytes?_written_again {d : Data} (h : d.Bytewise) : ofBytes? (unpack (raw d)) = some d := by
  rw [unpack_raw d h, ofBytes?_cbor]

end CardanoKeri.CheckpointDatum
