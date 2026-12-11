import CardanoKeri.WitnessBoard

/-! Facts about the date grammar and the calendar used by the board's guarantees:
the digits of a field order like the number they spell, and the instant is strictly
monotone in the calendar fields. Support for `CardanoKeri.WitnessBoardGoals`. -/
namespace CardanoKeri.WitnessBoard

theorem digit_spec {c : Char} {a : Nat} (h : digit c = some a) : c.toNat = 48 + a ∧ a < 10 := by
  unfold digit at h
  split at h
  · rename_i hc
    simp at h
    subst h
    have h1 : 48 ≤ c.toNat := hc.1
    have h2 : c.toNat ≤ 57 := hc.2
    omega
  · simp at h

theorem digit_lt_iff {c c' : Char} {a a' : Nat} (h : digit c = some a) (h' : digit c' = some a') :
    c < c' ↔ a < a' := by
  have := digit_spec h
  have := digit_spec h'
  rw [Char.lt_def, UInt32.lt_iff_toNat_lt]
  show c.toNat < c'.toNat ↔ _
  omega

theorem digit_inj {c c' : Char} {a : Nat} (h : digit c = some a) (h' : digit c' = some a) : c = c' := by
  have h1 := (digit_spec h).1
  have h2 := (digit_spec h').1
  apply Char.ext
  apply UInt32.toNat_inj.mp
  show c.toNat = c'.toNat
  omega

theorem radix_lt (a a' r r' p : Nat) (hr : r < p) (hr' : r' < p) :
    a * p + r < a' * p + r' ↔ a < a' ∨ (a = a' ∧ r < r') := by
  rcases Nat.lt_trichotomy a a' with h | h | h
  · have := Nat.mul_le_mul_right p (show a + 1 ≤ a' from h)
    rw [Nat.add_mul, Nat.one_mul] at this
    constructor
    · intro _; exact Or.inl h
    · intro _; omega
  · subst h
    constructor
    · intro h1; exact Or.inr ⟨rfl, by omega⟩
    · intro h1
      rcases h1 with h1 | ⟨_, h1⟩
      · exact absurd h1 (Nat.lt_irrefl _)
      · omega
  · have := Nat.mul_le_mul_right p (show a' + 1 ≤ a from h)
    rw [Nat.add_mul, Nat.one_mul] at this
    constructor
    · intro h1; omega
    · intro h1
      rcases h1 with h1 | ⟨h1, _⟩
      · omega
      · omega

theorem digitsVal_cons {c : Char} {cs : List Char} {v : Nat} (h : digitsVal (c :: cs) = some v) :
    ∃ a r, digit c = some a ∧ digitsVal cs = some r ∧ v = a * 10 ^ cs.length + r := by
  simp only [digitsVal, Option.bind_eq_bind, Option.bind_eq_some_iff] at h
  obtain ⟨a, ha, r, hr, h⟩ := h
  exact ⟨a, r, ha, hr, by simpa using h.symm⟩

theorem digitsVal_lt' : ∀ (l : List Char) (v : Nat), digitsVal l = some v → v < 10 ^ l.length
  | [], v, h => by simp [digitsVal] at h; subst h; simp
  | c :: cs, v, h => by
    obtain ⟨a, r, ha, hr, rfl⟩ := digitsVal_cons h
    have := digitsVal_lt' cs r hr
    have hd : a < 10 := (digit_spec ha).2
    simp only [List.length_cons, Nat.pow_succ]
    have : a * 10 ^ cs.length ≤ 9 * 10 ^ cs.length := Nat.mul_le_mul_right _ (by omega)
    omega

theorem digits_lt_iff : ∀ (xs ys : List Char) (u v : Nat), digitsVal xs = some u →
    digitsVal ys = some v → xs.length = ys.length → (xs < ys ↔ u < v)
  | [], [], u, v, hu, hv, _ => by
    simp [digitsVal] at hu hv
    subst hu; subst hv
    simp [List.not_lt_nil]
  | [], _ :: _, _, _, _, _, hl => by simp at hl
  | _ :: _, [], _, _, _, _, hl => by simp at hl
  | c :: cs, c' :: cs', u, v, hu, hv, hl => by
    obtain ⟨a, r, ha, hr, rfl⟩ := digitsVal_cons hu
    obtain ⟨a', r', ha', hr', rfl⟩ := digitsVal_cons hv
    have hl' : cs.length = cs'.length := by simpa using hl
    rw [List.cons_lt_cons_iff, digit_lt_iff ha ha', digits_lt_iff cs cs' r r' hr hr' hl', ← hl',
      radix_lt a a' r r' _ (digitsVal_lt' cs r hr) (hl' ▸ digitsVal_lt' cs' r' hr')]
    constructor
    · rintro (h | ⟨h, h2⟩)
      · exact Or.inl h
      · subst h
        rw [ha] at ha'
        exact Or.inr ⟨Option.some.inj ha', h2⟩
    · rintro (h | ⟨h, h2⟩)
      · exact Or.inl h
      · exact Or.inr ⟨by subst h; exact digit_inj ha ha', h2⟩

theorem yearLength_eq (y : Nat) :
    yearLength y = if y % 4 = 0 ∧ (y % 100 ≠ 0 ∨ y % 400 = 0) then 366 else 365 := by
  unfold yearLength isLeap
  by_cases h4 : y % 4 = 0 <;> by_cases h100 : y % 100 = 0 <;> by_cases h400 : y % 400 = 0 <;>
    simp [h4, h100, h400]

theorem daysBeforeYear_succ (y : Nat) : daysBeforeYear (y + 1) = daysBeforeYear y + yearLength y := by
  rw [yearLength_eq]
  have a4 : (y + 1 + 3) / 4 = (y + 3) / 4 + (if y % 4 = 0 then 1 else 0) := by split <;> omega
  have a100 : (y + 1 + 99) / 100 = (y + 99) / 100 + (if y % 100 = 0 then 1 else 0) := by split <;> omega
  have a400 : (y + 1 + 399) / 400 = (y + 399) / 400 + (if y % 400 = 0 then 1 else 0) := by split <;> omega
  unfold daysBeforeYear
  rw [a4, a100, a400]
  have b1 : y % 100 = 0 → y % 4 = 0 := by omega
  have b2 : y % 400 = 0 → y % 100 = 0 := by omega
  have b3 : (y + 99) / 100 ≤ (y + 3) / 4 := by omega
  by_cases h4 : y % 4 = 0 <;> by_cases h100 : y % 100 = 0 <;> by_cases h400 : y % 400 = 0 <;>
    simp [h4, h100, h400] <;> omega

theorem daysBeforeYear_mono {y y' : Nat} (h : y ≤ y') : daysBeforeYear y ≤ daysBeforeYear y' := by
  induction h with
  | refl => exact Nat.le_refl _
  | step _ ih => rw [daysBeforeYear_succ]; omega

theorem year_gap {y y' : Nat} (h : y < y') :
    daysBeforeYear y + yearLength y ≤ daysBeforeYear y' := by
  rw [← daysBeforeYear_succ]
  exact daysBeforeYear_mono h

theorem month_fits : ∀ leap : Bool, ∀ m, m < 13 → 1 ≤ m →
    monthStartIn leap m + daysInMonthIn leap m ≤ (if leap then 366 else 365) := by decide

theorem month_gap : ∀ leap : Bool, ∀ m, m < 13 → ∀ m', m' < 13 → 1 ≤ m → m < m' →
    monthStartIn leap m + daysInMonthIn leap m ≤ monthStartIn leap m' := by decide

theorem days_fit (y m d : Nat) (hm : 1 ≤ m ∧ m ≤ 12) (hd : 1 ≤ d ∧ d ≤ daysInMonth y m) :
    monthStartIn (isLeap y) m + (d - 1) < yearLength y := by
  have := month_fits (isLeap y) m (by omega) hm.1
  unfold daysInMonth at hd
  unfold yearLength
  omega

theorem days_lt_iff (y m d y' m' d' : Nat) (hm : 1 ≤ m ∧ m ≤ 12) (hd : 1 ≤ d ∧ d ≤ daysInMonth y m)
    (hm' : 1 ≤ m' ∧ m' ≤ 12) (hd' : 1 ≤ d' ∧ d' ≤ daysInMonth y' m') :
    daysFromEpoch y m d < daysFromEpoch y' m' d' ↔
      y < y' ∨ (y = y' ∧ (m < m' ∨ (m = m' ∧ d < d'))) := by
  unfold daysFromEpoch
  have f1 := days_fit y m d hm hd
  have f2 := days_fit y' m' d' hm' hd'
  rcases Nat.lt_trichotomy y y' with h | h | h
  · have := year_gap h
    constructor
    · intro _; exact Or.inl h
    · intro _; omega
  · subst h
    rcases Nat.lt_trichotomy m m' with hh | hh | hh
    · have := month_gap (isLeap y) m (by omega) m' (by omega) hm.1 hh
      unfold daysInMonth at hd
      constructor
      · intro _; exact Or.inr ⟨rfl, Or.inl hh⟩
      · intro _; omega
    · subst hh
      constructor
      · intro h1; exact Or.inr ⟨rfl, Or.inr ⟨rfl, by omega⟩⟩
      · intro h1
        rcases h1 with h1 | ⟨_, h1 | ⟨_, h1⟩⟩
        · exact absurd h1 (Nat.lt_irrefl _)
        · exact absurd h1 (Nat.lt_irrefl _)
        · omega
    · have := month_gap (isLeap y) m' (by omega) m (by omega) hm'.1 hh
      unfold daysInMonth at hd'
      constructor
      · intro h1; omega
      · intro h1
        rcases h1 with h1 | ⟨_, h1 | ⟨h1, _⟩⟩
        · exact absurd h1 (Nat.lt_irrefl _)
        · omega
        · omega
  · have := year_gap h
    constructor
    · intro h1; omega
    · intro h1
      rcases h1 with h1 | ⟨h1, _⟩
      · omega
      · omega

theorem time_of_day_lt_iff (h mi s f h' mi' s' f' : Nat)
    (b : h ≤ 23 ∧ mi ≤ 59 ∧ s ≤ 59 ∧ f < 1000000) (b' : h' ≤ 23 ∧ mi' ≤ 59 ∧ s' ≤ 59 ∧ f' < 1000000) :
    ((h * 60 + mi) * 60 + s) * 1000000 + f < ((h' * 60 + mi') * 60 + s') * 1000000 + f' ↔
      h < h' ∨ (h = h' ∧ (mi < mi' ∨ (mi = mi' ∧ (s < s' ∨ (s = s' ∧ f < f'))))) := by
  omega

theorem time_of_day_lt (h mi s f : Nat) (b : h ≤ 23 ∧ mi ≤ 59 ∧ s ≤ 59 ∧ f < 1000000) :
    ((h * 60 + mi) * 60 + s) * 1000000 + f < 86400000000 := by
  omega

theorem append_lt_iff (A A' R R' : List Char) (hl : A.length = A'.length) :
    A ++ R < A' ++ R' ↔ A < A' ∨ (A = A' ∧ R < R') := by
  induction A generalizing A' with
  | nil =>
    cases A' with
    | nil => simp [List.not_lt_nil]
    | cons _ _ => simp at hl
  | cons c cs ih =>
    cases A' with
    | nil => simp at hl
    | cons c' cs' =>
      have hl' : cs.length = cs'.length := by simpa using hl
      simp only [List.cons_append, List.cons_lt_cons_iff, ih cs' hl', List.cons.injEq]
      constructor
      · rintro (h | ⟨h, h2 | ⟨h2, h3⟩⟩)
        · exact Or.inl (Or.inl h)
        · exact Or.inl (Or.inr ⟨h, h2⟩)
        · exact Or.inr ⟨⟨h, h2⟩, h3⟩
      · rintro ((h | ⟨h, h2⟩) | ⟨⟨h, h2⟩, h3⟩)
        · exact Or.inl h
        · exact Or.inr ⟨h, Or.inl h2⟩
        · exact Or.inr ⟨h, Or.inr ⟨h2, h3⟩⟩

theorem field_lt (A A' R R' : List Char) (c : Char) (hl : A.length = A'.length) :
    A ++ c :: R < A' ++ c :: R' ↔ A < A' ∨ (A = A' ∧ R < R') := by
  rw [append_lt_iff A A' _ _ hl, List.cons_lt_cons_iff]
  simp

theorem digitsVal_inj : ∀ (xs ys : List Char) (v : Nat), digitsVal xs = some v →
    digitsVal ys = some v → xs.length = ys.length → xs = ys
  | [], [], _, _, _, _ => rfl
  | [], _ :: _, _, _, _, hl => by simp at hl
  | _ :: _, [], _, _, _, hl => by simp at hl
  | c :: cs, c' :: cs', v, hx, hy, hl => by
    obtain ⟨a, r, ha, hr, rfl⟩ := digitsVal_cons hx
    obtain ⟨a', r', ha', hr', h⟩ := digitsVal_cons hy
    have hl' : cs.length = cs'.length := by simpa using hl
    have p1 := digitsVal_lt' cs r hr
    have p2 := digitsVal_lt' cs' r' hr'
    rw [← hl'] at h p2
    have := (radix_lt a a' r r' _ p1 p2)
    have e1 : ¬ a * 10 ^ cs.length + r < a' * 10 ^ cs.length + r' := by omega
    have e2 : ¬ a' * 10 ^ cs.length + r' < a * 10 ^ cs.length + r := by omega
    have := (radix_lt a' a r' r _ p2 p1)
    have haa : a = a' := by
      rw [radix_lt a a' r r' _ p1 p2] at e1
      rw [radix_lt a' a r' r _ p2 p1] at e2
      omega
    subst haa
    have hrr : r = r' := by
      rw [radix_lt] at e1 e2 <;> first | omega | assumption
    subst hrr
    rw [digit_inj ha ha', digitsVal_inj cs cs' r hr hr' hl']

structure Shape (l : List Char) (d : Dt) : Prop where
  fields : ∃ Y M D H I S F O P : List Char, ∃ sg : Char,
    l = Y ++ '-' :: (M ++ '-' :: (D ++ 'T' :: (H ++ ':' :: (I ++ ':' :: (S ++ '.' :: (F ++ sg :: (O ++ ':' :: P))))))) ∧
    Y.length = 4 ∧ M.length = 2 ∧ D.length = 2 ∧ H.length = 2 ∧ I.length = 2 ∧ S.length = 2 ∧
    F.length = 6 ∧ O.length = 2 ∧ P.length = 2 ∧
    digitsVal Y = some d.year ∧ digitsVal M = some d.month ∧ digitsVal D = some d.day ∧
    digitsVal H = some d.hour ∧ digitsVal I = some d.minute ∧ digitsVal S = some d.second ∧
    digitsVal F = some d.micro ∧ digitsVal O = some d.offsetHour ∧ digitsVal P = some d.offsetMinute ∧
    (sg = '+' ∧ d.negative = false ∨ sg = '-' ∧ d.negative = true)

theorem parse_shape (l : List Char) (d : Dt) (h : parseChars l = some d) : Shape l d := by
  unfold parseChars at h
  split at h
  · rename_i y1 y2 y3 y4 m1 m2 d1 d2 h1 h2 i1 i2 s1 s2 f1 f2 f3 f4 f5 f6 sg o1 o2 p1 p2
    simp only [Option.bind_eq_bind, Option.bind_eq_some_iff] at h
    obtain ⟨y, hy, mo, hmo, dd, hd, hh, hhh, mi, hmi, s, hs, f, hf, oh, hoh, om, hom, neg, hneg, h⟩ := h
    split at h
    · simp at h
      subst h
      refine ⟨⟨[y1, y2, y3, y4], [m1, m2], [d1, d2], [h1, h2], [i1, i2], [s1, s2], [f1, f2, f3, f4, f5, f6],
        [o1, o2], [p1, p2], sg, rfl, rfl, rfl, rfl, rfl, rfl, rfl, rfl, rfl, rfl, hy, hmo, hd, hhh, hmi, hs, hf, hoh, hom, ?_⟩⟩
      split at hneg
      · rename_i hs; simp at hneg; subst hneg; exact Or.inl ⟨hs, rfl⟩
      · split at hneg
        · rename_i hs; simp at hneg; subst hneg; exact Or.inr ⟨hs, rfl⟩
        · simp at hneg
    · simp at h
  · simp at h

def Lex7 (a b : Dt) : Prop :=
  a.year < b.year ∨ a.year = b.year ∧
  (a.month < b.month ∨ a.month = b.month ∧
  (a.day < b.day ∨ a.day = b.day ∧
  (a.hour < b.hour ∨ a.hour = b.hour ∧
  (a.minute < b.minute ∨ a.minute = b.minute ∧
  (a.second < b.second ∨ a.second = b.second ∧ a.micro < b.micro)))))

structure InRange (d : Dt) : Prop where
  month : 1 ≤ d.month ∧ d.month ≤ 12
  day : 1 ≤ d.day ∧ d.day ≤ daysInMonth d.year d.month
  time : d.hour ≤ 23 ∧ d.minute ≤ 59 ∧ d.second ≤ 59 ∧ d.micro < 1000000

def Dt.utc (d : Dt) : Prop := d.negative = false ∧ d.offsetHour = 0 ∧ d.offsetMinute = 0

theorem instant_lt_iff_lex (a b : Dt) (ra : InRange a) (rb : InRange b) (ua : a.utc) (ub : b.utc) :
    a.instant < b.instant ↔ Lex7 a b := by
  have ha : a.offsetMicros = 0 := by simp [Dt.offsetMicros, ua.1, ua.2.1, ua.2.2]
  have hb : b.offsetMicros = 0 := by simp [Dt.offsetMicros, ub.1, ub.2.1, ub.2.2]
  unfold Dt.instant
  rw [ha, hb]
  simp only [Int.sub_zero, Int.ofNat_lt]
  have d1 := days_lt_iff a.year a.month a.day b.year b.month b.day ra.month ra.day rb.month rb.day
  have d2 := days_lt_iff b.year b.month b.day a.year a.month a.day rb.month rb.day ra.month ra.day
  have t1 := time_of_day_lt_iff a.hour a.minute a.second a.micro b.hour b.minute b.second b.micro
    ⟨ra.time.1, ra.time.2.1, ra.time.2.2.1, ra.time.2.2.2⟩ ⟨rb.time.1, rb.time.2.1, rb.time.2.2.1, rb.time.2.2.2⟩
  have t2 := time_of_day_lt a.hour a.minute a.second a.micro ⟨ra.time.1, ra.time.2.1, ra.time.2.2.1, ra.time.2.2.2⟩
  have t3 := time_of_day_lt b.hour b.minute b.second b.micro ⟨rb.time.1, rb.time.2.1, rb.time.2.2.1, rb.time.2.2.2⟩
  unfold Lex7
  omega

theorem text_lt_iff_lex (a b : String) (da db : Dt) (ha : parseDt a = some da) (hb : parseDt b = some db)
    (ua : da.utc) (ub : db.utc) : a < b ↔ Lex7 da db := by
  obtain ⟨Y, M, D, H, I, S, F, O, P, sg, hl, lY, lM, lD, lH, lI, lS, lF, lO, lP, vY, vM, vD, vH, vI, vS, vF, vO, vP, hs⟩ :=
    (parse_shape _ _ ha).fields
  obtain ⟨Y', M', D', H', I', S', F', O', P', sg', hl', lY', lM', lD', lH', lI', lS', lF', lO', lP', vY', vM', vD', vH', vI', vS', vF', vO', vP', hs'⟩ :=
    (parse_shape _ _ hb).fields
  have e1 : sg = '+' := by
    rcases hs with ⟨h, _⟩ | ⟨_, h⟩
    · exact h
    · rw [ua.1] at h; exact absurd h (by decide)
  have e2 : sg' = '+' := by
    rcases hs' with ⟨h, _⟩ | ⟨_, h⟩
    · exact h
    · rw [ub.1] at h; exact absurd h (by decide)
  have eO : O = O' := digitsVal_inj O O' 0 (ua.2.1 ▸ vO) (ub.2.1 ▸ vO') (by omega)
  have eP : P = P' := digitsVal_inj P P' 0 (ua.2.2 ▸ vP) (ub.2.2 ▸ vP') (by omega)
  have lt : ∀ (A A' : List Char) (u v : Nat), A.length = A'.length → digitsVal A = some u →
      digitsVal A' = some v → (A < A' ↔ u < v) := fun A A' u v h1 h2 h3 => digits_lt_iff A A' u v h2 h3 h1
  have eq : ∀ (A A' : List Char) (u v : Nat), A.length = A'.length → digitsVal A = some u →
      digitsVal A' = some v → (A = A' ↔ u = v) := by
    intro A A' u v h1 h2 h3
    constructor
    · intro h; subst h; rw [h2] at h3; exact Option.some.inj h3
    · intro h; subst h; exact digitsVal_inj A A' u h2 h3 h1
  rw [String.lt_iff]
  have hl2 : a.toList = _ := hl
  have hl3 : b.toList = _ := hl'
  rw [hl2, hl3, field_lt _ _ _ _ _ (by omega)]
  subst e1 e2 eO eP
  rw [field_lt _ _ _ _ _ (by omega), field_lt _ _ _ _ _ (by omega), field_lt _ _ _ _ _ (by omega),
    field_lt _ _ _ _ _ (by omega), field_lt _ _ _ _ _ (by omega), field_lt _ _ _ _ _ (by omega),
    field_lt _ _ _ _ _ (by omega)]
  have o1 : ¬ O < O := fun h => absurd h (List.lt_irrefl _)
  have p1 : ¬ P < P := fun h => absurd h (List.lt_irrefl _)
  simp only [o1, p1, and_false, or_false]
  simp only [lt Y Y' _ _ (by omega) vY vY', eq Y Y' _ _ (by omega) vY vY',
    lt M M' _ _ (by omega) vM vM', eq M M' _ _ (by omega) vM vM',
    lt D D' _ _ (by omega) vD vD', eq D D' _ _ (by omega) vD vD',
    lt H H' _ _ (by omega) vH vH', eq H H' _ _ (by omega) vH vH',
    lt I I' _ _ (by omega) vI vI', eq I I' _ _ (by omega) vI vI',
    lt S S' _ _ (by omega) vS vS', eq S S' _ _ (by omega) vS vS',
    lt F F' _ _ (by omega) vF vF']
  unfold Lex7
  exact Iff.rfl

theorem parse_in_range (text : String) (d : Dt) (h : parseDt text = some d) :
    InRange d ∧ d.offsetHour ≤ 23 ∧ d.offsetMinute ≤ 59 := by
  obtain ⟨Y, M, D, H, I, S, F, O, P, sg, _, lY, lM, lD, lH, lI, lS, lF, lO, lP, vY, vM, vD, vH, vI, vS, vF, vO, vP, _⟩ :=
    (parse_shape _ _ h).fields
  unfold parseDt at h
  unfold parseChars at h
  split at h
  · simp only [Option.bind_eq_bind, Option.bind_eq_some_iff] at h
    obtain ⟨y, hy, mo, hmo, dd, hd, hh, hhh, mi, hmi, s, hs, f, hf, oh, hoh, om, hom, neg, hneg, h⟩ := h
    split at h
    · rename_i hc
      simp at h
      subst h
      have := digitsVal_lt' _ _ hf
      simp at this
      exact ⟨⟨⟨hc.1, hc.2.1⟩, ⟨hc.2.2.1, hc.2.2.2.1⟩, ⟨hc.2.2.2.2.1, hc.2.2.2.2.2.1, hc.2.2.2.2.2.2.1, this⟩⟩,
        hc.2.2.2.2.2.2.2.1, hc.2.2.2.2.2.2.2.2⟩
    · simp at h
  · simp at h

end CardanoKeri.WitnessBoard
