import CardanoKeri.Checkpoint
import Lean.Elab.Command

/-!
# The M1 return: theorems T1 … T16, fourth slice (no owner exit)

Statements audited independently (two rounds, 2026-09-03/04: the close names its
payee, and the two keep-shaped statements are stated from their own
hypothesis), then proved. Every theorem of the second slice stays, restated where D-040
changed the state or the flow; three are retired with their content carried
by a named successor (`T6_dreg_increases_only_by_deposit` →
`T6_dreg_enters_only_at_birth`, `T10_withdraw_is_observable` →
`T10_bonds_are_observable`, `T16_withdraw_destination` → `T16_close_destination`
and `T16_parked_hash_is_the_closed_checkpoints`); the additions keep the
number of the property they strengthen. Numbering follows the plan's Phase 0
list; T11 and T13 do not exist.

The fourth slice removes the owner exit: there is no close, no parked state
and no revival. A checkpoint is alive until it is convicted. Every removed or
changed statement has a written disposition in
`lean/NO-OWNER-EXIT-DISPOSITIONS.md`; the T16 close statements are retired
there with the close.

Every theorem below is a property of this model. Whether the model is the
right model is settled against the plan, the rulings and the stories, not
by `lake build`.
-/

namespace CardanoKeri.Checkpoint

/-- `omega` after unfolding the `Nat` abbreviations, which it does not see
through. -/
macro "omega'" : tactic =>
  `(tactic| ((try dsimp only [Slot, Seq, Epoch, Addr, Value, AID] at *); omega))

/-! ## Terminal and non-terminal states -/

/-- Given Every action, slot, flow and successor and an alleged local Step out of the completed `keyTerminal` state.
When Invert that alleged Step.
Then False: no local action leaves `keyTerminal`. A connected actual system fold must exhibit this source state; a newly unreachable local Trace endpoint cannot be used as a nonvacuous lifecycle witness. -/
theorem T12_key_terminal_is_permanent (p : Params) (env : Env) {a : Action} {t : Slot}
    {f : Flow} {s' : State} (h : Step p env a t .keyTerminal f s') : False := by
  cases h

/-- A trace from `keyTerminal` goes nowhere. -/
theorem trace_from_key_terminal (p : Params) (env : Env) {t : Slot}
    {es : List (Slot × Action)} {s' : State}
    (h : Trace p env t .keyTerminal es s') : s' = .keyTerminal := by
  cases h with
  | nil => rfl
  | cons _ hs _ => exact (T12_key_terminal_is_permanent p env hs).elim

/-- Given a convicted checkpoint, no local action completes it. -/
theorem checkpoint_convicted_step_impossible (p : Params) (env : Env) (h : Hash)
    {a : Action} {t : Slot} {f : Flow} {s' : State}
    (hs : Step p env a t (.checkpointConvicted h) f s') : False := by
  cases hs

/-- A convicted checkpoint has no local trace exit; only the associated system fold completes. -/
theorem trace_from_checkpoint_convicted (p : Params) (env : Env) {h : Hash} {t : Slot}
    {es : List (Slot × Action)} {s' : State}
    (hs : Trace p env t (.checkpointConvicted h) es s') : s' = .checkpointConvicted h := by
  cases hs with
  | nil => rfl
  | cons _ step _ => exact (checkpoint_convicted_step_impossible p env h step).elim

/-- **Only a conviction makes a checkpoint convicted.**
Given any step whose successor is a convicted checkpoint at key state `h`.
When its action and its source are read.
Then the source is a live checkpoint, the action is a conviction, the
checkpoint's current key state has duplicity evidence, the conviction's
commitment entitles its payee to convict that output at that slot, and `h` is
that key state. -/
theorem checkpoint_convicted_only_by_conviction (p : Params) (env : Env) {a : Action} {t : Slot}
    {s : State} {f : Flow} {h : Hash} (hs : Step p env a t s f (.checkpointConvicted h)) :
    ∃ (l : Live) (payee : Addr) (c : Commitment), s = .checkpointLive l ∧ a = .convict payee c ∧
      env.acceptsRival l.epoch l.sn = true ∧ c.entitles env l payee t ∧ l.hash = h := by
  cases hs with
  | convict now payee c hdup hent => exact ⟨_, payee, c, rfl, rfl, hdup, hent, rfl⟩

/-- **A convicted checkpoint on a trace comes from a conviction on it.**
Given a trace from any state that ends in a convicted checkpoint at key state `h`.
When its steps are read.
Then either it started as that convicted checkpoint, or one of its steps is a
conviction of a live checkpoint whose key state is `h` and has duplicity
evidence, carrying a commitment that entitles its payee at that step's slot. -/
theorem trace_to_checkpoint_convicted (p : Params) (env : Env) {t : Slot} {s : State}
    {es : List (Slot × Action)} {h : Hash} (tr : Trace p env t s es (.checkpointConvicted h)) :
    s = .checkpointConvicted h ∨
      ∃ (t' : Slot) (payee : Addr) (c : Commitment) (l : Live), (t', Action.convict payee c) ∈ es ∧
        env.acceptsRival l.epoch l.sn = true ∧ c.entitles env l payee t' ∧ l.hash = h := by
  suffices general : ∀ {t : Slot} {s final : State} {es : List (Slot × Action)},
      Trace p env t s es final → final = .checkpointConvicted h →
      s = .checkpointConvicted h ∨
        ∃ (t' : Slot) (payee : Addr) (c : Commitment) (l : Live), (t', Action.convict payee c) ∈ es ∧
          env.acceptsRival l.epoch l.sn = true ∧ c.entitles env l payee t' ∧ l.hash = h from general tr rfl
  intro t s final es tr target
  induction tr with
  | nil => exact Or.inl target
  | @cons t₀ t₁ s₀ s₁ s₂ a f rest _ step tail ih =>
    rcases ih target with same | ⟨t', payee, c, l, mem, dup, ent, hash⟩
    · subst same
      obtain ⟨l, payee, c, _, rfl, dup, ent, hash⟩ := checkpoint_convicted_only_by_conviction p env step
      exact Or.inr ⟨t₁, payee, c, l, List.mem_cons_self, dup, ent, hash⟩
    · exact Or.inr ⟨t', payee, c, l, List.mem_cons_of_mem _ mem, dup, ent, hash⟩

/-- **A reachable convicted checkpoint comes from a conviction.**
Given a convicted checkpoint at key state `h` reachable from the state in which the key is unknown.
When its trace is read.
Then one of its steps is a conviction of the live checkpoint at key state `h`,
with duplicity evidence at that key state and a commitment entitling its payee. -/
theorem reachable_checkpoint_convicted (p : Params) (env : Env) {h : Hash}
    (reach : Reachable p env (.checkpointConvicted h)) :
    ∃ (t : Slot) (es : List (Slot × Action)) (t' : Slot) (payee : Addr) (c : Commitment) (l : Live),
      Trace p env t .keyUnknown es (.checkpointConvicted h) ∧
      (t', Action.convict payee c) ∈ es ∧ env.acceptsRival l.epoch l.sn = true ∧
      c.entitles env l payee t' ∧ l.hash = h := by
  obtain ⟨t, es, tr⟩ := reach
  rcases trace_to_checkpoint_convicted p env tr with absurd | ⟨t', payee, c, l, mem, dup, ent, hash⟩
  · cases absurd
  · exact ⟨t, es, t', payee, c, l, tr, mem, dup, ent, hash⟩

/-- Given the complete parameters and hypotheses:

(p : Params) (env : Env) (h : Hash)
    (a : Action) (now : Slot)

When observe the local Checkpoint or associated system relation named by this theorem.
Then the complete conclusion is:

stepFn p env a now (.checkpointConvicted h) = none
-/
theorem checkpoint_convicted_has_no_local_exit (p : Params) (env : Env) (h : Hash)
    (a : Action) (now : Slot) :
    stepFn p env a now (.checkpointConvicted h) = none := by cases a <;> rfl

/-- Given the complete parameters and hypotheses:

(p : Params) (now : Slot) (h : Hash)

When observe the local Checkpoint or associated system relation named by this theorem.
Then the complete conclusion is:

¬ consumableState p now (.checkpointConvicted h) ∧
    consumableStateB p now (.checkpointConvicted h) = false
-/
theorem checkpoint_convicted_consumer_refused (p : Params) (now : Slot) (h : Hash) :
    ¬ consumableState p now (.checkpointConvicted h) ∧
    consumableStateB p now (.checkpointConvicted h) = false := by exact ⟨id, rfl⟩

/-- Given the complete parameters and hypotheses:

(p : Params) (h : Hash)

When observe the local Checkpoint or associated system relation named by this theorem.
Then the complete conclusion is:

(State.checkpointConvicted h).hasOutput = true ∧
    (State.checkpointConvicted h).representativeHeld = 1 ∧
    (State.checkpointConvicted h).leaf = .keyActive ∧
    (State.checkpointConvicted h).sn? = some h.sn ∧
    (State.checkpointConvicted h).dregHeld p = 0 ∧
    (State.checkpointConvicted h).bHeld p = 0 ∧
    (State.checkpointConvicted h).poolHeld = 0
-/
theorem checkpoint_convicted_custody_observations (p : Params) (h : Hash) :
    (State.checkpointConvicted h).hasOutput = true ∧
    (State.checkpointConvicted h).representativeHeld = 1 ∧
    (State.checkpointConvicted h).leaf = .keyActive ∧
    (State.checkpointConvicted h).sn? = some h.sn ∧
    (State.checkpointConvicted h).dregHeld p = 0 ∧
    (State.checkpointConvicted h).bHeld p = 0 ∧
    (State.checkpointConvicted h).poolHeld = 0 := by exact ⟨rfl, rfl, rfl, rfl, rfl, rfl, rfl⟩

/-- **T8d.** Registration is the only step from `keyUnknown`. -/
theorem T8_key_unknown_only_registers (p : Params) (env : Env) {a : Action} {t : Slot} {f : Flow} {s' : State}
    (h : Step p env a t .keyUnknown f s') : ∃ refund pool0, a = .register refund pool0 := by
  cases h with
  | register => exact ⟨_, _, rfl⟩

/-- Given Arbitrary parameters, environment, slot and state; state is neither keyTerminal nor any checkpointConvicted, and a live checkpoint has not been topped up since its last rotation.
When Ask for a local Checkpoint Step.
Then There exists an action, flow and successor: registration from keyUnknown, a top-up from live. A convicted checkpoint has no local exit. A live checkpoint already topped up moves only on KERI evidence (`topped_up_moves_only_on_evidence`). Completion is a separate actual imported-fold system event with reachable origin, exact pending membership and an accepted supplied transaction. -/
theorem local_progress_unless_checkpoint_convicted_or_key_terminal (p : Params) (env : Env) (t : Slot) (s : State)
    (hnot : s ≠ .keyTerminal)
    (hnotPending : ∀ h, s ≠ .checkpointConvicted h)
    (hfresh : ∀ l, s = .checkpointLive l → l.toppedUp = false) :
    ∃ a f s', Step p env a t s f s' := by
  cases s with
  | keyUnknown => exact ⟨.register 0 p.P, _, _, Step.register t 0 p.P (Nat.le_refl _)⟩
  | checkpointLive l => exact ⟨.topUp p.P, _, _, Step.topUp t p.P (hfresh l rfl) (Nat.le_refl _)⟩
  | keyTerminal => exact absurd rfl hnot
  | checkpointConvicted h => exact absurd rfl (hnotPending h)

/-! ## T1 — the checkpoint cannot roll back -/

/-- **T1a.** No step between live states decreases the sequence. -/
theorem T1_sn_monotone (p : Params) (env : Env) {a : Action} {t : Slot} {l l' : Live} {f : Flow}
    (h : Step p env a t (.checkpointLive l) f (.checkpointLive l')) : l.sn ≤ l'.sn := by
  cases h <;> first | exact Nat.le_of_lt ‹l.sn < _› | exact Nat.le_refl _

/-- **T1b.** Every rotation strictly increases the sequence. -/
theorem T1_rotate_strict (p : Params) (env : Env) {t : Slot} {l l' : Live} {f : Flow}
    {sn' : Seq} {op : BondOp} {payee : Addr}
    (h : Step p env (.rotate sn' op payee) t (.checkpointLive l) f (.checkpointLive l')) : l.sn < l'.sn := by
  cases h <;> exact ‹l.sn < _›

/-- **T1d.** No step decreases the sequence a state records, across every
state that records one: the convicted state records the convicted
checkpoint's own sequence. `keyTerminal` records no sequence. -/
theorem T1_sn_monotone_all (p : Params) (env : Env) {a : Action} {t : Slot} {s s' : State} {f : Flow}
    (h : Step p env a t s f s') (n n' : Seq) (hn : s.sn? = some n) (hn' : s'.sn? = some n') : n ≤ n' := by
  cases h <;> simp_all [State.sn?, Live.hash] <;> omega'

/-- Along any trace, the sequence recorded never decreases between states
that record one, the convicted state included. -/
theorem trace_sn_monotone_all (p : Params) (env : Env) {t : Slot} {s s' : State}
    {es : List (Slot × Action)} (h : Trace p env t s es s') :
    ∀ n n', s.sn? = some n → s'.sn? = some n' → n ≤ n' := by
  induction h with
  | nil t s => intro n n' h1 h2; rw [h1] at h2; cases h2; exact Nat.le_refl _
  | @cons t₁ t₂ s₁ s₂ s₃ a f rest hle hs htail ih =>
    intro n n' h1 h2
    cases hm : s₂.sn? with
    | some m => exact Nat.le_trans (T1_sn_monotone_all p env hs n m h1 hm) (ih m n' hm h2)
    | none =>
      have hconv : s₂ = .keyTerminal := by cases hs <;> simp_all [State.sn?]
      subst hconv
      have := trace_from_key_terminal p env htail
      subst this
      simp [State.sn?] at h2

/-- **T1c.** Along any trace between live states the sequence never
decreases. -/
theorem T1_trace_sn_monotone (p : Params) (env : Env) {t : Slot} {l l' : Live}
    {es : List (Slot × Action)} (h : Trace p env t (.checkpointLive l) es (.checkpointLive l')) : l.sn ≤ l'.sn := by
  exact trace_sn_monotone_all p env h l.sn l'.sn rfl rfl

/-! ## T2 — keys change only by rotation -/

/-- **T2.** The epoch changes only under a rotation, and then by one. -/
theorem T2_epoch_only_by_rotation (p : Params) (env : Env) {a : Action} {t : Slot} {l l' : Live} {f : Flow}
    (h : Step p env a t (.checkpointLive l) f (.checkpointLive l')) (hne : l'.epoch ≠ l.epoch) :
    a.actor = .nextKeys ∧ l'.epoch = l.epoch + 1 := by
  cases h <;> simp_all [Action.actor]

/-! ## T3 — poison is epoch-local -/

/-- **T3a.** A rotation always yields an unpoisoned state. -/
theorem T3_rotation_clears (p : Params) (env : Env) {t : Slot} {l l' : Live} {f : Flow}
    {sn' : Seq} {op : BondOp} {payee : Addr}
    (h : Step p env (.rotate sn' op payee) t (.checkpointLive l) f (.checkpointLive l')) : l'.poisoned = false := by
  cases h <;> rfl

/-- **T3b.** Only a rotation clears the poison. -/
theorem T3_only_rotation_clears (p : Params) (env : Env) {a : Action} {t : Slot} {l l' : Live} {f : Flow}
    (h : Step p env a t (.checkpointLive l) f (.checkpointLive l'))
    (hp : l.poisoned = true) (hc : l'.poisoned = false) : a.actor = .nextKeys := by
  cases h <;> simp_all [Action.actor]

/-- **T3c.** Only the poison sets it, from a clean state, and it changes
nothing else. -/
theorem T3_only_poison_sets (p : Params) (env : Env) {a : Action} {t : Slot} {l l' : Live} {f : Flow}
    (h : Step p env a t (.checkpointLive l) f (.checkpointLive l'))
    (hset : l.poisoned = false) (hset' : l'.poisoned = true) :
    a = .poison ∧ l' = { l with poisoned := true } ∧ f = {} := by
  cases h <;> simp_all

/-- The poison bit along a trace from a live checkpoint is the fold of the
actions over the starting bit. -/
theorem trace_poison_fold (p : Params) (env : Env) {t : Slot} {s s' : State}
    {es : List (Slot × Action)} (h : Trace p env t s es s') :
    ∀ l0 l, s = .checkpointLive l0 → s' = .checkpointLive l → l.poisoned = poisonAfter l0.poisoned es := by
  have gen : ∀ b : Bool, (∀ l0, s = .checkpointLive l0 → b = l0.poisoned) →
      ∀ l, s' = .checkpointLive l → l.poisoned = poisonAfter b es := by
    induction h with
    | nil t s => intro b hb l h2; subst h2; exact (hb l rfl).symm
    | cons hle hs htail ih =>
      intro b hb l h2
      cases hs with
      | register => exact ih false (fun l0 h0 => by cases h0; rfl) l h2
      | rotateKeepPaid => exact ih false (fun l0 h0 => by cases h0; rfl) l h2
      | rotateKeepUnpaid => exact ih false (fun l0 h0 => by cases h0; rfl) l h2
      | rotateDepositPaid => exact ih false (fun l0 h0 => by cases h0; rfl) l h2
      | rotateDepositUnpaid => exact ih false (fun l0 h0 => by cases h0; rfl) l h2
      | poison => exact ih true (fun l0 h0 => by cases h0; rfl) l h2
      | freeze => exact ih b (fun l0 h0 => by cases h0; exact (hb _ rfl).trans rfl) l h2
      | topUp => exact ih b (fun l0 h0 => by cases h0; exact (hb _ rfl).trans rfl) l h2
      | convict =>
        have := trace_from_checkpoint_convicted p env htail
        subst this
        cases h2
  intro l0 l h1 h2
  exact gen l0.poisoned (fun l0' h' => by subst h1; cases h'; rfl) l h2

/-- **T3d.** Along any trace from `keyUnknown`, the checkpoint is poisoned
exactly when the last epoch-relevant action was a poison. -/
theorem T3_epoch_local (p : Params) (env : Env) {t : Slot} {es : List (Slot × Action)} {l : Live}
    (h : Trace p env t .keyUnknown es (.checkpointLive l)) :
    l.poisoned = poisonSinceLastRotation es := by
  cases h with
  | cons hle hs htail =>
    cases hs with
    | register =>
      have := trace_poison_fold p env htail _ l rfl rfl
      simpa [poisonSinceLastRotation, poisonAfter] using this

/-! ## T4 — poisoned keys can only be rotated; a thief of the current keys cannot rotate or freeze -/

/-- **T4a.** From a poisoned state the current quorum can do nothing, and no
proof can freeze it. -/
theorem T4_poisoned_blocks_quorum_and_freeze (p : Params) (env : Env) {a : Action} {t : Slot}
    {l : Live} {f : Flow} {s' : State}
    (h : Step p env a t (.checkpointLive l) f s') (hp : l.poisoned = true) :
    a.actor ≠ .currentQuorum ∧ (∀ sn' payee, a ≠ .freeze sn' payee) := by
  cases h <;> simp_all [Action.actor]

/-- **T4b.** From a poisoned state, nothing but the next keys yields a
consumable state. -/
theorem T4_poisoned_nonrotation_inert (p : Params) (env : Env) {a : Action} {t t' : Slot}
    {l : Live} {f : Flow} {s' : State}
    (h : Step p env a t (.checkpointLive l) f s') (hp : l.poisoned = true) (hn : a.actor ≠ .nextKeys) :
    ¬ consumableState p t' s' := by
  cases h <;> simp_all [Action.actor, consumableState]

/-- **T4c.** The current keys' only Cardano power is the poison: whatever
the current quorum signs, the step is a poison (D-036). -/
theorem T4_current_quorum_only_poisons (p : Params) (env : Env) {a : Action} {t : Slot} {s s' : State}
    {f : Flow} (h : Step p env a t s f s') (hq : a.actor = .currentQuorum) : a = .poison := by
  cases h <;> simp_all [Action.actor]

/-- **T4d.** A thief of the current keys cannot act as the next keys: when
the next keys of the checkpoint's key state never signed a rotation, no
step from that checkpoint is by the next keys and none freezes it —
whatever the current keys sign. What is left is the poison, a top-up and a
conviction. -/
theorem T4_current_key_thief_cannot_rotate_or_freeze (p : Params) (env : Env) {a : Action} {t : Slot}
    {l : Live} {f : Flow} {s' : State}
    (hthief : ∀ sn', env.rotationTo l.epoch l.sn sn' = false)
    (hfreeze : ∀ sn', env.freezeTo l.epoch l.sn sn' = false)
    (h : Step p env a t (.checkpointLive l) f s') :
    a.actor ≠ .nextKeys ∧ (∀ sn' payee, a ≠ .freeze sn' payee) := by
  cases h <;> simp_all [Action.actor]

/-! ## T5 — totality: every ruled transition is enabled when its evidence is -/

/-- **T5a.** Given a valid witnessed rotation, both bond options are enabled
whatever the pool holds (payment is never a gate, T14) and whether or not the
checkpoint is frozen: a keep needs no signature, a deposit needs the new
keys' signature on it (D-038). -/
theorem T5_every_bond_option (p : Params) (env : Env) (t : Slot) (l : Live) (sn' : Seq)
    (payee : Addr) (hev : env.rotationTo l.epoch l.sn sn' = true) (hsn : l.sn < sn') :
    ∀ (op : BondOp), env.bondOpOk (l.epoch + 1) op = true →
      ∃ (f : Flow) (l' : Live), Step p env (.rotate sn' op payee) t (.checkpointLive l) f (.checkpointLive l') := by
  intro op hauth
  cases op with
  | keep =>
    by_cases hpay : p.P ≤ l.pool
    · exact ⟨_, _, Step.rotateKeepPaid t sn' payee hev hsn hpay⟩
    · exact ⟨_, _, Step.rotateKeepUnpaid t sn' payee hev hsn (Nat.lt_of_not_le hpay)⟩
  | deposit =>
    by_cases hpay : p.P ≤ l.pool
    · exact ⟨_, _, Step.rotateDepositPaid t sn' payee hev hsn hauth hpay⟩
    · exact ⟨_, _, Step.rotateDepositUnpaid t sn' payee hev hsn hauth (Nat.lt_of_not_le hpay)⟩

/-- **T5j.** A keep is exactly the rotated datum with the premium: the flow
is the premium to the payee and nothing else, the state is `Live.rotated`
— which ties the helper the next two statements use to the constructors'
field-by-field conclusions. -/
theorem T5_keep_is_rotated (p : Params) (env : Env) {t : Slot} {l : Live} {f : Flow} {s' : State}
    {sn' : Seq} {payee : Addr}
    (hk : Step p env (.rotate sn' .keep payee) t (.checkpointLive l) f s') :
    f = { hunter := p.premium l payee } ∧ s' = .checkpointLive (l.rotated p sn') := by
  cases hk with
  | rotateKeepPaid _ _ _ hev hsn hpay =>
    simp [Params.premium, Live.rotated, hpay]
  | rotateKeepUnpaid _ _ _ hev hsn hnopay =>
    simp [Params.premium, Live.rotated, Nat.not_le.mpr hnopay]

/-- **T5h.** D-040: a deposit is a no-op on full bonds. Every licensed
deposit from an unfrozen checkpoint is keep-shaped — from the deposit step
alone, whatever else the keys did or did not sign: it brings nothing, pays
the premium as a keep would, leaves the rotated datum with the freeze bit
clear, and resets nothing (`bornAt` unchanged). -/
theorem T5_deposit_on_full_is_keep (p : Params) (env : Env) {t : Slot} {l : Live} {f : Flow}
    {s' : State} {sn' : Seq} {payee : Addr}
    (hfull : l.frozen = false)
    (hd : Step p env (.rotate sn' .deposit payee) t (.checkpointLive l) f s') :
    f = { hunter := p.premium l payee } ∧ f.bIn = 0 ∧ f.dregIn = 0 ∧ f.poolIn = 0 ∧
    s' = .checkpointLive (l.rotated p sn') ∧
    ∃ l', s' = .checkpointLive l' ∧ l'.bornAt = l.bornAt ∧ l'.frozen = false ∧ l'.sn = sn' ∧
      l'.epoch = l.epoch + 1 ∧ l'.poisoned = false ∧ l'.refundTo = l.refundTo ∧
      ((p.P ≤ l.pool ∧ f.hunter = some { addr := payee, pool := p.P } ∧ l'.pool + p.P = l.pool) ∨
       (l.pool < p.P ∧ f.hunter = none ∧ l'.pool = l.pool)) := by
  cases hd with
  | rotateDepositPaid _ _ _ hev hsn hauth hpay =>
    refine ⟨?_, ?_, rfl, rfl, ?_, _, rfl, rfl, rfl, rfl, rfl, rfl, rfl, Or.inl ⟨hpay, ?_, ?_⟩⟩
    · simp [Params.premium, Live.bHeld, hfull, hpay]
    · simp [Live.bHeld, hfull]
    · simp [Live.rotated, hfull, hpay]
    · simp []
    · simp; omega'
  | rotateDepositUnpaid _ _ _ hev hsn hauth hnopay =>
    refine ⟨?_, ?_, rfl, rfl, ?_, _, rfl, rfl, rfl, rfl, rfl, rfl, rfl, Or.inr ⟨hnopay, ?_, rfl⟩⟩
    · simp [Params.premium, Live.bHeld, hfull, Nat.not_le.mpr hnopay]
    · simp [Live.bHeld, hfull]
    · simp [Live.rotated, hfull, Nat.not_le.mpr hnopay]
    · simp []

/-- **T5b.** Given the quorum, an unpoisoned state can be poisoned. -/
theorem T5_poison_enabled (p : Params) (env : Env) (t : Slot) (l : Live)
    (hq : env.quorum l.epoch = true) (hclean : l.poisoned = false) :
    ∃ l', Step p env .poison t (.checkpointLive l) {} (.checkpointLive l') := by
  exact ⟨_, Step.poison t hq hclean⟩

/-- **T5c.** Given a later witnessed rotation, a short pool, the freeze bond
held and no poison, the freeze is enabled. -/
theorem T5_freeze_enabled (p : Params) (env : Env) (t : Slot) (l : Live) (sn' : Seq) (payee : Addr)
    (hev : env.freezeTo l.epoch l.sn sn' = true) (hsn : l.sn < sn')
    (hpool : l.pool < p.P) (hb : l.frozen = false) (hclean : l.poisoned = false) :
    ∃ (f : Flow) (l' : Live), Step p env (.freeze sn' payee) t (.checkpointLive l) f (.checkpointLive l') := by
  exact ⟨_, _, Step.freeze t sn' payee hev hsn hpool hb hclean⟩

/-- Given Every parameter, slot, source state, payee and commitment in the exact type; the enabled statements additionally assume concrete duplicity at that source state and a commitment entitling the payee at that slot.
When Execute the local conviction transition, or compare it to its complete guard in the iff statements.
Then The exact existing component flow and concrete duplicity guard remain; the target is checkpoint convicted at the source hash. Both iff directions remain obligations. Enabled clauses are local applicability only, not a claim that an arbitrary economic request can be booked. -/
theorem T5_convict_enabled (p : Params) (env : Env) (t : Slot) (l : Live) (payee : Addr)
    (c : Commitment) (hdup : env.acceptsRival l.epoch l.sn = true)
    (hent : c.entitles env l payee t) :
    ∃ f, Step p env (.convict payee c) t (.checkpointLive l) f (.checkpointConvicted l.hash) := by
  exact ⟨_, Step.convict t payee c hdup hent⟩

/-- **T5g.** D-038's empty message: a keep needs no signature at all — given
the witnessed rotation it is enabled under every environment, whatever the
new keys did or did not sign. -/
theorem T5_keep_needs_no_intent (p : Params) (env : Env) (t : Slot) (l : Live) (sn' : Seq) (payee : Addr)
    (hev : env.rotationTo l.epoch l.sn sn' = true) (hsn : l.sn < sn') :
    ∃ (f : Flow) (l' : Live), Step p env (.rotate sn' .keep payee) t (.checkpointLive l) f (.checkpointLive l') := by
  by_cases hpay : p.P ≤ l.pool
  · exact ⟨_, _, Step.rotateKeepPaid t sn' payee hev hsn hpay⟩
  · exact ⟨_, _, Step.rotateKeepUnpaid t sn' payee hev hsn (Nat.lt_of_not_le hpay)⟩

/-! ## T6 — value: three components that never mix -/

/-- Given Every successful Step over arbitrary states, actions, time, environment and Params.
When Observe before/after holdings and addressed flow.
Then Each of D, B and pool satisfies its own full incoming = retained + refund + hunter + convictor equality. No component is used as an undeclared min-ADA or fee source. -/
theorem T6_component_conservation (p : Params) (env : Env) {a : Action} {t : Slot} {s s' : State} {f : Flow}
    (h : Step p env a t s f s') :
    s.dregHeld p + f.dregIn = s'.dregHeld p + Payment?.dreg f.refund + Payment?.dreg f.hunter + Payment?.dreg f.convictor ∧
    s.bHeld p + f.bIn = s'.bHeld p + Payment?.b f.refund + Payment?.b f.hunter + Payment?.b f.convictor ∧
    s.poolHeld + f.poolIn = s'.poolHeld + Payment?.pool f.refund + Payment?.pool f.hunter + Payment?.pool f.convictor := by
  cases h <;> simp_all [State.dregHeld, State.bHeld, State.poolHeld, Live.bHeld, Payment?.dreg, Payment?.b, Payment?.pool] <;> (try (split <;> simp_all)) <;> omega'

/-- Given Every parameter/environment/action/time/state/flow and an actual local Step.
When Inspect D payments to hunter, refund and convictor.
Then Hunter receives zero D; every nonzero refund is exactly D from a D-holding source to a zero-D successor; every nonzero convictor payment is exactly D from a D-holding live source, and the successor is the convicted checkpoint at that same source hash. All original amount/source/non-fee clauses remain. -/
theorem T6_dreg_never_a_fee (p : Params) (env : Env) {a : Action} {t : Slot} {s s' : State} {f : Flow}
    (h : Step p env a t s f s') :
    Payment?.dreg f.hunter = 0 ∧
    (Payment?.dreg f.refund ≠ 0 → Payment?.dreg f.refund = p.D ∧ s.dregHeld p = p.D ∧ s'.dregHeld p = 0) ∧
    (Payment?.dreg f.convictor ≠ 0 → Payment?.dreg f.convictor = p.D ∧ s.dregHeld p = p.D ∧ ∃ l, s = .checkpointLive l ∧ s' = .checkpointConvicted l.hash) := by
  cases h <;> simp_all [State.dregHeld, Payment?.dreg]

/-- **T6h.** No unbonded on-chain state (D-040): between live states the
conviction bond neither enters nor leaves — a live checkpoint holds it
in full before and after every step that keeps the UTxO. -/
theorem T6_dreg_never_moves_between_checkpoint_live_states (p : Params) (env : Env) {a : Action} {t : Slot}
    {l l' : Live} {f : Flow} (h : Step p env a t (.checkpointLive l) f (.checkpointLive l')) :
    f.dregIn = 0 ∧ Payment?.dreg f.refund = 0 ∧ Payment?.dreg f.hunter = 0 ∧ Payment?.dreg f.convictor = 0 := by
  cases h <;> simp_all [Payment?.dreg]

/-- **T6c.** The conviction bond enters only at the birth, the registration,
and then in full, together with the freeze bond. -/
theorem T6_dreg_enters_only_at_birth (p : Params) (env : Env) {a : Action} {t : Slot} {s s' : State} {f : Flow}
    (h : Step p env a t s f s') (hin : f.dregIn ≠ 0) :
    (∃ refund pool0, a = .register refund pool0 ∧ s = .keyUnknown) ∧
    f.dregIn = p.D ∧ f.bIn = p.B ∧ ∃ l', s' = .checkpointLive l' ∧ l'.frozen = false ∧ l'.bornAt = t := by
  cases h <;> first
    | exact ⟨⟨_, _, rfl, rfl⟩, rfl, rfl, _, rfl, rfl, rfl⟩
    | exact (hin rfl).elim

/-- **T6d.** The refund address is fixed: no step between live states
changes `refundTo`, whoever acts and whatever the keys sign. -/
theorem T6_refund_fixed (p : Params) (env : Env) {a : Action} {t : Slot} {l l' : Live} {f : Flow}
    (h : Step p env a t (.checkpointLive l) f (.checkpointLive l')) : l'.refundTo = l.refundTo := by
  cases h <;> rfl

/-- A step from a live checkpoint leads to a live one with the same refund
address, or to a convicted one. -/
theorem step_from_checkpoint_live_keeps_refund (p : Params) (env : Env) {a : Action} {t : Slot} {l : Live}
    {f : Flow} {s' : State} (h : Step p env a t (.checkpointLive l) f s') :
    (∃ l', s' = .checkpointLive l' ∧ l'.refundTo = l.refundTo) ∨ ∃ k, s' = .checkpointConvicted k := by
  cases h with
  | convict => exact Or.inr ⟨_, rfl⟩
  | _ => exact Or.inl ⟨_, rfl, rfl⟩

/-- **T6i.** Along any trace between live states the refund address never
changes. -/
theorem T6_refund_fixed_along_trace (p : Params) (env : Env) {t : Slot} {l l' : Live}
    {es : List (Slot × Action)} (h : Trace p env t (.checkpointLive l) es (.checkpointLive l')) :
    l'.refundTo = l.refundTo := by
  have gen : ∀ {t : Slot} {s s'' : State} {es : List (Slot × Action)}, Trace p env t s es s'' →
      ∀ l l', s = .checkpointLive l → s'' = .checkpointLive l' → l'.refundTo = l.refundTo := by
    intro t s s'' es h
    induction h with
    | nil t s => intro l l' h1 h2; rw [h1] at h2; cases h2; rfl
    | cons hle hs htail ih =>
      intro l l' h1 h2
      subst h1
      rcases step_from_checkpoint_live_keeps_refund p env hs with ⟨l1, rfl, hr⟩ | ⟨k, rfl⟩
      · exact (ih l1 l' rfl h2).trans hr
      · rw [trace_from_checkpoint_convicted p env htail] at h2; cases h2
  exact gen h l l' rfl rfl

/-- **T6j.** Every live checkpoint holds the refund address its registration
named: a trace from `keyUnknown` to a live checkpoint starts with the registration,
and that registration's address is the one held. -/
theorem T6_refund_is_registration_address (p : Params) (env : Env) {t : Slot} {l : Live}
    {es : List (Slot × Action)} (h : Trace p env t .keyUnknown es (.checkpointLive l)) :
    ∃ t0 pool0 rest, es = (t0, .register l.refundTo pool0) :: rest := by
  cases h with
  | cons hle hs htail =>
    cases hs with
    | register =>
      rw [T6_refund_fixed_along_trace p env htail]
      exact ⟨_, _, _, rfl⟩

/-- **T6k.** Conviction pays the registration's refund address: from a
checkpoint registered with refund address `r`, whatever rotations, poisons,
freezes and top-ups followed, a conviction pays the freeze bond held and the
whole pool to exactly `r`. -/
theorem T6_conviction_refunds_registration_address (p : Params) (env : Env) {t t0 now : Slot}
    {r : Addr} {pool0 : Value} {rest : List (Slot × Action)} {l : Live} {payee : Addr}
    {c : Commitment} {f : Flow} {s' : State}
    (h : Trace p env t .keyUnknown ((t0, .register r pool0) :: rest) (.checkpointLive l))
    (hc : Step p env (.convict payee c) now (.checkpointLive l) f s') :
    f.refund = some { addr := r, b := l.bHeld p, pool := l.pool } := by
  cases h with
  | cons hle hs htail =>
    cases hs with
    | register =>
      have hr := T6_refund_fixed_along_trace p env htail
      cases hc
      simp only at hr
      rw [hr]

/-- **T6e.** The freeze bond moves between live states only by a rotation
(the deposit) or a freeze; poison and top-up move no bond. -/
theorem T6_frozen_flips_only_by_rotation_or_freeze (p : Params) (env : Env) {a : Action} {t : Slot}
    {l l' : Live} {f : Flow}
    (h : Step p env a t (.checkpointLive l) f (.checkpointLive l')) (hne : l'.frozen ≠ l.frozen) :
    a.actor = .nextKeys ∨ (∃ sn' payee, a = .freeze sn' payee) := by
  cases h <;> simp_all [Action.actor]

/-- **T6f.** A deposit is authorized by the keys of the epoch the rotation
opens (D-038): it carries the new keys' signature on that deposit. A relayer
with public data alone can land a keep and nothing else. -/
theorem T6_deposit_requires_new_keys (p : Params) (env : Env) {t : Slot} {l : Live} {f : Flow}
    {s' : State} {sn' : Seq} {payee : Addr}
    (h : Step p env (.rotate sn' .deposit payee) t (.checkpointLive l) f s') :
    env.depositAuthorized (l.epoch + 1) = true := by
  cases h with
  | rotateDepositPaid _ _ _ hev hsn hauth hpay => exact hauth
  | rotateDepositUnpaid _ _ _ hev hsn hauth hnopay => exact hauth

/-- **T6g.** Without the new keys' signature nothing but a keep lands: if the
keys of epoch `e + 1` signed no deposit, every next-keys step from epoch `e`
is a keep — a relayer cannot unfreeze. (There is no owner close to make; the
name is kept as the statement's identity.) -/
theorem T6_relayer_cannot_park_age_or_close (p : Params) (env : Env) {a : Action} {t : Slot} {l : Live}
    {f : Flow} {s' : State} (h : Step p env a t (.checkpointLive l) f s')
    (hno : env.depositAuthorized (l.epoch + 1) = false) (hact : a.actor = .nextKeys) :
    ∃ sn' payee, a = .rotate sn' .keep payee := by
  cases h with
  | rotateKeepPaid _ sn' payee hev hsn hpay => exact ⟨_, _, rfl⟩
  | rotateKeepUnpaid _ sn' payee hev hsn hnopay => exact ⟨_, _, rfl⟩
  | rotateDepositPaid _ sn' payee hev hsn hauth hpay => simp_all
  | rotateDepositUnpaid _ sn' payee hev hsn hauth hnopay => simp_all
  | poison => simp [Action.actor] at hact
  | freeze => simp [Action.actor] at hact
  | topUp => simp [Action.actor] at hact
  | convict => simp [Action.actor] at hact

/-! ## T7 — the state is the fold of the accepted actions -/

/-- Given All p/env/actions/times/states/flows/successors without additional reachability assumptions.
When Compare Step with executable stepFn.
Then Step holds iff stepFn returns precisely some(flow,successor), in both directions. -/
theorem T7_step_iff_stepFn (p : Params) (env : Env) {a : Action} {t : Slot} {s s' : State} {f : Flow} :
    Step p env a t s f s' ↔ stepFn p env a t s = some (f, s') := by
  constructor
  · intro h
    cases h <;> simp_all [stepFn, Env.bondOpOk]
  · intro h
    cases a with
    | register refund pool0 =>
      cases s with
      | keyUnknown =>
        simp only [stepFn] at h
        split at h
        · rename_i hpool
          simp only [Option.some.injEq, Prod.mk.injEq] at h
          obtain ⟨rfl, rfl⟩ := h
          exact Step.register _ _ _ hpool
        · simp at h
      | checkpointLive l => simp [stepFn] at h
      | keyTerminal => simp [stepFn] at h
      | checkpointConvicted hs => simp [stepFn] at h
    | rotate sn' op payee =>
      cases s with
      | checkpointLive l =>
        cases op with
        | keep =>
          simp only [stepFn, Env.bondOpOk] at h
          split at h
          · rename_i hc
            obtain ⟨hev, hsn, -⟩ := hc
            split at h
            · rename_i hpay
              simp only [Option.some.injEq, Prod.mk.injEq] at h
              obtain ⟨rfl, rfl⟩ := h
              exact Step.rotateKeepPaid _ _ _ hev hsn hpay
            · rename_i hnopay
              simp only [Option.some.injEq, Prod.mk.injEq] at h
              obtain ⟨rfl, rfl⟩ := h
              exact Step.rotateKeepUnpaid _ _ _ hev hsn (Nat.lt_of_not_le hnopay)
          · simp at h
        | deposit =>
          simp only [stepFn, Env.bondOpOk] at h
          split at h
          · rename_i hc
            obtain ⟨hev, hsn, hauth⟩ := hc
            split at h
            · rename_i hpay
              simp only [Option.some.injEq, Prod.mk.injEq] at h
              obtain ⟨rfl, rfl⟩ := h
              exact Step.rotateDepositPaid _ _ _ hev hsn hauth hpay
            · rename_i hnopay
              simp only [Option.some.injEq, Prod.mk.injEq] at h
              obtain ⟨rfl, rfl⟩ := h
              exact Step.rotateDepositUnpaid _ _ _ hev hsn hauth (Nat.lt_of_not_le hnopay)
          · simp at h
      | keyUnknown => simp [stepFn] at h
      | keyTerminal => simp [stepFn] at h
      | checkpointConvicted hs => simp [stepFn] at h
    | poison =>
      cases s with
      | checkpointLive l =>
        simp only [stepFn] at h
        split at h
        · rename_i hc
          obtain ⟨hq, hclean⟩ := hc
          simp only [Option.some.injEq, Prod.mk.injEq] at h
          obtain ⟨rfl, rfl⟩ := h
          exact Step.poison _ hq hclean
        · simp at h
      | keyUnknown => simp [stepFn] at h
      | keyTerminal => simp [stepFn] at h
      | checkpointConvicted hs => simp [stepFn] at h
    | freeze sn' payee =>
      cases s with
      | checkpointLive l =>
        simp only [stepFn] at h
        split at h
        · rename_i hc
          obtain ⟨hev, hsn, hpool, hb, hclean⟩ := hc
          simp only [Option.some.injEq, Prod.mk.injEq] at h
          obtain ⟨rfl, rfl⟩ := h
          exact Step.freeze _ _ _ hev hsn hpool hb hclean
        · simp at h
      | keyUnknown => simp [stepFn] at h
      | keyTerminal => simp [stepFn] at h
      | checkpointConvicted hs => simp [stepFn] at h
    | topUp x =>
      cases s with
      | checkpointLive l =>
        simp only [stepFn] at h
        split at h
        · rename_i hc
          obtain ⟨hfresh, hx⟩ := hc
          simp only [Option.some.injEq, Prod.mk.injEq] at h
          obtain ⟨rfl, rfl⟩ := h
          exact Step.topUp _ _ hfresh hx
        · simp at h
      | keyUnknown => simp [stepFn] at h
      | keyTerminal => simp [stepFn] at h
      | checkpointConvicted hs => simp [stepFn] at h
    | convict payee c =>
      cases s with
      | checkpointLive l =>
        simp only [stepFn] at h
        split at h
        · rename_i hc
          obtain ⟨hdup, hent⟩ := hc
          simp only [Option.some.injEq, Prod.mk.injEq] at h
          obtain ⟨rfl, rfl⟩ := h
          exact Step.convict _ _ _ hdup hent
        · simp at h
      | keyUnknown => simp [stepFn] at h
      | keyTerminal => simp [stepFn] at h
      | checkpointConvicted hs => simp [stepFn] at h

/-- Given All p/env/start-time/states and timestamped action lists.
When Compare Trace with replay.
Then Trace holds iff replay returns precisely the stated final state; timestamp and refusal semantics unchanged. -/
theorem T7_trace_iff_replay (p : Params) (env : Env) {t : Slot} {s s' : State} {es : List (Slot × Action)} :
    Trace p env t s es s' ↔ replay p env t s es = some s' := by
  constructor
  · intro h
    induction h with
    | nil => rfl
    | cons hle hs htail ih =>
      simp only [replay, hle, if_true]
      rw [(T7_step_iff_stepFn p env).1 hs]
      exact ih
  · intro h
    induction es generalizing t s with
    | nil =>
      simp only [replay, Option.some.injEq] at h
      subst h
      exact Trace.nil _ _
    | cons e rest ih =>
      obtain ⟨t', a⟩ := e
      simp only [replay] at h
      split at h
      · rename_i hle
        split at h
        · rename_i f s₁ hstep
          exact Trace.cons hle ((T7_step_iff_stepFn p env).2 hstep) (ih h)
        · simp at h
      · simp at h

/-! ## T8 — one incarnation per AID: the registry leaf over its three states (D-036, D-037, D-040) -/

/-- **T8a.** In every reachable system every leaf agrees with its state:
the leaf is exactly the identity-level projection of the UTxO's state. -/
theorem T8_leaf_agrees_with_state (p : Params) (env : SystemEnv) {s : Sys} (h : SysReach p env s) (aid : AID) :
    s.leaves aid = (s.states aid).leaf := by
  induction h with
  | init => rfl
  | step _ hs ih =>
    cases hs with
    | register event =>
      obtain ⟨x, now, refund, pool, f, st, rp, re, cfg, receipt, b, origin, _, _, _, _, _, rfl⟩ := event
      simp only [Sys.installOrigin, Sys.set]
      split <;> simp_all
    | «local» event =>
      obtain ⟨x, a, now, f, st, _, _, _, rfl⟩ := event
      simp only [Sys.retireRevealed_leaves, Sys.retireRevealed_states, Sys.set]
      split <;> simp_all
    | book event =>
      obtain ⟨x, h, origin, before, booked, booker, fee, b, f, entry,
        _, _, _, _, _, _, _, _, _, rfl⟩ := event
      exact ih
    | complete event =>
      obtain ⟨x, assoc, receipt, _, rfl⟩ := event
      simp only [Sys.finish, Sys.set]
      split <;> simp_all
    | openCommitment event =>
      obtain ⟨c, _, _, rfl⟩ := event
      exact ih
    | reveal event =>
      obtain ⟨c, now, _, _, _, rfl⟩ := event
      exact ih
    | sweep event =>
      obtain ⟨c, now, _, _, rfl⟩ := event
      exact ih

/-- Given Arbitrary reachable Checkpoint Sys and a successful local Step on the chosen AID with every typed parameter.
When Apply Sys.set to that local result.
Then The entire leaf function is unchanged iff Action.touchesLeaf is false. Only local registration has touchesLeaf=true; conviction is false. Making the key terminal is a separate associated system event, not a local Action. -/
theorem T8_edges_leave_the_leaf (p : Params) (env : SystemEnv) {s : Sys} {aid : AID} {a : Action} {now : Slot}
    {f : Flow} {st' : State} (hs : SysReach p env s) (hstep : Step p (env aid) a now (s.states aid) f st') :
    (s.set aid st').leaves = s.leaves ↔ a.touchesLeaf = false := by
  have hag := T8_leaf_agrees_with_state p env hs aid
  generalize hst : s.states aid = st at hstep hag
  constructor
  · intro heq
    have h1 := congrFun heq aid
    simp only [Sys.set] at h1
    rw [hag] at h1
    cases hstep <;> simp_all [State.leaf, Action.touchesLeaf]
  · intro hf
    funext a
    simp only [Sys.set]
    split
    · rename_i h; subst h; rw [hag]; cases hstep <;> simp_all [State.leaf, Action.touchesLeaf]
    · rfl

/-- **T8c.** In every reachable system, an AID with a state other than
`keyUnknown` has a leaf: keyActive or keyTerminal — the token was minted once
by a registration under an absence proof and the leaf never returns to
keyUnknown. -/
theorem T8_present_implies_registered (p : Params) (env : SystemEnv) {s : Sys} (h : SysReach p env s)
    (aid : AID) (hne : s.states aid ≠ .keyUnknown) : s.leaves aid ≠ .keyUnknown := by
  have hag := T8_leaf_agrees_with_state p env h aid
  rw [hag]
  generalize hst : s.states aid = st at hne
  cases st <;> simp_all [State.leaf]

/-- Given All p/env/reachable system s and AID; no assumption of live eligibility.
When Observe the key and application state.
Then keyActive iff checkpointLive or checkpointConvicted, in both directions; keyTerminal implies completed conviction. The convicted payload retains the recorded key state; once booked, its system association retains the whole request. -/
theorem T8_leaf_states (p : Params) (env : SystemEnv) {s : Sys} (h : SysReach p env s) (aid : AID) :
    (s.leaves aid = .keyActive ↔
      (∃ l, s.states aid = .checkpointLive l) ∨
      (∃ pending, s.states aid = .checkpointConvicted pending)) ∧
    (s.leaves aid = .keyTerminal → s.states aid = .keyTerminal) := by
  have hag := T8_leaf_agrees_with_state p env h aid
  rw [hag]
  cases hst : s.states aid <;> simp [State.leaf]

/-- Given All p/env/s/aid with SysReach p env s.
When Observe State.hasOutput and the leaf.
Then Output existence iff active key, including checkpointLive and checkpointConvicted. The convicted output retains the representative until the booking; completed conviction has neither output nor active key. -/
theorem T8_utxo_iff_active (p : Params) (env : SystemEnv) {s : Sys} (h : SysReach p env s) (aid : AID) :
    (s.states aid).hasOutput = true ↔ s.leaves aid = .keyActive := by
  have hag := T8_leaf_agrees_with_state p env h aid
  rw [hag]
  cases hst : s.states aid <;> simp [State.leaf, State.hasOutput]

/-- Given Arbitrary reachable Checkpoint Sys, actual system step and AID.
When Observe that AID after the step.
Then A leaf that is not keyUnknown never becomes keyUnknown, and a keyTerminal leaf remains keyTerminal. Registration-origin and booking-association events preserve the same lifecycle clauses. -/
theorem T8_leaf_never_key_unknown_again (p : Params) (env : SystemEnv) {s s' : Sys} (hs : SysReach p env s)
    (h : SysStep p env s s') (aid : AID) :
    (s.leaves aid ≠ .keyUnknown → s'.leaves aid ≠ .keyUnknown) ∧
    (s.leaves aid = .keyTerminal → s'.leaves aid = .keyTerminal) := by
  have hag := T8_leaf_agrees_with_state p env hs aid
  have key : ∀ (aid₀ : AID) (a : Action) (now : Slot) (f : Flow) (st' : State),
      Step p (env aid₀) a now (s.states aid₀) f st' →
      (s.leaves aid ≠ .keyUnknown → (s.set aid₀ st').leaves aid ≠ .keyUnknown) ∧
      (s.leaves aid = .keyTerminal → (s.set aid₀ st').leaves aid = .keyTerminal) := by
    intro aid₀ a now f st' hstep
    by_cases heq : aid = aid₀
    · subst heq
      generalize hst : s.states aid = st at hstep hag
      cases hstep <;> simp_all [Sys.set, State.leaf]
    · simp [Sys.set, heq]
  cases h with
  | register event =>
    obtain ⟨x, now, refund, pool, f, st, rp, re, cfg, receipt, b, origin, _, _, step, _, _, rfl⟩ := event
    exact key _ _ _ _ _ step
  | «local» event =>
    obtain ⟨x, a, now, f, st, _, step, _, rfl⟩ := event
    simpa only [Sys.retireRevealed_leaves] using key _ _ _ _ _ step
  | book event =>
    obtain ⟨x, h, origin, before, booked, booker, fee, b, f, entry,
      _, _, _, _, _, _, _, _, _, rfl⟩ := event
    exact ⟨id, id⟩
  | complete event =>
    obtain ⟨x, assoc, receipt, _, rfl⟩ := event
    by_cases equal : aid = x
    · simp [Sys.finish, Sys.set, equal, State.leaf]
    · simp [Sys.finish, Sys.set, equal]
  | openCommitment event =>
    obtain ⟨c, _, _, rfl⟩ := event
    exact ⟨id, id⟩
  | reveal event =>
    obtain ⟨c, now, _, _, _, rfl⟩ := event
    exact ⟨id, id⟩
  | sweep event =>
    obtain ⟨c, now, _, _, rfl⟩ := event
    exact ⟨id, id⟩

/-- Given All p/env/reachable s/aid, and all action data, times, flows and successors in each quantified clause.
When A registration succeeds.
Then Registration requires the previously unknown key. There is no other minting step. Same-token identity is separately checked in Registry. -/
theorem T8_mint_once (p : Params) (env : SystemEnv) {s : Sys} (h : SysReach p env s) (aid : AID) :
    (∀ refund pool0 now f st', Step p (env aid) (.register refund pool0) now (s.states aid) f st' →
      s.leaves aid = .keyUnknown) := by
  have hag := T8_leaf_agrees_with_state p env h aid
  intro refund pool0 now f st' hstep
  generalize hst : s.states aid = st at hstep hag
  cases hstep
  simpa [State.leaf] using hag

/-- **T8j.** A freeze and a conviction are proof-bearing: their actor is the
evidence class — never `anyone` (D-036, D-037). -/
theorem T8_freeze_and_convict_actors_are_proof (sn' : Seq) (payee : Addr) (c : Commitment) :
    (Action.freeze sn' payee).actor = .proof ∧ (Action.convict payee c).actor = .proof := by
  exact ⟨rfl, rfl⟩

/-- Given Arbitrary Checkpoint parameters and environment, before/after abstract Sys and actual SysStep.
When Classify the system transition.
Then Exactly the fully defined RegistrationEvent, LocalEvent, BookingEvent, CompletionEvent, OpenEvent, RevealEvent or SweepEvent holds. Local lifecycle clauses remain complete; registration binds the actual origin, booking fixes its pending association, completion checks the stored context, history, hash, full entry, reference and alias, and the three commitment events open, reveal or sweep one commitment. Full mixed Registry effects are separate from this focused Checkpoint observation. -/
theorem T8_sysstep_partition (p : Params) (env : SystemEnv) {s s' : Sys}
    (h : SysStep p env s s') :
    RegistrationEvent p env s s' ∨ LocalEvent p env s s' ∨
      BookingEvent s s' ∨ CompletionEvent s s' ∨
      OpenEvent s s' ∨ RevealEvent s s' ∨ SweepEvent s s' := by
  cases h with
  | register event => exact Or.inl event
  | «local» event => exact Or.inr (Or.inl event)
  | book event => exact Or.inr (Or.inr (Or.inl event))
  | complete event => exact Or.inr (Or.inr (Or.inr (Or.inl event)))
  | openCommitment event => exact Or.inr (Or.inr (Or.inr (Or.inr (Or.inl event))))
  | reveal event => exact Or.inr (Or.inr (Or.inr (Or.inr (Or.inr (Or.inl event)))))
  | sweep event => exact Or.inr (Or.inr (Or.inr (Or.inr (Or.inr (Or.inr event)))))

/-! ## T9 — juvenility is consumer policy -/

/-- Given All Params, slots and State values.
When Evaluate the Boolean and proposition.
Then Boolean is true iff the full proposition holds, both directions; the explicit convicted branch remains false. -/
theorem consumableStateB_iff (p : Params) (now : Slot) (s : State) :
    consumableStateB p now s = true ↔ consumableState p now s := by
  cases s <;> simp [consumableStateB, consumableState, and_assoc]

/-- **T9.** No transition depends on `W`: the registry's grace window is not
this machine's, and this machine has none. -/
theorem T9_juvenility_is_consumer_only (p : Params) (env : Env) (W' : Nat) {a : Action} {t : Slot}
    {s s' : State} {f : Flow} :
    Step p env a t s f s' ↔ Step { p with W := W' } env a t s f s' := by
  constructor <;> intro h <;> cases h <;> first
    | exact Step.register _ _ _ ‹_›
    | exact Step.rotateKeepPaid _ _ _ ‹_› ‹_› ‹_›
    | exact Step.rotateKeepUnpaid _ _ _ ‹_› ‹_› ‹_›
    | exact Step.rotateDepositPaid _ _ _ ‹_› ‹_› ‹_› ‹_›
    | exact Step.rotateDepositUnpaid _ _ _ ‹_› ‹_› ‹_› ‹_›
    | exact Step.poison _ ‹_› ‹_›
    | exact Step.freeze _ _ _ ‹_› ‹_› ‹_› ‹_› ‹_›
    | exact Step.topUp _ _ ‹_› ‹_›
    | exact Step.convict _ _ _ ‹_› ‹_›

/-! ## T10 — a frozen checkpoint is inert to everyone but the next keys; an exited one holds no bonds or pool -/

/-- **T10a.** If the freeze bond is missing, no step by anyone but the next
keys yields a consumable state. -/
theorem T10_inert_without_next_keys (p : Params) (env : Env) {a : Action} {t t' : Slot} {l : Live} {f : Flow}
    {s' : State} (h : Step p env a t (.checkpointLive l) f s')
    (hfrozen : l.frozen = true) (hnot : a.actor ≠ .nextKeys) :
    ¬ consumableState p t' s' := by
  cases h <;> simp_all [Action.actor, consumableState]

/-- **T10b.** Only a depositing rotation restores consumability to a frozen
checkpoint, and it does not restart juvenility (D-040: the deposit is the
unfreeze, not a bonding). -/
theorem T10_only_deposit_restores (p : Params) (env : Env) {a : Action} {t t' : Slot} {l : Live} {f : Flow}
    {s' : State} (h : Step p env a t (.checkpointLive l) f s')
    (hfrozen : l.frozen = true) (hc : consumableState p t' s') :
    (∃ sn' payee, a = .rotate sn' .deposit payee) ∧
    ∃ l', s' = .checkpointLive l' ∧ l'.frozen = false ∧ l'.bornAt = l.bornAt ∧ f.bIn = p.B := by
  cases h <;> first
    | exact ⟨⟨_, _, rfl⟩, _, rfl, rfl, rfl, by simp [Live.bHeld, hfrozen]⟩
    | (exfalso; simp_all [consumableState])

/-- **T10c.** The current quorum never produces a consumable state: its only
move is the poison. -/
theorem T10_current_quorum_never_restores (p : Params) (env : Env) {a : Action} {t t' : Slot} {l : Live}
    {f : Flow} {s' : State} (h : Step p env a t (.checkpointLive l) f s') (hq : a.actor = .currentQuorum) :
    ¬ consumableState p t' s' := by
  cases h <;> simp_all [Action.actor, consumableState]

/-- **T10e.** Both bonds are positive, so the bond states are observable in
value: a live checkpoint holds the conviction bond and neither a convicted
checkpoint nor that of a terminal key holds any of it, so the two differ in value; a frozen
checkpoint holds less than the full freeze bond. -/
theorem T10_bonds_are_observable (p : Params) (l : Live) (h : Hash) :
    (State.checkpointLive l).dregHeld p ≠ (State.checkpointConvicted h).dregHeld p ∧
    (State.checkpointLive l).dregHeld p ≠ State.keyTerminal.dregHeld p ∧
    (l.frozen = true → (State.checkpointLive l).bHeld p ≠ p.B) := by
  have hD := p.hD
  have hB := p.hB
  refine ⟨?_, ?_, fun hf => ?_⟩
  · simp [State.dregHeld]; omega'
  · simp [State.dregHeld]; omega'
  · simp [State.bHeld, Live.bHeld, hf]; omega'

/-- Given Every Params p; no transition or reachability hypothesis.
When Compute dregHeld, bHeld and poolHeld for keyTerminal.
Then All three quantities are zero. The convicted-custody equivalents are in checkpoint_convicted_custody_observations. -/
theorem key_terminal_holds_no_bonds_or_pool (p : Params) :
    State.keyTerminal.dregHeld p = 0 ∧ State.keyTerminal.bHeld p = 0 ∧ State.keyTerminal.poolHeld = 0 := by
  exact ⟨rfl, rfl, rfl⟩

/-! ## T12 — conviction needs a proof and is exact -/

/-- Given All arguments and the exact successful local Checkpoint conviction premise in the statement, against the actual source live key state.
When Invert that local conviction into explicit checkpointConvicted at the unchanged source key state.
Then For T12 inversions the convicted target is arbitrary and must equal the actual source hash; a wrong convicted-key successor is excluded by this owning equality. The conviction's commitment entitles its payee to convict this output at this slot. Every original action, addressed D/B/pool payment, concrete-context, event-validity, same-sequence and distinct-event clause in the full conclusion is preserved verbatim. The representative and generic key remain active at the combined booking boundary; no local burn or retirement is asserted. -/
theorem T12_convict_exact (p : Params) (env : Env) {a : Action} {t : Slot} {l : Live} {f : Flow} {pendingKey : Hash}
    (h : Step p env a t (.checkpointLive l) f (.checkpointConvicted pendingKey)) :
    pendingKey = l.hash ∧
    (∃ payee c, a = .convict payee c ∧
      f = { refund := some { addr := l.refundTo, b := l.bHeld p, pool := l.pool },
            convictor := some { addr := payee, dreg := p.D } } ∧
      c.entitles env l payee t) ∧
    env.acceptsRival l.epoch l.sn = true := by
  cases h with
  | convict _ _ _ hdup hent => exact ⟨rfl, ⟨_, _, rfl, rfl, hent⟩, hdup⟩

/-! ## T14, T15 — the pool and the freeze bond -/

/-- **T14a.** The pool decreases between live states only by the premium
under a paid rotation. -/
theorem T14_pool_decreases_only_by_premium (p : Params) (env : Env) {a : Action} {t : Slot} {l l' : Live}
    {f : Flow} (h : Step p env a t (.checkpointLive l) f (.checkpointLive l')) (hlt : l'.pool < l.pool) :
    a.actor = .nextKeys ∧ l'.pool + p.P = l.pool ∧ Payment?.pool f.hunter = p.P := by
  cases h <;> simp_all [Action.actor, Payment?.pool] <;> omega'

/-- **T14b.** The pool increases between live states only by a top-up:
the first of its key state, of at least the premium. -/
theorem T14_pool_increases_only_by_topup (p : Params) (env : Env) {a : Action} {t : Slot} {l l' : Live}
    {f : Flow} (h : Step p env a t (.checkpointLive l) f (.checkpointLive l')) (hlt : l.pool < l'.pool) :
    ∃ x, a = .topUp x ∧ l.toppedUp = false ∧ p.P ≤ x ∧ f = { poolIn := x } ∧
      l' = { l with pool := l.pool + x, toppedUp := true } := by
  cases h <;> first
    | exact ⟨_, rfl, ‹_›, ‹_›, rfl, rfl⟩
    | (exfalso; omega')

/-! ## The bounded top-up: once per key state, at least the premium -/

/-- A top-up adds at least the premium, exactly what it carries, to a live
checkpoint not yet topped up since its last rotation, and marks it topped up. -/
theorem topUp_adds_at_least_premium (p : Params) (env : Env) {x : Value} {t : Slot} {s s' : State}
    {f : Flow} (h : Step p env (.topUp x) t s f s') :
    p.P ≤ x ∧ f = { poolIn := x } ∧
      ∃ l, s = .checkpointLive l ∧ l.toppedUp = false ∧
        s' = .checkpointLive { l with pool := l.pool + x, toppedUp := true } := by
  cases h with
  | topUp _ _ hfresh hx => exact ⟨hx, rfl, _, rfl, hfresh, rfl⟩

/-- A second top-up of one key state is refused. -/
theorem second_topUp_refused (p : Params) (env : Env) {x : Value} {t : Slot} {l : Live} {f : Flow}
    {s' : State} (hdone : l.toppedUp = true) (h : Step p env (.topUp x) t (.checkpointLive l) f s') : False := by
  cases h; simp_all

/-- Every rotation, keeping or restoring the deposit, paid or unpaid, clears
the top-up mark: the next key state may be topped up once. -/
theorem rotation_clears_topped_up (p : Params) (env : Env) {sn' : Seq} {op : BondOp} {payee : Addr}
    {t : Slot} {l l' : Live} {f : Flow}
    (h : Step p env (.rotate sn' op payee) t (.checkpointLive l) f (.checkpointLive l')) : l'.toppedUp = false := by
  cases h <;> rfl

/-- Only a top-up sets the mark. -/
theorem topped_up_set_only_by_topUp (p : Params) (env : Env) {a : Action} {t : Slot} {l l' : Live}
    {f : Flow} (h : Step p env a t (.checkpointLive l) f (.checkpointLive l'))
    (hbefore : l.toppedUp = false) (hafter : l'.toppedUp = true) : ∃ x, a = .topUp x := by
  cases h <;> first
    | exact ⟨_, rfl⟩
    | simp_all

/-- Only a rotation clears the mark. -/
theorem topped_up_cleared_only_by_rotation (p : Params) (env : Env) {a : Action} {t : Slot}
    {l l' : Live} {f : Flow} (h : Step p env a t (.checkpointLive l) f (.checkpointLive l'))
    (hbefore : l.toppedUp = true) (hafter : l'.toppedUp = false) :
    ∃ sn' op payee, a = .rotate sn' op payee := by
  cases h <;> first
    | exact ⟨_, _, _, rfl⟩
    | simp_all

/-- Poison and freeze leave the mark as it is. -/
theorem topped_up_kept_by_poison_and_freeze (p : Params) (env : Env) {a : Action} {t : Slot}
    {l l' : Live} {f : Flow} (h : Step p env a t (.checkpointLive l) f (.checkpointLive l'))
    (ha : a = .poison ∨ ∃ sn' payee, a = .freeze sn' payee) : l'.toppedUp = l.toppedUp := by
  rcases ha with rfl | ⟨sn', payee, rfl⟩ <;> cases h <;> rfl

/-- Once its key state is topped up, a checkpoint moves only on KERI
evidence: no step from it is open to anyone. The next touch is a rotation by
the next keys, a poison by the current quorum, or a freeze or a conviction
carrying a proof. -/
theorem topped_up_moves_only_on_evidence (p : Params) (env : Env) {a : Action} {t : Slot} {l : Live}
    {f : Flow} {s' : State} (h : Step p env a t (.checkpointLive l) f s') (hdone : l.toppedUp = true) :
    a.actor ≠ .anyone := by
  cases h <;> simp_all [Action.actor]

/-- Between two rotations at most one top-up is accepted: along any trace
with no rotation, the top-ups it contains and the mark the starting state
already carries add up to at most one. -/
theorem at_most_one_topUp_between_rotations (p : Params) (env : Env) {t : Slot} {s s' : State}
    {es : List (Slot × Action)} (h : Trace p env t s es s')
    (hnorot : ∀ e ∈ es, e.2.isRotation = false) :
    topUpCount es + s.toppedUpCount ≤ 1 := by
  induction h with
  | nil t s =>
    cases s <;> simp [topUpCount, State.toppedUpCount, Bool.toNat_le]
  | cons hle hs htail ih =>
    have ih := ih (fun e he => hnorot e (List.mem_cons_of_mem _ he))
    have hhead := hnorot _ (List.mem_cons_self ..)
    cases hs with
    | register => simpa [topUpCount, State.toppedUpCount] using ih
    | rotateKeepPaid => simp [Action.isRotation] at hhead
    | rotateKeepUnpaid => simp [Action.isRotation] at hhead
    | rotateDepositPaid => simp [Action.isRotation] at hhead
    | rotateDepositUnpaid => simp [Action.isRotation] at hhead
    | poison => simpa [topUpCount, State.toppedUpCount] using ih
    | freeze => simpa [topUpCount, State.toppedUpCount] using ih
    | topUp _ _ hfresh =>
      simp [topUpCount, State.toppedUpCount, hfresh] at ih ⊢
      omega
    | convict =>
      cases htail with
      | nil => simp [topUpCount, State.toppedUpCount, Bool.toNat_le]
      | cons _ hs' _ => exact (checkpoint_convicted_step_impossible p env _ hs').elim

/-- Every live checkpoint's pool started from at least the premium: a trace
from `keyUnknown` to a live checkpoint starts with a registration whose initial pool
is at least `P`. -/
theorem registration_pool_at_least_premium (p : Params) (env : Env) {t : Slot} {l : Live}
    {es : List (Slot × Action)} (h : Trace p env t .keyUnknown es (.checkpointLive l)) :
    ∃ t0 refund pool0 rest, es = (t0, .register refund pool0) :: rest ∧ p.P ≤ pool0 := by
  cases h with
  | cons hle hs htail =>
    cases hs with
    | register _ _ _ hpool => exact ⟨_, _, _, _, rfl, hpool⟩

/-- **T15a.** The freeze bond leaves a live checkpoint for a live checkpoint
only by a freeze — proof of a later rotation, pool short, exactly `B` to the
hunter, datum otherwise untouched. -/
theorem T15_b_leaves_only_by_freeze (p : Params) (env : Env) {a : Action} {t : Slot}
    {l l' : Live} {f : Flow} (h : Step p env a t (.checkpointLive l) f (.checkpointLive l'))
    (hheld : l.frozen = false) (hgone : l'.frozen = true) :
    ∃ sn' payee, a = .freeze sn' payee ∧ env.freezeTo l.epoch l.sn sn' = true ∧ l.pool < p.P ∧
      l' = { l with frozen := true } ∧ f = { hunter := some { addr := payee, b := p.B } } := by
  cases h <;> first
    | exact ⟨_, _, rfl, ‹_›, ‹_›, rfl, rfl⟩
    | simp_all

/-- **T15b.** The freeze bond returns only by a depositing rotation, and then
in full. -/
theorem T15_b_returns_only_by_deposit (p : Params) (env : Env) {a : Action} {t : Slot} {l l' : Live}
    {f : Flow} (h : Step p env a t (.checkpointLive l) f (.checkpointLive l'))
    (hgone : l.frozen = true) (hback : l'.frozen = false) :
    (∃ sn' payee, a = .rotate sn' .deposit payee) ∧ f.bIn = p.B := by
  cases h <;> first
    | exact ⟨⟨_, _, rfl⟩, by simp [Live.bHeld, hgone]⟩
    | simp_all

/-- **T15c.** A freeze makes the checkpoint unconsumable — the bond is
positive, so "missing" is observable. -/
theorem T15_freeze_makes_inert (p : Params) (env : Env) {t t' : Slot} {l l' : Live} {f : Flow}
    {sn' : Seq} {payee : Addr} (h : Step p env (.freeze sn' payee) t (.checkpointLive l) f (.checkpointLive l')) :
    ¬ consumableState p t' (.checkpointLive l') := by
  cases h with
  | freeze =>
    intro ⟨hf, _, _⟩
    simp at hf

/-! ## T16 — every payment is named -/

/-- **T16c.** No step pays a hunter anything but the premium or the freeze
bond, and no step pays a convictor anything but the conviction bond. -/
theorem T16_payments_are_named (p : Params) (env : Env) {a : Action} {t : Slot} {s s' : State} {f : Flow}
    (h : Step p env a t s f s') :
    (∀ q, f.hunter = some q → (q.dreg = 0 ∧ q.b = 0 ∧ q.pool = p.P) ∨ (q.dreg = 0 ∧ q.b = p.B ∧ q.pool = 0)) ∧
    (∀ q, f.convictor = some q → q.b = 0 ∧ q.pool = 0 ∧ q.dreg = s.dregHeld p) := by
  cases h <;> simp_all [State.dregHeld]

end CardanoKeri.Checkpoint

namespace CardanoKeri.Checkpoint

/-- Inversion for `register`: the initial pool is at least the premium. -/
theorem Step.register_iff {p : Params} {env : Env} (now : Slot) (refund : Addr) (pool0 : Value) :
    Step p env (.register refund pool0) now .keyUnknown
      { dregIn := p.D, bIn := p.B, poolIn := pool0 }
      (.checkpointLive ⟨0, 0, false, false, now, refund, pool0, false⟩) ↔ p.P ≤ pool0 := by
  constructor
  · intro h
    cases h with
    | register _ _ _ hpool => exact hpool
  · intro hpool; exact Step.register now refund pool0 hpool

/-- Inversion for `rotateKeepPaid`. -/
theorem Step.rotateKeepPaid_iff {p : Params} {env : Env} (l : Live) (now : Slot) (sn' : Seq)
    (payee : Addr) :
    Step p env (.rotate sn' .keep payee) now (.checkpointLive l)
      { hunter := some { addr := payee, pool := p.P } }
      (.checkpointLive { l with sn := sn', epoch := l.epoch + 1, poisoned := false, toppedUp := false,
                                pool := l.pool - p.P }) ↔
    env.rotationTo l.epoch l.sn sn' = true ∧ l.sn < sn' ∧ p.P ≤ l.pool := by
  constructor
  · intro h
    cases h with
    | rotateKeepPaid _ _ _ hev hsn hpay => exact ⟨hev, hsn, hpay⟩
  · rintro ⟨hev, hsn, hpay⟩
    exact Step.rotateKeepPaid now sn' payee hev hsn hpay

/-- Inversion for `rotateKeepUnpaid`. -/
theorem Step.rotateKeepUnpaid_iff {p : Params} {env : Env} (l : Live) (now : Slot) (sn' : Seq)
    (payee : Addr) :
    Step p env (.rotate sn' .keep payee) now (.checkpointLive l) {}
      (.checkpointLive { l with sn := sn', epoch := l.epoch + 1, poisoned := false, toppedUp := false }) ↔
    env.rotationTo l.epoch l.sn sn' = true ∧ l.sn < sn' ∧ l.pool < p.P := by
  constructor
  · intro h
    cases h with
    | rotateKeepUnpaid _ _ _ hev hsn hnopay => exact ⟨hev, hsn, hnopay⟩
  · rintro ⟨hev, hsn, hnopay⟩
    exact Step.rotateKeepUnpaid now sn' payee hev hsn hnopay

/-- Inversion for `rotateDepositPaid`. -/
theorem Step.rotateDepositPaid_iff {p : Params} {env : Env} (l : Live) (now : Slot) (sn' : Seq)
    (payee : Addr) :
    Step p env (.rotate sn' .deposit payee) now (.checkpointLive l)
      { bIn := p.B - l.bHeld p, hunter := some { addr := payee, pool := p.P } }
      (.checkpointLive { l with sn := sn', epoch := l.epoch + 1, poisoned := false,
                                frozen := false, toppedUp := false, pool := l.pool - p.P }) ↔
    env.rotationTo l.epoch l.sn sn' = true ∧ l.sn < sn' ∧
    env.depositAuthorized (l.epoch + 1) = true ∧ p.P ≤ l.pool := by
  constructor
  · intro h
    cases h with
    | rotateDepositPaid _ _ _ hev hsn hauth hpay => exact ⟨hev, hsn, hauth, hpay⟩
  · rintro ⟨hev, hsn, hauth, hpay⟩
    exact Step.rotateDepositPaid now sn' payee hev hsn hauth hpay

/-- Inversion for `rotateDepositUnpaid`. -/
theorem Step.rotateDepositUnpaid_iff {p : Params} {env : Env} (l : Live) (now : Slot) (sn' : Seq)
    (payee : Addr) :
    Step p env (.rotate sn' .deposit payee) now (.checkpointLive l)
      { bIn := p.B - l.bHeld p }
      (.checkpointLive { l with sn := sn', epoch := l.epoch + 1, poisoned := false, frozen := false,
                                toppedUp := false }) ↔
    env.rotationTo l.epoch l.sn sn' = true ∧ l.sn < sn' ∧
    env.depositAuthorized (l.epoch + 1) = true ∧ l.pool < p.P := by
  constructor
  · intro h
    cases h with
    | rotateDepositUnpaid _ _ _ hev hsn hauth hnopay => exact ⟨hev, hsn, hauth, hnopay⟩
  · rintro ⟨hev, hsn, hauth, hnopay⟩
    exact Step.rotateDepositUnpaid now sn' payee hev hsn hauth hnopay

/-- Inversion for `poison`. -/
theorem Step.poison_iff {p : Params} {env : Env} (l : Live) (now : Slot) :
    Step p env .poison now (.checkpointLive l) {} (.checkpointLive { l with poisoned := true }) ↔
    env.quorum l.epoch = true ∧ l.poisoned = false := by
  constructor
  · intro h
    cases h with
    | poison _ hq hclean => exact ⟨hq, hclean⟩
  · rintro ⟨hq, hclean⟩
    exact Step.poison now hq hclean

/-- Inversion for `freeze`. -/
theorem Step.freeze_iff {p : Params} {env : Env} (l : Live) (now : Slot) (sn' : Seq) (payee : Addr) :
    Step p env (.freeze sn' payee) now (.checkpointLive l)
      { hunter := some { addr := payee, b := p.B } }
      (.checkpointLive { l with frozen := true }) ↔
    env.freezeTo l.epoch l.sn sn' = true ∧ l.sn < sn' ∧ l.pool < p.P ∧
    l.frozen = false ∧ l.poisoned = false := by
  constructor
  · intro h
    cases h with
    | freeze _ _ _ hev hsn hpool hb hclean => exact ⟨hev, hsn, hpool, hb, hclean⟩
  · rintro ⟨hev, hsn, hpool, hb, hclean⟩
    exact Step.freeze now sn' payee hev hsn hpool hb hclean

/-- Inversion for `topUp`: the first of its key state, of at least the premium. -/
theorem Step.topUp_iff {p : Params} {env : Env} (l : Live) (now : Slot) (x : Value) :
    Step p env (.topUp x) now (.checkpointLive l) { poolIn := x }
      (.checkpointLive { l with pool := l.pool + x, toppedUp := true }) ↔
    l.toppedUp = false ∧ p.P ≤ x := by
  constructor
  · intro h
    cases h with
    | topUp _ _ hfresh hx => exact ⟨hfresh, hx⟩
  · rintro ⟨hfresh, hx⟩
    exact Step.topUp now x hfresh hx

/-- Given Every parameter, slot, source state, payee and commitment in the exact type; the enabled statements additionally assume concrete duplicity at that source state and a commitment entitling the payee at that slot.
When Execute the local conviction transition, or compare it to its complete guard in the iff statements.
Then The exact existing component flow and concrete duplicity guard remain; the target is checkpoint convicted at the source hash. Both iff directions remain obligations. Enabled clauses are local applicability only, not a claim that an arbitrary economic request can be booked. -/
theorem Step.convict_iff {p : Params} {env : Env} (l : Live) (now : Slot) (payee : Addr)
    (c : Commitment) :
    Step p env (.convict payee c) now (.checkpointLive l)
      { refund := some { addr := l.refundTo, b := l.bHeld p, pool := l.pool },
        convictor := some { addr := payee, dreg := p.D } } (.checkpointConvicted l.hash) ↔
    env.acceptsRival l.epoch l.sn = true ∧ c.entitles env l payee now := by
  constructor
  · intro h
    cases h with
    | convict _ _ _ hdup hent => exact ⟨hdup, hent⟩
  · rintro ⟨hdup, hent⟩
    exact Step.convict now payee c hdup hent

end CardanoKeri.Checkpoint

open Lean Elab Command
open CardanoKeri.Checkpoint

/- Coverage (S363-1 RED): denominator from the compiled `Step` inductive;
   one public `Step.<ctor>_iff` per constructor. Exact-type `#check`s below
   validate binding, premises, and effects; they fail with the missing
   inversions until T363-003 lands. -/
run_cmd do
  let env ← getEnv
  let some (.inductInfo info) := env.find? ``CardanoKeri.Checkpoint.Step
    | throwError "checkpoint-inversions: compiled Step inductive missing"
  if info.ctors.isEmpty then
    throwError "checkpoint-inversions: empty Step constructor denominator"
  let mut numerator := 0
  for ctor in info.ctors do
    match ctor with
    | .str pre short =>
      let inv := Name.str pre (short ++ "_iff")
      match env.find? inv with
      | some (.thmInfo _) =>
          numerator := numerator + 1
          logInfo m!"checkpoint-inversion-row constructor={ctor} inversion={inv}"
      | some _ => throwError m!"checkpoint-inversions: expected theorem is not a theorem: {inv}"
      | none => throwError m!"checkpoint-inversions: missing public inversion {inv} for {ctor}"
    | _ => throwError m!"checkpoint-inversions: constructor has no string component: {ctor}"
  if numerator != info.ctors.length then
    throwError m!"checkpoint-inversions: numerator={numerator} denominator={info.ctors.length}"
  logInfo m!"checkpoint-inversions: coverage={numerator}/{info.ctors.length}"

section CheckpointInversionExactTypes

variable (p : Params) (env : Env)

#check (Step.register_iff : ∀ (now : Slot) (refund : Addr) (pool0 : Value),
  Step p env (.register refund pool0) now .keyUnknown
    { dregIn := p.D, bIn := p.B, poolIn := pool0 }
    (.checkpointLive ⟨0, 0, false, false, now, refund, pool0, false⟩) ↔ p.P ≤ pool0)

#check (Step.rotateKeepPaid_iff : ∀ (l : Live) (now : Slot) (sn' : Seq) (payee : Addr),
  Step p env (.rotate sn' .keep payee) now (.checkpointLive l)
    { hunter := some { addr := payee, pool := p.P } }
    (.checkpointLive { l with sn := sn', epoch := l.epoch + 1, poisoned := false, toppedUp := false,
                              pool := l.pool - p.P }) ↔
  env.rotationTo l.epoch l.sn sn' = true ∧ l.sn < sn' ∧ p.P ≤ l.pool)

#check (Step.rotateKeepUnpaid_iff : ∀ (l : Live) (now : Slot) (sn' : Seq) (payee : Addr),
  Step p env (.rotate sn' .keep payee) now (.checkpointLive l) {}
    (.checkpointLive { l with sn := sn', epoch := l.epoch + 1, poisoned := false, toppedUp := false }) ↔
  env.rotationTo l.epoch l.sn sn' = true ∧ l.sn < sn' ∧ l.pool < p.P)

#check (Step.rotateDepositPaid_iff : ∀ (l : Live) (now : Slot) (sn' : Seq) (payee : Addr),
  Step p env (.rotate sn' .deposit payee) now (.checkpointLive l)
    { bIn := p.B - l.bHeld p, hunter := some { addr := payee, pool := p.P } }
    (.checkpointLive { l with sn := sn', epoch := l.epoch + 1, poisoned := false,
                              frozen := false, toppedUp := false, pool := l.pool - p.P }) ↔
  env.rotationTo l.epoch l.sn sn' = true ∧ l.sn < sn' ∧
  env.depositAuthorized (l.epoch + 1) = true ∧ p.P ≤ l.pool)

#check (Step.rotateDepositUnpaid_iff : ∀ (l : Live) (now : Slot) (sn' : Seq) (payee : Addr),
  Step p env (.rotate sn' .deposit payee) now (.checkpointLive l)
    { bIn := p.B - l.bHeld p }
    (.checkpointLive { l with sn := sn', epoch := l.epoch + 1, poisoned := false, frozen := false,
                              toppedUp := false }) ↔
  env.rotationTo l.epoch l.sn sn' = true ∧ l.sn < sn' ∧
  env.depositAuthorized (l.epoch + 1) = true ∧ l.pool < p.P)

#check (Step.poison_iff : ∀ (l : Live) (now : Slot),
  Step p env .poison now (.checkpointLive l) {} (.checkpointLive { l with poisoned := true }) ↔
  env.quorum l.epoch = true ∧ l.poisoned = false)

#check (Step.freeze_iff : ∀ (l : Live) (now : Slot) (sn' : Seq) (payee : Addr),
  Step p env (.freeze sn' payee) now (.checkpointLive l)
    { hunter := some { addr := payee, b := p.B } }
    (.checkpointLive { l with frozen := true }) ↔
  env.freezeTo l.epoch l.sn sn' = true ∧ l.sn < sn' ∧ l.pool < p.P ∧
  l.frozen = false ∧ l.poisoned = false)

#check (Step.topUp_iff : ∀ (l : Live) (now : Slot) (x : Value),
  Step p env (.topUp x) now (.checkpointLive l) { poolIn := x }
    (.checkpointLive { l with pool := l.pool + x, toppedUp := true }) ↔
  l.toppedUp = false ∧ p.P ≤ x)

#check (Step.convict_iff : ∀ (l : Live) (now : Slot) (payee : Addr) (c : Commitment),
  Step p env (.convict payee c) now (.checkpointLive l)
    { refund := some { addr := l.refundTo, b := l.bHeld p, pool := l.pool },
      convictor := some { addr := payee, dreg := p.D } } (.checkpointConvicted l.hash) ↔
  env.acceptsRival l.epoch l.sn = true ∧ c.entitles env l payee now)

end CheckpointInversionExactTypes
