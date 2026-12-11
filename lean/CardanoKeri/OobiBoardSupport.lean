import CardanoKeri.OobiBoard

/-! The invariant of reachable boards, the order an entry's date may climb in, and the
constants that the statements of `CardanoKeri.OobiBoardGoals` use. -/
namespace CardanoKeri.OobiBoard

/-- What every board a step produces satisfies, under a parameter record: each entry is
found by its target's prefix, has a well-formed date, holds the deposit, is a witness
record only when switched on and then is about its own witness; identities are distinct
and below the next identity to give. -/
def Good (p : Params) (b : Board) : Prop :=
  (∀ e ∈ b.entries,
    hasPrefix e.name (p.prefixOf e.datum.target) = true
    ∧ (parseDt e.datum.date).isSome = true
    ∧ e.deposit = p.deposit
    ∧ (e.kind = .witnessRecord → p.witnessRecords = true ∧ e.datum.target = e.datum.writer))
  ∧ (b.entries.map (·.ref)).Nodup
  ∧ ∀ e ∈ b.entries, e.ref < b.next

/-- A date text that is the same text or denotes a strictly later instant. -/
def Climb (d d' : String) : Prop :=
  d' = d ∨ ∃ c n, instantOf d = some c ∧ instantOf d' = some n ∧ c < n

/-- An identity that is not live and will never be given again. -/
def Gone (r : EntryId) (b : Board) : Prop :=
  r < b.next ∧ r ∉ b.entries.map (·.ref)


/-- A writer is spoken for through a view when its checkpoint is live and the keys of the
checkpoint whose signature is present satisfy its threshold, as the repository evaluates
it (`CardanoKeri.Duplicity.Threshold.satisfied`). -/
def IntroSigned (v : View) (writer : Aid) (ok : KeriKey → Bool) : Prop :=
  ∃ c, v.get writer = some c ∧ c.live = true ∧ c.met ok = true

/-- A datum names a Cardano key whose signature the transaction carries. -/
def NamedKeySigned (ev : Evidence) (key : Option Key) : Prop :=
  ∃ k, key = some k ∧ ev.txSigned k = true

/-- A datum of a kind is authenticated for a view when the selected writer rule accepts it
(R1, R2, R3): a witness record about its own witness carries that witness's signature; an
address entry carries, under the introduction rule, a signature of a current key of its
writer's live checkpoint over the datum, and under the named-key rule, the signature of
the Cardano key its datum names on the transaction. -/
def Authenticated (p : Params) (ev : Evidence) (v : View) (kind : Kind) (d : Datum) : Prop :=
  (kind = .witnessRecord ∧ d.target = d.writer ∧ ev.witnessSigned d = true) ∨
  (kind = .address ∧
    ((p.rule = .introduction ∧ IntroSigned v d.writer (fun k => ev.verifies k d)) ∨
     (p.rule = .namedKey ∧ NamedKeySigned ev d.key)))

/-- A burn is authorized by the writer of an address entry for a payment destination when,
under the introduction rule, a threshold of distinct current keys signed the withdrawal of
this entry with this destination, and under the named-key rule, the named key signed the
burn transaction. The evidence that published the entry is not read. -/
def BurnAuthorized (p : Params) (ev : Evidence) (v : View) (e : Entry) (destination : String) :
    Prop :=
  e.kind = .address ∧
    ((p.rule = .introduction ∧
        IntroSigned v e.datum.writer (fun k => ev.burnVerifies k (e.withdrawal destination))) ∨
     (p.rule = .namedKey ∧ NamedKeySigned ev e.datum.key))


theorem get_some {b : Board} {r : EntryId} {e : Entry} (h : b.get r = some e) :
    e ∈ b.entries ∧ e.ref = r := by
  unfold Board.get at h
  have := List.find?_some h
  exact ⟨List.mem_of_find?_eq_some h, by simpa using this⟩

theorem get_none {b : Board} {r : EntryId} (h : b.get r = none) :
    ∀ e ∈ b.entries, e.ref ≠ r := by
  intro e he hr
  unfold Board.get at h
  have := List.find?_eq_none.1 h e he
  simp [hr] at this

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
      simp [List.find?_cons, hx, ih hm nodup.2]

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

theorem introductionRefusal_none_iff (v : View) (w : Aid) (ok : KeriKey → Bool) :
    introductionRefusal v w ok = none ↔ IntroSigned v w ok := by
  unfold introductionRefusal IntroSigned
  cases hg : v.get w with
  | none => simp
  | some c =>
    by_cases hl : c.live = false
    · simp [hl]
    · have hl' : c.live = true := by simpa using hl
      by_cases hm : c.met ok = true
      · simp [hl, hm, hl']
      · simp [hl, hm, hl']

theorem namedKeyRefusal_none_iff (ev : Evidence) (key : Option Key) :
    namedKeyRefusal ev key = none ↔ NamedKeySigned ev key := by
  unfold namedKeyRefusal NamedKeySigned
  cases key with
  | none => simp
  | some k => by_cases ht : ev.txSigned k = true <;> simp [ht]

theorem authRefusal_none_iff (p : Params) (ev : Evidence) (v : View) (kind : Kind) (d : Datum) :
    authRefusal p ev v kind d = none ↔ Authenticated p ev v kind d := by
  unfold authRefusal Authenticated
  cases kind with
  | witnessRecord =>
    by_cases h1 : d.target = d.writer <;> by_cases h2 : ev.witnessSigned d = true <;>
      simp [h1, h2]
  | address =>
    cases hr : p.rule with
    | introduction => simp [introductionRefusal_none_iff]
    | namedKey => simp [namedKeyRefusal_none_iff]

theorem burnAuthRefusal_none_iff (p : Params) (ev : Evidence) (v : View) (e : Entry)
    (destination : String) (address : e.kind = .address) :
    burnAuthRefusal p ev v e destination = none ↔ BurnAuthorized p ev v e destination := by
  unfold burnAuthRefusal BurnAuthorized
  cases hr : p.rule with
  | introduction => simp [introductionRefusal_none_iff, address]
  | namedKey => simp [namedKeyRefusal_none_iff, address]

theorem outRefusal_none_iff (p : Params) (ev : Evidence) (v : View) (o : Out) :
    outRefusal p ev v o = none ↔
      (o.kind = .witnessRecord → p.witnessRecords = true)
      ∧ hasPrefix o.name (p.prefixOf o.datum.target) = true
      ∧ (parseDt o.datum.date).isSome = true
      ∧ o.paid = p.deposit ∧ o.atBoard = true
      ∧ Authenticated p ev v o.kind o.datum := by
  rw [← authRefusal_none_iff]
  unfold outRefusal
  by_cases h1 : o.kind = .witnessRecord ∧ p.witnessRecords = false
  · rw [if_pos h1]
    constructor
    · intro h; cases h
    · intro h
      have := h.1 h1.1
      rw [h1.2] at this
      cases this
  · rw [if_neg h1]
    have h1' : (o.kind = .witnessRecord → p.witnessRecords = true) := by
      intro h
      cases hw : p.witnessRecords
      · exact absurd ⟨h, hw⟩ h1
      · rfl
    by_cases h2 : hasPrefix o.name (p.prefixOf o.datum.target) = false
    · rw [if_pos h2]
      constructor
      · intro h; cases h
      · intro h; exact absurd h.2.1 (by simp [h2])
    · rw [if_neg h2]
      have h2' : hasPrefix o.name (p.prefixOf o.datum.target) = true := by simpa using h2
      by_cases h3 : (parseDt o.datum.date).isNone = true
      · rw [if_pos h3]
        constructor
        · intro h; cases h
        · intro h
          have h31 := h.2.2.1
          cases hp : parseDt o.datum.date <;> simp_all
      · rw [if_neg h3]
        have h3' : (parseDt o.datum.date).isSome = true := by
          cases hp : parseDt o.datum.date <;> simp_all
        by_cases h4 : o.paid ≠ p.deposit
        · rw [if_pos h4]
          constructor
          · intro h; cases h
          · intro h; exact absurd h.2.2.2.1 h4
        · rw [if_neg h4]
          have h4' : o.paid = p.deposit := by simpa using h4
          by_cases h5 : o.atBoard = false
          · rw [if_pos h5]
            constructor
            · intro h; cases h
            · intro h; rw [h5] at h; exact absurd h.2.2.2.2.1 (by simp)
          · rw [if_neg h5]
            have h5' : o.atBoard = true := by simpa using h5
            exact ⟨fun h => ⟨h1', h2', h3', h4', h5', h⟩, fun h => h.2.2.2.2.2⟩

theorem mintRefusal_none_iff (p : Params) (ev : Evidence) (v : View) (outs : List Out) :
    mintRefusal p ev v outs = none ↔ ∀ o ∈ outs, outRefusal p ev v o = none := by
  induction outs with
  | nil => simp [mintRefusal]
  | cons o os ih =>
    unfold mintRefusal
    cases h : outRefusal p ev v o with
    | some why => simp [h]
    | none => simp [h, ih]

theorem mint_ok_iff (p : Params) (ev : Evidence) (v : View) (b b' : Board) (outs : List Out) :
    stepFn p ev v b (.mint outs) = .ok b' ↔
      outs ≠ [] ∧ (∀ o ∈ outs, outRefusal p ev v o = none) ∧ b' = b.addAll outs := by
  unfold stepFn
  by_cases he : outs = []
  · subst he; simp
  · have hne : outs.isEmpty = false := by cases outs <;> simp_all
    simp only [hne, Bool.false_eq_true, if_false]
    cases hm : mintRefusal p ev v outs with
    | some why =>
      constructor
      · intro h; cases h
      · intro h
        exact absurd ((mintRefusal_none_iff p ev v outs).2 h.2.1) (by rw [hm]; simp)
    | none =>
      constructor
      · intro h
        injection h with h
        exact ⟨he, (mintRefusal_none_iff p ev v outs).1 hm, h.symm⟩
      · rintro ⟨_, _, rfl⟩
        rfl

theorem ite_some_none_iff {α : Type} (c : Prop) [Decidable c] (x : α) (t : Option α) :
    (if c then some x else t) = none ↔ ¬ c ∧ t = none := by
  by_cases h : c <;> simp [h]

theorem tail_none_iff (x : Option Refusal) (n : Bool) :
    (match x with | some why => some why | none => if n = true then none else some Refusal.notNewer)
      = none ↔ x = none ∧ n = true := by
  cases x <;> cases n <;> simp

theorem updateRefusal_none_iff (p : Params) (ev : Evidence) (v : View) (e : Entry) (o : Out) :
    updateRefusal p ev v e o = none ↔
      o.kind = e.kind ∧ o.name = e.name ∧ o.datum.target = e.datum.target
      ∧ o.datum.writer = e.datum.writer ∧ o.datum.key = e.datum.key
      ∧ (parseDt o.datum.date).isSome = true ∧ o.paid = e.deposit ∧ o.atBoard = true
      ∧ Authenticated p ev v e.kind o.datum ∧ newerThan e.datum.date o.datum.date = true := by
  rw [← authRefusal_none_iff]
  unfold updateRefusal
  by_cases h1 : o.kind ≠ e.kind
  · rw [if_pos h1]; exact ⟨(fun h => by cases h), fun h => absurd h.1 h1⟩
  rw [if_neg h1]
  have h1' : o.kind = e.kind := by simpa using h1
  by_cases h2 : o.name ≠ e.name
  · rw [if_pos h2]; exact ⟨(fun h => by cases h), fun h => absurd h.2.1 h2⟩
  rw [if_neg h2]
  have h2' : o.name = e.name := by simpa using h2
  by_cases h3 : o.datum.target ≠ e.datum.target
  · rw [if_pos h3]; exact ⟨(fun h => by cases h), fun h => absurd h.2.2.1 h3⟩
  rw [if_neg h3]
  have h3' : o.datum.target = e.datum.target := by simpa using h3
  by_cases h4 : o.datum.writer ≠ e.datum.writer ∨ o.datum.key ≠ e.datum.key
  · rw [if_pos h4]
    refine ⟨(fun h => by cases h), fun h => ?_⟩
    rcases h4 with h4 | h4
    · exact absurd h.2.2.2.1 h4
    · exact absurd h.2.2.2.2.1 h4
  rw [if_neg h4]
  have h4' : o.datum.writer = e.datum.writer ∧ o.datum.key = e.datum.key := by simpa using h4
  by_cases h5 : (parseDt o.datum.date).isNone = true
  · rw [if_pos h5]
    refine ⟨(fun h => by cases h), fun h => ?_⟩
    have h51 := h.2.2.2.2.2.1
    cases hp : parseDt o.datum.date <;> simp_all
  rw [if_neg h5]
  have h5' : (parseDt o.datum.date).isSome = true := by
    cases hp : parseDt o.datum.date <;> simp_all
  by_cases h6 : o.paid ≠ e.deposit
  · rw [if_pos h6]; exact ⟨(fun h => by cases h), fun h => absurd h.2.2.2.2.2.2.1 h6⟩
  rw [if_neg h6]
  have h6' : o.paid = e.deposit := by simpa using h6
  by_cases h7 : o.atBoard = false
  · rw [if_pos h7]
    refine ⟨(fun h => by cases h), fun h => ?_⟩
    have h71 := h.2.2.2.2.2.2.2.1
    rw [h7] at h71
    cases h71
  rw [if_neg h7]
  have h7' : o.atBoard = true := by simpa using h7
  cases hx : authRefusal p ev v e.kind o.datum <;> cases hn : newerThan e.datum.date o.datum.date <;>
    simp [hx, hn, h1', h2', h3', h4'.1, h4'.2, h5', h6', h7']

theorem update_ok_iff (p : Params) (ev : Evidence) (v : View) (b b' : Board) (r : EntryId)
    (o : Out) :
    stepFn p ev v b (.update r o) = .ok b' ↔
      ∃ e, b.get r = some e ∧ updateRefusal p ev v e o = none ∧ b' = b.replace r o.datum := by
  simp only [stepFn]
  cases hg : b.get r with
  | none => simp
  | some e =>
    dsimp only
    cases hu : updateRefusal p ev v e o with
    | some why => simp [hu]
    | none =>
      constructor
      · intro h
        injection h with h
        exact ⟨e, rfl, hu, h.symm⟩
      · rintro ⟨e', he, _, rfl⟩
        rfl

theorem burnRefusal_none_iff (p : Params) (ev : Evidence) (v : View) (e : Entry) (bu : Burn) :
    burnRefusal p ev v e bu = none ↔
      e.kind = .address ∧ bu.tokenBurned = true ∧ BurnAuthorized p ev v e bu.destination
      ∧ bu.donation = e.deposit / 2 ∧ bu.toWriter = e.deposit / 2 := by
  unfold burnRefusal
  cases hk : e.kind with
  | witnessRecord => simp
  | address =>
    simp only [reduceCtorEq, if_false]
    cases ht : bu.tokenBurned with
    | false => simp
    | true =>
      simp only [Bool.false_eq_true, if_false, true_and]
      rw [← burnAuthRefusal_none_iff p ev v e bu.destination hk]
      cases hr : burnAuthRefusal p ev v e bu.destination with
      | some why => simp
      | none =>
        by_cases h1 : bu.donation ≠ e.deposit / 2
        · simp [h1]
        · have h1' : bu.donation = e.deposit / 2 := by simpa using h1
          by_cases h2 : bu.toWriter ≠ e.deposit / 2
          · simp [h1', h2]
          · have h2' : bu.toWriter = e.deposit / 2 := by simpa using h2
            simp [h1', h2']

theorem burn_ok_iff (p : Params) (ev : Evidence) (v : View) (b b' : Board) (r : EntryId)
    (bu : Burn) :
    stepFn p ev v b (.burn r bu) = .ok b' ↔
      ∃ e, b.get r = some e ∧ burnRefusal p ev v e bu = none ∧ b' = b.remove r := by
  simp only [stepFn]
  cases hg : b.get r with
  | none => simp
  | some e =>
    dsimp only
    cases hu : burnRefusal p ev v e bu with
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
    ∃ o ∈ outs, e.kind = o.kind ∧ e.name = o.name ∧ e.datum = o.datum ∧ e.deposit = o.paid := by
  induction outs generalizing n with
  | nil => simp [Board.fresh] at h
  | cons o os ih =>
    simp only [Board.fresh, List.mem_cons] at h
    rcases h with rfl | h
    · exact ⟨o, by simp, rfl, rfl, rfl, rfl⟩
    · obtain ⟨o', ho, hh⟩ := ih (n + 1) h
      exact ⟨o', List.mem_cons_of_mem _ ho, hh⟩

theorem fresh_ref_range (n : Nat) (outs : List Out) (e : Entry) (h : e ∈ Board.fresh n outs) :
    n ≤ e.ref ∧ e.ref < n + outs.length := by
  have : e.ref ∈ (Board.fresh n outs).map (·.ref) := List.mem_map.2 ⟨e, h, rfl⟩
  rw [fresh_refs, List.mem_range'_1] at this
  exact this

theorem eq_of_ref_eq {l : List Entry} (nodup : (l.map (·.ref)).Nodup) {x y : Entry}
    (hx : x ∈ l) (hy : y ∈ l) (h : x.ref = y.ref) : x = y := by
  have a := find_of_mem l x hx nodup
  have b := find_of_mem l y hy nodup
  rw [h] at a
  rw [a] at b
  exact Option.some.inj b

theorem good_mint (p : Params) (ev : Evidence) (v : View) (b b' : Board) (outs : List Out)
    (g : Good p b) (h : stepFn p ev v b (.mint outs) = .ok b') : Good p b' := by
  obtain ⟨_, hall, rfl⟩ := (mint_ok_iff p ev v b b' outs).1 h
  obtain ⟨he, hn⟩ := addAll_entries b outs
  refine ⟨?_, ?_, ?_⟩
  · intro e hm
    rw [he, List.mem_append] at hm
    rcases hm with hm | hm
    · exact g.1 e hm
    · obtain ⟨o, ho, hk, hnm, hd, hdep⟩ := fresh_mem b.next outs e hm
      obtain ⟨hs, hpre, hparse, hpaid, _, hauth⟩ := (outRefusal_none_iff p ev v o).1 (hall o ho)
      rw [hnm, hd, hdep]
      refine ⟨hpre, hparse, hpaid, ?_⟩
      intro hw
      have hw' : o.kind = .witnessRecord := hk ▸ hw
      refine ⟨hs hw', ?_⟩
      rcases hauth with ⟨_, htw, _⟩ | ⟨hka, _⟩
      · exact htw
      · rw [hka] at hw'; cases hw'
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

theorem good_update (p : Params) (ev : Evidence) (v : View) (b b' : Board) (r : EntryId)
    (o : Out) (g : Good p b) (h : stepFn p ev v b (.update r o) = .ok b') : Good p b' := by
  obtain ⟨e, hg, hu, rfl⟩ := (update_ok_iff p ev v b b' r o).1 h
  obtain ⟨hem, her⟩ := get_some hg
  obtain ⟨hk, hn, ht, hw, hky, hparse, hpaid, _, _, _⟩ := (updateRefusal_none_iff p ev v e o).1 hu
  refine ⟨?_, ?_, ?_⟩
  · intro x hx
    rcases mem_replace hx with ⟨hx, _⟩ | ⟨y, hy, hyr, rfl⟩
    · exact g.1 x hx
    · have hye : y = e := eq_of_ref_eq g.2.1 hy hem (by rw [hyr, her])
      subst hye
      obtain ⟨a1, a2, a3, a4⟩ := g.1 y hy
      refine ⟨?_, hparse, a3, ?_⟩
      · show hasPrefix y.name (p.prefixOf o.datum.target) = true
        rw [ht]; exact a1
      · intro hwr
        obtain ⟨b1, b2⟩ := a4 hwr
        exact ⟨b1, by show o.datum.target = o.datum.writer; rw [ht, hw]; exact b2⟩
  · rw [replace_refs]; exact g.2.1
  · intro x hx
    unfold Board.replace at hx ⊢
    obtain ⟨y, hy, hxy⟩ := List.mem_map.1 hx
    have hlt := g.2.2 y hy
    by_cases hr : y.ref = r
    · rw [if_pos hr] at hxy; subst hxy; exact hlt
    · rw [if_neg hr] at hxy; subst hxy; exact hlt

theorem good_burn (p : Params) (ev : Evidence) (v : View) (b b' : Board) (r : EntryId)
    (bu : Burn) (g : Good p b) (h : stepFn p ev v b (.burn r bu) = .ok b') :
    Good p b' := by
  obtain ⟨e, hg, hu, rfl⟩ := (burn_ok_iff p ev v b b' r bu).1 h
  unfold Board.remove
  refine ⟨?_, ?_, ?_⟩
  · intro x hx
    exact g.1 x ((List.mem_filter.1 hx).1)
  · exact (List.Sublist.map _ List.filter_sublist).nodup g.2.1
  · intro x hx
    exact g.2.2 x ((List.mem_filter.1 hx).1)

theorem good_step (p : Params) (ev : Evidence) (v : View) (b b' : Board) (a : Action)
    (g : Good p b) (h : stepFn p ev v b a = .ok b') : Good p b' := by
  cases a with
  | mint outs => exact good_mint p ev v b b' outs g h
  | update r o => exact good_update p ev v b b' r o g h
  | burn r bu => exact good_burn p ev v b b' r bu g h

theorem except_map_ok {ε α β : Type} (f : α → β) (x : Except ε α) (y : β) :
    x.map f = .ok y ↔ ∃ a, x = .ok a ∧ y = f a := by
  cases x <;> simp [Except.map, eq_comm]

theorem worldFn_board_ok (p : Params) (ev : Evidence) (w w' : World) (a : Action) :
    worldFn p ev w (.board a) = .ok w' ↔
      ∃ b', stepFn p ev w.view w.board a = .ok b' ∧ w' = { w with board := b' } :=
  except_map_ok _ _ _

theorem worldFn_env_ok (p : Params) (ev : Evidence) (w w' : World) (m : EnvMove) :
    worldFn p ev w (.env m) = .ok w' ↔
      ∃ v', w.view.step m = .ok v' ∧ w' = { w with view := v' } := by
  cases hs : w.view.step m with
  | error why => simp [worldFn, hs]
  | ok v' => simp [worldFn, hs, eq_comm]

theorem good_world_step (p : Params) (ev : Evidence) (w w' : World) (m : Move)
    (g : Good p w.board) (h : worldFn p ev w m = .ok w') : Good p w'.board := by
  cases m with
  | board a =>
    obtain ⟨b', hb, rfl⟩ := (worldFn_board_ok p ev w w' a).1 h
    exact good_step p ev w.view w.board b' a g hb
  | env m =>
    obtain ⟨v', _, rfl⟩ := (worldFn_env_ok p ev w w' m).1 h
    exact g

theorem reach_good (p : Params) (w : World) (h : Reach p w) : Good p w.board := by
  induction h with
  | start v _ => exact ⟨by simp [Board.empty], by simp [Board.empty], by simp [Board.empty]⟩
  | step w w' ev m _ hs ih => exact good_world_step p ev w w' m ih hs

/-- A parameter record for the examples: the given writer rule and witness-record switch,
a deposit of two million lovelace and the first four characters of a target as its prefix. -/
def exampleParams (rule : WriterRule) (witnessRecords : Bool) : Params :=
  ⟨rule, 2000000, by decide, witnessRecords, fun a => (a.take 4).toString⟩

/-- A datum of the examples. -/
def exampleDatum (target writer date : String) : Datum :=
  ⟨target, "http://oobi.example/" ++ target, writer, date, none⟩

/-- The date of the examples. -/
def exampleDate : String := "2026-12-11T10:00:00.000000+00:00"

/-- An address entry of the examples. -/
def exampleEntry : Entry :=
  ⟨0, .address, "EAAA00", exampleDatum "EAAA" "EAAA" exampleDate, 2000000⟩
theorem newerThan_iff (cur next : String) :
    newerThan cur next = true ↔
      ∃ c n, instantOf cur = some c ∧ instantOf next = some n ∧ c < n := by
  unfold newerThan
  cases hc : instantOf cur <;> cases hn : instantOf next <;> simp

theorem climb_trans {d d' d'' : String} (h1 : Climb d d') (h2 : Climb d' d'') : Climb d d'' := by
  rcases h1 with rfl | ⟨c, n, hc, hn, hlt⟩
  · exact h2
  · rcases h2 with rfl | ⟨c2, n2, hc2, hn2, hlt2⟩
    · exact Or.inr ⟨c, n, hc, hn, hlt⟩
    · rw [hn] at hc2
      cases hc2
      exact Or.inr ⟨c, n2, hc, hn2, Int.lt_trans hlt hlt2⟩

theorem frame (p : Params) (ev : Evidence) (v : View) (b b' : Board) (a : Action)
    (h : stepFn p ev v b a = .ok b') (e : Entry) (other : e.ref ∉ touched b a) :
    e ∈ b'.entries ↔ e ∈ b.entries := by
  cases a with
  | mint outs =>
    obtain ⟨_, _, rfl⟩ := (mint_ok_iff p ev v b b' outs).1 h
    rw [(addAll_entries b outs).1, List.mem_append]
    constructor
    · intro hm
      rcases hm with hm | hm
      · exact hm
      · exact absurd (List.mem_map.2 ⟨e, hm, rfl⟩) other
    · exact Or.inl
  | update r o =>
    obtain ⟨e0, hg, hu, rfl⟩ := (update_ok_iff p ev v b b' r o).1 h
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
    obtain ⟨e0, hg, hu, rfl⟩ := (burn_ok_iff p ev v b b' r bu).1 h
    have hne : e.ref ≠ r := fun hr => other (by simp [touched, hr])
    unfold Board.remove
    constructor
    · intro hm; exact (List.mem_filter.1 hm).1
    · intro hm; exact List.mem_filter.2 ⟨hm, by simpa using hne⟩

theorem step_climb (p : Params) (ev : Evidence) (v : View) (b b' : Board) (a : Action)
    (g : Good p b) (h : stepFn p ev v b a = .ok b') (e : Entry) (he : e ∈ b.entries) :
    (∃ e' ∈ b'.entries, e'.ref = e.ref ∧ Climb e.datum.date e'.datum.date)
      ∨ ∃ bu, a = .burn e.ref bu := by
  by_cases hr : e.ref ∈ touched b a
  · cases a with
    | mint outs =>
      exfalso
      obtain ⟨x, hx, hxr⟩ := List.mem_map.1 hr
      have h1 := (fresh_ref_range b.next outs x hx).1
      have h2 := g.2.2 e he
      have h3 : x.ref = e.ref := hxr
      rw [h3] at h1
      exact absurd h2 (Nat.not_lt.2 h1)
    | update r o =>
      have hr' : e.ref = r := by simpa [touched] using hr
      obtain ⟨e0, hg, hu, rfl⟩ := (update_ok_iff p ev v b b' r o).1 h
      obtain ⟨hem, her⟩ := get_some hg
      have hee : e = e0 := eq_of_ref_eq g.2.1 he hem (by rw [hr', her])
      subst hee
      obtain ⟨_, _, _, _, _, _, _, _, _, hn⟩ := (updateRefusal_none_iff p ev v e o).1 hu
      obtain ⟨c, n, hc, hn', hlt⟩ := (newerThan_iff _ _).1 hn
      left
      refine ⟨{ e with datum := o.datum }, ?_, rfl, Or.inr ⟨c, n, hc, hn', hlt⟩⟩
      unfold Board.replace
      exact List.mem_map.2 ⟨e, he, by simp [hr']⟩
    | burn r bu =>
      have hr' : e.ref = r := by simpa [touched] using hr
      right
      exact ⟨bu, by rw [hr']⟩
  · left
    exact ⟨e, (frame p ev v b b' a h e hr).2 he, rfl, Or.inl rfl⟩

theorem step_gone (p : Params) (ev : Evidence) (v : View) (b b' : Board) (a : Action)
    (h : stepFn p ev v b a = .ok b') (r : EntryId) (gone : Gone r b) : Gone r b' := by
  obtain ⟨hlt, hnot⟩ := gone
  cases a with
  | mint outs =>
    obtain ⟨_, _, rfl⟩ := (mint_ok_iff p ev v b b' outs).1 h
    obtain ⟨he, hn⟩ := addAll_entries b outs
    refine ⟨Nat.lt_of_lt_of_le hlt (by rw [hn]; exact Nat.le_add_right _ _), ?_⟩
    rw [he, List.map_append, List.mem_append, fresh_refs, List.mem_range'_1]
    intro hm
    rcases hm with hm | hm
    · exact hnot hm
    · exact Nat.lt_irrefl _ (Nat.lt_of_lt_of_le hlt hm.1)
  | update r' o =>
    obtain ⟨e0, hg, hu, rfl⟩ := (update_ok_iff p ev v b b' r' o).1 h
    refine ⟨hlt, ?_⟩
    rw [replace_refs]; exact hnot
  | burn r' bu =>
    obtain ⟨e0, hg, hu, rfl⟩ := (burn_ok_iff p ev v b b' r' bu).1 h
    refine ⟨hlt, ?_⟩
    intro hm
    obtain ⟨x, hx, hxr⟩ := List.mem_map.1 hm
    exact hnot (List.mem_map.2 ⟨x, (List.mem_filter.1 hx).1, hxr⟩)

theorem burn_gone (p : Params) (ev : Evidence) (v : View) (b b' : Board) (r : EntryId)
    (bu : Burn) (g : Good p b) (h : stepFn p ev v b (.burn r bu) = .ok b') (e : Entry)
    (he : e ∈ b.entries) (hr : e.ref = r) : Gone e.ref b' := by
  obtain ⟨e0, hg, hu, rfl⟩ := (burn_ok_iff p ev v b b' r bu).1 h
  refine ⟨g.2.2 e he, ?_⟩
  intro hm
  obtain ⟨x, hx, hxr⟩ := List.mem_map.1 hm
  have := (List.mem_filter.1 hx).2
  simp only [decide_eq_true_eq] at this
  exact this (by rw [hxr, hr])

theorem world_gone (p : Params) (ev : Evidence) (w w' : World) (m : Move) (r : EntryId)
    (h : worldFn p ev w m = .ok w') (gone : Gone r w.board) : Gone r w'.board := by
  cases m with
  | board a =>
    obtain ⟨b', hb, rfl⟩ := (worldFn_board_ok p ev w w' a).1 h
    exact step_gone p ev w.view w.board b' a hb r gone
  | env m =>
    obtain ⟨v', _, rfl⟩ := (worldFn_env_ok p ev w w' m).1 h
    exact gone

theorem run_good (p : Params) (w w' : World) (ms : List (Evidence × Move))
    (run : Run p w ms w') (g : Good p w.board) : Good p w'.board := by
  induction run with
  | nil => exact g
  | cons w1 w2 w3 ev m ms hs _ ih => exact ih (good_world_step p ev w1 w2 m g hs)

theorem run_gone (p : Params) (w w' : World) (ms : List (Evidence × Move))
    (run : Run p w ms w') (r : EntryId) (gone : Gone r w.board) : Gone r w'.board := by
  induction run with
  | nil => exact gone
  | cons w1 w2 w3 ev m ms hs _ ih => exact ih (world_gone p ev w1 w2 m r hs gone)

theorem run_climb (p : Params) (w w' : World) (ms : List (Evidence × Move))
    (run : Run p w ms w') (g : Good p w.board) (e : Entry) (he : e ∈ w.board.entries)
    (e' : Entry) (he' : e' ∈ w'.board.entries) (same : e'.ref = e.ref) :
    Climb e.datum.date e'.datum.date := by
  induction run generalizing e with
  | nil =>
    have := eq_of_ref_eq g.2.1 he' he same
    subst this
    exact Or.inl rfl
  | cons w1 w2 w3 ev m ms hs hrun ih =>
    cases m with
    | env em =>
      have hb : w2.board = w1.board := by
        obtain ⟨v', _, rfl⟩ := (worldFn_env_ok p ev w1 w2 em).1 hs
        rfl
      have g2 : Good p w2.board := by rw [hb]; exact g
      exact ih g2 e (by rw [hb]; exact he) he' same
    | board a =>
      obtain ⟨b', hb, rfl⟩ := (worldFn_board_ok p ev w1 w2 a).1 hs
      have g2 := good_step p ev w1.view w1.board b' a g hb
      rcases step_climb p ev w1.view w1.board b' a g hb e he with ⟨e1, he1, hr1, hc1⟩ | ⟨bu, ha⟩
      · exact climb_trans hc1 (ih g2 e1 he1 he' (same.trans hr1.symm))
      · subst ha
        exfalso
        have hgone := burn_gone p ev w1.view w1.board b' e.ref bu g hb e he rfl
        have := run_gone p _ _ _ hrun e.ref hgone
        exact this.2 (by rw [← same]; exact List.mem_map.2 ⟨e', he', rfl⟩)

theorem outRefusal_of_switch (p : Params) (ev : Evidence) (v : View) (o : Out)
    (kind : o.kind = .witnessRecord) (off : p.witnessRecords = false) :
    outRefusal p ev v o = some .witnessRecordsOff := by
  unfold outRefusal
  rw [if_pos ⟨kind, off⟩]

theorem outRefusal_of_prefix (p : Params) (ev : Evidence) (v : View) (o : Out)
    (switch : o.kind = .witnessRecord → p.witnessRecords = true)
    (wrong : hasPrefix o.name (p.prefixOf o.datum.target) = false) :
    outRefusal p ev v o = some .wrongTokenPrefix := by
  unfold outRefusal
  have h1 : ¬ (o.kind = .witnessRecord ∧ p.witnessRecords = false) := by
    rintro ⟨hk, hw⟩
    have := switch hk
    rw [hw] at this
    cases this
  rw [if_neg h1, if_pos wrong]

theorem outRefusal_of_date (p : Params) (ev : Evidence) (v : View) (o : Out)
    (switch : o.kind = .witnessRecord → p.witnessRecords = true)
    (prefixed : hasPrefix o.name (p.prefixOf o.datum.target) = true)
    (malformed : parseDt o.datum.date = none) :
    outRefusal p ev v o = some .malformedDate := by
  unfold outRefusal
  have h1 : ¬ (o.kind = .witnessRecord ∧ p.witnessRecords = false) := by
    rintro ⟨hk, hw⟩
    have := switch hk
    rw [hw] at this
    cases this
  have h2 : ¬ (hasPrefix o.name (p.prefixOf o.datum.target) = false) := by rw [prefixed]; simp
  rw [if_neg h1, if_neg h2, if_pos (by rw [malformed]; rfl)]

theorem outRefusal_of_deposit (p : Params) (ev : Evidence) (v : View) (o : Out)
    (switch : o.kind = .witnessRecord → p.witnessRecords = true)
    (prefixed : hasPrefix o.name (p.prefixOf o.datum.target) = true)
    (dated : (parseDt o.datum.date).isSome = true) (unpaid : o.paid ≠ p.deposit) :
    outRefusal p ev v o = some .depositNotPaid := by
  unfold outRefusal
  have h1 : ¬ (o.kind = .witnessRecord ∧ p.witnessRecords = false) := by
    rintro ⟨hk, hw⟩
    have := switch hk
    rw [hw] at this
    cases this
  have h2 : ¬ (hasPrefix o.name (p.prefixOf o.datum.target) = false) := by rw [prefixed]; simp
  have h3 : ¬ ((parseDt o.datum.date).isNone = true) := by
    cases hp : parseDt o.datum.date <;> simp_all
  rw [if_neg h1, if_neg h2, if_neg h3, if_pos unpaid]

theorem outRefusal_of_board (p : Params) (ev : Evidence) (v : View) (o : Out)
    (switch : o.kind = .witnessRecord → p.witnessRecords = true)
    (prefixed : hasPrefix o.name (p.prefixOf o.datum.target) = true)
    (dated : (parseDt o.datum.date).isSome = true) (paid : o.paid = p.deposit)
    (elsewhere : o.atBoard = false) :
    outRefusal p ev v o = some .notAtBoard := by
  unfold outRefusal
  have h1 : ¬ (o.kind = .witnessRecord ∧ p.witnessRecords = false) := by
    rintro ⟨hk, hw⟩
    have := switch hk
    rw [hw] at this
    cases this
  have h2 : ¬ (hasPrefix o.name (p.prefixOf o.datum.target) = false) := by rw [prefixed]; simp
  have h3 : ¬ ((parseDt o.datum.date).isNone = true) := by
    cases hp : parseDt o.datum.date <;> simp_all
  have h4 : ¬ (o.paid ≠ p.deposit) := by simpa using paid
  rw [if_neg h1, if_neg h2, if_neg h3, if_neg h4, if_pos elsewhere]

theorem outRefusal_of_auth (p : Params) (ev : Evidence) (v : View) (o : Out)
    (switch : o.kind = .witnessRecord → p.witnessRecords = true)
    (prefixed : hasPrefix o.name (p.prefixOf o.datum.target) = true)
    (dated : (parseDt o.datum.date).isSome = true) (paid : o.paid = p.deposit)
    (atBoard : o.atBoard = true) (why : Refusal)
    (refused : authRefusal p ev v o.kind o.datum = some why) :
    outRefusal p ev v o = some why := by
  unfold outRefusal
  have h1 : ¬ (o.kind = .witnessRecord ∧ p.witnessRecords = false) := by
    rintro ⟨hk, hw⟩
    have := switch hk
    rw [hw] at this
    cases this
  have h2 : ¬ (hasPrefix o.name (p.prefixOf o.datum.target) = false) := by rw [prefixed]; simp
  have h3 : ¬ ((parseDt o.datum.date).isNone = true) := by
    cases hp : parseDt o.datum.date <;> simp_all
  have h4 : ¬ (o.paid ≠ p.deposit) := by simpa using paid
  have h5 : ¬ (o.atBoard = false) := by rw [atBoard]; simp
  rw [if_neg h1, if_neg h2, if_neg h3, if_neg h4, if_neg h5, refused]

theorem mint_single_refused (p : Params) (ev : Evidence) (v : View) (b : Board) (o : Out)
    (why : Refusal) (h : outRefusal p ev v o = some why) :
    stepFn p ev v b (.mint [o]) = .error why := by
  simp [stepFn, mintRefusal, h]

theorem update_refused (p : Params) (ev : Evidence) (v : View) (b : Board) (r : EntryId)
    (o : Out) (e : Entry) (why : Refusal) (present : b.get r = some e)
    (h : updateRefusal p ev v e o = some why) : stepFn p ev v b (.update r o) = .error why := by
  simp [stepFn, present, h]

theorem burn_refused (p : Params) (ev : Evidence) (v : View) (b : Board) (r : EntryId)
    (bu : Burn) (e : Entry) (why : Refusal) (present : b.get r = some e)
    (h : burnRefusal p ev v e bu = some why) : stepFn p ev v b (.burn r bu) = .error why := by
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

theorem view_get_rotate (v : View) (a : Aid) (c : Checkpoint) (ks : List KeriKey)
    (t : Duplicity.Threshold)
    (h : v.get a = some c) : (v.apply (.rotate a ks t)).get a = some ⟨ks, t, c.live⟩ := by
  unfold View.get View.apply at *
  simp only [List.find?_map] at *
  have hf : ((fun x : Aid × Checkpoint => x.1 == a) ∘
      fun e : Aid × Checkpoint => if e.1 == a then (a, ⟨ks, t, e.2.live⟩) else e)
        = fun x => x.1 == a := by
    funext x
    by_cases hx : x.1 = a
    · simp [hx]
    · simp [hx]
  rw [hf]
  cases hfind : List.find? (fun x : Aid × Checkpoint => x.1 == a) v with
  | none => rw [hfind] at h; simp at h
  | some x =>
    rw [hfind] at h
    have hx : x.1 = a := by simpa using List.find?_some hfind
    have hc : x.2 = c := by simpa using h
    simp [hx, hc]

theorem refusalOf_mint_single (p : Params) (ev : Evidence) (v : View) (b : Board) (o : Out) :
    refusalOf (stepFn p ev v b (.mint [o])) = outRefusal p ev v o := by
  cases h : outRefusal p ev v o with
  | some why => rw [mint_single_refused p ev v b o why h]; rfl
  | none =>
    have : stepFn p ev v b (.mint [o]) = .ok (b.addAll [o]) :=
      (mint_ok_iff p ev v b _ [o]).2 ⟨by simp, by simpa using h, rfl⟩
    rw [this]; rfl

theorem refusalOf_update (p : Params) (ev : Evidence) (v : View) (b : Board) (r : EntryId)
    (o : Out) :
    refusalOf (stepFn p ev v b (.update r o)) =
      (match b.get r with
        | none => some .noSuchEntry
        | some e => updateRefusal p ev v e o) := by
  cases hg : b.get r with
  | none => simp [stepFn, hg, refusalOf]
  | some e =>
    cases hu : updateRefusal p ev v e o with
    | some why => simp [stepFn, hg, hu, refusalOf]
    | none => simp [stepFn, hg, hu, refusalOf]

theorem weightedSum_unsigned (ws : List Duplicity.Fraction) (signed : List Bool)
    (h : ∀ b ∈ signed, b = false) : Duplicity.weightedSum ws signed = ⟨0, 1⟩ := by
  unfold Duplicity.weightedSum
  suffices key : ∀ (ws : List Duplicity.Fraction) (signed : List Bool)
      (total : Duplicity.Fraction), (∀ b ∈ signed, b = false) →
      (ws.zip signed).foldl (fun total x => if x.2 then total.add x.1 else total) total = total by
    exact key ws signed _ h
  intro ws
  induction ws with
  | nil => intro signed total _; simp
  | cons w ws ih =>
    intro signed total hs
    cases signed with
    | nil => simp
    | cons b bs =>
      have hb : b = false := hs b (by simp)
      simp [List.zip_cons_cons, hb, ih bs total (fun x hx => hs x (by simp [hx]))]

theorem clauseSum_unsigned (c : List Duplicity.Weight) : ∀ (signed : List Bool),
    (∀ b ∈ signed, b = false) → Duplicity.clauseSum c signed = ⟨0, 1⟩ := by
  induction c with
  | nil => intro signed _; simp [Duplicity.clauseSum]
  | cons w ws ih =>
    intro signed h
    cases w with
    | key f =>
      simp only [Duplicity.clauseSum]
      have hh : signed.headD false = false := by cases signed <;> simp_all
      rw [hh]
      simp only [Bool.false_eq_true, if_false]
      rw [ih _ (fun b hb => h b (List.mem_of_mem_drop hb))]
      rfl
    | group f ms =>
      simp only [Duplicity.clauseSum]
      rw [weightedSum_unsigned ms (signed.take ms.length)
        (fun b hb => h b (List.mem_of_mem_take hb))]
      have hz : Duplicity.Fraction.atLeastOne ⟨0, 1⟩ = false := by decide
      rw [hz]
      simp only [Bool.false_eq_true, if_false]
      rw [ih _ (fun b hb => h b (List.mem_of_mem_drop hb))]
      rfl

theorem threshold_unsatisfied_by_no_signer (t : Duplicity.Threshold) (keys : List KeriKey) :
    t.satisfied keys [] = false := by
  have hsigned : ∀ b ∈ keys.map (fun k => ([] : List Nat).contains k), b = false := by
    intro b hb
    obtain ⟨k, _, rfl⟩ := List.mem_map.1 hb
    simp
  cases t with
  | count n =>
    unfold Duplicity.Threshold.satisfied
    have : (List.filter id (keys.map (fun k => ([] : List Nat).contains k))) = [] := by
      apply List.filter_eq_nil_iff.2
      intro b hb
      simp [hsigned b hb]
    simp only [this]
    simp
    intro h1 h2
    omega
  | weighted clauses =>
    unfold Duplicity.Threshold.satisfied
    cases clauses with
    | nil => simp
    | cons c cs =>
      simp only [Duplicity.clausesSatisfied, Duplicity.clausesAuthorized]
      rw [clauseSum_unsigned c _ (fun b hb => hsigned b (List.mem_of_mem_take hb))]
      have hz : Duplicity.Fraction.atLeastOne ⟨0, 1⟩ = false := by decide
      simp [hz]

theorem rosterRefusal_none_iff (keys : List KeriKey) (t : Duplicity.Threshold) :
    rosterRefusal keys t = none ↔
      keys.isEmpty = false ∧ keys.Nodup ∧ thresholdWellFormed t keys.length = true := by
  unfold rosterRefusal
  by_cases h1 : keys.isEmpty = true
  · simp [h1]
  · have h1' : keys.isEmpty = false := by simpa using h1
    by_cases h2 : keys.Nodup
    · by_cases h3 : thresholdWellFormed t keys.length = false
      · simp [h1', h2, h3]
      · have h3' : thresholdWellFormed t keys.length = true := by simpa using h3
        simp [h1', h2, h3']
    · simp [h1', h2]

theorem view_step_ok (v v' : View) (m : EnvMove) :
    v.step m = .ok v' ↔ m.refusal = none ∧ v' = v.apply m := by
  unfold View.step
  cases h : m.refusal with
  | some why => simp
  | none => simp [eq_comm]

theorem admitted_apply (v : View) (m : EnvMove) (adm : v.Admitted) (ok : m.refusal = none) :
    (v.apply m).Admitted := by
  cases m with
  | retire a =>
    intro e he
    unfold View.apply at he
    obtain ⟨x, hx, rfl⟩ := List.mem_map.1 he
    by_cases hxa : x.1 == a
    · simp only [hxa, if_true]
      exact adm x hx
    · simp only [hxa]
      exact adm x hx
  | rotate a ks t =>
    obtain ⟨n1, n2, n3⟩ := (rosterRefusal_none_iff ks t).1 ok
    intro e he
    unfold View.apply at he
    obtain ⟨x, hx, rfl⟩ := List.mem_map.1 he
    by_cases hxa : x.1 == a
    · simp only [hxa, if_true]
      exact ⟨n1, n2, n3⟩
    · simp only [hxa]
      exact adm x hx
  | book a ks t =>
    obtain ⟨n1, n2, n3⟩ := (rosterRefusal_none_iff ks t).1 ok
    unfold View.apply
    by_cases hs : (v.get a).isSome = true
    · simp only [hs, if_true]
      exact adm
    · simp only [hs]
      intro e he
      rcases List.mem_cons.1 he with rfl | he
      · exact ⟨n1, n2, n3⟩
      · exact adm e he

theorem reach_admitted (p : Params) (w : World) (h : Reach p w) : w.view.Admitted := by
  induction h with
  | start v adm => exact adm
  | step w w' ev m _ hs ih =>
    cases m with
    | board a =>
      obtain ⟨b', _, rfl⟩ := (worldFn_board_ok p ev w w' a).1 hs
      exact ih
    | env em =>
      obtain ⟨v', hv, rfl⟩ := (worldFn_env_ok p ev w w' em).1 hs
      obtain ⟨hr, rfl⟩ := (view_step_ok _ _ _).1 hv
      exact admitted_apply _ _ ih hr

namespace Examples

def d0 : Datum := exampleDatum "EAAA" "EAAA" exampleDate

def view0 : View := [("EAAA", ⟨[1], .count 1, true⟩), ("EBBB", ⟨[2], .count 1, false⟩)]

theorem view0_admitted : view0.Admitted := by
  unfold View.Admitted view0
  decide

def pI : Params := exampleParams .introduction true

def pK : Params := exampleParams .namedKey true

def pOff : Params := exampleParams .introduction false

def oGood : Out := ⟨.address, "EAAA01", d0, 2000000, true⟩

def oWitness : Out := ⟨.witnessRecord, "EAAA01", d0, 2000000, true⟩

def e0 : Entry := ⟨0, .address, "EAAA01", d0, 2000000⟩

def ew : Entry := ⟨0, .witnessRecord, "EAAA01", d0, 2000000⟩

def ev0 : Evidence :=
  Evidence.ofTables [(1, d0)] [(1, e0.withdrawal "dest")] ["ck"] [d0]

def evNone : Evidence := Evidence.ofTables [] [] [] []

def w0 : World := ⟨Board.empty, view0⟩

def w1 : World := ⟨⟨[e0], 1⟩, view0⟩

def w2 : World := ⟨⟨[ew], 1⟩, view0⟩

theorem reach_w0 (p : Params) : Reach p w0 := Reach.start view0 view0_admitted

theorem reach_w1 : Reach pI w1 :=
  Reach.step w0 w1 ev0 (.board (.mint [oGood])) (reach_w0 pI) (by rfl)

theorem reach_w2 : Reach pI w2 :=
  Reach.step w0 w2 ev0 (.board (.mint [oWitness])) (reach_w0 pI) (by rfl)

end Examples

end CardanoKeri.OobiBoard
