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

end CardanoKeri.Freshness
