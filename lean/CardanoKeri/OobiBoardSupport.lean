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


/-- A writer is spoken for through a view when its checkpoint is live and at least the
threshold, and at least one, of distinct keys of the checkpoint have their signature
present. -/
def IntroSigned (v : View) (writer : Aid) (ok : Key → Bool) : Prop :=
  ∃ c, v.get writer = some c ∧ c.live = true ∧
    ∃ ks : List Key, ks.Nodup ∧ (∀ k ∈ ks, k ∈ c.keys ∧ ok k = true) ∧ max 1 c.threshold ≤ ks.length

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

theorem mem_dedup (ks : List Key) (k : Key) : k ∈ dedup ks ↔ k ∈ ks := by
  induction ks with
  | nil => simp [dedup]
  | cons x xs ih =>
    simp only [dedup]
    by_cases h : x ∈ dedup xs
    · rw [if_pos h]
      constructor
      · intro hk; exact List.mem_cons_of_mem _ (ih.1 hk)
      · intro hk
        rcases List.mem_cons.1 hk with rfl | hk
        · exact h
        · exact ih.2 hk
    · rw [if_neg h]
      simp [ih]

theorem nodup_dedup (ks : List Key) : (dedup ks).Nodup := by
  induction ks with
  | nil => simp [dedup]
  | cons x xs ih =>
    simp only [dedup]
    by_cases h : x ∈ dedup xs
    · rw [if_pos h]; exact ih
    · rw [if_neg h]; exact List.nodup_cons.2 ⟨h, ih⟩

theorem length_le_of_nodup_subset : ∀ (ks l : List Key), ks.Nodup → (∀ k ∈ ks, k ∈ l) →
    ks.length ≤ l.length
  | [], l, _, _ => by simp
  | k :: ks, l, nd, sub => by
    rw [List.nodup_cons] at nd
    have hk : k ∈ l := sub k (List.mem_cons_self ..)
    have h2 := length_le_of_nodup_subset ks (l.erase k) nd.2 (fun x hx => by
      have hne : x ≠ k := fun h => nd.1 (h ▸ hx)
      exact (List.mem_erase_of_ne hne).2 (sub x (List.mem_cons_of_mem _ hx)))
    rw [List.length_erase_of_mem hk] at h2
    have : 0 < l.length := List.length_pos_of_mem hk
    simp only [List.length_cons]
    omega

theorem met_iff (c : Checkpoint) (ok : Key → Bool) :
    c.met ok = true ↔ ∃ ks : List Key, ks.Nodup ∧ (∀ k ∈ ks, k ∈ c.keys ∧ ok k = true)
      ∧ max 1 c.threshold ≤ ks.length := by
  unfold Checkpoint.met signing
  rw [decide_eq_true_iff]
  constructor
  · intro h
    refine ⟨(dedup c.keys).filter ok, (nodup_dedup _).filter _, fun k hk => ?_, h⟩
    have := List.mem_filter.1 hk
    exact ⟨(mem_dedup _ _).1 this.1, by simpa using this.2⟩
  · rintro ⟨ks, nd, hk, hl⟩
    refine Nat.le_trans hl (length_le_of_nodup_subset ks _ nd fun k hmem => ?_)
    obtain ⟨h1, h2⟩ := hk k hmem
    exact List.mem_filter.2 ⟨(mem_dedup _ _).2 h1, by simpa using h2⟩

theorem introductionRefusal_none_iff (v : View) (w : Aid) (ok : Key → Bool) :
    introductionRefusal v w ok = none ↔ IntroSigned v w ok := by
  unfold introductionRefusal IntroSigned
  cases hg : v.get w with
  | none => simp
  | some c =>
    by_cases hl : c.live = false
    · simp [hl]
    · have hl' : c.live = true := by simpa using hl
      by_cases hm : c.met ok = true
      · simp [hl, hm, hl', (met_iff c ok).1 hm]
      · simp only [hl, hm, if_false, Bool.false_eq_true, reduceCtorEq]
        constructor
        · intro h; cases h
        · rintro ⟨c', hc', _, hks⟩
          have : c' = c := Option.some.inj hc'.symm
          subst this
          exact absurd ((met_iff c' ok).2 hks) hm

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
    worldFn p ev w (.env m) = .ok w' ↔ w' = { w with view := w.view.apply m } := by
  unfold worldFn
  simp [eq_comm]

theorem good_world_step (p : Params) (ev : Evidence) (w w' : World) (m : Move)
    (g : Good p w.board) (h : worldFn p ev w m = .ok w') : Good p w'.board := by
  cases m with
  | board a =>
    obtain ⟨b', hb, rfl⟩ := (worldFn_board_ok p ev w w' a).1 h
    exact good_step p ev w.view w.board b' a g hb
  | env m =>
    rw [(worldFn_env_ok p ev w w' m).1 h]
    exact g

theorem reach_good (p : Params) (w : World) (h : Reach p w) : Good p w.board := by
  induction h with
  | start v => exact ⟨by simp [Board.empty], by simp [Board.empty], by simp [Board.empty]⟩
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

end CardanoKeri.OobiBoard
