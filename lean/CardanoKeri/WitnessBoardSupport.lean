import CardanoKeri.WitnessBoard

/-! Lemmas about the board's lookups and steps, the invariant of reachable boards and the
constants of the witnesses that the statements of `CardanoKeri.WitnessBoardGoals` use. -/
namespace CardanoKeri.WitnessBoard

theorem get_cons (k k' : WitnessKey) (r : Record) (b : Board) :
    Board.get ((k, r) :: b) k' = if k = k' then some r else Board.get b k' := by
  unfold Board.get
  by_cases h : k = k' <;> simp [h]

theorem get_nil (k : WitnessKey) : Board.get [] k = none := by
  simp [Board.get]

theorem get_replace (b : Board) (k k' : WitnessKey) (r : Record) :
    Board.get (Board.replace b k r) k' =
      if k = k' then (if (Board.get b k).isSome then some r else none) else Board.get b k' := by
  induction b with
  | nil => simp [Board.replace, get_nil]
  | cons e t ih =>
    obtain ⟨ek, er⟩ := e
    unfold Board.replace at *
    simp only [List.map_cons, beq_iff_eq] at *
    by_cases h1 : ek = k
    · subst h1
      simp only [if_true]
      by_cases h2 : ek = k'
      · subst h2; simp [get_cons]
      · simp [get_cons, h2, ih]
    · simp only [h1, if_false]
      by_cases h2 : ek = k'
      · subst h2; simp [get_cons, Ne.symm h1]
      · by_cases h3 : k = k'
        · subst h3
          simp [get_cons, h1, ih]
        · simp [get_cons, h3, ih]

theorem get_isSome_iff_mem (b : Board) (k : WitnessKey) :
    (Board.get b k).isSome = true ↔ k ∈ b.map Prod.fst := by
  induction b with
  | nil => simp [get_nil]
  | cons e t ih =>
    obtain ⟨ek, er⟩ := e
    rw [get_cons]
    by_cases h : ek = k
    · simp [h]
    · simp [h, ih, Ne.symm h]

theorem keys_replace (b : Board) (k : WitnessKey) (r : Record) :
    (Board.replace b k r).map Prod.fst = b.map Prod.fst := by
  induction b with
  | nil => simp [Board.replace]
  | cons e t ih =>
    obtain ⟨ek, er⟩ := e
    unfold Board.replace at *
    simp only [List.map_cons, beq_iff_eq] at *
    by_cases h : ek = k
    · subst h; simp [ih]
    · simp [h, ih]

theorem recordRefusal_none_iff (ev : Evidence) (k : WitnessKey) (r : Record) :
    recordRefusal ev k r = none ↔
      ev.verifies k r = true ∧ witnessId k = some r.eid ∧ (parseDt r.dt).isSome = true := by
  cases hv : ev.verifies k r <;> by_cases he : witnessId k = some r.eid <;> cases hp : parseDt r.dt <;>
    simp [recordRefusal, hv, he, hp]

theorem enter_eq (ev : Evidence) (b : Board) (k : WitnessKey) (r : Record) :
    stepFn ev b (.enter k r) = (if (b.get k).isSome then .error .alreadyOnBoard
      else match recordRefusal ev k r with
        | some why => .error why
        | none => .ok ((k, r) :: b)) := rfl

theorem update_eq (ev : Evidence) (b : Board) (k : WitnessKey) (r : Record) :
    stepFn ev b (.update k r) = (match b.get k with
      | none => .error .notOnBoard
      | some cur =>
          match recordRefusal ev k r with
          | some why => .error why
          | none => if newerThan cur r then .ok (b.replace k r) else .error .notNewer) := rfl

theorem newerThan_iff (cur r : Record) :
    newerThan cur r = true ↔ ∃ c n, instantOf cur.dt = some c ∧ instantOf r.dt = some n ∧ c < n := by
  unfold newerThan
  cases hc : instantOf cur.dt <;> cases hn : instantOf r.dt <;> simp

theorem update_ok_iff (ev : Evidence) (b b' : Board) (k : WitnessKey) (r : Record) :
    stepFn ev b (.update k r) = .ok b' ↔
      ∃ cur, b.get k = some cur ∧ recordRefusal ev k r = none ∧ newerThan cur r = true ∧
        b' = b.replace k r := by
  unfold stepFn
  cases hg : Board.get b k with
  | none => simp [hg]
  | some cur =>
    cases hr : recordRefusal ev k r with
    | some why => simp [hg, hr]
    | none =>
      by_cases hn : newerThan cur r = true
      · simp [hg, hr, hn]
        exact eq_comm
      · simp [hg, hr, hn]

theorem enter_ok_iff (ev : Evidence) (b b' : Board) (k : WitnessKey) (r : Record) :
    stepFn ev b (.enter k r) = .ok b' ↔
      b.get k = none ∧ recordRefusal ev k r = none ∧ b' = (k, r) :: b := by
  unfold stepFn
  cases hg : Board.get b k with
  | some cur => simp [hg]
  | none =>
    cases hr : recordRefusal ev k r with
    | some why => simp [hg, hr]
    | none => simp [hg, hr, eq_comm]

def Good (ev : Evidence) (b : Board) : Prop :=
  (∀ k r, Board.get b k = some r →
    ev.verifies k r = true ∧ witnessId k = some r.eid ∧ (parseDt r.dt).isSome = true) ∧
  (b.map Prod.fst).Nodup

theorem good_step (ev : Evidence) (b b' : Board) (a : Action) (g : Good ev b)
    (h : stepFn ev b a = .ok b') : Good ev b' := by
  cases a with
  | enter k r =>
    obtain ⟨hg, hr, rfl⟩ := (enter_ok_iff ev b b' k r).1 h
    have hv := (recordRefusal_none_iff ev k r).1 hr
    refine ⟨fun k' r' hk => ?_, ?_⟩
    · rw [get_cons] at hk
      by_cases e : k = k'
      · subst e; simp at hk; subst hk; exact hv
      · simp [e] at hk; exact g.1 k' r' hk
    · have hn : k ∉ b.map Prod.fst := by
        intro hm
        have := (get_isSome_iff_mem b k).2 hm
        simp [hg] at this
      rw [List.map_cons, List.nodup_cons]
      exact ⟨hn, g.2⟩
  | update k r =>
    obtain ⟨cur, hg, hr, _, rfl⟩ := (update_ok_iff ev b b' k r).1 h
    have hv := (recordRefusal_none_iff ev k r).1 hr
    refine ⟨fun k' r' hk => ?_, ?_⟩
    · rw [get_replace] at hk
      by_cases e : k = k'
      · subst e; simp [hg] at hk; subst hk; exact hv
      · simp [e] at hk; exact g.1 k' r' hk
    · rw [keys_replace]; exact g.2

theorem reach_good (ev : Evidence) (b : Board) (h : Reach ev b) : Good ev b := by
  induction h with
  | empty => exact ⟨fun k r hk => by simp [get_nil] at hk, by simp⟩
  | step b b' a _ hs ih => exact good_step ev b b' a ih hs

def Climb (r r' : Record) : Prop :=
  r' = r ∨ ∃ c n, instantOf r.dt = some c ∧ instantOf r'.dt = some n ∧ c < n

theorem climb_trans {r r' r'' : Record} (h1 : Climb r r') (h2 : Climb r' r'') : Climb r r'' := by
  rcases h1 with rfl | ⟨c, n, hc, hn, hlt⟩
  · exact h2
  · rcases h2 with rfl | ⟨c2, n2, hc2, hn2, hlt2⟩
    · exact Or.inr ⟨c, n, hc, hn, hlt⟩
    · rw [hn] at hc2
      cases hc2
      exact Or.inr ⟨c, n2, hc, hn2, Int.lt_trans hlt hlt2⟩

theorem step_climb (ev : Evidence) (b b' : Board) (a : Action) (h : stepFn ev b a = .ok b')
    (k : WitnessKey) (r : Record) (hk : Board.get b k = some r) :
    ∃ r', Board.get b' k = some r' ∧ Climb r r' := by
  cases a with
  | enter k0 r0 =>
    obtain ⟨hg, _, rfl⟩ := (enter_ok_iff ev b b' k0 r0).1 h
    rw [get_cons]
    by_cases e : k0 = k
    · subst e; simp [hg] at hk
    · exact ⟨r, by simp [e, hk], Or.inl rfl⟩
  | update k0 r0 =>
    obtain ⟨cur, hg, _, hn, rfl⟩ := (update_ok_iff ev b b' k0 r0).1 h
    rw [get_replace]
    by_cases e : k0 = k
    · subst e
      rw [hg] at hk
      cases hk
      exact ⟨r0, by simp [hg], Or.inr ((newerThan_iff _ _).1 hn)⟩
    · exact ⟨r, by simp [e, hk], Or.inl rfl⟩

theorem run_climb (ev : Evidence) (b b' : Board) (as : List Action) (run : Run ev b as b')
    (g : Good ev b) (k : WitnessKey) (r : Record) (hk : Board.get b k = some r) :
    ∃ r', Board.get b' k = some r' ∧ Climb r r' := by
  induction run generalizing r with
  | nil => exact ⟨r, hk, Or.inl rfl⟩
  | cons b b' b'' a as hs _ ih =>
    obtain ⟨r1, h1, c1⟩ := step_climb ev b b' a hs k r hk
    obtain ⟨r2, h2, c2⟩ := ih (good_step ev b b' a g hs) r1 h1
    exact ⟨r2, h2, climb_trans c1 c2⟩

def exKey : WitnessKey := "18a5738f8bded1549df33fc09af84b83896a702ffd5985fdd24d37abe47f61da"
def exRecord : Record :=
  ⟨"BBilc4-L3tFUnfM_wJr4S4OJanAv_VmF_dJNN6vkf2Ha", "http", "http://witnesses:5642/", "2026-12-10T10:02:16.217071+00:00", "sig"⟩
def allSigned : Evidence := ⟨fun _ _ => true⟩
def noneSigned : Evidence := ⟨fun _ _ => false⟩

end CardanoKeri.WitnessBoard
