import CardanoKeri.Freshness.Machine
import CardanoKeri.Freshness.Scenarios

/-!
# Proof-side lemmas for the freshness theorems

Facts about the machine's helpers used by the proofs in `Goals.lean`. They state
no guarantee of their own. Most say that a helper does not read the clock, so a
guard evaluated on `s.next` (the observation's own instant) is the same guard
on `s`.
-/

namespace CardanoKeri.Freshness

@[simp] theorem State.next_now (s : State) : s.next.now = s.now + 1 := rfl
@[simp] theorem State.next_kel (s : State) : s.next.kel = s.kel := rfl
@[simp] theorem State.next_checkpoint (s : State) : s.next.checkpoint = s.checkpoint := rfl
@[simp] theorem State.next_faultBound (s : State) : s.next.faultBound = s.faultBound := rfl
@[simp] theorem State.next_window (s : State) : s.next.window = s.window := rfl
@[simp] theorem State.next_bond (s : State) : s.next.bond = s.bond := rfl
@[simp] theorem State.next_claim (s : State) : s.next.claim = s.claim := rfl
@[simp] theorem State.next_stakeHeld (s : State) : s.next.stakeHeld = s.stakeHeld := rfl
@[simp] theorem State.next_freezeBond (s : State) : s.next.freezeBond = s.freezeBond := rfl
@[simp] theorem State.next_bondHeld (s : State) : s.next.bondHeld = s.bondHeld := rfl
@[simp] theorem State.next_payouts (s : State) : s.next.payouts = s.payouts := rfl
@[simp] theorem State.next_suspended (s : State) : s.next.suspended = s.suspended := rfl
@[simp] theorem State.next_settled (s : State) : s.next.settled = s.settled := rfl
@[simp] theorem State.next_reposts (s : State) : s.next.reposts = s.reposts := rfl
@[simp] theorem State.next_slashed (s : State) : s.next.slashed = s.slashed := rfl
@[simp] theorem State.next_willing (s : State) : s.next.willing = s.willing := rfl
@[simp] theorem State.next_witnessesPublic (s : State) : s.next.witnessesPublic = s.witnessesPublic := rfl
@[simp] theorem State.next_publicity (s : State) : s.next.publicity = s.publicity := rfl
@[simp] theorem State.next_served (s : State) : s.next.served = s.served := rfl
@[simp] theorem State.next_seen (s : State) : s.next.seen = s.seen := rfl
@[simp] theorem State.next_leaked (s : State) : s.next.leaked = s.leaked := rfl
@[simp] theorem State.next_compromised (s : State) : s.next.compromised = s.compromised := rfl
@[simp] theorem State.next_replies (s : State) : s.next.replies = s.replies := rfl
@[simp] theorem State.next_tokens (s : State) : s.next.tokens = s.tokens := rfl
@[simp] theorem State.next_accepted (s : State) : s.next.accepted = s.accepted := rfl

@[simp] theorem obtains_next (s : State) (p : Party) (n : Nat) : obtains s.next p n = obtains s p n := rfl
@[simp] theorem canSign_next (s : State) (p : Party) (k : Key) : canSign s.next p k = canSign s p k := rfl
@[simp] theorem acts_next (s : State) (p : Party) : acts s.next p = acts s p := rfl
@[simp] theorem checkpointState_next (s : State) : s.next.checkpointState = s.checkpointState := rfl
@[simp] theorem fresh_next (s : State) (c : Consumer) (u : Time) (a : Option Attestation)
    (l : Attestation → Bool) : fresh s.next c u a l = fresh s c u a l := rfl

theorem acts_ok {s : State} {p : Party} (h : p = .controller → s.willing = true) :
    acts s p = .ok () := by
  cases p <;> simp_all [acts, pure, Except.pure]

theorem acts_refused {s : State} {p : Party} (h : ¬ (p = .controller → s.willing = true)) :
    acts s p = .error .unwillingController := by
  cases p <;> simp_all [acts]; rfl

theorem Except.error_of_not_ok {ε α : Type} {x : Except ε α} (h : ∀ v, x ≠ .ok v) :
    ∃ e, x = .error e := by
  cases x with
  | error e => exact ⟨e, rfl⟩
  | ok v => exact absurd rfl (h v)

theorem foldl_min_le_init (l : List Reply) (m : Time) :
    l.foldl (fun m x => min m x.dt) m ≤ m := by
  induction l generalizing m with
  | nil => exact Nat.le_refl _
  | cons x xs ih => exact Nat.le_trans (ih _) (Nat.min_le_left _ _)

theorem foldl_min_le_mem (l : List Reply) (m : Time) : ∀ x ∈ l, l.foldl (fun m x => min m x.dt) m ≤ x.dt := by
  induction l generalizing m with
  | nil => intro x hx; cases hx
  | cons y ys ih =>
    intro x hx
    rcases List.mem_cons.mp hx with rfl | hx
    · exact Nat.le_trans (foldl_min_le_init ys _) (Nat.min_le_right _ _)
    · exact ih _ x hx

theorem foldl_min_attained (l : List Reply) (m : Time) :
    l.foldl (fun m x => min m x.dt) m = m ∨ ∃ x ∈ l, l.foldl (fun m x => min m x.dt) m = x.dt := by
  induction l generalizing m with
  | nil => exact Or.inl rfl
  | cons y ys ih =>
    rcases ih (min m y.dt) with h | ⟨x, hx, h⟩
    · simp only [List.foldl_cons, h]
      rcases Nat.le_total m y.dt with hle | hle
      · exact Or.inl (Nat.min_eq_left hle)
      · exact Or.inr ⟨y, List.mem_cons_self .., Nat.min_eq_right hle⟩
    · exact Or.inr ⟨x, List.mem_cons_of_mem _ hx, h⟩

theorem oldest_le (r : Reply) (rest : List Reply) : ∀ x ∈ r :: rest, oldest r rest ≤ x.dt := by
  intro x hx
  rcases List.mem_cons.mp hx with rfl | hx
  · exact foldl_min_le_init _ _
  · exact foldl_min_le_mem _ _ x hx

theorem oldest_mem (r : Reply) (rest : List Reply) : ∃ x ∈ r :: rest, x.dt = oldest r rest := by
  rcases foldl_min_attained rest r.dt with h | ⟨x, hx, h⟩
  · exact ⟨r, List.mem_cons_self .., h.symm⟩
  · exact ⟨x, List.mem_cons_of_mem _ hx, h.symm⟩


/-! The inversions of `Goals.lean` section 6, proved here so the guarantees, stated
earlier in that file, can use them. Each one in `Goals.lean` is closed by its copy. -/
namespace Inv

def Acts (s : State) (p : Party) : Prop := p = .controller → s.willing = true

theorem fresh_ok_iff {s : State} {c : Consumer} {u : Time} {a : Option Attestation}
    {latest : Attestation → Bool} :
    fresh s c u a latest = .ok () ↔
      c.requirement = none ∨
      ∃ r att ks, c.requirement = some r ∧ a = some att ∧
        (∃ t ∈ s.tokens, t.attestation = att) ∧ s.checkpointState = some ks ∧
        att.namesState s.checkpoint ks = true ∧ latest att = true ∧
        r.minCount ≤ att.count ∧ u ≤ att.attestedAt + r.maxAge := by
  unfold fresh
  cases hr : c.requirement with
  | none => simp [pure, Except.pure]
  | some r =>
    cases a with
    | none => simp [bind, Except.bind]
    | some att =>
      simp only [bind, Except.bind, pure, Except.pure]
      repeat' split
      all_goals simp_all [List.any_eq_true]
      all_goals first
        | omega
        | (exact absurd ‹_ ≤ _› (Nat.not_le.mpr ‹_ < _›))
        | (intro h; first | (obtain ⟨t, ht, he⟩ := h; simp_all) | simp_all)
        | (constructor <;> intro h <;> simp_all)

theorem fresh_refusals {s : State} {c : Consumer} {u : Time} {latest : Attestation → Bool}
    {r : Requirement} (requires : c.requirement = some r) :
    fresh s c u none latest = .error .noAttestation ∧
    (∀ att, (∀ t ∈ s.tokens, t.attestation ≠ att) →
      fresh s c u (some att) latest = .error .notMinted) ∧
    (∀ att, (∃ t ∈ s.tokens, t.attestation = att) → s.checkpointState = none →
      fresh s c u (some att) latest = .error .notCheckpointState) ∧
    (∀ att ks, (∃ t ∈ s.tokens, t.attestation = att) → s.checkpointState = some ks →
      att.namesState s.checkpoint ks = false →
      fresh s c u (some att) latest = .error .notCheckpointState) ∧
    (∀ att ks, (∃ t ∈ s.tokens, t.attestation = att) → s.checkpointState = some ks →
      att.namesState s.checkpoint ks = true → latest att = false →
      fresh s c u (some att) latest = .error .notLatestEvent) ∧
    (∀ att ks, (∃ t ∈ s.tokens, t.attestation = att) → s.checkpointState = some ks →
      att.namesState s.checkpoint ks = true → latest att = true → att.count < r.minCount →
      fresh s c u (some att) latest = .error .tooFewWitnesses) ∧
    (∀ att ks, (∃ t ∈ s.tokens, t.attestation = att) → s.checkpointState = some ks →
      att.namesState s.checkpoint ks = true → latest att = true → r.minCount ≤ att.count →
      att.attestedAt + r.maxAge < u →
      fresh s c u (some att) latest = .error .tooOld) := by
  unfold fresh
  simp only [requires, bind, Except.bind, pure, Except.pure]
  refine ⟨?_, fun att h => ?_, fun att h hk => ?_, fun att ks h hk h2 => ?_,
    fun att ks h hk h2 h3 => ?_, fun att ks h hk h2 h3 h4 => ?_, fun att ks h hk h2 h3 h4 h5 => ?_⟩
  all_goals (repeat' split) <;> (try simp_all [List.any_eq_true])
  all_goals first
    | rfl
    | exact rfl
    | (simp only [throw, throwThe, MonadExceptOf.throw]; rfl)
    | omega
    | (exact absurd ‹_ ≤ _› (Nat.not_le.mpr ‹_ < _›))
    | (obtain ⟨t, ht, he⟩ := h; simp_all)
    | (exfalso; obtain ⟨t, ht, he⟩ := ‹∃ t, t ∈ s.tokens ∧ t.attestation = _›; exact h t ht he)
    | skip

theorem acceptedBy_ok_iff {ks : KeyState} {rs : List Witness} :
    acceptedBy ks rs = .ok () ↔
      (∀ w ∈ rs, w ∈ ks.witnesses) ∧ rs.Nodup ∧ ks.threshold ≤ rs.length := by
  unfold acceptedBy
  simp only [bind, Except.bind, pure, Except.pure]
  repeat' split
  all_goals simp_all [List.all_eq_true]
  all_goals (intro hall; rename_i hex; obtain ⟨w, hw, hn⟩ := hex; exact absurd (hall w hw) (by simp_all))

theorem acceptedBy_refusals {ks : KeyState} {rs : List Witness} :
    ((∃ w ∈ rs, w ∉ ks.witnesses) → acceptedBy ks rs = .error .unlistedReceipt) ∧
    ((∀ w ∈ rs, w ∈ ks.witnesses) → ¬ rs.Nodup → acceptedBy ks rs = .error .duplicateReceipt) ∧
    ((∀ w ∈ rs, w ∈ ks.witnesses) → rs.Nodup → rs.length < ks.threshold →
      acceptedBy ks rs = .error .underReceipted) := by
  unfold acceptedBy
  refine ⟨fun h => ?_, fun h1 h2 => ?_, fun h1 h2 h3 => ?_⟩ <;> simp only [bind, Except.bind, pure, Except.pure]
  all_goals (repeat' split) <;> simp_all [List.all_eq_true] <;> first | rfl | (exact absurd ‹_ ≤ _› (Nat.not_le.mpr ‹_ < _›)) | (exfalso; obtain ⟨w, hw, hn⟩ := h; exact hn (by simp_all))

theorem rotationAcceptedBy_ok_iff {prev new : KeyState} {rs : List Witness} :
    rotationAcceptedBy prev new rs = .ok () ↔
      (∀ w ∈ rs, w ∈ prev.witnesses ∨ w ∈ new.witnesses) ∧ rs.Nodup ∧
      new.threshold ≤ (rs.filter new.witnesses.contains).length := by
  unfold rotationAcceptedBy
  simp only [bind, Except.bind, pure, Except.pure]
  repeat' split
  all_goals simp_all [List.all_eq_true]
  all_goals (intro hall; rename_i hex; obtain ⟨w, hw, hn⟩ := hex; exact absurd (hall w hw) (by simp_all))

theorem rotationAcceptedBy_refusals {prev new : KeyState} {rs : List Witness} :
    ((∃ w ∈ rs, w ∉ prev.witnesses ∧ w ∉ new.witnesses) →
      rotationAcceptedBy prev new rs = .error .unlistedReceipt) ∧
    ((∀ w ∈ rs, w ∈ prev.witnesses ∨ w ∈ new.witnesses) → ¬ rs.Nodup →
      rotationAcceptedBy prev new rs = .error .duplicateReceipt) ∧
    ((∀ w ∈ rs, w ∈ prev.witnesses ∨ w ∈ new.witnesses) → rs.Nodup →
      (rs.filter new.witnesses.contains).length < new.threshold →
      rotationAcceptedBy prev new rs = .error .underReceipted) := by
  unfold rotationAcceptedBy
  refine ⟨fun h => ?_, fun h1 h2 => ?_, fun h1 h2 h3 => ?_⟩ <;> simp only [bind, Except.bind, pure, Except.pure]
  all_goals (repeat' split) <;> simp_all [List.all_eq_true] <;> first | rfl | (exact absurd ‹_ ≤ _› (Nat.not_le.mpr ‹_ < _›)) | (exfalso; obtain ⟨w, hw, hn1, hn2⟩ := h; have := ‹∀ x, x ∈ rs → _› w hw; simp_all)

theorem tick_ok_iff {s s' : State} {d : Time} :
    step s (.tick d) = .ok s' ↔ s' = { s with now := s.now + d } := by
  simp [step, pure, Except.pure, eq_comm]

theorem tick_never_refused (s : State) (d : Time) (r : Refusal) :
    step s (.tick d) ≠ .error r := by
  intro h; simp [step, pure, Except.pure] at h

theorem rotate_ok_iff {s s' : State} {said : Digest} {next : Key} {ws : List Witness}
    {bt : Nat} {rs : List Witness} :
    step s (.rotate said next ws bt rs) = .ok s' ↔
      ∃ i ks, latestEstablishment s.kel = some (i, ks) ∧
        (s.kel.any (·.said == said)) = false ∧
        rotationAcceptedBy ks ⟨ks.next, next, ws, bt⟩ rs = .ok () ∧
        s' = { s with now := s.now + 1,
                      kel := s.kel ++ [⟨said, s.now + 1, .establishment ⟨ks.next, next, ws, bt⟩,
                        rs.map (·, s.now + 1)⟩],
                      seen := receive s.seen rs (s.kel.length + 1) } := by
  cases hl : latestEstablishment s.kel with
  | none => simp [step, hl, bind, Except.bind]
  | some p =>
    obtain ⟨i, ks⟩ := p
    cases hs : s.kel.any (·.said == said) <;>
      cases ha : rotationAcceptedBy ks ⟨ks.next, next, ws, bt⟩ rs <;>
      simp [step, append, hl, hs, ha, bind, Except.bind, pure, Except.pure]
    all_goals first
      | exact ⟨fun h => h.symm, fun h => h.symm⟩
      | (constructor
         · intro h; exact ⟨i, ks, ⟨rfl, rfl⟩, ha, h.symm⟩
         · intro h; obtain ⟨_, _, ⟨rfl, rfl⟩, _, h⟩ := h; exact h.symm)

theorem rotate_refusals {s : State} {said : Digest} {next : Key} {ws : List Witness}
    {bt : Nat} {rs : List Witness} :
    (latestEstablishment s.kel = none →
      step s (.rotate said next ws bt rs) = .error .notPreRotated) ∧
    (∀ i ks, latestEstablishment s.kel = some (i, ks) → (s.kel.any (·.said == said)) = true →
      step s (.rotate said next ws bt rs) = .error .saidReused) ∧
    (∀ i ks r, latestEstablishment s.kel = some (i, ks) → (s.kel.any (·.said == said)) = false →
      rotationAcceptedBy ks ⟨ks.next, next, ws, bt⟩ rs = .error r →
      step s (.rotate said next ws bt rs) = .error r) := by
  refine ⟨fun h => ?_, fun i ks h1 h2 => ?_, fun i ks r h1 h2 h3 => ?_⟩ <;>
    simp_all [step, append, bind, Except.bind, pure, Except.pure] <;> rfl

theorem interact_ok_iff {s s' : State} {said : Digest} {seals : List Seal} {rs : List Witness} :
    step s (.interact said seals rs) = .ok s' ↔
      ∃ i ks, latestEstablishment s.kel = some (i, ks) ∧
        (s.kel.any (·.said == said)) = false ∧ acceptedBy ks rs = .ok () ∧
        s' = { s with now := s.now + 1,
                      kel := s.kel ++ [⟨said, s.now + 1, .interaction seals, rs.map (·, s.now + 1)⟩],
                      seen := receive s.seen rs (s.kel.length + 1) } := by
  cases hl : latestEstablishment s.kel with
  | none => simp [step, hl, bind, Except.bind]
  | some p =>
    obtain ⟨i, ks⟩ := p
    cases hs : s.kel.any (·.said == said) <;>
      cases ha : acceptedBy ks rs <;>
      simp [step, append, hl, hs, ha, bind, Except.bind, pure, Except.pure]
    all_goals first
      | exact ⟨fun h => h.symm, fun h => h.symm⟩
      | (constructor
         · intro h; first | exact ⟨i, ks, ⟨rfl, rfl⟩, ha, h.symm⟩ | exact ⟨i, ks, ⟨rfl, rfl⟩, ha⟩
         · intro h; obtain ⟨_, _, ⟨rfl, rfl⟩, _, h⟩ := h; exact h.symm)

theorem interact_refusals {s : State} {said : Digest} {seals : List Seal} {rs : List Witness} :
    (latestEstablishment s.kel = none →
      step s (.interact said seals rs) = .error .notPreRotated) ∧
    (∀ i ks, latestEstablishment s.kel = some (i, ks) → (s.kel.any (·.said == said)) = true →
      step s (.interact said seals rs) = .error .saidReused) ∧
    (∀ i ks r, latestEstablishment s.kel = some (i, ks) → (s.kel.any (·.said == said)) = false →
      acceptedBy ks rs = .error r → step s (.interact said seals rs) = .error r) := by
  refine ⟨fun h => ?_, fun i ks h1 h2 => ?_, fun i ks r h1 h2 h3 => ?_⟩ <;>
    simp_all [step, append, bind, Except.bind, pure, Except.pure] <;> rfl

theorem receipt_ok_iff {s s' : State} {i : Seq} {ws : List Witness} :
    step s (.receipt i ws) = .ok s' ↔
      ∃ e, s.kel[i]? = some e ∧ (∀ w ∈ ws, w ∈ receiptRoster s.kel i) ∧ ws.Nodup ∧
        (∀ w ∈ ws, w ∉ e.receiptors) ∧
        s' = { s with now := s.now + 1, kel := s.kel.set i { e with receipts := e.receipts ++ ws.map (·, s.now + 1) },
                      seen := receive s.seen ws (i + 1) } := by
  cases he : s.kel[i]? with
  | none => simp [step, he, bind, Except.bind]
  | some e =>
    by_cases h1 : ∀ w ∈ ws, w ∈ receiptRoster s.kel i <;>
      by_cases h2 : ws.Nodup <;> by_cases h3 : ∀ w ∈ ws, w ∉ e.receiptors <;>
      simp [step, he, h1, h2, h3, bind, Except.bind, pure, Except.pure, List.all_eq_true]
    all_goals (try rw [if_pos h1]) <;> (try rw [if_pos h3]) <;> (try rw [if_neg h3]) <;> first | (constructor <;> intro h <;> simp_all) | simp

theorem receipt_refusals {s : State} {i : Seq} {ws : List Witness} :
    (s.kel[i]? = none → step s (.receipt i ws) = .error .eventNotInLog) ∧
    (∀ e, s.kel[i]? = some e → (∃ w ∈ ws, w ∉ receiptRoster s.kel i) →
      step s (.receipt i ws) = .error .unlistedReceipt) ∧
    (∀ e, s.kel[i]? = some e → (∀ w ∈ ws, w ∈ receiptRoster s.kel i) →
      (¬ ws.Nodup ∨ ∃ w ∈ ws, w ∈ e.receiptors) →
      step s (.receipt i ws) = .error .duplicateReceipt) := by
  refine ⟨fun h => ?_, fun e h1 h2 => ?_, fun e h1 h2 h3 => ?_⟩
  · simp [step, h, bind, Except.bind]; rfl
  · obtain ⟨w, hw, hn⟩ := h2
    have : ¬ ∀ w ∈ ws, w ∈ receiptRoster s.kel i := fun hall => hn (hall w hw)
    simp [step, h1, bind, Except.bind, List.all_eq_true, this]
  · have hall : ∀ w ∈ ws, w ∈ receiptRoster s.kel i := h2
    have : ¬ (ws.Nodup ∧ ∀ w ∈ ws, w ∉ e.receiptors) := by
      rintro ⟨hn, hr⟩; rcases h3 with h3 | ⟨w, hw, hw'⟩
      · exact h3 hn
      · exact hr w hw hw'
    simp [step, h1, bind, Except.bind, List.all_eq_true, hall, pure, Except.pure] at this ⊢
    first | rfl | (split <;> simp_all) | simp_all

theorem serve_ok_iff {s s' : State} {n : Nat} :
    step s (.serve n) = .ok s' ↔ n ≤ s.kel.length ∧ s' = { s with served := n } := by
  unfold step; by_cases h : n ≤ s.kel.length <;> simp [h, pure, Except.pure, bind, Except.bind, eq_comm]

theorem serve_refusals {s : State} {n : Nat} (beyond : s.kel.length < n) :
    step s (.serve n) = .error .servedBeyondLog := by
  unfold step; have : ¬ n ≤ s.kel.length := by omega
  simp [this, bind, Except.bind]

theorem setPublic_ok_iff {s s' : State} {b : Bool} :
    step s (.setPublic b) = .ok s' ↔
      s' = { s with now := s.now + 1, witnessesPublic := b, publicity := s.publicity ++ [(s.now + 1, b)] } := by
  simp [step, State.next, pure, Except.pure, eq_comm]

theorem setPublic_never_refused (s : State) (b : Bool) (r : Refusal) :
    step s (.setPublic b) ≠ .error r := by
  intro h; simp [step, State.next, pure, Except.pure] at h

theorem leak_ok_iff {s s' : State} {k : Key} :
    step s (.leak k) = .ok s' ↔
      (∃ e ∈ s.kel, (e.keyState?.map (·.key)) = some k) ∧
      s' = { s with leaked := s.leaked ++ [k] } := by
  simp only [step, bind, Except.bind, pure, Except.pure]; split <;> rename_i h <;>
    simp_all [List.any_eq_true, @eq_comm _ s']
  intro x hx y hy hk; exact absurd hk (h x hx y hy)

theorem leak_refusals {s : State} {k : Key}
    (absent : ∀ e ∈ s.kel, (e.keyState?.map (·.key)) ≠ some k) :
    step s (.leak k) = .error .keyNotInLog := by
  have h : s.kel.any (fun e => (e.keyState?.map (·.key)) == some k) = false := by
    simpa [List.any_eq_false] using absent
  simp [step, h, bind, Except.bind]

theorem compromise_ok_iff {s s' : State} {w : Witness} :
    step s (.compromise w) = .ok s' ↔ s' = { s with compromised := s.compromised ++ [w] } := by
  simp [step, pure, Except.pure, eq_comm]

theorem compromise_never_refused (s : State) (w : Witness) (r : Refusal) :
    step s (.compromise w) ≠ .error r := by
  intro h; simp [step, pure, Except.pure] at h

theorem query_ok_iff {s s' : State} {p : Party} {w : Witness} :
    step s (.query p w) = .ok s' ↔
      Acts s p ∧ (p = .controller ∨ s.witnessesPublic = true) ∧
      ∃ f, factsOf (s.kel.take (seenBy s.seen w)) = some f ∧
        s' = { s with now := s.now + 1, replies := s.replies ++ [⟨p, ⟨w, s.now + 1, f⟩⟩] } := by
  cases p <;> cases hw : s.willing <;> cases hp : s.witnessesPublic <;>
    cases hf : factsOf (s.kel.take (seenBy s.seen w)) <;>
    simp [step, State.next, acts, Acts, hw, hp, hf, pure, Except.pure, bind, Except.bind] <;>
    (try constructor) <;> (try intro h) <;> (try (subst h; rfl)) <;> (try (cases h; rfl)) <;> simp_all

theorem query_refusals {s : State} {p : Party} {w : Witness} :
    (¬ Acts s p → step s (.query p w) = .error .unwillingController) ∧
    (Acts s p → p ≠ .controller → s.witnessesPublic = false →
      step s (.query p w) = .error .privateWitnesses) ∧
    (Acts s p → (p = .controller ∨ s.witnessesPublic = true) →
      factsOf (s.kel.take (seenBy s.seen w)) = none →
      step s (.query p w) = .error .witnessHasNoLog) := by
  refine ⟨fun h => ?_, fun h1 h2 h3 => ?_, fun h1 h2 h3 => ?_⟩ <;> cases p <;>
    simp_all [Acts, step, State.next, acts, pure, Except.pure, bind, Except.bind] <;> rfl

theorem forge_ok_iff {s s' : State} {w : Witness} {dt : Time} {f : Facts} :
    step s (.forge w dt f) = .ok s' ↔
      w ∈ s.compromised ∧ s' = { s with replies := s.replies ++ [⟨.attacker, ⟨w, dt, f⟩⟩] } := by
  by_cases h : w ∈ s.compromised <;> simp [step, h, pure, Except.pure, bind, Except.bind, eq_comm]

theorem forge_refusals {s : State} {w : Witness} {dt : Time} {f : Facts}
    (honest : w ∉ s.compromised) : step s (.forge w dt f) = .error .witnessNotCompromised := by
  simp [step, honest, bind, Except.bind]

theorem advance_ok_iff {s s' : State} {p : Party} {to : Seq} :
    step s (.advance p to) = .ok s' ↔
      Acts s p ∧ s.suspended = false ∧ s.checkpoint < to ∧
      (stateAt s.kel to).isSome ∧ jointlyConfirmed s.kel s.faultBound s.checkpoint to = true ∧
      obtains s p (to + 1) = true ∧
      s' = { s with now := s.now + 1, checkpoint := to, claim := none, stakeHeld := 0,
                    slashed := s.slashed ++ slashOf p s.claim } := by
  cases p <;> cases hw : s.willing <;> cases hs : s.suspended <;>
    simp [step, acts, Acts, hw, hs, pure, Except.pure, bind, Except.bind] <;>
    (try split) <;> (try split) <;> (try split) <;> simp_all <;> (try constructor) <;> (try intro h) <;>
    (try (subst h; rfl)) <;> (try (cases h; rfl)) <;> (try simp_all)

theorem advance_refusals {s : State} {p : Party} {to : Seq} :
    (¬ Acts s p → step s (.advance p to) = .error .unwillingController) ∧
    (Acts s p → s.suspended = true → step s (.advance p to) = .error .suspendedCheckpoint) ∧
    (Acts s p → s.suspended = false → ¬ (s.checkpoint < to ∧ (stateAt s.kel to).isSome) →
      step s (.advance p to) = .error .notLaterEstablishment) ∧
    (Acts s p → s.suspended = false → s.checkpoint < to → (stateAt s.kel to).isSome →
      jointlyConfirmed s.kel s.faultBound s.checkpoint to = false →
      step s (.advance p to) = .error .notJointlyConfirmed) ∧
    (Acts s p → s.suspended = false → s.checkpoint < to → (stateAt s.kel to).isSome →
      jointlyConfirmed s.kel s.faultBound s.checkpoint to = true → obtains s p (to + 1) = false →
      step s (.advance p to) = .error .withheld) := by
  refine ⟨fun h => ?_, fun h1 h2 => ?_, fun h1 h2 h3 => ?_, fun h1 h2 h3 h4 h5 => ?_,
      fun h1 h2 h3 h4 h5 h6 => ?_⟩ <;> cases p <;> simp_all [Acts, step, acts, pure, Except.pure, bind, Except.bind] <;> rfl

theorem suspend_ok_iff {s s' : State} {p : Party} {i : Seq} :
    step s (.suspend p i) = .ok s' ↔
      Acts s p ∧ s.suspended = false ∧ s.claim = none ∧
      nextEstablishment s.kel s.checkpoint = some i ∧
      (∃ ks ks', s.checkpointState = some ks ∧ stateAt s.kel i = some ks' ∧ ks'.key = ks.next) ∧
      obtains s p (i + 1) = true ∧
      s' = { s with now := s.now + 1, claim := some ⟨p, i, s.now + 1, s.bond⟩, stakeHeld := s.bond } := by
  cases p <;> cases hw : s.willing <;> cases hs : s.suspended <;> cases hc : s.claim <;>
    cases hn : nextEstablishment s.kel s.checkpoint <;> cases hk : s.checkpointState <;>
    simp [step, acts, Acts, hw, hs, hc, hn, hk, pure, Except.pure, bind, Except.bind] <;>
    (try split) <;> (try split) <;> (try split) <;> simp_all <;> (try constructor) <;> (try intro h) <;>
    (try (subst h; rfl)) <;> (try (cases h; rfl)) <;> (try simp_all)

theorem suspend_refusals {s : State} {p : Party} {i : Seq} :
    (¬ Acts s p → step s (.suspend p i) = .error .unwillingController) ∧
    (Acts s p → s.suspended = true → step s (.suspend p i) = .error .suspendedCheckpoint) ∧
    (Acts s p → s.suspended = false → s.claim.isSome = true →
      step s (.suspend p i) = .error .claimOpen) ∧
    (Acts s p → s.suspended = false → s.claim = none →
      nextEstablishment s.kel s.checkpoint ≠ some i →
      step s (.suspend p i) = .error .notFollowingRotation) ∧
    (Acts s p → s.suspended = false → s.claim = none →
      nextEstablishment s.kel s.checkpoint = some i → s.checkpointState = none →
      step s (.suspend p i) = .error .notFollowingRotation) ∧
    (∀ ks, Acts s p → s.suspended = false → s.claim = none →
      nextEstablishment s.kel s.checkpoint = some i → s.checkpointState = some ks →
      (stateAt s.kel i).map (·.key) ≠ some ks.next →
      step s (.suspend p i) = .error .notCommittedKeys) ∧
    (∀ ks, Acts s p → s.suspended = false → s.claim = none →
      nextEstablishment s.kel s.checkpoint = some i → s.checkpointState = some ks →
      (stateAt s.kel i).map (·.key) = some ks.next → obtains s p (i + 1) = false →
      step s (.suspend p i) = .error .withheld) := by
  refine ⟨fun h => ?_, fun h1 h2 => ?_, fun h1 h2 h3 => ?_, fun h1 h2 h3 h4 => ?_,
      fun h1 h2 h3 h4 h5 => ?_, fun ks h1 h2 h3 h4 h5 h6 => ?_, fun ks h1 h2 h3 h4 h5 h6 h7 => ?_⟩ <;>
    cases p <;> simp_all [Acts, step, acts, pure, Except.pure, bind, Except.bind] <;> rfl

theorem refute_ok_iff {s s' : State} {p : Party} {i : Seq} :
    step s (.refute p i) = .ok s' ↔
      Acts s p ∧
      ∃ c, s.claim = some c ∧ c.rotation = i ∧ jointAt s.kel s.faultBound i = true ∧
        obtains s p (i + 1) = true ∧
        s' = { s with now := s.now + 1, checkpoint := i, claim := none, stakeHeld := 0,
                      slashed := s.slashed ++ [⟨c.suspender, p, c.bond⟩] } := by
  cases p <;> cases hw : s.willing <;> cases hc : s.claim <;>
    simp [step, acts, Acts, hw, hc, pure, Except.pure, bind, Except.bind, slashOf] <;>
    (try split) <;> (try split) <;> (try split) <;> simp_all <;> (try constructor) <;> (try intro h) <;>
    (try (subst h; rfl)) <;> (try (cases h; rfl)) <;> (try simp_all)

theorem refute_refusals {s : State} {p : Party} {i : Seq} :
    (¬ Acts s p → step s (.refute p i) = .error .unwillingController) ∧
    (Acts s p → s.claim = none → step s (.refute p i) = .error .noClaim) ∧
    (∀ c, Acts s p → s.claim = some c → c.rotation ≠ i →
      step s (.refute p i) = .error .notClaimedRotation) ∧
    (∀ c, Acts s p → s.claim = some c → c.rotation = i → jointAt s.kel s.faultBound i = false →
      step s (.refute p i) = .error .notJointlyConfirmed) ∧
    (∀ c, Acts s p → s.claim = some c → c.rotation = i → jointAt s.kel s.faultBound i = true →
      obtains s p (i + 1) = false → step s (.refute p i) = .error .withheld) := by
  refine ⟨fun h => ?_, fun h1 h2 => ?_, fun c h1 h2 h3 => ?_, fun c h1 h2 h3 h4 => ?_,
      fun c h1 h2 h3 h4 h5 => ?_⟩ <;> cases p <;>
    simp_all [Acts, step, acts, pure, Except.pure, bind, Except.bind, @eq_comm _ i] <;> rfl

theorem settle_ok_iff {s s' : State} {p : Party} :
    step s (.settle p) = .ok s' ↔
      Acts s p ∧
      ∃ c, s.claim = some c ∧ c.openedAt + s.window ≤ s.now + 1 ∧
        s' = { s with now := s.now + 1, claim := none, stakeHeld := 0, suspended := true, settled := some c.rotation,
                      bondHeld := false, payouts := s.payouts ++ [(c.suspender, s.freezeBond + c.bond)] } := by
  cases p <;> cases hw : s.willing <;> cases hc : s.claim <;>
    simp [step, State.next, acts, Acts, hw, hc, pure, Except.pure, bind, Except.bind] <;>
    (try split) <;> simp_all <;> (try constructor) <;> (try intro h) <;> (try (subst h; rfl)) <;>
    (try (cases h; rfl)) <;> (try omega) <;> (try simp_all)
  all_goals (exfalso; exact Nat.lt_irrefl _ (Nat.lt_of_lt_of_le ‹_ < _› ‹_ ≤ _›))

theorem settle_refusals {s : State} {p : Party} :
    (¬ Acts s p → step s (.settle p) = .error .unwillingController) ∧
    (Acts s p → s.claim = none → step s (.settle p) = .error .noClaim) ∧
    (∀ c, Acts s p → s.claim = some c → s.now + 1 < c.openedAt + s.window →
      step s (.settle p) = .error .windowOpen) := by
  refine ⟨fun h => ?_, fun h1 h2 => ?_, fun c h1 h2 h3 => ?_⟩ <;> cases p <;>
    simp_all [Acts, step, State.next, acts, pure, Except.pure, bind, Except.bind] <;> (try omega) <;> rfl

theorem lift_ok_iff {s s' : State} {p : Party} :
    step s (.lift p) = .ok s' ↔
      Acts s p ∧ s.suspended = true ∧
      ∃ i, s.settled = some i ∧ jointAt s.kel s.faultBound i = true ∧
        obtains s p (i + 1) = true ∧
        s' = { s with now := s.now + 1, checkpoint := i, suspended := false, settled := none, bondHeld := true,
                      reposts := s.reposts ++ [(p, s.freezeBond)] } := by
  cases p <;> cases hw : s.willing <;> cases hs : s.suspended <;> cases hi : s.settled <;>
    simp [step, acts, Acts, hw, hs, hi, pure, Except.pure, bind, Except.bind] <;>
    (try split) <;> (try split) <;> simp_all <;> (try constructor) <;> (try intro h) <;>
    (try (subst h; rfl)) <;> (try (cases h; rfl)) <;> (try simp_all)

theorem lift_refusals {s : State} {p : Party} :
    (¬ Acts s p → step s (.lift p) = .error .unwillingController) ∧
    (Acts s p → s.suspended = false → step s (.lift p) = .error .notSuspended) ∧
    (Acts s p → s.suspended = true → s.settled = none → step s (.lift p) = .error .notSuspended) ∧
    (∀ i, Acts s p → s.suspended = true → s.settled = some i →
      jointAt s.kel s.faultBound i = false → step s (.lift p) = .error .notJointlyConfirmed) ∧
    (∀ i, Acts s p → s.suspended = true → s.settled = some i →
      jointAt s.kel s.faultBound i = true → obtains s p (i + 1) = false →
      step s (.lift p) = .error .withheld) := by
  refine ⟨fun h => ?_, fun h1 h2 => ?_, fun h1 h2 h3 => ?_, fun i h1 h2 h3 h4 => ?_,
      fun i h1 h2 h3 h4 h5 => ?_⟩ <;> cases p <;>
    simp_all [Acts, step, acts, pure, Except.pure, bind, Except.bind] <;> rfl

theorem mint_ok_iff {s s' : State} {p : Party} {u : Time} {rs : List Reply} :
    step s (.mint p u rs) = .ok s' ↔
      Acts s p ∧ s.now + 1 ≤ u ∧
      ∃ r rest ks, rs = r :: rest ∧ (∀ x ∈ rs, (⟨p, x⟩ : Held) ∈ s.replies) ∧
        (rs.map (·.witness)).Nodup ∧ s.checkpointState = some ks ∧
        (∀ x ∈ rs, x.witness ∈ ks.witnesses) ∧ (∀ x ∈ rs, x.facts = r.facts) ∧
        r.facts.ee = s.checkpoint ∧ r.facts.k = ks.key ∧ r.facts.n = ks.next ∧
        r.facts.b = ks.witnesses ∧ r.facts.bt = ks.threshold ∧
        (∀ x ∈ rs, x.dt ≤ u) ∧
        s' = { s with now := s.now + 1, tokens := s.tokens ++
          [⟨⟨r.facts.s, r.facts.d, r.facts.ee, r.facts.k, r.facts.n, oldest r rest, rs.length⟩, p⟩] } := by
  constructor
  · intro h
    simp only [step, acts, bind, Except.bind, pure, Except.pure] at h
    repeat' (split at h)
    all_goals (first | (simp at h; done) | skip)
    all_goals (injection h with h; subst h)
    all_goals (refine ⟨by cases p <;> simp_all [Acts], by simp_all, ?_⟩)
    all_goals (rename_i r rest hheld hnd _ ks hks hw hf hcp hdt)
    simp only [Bool.and_eq_true, beq_iff_eq] at hcp
    obtain ⟨⟨⟨⟨h1, h2⟩, h3⟩, h4⟩, h5⟩ := hcp
    refine ⟨r, rest, ks, rfl, by simpa using hheld, hnd, hks, by simpa using hw, by simpa using hf,
      h1, h2, h3, h4, h5, by simpa using hdt, ?_⟩
    simp [attestationOf]
  · rintro ⟨hA, hu, r, rest, ks, rfl, hheld, hnd, hks, hw, hf, h1, h2, h3, h4, h5, hdt, rfl⟩
    simp [step, acts_ok (s := s.next) hA, hu, hnd, hks, hheld, hw, hf, h1, h2, h3, h4, h5, hdt,
      attestationOf, bind, Except.bind, pure, Except.pure]
    rw [if_pos (fun x hx => hheld x (List.mem_cons_of_mem _ hx)), if_pos (by simpa using hnd),
      if_pos (fun x hx => hw x (List.mem_cons_of_mem _ hx)), if_pos (fun x hx => hf x (List.mem_cons_of_mem _ hx)),
      if_pos (fun x hx => hdt x (List.mem_cons_of_mem _ hx))]

theorem mint_refusals {s : State} {p : Party} {u : Time} {rs : List Reply} :
    (¬ Acts s p → step s (.mint p u rs) = .error .unwillingController) ∧
    (Acts s p → u < s.now + 1 → step s (.mint p u rs) = .error .expiredValidity) ∧
    (Acts s p → s.now + 1 ≤ u → rs = [] → step s (.mint p u rs) = .error .noReplies) ∧
    (Acts s p → s.now + 1 ≤ u → rs ≠ [] → (∃ x ∈ rs, (⟨p, x⟩ : Held) ∉ s.replies) →
      step s (.mint p u rs) = .error .replyNotHeld) ∧
    (Acts s p → s.now + 1 ≤ u → rs ≠ [] → (∀ x ∈ rs, (⟨p, x⟩ : Held) ∈ s.replies) →
      ¬ (rs.map (·.witness)).Nodup → step s (.mint p u rs) = .error .duplicateWitness) ∧
    (Acts s p → s.now + 1 ≤ u → rs ≠ [] → (∀ x ∈ rs, (⟨p, x⟩ : Held) ∈ s.replies) →
      (rs.map (·.witness)).Nodup → s.checkpointState = none →
      step s (.mint p u rs) = .error .notCheckpointState) ∧
    (∀ ks, Acts s p → s.now + 1 ≤ u → rs ≠ [] → (∀ x ∈ rs, (⟨p, x⟩ : Held) ∈ s.replies) →
      (rs.map (·.witness)).Nodup → s.checkpointState = some ks →
      (∃ x ∈ rs, x.witness ∉ ks.witnesses) → step s (.mint p u rs) = .error .unlistedWitness) ∧
    (∀ ks r rest, rs = r :: rest → Acts s p → s.now + 1 ≤ u → (∀ x ∈ rs, (⟨p, x⟩ : Held) ∈ s.replies) →
      (rs.map (·.witness)).Nodup → s.checkpointState = some ks →
      (∀ x ∈ rs, x.witness ∈ ks.witnesses) → (∃ x ∈ rs, x.facts ≠ r.facts) →
      step s (.mint p u rs) = .error .disagreeingReplies) ∧
    (∀ ks r rest, rs = r :: rest → Acts s p → s.now + 1 ≤ u → (∀ x ∈ rs, (⟨p, x⟩ : Held) ∈ s.replies) →
      (rs.map (·.witness)).Nodup → s.checkpointState = some ks →
      (∀ x ∈ rs, x.witness ∈ ks.witnesses) → (∀ x ∈ rs, x.facts = r.facts) →
      ¬ (r.facts.ee = s.checkpoint ∧ r.facts.k = ks.key ∧ r.facts.n = ks.next ∧
        r.facts.b = ks.witnesses ∧ r.facts.bt = ks.threshold) →
      step s (.mint p u rs) = .error .notCheckpointState) ∧
    (∀ ks r rest, rs = r :: rest → Acts s p → s.now + 1 ≤ u → (∀ x ∈ rs, (⟨p, x⟩ : Held) ∈ s.replies) →
      (rs.map (·.witness)).Nodup → s.checkpointState = some ks →
      (∀ x ∈ rs, x.witness ∈ ks.witnesses) → (∀ x ∈ rs, x.facts = r.facts) →
      r.facts.ee = s.checkpoint → r.facts.k = ks.key → r.facts.n = ks.next →
      r.facts.b = ks.witnesses → r.facts.bt = ks.threshold → (∃ x ∈ rs, u < x.dt) →
      step s (.mint p u rs) = .error .futureDated) := by
  refine ⟨fun h => ?_, fun h1 h2 => ?_, fun h1 h2 h3 => ?_, fun h1 h2 h3 h4 => ?_,
    fun h1 h2 h3 h4 h5 => ?_, fun h1 h2 h3 h4 h5 h6 => ?_, fun ks h1 h2 h3 h4 h5 h6 h7 => ?_,
    fun ks r rest h0 h1 h2 h3 h4 h5 h6 h7 => ?_, fun ks r rest h0 h1 h2 h3 h4 h5 h6 h7 h8 => ?_,
    fun ks r rest h0 h1 h2 h3 h4 h5 h6 h7 h8 h9 h10 h11 h12 h13 => ?_⟩
  · simp [step, acts_refused h, bind, Except.bind]
  · have : ¬ s.now + 1 ≤ u := Nat.not_le.mpr h2
    simp [step, acts_ok h1, this, bind, Except.bind]
  · subst h3; simp [step, acts_ok h1, h2, bind, Except.bind, pure, Except.pure]; rfl
  · obtain ⟨r, rest, rfl⟩ := List.exists_cons_of_ne_nil h3
    obtain ⟨x, hx, hn⟩ := h4
    have hb : ((r :: rest).all fun x => s.replies.contains ⟨p, x⟩) = false :=
      Bool.eq_false_iff.mpr (fun hc => hn (by simpa using List.all_eq_true.mp hc x hx))
    have h2' : s.next.now ≤ u := h2
    simp only [step, acts_ok (s := s.next) h1, h2', State.next_replies, hb, bind, Except.bind, pure,
      Except.pure, Bool.false_eq_true, ↓reduceIte]
  · obtain ⟨r, rest, rfl⟩ := List.exists_cons_of_ne_nil h3
    simp_all [step, acts_ok h1, bind, Except.bind, pure, Except.pure, List.all_eq_true] <;> rfl
  · obtain ⟨r, rest, rfl⟩ := List.exists_cons_of_ne_nil h3
    simp_all [step, acts_ok h1, bind, Except.bind, pure, Except.pure, List.all_eq_true] <;> rfl
  · obtain ⟨r, rest, rfl⟩ := List.exists_cons_of_ne_nil h3
    obtain ⟨x, hx, hn⟩ := h7
    have ha : ((r :: rest).all fun x => s.replies.contains ⟨p, x⟩) = true :=
      List.all_eq_true.mpr (fun x hx => by simpa using h4 x hx)
    have hb : ((r :: rest).all fun x => ks.witnesses.contains x.witness) = false :=
      Bool.eq_false_iff.mpr (fun hc => hn (by simpa using List.all_eq_true.mp hc x hx))
    have h2' : s.next.now ≤ u := h2
    have h6' : s.next.checkpointState = some ks := h6
    simp only [step, acts_ok (s := s.next) h1, h2', State.next_replies, ha, h5, h6', hb, bind,
      Except.bind, pure, Except.pure, Bool.false_eq_true, ↓reduceIte]
  · subst h0
    obtain ⟨x, hx, hn⟩ := h7
    have ha : ((r :: rest).all fun x => s.replies.contains ⟨p, x⟩) = true :=
      List.all_eq_true.mpr (fun x hx => by simpa using h3 x hx)
    have hw : ((r :: rest).all fun x => ks.witnesses.contains x.witness) = true :=
      List.all_eq_true.mpr (fun x hx => by simpa using h6 x hx)
    have hb : ((r :: rest).all fun x => x.facts == r.facts) = false :=
      Bool.eq_false_iff.mpr (fun hc => hn (by simpa using List.all_eq_true.mp hc x hx))
    have h2' : s.next.now ≤ u := h2
    have h5' : s.next.checkpointState = some ks := h5
    simp only [step, acts_ok (s := s.next) h1, h2', State.next_replies, ha, h4, h5', hw, hb, bind,
      Except.bind, pure, Except.pure, Bool.false_eq_true, ↓reduceIte]
  · subst h0
    simp_all [step, acts_ok h1, bind, Except.bind, pure, Except.pure, List.all_eq_true] <;>
      first | rfl | skip
  · subst h0
    obtain ⟨x, hx, hn⟩ := h13
    have ha : ((r :: rest).all fun x => s.replies.contains ⟨p, x⟩) = true :=
      List.all_eq_true.mpr (fun x hx => by simpa using h3 x hx)
    have hw : ((r :: rest).all fun x => ks.witnesses.contains x.witness) = true :=
      List.all_eq_true.mpr (fun x hx => by simpa using h6 x hx)
    have hf : ((r :: rest).all fun x => x.facts == r.facts) = true :=
      List.all_eq_true.mpr (fun x hx => by simpa using h7 x hx)
    have hc : (r.facts.ee == s.next.checkpoint && r.facts.k == ks.key && r.facts.n == ks.next &&
        r.facts.b == ks.witnesses && r.facts.bt == ks.threshold) = true := by
      simp [h8, h9, h10, h11, h12]
    have hb : ((r :: rest).all fun x => decide (x.dt ≤ u)) = false :=
      Bool.eq_false_iff.mpr (fun hc => Nat.lt_irrefl _
        (Nat.lt_of_lt_of_le hn (by simpa using List.all_eq_true.mp hc x hx)))
    have h2' : s.next.now ≤ u := h2
    have h5' : s.next.checkpointState = some ks := h5
    simp only [step, acts_ok (s := s.next) h1, h2', State.next_replies, ha, h4, h5', hw, hf, hc, hb,
      bind, Except.bind, pure, Except.pure, Bool.false_eq_true, ↓reduceIte]

theorem burn_ok_iff {s s' : State} {p : Party} {a : Attestation} :
    step s (.burn p a) = .ok s' ↔
      Acts s p ∧ (⟨a, p⟩ : Token) ∈ s.tokens ∧
      s' = { s with now := s.now + 1, tokens := s.tokens.erase ⟨a, p⟩ } := by
  by_cases ht : (⟨a, p⟩ : Token) ∈ s.tokens <;> cases p <;> cases hw : s.willing <;>
    simp [step, State.next, acts, Acts, hw, ht, pure, Except.pure, bind, Except.bind] <;>
    (try constructor) <;> (try intro h) <;> (try (subst h; rfl)) <;> (try (cases h; rfl)) <;> simp_all

theorem burn_refusals {s : State} {p : Party} {a : Attestation} :
    (¬ Acts s p → step s (.burn p a) = .error .unwillingController) ∧
    (Acts s p → (⟨a, p⟩ : Token) ∉ s.tokens → step s (.burn p a) = .error .noToken) := by
  refine ⟨fun h => ?_, fun h1 h2 => ?_⟩ <;> cases p <;>
    simp_all [Acts, step, State.next, acts, pure, Except.pure, bind, Except.bind]

theorem spend_ok_iff {s s' : State} {c : Consumer} {p : Party} {k : Key} {u : Time}
    {a : Option Attestation} :
    step s (.spend c p k u a) = .ok s' ↔
      s.suspended = false ∧ s.claim = none ∧ s.now + 1 ≤ u ∧ canSign s p k = true ∧
      (∃ ks, s.checkpointState = some ks ∧ ks.key = k) ∧
      fresh s c u a (fun _ => true) = .ok () ∧
      s' = { s with now := s.now + 1, accepted := s.accepted ++ [⟨c, .keys p k, s.now + 1, u, s.checkpoint, a⟩] } := by
  constructor
  · intro h
    simp only [step, acts, bind, Except.bind, pure, Except.pure] at h
    repeat' (split at h)
    all_goals (first | (simp at h; done) | (injection h with h; subst h; simp_all) | skip)
  · intro h
    simp only [step, acts, bind, Except.bind, pure, Except.pure]
    repeat' split
    all_goals (first | (simp_all; done) | skip)

theorem spend_refusals {s : State} {c : Consumer} {p : Party} {k : Key} {u : Time}
    {a : Option Attestation} :
    (s.suspended = true → step s (.spend c p k u a) = .error .suspendedCheckpoint) ∧
    (s.suspended = false → s.claim.isSome = true →
      step s (.spend c p k u a) = .error .keysRetired) ∧
    (s.suspended = false → s.claim = none → u < s.now + 1 →
      step s (.spend c p k u a) = .error .expiredValidity) ∧
    (s.suspended = false → s.claim = none → s.now + 1 ≤ u → canSign s p k = false →
      step s (.spend c p k u a) = .error .cannotSign) ∧
    (s.suspended = false → s.claim = none → s.now + 1 ≤ u → canSign s p k = true →
      (∀ ks, s.checkpointState = some ks → ks.key ≠ k) →
      step s (.spend c p k u a) = .error .notCheckpointKey) ∧
    (∀ r, s.suspended = false → s.claim = none → s.now + 1 ≤ u → canSign s p k = true →
      (∃ ks, s.checkpointState = some ks ∧ ks.key = k) →
      fresh s c u a (fun _ => true) = .error r → step s (.spend c p k u a) = .error r) := by
  refine ⟨fun h => ?_, fun h1 h2 => ?_, fun h1 h2 h3 => ?_, fun h1 h2 h3 h4 => ?_,
    fun h1 h2 h3 h4 h5 => ?_, fun r h1 h2 h3 h4 h5 h6 => ?_⟩
  · simp [step, h, bind, Except.bind]
  · simp [step, h1, h2, bind, Except.bind]; rfl
  · have : ¬ s.now + 1 ≤ u := Nat.not_le.mpr h3
    simp [step, h1, h2, this, bind, Except.bind]; rfl
  · simp [step, h1, h2, h3, h4, bind, Except.bind]; rfl
  · cases hk : s.checkpointState with
    | none => simp [step, h1, h2, h3, h4, hk, bind, Except.bind]; rfl
    | some ks => have := h5 ks hk; simp [step, h1, h2, h3, h4, hk, this, bind, Except.bind]; rfl
  · obtain ⟨ks, hk, hkey⟩ := h5
    simp [step, h1, h2, h3, h4, hk, hkey, h6, bind, Except.bind, pure, Except.pure]

theorem consume_ok_iff {s s' : State} {c : Consumer} {p : Party} {view : Seq} {q : Query}
    {u : Time} {a : Option Attestation} :
    step s (.consume c p view q u a) = .ok s' ↔
      Acts s p ∧ s.suspended = false ∧ s.now + 1 ≤ u ∧ view < s.kel.length ∧
      s.checkpoint ≤ view ∧ laterEstablishment s.kel s.checkpoint view = false ∧
      obtains s p (view + 1) = true ∧ q.holds (s.kel.take (view + 1)) = true ∧
      fresh s c u a (fun att => match c.comparison with
        | .establishment => true
        | .latestEvent => att.namesLatest s.kel view) = .ok () ∧
      s' = { s with now := s.now + 1, accepted := s.accepted ++ [⟨c, .anchor p view q, s.now + 1, u, s.checkpoint, a⟩] } := by
  constructor
  · intro h
    simp only [step, acts, bind, Except.bind, pure, Except.pure] at h
    repeat' (split at h)
    all_goals (first | (simp at h; done) | (injection h with h; subst h; cases p <;> simp_all [Acts] <;> assumption) | skip)
  · rintro ⟨hA, h1, h2, h3, h4, h5, h6, h7, hf, rfl⟩
    have hf' : (fresh s.next c u a fun att => match c.comparison with
      | .establishment => true | .latestEvent => att.namesLatest s.next.kel view) = .ok () := hf
    have h4' : ¬ s.next.kel.length ≤ view := Nat.not_le.mpr h3
    simp [step, acts_ok (s := s.next) hA, hf', h1, h2, h3, h4, h5, h6, h7, h4', bind, Except.bind, pure, Except.pure]
    split <;> rename_i heq <;> first | rfl | cases (hf.symm.trans heq)

theorem consume_refusals {s : State} {c : Consumer} {p : Party} {view : Seq} {q : Query}
    {u : Time} {a : Option Attestation} :
    (¬ Acts s p → step s (.consume c p view q u a) = .error .unwillingController) ∧
    (Acts s p → s.suspended = true → step s (.consume c p view q u a) = .error .suspendedCheckpoint) ∧
    (Acts s p → s.suspended = false → u < s.now + 1 →
      step s (.consume c p view q u a) = .error .expiredValidity) ∧
    (Acts s p → s.suspended = false → s.now + 1 ≤ u → s.kel.length ≤ view →
      step s (.consume c p view q u a) = .error .beyondLog) ∧
    (Acts s p → s.suspended = false → s.now + 1 ≤ u → view < s.kel.length → view < s.checkpoint →
      step s (.consume c p view q u a) = .error .beforeCheckpoint) ∧
    (Acts s p → s.suspended = false → s.now + 1 ≤ u → view < s.kel.length → s.checkpoint ≤ view →
      laterEstablishment s.kel s.checkpoint view = true →
      step s (.consume c p view q u a) = .error .signedByLaterKeys) ∧
    (Acts s p → s.suspended = false → s.now + 1 ≤ u → view < s.kel.length → s.checkpoint ≤ view →
      laterEstablishment s.kel s.checkpoint view = false → obtains s p (view + 1) = false →
      step s (.consume c p view q u a) = .error .withheld) ∧
    (Acts s p → s.suspended = false → s.now + 1 ≤ u → view < s.kel.length → s.checkpoint ≤ view →
      laterEstablishment s.kel s.checkpoint view = false → obtains s p (view + 1) = true →
      q.holds (s.kel.take (view + 1)) = false →
      step s (.consume c p view q u a) = .error .notAnchored) ∧
    (∀ r, Acts s p → s.suspended = false → s.now + 1 ≤ u → view < s.kel.length →
      s.checkpoint ≤ view → laterEstablishment s.kel s.checkpoint view = false →
      obtains s p (view + 1) = true → q.holds (s.kel.take (view + 1)) = true →
      fresh s c u a (fun att => match c.comparison with
        | .establishment => true
        | .latestEvent => att.namesLatest s.kel view) = .error r →
      step s (.consume c p view q u a) = .error r) := by
  refine ⟨fun h => ?_, fun h1 h2 => ?_, fun h1 h2 h3 => ?_, fun h1 h2 h3 h4 => ?_,
    fun h1 h2 h3 h4 h5 => ?_, fun h1 h2 h3 h4 h5 h6 => ?_, fun h1 h2 h3 h4 h5 h6 h7 => ?_,
    fun h1 h2 h3 h4 h5 h6 h7 h8 => ?_, fun r h1 h2 h3 h4 h5 h6 h7 h8 h9 => ?_⟩
  · simp [step, acts_refused h, bind, Except.bind]
  · simp [step, acts_ok h1, h2, bind, Except.bind]
  · have : ¬ s.now + 1 ≤ u := Nat.not_le.mpr h3
    simp [step, acts_ok h1, h2, this, bind, Except.bind]; rfl
  · have : ¬ view < s.kel.length := Nat.not_lt.mpr h4
    simp [step, acts_ok h1, h2, h3, this, bind, Except.bind]; rfl
  · have : ¬ s.checkpoint ≤ view := Nat.not_le.mpr h5
    simp [step, acts_ok h1, h2, h3, h4, this, bind, Except.bind]; rfl
  · simp [step, acts_ok h1, h2, h3, h4, h5, h6, bind, Except.bind]; rfl
  · simp [step, acts_ok h1, h2, h3, h4, h5, h6, h7, bind, Except.bind]; rfl
  · simp [step, acts_ok h1, h2, h3, h4, h5, h6, h7, h8, bind, Except.bind]; rfl
  · cases hcmp : c.comparison <;> simp_all [step, acts_ok h1, bind, Except.bind, pure, Except.pure]

end Inv

/-! ## Replayed traces are reachable -/

theorem Steps.head {s t u : State} {a : Action} (h : step s a = .ok t) (rest : Steps t u) :
    Steps s u := by
  induction rest with
  | refl => exact .tail a (.refl s) h
  | tail b _ hb ih => exact .tail b ih hb

theorem Steps.trans {s t u : State} (h1 : Steps s t) (h2 : Steps t u) : Steps s u := by
  induction h2 with
  | refl => exact h1
  | tail b _ hb ih => exact .tail b ih hb

theorem steps_of_replay {as : List Action} : ∀ {s s' : State}, replay s as = .ok s' → Steps s s' := by
  induction as with
  | nil => intro s s' h; cases h; exact .refl s
  | cons a rest ih =>
    intro s s' h
    simp only [replay, bind, Except.bind] at h
    split at h
    · cases h
    · exact Steps.head ‹_› (ih h)

theorem Reach.of_steps {s s' : State} (reach : Reach s) (h : Steps s s') : Reach s' := by
  induction h with
  | refl => exact reach
  | tail a _ hb ih => exact .step a ih hb

namespace Scenarios

/-- The state a story's trunk reaches (its start if the trunk is refused). -/
def Story.state (st : Story) : State :=
  match st.final with
  | .ok s => s
  | .error _ => st.start

theorem Story.final_ok (st : Story) (acc : st.trunkAccepted = true) : st.final = .ok st.state := by
  unfold Story.trunkAccepted at acc; unfold Story.state
  split at acc
  · rename_i s h; rw [h]
  · cases acc

theorem Story.reach (st : Story) (reg : st.registered = true) (acc : st.trunkAccepted = true) :
    Reach st.state :=
  Reach.of_steps (Reach.initial _ _ _ _ _ _ _ _ _ reg) (steps_of_replay (st.final_ok acc))

end Scenarios

/-! ## The claim fields of a step that is not about the claim -/

/-- The actions that read or write the suspension claim and the checkpoint. -/
def Action.claimy : Action → Bool
  | .advance .. | .suspend .. | .refute .. | .settle _ | .lift _ => true
  | _ => false

structure Quiet (s s' : State) : Prop where
  claim : s'.claim = s.claim
  stakeHeld : s'.stakeHeld = s.stakeHeld
  suspended : s'.suspended = s.suspended
  settled : s'.settled = s.settled
  checkpoint : s'.checkpoint = s.checkpoint
  slashed : s'.slashed = s.slashed
  payouts : s'.payouts = s.payouts
  faultBound : s'.faultBound = s.faultBound
  window : s'.window = s.window
  bond : s'.bond = s.bond
  willing : s'.willing = s.willing

theorem step_quiet {s s' : State} {a : Action} (h : step s a = .ok s') (q : a.claimy = false) :
    Quiet s s' := by
  cases a <;> simp only [Action.claimy, Bool.true_eq_false] at q <;>
    simp only [step, append, bind, Except.bind, pure, Except.pure] at h <;>
    (repeat' split at h) <;>
    (first | (simp at h; done) | (injection h with h; subst h; constructor <;> rfl) | skip)

/-- `omega` after unfolding the model's `Nat` abbreviations, which it does not see through. -/
macro "nomega" : tactic => `(tactic| ((try simp only [Seq, Time, Key, Witness, Digest] at *) <;> omega))

/-! ## Reading a log that grows -/

theorem stateAt_append_lt {k l : List Event} {i : Seq} (h : i < k.length) :
    stateAt (k ++ l) i = stateAt k i := by
  simp [stateAt, List.getElem?_append_left h]

theorem stateAt_ge {k : List Event} {i : Seq} (h : k.length ≤ i) : stateAt k i = none := by
  simp [stateAt, List.getElem?_eq_none h]

theorem lt_of_stateAt_isSome {k : List Event} {i : Seq} (h : (stateAt k i).isSome) : i < k.length :=
  Nat.lt_of_not_le fun hle => by simp [stateAt_ge hle] at h

theorem stateAt_set {k : List Event} {i : Seq} {e : Event} (he : k[i]? = some e)
    (r : List (Witness × Time)) (j : Seq) :
    stateAt (k.set i { e with receipts := r }) j = stateAt k j := by
  by_cases hij : i = j
  · subst hij
    have hi : i < k.length := by
      rcases Nat.lt_or_ge i k.length with h | h
      · exact h
      · simp [List.getElem?_eq_none h] at he
    have hk : k[i] = e := by simpa [List.getElem?_eq_getElem hi] using he
    simp [stateAt, hi, hk]; rfl
  · simp [stateAt, List.getElem?_set_ne hij]

theorem nextEstablishment_eq_some {k : List Event} {cp i : Seq} :
    nextEstablishment k cp = some i ↔
      cp < i ∧ (stateAt k i).isSome ∧ ∀ j, cp < j → j < i → stateAt k j = none := by
  unfold nextEstablishment
  rw [List.find?_eq_some_iff_getElem]
  simp
  constructor
  · rintro ⟨⟨h1, h2⟩, -, h3⟩
    exact ⟨h1, h2, fun j hj hji => (h3 j hji).resolve_left (Nat.not_le.mpr hj)⟩
  · rintro ⟨h1, h2, h3⟩
    exact ⟨⟨h1, h2⟩, lt_of_stateAt_isSome h2, fun j hji =>
      (Nat.lt_or_ge cp j).elim (fun h => Or.inr (h3 j h hji)) Or.inl⟩

theorem snoc_induction {motive : List Event → Prop} (nil : motive [])
    (snoc : ∀ k e, motive k → motive (k ++ [e])) (k : List Event) : motive k := by
  have : ∀ l : List Event, motive l.reverse := by
    intro l; induction l with
    | nil => exact nil
    | cons e l ih => rw [List.reverse_cons]; exact snoc _ _ ih
  simpa using this k.reverse

theorem latestEstablishment_snoc (k : List Event) (e : Event) :
    latestEstablishment (k ++ [e]) =
      match e.keyState? with
      | some ks => some (k.length, ks)
      | none => latestEstablishment k := by
  unfold latestEstablishment
  rw [List.zipIdx_append, List.foldl_append]
  simp only [List.zipIdx_cons, List.zipIdx_nil, List.foldl_cons, List.foldl_nil, Nat.zero_add]
  cases e.keyState? <;> rfl

theorem stateAt_snoc_last (k : List Event) (e : Event) : stateAt (k ++ [e]) k.length = e.keyState? := by
  simp [stateAt]

theorem latestEstablishment_eq_some {k : List Event} {i : Seq} {ks : KeyState} :
    latestEstablishment k = some (i, ks) ↔
      stateAt k i = some ks ∧ ∀ j, i < j → j < k.length → stateAt k j = none := by
  induction k using snoc_induction generalizing i ks with
  | nil => simp [latestEstablishment, stateAt]
  | snoc k e ih =>
    rw [latestEstablishment_snoc]
    cases he : e.keyState? with
    | some ks0 =>
      simp only [Option.some.injEq, Prod.mk.injEq, List.length_append, List.length_singleton]
      constructor
      · rintro ⟨rfl, rfl⟩
        refine ⟨by rw [stateAt_snoc_last, he], fun j hj hj' => absurd hj' (by nomega)⟩
      · rintro ⟨h1, h2⟩
        rcases Nat.lt_trichotomy i k.length with hlt | heq | hgt
        · have := h2 k.length hlt (by nomega); rw [stateAt_snoc_last, he] at this; cases this
        · subst heq; rw [stateAt_snoc_last, he] at h1; cases h1; exact ⟨rfl, rfl⟩
        · rw [stateAt_ge (by simp; omega)] at h1; cases h1
    | none =>
      rw [ih]
      simp only [List.length_append, List.length_singleton]
      constructor
      · rintro ⟨h1, h2⟩
        have hi : i < k.length := lt_of_stateAt_isSome (by rw [h1]; rfl)
        refine ⟨by rw [stateAt_append_lt hi, h1], fun j hj hj' => ?_⟩
        rcases Nat.lt_or_ge j k.length with h | h
        · rw [stateAt_append_lt h]; exact h2 j hj h
        · have : j = k.length := by nomega
          subst this; rw [stateAt_snoc_last, he]
      · rintro ⟨h1, h2⟩
        have hi : i < k.length := by
          rcases Nat.lt_or_ge i k.length with h | h
          · exact h
          · rcases Nat.lt_or_ge i (k.length + 1) with h' | h'
            · have : i = k.length := by nomega
              subst this; rw [stateAt_snoc_last, he] at h1; cases h1
            · rw [stateAt_ge (by simp; omega)] at h1; cases h1
        rw [stateAt_append_lt hi] at h1
        exact ⟨h1, fun j hj hj' => by rw [← stateAt_append_lt hj' (l := [e])]; exact h2 j hj (by nomega)⟩

theorem latestEstablishment_eq_none {k : List Event} :
    latestEstablishment k = none ↔ ∀ j, j < k.length → stateAt k j = none := by
  induction k using snoc_induction with
  | nil => simp [latestEstablishment]
  | snoc k e ih =>
    rw [latestEstablishment_snoc]
    cases he : e.keyState? with
    | some ks0 =>
      simp only [reduceCtorEq, false_iff, List.length_append, List.length_singleton]
      intro h; have := h k.length (by nomega); rw [stateAt_snoc_last, he] at this; cases this
    | none =>
      rw [ih]; simp only [List.length_append, List.length_singleton]
      constructor
      · intro h j hj
        rcases Nat.lt_or_ge j k.length with h' | h'
        · rw [stateAt_append_lt h']; exact h j h'
        · have : j = k.length := by nomega
          subst this; rw [stateAt_snoc_last, he]
      · intro h j hj; rw [← stateAt_append_lt hj (l := [e])]; exact h j (by nomega)

/-- A later log keeps every event of an earlier one, with the same digest, instant and body,
and at least its receipts. -/
def Grows (k k' : List Event) : Prop :=
  k.length ≤ k'.length ∧ ∀ (j : Nat) (e : Event), k[j]? = some e → ∃ e' : Event, k'[j]? = some e' ∧ e'.said = e.said ∧
    e'.madeAt = e.madeAt ∧ e'.body = e.body ∧ ∀ x ∈ e.receipts, x ∈ e'.receipts

theorem Grows.refl (k : List Event) : Grows k k :=
  ⟨Nat.le_refl _, fun _ e h => ⟨e, h, rfl, rfl, rfl, fun _ hx => hx⟩⟩

theorem Grows.trans {k k' k'' : List Event} (g1 : Grows k k') (g2 : Grows k' k'') : Grows k k'' := by
  refine ⟨Nat.le_trans g1.1 g2.1, fun j e h => ?_⟩
  obtain ⟨e', h', s1, m1, b1, r1⟩ := g1.2 j e h
  obtain ⟨e'', h'', s2, m2, b2, r2⟩ := g2.2 j e' h'
  exact ⟨e'', h'', s2.trans s1, m2.trans m1, b2.trans b1, fun x hx => r2 x (r1 x hx)⟩

theorem Grows.snoc (k : List Event) (e : Event) : Grows k (k ++ [e]) := by
  refine ⟨by simp, fun j e' h => ⟨e', ?_, rfl, rfl, rfl, fun _ hx => hx⟩⟩
  have hj : j < k.length := by
    rcases Nat.lt_or_ge j k.length with h' | h'
    · exact h'
    · simp [List.getElem?_eq_none h'] at h
  rw [List.getElem?_append_left hj, h]

theorem Grows.set {k : List Event} {i : Seq} {e : Event} (he : k[i]? = some e)
    (r : List (Witness × Time)) : Grows k (k.set i { e with receipts := e.receipts ++ r }) := by
  refine ⟨by simp, fun j e' h => ?_⟩
  by_cases hij : i = j
  · subst hij
    have hi : i < k.length := by
      rcases Nat.lt_or_ge i k.length with h' | h'
      · exact h'
      · simp [List.getElem?_eq_none h'] at he
    rw [he] at h; cases h
    exact ⟨{ e with receipts := e.receipts ++ r }, by simp [hi], rfl, rfl, rfl,
      fun x hx => List.mem_append_left _ hx⟩
  · exact ⟨e', by rw [List.getElem?_set_ne hij, h], rfl, rfl, rfl, fun _ hx => hx⟩

theorem Grows.stateAt {k k' : List Event} (g : Grows k k') {i : Seq} {ks : KeyState}
    (h : stateAt k i = some ks) : stateAt k' i = some ks := by
  unfold CardanoKeri.Freshness.stateAt at h ⊢
  cases he : k[i]? with
  | none => rw [he] at h; cases h
  | some e =>
    obtain ⟨e', h', -, -, b, -⟩ := g.2 i e he
    rw [he] at h; rw [h']; simpa [Event.keyState?, b] using h

theorem Grows.isSome {k k' : List Event} (g : Grows k k') {i : Seq}
    (h : (CardanoKeri.Freshness.stateAt k i).isSome) : (CardanoKeri.Freshness.stateAt k' i).isSome := by
  cases hs : CardanoKeri.Freshness.stateAt k i with
  | none => rw [hs] at h; cases h
  | some ks => rw [g.stateAt hs]; rfl

theorem Grows.stateAt_lt {k k' : List Event} (g : Grows k k') {i : Seq} (hi : i < k.length) :
    CardanoKeri.Freshness.stateAt k' i = CardanoKeri.Freshness.stateAt k i := by
  obtain ⟨e', h', -, -, b, -⟩ := g.2 i _ (List.getElem?_eq_getElem hi)
  simp [CardanoKeri.Freshness.stateAt, h', Event.keyState?, b, List.getElem?_eq_getElem hi]

theorem Grows.nextEst {k k' : List Event} (g : Grows k k') {cp i : Seq}
    (h : nextEstablishment k cp = some i) : nextEstablishment k' cp = some i := by
  rw [nextEstablishment_eq_some] at h ⊢
  obtain ⟨h1, h2, h3⟩ := h
  have hi := lt_of_stateAt_isSome h2
  exact ⟨h1, g.isSome h2, fun j hj hji => by rw [g.stateAt_lt (Nat.lt_trans hji hi)]; exact h3 j hj hji⟩

theorem step_grows {s s' : State} {a : Action} (h : step s a = .ok s') : Grows s.kel s'.kel := by
  cases a <;> simp only [step, append, bind, Except.bind, pure, Except.pure] at h <;>
    (repeat' split at h) <;>
    (first | (simp at h; done) | (injection h with h; subst h; first | exact Grows.refl _ | exact Grows.snoc _ _ | exact Grows.set ‹_› _) | skip)

theorem steps_grows {s s' : State} (h : Steps s s') : Grows s.kel s'.kel := by
  induction h with
  | refl => exact Grows.refl _
  | tail a _ hb ih => exact ih.trans (step_grows hb)

/-! ## The claim invariant -/

structure ClaimInv (s : State) : Prop where
  stake : s.stakeHeld = (s.claim.map (·.bond)).getD 0
  alive : ∀ c, s.claim = some c → s.suspended = false
  settledIff : s.suspended = s.settled.isSome
  next : ∀ c, s.claim = some c → nextEstablishment s.kel s.checkpoint = some c.rotation ∧
    ∃ ks ks', s.checkpointState = some ks ∧ stateAt s.kel c.rotation = some ks' ∧ ks'.key = ks.next
  after : ∀ j, s.settled = some j → s.checkpoint < j ∧ (stateAt s.kel j).isSome
  cpEst : (stateAt s.kel s.checkpoint).isSome

theorem claimInv_step {s s' : State} {a : Action} (I : ClaimInv s) (h : step s a = .ok s') :
    ClaimInv s' := by
  have g := step_grows h
  by_cases hq : a.claimy = false
  · have q := step_quiet h hq
    refine ⟨?_, ?_, ?_, ?_, ?_, ?_⟩
    · rw [q.stakeHeld, q.claim]; exact I.stake
    · intro c hc; rw [q.suspended]; exact I.alive c (q.claim ▸ hc)
    · rw [q.suspended, q.settled]; exact I.settledIff
    · intro c hc
      obtain ⟨h1, ks, ks', h2, h3, h4⟩ := I.next c (q.claim ▸ hc)
      unfold State.checkpointState at h2 ⊢
      rw [q.checkpoint]; exact ⟨g.nextEst h1, ks, ks', g.stateAt h2, g.stateAt h3, h4⟩
    · intro j hj; obtain ⟨h1, h2⟩ := I.after j (q.settled ▸ hj)
      rw [q.checkpoint]; exact ⟨h1, g.isSome h2⟩
    · rw [q.checkpoint]; exact g.isSome I.cpEst
  · cases a with
    | advance p to =>
      obtain ⟨-, hs, -, hto, -, -, rfl⟩ := Inv.advance_ok_iff.mp h
      have hn : s.settled = none := by
        have h0 := I.settledIff; rw [hs] at h0
        cases hset : s.settled with
        | none => rfl
        | some j => rw [hset] at h0; simp at h0
      exact ⟨rfl, (fun c hc => by simp at hc), I.settledIff, (fun c hc => by simp at hc),
        (fun j hj => by simp [hn] at hj), hto⟩
    | suspend p i =>
      obtain ⟨-, hs, -, hn, hk, -, rfl⟩ := Inv.suspend_ok_iff.mp h
      exact ⟨rfl, fun _ _ => hs, I.settledIff, (fun c hc => by cases hc; exact ⟨hn, hk⟩), I.after,
        I.cpEst⟩
    | refute p i =>
      obtain ⟨-, c, hc, rfl, -, -, rfl⟩ := Inv.refute_ok_iff.mp h
      have hs := I.alive c hc
      have hn : s.settled = none := by
        have h0 := I.settledIff; rw [hs] at h0
        cases hset : s.settled with
        | none => rfl
        | some j => rw [hset] at h0; simp at h0
      obtain ⟨h1, ks, ks', -, h3, -⟩ := I.next c hc
      exact ⟨rfl, (fun c hc => by simp at hc), I.settledIff, (fun c hc => by simp at hc),
        (fun j hj => by simp [hn] at hj), by simp [h3]⟩
    | settle p =>
      obtain ⟨-, c, hc, -, rfl⟩ := Inv.settle_ok_iff.mp h
      obtain ⟨h1, -⟩ := I.next c hc
      obtain ⟨h1, h2, -⟩ := nextEstablishment_eq_some.mp h1
      exact ⟨rfl, (fun c hc => by simp at hc), rfl, (fun c hc => by simp at hc),
        (fun j hj => by cases hj; exact ⟨h1, h2⟩), I.cpEst⟩
    | lift p =>
      obtain ⟨-, hs, i, hi, -, -, rfl⟩ := Inv.lift_ok_iff.mp h
      have hc : s.claim = none := by
        cases hcl : s.claim with
        | none => rfl
        | some c => have := I.alive c hcl; simp_all
      obtain ⟨-, h2⟩ := I.after i hi
      exact ⟨by simp [I.stake, hc], (fun c h' => by simp [hc] at h'), rfl,
        (fun c h' => by simp [hc] at h'), (fun j hj => by simp at hj), h2⟩
    | _ => simp [Action.claimy] at hq

theorem claimInv_initial (said : Digest) (inception : KeyState) (receipts : List Witness)
    (faultBound window bond freezeBond : Nat) (willing witnessesPublic : Bool) :
    ClaimInv (initial said inception receipts faultBound window bond freezeBond willing
      witnessesPublic) :=
  ⟨rfl, (fun c hc => by simp [initial] at hc), rfl, (fun c hc => by simp [initial] at hc),
    (fun j hj => by simp [initial] at hj), rfl⟩

theorem reach_claimInv {s : State} (reach : Reach s) : ClaimInv s := by
  induction reach with
  | initial => exact claimInv_initial ..
  | step a _ h ih => exact claimInv_step ih h


theorem nextEst_le {k : List Event} {cp i to : Seq} (h : nextEstablishment k cp = some i)
    (hlt : cp < to) (hto : (stateAt k to).isSome) : i ≤ to := by
  obtain ⟨-, -, hbet⟩ := nextEstablishment_eq_some.mp h
  exact Nat.not_lt.mp fun h' => by simp [hbet to hlt h'] at hto

theorem jointAt_of_confirmed {k : List Event} {fb cp to j : Seq}
    (hj : jointlyConfirmed k fb cp to = true) (hcp : cp < j) (hjt : j ≤ to)
    (hs : (stateAt k j).isSome) : jointAt k fb j = true := by
  unfold jointlyConfirmed at hj
  have := List.all_eq_true.mp hj j (List.mem_range.mpr (Nat.lt_succ_of_le hjt))
  simpa [hcp, hs] using this

theorem checkpoint_mono {t u : State} {a : Action} (I : ClaimInv t) (h : step t a = .ok u) :
    t.checkpoint ≤ u.checkpoint := by
  by_cases hq : a.claimy = false
  · exact Nat.le_of_eq (step_quiet h hq).checkpoint.symm
  · cases a with
    | advance p to => obtain ⟨-, -, hlt, -, -, -, rfl⟩ := Inv.advance_ok_iff.mp h; exact Nat.le_of_lt hlt
    | suspend p i => obtain ⟨-, -, -, -, -, -, rfl⟩ := Inv.suspend_ok_iff.mp h; exact Nat.le_refl _
    | refute p i =>
      obtain ⟨-, c, hc, rfl, -, -, rfl⟩ := Inv.refute_ok_iff.mp h
      exact Nat.le_of_lt (nextEstablishment_eq_some.mp (I.next c hc).1).1
    | settle p => obtain ⟨-, c, -, -, rfl⟩ := Inv.settle_ok_iff.mp h; exact Nat.le_refl _
    | lift p =>
      obtain ⟨-, -, i, hi, -, -, rfl⟩ := Inv.lift_ok_iff.mp h; exact Nat.le_of_lt (I.after i hi).1
    | _ => simp [Action.claimy] at hq

theorem settled_step {t u : State} {a : Action} (I : ClaimInv t) (h : step t a = .ok u) {j : Seq}
    (hj : u.settled = some j) : t.settled = some j ∨ t.checkpoint < j := by
  by_cases hq : a.claimy = false
  · exact Or.inl ((step_quiet h hq).settled ▸ hj)
  · cases a with
    | advance p to => obtain ⟨-, -, -, -, -, -, rfl⟩ := Inv.advance_ok_iff.mp h; exact Or.inl hj
    | suspend p i => obtain ⟨-, -, -, -, -, -, rfl⟩ := Inv.suspend_ok_iff.mp h; exact Or.inl hj
    | refute p i => obtain ⟨-, c, -, -, -, -, rfl⟩ := Inv.refute_ok_iff.mp h; exact Or.inl hj
    | settle p =>
      obtain ⟨-, c, hc, -, rfl⟩ := Inv.settle_ok_iff.mp h
      cases hj; exact Or.inr (nextEstablishment_eq_some.mp (I.next c hc).1).1
    | lift p => obtain ⟨-, -, i, -, -, -, rfl⟩ := Inv.lift_ok_iff.mp h; simp at hj
    | _ => simp [Action.claimy] at hq

/-- Past `i`, the checkpoint stays at or past `i` and no suspension names `i` or earlier. -/
theorem past_stays_past {s s' : State} (reach : Reach s) (h : Steps s s') {i : Seq}
    (hcp : i ≤ s.checkpoint) (hset : ∀ j, s.settled = some j → i < j) :
    i ≤ s'.checkpoint ∧ ∀ j, s'.settled = some j → i < j := by
  induction h with
  | refl => exact ⟨hcp, hset⟩
  | tail a hst hb ih =>
    have I := reach_claimInv (Reach.of_steps reach hst)
    obtain ⟨ih1, ih2⟩ := ih
    refine ⟨Nat.le_trans ih1 (checkpoint_mono I hb), fun j hj => ?_⟩
    rcases settled_step I hb hj with h' | h'
    · exact ih2 j h'
    · exact Nat.lt_of_le_of_lt ih1 h'


def Action.consumes : Action → Bool
  | .spend .. | .consume .. => true
  | _ => false

/-- What every step keeps or only extends. -/
structure Mono (a : Action) (s s' : State) : Prop where
  willing : s'.willing = s.willing
  leaked : ∀ k ∈ s.leaked, k ∈ s'.leaked
  compromised : ∀ w ∈ s.compromised, w ∈ s'.compromised
  replies : ∀ h ∈ s.replies, h ∈ s'.replies
  now : s.now ≤ s'.now
  accepted : a.consumes = false → s'.accepted = s.accepted
  acceptedPrefix : ∀ x ∈ s.accepted, x ∈ s'.accepted

theorem step_mono {s s' : State} {a : Action} (h : step s a = .ok s') : Mono a s s' := by
  cases a <;> simp only [step, append, bind, Except.bind, pure, Except.pure] at h <;>
    (repeat' split at h) <;>
    (first | (simp at h; done) | (injection h with h; subst h; exact ⟨rfl, (fun _ hx => by simp [hx]), (fun _ hx => by simp [hx]), (fun _ hx => by simp [hx]), by simp, by simp [Action.consumes], (fun _ hx => by simp [hx])⟩) | skip)

/-- Every recorded spend was signed by the willing controller or by the attacker with a leaked key. -/
theorem reach_keys {s : State} (reach : Reach s) :
    ∀ acc ∈ s.accepted, ∀ p k, acc.use = .keys p k →
      (p = .controller ∧ s.willing = true) ∨ (p = .attacker ∧ k ∈ s.leaked) := by
  induction reach with
  | initial => intro acc hacc; simp [initial] at hacc
  | @step t u a _ h ih =>
    have M := step_mono h
    have old : ∀ acc ∈ t.accepted, ∀ p k, acc.use = .keys p k →
        (p = .controller ∧ u.willing = true) ∨ (p = .attacker ∧ k ∈ u.leaked) := by
      intro acc hacc p k hu
      rcases ih acc hacc p k hu with ⟨h1, h2⟩ | ⟨h1, h2⟩
      · exact Or.inl ⟨h1, M.willing.trans h2⟩
      · exact Or.inr ⟨h1, M.leaked k h2⟩
    intro acc hacc p k hu
    cases hc : a.consumes
    · rw [M.accepted hc] at hacc; exact old acc hacc p k hu
    · cases a with
      | spend c p' k' u' att =>
        obtain ⟨-, -, -, hsign, -, -, hu'⟩ := Inv.spend_ok_iff.mp h
        subst hu'
        simp only [List.mem_append, List.mem_singleton] at hacc
        rcases hacc with hacc | rfl
        · exact old acc hacc p k hu
        · simp only [Use.keys.injEq] at hu; obtain ⟨rfl, rfl⟩ := hu
          cases p' <;> simp_all [canSign]
      | consume c p' view q u' att =>
        obtain ⟨-, -, -, -, -, -, -, -, -, hu'⟩ := Inv.consume_ok_iff.mp h
        subst hu'
        simp only [List.mem_append, List.mem_singleton] at hacc
        rcases hacc with hacc | rfl
        · exact old acc hacc p k hu
        · cases hu
      | _ => simp [Action.consumes] at hc


theorem Except.toBool_congr {ε α : Type} {x y : Except ε α}
    (h : (∃ v, x = .ok v) ↔ (∃ v, y = .ok v)) : x.toBool = y.toBool := by
  cases x <;> cases y <;> simp_all [Except.toBool]

theorem fresh_holders (s : State) (f : Token → Party) (c : Consumer) (u : Time)
    (a : Option Attestation) (l : Attestation → Bool) :
    fresh { s with tokens := s.tokens.map fun t => { t with holder := f t } } c u a l = fresh s c u a l := by
  unfold fresh; simp [List.any_map, Function.comp_def, State.checkpointState]


theorem reach_kel0 {s : State} (reach : Reach s) : (stateAt s.kel 0).isSome := by
  induction reach with
  | initial => rfl
  | step a _ h ih => exact (step_grows h).isSome ih

theorem factsOf_isSome {l : List Event} (h : (stateAt l 0).isSome) : ∃ f, factsOf l = some f := by
  have hlen := lt_of_stateAt_isSome h
  cases hl : latestEstablishment l with
  | none =>
    have := latestEstablishment_eq_none.mp hl 0 hlen
    simp [this] at h
  | some x =>
    cases hg : l.getLast? with
    | none => simp [List.getLast?_eq_none_iff] at hg; simp [hg] at hlen
    | some last =>
      exact ⟨{ s := l.length - 1, d := last.said, ee := x.1, k := x.2.key, n := x.2.next, b := x.2.witnesses, bt := x.2.threshold }, by simp [factsOf, hl, hg, bind, Option.bind, pure]⟩

theorem stateAt_take_zero {l : List Event} {n : Nat} (hn : 0 < n) : stateAt (l.take n) 0 = stateAt l 0 := by
  simp [stateAt, hn]


theorem stateAt_take_lt {l : List Event} {n j : Nat} (h : j < n) : stateAt (l.take n) j = stateAt l j := by
  simp [stateAt, h]

theorem countP_not_add {α : Type} (p : α → Bool) (l : List α) :
    l.countP (fun x => !p x) + l.countP p = l.length := by
  induction l with
  | nil => rfl
  | cons x xs ih => cases hp : p x <;> simp [hp] <;> omega

/-- The key state before the next establishment event after `cp` is the one at `cp`. -/
theorem latest_before_next {k : List Event} {cp i : Seq} {ks : KeyState} (hks : stateAt k cp = some ks)
    (next : nextEstablishment k cp = some i) : latestEstablishment (k.take i) = some (cp, ks) := by
  obtain ⟨hcpi, -, hbet⟩ := nextEstablishment_eq_some.mp next
  refine latestEstablishment_eq_some.mpr ⟨by rw [stateAt_take_lt hcpi, hks], fun j hj hj' => ?_⟩
  have hji : j < i := Nat.lt_of_lt_of_le hj' (by simp [Nat.min_le_left])
  rw [stateAt_take_lt hji]; exact hbet j hj hji


theorem nextEst_congr {k k' : List Event} (h : ∀ j, stateAt k' j = stateAt k j) (cp : Seq) :
    nextEstablishment k' cp = nextEstablishment k cp := by
  cases hn : nextEstablishment k cp with
  | some i =>
    rw [nextEstablishment_eq_some] at hn ⊢
    obtain ⟨h1, h2, h3⟩ := hn
    exact ⟨h1, by rw [h]; exact h2, fun j hj hji => by rw [h]; exact h3 j hj hji⟩
  | none =>
    cases hn' : nextEstablishment k' cp with
    | none => rfl
    | some i =>
      rw [nextEstablishment_eq_some] at hn'
      obtain ⟨h1, h2, h3⟩ := hn'
      have : nextEstablishment k cp = some i :=
        nextEstablishment_eq_some.mpr ⟨h1, by rw [← h]; exact h2, fun j hj hji => by rw [← h]; exact h3 j hj hji⟩
      rw [hn] at this; cases this

/-- Every establishment event's key is the next key the one before it committed. -/
def KeyChain (k : List Event) : Prop :=
  ∀ cp i ks ks', stateAt k cp = some ks → nextEstablishment k cp = some i → stateAt k i = some ks' →
    ks'.key = ks.next

theorem KeyChain.congr {k k' : List Event} (h : ∀ j, stateAt k' j = stateAt k j) (kc : KeyChain k) :
    KeyChain k' := by
  intro cp i ks ks' h1 h2 h3
  rw [h] at h1 h3; rw [nextEst_congr h] at h2
  exact kc cp i ks ks' h1 h2 h3

theorem stateAt_snoc_interaction (k : List Event) (e : Event) (he : e.keyState? = none) (j : Seq) :
    stateAt (k ++ [e]) j = stateAt k j := by
  rcases Nat.lt_trichotomy j k.length with h | rfl | h
  · exact stateAt_append_lt h
  · rw [stateAt_snoc_last, he, stateAt_ge (Nat.le_refl _)]
  · rw [stateAt_ge (by simp; nomega), stateAt_ge (Nat.le_of_lt h)]

theorem KeyChain.snoc_rotation {k : List Event} {iL : Seq} {L : KeyState} (kc : KeyChain k)
    (hL : latestEstablishment k = some (iL, L)) (e : Event) (ks : KeyState)
    (he : e.keyState? = some ks) (hkey : ks.key = L.next) : KeyChain (k ++ [e]) := by
  intro cp i c c' h1 h2 h3
  obtain ⟨hcpi, hi, hbet⟩ := nextEstablishment_eq_some.mp h2
  have hilen : i < k.length + 1 := by have := lt_of_stateAt_isSome hi; simpa using this
  have hcp : cp < k.length := Nat.lt_of_lt_of_le hcpi (Nat.le_of_lt_succ hilen)
  rw [stateAt_append_lt hcp] at h1
  rcases Nat.lt_or_ge i k.length with hik | hik
  · rw [stateAt_append_lt hik] at h3
    refine kc cp i c c' h1 (nextEstablishment_eq_some.mpr ⟨hcpi, by rw [h3]; rfl, fun j hj hji => ?_⟩) h3
    rw [← stateAt_append_lt (Nat.lt_trans hji hik) (l := [e])]; exact hbet j hj hji
  · have hieq : i = k.length := Nat.le_antisymm (Nat.le_of_lt_succ hilen) hik
    subst hieq
    rw [stateAt_snoc_last, he] at h3; cases h3
    have hlat : latestEstablishment k = some (cp, c) := latestEstablishment_eq_some.mpr
      ⟨h1, fun j hj hj' => by rw [← stateAt_append_lt hj' (l := [e])]; exact hbet j hj hj'⟩
    rw [hL] at hlat; cases hlat; exact hkey

theorem step_keyChain {s s' : State} {a : Action} (h : step s a = .ok s') (kc : KeyChain s.kel) :
    KeyChain s'.kel := by
  cases a with
  | rotate said next ws bt rs =>
    obtain ⟨i, L, hL, -, -, rfl⟩ := Inv.rotate_ok_iff.mp h
    exact kc.snoc_rotation hL _ _ rfl rfl
  | interact said seals rs =>
    obtain ⟨i, L, hL, -, -, rfl⟩ := Inv.interact_ok_iff.mp h
    exact kc.congr (stateAt_snoc_interaction _ _ rfl)
  | receipt i ws =>
    obtain ⟨e, he, -, -, -, rfl⟩ := Inv.receipt_ok_iff.mp h
    exact kc.congr (stateAt_set he _)
  | _ =>
    simp only [step, bind, Except.bind, pure, Except.pure] at h
    repeat' split at h
    all_goals (first | (simp at h; done) | (injection h with h; subst h; exact kc) | skip)

theorem reach_keyChain {s : State} (reach : Reach s) : KeyChain s.kel := by
  induction reach with
  | initial =>
    intro cp i ks ks' h1 h2 h3
    obtain ⟨hcpi, hi, -⟩ := nextEstablishment_eq_some.mp h2
    have := lt_of_stateAt_isSome hi; simp [initial] at this; nomega
  | step a _ h ih => exact step_keyChain h ih

/-- The trace prefix of the unbounded-drag witness: an unwilling controller with private
witnesses issues credential 7, revokes it, and its agent serves only the issuing prefix. -/
def dragTrace : List Action :=
  [.interact 301 [.issue 7] [1, 2, 3], .interact 302 [.revoke 7] [1, 2, 3], .serve 2]

def dragStart : State := initial 300 ⟨30, 31, [1, 2, 3], 2⟩ [1, 2, 3] 0 10 5 50 false false

def dragPrefix : State :=
  match replay dragStart dragTrace with
  | .ok x => x
  | .error _ => dragStart

theorem dragPrefix_replay : replay dragStart dragTrace = .ok dragPrefix := by
  have hb : (replay dragStart dragTrace).toBool = true := by decide
  unfold dragPrefix
  cases hr : replay dragStart dragTrace with
  | error e => rw [hr] at hb; cases hb
  | ok x => rfl

theorem dragPrefix_reach : Reach dragPrefix :=
  Reach.of_steps (Reach.initial 300 ⟨30, 31, [1, 2, 3], 2⟩ [1, 2, 3] 0 10 5 50 false false (by decide))
    (steps_of_replay dragPrefix_replay)


theorem anchors_congr : ∀ {l l' : List Event}, l.map Event.body = l'.map Event.body → anchors l = anchors l'
  | [], [], _ => rfl
  | [], _ :: _, h => by simp at h
  | _ :: _, [], h => by simp at h
  | e :: l, e' :: l', h => by
    simp only [List.map_cons, List.cons.injEq] at h
    have ih := anchors_congr h.2
    simp only [anchors, List.flatMap_cons] at ih ⊢
    rw [ih, show e.seals = e'.seals by simp [Event.seals, h.1]]

theorem Grows.take_bodies {k k' : List Event} (g : Grows k k') {n : Nat} (hn : n ≤ k.length) :
    (k'.take n).map Event.body = (k.take n).map Event.body := by
  apply List.ext_getElem
  · have := g.1; simp; nomega
  · intro j h1 h2
    simp only [List.getElem_map, List.getElem_take]
    have hj : j < k.length := by simp at h2; nomega
    obtain ⟨e', h', -, -, b, -⟩ := g.2 j _ (List.getElem?_eq_getElem hj)
    rw [List.getElem?_eq_some_iff] at h'
    obtain ⟨_, h'⟩ := h'
    rw [h', b]

theorem Query.holds_grows {k k' : List Event} (g : Grows k k') {n : Nat} (hn : n ≤ k.length)
    (q : Query) : q.holds (k'.take n) = q.holds (k.take n) := by
  cases q <;> simp [Query.holds, anchors_congr (g.take_bodies hn)]

theorem reach_anchors {s : State} (reach : Reach s) :
    ∀ acc ∈ s.accepted, ∀ p view q, acc.use = .anchor p view q →
      view < s.kel.length ∧ acc.checkpoint ≤ view ∧ q.holds (s.kel.take (view + 1)) = true := by
  induction reach with
  | initial => intro acc hacc; simp [initial] at hacc
  | @step t u a _ h ih =>
    have M := step_mono h
    have g := step_grows h
    have old : ∀ acc ∈ t.accepted, ∀ p view q, acc.use = .anchor p view q →
        view < u.kel.length ∧ acc.checkpoint ≤ view ∧ q.holds (u.kel.take (view + 1)) = true := by
      intro acc hacc p view q hu
      obtain ⟨h1, h2, h3⟩ := ih acc hacc p view q hu
      exact ⟨Nat.lt_of_lt_of_le h1 g.1, h2, by rw [Query.holds_grows g h1]; exact h3⟩
    intro acc hacc p view q hu
    cases hc : a.consumes
    · rw [M.accepted hc] at hacc; exact old acc hacc p view q hu
    · cases a with
      | spend c p' k' u' att =>
        obtain ⟨-, -, -, -, -, -, hu'⟩ := Inv.spend_ok_iff.mp h
        subst hu'
        simp only [List.mem_append, List.mem_singleton] at hacc
        rcases hacc with hacc | rfl
        · exact old acc hacc p view q hu
        · cases hu
      | consume c p' view' q' u' att =>
        obtain ⟨-, -, -, h1, h2, -, -, h3, -, hu'⟩ := Inv.consume_ok_iff.mp h
        subst hu'
        simp only [List.mem_append, List.mem_singleton] at hacc
        rcases hacc with hacc | rfl
        · exact old acc hacc p view q hu
        · simp only [Use.anchor.injEq] at hu; obtain ⟨rfl, rfl, rfl⟩ := hu
          exact ⟨h1, h2, h3⟩
      | _ => simp [Action.consumes] at hc


theorem find_map_pair (ws : List Witness) (g : Witness → Nat) (rest : List (Witness × Nat)) (w : Witness) :
    (ws.map (fun x => (x, g x)) ++ rest).find? (·.1 == w) =
      if ws.contains w then some (w, g w) else rest.find? (·.1 == w) := by
  induction ws with
  | nil => simp
  | cons x xs ih =>
    simp only [List.map_cons, List.cons_append, List.find?_cons, List.contains_cons]
    cases hxw : (x == w)
    · have hwx : (w == x) = false := by
        cases h : (w == x)
        · rfl
        · have : w = x := by simpa using h
          subst this; simp at hxw
      simp only [hwx, Bool.false_or]; exact ih
    · have : x = w := by simpa using hxw
      subst this; simp

theorem find_filter_not (seen : List (Witness × Nat)) (ws : List Witness) (w : Witness)
    (hw : ws.contains w = false) :
    (seen.filter (fun p => !ws.contains p.1)).find? (·.1 == w) = seen.find? (·.1 == w) := by
  induction seen with
  | nil => rfl
  | cons p ps ih =>
    rw [List.filter_cons]
    cases hcont : ws.contains p.1
    · simp only [Bool.not_false, ↓reduceIte, List.find?_cons, ih]
    · have hne : (p.1 == w) = false := by
        cases h : (p.1 == w)
        · rfl
        · have : p.1 = w := by simpa using h
          rw [this] at hcont; rw [hcont] at hw; cases hw
      simp only [Bool.not_true, Bool.false_eq_true, ↓reduceIte, List.find?_cons, hne]; exact ih

theorem seenBy_receive (seen : List (Witness × Nat)) (ws : List Witness) (n : Nat) (w : Witness) :
    seenBy (receive seen ws n) w = if ws.contains w then max n (seenBy seen w) else seenBy seen w := by
  unfold receive
  show (((ws.map (fun x => (x, max n (seenBy seen x))) ++ seen.filter (fun p => !ws.contains p.1)).find?
    (·.1 == w)).map (·.2)).getD 0 = _
  rw [find_map_pair]
  split
  · rfl
  · rename_i h; rw [find_filter_not seen ws w (by simpa using h)]; rfl

/-- A step leaves the log and the witness views alone, appends one event, or adds late receipts. -/
theorem step_kel_cases {s s' : State} {a : Action} (h : step s a = .ok s') :
    (s'.kel = s.kel ∧ s'.seen = s.seen ∧ s.now ≤ s'.now) ∨
    (∃ said body rs, s'.kel = s.kel ++ [⟨said, s.now + 1, body, rs.map (·, s.now + 1)⟩] ∧
      s'.seen = receive s.seen rs (s.kel.length + 1) ∧ s'.now = s.now + 1) ∨
    (∃ i e ws, s.kel[i]? = some e ∧
      s'.kel = s.kel.set i { e with receipts := e.receipts ++ ws.map (·, s.now + 1) } ∧
      s'.seen = receive s.seen ws (i + 1) ∧ s'.now = s.now + 1) := by
  cases a with
  | rotate said next ws bt rs =>
    obtain ⟨i, L, -, -, -, rfl⟩ := Inv.rotate_ok_iff.mp h
    exact Or.inr (Or.inl ⟨_, _, _, rfl, rfl, rfl⟩)
  | interact said seals rs =>
    obtain ⟨i, L, -, -, -, rfl⟩ := Inv.interact_ok_iff.mp h
    exact Or.inr (Or.inl ⟨_, _, _, rfl, rfl, rfl⟩)
  | receipt i ws =>
    obtain ⟨e, he, -, -, -, rfl⟩ := Inv.receipt_ok_iff.mp h
    exact Or.inr (Or.inr ⟨i, e, ws, he, rfl, rfl, rfl⟩)
  | _ =>
    simp only [step, bind, Except.bind, pure, Except.pure] at h
    repeat' split at h
    all_goals (first | (simp at h; done) | (injection h with h; subst h; exact Or.inl ⟨rfl, rfl, by simp⟩) | skip)

theorem seenBy_receive_ge (seen : List (Witness × Nat)) (ws : List Witness) (n : Nat) (w : Witness) :
    seenBy seen w ≤ seenBy (receive seen ws n) w := by
  rw [seenBy_receive]; split <;> first | exact Nat.le_max_right _ _ | exact Nat.le_refl _

theorem seenBy_receive_mem {seen : List (Witness × Nat)} {ws : List Witness} {n : Nat} {w : Witness}
    (hw : w ∈ ws) : n ≤ seenBy (receive seen ws n) w := by
  rw [seenBy_receive, if_pos (List.contains_iff_mem.mpr hw)]; exact Nat.le_max_left _ _

structure SeenInv (s : State) : Prop where
  le : ∀ w, seenBy s.seen w ≤ s.kel.length
  last : ∀ w, 0 < seenBy s.seen w → ∃ e t, s.kel[seenBy s.seen w - 1]? = some e ∧ (w, t) ∈ e.receipts ∧
    t ≤ s.now
  below : ∀ i e w t, s.kel[i]? = some e → (w, t) ∈ e.receipts → i < seenBy s.seen w ∧ t ≤ s.now

theorem lt_of_getElem?_some {α : Type} {l : List α} {i : Nat} {x : α} (h : l[i]? = some x) : i < l.length :=
  (List.getElem?_eq_some_iff.mp h).1

theorem seenInv_step {s s' : State} {a : Action} (I : SeenInv s) (h : step s a = .ok s') : SeenInv s' := by
  rcases step_kel_cases h with ⟨hk, hs, hn⟩ | ⟨said, body, rs, hk, hs, hn⟩ | ⟨i, e, ws, he, hk, hs, hn⟩
  · refine ⟨fun w => by rw [hk, hs]; exact I.le w, fun w hw => ?_, fun i e w t h1 h2 => ?_⟩
    · rw [hs] at hw ⊢
      obtain ⟨e, t, h1, h2, h3⟩ := I.last w hw
      exact ⟨e, t, by rw [hk]; exact h1, h2, Nat.le_trans h3 hn⟩
    · rw [hk] at h1
      obtain ⟨a1, a2⟩ := I.below i e w t h1 h2
      exact ⟨by rw [hs]; exact a1, Nat.le_trans a2 hn⟩
  · refine ⟨fun w => ?_, fun w hw => ?_, fun j e' w t h1 h2 => ?_⟩
    · rw [hk, hs, seenBy_receive]; simp only [List.length_append, List.length_singleton]
      split
      · exact Nat.max_le.mpr ⟨Nat.le_refl _, Nat.le_succ_of_le (I.le w)⟩
      · exact Nat.le_succ_of_le (I.le w)
    · rw [hs, seenBy_receive] at hw ⊢
      by_cases hc : rs.contains w = true
      · rw [if_pos hc] at hw ⊢
        rw [Nat.max_eq_left (Nat.le_succ_of_le (I.le w)), hk, hn]
        refine ⟨⟨said, s.now + 1, body, rs.map (·, s.now + 1)⟩, s.now + 1, by simp, ?_, Nat.le_refl _⟩
        simpa using List.contains_iff_mem.mp hc
      · rw [if_neg hc] at hw ⊢
        obtain ⟨e, t, h1, h2, h3⟩ := I.last w hw
        refine ⟨e, t, ?_, h2, by rw [hn]; exact Nat.le_succ_of_le h3⟩
        rw [hk, List.getElem?_append_left (by have := I.le w; nomega)]; exact h1
    · rw [hk] at h1
      rcases Nat.lt_or_ge j s.kel.length with hj | hj
      · rw [List.getElem?_append_left hj] at h1
        obtain ⟨a1, a2⟩ := I.below j e' w t h1 h2
        exact ⟨by rw [hs]; exact Nat.lt_of_lt_of_le a1 (seenBy_receive_ge ..),
          by rw [hn]; exact Nat.le_succ_of_le a2⟩
      · have hl := lt_of_getElem?_some h1
        simp only [List.length_append, List.length_singleton] at hl
        have hjL : j = s.kel.length := by nomega
        subst hjL
        simp only [List.getElem?_append_right (Nat.le_refl _), Nat.sub_self, List.getElem?_cons_zero,
          Option.some.injEq] at h1
        subst h1
        simp only [List.mem_map, Prod.mk.injEq] at h2
        obtain ⟨w', hw', rfl, rfl⟩ := h2
        exact ⟨by rw [hs]; exact Nat.lt_of_lt_of_le (Nat.lt_succ_self _) (seenBy_receive_mem hw'),
          by rw [hn]; exact Nat.le_refl _⟩
  · have hi := lt_of_getElem?_some he
    have g : Grows s.kel s'.kel := hk ▸ Grows.set he _
    refine ⟨fun w => ?_, fun w hw => ?_, fun j e' w t h1 h2 => ?_⟩
    · rw [hs, hk, List.length_set, seenBy_receive]
      split
      · exact Nat.max_le.mpr ⟨hi, I.le w⟩
      · exact I.le w
    · rw [hs] at hw ⊢
      by_cases hc : w ∈ ws ∧ seenBy s.seen w ≤ i + 1
      · have : seenBy (receive s.seen ws (i + 1)) w = i + 1 := by
          rw [seenBy_receive, if_pos (List.contains_iff_mem.mpr hc.1)]; exact Nat.max_eq_left hc.2
        rw [this, hk, hn]
        refine ⟨{ e with receipts := e.receipts ++ ws.map (·, s.now + 1) }, s.now + 1, by simp [hi], ?_,
          Nat.le_refl _⟩
        simp [hc.1]
      · have : seenBy (receive s.seen ws (i + 1)) w = seenBy s.seen w := by
          rw [seenBy_receive]
          split
          · rename_i hm
            exact Nat.max_eq_right (Nat.le_of_lt (Nat.lt_of_not_le (not_and.mp hc (List.contains_iff_mem.mp hm))))
          · rfl
        rw [this] at hw ⊢
        obtain ⟨e0, t, h1, h2, h3⟩ := I.last w hw
        obtain ⟨e', h', -, -, -, hr⟩ := g.2 _ e0 h1
        exact ⟨e', t, h', hr _ h2, by rw [hn]; exact Nat.le_succ_of_le h3⟩
    · rw [hk] at h1
      by_cases hij : i = j
      · subst hij
        simp only [List.getElem?_set_self hi, Option.some.injEq] at h1
        subst h1
        simp only [List.mem_append, List.mem_map, Prod.mk.injEq] at h2
        rcases h2 with h2 | ⟨w', hw', rfl, rfl⟩
        · obtain ⟨a1, a2⟩ := I.below i e w t he h2
          exact ⟨by rw [hs]; exact Nat.lt_of_lt_of_le a1 (seenBy_receive_ge ..),
            by rw [hn]; exact Nat.le_succ_of_le a2⟩
        · exact ⟨by rw [hs]; exact Nat.lt_of_lt_of_le (Nat.lt_succ_self _) (seenBy_receive_mem hw'),
            by rw [hn]; exact Nat.le_refl _⟩
      · rw [List.getElem?_set_ne hij] at h1
        obtain ⟨a1, a2⟩ := I.below j e' w t h1 h2
        exact ⟨by rw [hs]; exact Nat.lt_of_lt_of_le a1 (seenBy_receive_ge ..),
          by rw [hn]; exact Nat.le_succ_of_le a2⟩

theorem seenBy_initial (receipts : List Witness) (w : Witness) :
    seenBy (receipts.map (·, 1)) w = if receipts.contains w then 1 else 0 := by
  unfold seenBy
  have := find_map_pair receipts (fun _ => 1) [] w
  simp only [List.append_nil] at this
  rw [this]; split <;> rfl

theorem seenInv_initial (said : Digest) (inception : KeyState) (receipts : List Witness)
    (faultBound window bond freezeBond : Nat) (willing witnessesPublic : Bool) :
    SeenInv (initial said inception receipts faultBound window bond freezeBond willing witnessesPublic) := by
  refine ⟨fun w => ?_, fun w hw => ?_, fun i e w t h1 h2 => ?_⟩
  · simp only [initial, seenBy_initial]; split <;> simp
  · have hc : receipts.contains w = true := by
      cases hc : receipts.contains w
      · have hn : w ∉ receipts := by simpa using hc
        simp [initial, seenBy_initial, hn] at hw
      · rfl
    have hsb : seenBy (receipts.map (·, 1)) w = 1 := by simp [seenBy_initial, List.contains_iff_mem.mp hc]
    show ∃ e t, [Event.mk said 0 (.establishment inception) (receipts.map (·, 0))][seenBy (receipts.map (·, 1)) w - 1]? = some e ∧ (w, t) ∈ e.receipts ∧ t ≤ 0
    rw [hsb]
    exact ⟨_, 0, rfl, List.mem_map_of_mem (f := (·, (0 : Time))) (List.contains_iff_mem.mp hc), Nat.le_refl _⟩
  · have hi := lt_of_getElem?_some h1
    simp only [initial, List.length_singleton] at hi h1 ⊢
    have : i = 0 := by nomega
    subst this
    simp only [List.getElem?_cons_zero, Option.some.injEq] at h1
    subst h1
    simp only [List.mem_map, Prod.mk.injEq] at h2
    obtain ⟨w', hw', rfl, rfl⟩ := h2
    simp [seenBy_initial, hw']

theorem reach_seenInv {s : State} (reach : Reach s) : SeenInv s := by
  induction reach with
  | initial => exact seenInv_initial ..
  | step a _ h ih => exact seenInv_step ih h

theorem latest_congr {l l' : List Event} (hl : l'.length = l.length) (h : ∀ j, stateAt l' j = stateAt l j) :
    latestEstablishment l' = latestEstablishment l := by
  cases hx : latestEstablishment l with
  | some x =>
    obtain ⟨i, ks⟩ := x
    obtain ⟨h1, h2⟩ := latestEstablishment_eq_some.mp hx
    exact latestEstablishment_eq_some.mpr ⟨by rw [h]; exact h1, fun j hj hj' => by
      rw [h]; exact h2 j hj (hl ▸ hj')⟩
  | none =>
    have := latestEstablishment_eq_none.mp hx
    exact latestEstablishment_eq_none.mpr fun j hj => by rw [h]; exact this j (hl ▸ hj)

theorem factsOf_grows {k k' : List Event} (g : Grows k k') {n : Nat} (hn : n ≤ k.length) :
    factsOf (k'.take n) = factsOf (k.take n) := by
  have hlen : (k'.take n).length = (k.take n).length := by have := g.1; simp; nomega
  have hst : ∀ j, stateAt (k'.take n) j = stateAt (k.take n) j := by
    intro j
    rcases Nat.lt_or_ge j n with hj | hj
    · rw [stateAt_take_lt hj, stateAt_take_lt hj]
      exact g.stateAt_lt (Nat.lt_of_lt_of_le hj hn)
    · rw [stateAt_ge (by simp; nomega), stateAt_ge (by simp; nomega)]
  cases n with
  | zero => simp
  | succ m =>
    have hm : m < k.length := by nomega
    obtain ⟨e', h', hsaid, -, -, -⟩ := g.2 m _ (List.getElem?_eq_getElem hm)
    have hm' : m < k'.length := lt_of_getElem?_some h'
    have l1 : (k.take (m + 1)).getLast? = some k[m] := by
      rw [List.getLast?_eq_getElem?, List.length_take, Nat.min_eq_left hn]; simp [hm]
    have l2 : (k'.take (m + 1)).getLast? = some e' := by
      rw [List.getLast?_eq_getElem?, List.length_take, Nat.min_eq_left (Nat.succ_le_of_lt hm')]
      simp; exact h'
    unfold factsOf
    rw [l1, l2, latest_congr hlen hst, hlen]
    simp [hsaid]

/-- A receipt in the next state was already there, or was given at the next instant. -/
theorem receipts_step {s s' : State} {a : Action} (h : step s a = .ok s') {i : Nat} {e' : Event}
    (h1 : s'.kel[i]? = some e') {x : Witness × Time} (hx : x ∈ e'.receipts) :
    (∃ e, s.kel[i]? = some e ∧ x ∈ e.receipts) ∨ x.2 = s.now + 1 := by
  rcases step_kel_cases h with ⟨hk, -, -⟩ | ⟨said, body, rs, hk, -, -⟩ | ⟨j, e, ws, he, hk, -, -⟩
  · rw [hk] at h1; exact Or.inl ⟨e', h1, hx⟩
  · rw [hk] at h1
    rcases Nat.lt_or_ge i s.kel.length with hi | hi
    · rw [List.getElem?_append_left hi] at h1; exact Or.inl ⟨e', h1, hx⟩
    · have hl := lt_of_getElem?_some h1
      simp only [List.length_append, List.length_singleton] at hl
      have : i = s.kel.length := by nomega
      subst this
      simp only [List.getElem?_append_right (Nat.le_refl _), Nat.sub_self, List.getElem?_cons_zero,
        Option.some.injEq] at h1
      subst h1
      simp only [List.mem_map] at hx
      obtain ⟨w, -, rfl⟩ := hx
      exact Or.inr rfl
  · rw [hk] at h1
    by_cases hij : j = i
    · subst hij
      simp only [List.getElem?_set_self (lt_of_getElem?_some he), Option.some.injEq] at h1
      subst h1
      simp only [List.mem_append, List.mem_map] at hx
      rcases hx with hx | ⟨w, -, rfl⟩
      · exact Or.inl ⟨e, he, hx⟩
      · exact Or.inr rfl
    · rw [List.getElem?_set_ne hij] at h1; exact Or.inl ⟨e', h1, hx⟩


/-- What an honest reply of `w` dated `dt` reporting `f` means in a state: `w` had the log up
to an event it receipted before `dt`, and no later event by `dt`. -/
def HonestAt (s : State) (w : Witness) (dt : Time) (f : Facts) : Prop :=
  ∃ n, 0 < n ∧ factsOf (s.kel.take n) = some f ∧
    (∃ e t, s.kel[n - 1]? = some e ∧ (w, t) ∈ e.receipts ∧ t < dt) ∧
    (∀ i e t, s.kel[i]? = some e → (w, t) ∈ e.receipts → t ≤ dt → i < n) ∧ dt ≤ s.now

theorem honestAt_step {s s' : State} {a : Action} (h : step s a = .ok s') {w : Witness} {dt : Time}
    {f : Facts} (H : HonestAt s w dt f) : HonestAt s' w dt f := by
  obtain ⟨n, hn, hf, ⟨e, t, he, hr, ht⟩, hall, hdt⟩ := H
  have g := step_grows h
  have hnl : n ≤ s.kel.length := by have := lt_of_getElem?_some he; nomega
  refine ⟨n, hn, by rw [factsOf_grows g hnl]; exact hf, ?_, ?_, Nat.le_trans hdt (step_mono h).now⟩
  · obtain ⟨e', h', -, -, -, hr'⟩ := g.2 _ e he
    exact ⟨e', t, h', hr' _ hr, ht⟩
  · intro i e' t' h1 h2 h3
    rcases receipts_step h h1 h2 with ⟨e0, h0, hx⟩ | hx
    · exact hall i e0 t' h0 hx h3
    · simp only at hx; nomega

theorem step_replies {s s' : State} {a : Action} (h : step s a = .ok s')
    (hq : ∀ p w, a ≠ .query p w) (hf : ∀ w dt f, a ≠ .forge w dt f) : s'.replies = s.replies := by
  cases a with
  | query p w => exact absurd rfl (hq p w)
  | forge w dt f => exact absurd rfl (hf w dt f)
  | _ =>
    simp only [step, append, bind, Except.bind, pure, Except.pure] at h
    repeat' split at h
    all_goals (first | (simp at h; done) | (injection h with h; subst h; rfl) | skip)

theorem reach_held {s : State} (reach : Reach s) : ∀ h ∈ s.replies,
    HonestAt s h.reply.witness h.reply.dt h.reply.facts ∨ h.reply.witness ∈ s.compromised := by
  induction reach with
  | initial => intro h hh; simp [initial] at hh
  | @step t u a rt hs ih =>
    have S := reach_seenInv rt
    have old : ∀ h ∈ t.replies,
        HonestAt u h.reply.witness h.reply.dt h.reply.facts ∨ h.reply.witness ∈ u.compromised := by
      intro h hh
      rcases ih h hh with H | H
      · exact Or.inl (honestAt_step hs H)
      · exact Or.inr ((step_mono hs).compromised _ H)
    intro h hh
    cases a with
    | query p w =>
      obtain ⟨-, -, f, hf, rfl⟩ := Inv.query_ok_iff.mp hs
      simp only [List.mem_append, List.mem_singleton] at hh
      rcases hh with hh | rfl
      · exact old h hh
      · left
        have hn : 0 < seenBy t.seen w := by
          cases hz : seenBy t.seen w
          · rw [hz] at hf; simp [factsOf] at hf
          · exact Nat.succ_pos _
        obtain ⟨e, t0, he, hr, ht⟩ := S.last w hn
        exact ⟨seenBy t.seen w, hn, hf, ⟨e, t0, he, hr, Nat.lt_succ_of_le ht⟩,
          fun i e t' h1 h2 _ => (S.below i e w t' h1 h2).1, Nat.le_refl _⟩
    | forge w dt f =>
      obtain ⟨hc, rfl⟩ := Inv.forge_ok_iff.mp hs
      simp only [List.mem_append, List.mem_singleton] at hh
      rcases hh with hh | rfl
      · exact old h hh
      · exact Or.inr hc
    | _ =>
      rw [step_replies hs (fun _ _ => by simp) (fun _ _ _ => by simp)] at hh
      exact old h hh


theorem step_tokens {s s' : State} {a : Action} (h : step s a = .ok s')
    (hm : ∀ p u rs, a ≠ .mint p u rs) (hb : ∀ p x, a ≠ .burn p x) : s'.tokens = s.tokens := by
  cases a with
  | mint p u rs => exact absurd rfl (hm p u rs)
  | burn p x => exact absurd rfl (hb p x)
  | _ =>
    simp only [step, append, bind, Except.bind, pure, Except.pure] at h
    repeat' split at h
    all_goals (first | (simp at h; done) | (injection h with h; subst h; rfl) | skip)

/-- The evidence behind a token, as `minted_attestation_witnessed` states it. -/
def Witnessed (s : State) (t : Token) : Prop :=
  ∃ ks, stateAt s.kel t.attestation.ee = some ks ∧ ks.key = t.attestation.k ∧
    ks.next = t.attestation.n ∧
  ∃ rs : List Reply, rs.length = t.attestation.count ∧ 0 < rs.length ∧
    (rs.map (·.witness)).Nodup ∧
    (∀ r ∈ rs, (⟨t.holder, r⟩ : Held) ∈ s.replies ∧ r.witness ∈ ks.witnesses ∧
      r.facts.s = t.attestation.s ∧ r.facts.d = t.attestation.d ∧
      r.facts.ee = t.attestation.ee ∧ r.facts.k = t.attestation.k ∧
      r.facts.n = t.attestation.n ∧ r.facts.b = ks.witnesses ∧ r.facts.bt = ks.threshold ∧
      t.attestation.attestedAt ≤ r.dt) ∧
    ∃ r ∈ rs, r.dt = t.attestation.attestedAt

theorem witnessed_step {s s' : State} {a : Action} (h : step s a = .ok s') {t : Token}
    (W : Witnessed s t) : Witnessed s' t := by
  obtain ⟨ks, hks, hk, hn, rs, hl, hpos, hnd, hall, hex⟩ := W
  have g := step_grows h
  have M := step_mono h
  exact ⟨ks, g.stateAt hks, hk, hn, rs, hl, hpos, hnd, fun r hr => by
    obtain ⟨a1, a2⟩ := hall r hr
    exact ⟨M.replies _ a1, a2⟩, hex⟩

theorem reach_witnessed {s : State} (reach : Reach s) : ∀ t ∈ s.tokens, Witnessed s t := by
  induction reach with
  | initial => intro t ht; simp [initial] at ht
  | @step u v a ru hs ih =>
    have old : ∀ t ∈ u.tokens, Witnessed v t := fun t ht => witnessed_step hs (ih t ht)
    intro t ht
    cases a with
    | mint p up rs =>
      obtain ⟨-, -, r, rest, ks, hrs, hheld, hnd, hks, hw, hf, h1, h2, h3, h4, h5, -, rfl⟩ :=
        Inv.mint_ok_iff.mp hs
      simp only [List.mem_append, List.mem_singleton] at ht
      rcases ht with ht | rfl
      · exact old t ht
      · subst hrs
        refine ⟨ks, ?_, h2.symm, h3.symm, r :: rest, rfl, Nat.succ_pos _, hnd, fun x hx => ?_, ?_⟩
        · show stateAt u.kel r.facts.ee = some ks
          rw [h1]; exact hks
        · have hfx := hf x hx
          exact ⟨hheld x hx, hw x hx, by rw [hfx], by rw [hfx], by rw [hfx], by rw [hfx], by rw [hfx],
            by rw [hfx, h4], by rw [hfx, h5], oldest_le r rest x hx⟩
        · obtain ⟨y, hy, hyd⟩ := oldest_mem r rest
          exact ⟨y, hy, hyd⟩
    | burn p x =>
      obtain ⟨-, -, rfl⟩ := Inv.burn_ok_iff.mp hs
      exact old t (List.mem_of_mem_erase ht)
    | _ =>
      rw [step_tokens hs (fun _ _ _ => by simp) (fun _ _ => by simp)] at ht
      exact old t ht


theorem mem_eraseDups {α} [BEq α] [LawfulBEq α] (x : α) : ∀ l : List α, x ∈ l.eraseDups ↔ x ∈ l
  | [] => by simp
  | a :: as => by
    have ih := mem_eraseDups x (as.filter fun b => !b == a)
    rw [List.eraseDups_cons]
    simp only [List.mem_cons]
    constructor
    · rintro (h | h)
      · exact Or.inl h
      · exact Or.inr (List.mem_filter.1 (ih.1 h)).1
    · rintro (h | h)
      · exact Or.inl h
      · by_cases hx : x = a
        · exact Or.inl hx
        · exact Or.inr (ih.2 (List.mem_filter.2 ⟨h, by simpa using hx⟩))
termination_by l => l.length
decreasing_by
  all_goals
    have := List.length_filter_le (fun b => !b == a) as
    simp only [List.length_cons]
    omega

theorem nodup_eraseDups {α} [BEq α] [LawfulBEq α] : ∀ l : List α, l.eraseDups.Nodup
  | [] => by simp
  | a :: as => by
    have ih := nodup_eraseDups (as.filter fun b => !b == a)
    rw [List.eraseDups_cons]
    refine List.nodup_cons.2 ⟨?_, ih⟩
    intro h
    have := (List.mem_filter.1 ((mem_eraseDups _ _).1 h)).2
    simp at this
termination_by l => l.length
decreasing_by
  all_goals
    have := List.length_filter_le (fun b => !b == a) as
    simp only [List.length_cons]
    omega

theorem nodup_length_le {α} [BEq α] [LawfulBEq α] : ∀ {rs l : List α}, rs.Nodup → l.Nodup →
    (∀ x ∈ rs, x ∈ l) → rs.length ≤ l.length
  | [], _, _, _, _ => Nat.zero_le _
  | x :: xs, l, hnd, hl, hsub => by
    have hx : x ∈ l := hsub x (List.mem_cons_self ..)
    obtain ⟨hxs, hnd'⟩ := List.nodup_cons.mp hnd
    have := nodup_length_le hnd' (hl.erase x) fun y hy =>
      (List.mem_erase_of_ne (fun h => by subst h; exact hxs hy)).mpr (hsub y (List.mem_cons_of_mem _ hy))
    rw [List.length_erase_of_mem hx] at this
    have hpos : 0 < l.length := List.length_pos_of_mem hx
    simp only [List.length_cons]; omega

/-- Distinct witnesses of a list `W`, all satisfying `P`, are at most the distinct members of
`W` satisfying `P`. -/
theorem count_le_filter_eraseDups {rs W : List Witness} {P : Witness → Bool} (hnd : rs.Nodup)
    (hsub : ∀ w ∈ rs, w ∈ W ∧ P w = true) : rs.length ≤ (W.eraseDups.filter P).length :=
  nodup_length_le hnd ((nodup_eraseDups W).sublist List.filter_sublist) fun w hw =>
    List.mem_filter.mpr ⟨(mem_eraseDups w W).mpr (hsub w hw).1, (hsub w hw).2⟩

/-- At least the threshold of the current roster has the whole log. -/
def RosterInv (s : State) : Prop :=
  ∀ i ks, latestEstablishment s.kel = some (i, ks) →
    ks.threshold ≤ (ks.witnesses.eraseDups.filter (fun w => seenBy s.seen w == s.kel.length)).length

theorem seenBy_receive_top {seen : List (Witness × Nat)} {ws : List Witness} {n : Nat} {w : Witness}
    (hw : w ∈ ws) (hle : seenBy seen w ≤ n) : seenBy (receive seen ws n) w = n := by
  rw [seenBy_receive, if_pos (List.contains_iff_mem.mpr hw)]; exact Nat.max_eq_left hle

/-- The actions that write the log or the witness views. -/
def Action.logs : Action → Bool
  | .rotate .. | .interact .. | .receipt .. => true
  | _ => false

theorem step_kel_seen {s s' : State} {a : Action} (h : step s a = .ok s') (hl : a.logs = false) :
    s'.kel = s.kel ∧ s'.seen = s.seen := by
  cases a <;> simp only [Action.logs, Bool.true_eq_false] at hl <;>
    simp only [step, bind, Except.bind, pure, Except.pure] at h <;>
    (repeat' split at h) <;>
    (first | (simp at h; done) | (injection h with h; subst h; exact ⟨rfl, rfl⟩) | skip)

theorem rosterInv_step {s s' : State} {a : Action} (S : SeenInv s) (R : RosterInv s)
    (h : step s a = .ok s') : RosterInv s' := by
  have S' := seenInv_step S h
  cases a with
  | rotate said next ws bt rs =>
    obtain ⟨i0, L, hL, -, hacc, rfl⟩ := Inv.rotate_ok_iff.mp h
    obtain ⟨-, hnd, hth⟩ := Inv.rotationAcceptedBy_ok_iff.mp hacc
    intro i ks hlat
    rw [latestEstablishment_snoc] at hlat
    simp only [Event.keyState?, Option.some.injEq, Prod.mk.injEq] at hlat
    obtain ⟨rfl, rfl⟩ := hlat
    refine Nat.le_trans hth (count_le_filter_eraseDups (hnd.sublist List.filter_sublist) fun w hw => ?_)
    obtain ⟨hwr, hwc⟩ := List.mem_filter.mp hw
    refine ⟨List.contains_iff_mem.mp hwc, ?_⟩
    simp only [List.length_append, List.length_singleton, beq_iff_eq]
    exact seenBy_receive_top hwr (Nat.le_succ_of_le (S.le w))
  | interact said seals rs =>
    obtain ⟨i0, L, hL, -, hacc, rfl⟩ := Inv.interact_ok_iff.mp h
    obtain ⟨hsub, hnd, hth⟩ := Inv.acceptedBy_ok_iff.mp hacc
    intro i ks hlat
    rw [latestEstablishment_snoc] at hlat
    simp only [Event.keyState?] at hlat
    rw [hL] at hlat; cases hlat
    refine Nat.le_trans hth (count_le_filter_eraseDups hnd fun w hw => ⟨hsub w hw, ?_⟩)
    simp only [List.length_append, List.length_singleton, beq_iff_eq]
    exact seenBy_receive_top hw (Nat.le_succ_of_le (S.le w))
  | receipt j ws =>
    obtain ⟨e, he, -, -, -, rfl⟩ := Inv.receipt_ok_iff.mp h
    intro i ks hlat
    have hlat0 : latestEstablishment s.kel = some (i, ks) := by
      rw [← hlat]; exact (latest_congr (by simp) (stateAt_set he _)).symm
    refine Nat.le_trans (R i ks hlat0) ?_
    rw [List.countP_eq_length_filter.symm, List.countP_eq_length_filter.symm]
    refine List.countP_mono_left fun w _ hw => ?_
    simp only [beq_iff_eq, List.length_set] at hw ⊢
    have h1 := seenBy_receive_ge s.seen ws (j + 1) w
    have h2 := S'.le w
    simp only [List.length_set] at h2
    show seenBy (receive s.seen ws (j + 1)) w = s.kel.length
    nomega
  | _ =>
    obtain ⟨hk, hs⟩ := step_kel_seen h rfl
    intro i ks hlat; rw [hk, hs] at *; exact R i ks hlat

theorem acceptedBy_of_enrolled {inc : KeyState} {rs : List Witness} {window bond freezeBond : Nat}
    (h : enrolled inc rs window bond freezeBond = true) : acceptedBy inc rs = .ok () := by
  unfold enrolled at h
  cases ha : acceptedBy inc rs with
  | ok u => rfl
  | error e => rw [ha] at h; simp at h

theorem reach_rosterInv {s : State} (reach : Reach s) : RosterInv s := by
  induction reach with
  | initial said inc receipts fb window bond freezeBond willing pub enrollment =>
    obtain ⟨hsub, hnd, hth⟩ := Inv.acceptedBy_ok_iff.mp (acceptedBy_of_enrolled enrollment)
    intro i ks hlat
    have : latestEstablishment [Event.mk said 0 (.establishment inc) (receipts.map (·, 0))] = some (0, inc) := rfl
    simp only [initial, this, Option.some.injEq, Prod.mk.injEq] at hlat
    obtain ⟨rfl, rfl⟩ := hlat
    refine Nat.le_trans hth (count_le_filter_eraseDups hnd fun w hw => ⟨hsub w hw, ?_⟩)
    simp [initial, seenBy_initial, hw]
  | @step t u a rt hs ih => exact rosterInv_step (reach_seenInv rt) ih hs


/-- The replies the controller obtains by querying `ws` in order from time `n`, all reporting `F`. -/
def qR (F : Facts) : Time → List Witness → List Reply
  | _, [] => []
  | n, w :: ws => ⟨w, n + 1, F⟩ :: qR F (n + 1) ws

/-- The state after the controller queries `ws` in order, each answering `F`. -/
def afterQ (F : Facts) : State → List Witness → State
  | t, [] => t
  | t, w :: ws =>
    afterQ F ({ t with now := t.now + 1, replies := t.replies ++ [⟨.controller, ⟨w, t.now + 1, F⟩⟩] } : State) ws

theorem afterQ_eq (F : Facts) : ∀ (ws : List Witness) (t : State),
    afterQ F t ws = { t with now := t.now + ws.length, replies := t.replies ++ (qR F t.now ws).map (fun x => ⟨.controller, x⟩) }
  | [], t => by simp [afterQ, qR]
  | w :: ws, t => by
    rw [afterQ, afterQ_eq F ws]
    simp only [qR, List.map_cons, List.length_cons, List.append_assoc, List.singleton_append]
    congr 1; nomega

theorem afterQ_steps (F : Facts) : ∀ (ws : List Witness) (t : State), t.willing = true →
    (∀ w ∈ ws, factsOf (t.kel.take (seenBy t.seen w)) = some F) → Steps t (afterQ F t ws)
  | [], t, _, _ => .refl t
  | w :: ws, t, hw, hf =>
    Steps.head (Inv.query_ok_iff.mpr ⟨fun _ => hw, Or.inl rfl, F, hf w (List.mem_cons_self ..), rfl⟩)
      (afterQ_steps F ws _ hw fun w' hw' => hf w' (List.mem_cons_of_mem _ hw'))

theorem qR_props (F : Facts) : ∀ (ws : List Witness) (n : Time),
    (qR F n ws).map (·.witness) = ws ∧ (qR F n ws).length = ws.length ∧
    ∀ x ∈ qR F n ws, x.facts = F ∧ n < x.dt ∧ x.dt ≤ n + ws.length
  | [], n => by simp [qR]
  | w :: ws, n => by
    obtain ⟨h1, h2, h3⟩ := qR_props F ws (n + 1)
    refine ⟨by simp [qR, h1], by simp [qR, h2], fun x hx => ?_⟩
    simp only [qR, List.mem_cons] at hx
    rcases hx with rfl | hx
    · simp
    · obtain ⟨a, b, c⟩ := h3 x hx
      exact ⟨a, by nomega, by simp; nomega⟩

theorem oldest_eq_first {r : Reply} {rest : List Reply} (h : ∀ x ∈ rest, r.dt ≤ x.dt) :
    oldest r rest = r.dt := by
  obtain ⟨x, hx, hxd⟩ := oldest_mem r rest
  refine Nat.le_antisymm (foldl_min_le_init _ _) ?_
  rw [← hxd]
  rcases List.mem_cons.mp hx with rfl | hx
  · exact Nat.le_refl _
  · exact h x hx


/-- An event of the next log was in the log before, with the same instant, or is the one appended now. -/
theorem kel_step_back {s s' : State} {a : Action} (h : step s a = .ok s') {j : Nat} {e' : Event}
    (h1 : s'.kel[j]? = some e') :
    (∃ e, s.kel[j]? = some e ∧ e.madeAt = e'.madeAt) ∨
      (j = s.kel.length ∧ s'.kel.length = s.kel.length + 1 ∧ e'.madeAt = s.now + 1 ∧ s'.now = s.now + 1) := by
  rcases step_kel_cases h with ⟨hk, -, -⟩ | ⟨said, body, rs, hk, -, hn⟩ | ⟨i, e, ws, he, hk, -, -⟩
  · rw [hk] at h1; exact Or.inl ⟨e', h1, rfl⟩
  · rw [hk] at h1
    rcases Nat.lt_or_ge j s.kel.length with hj | hj
    · rw [List.getElem?_append_left hj] at h1; exact Or.inl ⟨e', h1, rfl⟩
    · have hl := lt_of_getElem?_some h1
      simp only [List.length_append, List.length_singleton] at hl
      have : j = s.kel.length := by nomega
      subst this
      simp only [List.getElem?_append_right (Nat.le_refl _), Nat.sub_self, List.getElem?_cons_zero,
        Option.some.injEq] at h1
      subst h1; exact Or.inr ⟨rfl, by rw [hk]; simp, rfl, hn⟩
  · rw [hk] at h1
    by_cases hij : i = j
    · subst hij
      simp only [List.getElem?_set_self (lt_of_getElem?_some he), Option.some.injEq] at h1
      subst h1; exact Or.inl ⟨e, he, rfl⟩
    · rw [List.getElem?_set_ne hij] at h1; exact Or.inl ⟨e', h1, rfl⟩

structure TimeInv (s : State) : Prop where
  mono : ∀ (i j : Nat) (ei ej : Event), s.kel[i]? = some ei → s.kel[j]? = some ej → i < j →
    ei.madeAt < ej.madeAt
  past : ∀ (i : Nat) (e : Event), s.kel[i]? = some e → e.madeAt ≤ s.now

theorem timeInv_step {s s' : State} {a : Action} (T : TimeInv s) (h : step s a = .ok s') : TimeInv s' := by
  have hn := (step_mono h).now
  refine ⟨fun i j ei ej hi hj hij => ?_, fun i e hi => ?_⟩
  · rcases kel_step_back h hi with ⟨e0, h0, m0⟩ | ⟨hiL, hlen, -, -⟩
    · rcases kel_step_back h hj with ⟨e1, h1, m1⟩ | ⟨-, -, m1, -⟩
      · rw [← m0, ← m1]; exact T.mono i j e0 e1 h0 h1 hij
      · rw [← m0, m1]; exact Nat.lt_succ_of_le (T.past i e0 h0)
    · have := lt_of_getElem?_some hj; nomega
  · rcases kel_step_back h hi with ⟨e0, h0, m0⟩ | ⟨-, -, m0, hn'⟩
    · rw [← m0]; exact Nat.le_trans (T.past i e0 h0) hn
    · rw [m0, hn']; exact Nat.le_refl _

theorem reach_timeInv {s : State} (reach : Reach s) : TimeInv s := by
  induction reach with
  | initial =>
    refine ⟨fun i j ei ej hi hj hij => ?_, fun i e hi => ?_⟩
    · have := lt_of_getElem?_some hj; simp [initial] at this; nomega
    · have := lt_of_getElem?_some hi; simp only [initial, List.length_singleton] at this hi ⊢
      have : i = 0 := by nomega
      subst this; simp at hi; subst hi; exact Nat.le_refl _
  | step a _ h ih => exact timeInv_step ih h

theorem tw_take {α : Type} (p : α → Bool) : ∀ l : List α, l.takeWhile p = l.take (l.takeWhile p).length
  | [] => rfl
  | x :: xs => by
    simp only [List.takeWhile_cons]
    split
    · simp only [List.length_cons, List.take_succ_cons]; rw [← tw_take p xs]
    · rfl

theorem tw_sat {α : Type} (p : α → Bool) : ∀ (l : List α) (j : Nat) (x : α),
    j < (l.takeWhile p).length → l[j]? = some x → p x = true
  | [], _, _, h, _ => by simp at h
  | y :: ys, j, x, h, hx => by
    simp only [List.takeWhile_cons] at h
    split at h
    · rename_i hy
      cases j with
      | zero => simp at hx; rw [← hx]; exact hy
      | succ j => simp only [List.length_cons] at h; exact tw_sat p ys j x (by nomega) (by simpa using hx)
    · simp at h

theorem tw_stop {α : Type} (p : α → Bool) : ∀ (l : List α) (x : α),
    l[(l.takeWhile p).length]? = some x → p x = false
  | [], _, h => by simp at h
  | y :: ys, x, h => by
    simp only [List.takeWhile_cons] at h
    split at h
    · simp only [List.length_cons, List.getElem?_cons_succ] at h; exact tw_stop p ys x h
    · rename_i hy; simp at h; rw [← h]; simpa using hy

theorem logAsOf_char {kel : List Event}
    (mono : ∀ (i j : Nat) (ei ej : Event), kel[i]? = some ei → kel[j]? = some ej → i < j →
      ei.madeAt < ej.madeAt) (τ : Time) :
    ∃ m, logAsOf kel τ = kel.take m ∧ ∀ j e, kel[j]? = some e → (j < m ↔ e.madeAt ≤ τ) := by
  refine ⟨(kel.takeWhile (fun e => decide (e.madeAt ≤ τ))).length, by unfold logAsOf; exact tw_take _ kel,
    fun j e hj => ?_⟩
  constructor
  · intro h; simpa using tw_sat _ kel j e h hj
  · intro hτ
    refine Nat.lt_of_not_le fun hm => ?_
    have hml : (kel.takeWhile (fun e => decide (e.madeAt ≤ τ))).length < kel.length :=
      Nat.lt_of_le_of_lt hm (lt_of_getElem?_some hj)
    have hx := List.getElem?_eq_getElem hml
    have hstop := tw_stop _ kel _ hx
    simp only [decide_eq_false_iff_not, Nat.not_le] at hstop
    rcases Nat.lt_or_eq_of_le hm with hlt | heq
    · have := mono _ j _ e hx hj hlt; nomega
    · subst heq; rw [hj] at hx; cases hx; nomega

/-- The replies behind a token, each honest and dated by `time`, or from a compromised witness. -/
def Backed (s : State) (t : Token) (time : Time) : Prop :=
  ∃ ks, stateAt s.kel t.attestation.ee = some ks ∧ ∃ rs : List Reply, rs.length = t.attestation.count ∧
    (rs.map (·.witness)).Nodup ∧ ∀ r ∈ rs, r.witness ∈ ks.witnesses ∧ r.facts.s = t.attestation.s ∧
      r.facts.ee = t.attestation.ee ∧ t.attestation.attestedAt ≤ r.dt ∧
      ((HonestAt s r.witness r.dt r.facts ∧ r.dt ≤ time) ∨ r.witness ∈ s.compromised)

theorem HonestAt.dt_le {s : State} {w : Witness} {dt : Time} {f : Facts} (H : HonestAt s w dt f) :
    dt ≤ s.now := by
  obtain ⟨_, _, _, _, _, h⟩ := H; exact h

theorem backed_step {s s' : State} {a : Action} (h : step s a = .ok s') {t : Token} {time : Time}
    (B : Backed s t time) : Backed s' t time := by
  obtain ⟨ks, hks, rs, hl, hnd, hall⟩ := B
  refine ⟨ks, (step_grows h).stateAt hks, rs, hl, hnd, fun r hr => ?_⟩
  obtain ⟨a1, a2, a3, a4, a5⟩ := hall r hr
  refine ⟨a1, a2, a3, a4, ?_⟩
  rcases a5 with ⟨H, hd⟩ | hc
  · exact Or.inl ⟨honestAt_step h H, hd⟩
  · exact Or.inr ((step_mono h).compromised _ hc)

theorem backed_of {s : State} (reach : Reach s) {t : Token} (ht : t ∈ s.tokens) :
    Backed s t (s.now + 1) := by
  obtain ⟨ks, hks, -, -, rs, hl, -, hnd, hall, -⟩ := reach_witnessed reach t ht
  refine ⟨ks, hks, rs, hl, hnd, fun r hr => ?_⟩
  obtain ⟨held, hw, hs, -, hee, -, -, -, -, hat⟩ := hall r hr
  refine ⟨hw, hs, hee, hat, ?_⟩
  rcases reach_held reach _ held with H | hc
  · exact Or.inl ⟨H, Nat.le_succ_of_le H.dt_le⟩
  · exact Or.inr hc

/-- What a recorded acceptance establishes, kept as the state moves on. -/
def FreshOK (s : State) (acc : Acceptance) : Prop :=
  acc.time ≤ acc.upper ∧ (∃ e, s.kel[acc.checkpoint]? = some e ∧ e.madeAt ≤ acc.time) ∧
  (∀ p k, acc.use = .keys p k → ∃ ks, stateAt s.kel acc.checkpoint = some ks ∧ ks.key = k) ∧
  (∀ p view q, acc.use = .anchor p view q → ∃ e, s.kel[view]? = some e ∧ e.madeAt ≤ acc.time) ∧
  ∀ r, acc.consumer.requirement = some r → ∃ t, acc.attestation = some t.attestation ∧
    Backed s t acc.time ∧ t.attestation.ee = acc.checkpoint ∧ r.minCount ≤ t.attestation.count ∧
    acc.upper ≤ t.attestation.attestedAt + r.maxAge ∧
    (∀ p view q, acc.use = .anchor p view q → acc.consumer.comparison = .latestEvent →
      t.attestation.s = view)

theorem freshOK_step {s s' : State} {a : Action} (h : step s a = .ok s') {acc : Acceptance}
    (F : FreshOK s acc) : FreshOK s' acc := by
  have g := step_grows h
  obtain ⟨f1, ⟨e, he, hm⟩, f3, f4, f5⟩ := F
  refine ⟨f1, ?_, fun p k hu => ?_, fun p view q hu => ?_, fun r hr => ?_⟩
  · obtain ⟨e', h', -, m', -, -⟩ := g.2 _ e he; exact ⟨e', h', m' ▸ hm⟩
  · obtain ⟨ks, h1, h2⟩ := f3 p k hu; exact ⟨ks, g.stateAt h1, h2⟩
  · obtain ⟨e, he, hm⟩ := f4 p view q hu
    obtain ⟨e', h', -, m', -, -⟩ := g.2 _ e he; exact ⟨e', h', m' ▸ hm⟩
  · obtain ⟨t, a1, a2, a3⟩ := f5 r hr; exact ⟨t, a1, backed_step h a2, a3⟩

theorem reach_freshOK {s : State} (reach : Reach s) : ∀ acc ∈ s.accepted, FreshOK s acc := by
  induction reach with
  | initial => intro acc hacc; simp [initial] at hacc
  | @step t u a rt hs ih =>
    have old : ∀ acc ∈ t.accepted, FreshOK u acc := fun acc hacc => freshOK_step hs (ih acc hacc)
    have T := reach_timeInv rt
    have evAt : ∀ i, i < t.kel.length → ∃ e, t.kel[i]? = some e ∧ e.madeAt ≤ t.now + 1 := fun i hi =>
      ⟨_, List.getElem?_eq_getElem hi, Nat.le_succ_of_le (T.past i _ (List.getElem?_eq_getElem hi))⟩
    intro acc hacc
    cases hc : a.consumes
    · rw [(step_mono hs).accepted hc] at hacc; exact old acc hacc
    · cases a with
      | spend c p k up att =>
        obtain ⟨-, -, hup, -, ⟨ks, hks, hkey⟩, hf, hu⟩ := Inv.spend_ok_iff.mp hs
        subst hu
        simp only [List.mem_append, List.mem_singleton] at hacc
        rcases hacc with hacc | rfl
        · exact old acc hacc
        have hcpl : t.checkpoint < t.kel.length := lt_of_stateAt_isSome (by
          show (stateAt t.kel t.checkpoint).isSome; rw [show stateAt t.kel t.checkpoint = some ks from hks]; rfl)
        refine ⟨hup, evAt _ hcpl, fun p' k' hu' => ?_, (fun _ _ _ hu' => by cases hu'), fun r hr => ?_⟩
        · simp only [Use.keys.injEq] at hu'; obtain ⟨rfl, rfl⟩ := hu'; exact ⟨ks, hks, hkey⟩
        · rcases Inv.fresh_ok_iff.mp hf with hn | ⟨r', att', ks', hr', ha, ⟨tk, htk, hta⟩, hks', hnames, -, hmin, hage⟩
          · simp [hn] at hr
          · rw [hr] at hr'; cases hr'
            subst ha; subst hta
            simp only [Attestation.namesState, Bool.and_eq_true, beq_iff_eq] at hnames
            exact ⟨tk, rfl, backed_step hs (backed_of rt htk), hnames.1.1, hmin, hage,
              (fun _ _ _ hu' => by cases hu')⟩
      | consume c p view q up att =>
        obtain ⟨-, -, hup, hview, hcp, -, -, -, hf, hu⟩ := Inv.consume_ok_iff.mp hs
        subst hu
        simp only [List.mem_append, List.mem_singleton] at hacc
        rcases hacc with hacc | rfl
        · exact old acc hacc
        refine ⟨hup, evAt _ (Nat.lt_of_le_of_lt hcp hview), (fun _ _ hu' => by cases hu'),
          fun p' view' q' hu' => ?_, fun r hr => ?_⟩
        · simp only [Use.anchor.injEq] at hu'; obtain ⟨rfl, rfl, rfl⟩ := hu'; exact evAt _ hview
        · rcases Inv.fresh_ok_iff.mp hf with hn | ⟨r', att', ks', hr', ha, ⟨tk, htk, hta⟩, hks', hnames, hlat, hmin, hage⟩
          · simp [hn] at hr
          · rw [hr] at hr'; cases hr'
            subst ha; subst hta
            simp only [Attestation.namesState, Bool.and_eq_true, beq_iff_eq] at hnames
            refine ⟨tk, rfl, backed_step hs (backed_of rt htk), hnames.1.1, hmin, hage,
              fun p' view' q' hu' hcmp => ?_⟩
            simp only [Use.anchor.injEq] at hu'; obtain ⟨rfl, rfl, rfl⟩ := hu'
            simp only at hcmp; rw [hcmp] at hlat
            simp only [Attestation.namesLatest, Bool.and_eq_true, beq_iff_eq] at hlat
            exact hlat.1
      | _ => simp [Action.consumes] at hc


/-- An attestation's count is at most its compromised listed witnesses plus the listed
witnesses satisfying `Q`, when every honest reply behind it comes from a witness satisfying `Q`. -/
theorem backed_split {s : State} {t : Token} {time : Time} (B : Backed s t time) {ks : KeyState}
    (hks : stateAt s.kel t.attestation.ee = some ks) (Q : Witness → Bool)
    (hQ : ∀ r : Reply, r.facts.s = t.attestation.s → r.facts.ee = t.attestation.ee →
      t.attestation.attestedAt ≤ r.dt → HonestAt s r.witness r.dt r.facts → r.dt ≤ time →
      Q r.witness = true) :
    t.attestation.count ≤ ks.witnesses.eraseDups.countP (s.compromised.contains ·) +
      (ks.witnesses.eraseDups.filter Q).length := by
  obtain ⟨ks', hks', rs, hl, hnd, hall⟩ := B
  rw [hks] at hks'; cases hks'
  have split := countP_not_add (fun w => s.compromised.contains w) (rs.map (·.witness))
  rw [List.length_map] at split
  rw [← hl, ← split, Nat.add_comm]
  apply Nat.add_le_add
  · rw [List.countP_eq_length_filter, List.countP_eq_length_filter]
    refine count_le_filter_eraseDups (hnd.sublist List.filter_sublist) fun w hw => ?_
    obtain ⟨hw1, hw2⟩ := List.mem_filter.mp hw
    obtain ⟨r, hr, rfl⟩ := List.mem_map.mp hw1
    exact ⟨(hall r hr).1, hw2⟩
  · rw [List.countP_eq_length_filter]
    refine count_le_filter_eraseDups (hnd.sublist List.filter_sublist) fun w hw => ?_
    obtain ⟨hw1, hw2⟩ := List.mem_filter.mp hw
    obtain ⟨r, hr, rfl⟩ := List.mem_map.mp hw1
    obtain ⟨a1, a2, a3, a4, a5⟩ := hall r hr
    refine ⟨a1, ?_⟩
    rcases a5 with ⟨H, hd⟩ | hc
    · exact hQ r a2 a3 a4 H hd
    · simp at hw2; exact absurd hc hw2

/-- When more listed witnesses back an attestation than are compromised, one honest reply backs it. -/
theorem backed_honest {s : State} {t : Token} {time : Time} (B : Backed s t time) {ks : KeyState}
    (hks : stateAt s.kel t.attestation.ee = some ks)
    (more : ks.witnesses.eraseDups.countP (s.compromised.contains ·) < t.attestation.count) :
    ∃ r : Reply, r.facts.s = t.attestation.s ∧ r.facts.ee = t.attestation.ee ∧
      t.attestation.attestedAt ≤ r.dt ∧ HonestAt s r.witness r.dt r.facts ∧ r.dt ≤ time := by
  refine Classical.byContradiction fun hne => ?_
  have := backed_split B hks (fun _ => false) fun r a b c H d => absurd ⟨r, a, b, c, H, d⟩ hne
  have h0 : (ks.witnesses.eraseDups.filter (fun _ => false)).length = 0 := by simp
  nomega

theorem factsOf_latest {l : List Event} {f : Facts} (h : factsOf l = some f) :
    ∃ ks, latestEstablishment l = some (f.ee, ks) ∧ f.s = l.length - 1 := by
  unfold factsOf at h
  cases hg : l.getLast? with
  | none => rw [hg] at h; cases h
  | some last =>
    cases hl : latestEstablishment l with
    | none => rw [hg, hl] at h; cases h
    | some x =>
      rw [hg, hl] at h; simp only [Option.bind, bind, pure, Option.some.injEq] at h
      subst h; exact ⟨x.2, rfl, rfl⟩

theorem nextEst_exists {k : List Event} {cp j : Seq} (hj : cp < j) (hs : (stateAt k j).isSome) :
    ∃ i, nextEstablishment k cp = some i ∧ i ≤ j := by
  have hjl := lt_of_stateAt_isSome hs
  cases hn : nextEstablishment k cp with
  | none =>
    unfold nextEstablishment at hn
    have := List.find?_eq_none.mp hn j (List.mem_range.mpr hjl)
    simp [hj, hs] at this
  | some i =>
    obtain ⟨-, -, hbet⟩ := nextEstablishment_eq_some.mp hn
    refine ⟨i, rfl, Nat.not_lt.mp fun hlt => ?_⟩
    rw [hbet j hj hlt] at hs; cases hs

theorem receiptorsBy_contains {e : Event} {t : Time} {w : Witness} (h : (e.receiptorsBy t).contains w = true) :
    ∃ t', (w, t') ∈ e.receipts ∧ t' ≤ t := by
  simp only [Event.receiptorsBy, List.contains_iff_mem, List.mem_map, List.mem_filter,
    decide_eq_true_eq] at h
  obtain ⟨⟨w', t'⟩, ⟨hm, ht⟩, rfl⟩ := h
  exact ⟨t', hm, ht⟩

theorem lag_bounded {s : State} {cp i : Seq} {t : Time}
    (est : (stateAt s.kel cp).isSome) (next : nextEstablishment s.kel cp = some i)
    (joint : jointBy s.kel s.faultBound i t = true) :
    behindBy s cp i t ≤
      (listedAt s cp).length - outgoingQuorum s.faultBound (listedAt s cp).length := by
  obtain ⟨ks, hks⟩ := Option.isSome_iff_exists.mp est
  have hlen := lt_of_stateAt_isSome (nextEstablishment_eq_some.mp next).2.1
  have hprev := latest_before_next hks next
  have he : s.kel[i]? = some s.kel[i] := List.getElem?_eq_getElem hlen
  unfold jointBy at joint; rw [he, hprev] at joint
  simp only [Bool.and_eq_true, decide_eq_true_eq] at joint
  unfold behindBy listedAt; rw [he, hks]
  simp only [Option.map_some, Option.getD_some]
  split
  · exact Nat.zero_le _
  · have := countP_not_add (fun w => (s.kel[i].receiptorsBy t).contains w) ks.witnesses.eraseDups
    rw [List.countP_eq_length_filter (p := fun w => (s.kel[i].receiptorsBy t).contains w)] at this
    have j2 : outgoingQuorum s.faultBound ks.witnesses.eraseDups.length ≤
        (ks.witnesses.eraseDups.filter (fun w => (s.kel[i].receiptorsBy t).contains w)).length := joint.2
    nomega

end CardanoKeri.Freshness
