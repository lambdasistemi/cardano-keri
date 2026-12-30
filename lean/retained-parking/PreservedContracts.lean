import CardanoKeri

/-! Exact expected types preserved unchanged through the retained-output,
no-owner-exit and fixed-refund revisions. Unused proof binder names have an
underscore prefix; premises and conclusions are unchanged. -/
namespace CardanoKeri.Checkpoint
#check (@CardanoKeri.Checkpoint.trace_from_key_terminal : ∀ (p : Params) (env : Env) {t : Slot} {es : List (Slot × Action)} {s' : State} (_h : Trace p env t .keyTerminal es s'), s' = .keyTerminal)
end CardanoKeri.Checkpoint
namespace CardanoKeri.Checkpoint
#check (@CardanoKeri.Checkpoint.T8_key_unknown_only_registers : ∀ (p : Params) (env : Env) {a : Action} {t : Slot} {f : Flow} {s' : State} (_h : Step p env a t .keyUnknown f s'), ∃ refund pool0, a = .register refund pool0)
end CardanoKeri.Checkpoint
namespace CardanoKeri.Checkpoint
#check (@CardanoKeri.Checkpoint.T1_sn_monotone : ∀ (p : Params) (env : Env) {a : Action} {t : Slot} {l l' : Live} {f : Flow} (_h : Step p env a t (.checkpointLive l) f (.checkpointLive l')), l.sn ≤ l'.sn)
end CardanoKeri.Checkpoint
namespace CardanoKeri.Checkpoint
#check (@CardanoKeri.Checkpoint.T1_sn_monotone_all : ∀ (p : Params) (env : Env) {a : Action} {t : Slot} {s s' : State} {f : Flow} (_h : Step p env a t s f s') (n n' : Seq) (_hn : s.sn? = some n) (_hn' : s'.sn? = some n'), n ≤ n')
end CardanoKeri.Checkpoint
namespace CardanoKeri.Checkpoint
#check (@CardanoKeri.Checkpoint.trace_sn_monotone_all : ∀ (p : Params) (env : Env) {t : Slot} {s s' : State} {es : List (Slot × Action)} (_h : Trace p env t s es s'), ∀ n n', s.sn? = some n → s'.sn? = some n' → n ≤ n')
end CardanoKeri.Checkpoint
namespace CardanoKeri.Checkpoint
#check (@CardanoKeri.Checkpoint.T1_trace_sn_monotone : ∀ (p : Params) (env : Env) {t : Slot} {l l' : Live} {es : List (Slot × Action)} (_h : Trace p env t (.checkpointLive l) es (.checkpointLive l')), l.sn ≤ l'.sn)
end CardanoKeri.Checkpoint
namespace CardanoKeri.Checkpoint
#check (@CardanoKeri.Checkpoint.T2_epoch_only_by_rotation : ∀ (p : Params) (env : Env) {a : Action} {t : Slot} {l l' : Live} {f : Flow} (_h : Step p env a t (.checkpointLive l) f (.checkpointLive l')) (_hne : l'.epoch ≠ l.epoch), a.actor = .nextKeys ∧ l'.epoch = l.epoch + 1)
end CardanoKeri.Checkpoint
namespace CardanoKeri.Checkpoint
#check (@CardanoKeri.Checkpoint.T3_only_rotation_clears : ∀ (p : Params) (env : Env) {a : Action} {t : Slot} {l l' : Live} {f : Flow} (_h : Step p env a t (.checkpointLive l) f (.checkpointLive l')) (_hp : l.poisoned = true) (_hc : l'.poisoned = false), a.actor = .nextKeys)
end CardanoKeri.Checkpoint
namespace CardanoKeri.Checkpoint
#check (@CardanoKeri.Checkpoint.T3_only_poison_sets : ∀ (p : Params) (env : Env) {a : Action} {t : Slot} {l l' : Live} {f : Flow} (_h : Step p env a t (.checkpointLive l) f (.checkpointLive l')) (_hset : l.poisoned = false) (_hset' : l'.poisoned = true), a = .poison ∧ l' = { l with poisoned := true } ∧ f = {})
end CardanoKeri.Checkpoint
namespace CardanoKeri.Checkpoint
#check (@CardanoKeri.Checkpoint.trace_poison_fold : ∀ (p : Params) (env : Env) {t : Slot} {s s' : State} {es : List (Slot × Action)} (_h : Trace p env t s es s'), ∀ l0 l, s = .checkpointLive l0 → s' = .checkpointLive l → l.poisoned = poisonAfter l0.poisoned es)
end CardanoKeri.Checkpoint
namespace CardanoKeri.Checkpoint
#check (@CardanoKeri.Checkpoint.T3_epoch_local : ∀ (p : Params) (env : Env) {t : Slot} {es : List (Slot × Action)} {l : Live} (_h : Trace p env t .keyUnknown es (.checkpointLive l)), l.poisoned = poisonSinceLastRotation es)
end CardanoKeri.Checkpoint
namespace CardanoKeri.Checkpoint
#check (@CardanoKeri.Checkpoint.T4_poisoned_blocks_quorum_and_freeze : ∀ (p : Params) (env : Env) {a : Action} {t : Slot} {l : Live} {f : Flow} {s' : State} (_h : Step p env a t (.checkpointLive l) f s') (_hp : l.poisoned = true), a.actor ≠ .currentQuorum ∧ (∀ sn' payee, a ≠ .freeze sn' payee))
end CardanoKeri.Checkpoint
namespace CardanoKeri.Checkpoint
#check (@CardanoKeri.Checkpoint.T4_poisoned_nonrotation_inert : ∀ (p : Params) (env : Env) {a : Action} {t t' : Slot} {l : Live} {f : Flow} {s' : State} (_h : Step p env a t (.checkpointLive l) f s') (_hp : l.poisoned = true) (_hn : a.actor ≠ .nextKeys), ¬ consumableState p t' s')
end CardanoKeri.Checkpoint
namespace CardanoKeri.Checkpoint
#check (@CardanoKeri.Checkpoint.T4_current_quorum_only_poisons : ∀ (p : Params) (env : Env) {a : Action} {t : Slot} {s s' : State} {f : Flow} (_h : Step p env a t s f s') (_hq : a.actor = .currentQuorum), a = .poison)
end CardanoKeri.Checkpoint
namespace CardanoKeri.Checkpoint
#check (@CardanoKeri.Checkpoint.T5_poison_enabled : ∀ (p : Params) (env : Env) (t : Slot) (l : Live) (_hq : env.quorum l.epoch = true) (_hclean : l.poisoned = false), ∃ l', Step p env .poison t (.checkpointLive l) {} (.checkpointLive l'))
end CardanoKeri.Checkpoint
namespace CardanoKeri.Checkpoint
#check (@CardanoKeri.Checkpoint.T5_freeze_enabled : ∀ (p : Params) (env : Env) (t : Slot) (l : Live) (sn' : Seq) (payee : Addr) (_hev : env.freezeTo l.epoch l.sn sn' = true) (_hsn : l.sn < sn') (_hpool : l.pool < p.P) (_hb : l.frozen = false) (_hclean : l.poisoned = false), ∃ (f : Flow) (l' : Live), Step p env (.freeze sn' payee) t (.checkpointLive l) f (.checkpointLive l'))
end CardanoKeri.Checkpoint
namespace CardanoKeri.Checkpoint
#check (@CardanoKeri.Checkpoint.T6_dreg_never_moves_between_checkpoint_live_states : ∀ (p : Params) (env : Env) {a : Action} {t : Slot} {l l' : Live} {f : Flow} (_h : Step p env a t (.checkpointLive l) f (.checkpointLive l')), f.dregIn = 0 ∧ Payment?.dreg f.refund = 0 ∧ Payment?.dreg f.hunter = 0 ∧ Payment?.dreg f.convictor = 0)
end CardanoKeri.Checkpoint
namespace CardanoKeri.Checkpoint
#check (@CardanoKeri.Checkpoint.T6_frozen_flips_only_by_rotation_or_freeze : ∀ (p : Params) (env : Env) {a : Action} {t : Slot} {l l' : Live} {f : Flow} (_h : Step p env a t (.checkpointLive l) f (.checkpointLive l')) (_hne : l'.frozen ≠ l.frozen), a.actor = .nextKeys ∨ (∃ sn' payee, a = .freeze sn' payee))
end CardanoKeri.Checkpoint
namespace CardanoKeri.Checkpoint
#check (@CardanoKeri.Checkpoint.T8_leaf_agrees_with_state : ∀ (p : Params) (env : SystemEnv) {s : Sys} (_h : SysReach p env s) (aid : AID), s.leaves aid = (s.states aid).leaf)
end CardanoKeri.Checkpoint
namespace CardanoKeri.Checkpoint
#check (@CardanoKeri.Checkpoint.T8_present_implies_registered : ∀ (p : Params) (env : SystemEnv) {s : Sys} (_h : SysReach p env s) (aid : AID) (_hne : s.states aid ≠ .keyUnknown), s.leaves aid ≠ .keyUnknown)
end CardanoKeri.Checkpoint
namespace CardanoKeri.Checkpoint
#check (@CardanoKeri.Checkpoint.T9_juvenility_is_consumer_only : ∀ (p : Params) (env : Env) (W' : Nat) {a : Action} {t : Slot} {s s' : State} {f : Flow}, Step p env a t s f s' ↔ Step { p with W := W' } env a t s f s')
end CardanoKeri.Checkpoint
namespace CardanoKeri.Checkpoint
#check (@CardanoKeri.Checkpoint.T10_inert_without_next_keys : ∀ (p : Params) (env : Env) {a : Action} {t t' : Slot} {l : Live} {f : Flow} {s' : State} (_h : Step p env a t (.checkpointLive l) f s') (_hfrozen : l.frozen = true) (_hnot : a.actor ≠ .nextKeys), ¬ consumableState p t' s')
end CardanoKeri.Checkpoint
namespace CardanoKeri.Checkpoint
#check (@CardanoKeri.Checkpoint.T10_current_quorum_never_restores : ∀ (p : Params) (env : Env) {a : Action} {t t' : Slot} {l : Live} {f : Flow} {s' : State} (_h : Step p env a t (.checkpointLive l) f s') (_hq : a.actor = .currentQuorum), ¬ consumableState p t' s')
end CardanoKeri.Checkpoint
namespace CardanoKeri.Checkpoint
#check (@CardanoKeri.Checkpoint.T14_pool_decreases_only_by_premium : ∀ (p : Params) (env : Env) {a : Action} {t : Slot} {l l' : Live} {f : Flow} (_h : Step p env a t (.checkpointLive l) f (.checkpointLive l')) (_hlt : l'.pool < l.pool), a.actor = .nextKeys ∧ l'.pool + p.P = l.pool ∧ Payment?.pool f.hunter = p.P)
end CardanoKeri.Checkpoint
namespace CardanoKeri.Checkpoint
#check (@CardanoKeri.Checkpoint.T14_pool_increases_only_by_topup : ∀ (p : Params) (env : Env) {a : Action} {t : Slot} {l l' : Live} {f : Flow} (_h : Step p env a t (.checkpointLive l) f (.checkpointLive l')) (_hlt : l.pool < l'.pool), ∃ x, a = .topUp x ∧ l.toppedUp = false ∧ p.P ≤ x ∧ f = { poolIn := x } ∧ l' = { l with pool := l.pool + x, toppedUp := true })
end CardanoKeri.Checkpoint
namespace CardanoKeri.Checkpoint
#check (@CardanoKeri.Checkpoint.T15_b_leaves_only_by_freeze : ∀ (p : Params) (env : Env) {a : Action} {t : Slot} {l l' : Live} {f : Flow} (_h : Step p env a t (.checkpointLive l) f (.checkpointLive l')) (_hheld : l.frozen = false) (_hgone : l'.frozen = true), ∃ sn' payee, a = .freeze sn' payee ∧ env.freezeTo l.epoch l.sn sn' = true ∧ l.pool < p.P ∧ l' = { l with frozen := true } ∧ f = { hunter := some { addr := payee, b := p.B } })
end CardanoKeri.Checkpoint
namespace CardanoKeri.Checkpoint
#check (@CardanoKeri.Checkpoint.T15_freeze_makes_inert : ∀ (p : Params) (env : Env) {t t' : Slot} {l l' : Live} {f : Flow} {sn' : Seq} {payee : Addr} (_h : Step p env (.freeze sn' payee) t (.checkpointLive l) f (.checkpointLive l')), ¬ consumableState p t' (.checkpointLive l'))
end CardanoKeri.Checkpoint
namespace CardanoKeri.Checkpoint
#check (@CardanoKeri.Checkpoint.T16_payments_are_named : ∀ (p : Params) (env : Env) {a : Action} {t : Slot} {s s' : State} {f : Flow} (_h : Step p env a t s f s'), (∀ q, f.hunter = some q → (q.dreg = 0 ∧ q.b = 0 ∧ q.pool = p.P) ∨ (q.dreg = 0 ∧ q.b = p.B ∧ q.pool = 0)) ∧ (∀ q, f.convictor = some q → q.b = 0 ∧ q.pool = 0 ∧ q.dreg = s.dregHeld p))
end CardanoKeri.Checkpoint
namespace CardanoKeri.Checkpoint
#check (@CardanoKeri.Checkpoint.Step.register_iff : ∀ {p : Params} {env : Env} (now : Slot) (refund : Addr) (pool0 : Value), Step p env (.register refund pool0) now .keyUnknown { dregIn := p.D, bIn := p.B, poolIn := pool0 } (.checkpointLive ⟨0, 0, false, false, now, refund, pool0, false⟩) ↔ p.P ≤ pool0)
end CardanoKeri.Checkpoint
namespace CardanoKeri.Checkpoint
#check (@CardanoKeri.Checkpoint.Step.poison_iff : ∀ {p : Params} {env : Env} (l : Live) (now : Slot), Step p env .poison now (.checkpointLive l) {} (.checkpointLive { l with poisoned := true }) ↔ env.quorum l.epoch = true ∧ l.poisoned = false)
end CardanoKeri.Checkpoint
namespace CardanoKeri.Checkpoint
#check (@CardanoKeri.Checkpoint.Step.freeze_iff : ∀ {p : Params} {env : Env} (l : Live) (now : Slot) (sn' : Seq) (payee : Addr), Step p env (.freeze sn' payee) now (.checkpointLive l) { hunter := some { addr := payee, b := p.B } } (.checkpointLive { l with frozen := true }) ↔ env.freezeTo l.epoch l.sn sn' = true ∧ l.sn < sn' ∧ l.pool < p.P ∧ l.frozen = false ∧ l.poisoned = false)
end CardanoKeri.Checkpoint
namespace CardanoKeri.Checkpoint
#check (@CardanoKeri.Checkpoint.Step.topUp_iff : ∀ {p : Params} {env : Env} (l : Live) (now : Slot) (x : Value), Step p env (.topUp x) now (.checkpointLive l) { poolIn := x } (.checkpointLive { l with pool := l.pool + x, toppedUp := true }) ↔ l.toppedUp = false ∧ p.P ≤ x)
end CardanoKeri.Checkpoint
namespace CardanoKeri.Registry
#check (@CardanoKeri.Registry.lookup_some_mem : ∀ {α : Type} {rs : List (Nat × α)} {id : Nat} {r : α} (_h : lookup rs id = some r), (id, r) ∈ rs)
end CardanoKeri.Registry
namespace CardanoKeri.Registry
#check (@CardanoKeri.Registry.lookup_none_of_not_mem : ∀ {α : Type} {rs : List (Nat × α)} {id : Nat} (_h : ∀ x, x ∈ rs → x.1 ≠ id), lookup rs id = none)
end CardanoKeri.Registry
namespace CardanoKeri.Registry
#check (@CardanoKeri.Registry.not_mem_of_lookup_none : ∀ {α : Type} {rs : List (Nat × α)} {id : Nat} (_h : lookup rs id = none), ∀ x, x ∈ rs → x.1 ≠ id)
end CardanoKeri.Registry
namespace CardanoKeri.Registry
#check (@CardanoKeri.Registry.key_not_mem_of_lookup_none : ∀ {α : Type} {rs : List (Nat × α)} {id : Nat} (_h : lookup rs id = none), id ∉ rs.map (·.1))
end CardanoKeri.Registry
namespace CardanoKeri.Registry
#check (@CardanoKeri.Registry.lookup_some_of_mem : ∀ {α : Type} {rs : List (Nat × α)} {id : Nat} {r : α} (_hn : (rs.map (·.1)).Nodup) (_h : (id, r) ∈ rs), lookup rs id = some r)
end CardanoKeri.Registry
namespace CardanoKeri.Registry
#check (@CardanoKeri.Registry.lookup_cons_self : ∀ {α : Type} {rs : List (Nat × α)} {id : Nat} {r : α}, lookup ((id, r) :: rs) id = some r)
end CardanoKeri.Registry
namespace CardanoKeri.Registry
#check (@CardanoKeri.Registry.lookup_cons_ne : ∀ {α : Type} {rs : List (Nat × α)} {id i : Nat} {r : α} (_h : i ≠ id), lookup ((i, r) :: rs) id = lookup rs id)
end CardanoKeri.Registry
namespace CardanoKeri.Registry
#check (@CardanoKeri.Registry.mem_remove : ∀ {α : Type} {rs : List (Nat × α)} {id : Nat} {x : Nat × α} (_h : x ∈ remove rs id), x ∈ rs)
end CardanoKeri.Registry
namespace CardanoKeri.Registry
#check (@CardanoKeri.Registry.fst_ne_of_mem_remove : ∀ {α : Type} {rs : List (Nat × α)} {id : Nat} {x : Nat × α} (_h : x ∈ remove rs id), x.1 ≠ id)
end CardanoKeri.Registry
namespace CardanoKeri.Registry
#check (@CardanoKeri.Registry.mem_remove_of_mem : ∀ {α : Type} {rs : List (Nat × α)} {id : Nat} {x : Nat × α} (_h : x ∈ rs) (_hne : x.1 ≠ id), x ∈ remove rs id)
end CardanoKeri.Registry
namespace CardanoKeri.Registry
#check (@CardanoKeri.Registry.nodup_map_remove : ∀ {α : Type} {rs : List (Nat × α)} {id : Nat} (_h : (rs.map (·.1)).Nodup), ((remove rs id).map (·.1)).Nodup)
end CardanoKeri.Registry
namespace CardanoKeri.Registry
#check (@CardanoKeri.Registry.lookup_remove_self : ∀ {α : Type} {rs : List (Nat × α)} {id : Nat}, lookup (remove rs id) id = none)
end CardanoKeri.Registry
namespace CardanoKeri.Registry
#check (@CardanoKeri.Registry.lookup_remove_ne : ∀ {α : Type} {rs : List (Nat × α)} {id id' : Nat} (_h : id ≠ id'), lookup (remove rs id') id = lookup rs id)
end CardanoKeri.Registry
namespace CardanoKeri.Registry
#check (@CardanoKeri.Registry.key_not_mem_map_fst_remove_self : ∀ {α : Type} {rs : List (Nat × α)} {id : Nat}, id ∉ (remove rs id).map (·.1))
end CardanoKeri.Registry
namespace CardanoKeri.Registry
#check (@CardanoKeri.Registry.eq_of_mem_of_fst_eq : ∀ {α : Type} {rs : List (Nat × α)} {id : Nat} {r : α} {x : Nat × α} (_hn : (rs.map (·.1)).Nodup) (_hl : lookup rs id = some r) (_hx : x ∈ rs) (_hid : x.1 = id), x = (id, r))
end CardanoKeri.Registry
namespace CardanoKeri.Registry.Agreement
#check (@CardanoKeri.Registry.Agreement.remove_absent : ∀ {α : Type} {rs : List (Nat × α)} {id : Nat} (_h : id ∉ rs.map (·.1)), remove rs id = rs)
end CardanoKeri.Registry.Agreement
namespace CardanoKeri.Samaritan
#check (@CardanoKeri.Samaritan.reap_conserves : ∀ (r : Reap), (reap r).intoRequest + (reap r).premium = r.Mc)
end CardanoKeri.Samaritan
