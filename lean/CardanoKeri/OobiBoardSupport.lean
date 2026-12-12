import CardanoKeri.OobiBoard

/-! The invariant of reachable boards and the constants that the statements of
`CardanoKeri.OobiBoardGoals` use. -/
namespace CardanoKeri.OobiBoard

/-- What every board a step produces satisfies, under a parameter record: each entry holds the
deposit; identities are distinct and below the next identity to give. -/
def Good (p : Params) (b : Board) : Prop :=
  (∀ e ∈ b.entries, e.deposit = p.deposit)
  ∧ (b.entries.map (·.ref)).Nodup
  ∧ ∀ e ∈ b.entries, e.ref < b.next

theorem get_some {b : Board} {r : EntryId} {e : Entry} (h : b.get r = some e) :
    e ∈ b.entries ∧ e.ref = r := by
  unfold Board.get at h
  have := List.find?_some h
  exact ⟨List.mem_of_find?_eq_some h, by simpa using this⟩

theorem find_of_mem (l : List Entry) (e : Entry) (h : e ∈ l)
    (nodup : (l.map (·.ref)).Nodup) : l.find? (fun x => x.ref == e.ref) = some e := by
  induction l with
  | nil => simp at h
  | cons x xs ih =>
    rw [List.map_cons, List.nodup_cons] at nodup
    by_cases hx : x.ref = e.ref
    · have : x = e := by
        rcases List.mem_cons.1 h with rfl | hm
        · rfl
        · exact absurd (List.mem_map.2 ⟨e, hm, hx.symm⟩) nodup.1
      subst this
      simp
    · have hm : e ∈ xs := by
        rcases List.mem_cons.1 h with rfl | hm
        · exact absurd rfl hx
        · exact hm
      simp [hx, ih hm nodup.2]

theorem get_of_mem {b : Board} {e : Entry} (h : e ∈ b.entries)
    (nodup : (b.entries.map (·.ref)).Nodup) : b.get e.ref = some e :=
  find_of_mem b.entries e h nodup

theorem addAll_entries (b : Board) (outs : List Out) :
    (b.addAll outs).entries = b.entries ++ Board.fresh b.next outs
      ∧ (b.addAll outs).next = b.next + outs.length := by
  induction outs generalizing b with
  | nil => simp [Board.addAll, Board.fresh]
  | cons o os ih =>
    obtain ⟨h1, h2⟩ := ih (b.add o)
    refine ⟨?_, ?_⟩
    · show ((b.add o).addAll os).entries = _
      rw [h1]
      simp [Board.add, Board.fresh]
    · show ((b.add o).addAll os).next = _
      rw [h2]
      simp [Board.add]
      omega

theorem outRefusal_none_iff (p : Params) (ev : Evidence) (o : Out) :
    outRefusal p ev o = none ↔
      o.tokens = 1 ∧ o.paid = p.deposit ∧ o.atBoard = true
      ∧ ev.txSigned o.datum.writer = true := by
  unfold outRefusal writerRefusal
  by_cases h1 : o.tokens ≠ 1
  · simp [h1]
  · have h1' : o.tokens = 1 := by simpa using h1
    by_cases h2 : o.paid ≠ p.deposit
    · simp [h1', h2]
    · have h2' : o.paid = p.deposit := by simpa using h2
      cases h3 : o.atBoard <;> cases h4 : ev.txSigned o.datum.writer <;> simp [h1', h2', h3, h4]

theorem mintRefusal_none_iff (p : Params) (ev : Evidence) (outs : List Out) :
    mintRefusal p ev outs = none ↔ ∀ o ∈ outs, outRefusal p ev o = none := by
  induction outs with
  | nil => simp [mintRefusal]
  | cons o os ih =>
    unfold mintRefusal
    cases h : outRefusal p ev o with
    | some why => simp [h]
    | none => simp [h, ih]

theorem mint_ok_iff (p : Params) (ev : Evidence) (b b' : Board) (outs : List Out) :
    stepFn p ev b (.mint outs) = .ok b' ↔
      outs ≠ [] ∧ (∀ o ∈ outs, outRefusal p ev o = none) ∧ b' = b.addAll outs := by
  unfold stepFn
  by_cases he : outs = []
  · subst he; simp
  · have hne : outs.isEmpty = false := by cases outs <;> simp_all
    simp only [hne, Bool.false_eq_true, if_false]
    cases hm : mintRefusal p ev outs with
    | some why =>
      constructor
      · intro h; cases h
      · intro h
        exact absurd ((mintRefusal_none_iff p ev outs).2 h.2.1) (by rw [hm]; simp)
    | none =>
      constructor
      · intro h
        injection h with h
        exact ⟨he, (mintRefusal_none_iff p ev outs).1 hm, h.symm⟩
      · rintro ⟨_, _, rfl⟩
        rfl

theorem updateRefusal_none_iff (ev : Evidence) (e : Entry) (o : Out) :
    updateRefusal ev e o = none ↔
      o.name = e.name ∧ o.tokens = 1 ∧ o.datum.writer = e.datum.writer
      ∧ o.paid = e.deposit ∧ o.atBoard = true ∧ ev.txSigned e.datum.writer = true := by
  unfold updateRefusal writerRefusal
  by_cases h1 : o.name ≠ e.name ∨ o.tokens ≠ 1
  · rw [if_pos h1]
    constructor
    · intro h; cases h
    · intro h
      rcases h1 with h1 | h1
      · exact absurd h.1 h1
      · exact absurd h.2.1 h1
  · rw [if_neg h1]
    have h1' : o.name = e.name ∧ o.tokens = 1 := by simpa using h1
    by_cases h2 : o.datum.writer ≠ e.datum.writer
    · simp [h2, h1'.1, h1'.2]
    · have h2' : o.datum.writer = e.datum.writer := by simpa using h2
      by_cases h3 : o.paid ≠ e.deposit
      · simp [h2', h3, h1'.1, h1'.2]
      · have h3' : o.paid = e.deposit := by simpa using h3
        cases h4 : o.atBoard <;> cases h5 : ev.txSigned e.datum.writer <;>
          simp [h1'.1, h1'.2, h2', h3', h4, h5]

theorem update_ok_iff (p : Params) (ev : Evidence) (b b' : Board) (r : EntryId) (o : Out) :
    stepFn p ev b (.update r o) = .ok b' ↔
      ∃ e, b.get r = some e ∧ updateRefusal ev e o = none ∧ b' = b.replace r o.datum := by
  simp only [stepFn]
  cases hg : b.get r with
  | none => simp
  | some e =>
    dsimp only
    cases hu : updateRefusal ev e o with
    | some why => simp [hu]
    | none =>
      constructor
      · intro h
        injection h with h
        exact ⟨e, rfl, hu, h.symm⟩
      · rintro ⟨e', he, _, rfl⟩
        rfl

theorem burnRefusal_none_iff (ev : Evidence) (e : Entry) (bu : Burn) :
    burnRefusal ev e bu = none ↔
      bu.tokenBurned = true ∧ ev.txSigned e.datum.writer = true
      ∧ bu.donation = e.deposit / 2 ∧ bu.toWriter = e.deposit / 2
      ∧ bu.destination = e.datum.writer := by
  unfold burnRefusal
  cases ht : bu.tokenBurned <;> cases hs : ev.txSigned e.datum.writer <;>
    by_cases h1 : bu.donation = e.deposit / 2 <;>
    by_cases h2 : bu.toWriter = e.deposit / 2 <;>
    by_cases h3 : bu.destination = e.datum.writer <;> simp [h1, h2, h3]

theorem burn_ok_iff (p : Params) (ev : Evidence) (b b' : Board) (r : EntryId) (bu : Burn) :
    stepFn p ev b (.burn r bu) = .ok b' ↔
      ∃ e, b.get r = some e ∧ burnRefusal ev e bu = none ∧ b' = b.remove r := by
  simp only [stepFn]
  cases hg : b.get r with
  | none => simp
  | some e =>
    dsimp only
    cases hu : burnRefusal ev e bu with
    | some why => simp [hu]
    | none =>
      constructor
      · intro h
        injection h with h
        exact ⟨e, rfl, hu, h.symm⟩
      · rintro ⟨e', he, _, rfl⟩
        rfl

theorem fresh_refs (n : Nat) (outs : List Out) :
    (Board.fresh n outs).map (·.ref) = List.range' n outs.length := by
  induction outs generalizing n with
  | nil => simp [Board.fresh]
  | cons o os ih => simp [Board.fresh, ih, List.range'_succ]

theorem fresh_mem (n : Nat) (outs : List Out) (e : Entry) (h : e ∈ Board.fresh n outs) :
    ∃ o ∈ outs, e.name = o.name ∧ e.datum = o.datum ∧ e.deposit = o.paid := by
  induction outs generalizing n with
  | nil => simp [Board.fresh] at h
  | cons o os ih =>
    simp only [Board.fresh, List.mem_cons] at h
    rcases h with rfl | h
    · exact ⟨o, by simp, rfl, rfl, rfl⟩
    · obtain ⟨o', ho, hh⟩ := ih (n + 1) h
      exact ⟨o', List.mem_cons_of_mem _ ho, hh⟩

theorem fresh_ref_range (n : Nat) (outs : List Out) (e : Entry) (h : e ∈ Board.fresh n outs) :
    n ≤ e.ref ∧ e.ref < n + outs.length := by
  have : e.ref ∈ (Board.fresh n outs).map (·.ref) := List.mem_map.2 ⟨e, h, rfl⟩
  rw [fresh_refs, List.mem_range'_1] at this
  exact this

theorem good_mint (p : Params) (ev : Evidence) (b b' : Board) (outs : List Out)
    (g : Good p b) (h : stepFn p ev b (.mint outs) = .ok b') : Good p b' := by
  obtain ⟨_, hall, rfl⟩ := (mint_ok_iff p ev b b' outs).1 h
  obtain ⟨he, hn⟩ := addAll_entries b outs
  refine ⟨?_, ?_, ?_⟩
  · intro e hm
    rw [he, List.mem_append] at hm
    rcases hm with hm | hm
    · exact g.1 e hm
    · obtain ⟨o, ho, _, _, hdep⟩ := fresh_mem b.next outs e hm
      obtain ⟨_, hpaid, _, _⟩ := (outRefusal_none_iff p ev o).1 (hall o ho)
      rw [hdep]; exact hpaid
  · rw [he, List.map_append]
    refine List.nodup_append.2 ⟨g.2.1, ?_, ?_⟩
    · rw [fresh_refs]; exact List.nodup_range'
    · intro a ha c hc heq
      rw [fresh_refs, List.mem_range'_1] at hc
      obtain ⟨x, hx, hxa⟩ := List.mem_map.1 ha
      have h1 := g.2.2 x hx
      have h2 := hc.1
      have h3 : x.ref = a := hxa
      have h4 : c < b.next := by rw [← heq, ← h3]; exact h1
      exact absurd h4 (Nat.not_lt.2 h2)
  · intro e hm
    rw [he, List.mem_append] at hm
    rw [hn]
    rcases hm with hm | hm
    · exact Nat.lt_of_lt_of_le (g.2.2 e hm) (Nat.le_add_right _ _)
    · exact (fresh_ref_range b.next outs e hm).2

theorem replace_refs (b : Board) (r : EntryId) (d : Datum) :
    (b.replace r d).entries.map (·.ref) = b.entries.map (·.ref) := by
  unfold Board.replace
  simp only [List.map_map]
  apply List.map_congr_left
  intro e _
  by_cases h : e.ref = r <;> simp [h]

theorem mem_replace {b : Board} {r : EntryId} {d : Datum} {x : Entry}
    (h : x ∈ (b.replace r d).entries) :
    (x ∈ b.entries ∧ x.ref ≠ r) ∨ ∃ y ∈ b.entries, y.ref = r ∧ x = { y with datum := d } := by
  unfold Board.replace at h
  obtain ⟨y, hy, hxy⟩ := List.mem_map.1 h
  by_cases hr : y.ref = r
  · right
    refine ⟨y, hy, hr, ?_⟩
    rw [if_pos hr] at hxy
    exact hxy.symm
  · left
    rw [if_neg hr] at hxy
    subst hxy
    exact ⟨hy, hr⟩

theorem good_update (p : Params) (ev : Evidence) (b b' : Board) (r : EntryId) (o : Out)
    (g : Good p b) (h : stepFn p ev b (.update r o) = .ok b') : Good p b' := by
  obtain ⟨e, hg, hu, rfl⟩ := (update_ok_iff p ev b b' r o).1 h
  refine ⟨?_, ?_, ?_⟩
  · intro x hx
    rcases mem_replace hx with ⟨hx, _⟩ | ⟨y, hy, _, rfl⟩
    · exact g.1 x hx
    · exact g.1 y hy
  · rw [replace_refs]; exact g.2.1
  · intro x hx
    unfold Board.replace at hx ⊢
    obtain ⟨y, hy, hxy⟩ := List.mem_map.1 hx
    have hlt := g.2.2 y hy
    by_cases hr : y.ref = r
    · rw [if_pos hr] at hxy; subst hxy; exact hlt
    · rw [if_neg hr] at hxy; subst hxy; exact hlt

theorem good_burn (p : Params) (ev : Evidence) (b b' : Board) (r : EntryId) (bu : Burn)
    (g : Good p b) (h : stepFn p ev b (.burn r bu) = .ok b') : Good p b' := by
  obtain ⟨e, hg, hu, rfl⟩ := (burn_ok_iff p ev b b' r bu).1 h
  unfold Board.remove
  refine ⟨?_, ?_, ?_⟩
  · intro x hx
    exact g.1 x ((List.mem_filter.1 hx).1)
  · exact (List.Sublist.map _ List.filter_sublist).nodup g.2.1
  · intro x hx
    exact g.2.2 x ((List.mem_filter.1 hx).1)

theorem good_step (p : Params) (ev : Evidence) (b b' : Board) (a : Action)
    (g : Good p b) (h : stepFn p ev b a = .ok b') : Good p b' := by
  cases a with
  | mint outs => exact good_mint p ev b b' outs g h
  | update r o => exact good_update p ev b b' r o g h
  | burn r bu => exact good_burn p ev b b' r bu g h

theorem reach_good (p : Params) (b : Board) (h : Reach p b) : Good p b := by
  induction h with
  | start => exact ⟨by simp [Board.empty], by simp [Board.empty], by simp [Board.empty]⟩
  | step b b' ev a _ hs ih => exact good_step p ev b b' a ih hs

theorem frame (p : Params) (ev : Evidence) (b b' : Board) (a : Action)
    (h : stepFn p ev b a = .ok b') (e : Entry) (other : e.ref ∉ touched b a) :
    e ∈ b'.entries ↔ e ∈ b.entries := by
  cases a with
  | mint outs =>
    obtain ⟨_, _, rfl⟩ := (mint_ok_iff p ev b b' outs).1 h
    rw [(addAll_entries b outs).1, List.mem_append]
    constructor
    · intro hm
      rcases hm with hm | hm
      · exact hm
      · exact absurd (List.mem_map.2 ⟨e, hm, rfl⟩) other
    · exact Or.inl
  | update r o =>
    obtain ⟨e0, hg, hu, rfl⟩ := (update_ok_iff p ev b b' r o).1 h
    have hne : e.ref ≠ r := fun hr => other (by simp [touched, hr])
    constructor
    · intro hm
      rcases mem_replace hm with ⟨hx, _⟩ | ⟨y, hy, hyr, rfl⟩
      · exact hx
      · exact absurd hyr.symm (fun h => hne (by simpa using h.symm))
    · intro hm
      unfold Board.replace
      exact List.mem_map.2 ⟨e, hm, by simp [hne]⟩
  | burn r bu =>
    obtain ⟨e0, hg, hu, rfl⟩ := (burn_ok_iff p ev b b' r bu).1 h
    have hne : e.ref ≠ r := fun hr => other (by simp [touched, hr])
    unfold Board.remove
    constructor
    · intro hm; exact (List.mem_filter.1 hm).1
    · intro hm; exact List.mem_filter.2 ⟨hm, by simpa using hne⟩

theorem outRefusal_of_tokens (p : Params) (ev : Evidence) (o : Out) (wrong : o.tokens ≠ 1) :
    outRefusal p ev o = some .notOneToken := by
  unfold outRefusal
  rw [if_pos wrong]

theorem outRefusal_of_deposit (p : Params) (ev : Evidence) (o : Out) (one : o.tokens = 1)
    (unpaid : o.paid ≠ p.deposit) : outRefusal p ev o = some .depositNotPaid := by
  unfold outRefusal
  rw [if_neg (by simp [one]), if_pos unpaid]

theorem outRefusal_of_board (p : Params) (ev : Evidence) (o : Out) (one : o.tokens = 1)
    (paid : o.paid = p.deposit) (elsewhere : o.atBoard = false) :
    outRefusal p ev o = some .notAtBoard := by
  unfold outRefusal
  rw [if_neg (by simp [one]), if_neg (by simp [paid]), if_pos elsewhere]

theorem outRefusal_of_writer (p : Params) (ev : Evidence) (o : Out) (one : o.tokens = 1)
    (paid : o.paid = p.deposit) (atBoard : o.atBoard = true) (unsigned : ev.txSigned o.datum.writer = false) :
    outRefusal p ev o = some .writerDidNotSign := by
  unfold outRefusal writerRefusal
  rw [if_neg (by simp [one]), if_neg (by simp [paid]), if_neg (by simp [atBoard]), if_neg (by simp [unsigned])]

theorem mint_single_refused (p : Params) (ev : Evidence) (b : Board) (o : Out)
    (why : Refusal) (h : outRefusal p ev o = some why) :
    stepFn p ev b (.mint [o]) = .error why := by
  simp [stepFn, mintRefusal, h]

theorem update_refused (p : Params) (ev : Evidence) (b : Board) (r : EntryId) (o : Out)
    (e : Entry) (why : Refusal) (present : b.get r = some e)
    (h : updateRefusal ev e o = some why) : stepFn p ev b (.update r o) = .error why := by
  simp [stepFn, present, h]

theorem burn_refused (p : Params) (ev : Evidence) (b : Board) (r : EntryId) (bu : Burn)
    (e : Entry) (why : Refusal) (present : b.get r = some e)
    (h : burnRefusal ev e bu = some why) : stepFn p ev b (.burn r bu) = .error why := by
  simp [stepFn, present, h]

theorem get_replace (b : Board) (r : EntryId) (d : Datum) (e : Entry) (h : b.get r = some e) :
    (b.replace r d).get r = some { e with datum := d } := by
  obtain ⟨_, her⟩ := get_some h
  unfold Board.get Board.replace at *
  simp only [List.find?_map]
  have hf : ((fun x : Entry => x.ref == r) ∘
      fun e : Entry => if e.ref = r then { e with datum := d } else e) = fun x => x.ref == r := by
    funext x
    by_cases hx : x.ref = r <;> simp [hx]
  rw [hf, h]
  simp [her]

theorem refusalOf_mint_single (p : Params) (ev : Evidence) (b : Board) (o : Out) :
    refusalOf (stepFn p ev b (.mint [o])) = outRefusal p ev o := by
  cases h : outRefusal p ev o with
  | some why => rw [mint_single_refused p ev b o why h]; rfl
  | none =>
    have : stepFn p ev b (.mint [o]) = .ok (b.addAll [o]) :=
      (mint_ok_iff p ev b _ [o]).2 ⟨by simp, by simpa using h, rfl⟩
    rw [this]; rfl

theorem refusalOf_update (p : Params) (ev : Evidence) (b : Board) (r : EntryId) (o : Out) :
    refusalOf (stepFn p ev b (.update r o)) =
      (match b.get r with
        | none => some .noSuchEntry
        | some e => updateRefusal ev e o) := by
  cases hg : b.get r with
  | none => simp [stepFn, hg, refusalOf]
  | some e =>
    cases hu : updateRefusal ev e o with
    | some why => simp [stepFn, hg, hu, refusalOf]
    | none => simp [stepFn, hg, hu, refusalOf]

/-- A parameter record for the examples: a deposit of two million lovelace. -/
def exampleParams : Params :=
  ⟨2000000, by decide⟩

namespace Examples

def d0 : Datum := ⟨"ck", "content"⟩

def pOn : Params := exampleParams

def oGood : Out := ⟨"EAAA", d0, 1, 2000000, true⟩

def e0 : Entry := ⟨0, "EAAA", d0, 2000000⟩

def ev0 : Evidence := Evidence.ofSigners ["ck"]

def evNone : Evidence := Evidence.ofSigners []

def b0 : Board := Board.empty

def b1 : Board := ⟨[e0], 1⟩

theorem reach_b0 (p : Params) : Reach p b0 := Reach.start

theorem reach_b1 : Reach pOn b1 :=
  Reach.step b0 b1 ev0 (.mint [oGood]) (reach_b0 pOn) (by rfl)

end Examples

end CardanoKeri.OobiBoard
