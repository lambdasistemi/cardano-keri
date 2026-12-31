import CardanoKeri

/-! Exact expected types at the application-held revision. Unused proof binder
names have an underscore prefix. This file holds the contracts revised by the
retained-output, no-owner-exit, fixed-refund or request-lifecycle revision, and
the contracts of KERI's application on the application-held model; the
dispositions of removed and changed contracts are in
`lean/NO-OWNER-EXIT-DISPOSITIONS.md`, `lean/FIXED-REFUND-DISPOSITIONS.md`,
`lean/REQUEST-LIFECYCLE-DISPOSITIONS.md` and
`lean/INCEPTION-AT-BOOKING-DISPOSITIONS.md` and `lean/DESIGN-E-DISPOSITIONS.md`. -/
set_option pp.universes true
namespace CardanoKeri.Samaritan
#check (@CardanoKeri.Samaritan.reap_conserves : ∀ (r : Reap), (reap r).intoRequest + (reap r).premium = r.Mc)
end CardanoKeri.Samaritan
namespace CardanoKeri.Samaritan
#check (@CardanoKeri.Samaritan.termination_fold_accounting : ∀ (r : Reap) (world after : Singular.World) (_reachable : Singular.WorldReachable world) (unspent : Singular.EconomicUtxo) (tx : Singular.EconomicTransaction) (b : Singular.TerminationBooking) (_matched : MatchesBooking r b) (_members : Singular.foldMembers world tx = [.termination b]) (_accepted : fold world unspent tx = .ok after), tx.transaction.donation = r.Mr ∧ Singular.foldCarrierLovelace tx.outputs = 0 ∧ Singular.foldOrdinaryLovelace tx.outputs + tx.transaction.fee = Singular.foldOrdinaryLovelace (Singular.economicSpent unspent tx) + r.tip ∧ tx.transaction.fee ≤ Singular.foldOrdinaryLovelace (Singular.economicSpent unspent tx) ∧ after.treasury = world.treasury + r.Mr ∧ Singular.balanced unspent.ledger tx.transaction = true ∧ Singular.requestTagsBurned unspent tx = true)
end CardanoKeri.Samaritan
namespace CardanoKeri.Samaritan
#check (@CardanoKeri.Samaritan.booking_premium_exact : ∀ (r : Reap), (reap r).premium + r.Mr + r.tip = r.Mc)
end CardanoKeri.Samaritan
namespace CardanoKeri.Samaritan
#check (@CardanoKeri.Samaritan.booker_nonloss_iff : ∀ (r : Reap), (reap r).reaperPays ≤ (reap r).premium ↔ r.Mr + r.tip + r.fReap ≤ r.Mc)
end CardanoKeri.Samaritan
namespace CardanoKeri.Samaritan
#check (@CardanoKeri.Samaritan.booker_loses_when_underfunded : ∀ (r : Reap) (_h : r.Mc < r.Mr + r.tip + r.fReap), (reap r).premium < (reap r).reaperPays)
end CardanoKeri.Samaritan
namespace CardanoKeri.Samaritan
#check (@CardanoKeri.Samaritan.self_fold_addressed_accounting : ∀ (r : Reap) (world after : Singular.World) (_reachable : Singular.WorldReachable world) (unspent : Singular.EconomicUtxo) (tx : Singular.EconomicTransaction) (b : Singular.TerminationBooking) (booker : Nat) (_matched : MatchesBooking r b) (_members : Singular.foldMembers world tx = [.termination b]) (_accepted : fold world unspent tx = .ok after) (_inputsAt : AllOrdinaryAt booker (Singular.economicSpent unspent tx)) (_outputsAt : AllOrdinaryAt booker tx.outputs), ordinaryAt booker tx.outputs + tx.transaction.fee = ordinaryAt booker (Singular.economicSpent unspent tx) + r.tip)
end CardanoKeri.Samaritan
namespace CardanoKeri.Samaritan
#check (@CardanoKeri.Samaritan.self_fold_nonloss_iff : ∀ (r : Reap) (world after : Singular.World) (_reachable : Singular.WorldReachable world) (unspent : Singular.EconomicUtxo) (tx : Singular.EconomicTransaction) (b : Singular.TerminationBooking) (booker : Nat) (_matched : MatchesBooking r b) (_members : Singular.foldMembers world tx = [.termination b]) (_accepted : fold world unspent tx = .ok after) (_inputsAt : AllOrdinaryAt booker (Singular.economicSpent unspent tx)) (_outputsAt : AllOrdinaryAt booker tx.outputs), r.fReap + ordinaryAt booker (Singular.economicSpent unspent tx) ≤ (reap r).premium + ordinaryAt booker tx.outputs ↔ r.Mr + r.fReap + tx.transaction.fee ≤ r.Mc)
end CardanoKeri.Samaritan
namespace CardanoKeri.Samaritan
#check (@CardanoKeri.Samaritan.imported_fold_accounting : ∀ (world after : Singular.World) (_reachable : Singular.WorldReachable world) (unspent : Singular.EconomicUtxo) (tx : Singular.EconomicTransaction) (_accepted : fold world unspent tx = .ok after), Singular.balanced unspent.ledger tx.transaction = true ∧ Singular.foldStateLovelace (Singular.economicSpent unspent tx) = Singular.foldStateLovelace tx.outputs ∧ tx.transaction.donation = (Singular.foldObligations (Singular.foldMembers world tx)).donation ∧ Singular.foldCarrierLovelace tx.outputs = (Singular.foldObligations (Singular.foldMembers world tx)).carriers ∧ Singular.foldOrdinaryLovelace tx.outputs + tx.transaction.fee = Singular.foldOrdinaryLovelace (Singular.economicSpent unspent tx) + (Singular.foldObligations (Singular.foldMembers world tx)).tips ∧ tx.transaction.fee ≤ Singular.foldOrdinaryLovelace (Singular.economicSpent unspent tx) ∧ after.treasury = world.treasury + tx.transaction.donation ∧ Singular.requestTagsBurned unspent tx = true)
end CardanoKeri.Samaritan
namespace CardanoKeri.Registry
#check (@CardanoKeri.Registry.total_projection : ∀ (s : Sys), s.toWorld.registry = { config := s.config, trie := s.trie, held := s.carriers.map (·.original) } ∧ s.toWorld.pending = s.registrations ∧ s.toWorld.terminations = s.terminations.map (·.booking) ∧ s.toWorld.treasury = s.treasury)
end CardanoKeri.Registry
namespace CardanoKeri.Registry
#check (@CardanoKeri.Registry.reachable_wellFormed : ∀ (p : Params) (env : Env) (cfg : Singular.Config) {s : Sys} (_h : Reach p env cfg s), WellFormed p s)
end CardanoKeri.Registry
namespace CardanoKeri.Registry
#check (@CardanoKeri.Registry.active_custody_iff : ∀ (p : Params) (env : Env) (cfg : Singular.Config) {s : Sys} (_h : Reach p env cfg s) (aid : Nat), Singular.trieGet s.trie aid = .known .active ↔ ((s.carriers.filter (fun c => c.aid == aid)).length = 1 ∧ (s.terminations.filter (fun e => e.payload.aid == aid)).length = 0) ∨ ((s.carriers.filter (fun c => c.aid == aid)).length = 0 ∧ (s.terminations.filter (fun e => e.payload.aid == aid)).length = 1))
end CardanoKeri.Registry
namespace CardanoKeri.Registry
#check (@CardanoKeri.Registry.convictCkpt_iff : ∀ (env : Env) (s s' : Sys) (aid : Nat) (f : Flow), convictCkpt env s aid = .ok (f, s') ↔ ∃ c, carrierAt s aid = some c ∧ c.st = .checkpointNotConvicted ∧ (env.convictedSpend aid).isSome = true ∧ f = {} ∧ s' = { s with carriers := s.carriers.map (fun old => if old.aid == aid then (old.convicted env aid) else old) })
end CardanoKeri.Registry
namespace CardanoKeri.Registry
#check (@CardanoKeri.Registry.local_conviction_retains : ∀ (p : Params) (env : Env) (cfg : Singular.Config) {s s' : Sys} {aid : Nat} {f : Flow} {c : Carrier} (_hr : Reach p env cfg s) (_hc : carrierAt s aid = some c) (_hs : convictCkpt env s aid = .ok (f, s')), carrierAt s' aid = some (c.convicted env aid) ∧ minAdaAt s' aid = p.Mc ∧ s'.toWorld = s.toWorld ∧ s'.bindings = s.bindings ∧ s'.nextToken = s.nextToken ∧ s'.gen = s.gen ∧ s'.terminations = s.terminations ∧ s'.registrations = s.registrations ∧ (∀ other, other ≠ aid → carrierAt s' other = carrierAt s other) ∧ f = {})
end CardanoKeri.Registry
namespace CardanoKeri.Registry
#check (@CardanoKeri.Registry.bookTermination_iff : ∀ (p : Params) (s s' : Sys) (aid booker fee : Nat) (b : CardanoKeri.Registry.TerminationBooking) (f : Flow), bookTermination p s aid booker fee b = .ok (f, s') ↔ ∃ c world, carrierAt s aid = some c ∧ (c.st = .checkpointConvicted ∧ c.convictedSpend = some b.spend) ∧ b.request.key = aid ∧ b.request.destination = c.original.output ∧ b.custodyInputs = [c.original] ∧ c.minAda = p.Mc ∧ b.request.carrierAda = p.Mr ∧ b.request.declaredTip = s.config.minimumTip ∧ b.request.contents.lovelace = p.Mr + s.config.minimumTip ∧ Singular.bookTermination s.toWorld b = .ok world ∧ s' = { s with carriers := s.carriers.filter (fun old => old.aid != aid), terminations := { booking := b, payload := { aid := aid, token := c.token, spend := b.spend, original := c.original, booker := booker, bookingFee := fee } } :: s.terminations } ∧ s'.toWorld = world ∧ f = { premium := some (booker, p.Mc - p.Mr - s.config.minimumTip), bookingFee := fee, intoRequest := p.Mr + s.config.minimumTip })
end CardanoKeri.Registry
namespace CardanoKeri.Registry
#check (@CardanoKeri.Registry.pending_has_keri_authorization : ∀ (p : Params) (env : Env) (cfg : Singular.Config) {s : Sys} (_hr : Reach p env cfg s) (e : TerminationEntry) (_he : e ∈ s.terminations), ∃ before after : Sys, ∃ c : Carrier, Reach p env cfg before ∧ carrierAt before e.payload.aid = some c ∧ c.token = e.payload.token ∧ env.convictedSpend e.payload.aid = some e.payload.spend ∧ c.original = e.payload.original ∧ c.st = .checkpointNotConvicted ∧ (env.convictedSpend e.payload.aid).isSome = true ∧ convictCkpt env before e.payload.aid = .ok ({}, after))
end CardanoKeri.Registry
namespace CardanoKeri.Registry
#check (@CardanoKeri.Registry.booking_keeps_prior_pending : ∀ (p : Params) {s s' : Sys} {aid booker fee : Nat} {b : CardanoKeri.Registry.TerminationBooking} {f : Flow} (_hs : bookTermination p s aid booker fee b = .ok (f, s')) {ref : Singular.OutRef} {e : TerminationEntry} (_hp : pendingAt s ref = some e), ref ≠ b.request.reference ∧ pendingAt s' ref = some e ∧ s'.config = s.config ∧ s'.trie = s.trie ∧ s'.gen = s.gen ∧ s'.registrations = s.registrations ∧ s'.treasury = s.treasury ∧ s'.bindings = s.bindings ∧ s'.nextToken = s.nextToken)
end CardanoKeri.Registry
namespace CardanoKeri.Registry
#check (@CardanoKeri.Registry.booking_keeps_active_supply : ∀ (p : Params) (env : Env) (cfg : Singular.Config) {s s' : Sys} {aid booker fee : Nat} {b : CardanoKeri.Registry.TerminationBooking} {f : Flow} (_hr : Reach p env cfg s) (_hs : bookTermination p s aid booker fee b = .ok (f, s')), Singular.trieGet s'.trie aid = .known .active ∧ Singular.worldSingularSupply s'.toWorld aid = 1 ∧ carrierAt s' aid = none ∧ ∃ e, pendingAt s' b.request.reference = some e ∧ e.booking = b ∧ e.payload.aid = aid ∧ bindingAt s' aid = some e.payload.token)
end CardanoKeri.Registry
namespace CardanoKeri.Registry
#check (@CardanoKeri.Registry.fold_sound : ∀ (p : Params) {s s' : Sys} {gen plugin : Nat} {u : Singular.EconomicUtxo} {tx : Singular.EconomicTransaction} {f : Flow} (_hs : fold p s gen plugin u tx = .ok (f, s')), gen = s.gen ∧ plugin = s.config.applicationPolicy ∧ Singular.foldAccepted s.toWorld u tx = .ok s'.toWorld ∧ s'.gen = s.gen + 1 ∧ s'.registrations = s.registrations.filter (fun b => !Singular.inputsContainReference tx.transaction.inputs b.request.reference) ∧ s'.terminations = s.terminations.filter (fun e => !Singular.inputsContainReference tx.transaction.inputs e.booking.request.reference))
end CardanoKeri.Registry
namespace CardanoKeri.Registry
#check (@CardanoKeri.Registry.fold_complete : ∀ (p : Params) (env : Env) (cfg : Singular.Config) {s : Sys} (_hr : Reach p env cfg s) (u : Singular.EconomicUtxo) (tx : Singular.EconomicTransaction) (world : Singular.World) (_accepted : Singular.foldAccepted s.toWorld u tx = .ok world), ∃ f s', fold p s s.gen s.config.applicationPolicy u tx = .ok (f, s') ∧ s'.toWorld = world)
end CardanoKeri.Registry
namespace CardanoKeri.Registry
#check (@CardanoKeri.Registry.fold_keeps_unselected : ∀ (p : Params) (env : Env) (cfg : Singular.Config) {s s' : Sys} (_hr : Reach p env cfg s) {gen plugin : Nat} {u : Singular.EconomicUtxo} {tx : Singular.EconomicTransaction} {f : Flow} (_hs : fold p s gen plugin u tx = .ok (f, s')) {ref : Singular.OutRef} {e : TerminationEntry} (_hp : pendingAt s ref = some e) (_hn : Singular.inputsContainReference tx.transaction.inputs ref = false), pendingAt s' ref = some e ∧ Singular.trieGet s'.trie e.payload.aid = .known .active ∧ bindingAt s' e.payload.aid = some e.payload.token ∧ Singular.worldSingularSupply s'.toWorld e.payload.aid = 1)
end CardanoKeri.Registry
namespace CardanoKeri.Registry
#check (@CardanoKeri.Registry.fold_consumes_exact : ∀ (p : Params) (env : Env) (cfg : Singular.Config) {s s' : Sys} (_hr : Reach p env cfg s) {gen plugin : Nat} {u : Singular.EconomicUtxo} {tx : Singular.EconomicTransaction} {f : Flow} (_hs : fold p s gen plugin u tx = .ok (f, s')) {ref : Singular.OutRef} {e : TerminationEntry} (_hp : pendingAt s ref = some e) (_hc : Singular.inputsContainReference tx.transaction.inputs ref = true), pendingAt s' ref = none ∧ carrierAt s' e.payload.aid = none ∧ Singular.trieGet s'.trie e.payload.aid = .known .terminal ∧ Singular.worldSingularSupply s'.toWorld e.payload.aid = 0 ∧ bindingAt s' e.payload.aid = some e.payload.token ∧ ((tx.singularMint.filter (fun pair => decide (pair.1 = s.config.singularTag e.payload.aid))).map Prod.snd).sum = -1 ∧ (tx.outputs.flatMap (·.singularTags)).count (s.config.singularTag e.payload.aid) = 0)
end CardanoKeri.Registry
namespace CardanoKeri.Registry
#check (@CardanoKeri.Registry.registration_posted_value : ∀ (p : Params) {env : Env} {s s' : Sys} {b : Singular.RegistrationBooking} {f : Flow} (_hs : bookRegistration p env s b = .ok (f, s')), p.Mc + p.D ≤ b.request.carrierAda ∧ b.request.declaredTip = s.config.minimumTip ∧ b.request.contents.lovelace = b.request.registrationCost + s.config.minimumTip + b.request.carrierAda ∧ f = { deposited := b.request.contents.lovelace })
end CardanoKeri.Registry
namespace CardanoKeri.Registry
#check (@CardanoKeri.Registry.registration_delivery : ∀ (p : Params) {s s' : Sys} {gen plugin : Nat} {u : Singular.EconomicUtxo} {tx : Singular.EconomicTransaction} {f : Flow} (_hs : fold p s gen plugin u tx = .ok (f, s')) (b : Singular.RegistrationBooking) (_selected : Singular.FoldMember.registration b ∈ Singular.foldMembers s.toWorld tx), ∃ output : Singular.EconomicOutput, tx.outputs.filter (fun o => o.singularTags.contains (s.config.singularTag b.request.key)) = [output] ∧ output.output.address = some b.request.destination ∧ output.output.datumValue = b.request.datum ∧ output.output.datum = Singular.datumFormOf b.request.datum ∧ output.output.lovelace = b.request.carrierAda ∧ output.singularTags = [s.config.singularTag b.request.key] ∧ output.output.stateTokens = 0 ∧ output.request = none ∧ output.contents.trieReadyTags = [] ∧ output.contents.applicationTags = [] ∧ Singular.foldBareValue output = true)
end CardanoKeri.Registry
namespace CardanoKeri.Registry
#check (@CardanoKeri.Registry.leaf_change_requires_fold : ∀ (p : Params) (env : Env) {s s' : Sys} {action : Action} {f : Flow} (_hs : stepFn p env action s = .ok (f, s')) (aid : Nat) (_changed : Singular.trieGet s'.trie aid ≠ Singular.trieGet s.trie aid), ∃ gen plugin u tx, action = .fold gen plugin u tx)
end CardanoKeri.Registry
namespace CardanoKeri.Registry
#check (@CardanoKeri.Registry.key_terminal_preserved : ∀ (p : Params) (env : Env) (cfg : Singular.Config) {s s' : Sys} (_hr : Reach p env cfg s) {action : Action} {f : Flow} (_hs : stepFn p env action s = .ok (f, s')) (aid : Nat) (_retired : Singular.trieGet s.trie aid = .known .terminal), Singular.trieGet s'.trie aid = .known .terminal ∧ carrierAt s' aid = none ∧ (s'.terminations.filter (fun e => e.payload.aid == aid)) = [])
end CardanoKeri.Registry
namespace CardanoKeri.Registry
#check (@CardanoKeri.Registry.completion_receipt_effects : ∀ (p : Params) (env : Env) (cfg : Singular.Config) (r : FoldReceipt p env cfg) (ref : Singular.OutRef) (aid token : Nat) (_hc : Completes r ref aid token), Singular.foldAccepted r.before.toWorld r.unspent r.transaction = .ok r.after.toWorld ∧ pendingAt r.after ref = none ∧ carrierAt r.after aid = none ∧ Singular.trieGet r.after.trie aid = .known .terminal ∧ Singular.worldSingularSupply r.after.toWorld aid = 0 ∧ bindingAt r.after aid = some token)
end CardanoKeri.Registry
namespace CardanoKeri.Registry
#check (@CardanoKeri.Registry.completion_not_unselected : ∀ (p : Params) (env : Env) (cfg : Singular.Config) (r : FoldReceipt p env cfg) (ref : Singular.OutRef) (aid token : Nat) (_hu : Singular.inputsContainReference r.transaction.transaction.inputs ref = false), ¬ Completes r ref aid token)
end CardanoKeri.Registry
namespace CardanoKeri.Registry
#check (@CardanoKeri.Registry.fold_iff : ∀ (p : Params) (s s' : Sys) (gen plugin : Nat) (u : Singular.EconomicUtxo) (tx : Singular.EconomicTransaction) (f : Flow), fold p s gen plugin u tx = .ok (f, s') ↔ gen = s.gen ∧ plugin = s.config.applicationPolicy ∧ ∃ world, Singular.foldAccepted s.toWorld u tx = .ok world ∧ foldResult p s tx world = .ok (f, s'))
end CardanoKeri.Registry
namespace CardanoKeri.Registry
#check (@CardanoKeri.Registry.fold_stale_refused : ∀ (p : Params) (s : Sys) (gen plugin : Nat) (u : Singular.EconomicUtxo) (tx : Singular.EconomicTransaction) (_hg : gen ≠ s.gen), (fold p s gen plugin u tx).toOption = none)
end CardanoKeri.Registry
namespace CardanoKeri.Registry
#check (@CardanoKeri.Registry.fold_plugin_swap_refused : ∀ (p : Params) (s : Sys) (gen plugin : Nat) (u : Singular.EconomicUtxo) (tx : Singular.EconomicTransaction) (_hp : plugin ≠ s.config.applicationPolicy), (fold p s gen plugin u tx).toOption = none)
end CardanoKeri.Registry
namespace CardanoKeri.Registry
#check (@CardanoKeri.Registry.fold_empty_refused : ∀ (p : Params) (s : Sys) (gen plugin : Nat) (u : Singular.EconomicUtxo) (tx : Singular.EconomicTransaction) (_he : Singular.foldMembers s.toWorld tx = []), (fold p s gen plugin u tx).toOption = none)
end CardanoKeri.Registry
namespace CardanoKeri.Registry
#check (@CardanoKeri.Registry.generation_cannot_be_reused : ∀ (p : Params) {s s' : Sys} {gen plugin : Nat} {u : Singular.EconomicUtxo} {tx : Singular.EconomicTransaction} {f : Flow} (_hs : fold p s gen plugin u tx = .ok (f, s')) (plugin' : Nat) (u' : Singular.EconomicUtxo) (tx' : Singular.EconomicTransaction), (fold p s' gen plugin' u' tx').toOption = none)
end CardanoKeri.Registry
namespace CardanoKeri.Registry
#check (@CardanoKeri.Registry.config_and_generation_frame : ∀ (p : Params) (env : Env) {s s' : Sys} {action : Action} {f : Flow} (_hs : stepFn p env action s = .ok (f, s')), s'.config = { s.config with root := s'.config.root } ∧ (s'.gen = s.gen ∨ s'.gen = s.gen + 1) ∧ ((∀ gen plugin u tx, action ≠ .fold gen plugin u tx) → s'.gen = s.gen ∧ s'.config = s.config ∧ s'.trie = s.trie))
end CardanoKeri.Registry
namespace CardanoKeri.Registry
#check (@CardanoKeri.Registry.registered_key_permanent : ∀ (p : Params) (env : Env) {s s' : Sys} {action : Action} {f : Flow} (_hs : stepFn p env action s = .ok (f, s')) (aid : Nat) (_hk : Singular.trieGet s.trie aid = .known .active ∨ Singular.trieGet s.trie aid = .known .terminal), Singular.trieGet s'.trie aid = .known .active ∨ Singular.trieGet s'.trie aid = .known .terminal)
end CardanoKeri.Registry
namespace CardanoKeri.Registry
#check (@CardanoKeri.Registry.terminal_leaf_permanent : ∀ (p : Params) (env : Env) {s s' : Sys} {action : Action} {f : Flow} (_hs : stepFn p env action s = .ok (f, s')) (aid : Nat) (_hk : Singular.trieGet s.trie aid = .known .terminal), Singular.trieGet s'.trie aid = .known .terminal)
end CardanoKeri.Registry
namespace CardanoKeri.Registry
#check (@CardanoKeri.Registry.current_sys_fold_accounting : ∀ (p : Params) (env : Env) (cfg : Singular.Config) {s s' : Sys} (_hr : Reach p env cfg s) {gen plugin : Nat} {u : Singular.EconomicUtxo} {tx : Singular.EconomicTransaction} {f : Flow} (_hs : fold p s gen plugin u tx = .ok (f, s')), Singular.balanced u.ledger tx.transaction = true ∧ Singular.foldStateLovelace (Singular.economicSpent u tx) = Singular.foldStateLovelace tx.outputs ∧ tx.transaction.donation = (Singular.foldObligations (Singular.foldMembers s.toWorld tx)).donation ∧ Singular.foldCarrierLovelace tx.outputs = (Singular.foldObligations (Singular.foldMembers s.toWorld tx)).carriers ∧ Singular.foldOrdinaryLovelace tx.outputs + tx.transaction.fee = Singular.foldOrdinaryLovelace (Singular.economicSpent u tx) + (Singular.foldObligations (Singular.foldMembers s.toWorld tx)).tips ∧ tx.transaction.fee ≤ Singular.foldOrdinaryLovelace (Singular.economicSpent u tx) ∧ s'.treasury = s.treasury + tx.transaction.donation ∧ Singular.requestTagsBurned u tx = true)
end CardanoKeri.Registry
namespace CardanoKeri.Registry
#check (@CardanoKeri.Registry.wellFormed_initial : ∀ (p : Params) (cfg : Singular.Config), WellFormed p (Sys.init cfg))
end CardanoKeri.Registry
namespace CardanoKeri.Registry
#check (@CardanoKeri.Registry.wellFormed_step : ∀ (p : Params) (env : Env) {s s' : Sys} (_hw : WellFormed p s) {action : Action} {f : Flow} (_hs : stepFn p env action s = .ok (f, s')), WellFormed p s')
end CardanoKeri.Registry
namespace CardanoKeri.Registry
#check (@CardanoKeri.Registry.reachable_binding_domain : ∀ (p : Params) (env : Env) (cfg : Singular.Config) {s : Sys} (_hr : Reach p env cfg s) (aid : Nat), (∃ token, bindingAt s aid = some token) ↔ (Singular.trieGet s.trie aid = .known .active ∨ Singular.trieGet s.trie aid = .known .terminal))
end CardanoKeri.Registry
namespace CardanoKeri.Registry
#check (@CardanoKeri.Registry.pending_lookup_mem : ∀ (s : Sys) (ref : Singular.OutRef) (e : TerminationEntry) (_hp : pendingAt s ref = some e), e ∈ s.terminations ∧ e.booking.request.reference = ref)
end CardanoKeri.Registry
namespace CardanoKeri.Registry
#check (@CardanoKeri.Registry.pending_preserved_unless_consumed : ∀ (p : Params) (env : Env) (cfg : Singular.Config) {s s' : Sys} (_hr : Reach p env cfg s) {action : Action} {f : Flow} (_hs : stepFn p env action s = .ok (f, s')) (ref : Singular.OutRef) (e : TerminationEntry) (_hp : pendingAt s ref = some e) (_hn : ¬ ConsumesPending ref action), pendingAt s' ref = some e ∧ bindingAt s' e.payload.aid = some e.payload.token ∧ Singular.trieGet s'.trie e.payload.aid = .known .active ∧ Singular.worldSingularSupply s'.toWorld e.payload.aid = 1)
end CardanoKeri.Registry
namespace CardanoKeri.Registry
#check (@CardanoKeri.Registry.fold_signers_irrelevant : ∀ (p : Params) (s : Sys) (gen plugin : Nat) (u : Singular.EconomicUtxo) (tx : Singular.EconomicTransaction) (signers : List Nat), fold p s gen plugin u { tx with transaction := { tx.transaction with signers := signers } } = fold p s gen plugin u tx)
end CardanoKeri.Registry
namespace CardanoKeri.Registry
#check (@CardanoKeri.Registry.registered_registration_refused : ∀ (p : Params) (s : Sys) (gen plugin : Nat) (u : Singular.EconomicUtxo) (tx : Singular.EconomicTransaction) (b : Singular.RegistrationBooking) (_selected : Singular.FoldMember.registration b ∈ Singular.foldMembers s.toWorld tx) (_known : Singular.trieGet s.trie b.request.key = .known .active ∨ Singular.trieGet s.trie b.request.key = .known .terminal), (fold p s gen plugin u tx).toOption = none)
end CardanoKeri.Registry
namespace CardanoKeri.Checkpoint
#check (@CardanoKeri.Checkpoint.checkpoint_convicted_has_no_local_exit : ∀ (p : Params) (env : Env) (h : Hash) (a : Action) (now : Slot), stepFn p env a now (.checkpointConvicted h) = none)
end CardanoKeri.Checkpoint
namespace CardanoKeri.Checkpoint
#check (@CardanoKeri.Checkpoint.checkpoint_convicted_consumer_refused : ∀ (p : Params) (now : Slot) (h : Hash), ¬ consumableState p now (.checkpointConvicted h) ∧ consumableStateB p now (.checkpointConvicted h) = false)
end CardanoKeri.Checkpoint
namespace CardanoKeri.Checkpoint
#check (@CardanoKeri.Checkpoint.checkpoint_convicted_custody_observations : ∀ (p : Params) (h : Hash), (State.checkpointConvicted h).hasOutput = true ∧ (State.checkpointConvicted h).representativeHeld = 1 ∧ (State.checkpointConvicted h).leaf = .keyActive ∧ (State.checkpointConvicted h).sn? = some h.sn ∧ (State.checkpointConvicted h).dregHeld p = 0 ∧ (State.checkpointConvicted h).bHeld p = 0 ∧ (State.checkpointConvicted h).poolHeld = 0)
end CardanoKeri.Checkpoint
namespace CardanoKeri.Checkpoint
#check (@CardanoKeri.Checkpoint.T8_sysstep_partition : ∀ (p : Params) (env : SystemEnv) {s s' : Sys} (_h : SysStep p env s s'), RegistrationEvent p env s s' ∨ LocalEvent p env s s' ∨ BookingEvent s s' ∨ CompletionEvent s s' ∨ OpenEvent s s' ∨ RevealEvent s s' ∨ SweepEvent s s')
end CardanoKeri.Checkpoint
namespace CardanoKeri.Checkpoint
#check (@CardanoKeri.Checkpoint.local_event_preserves_associations : ∀ (p : Params) (env : SystemEnv) {s s' : Sys} (_h : LocalEvent p env s s'), s'.origins = s.origins ∧ s'.pending = s.pending)
end CardanoKeri.Checkpoint
namespace CardanoKeri.Checkpoint
#check (@CardanoKeri.Checkpoint.booking_event_preserves_checkpoint : ∀ (s s' : Sys) (_h : BookingEvent s s'), s'.states = s.states ∧ s'.leaves = s.leaves ∧ s'.origins = s.origins)
end CardanoKeri.Checkpoint
namespace CardanoKeri.Checkpoint
#check (@CardanoKeri.Checkpoint.indexed_receipt_preserves_origin_config : ∀ (association : PendingAssociation) (receipt : CardanoKeri.Registry.FoldReceipt association.origin.parameters association.origin.environment association.origin.configuration), receipt.before.config = { association.origin.configuration with root := receipt.before.config.root })
end CardanoKeri.Checkpoint
namespace CardanoKeri.Checkpoint
#check (@CardanoKeri.Checkpoint.receipt_missing_own_request_refused : ∀ (s : Sys) (aid : AID) (association : PendingAssociation) (receipt : CardanoKeri.Registry.FoldReceipt association.origin.parameters association.origin.environment association.origin.configuration) (_missing : CardanoKeri.Registry.pendingAt receipt.before association.reference = none), ¬ ReceiptMatches s aid association receipt)
end CardanoKeri.Checkpoint
namespace CardanoKeri.Checkpoint
#check (@CardanoKeri.Checkpoint.completion_uses_recorded_pending_key : ∀ (s s' : Sys) (_h : CompletionEvent s s'), ∃ aid association, s.pending aid = some association ∧ s.origins aid = some association.origin ∧ s.states aid = .checkpointConvicted association.keyState ∧ s'.states aid = .keyTerminal ∧ s'.pending aid = none ∧ s'.origins = s.origins)
end CardanoKeri.Checkpoint
namespace CardanoKeri.Checkpoint
#check (@CardanoKeri.Checkpoint.sysstep_preserves_existing_origin : ∀ (p : Params) (env : SystemEnv) {s s' : Sys} (_hs : SysStep p env s s') (aid : AID) (origin : Origin) (_ho : s.origins aid = some origin), s'.origins aid = some origin)
end CardanoKeri.Checkpoint
namespace CardanoKeri.Registry.Examples
#check (@CardanoKeri.Registry.Examples.W5_connected_termination : ∃ registered pending booked terminal, ∃ (b : CardanoKeri.Registry.TerminationBooking) (u : Singular.EconomicUtxo) (tx : Singular.EconomicTransaction) (f : Flow), RegistrationJourney registered ∧ convictCkpt env registered 11 = .ok ({}, pending) ∧ carrierAt pending 11 = some (unconvictedCarrier.convicted env 11) ∧ Singular.trieGet pending.trie 11 = .known .active ∧ b.request.reference = ⟨200, 0⟩ ∧ bookTermination p pending 11 7 1 b = .ok ({ premium := some (7, 1), intoRequest := 3, bookingFee := 1 }, booked) ∧ Singular.worldSingularSupply booked.toWorld 11 = 1 ∧ fold p booked booked.gen cfg.applicationPolicy u tx = .ok (f, terminal) ∧ Singular.trieGet terminal.trie 11 = .known .terminal ∧ Singular.worldSingularSupply terminal.toWorld 11 = 0 ∧ tx.transaction.donation = 2 ∧ Singular.foldCarrierLovelace tx.outputs = 0 ∧ pendingAt terminal ⟨200, 0⟩ = none)
end CardanoKeri.Registry.Examples
namespace CardanoKeri.Registry.Examples
#check (@CardanoKeri.Registry.Examples.phantom_binding_not_wellFormed : ¬ WellFormed p { Sys.init cfg with bindings := [(11, 0)], nextToken := 1 })
end CardanoKeri.Registry.Examples
namespace CardanoKeri.Checkpoint
#check (@CardanoKeri.Checkpoint.T8_edges_leave_the_leaf : ∀ (p : Params) (env : SystemEnv) {s : Sys} {aid : AID} {a : Action} {now : Slot} {f : Flow} {st' : State} (_hs : SysReach p env s) (_hstep : Step p (env aid) a now (s.states aid) f st'), (s.set aid st').leaves = s.leaves ↔ a.touchesLeaf = false)
end CardanoKeri.Checkpoint
namespace CardanoKeri.Checkpoint
#check (@CardanoKeri.Checkpoint.T8_leaf_states : ∀ (p : Params) (env : SystemEnv) {s : Sys} (_h : SysReach p env s) (aid : AID), (s.leaves aid = .keyActive ↔ (∃ l, s.states aid = .checkpointLive l) ∨ (∃ pending, s.states aid = .checkpointConvicted pending)) ∧ (s.leaves aid = .keyTerminal → s.states aid = .keyTerminal))
end CardanoKeri.Checkpoint
namespace CardanoKeri.Checkpoint
#check (@CardanoKeri.Checkpoint.T8_utxo_iff_active : ∀ (p : Params) (env : SystemEnv) {s : Sys} (_h : SysReach p env s) (aid : AID), (s.states aid).hasOutput = true ↔ s.leaves aid = .keyActive)
end CardanoKeri.Checkpoint
namespace CardanoKeri.Checkpoint
#check (@CardanoKeri.Checkpoint.T8_mint_once : ∀ (p : Params) (env : SystemEnv) {s : Sys} (_h : SysReach p env s) (aid : AID), ∀ refund pool0 now f st', Step p (env aid) (.register refund pool0) now (s.states aid) f st' → s.leaves aid = .keyUnknown)
end CardanoKeri.Checkpoint
namespace CardanoKeri.Checkpoint
#check (@CardanoKeri.Checkpoint.T6_component_conservation : ∀ (p : Params) (env : Env) {a : Action} {t : Slot} {s s' : State} {f : Flow} (_h : Step p env a t s f s'), s.dregHeld p + f.dregIn = s'.dregHeld p + Payment?.dreg f.refund + Payment?.dreg f.hunter + Payment?.dreg f.convictor ∧ s.bHeld p + f.bIn = s'.bHeld p + Payment?.b f.refund + Payment?.b f.hunter + Payment?.b f.convictor ∧ s.poolHeld + f.poolIn = s'.poolHeld + Payment?.pool f.refund + Payment?.pool f.hunter + Payment?.pool f.convictor)
end CardanoKeri.Checkpoint
namespace CardanoKeri.Checkpoint
#check (@CardanoKeri.Checkpoint.consumableStateB_iff : ∀ (p : Params) (now : Slot) (s : State), consumableStateB p now s = true ↔ consumableState p now s)
end CardanoKeri.Checkpoint
namespace CardanoKeri.Checkpoint
#check (@CardanoKeri.Checkpoint.T7_step_iff_stepFn : ∀ (p : Params) (env : Env) {a : Action} {t : Slot} {s s' : State} {f : Flow}, Step p env a t s f s' ↔ stepFn p env a t s = some (f, s'))
end CardanoKeri.Checkpoint
namespace CardanoKeri.Checkpoint
#check (@CardanoKeri.Checkpoint.T7_trace_iff_replay : ∀ (p : Params) (env : Env) {t : Slot} {s s' : State} {es : List (Slot × Action)}, Trace p env t s es s' ↔ replay p env t s es = some s')
end CardanoKeri.Checkpoint
namespace CardanoKeri.Checkpoint
#check (@CardanoKeri.Checkpoint.local_progress_unless_checkpoint_convicted_or_key_terminal : ∀ (p : Params) (env : Env) (t : Slot) (s : State) (_hnot : s ≠ .keyTerminal) (_hnotPending : ∀ h, s ≠ .checkpointConvicted h) (_hfresh : ∀ l, s = .checkpointLive l → l.toppedUp = false), ∃ a f s', Step p env a t s f s')
end CardanoKeri.Checkpoint
namespace CardanoKeri.Checkpoint
#check (@CardanoKeri.Checkpoint.T12_key_terminal_is_permanent : ∀ (p : Params) (env : Env) {a : Action} {t : Slot} {f : Flow} {s' : State} (_h : Step p env a t .keyTerminal f s'), False)
end CardanoKeri.Checkpoint
namespace CardanoKeri.Checkpoint
#check (@CardanoKeri.Checkpoint.T12_convict_exact : ∀ (p : Params) (env : Env) {a : Action} {t : Slot} {l : Live} {f : Flow} {pendingKey : Hash} (_h : Step p env a t (.checkpointLive l) f (.checkpointConvicted pendingKey)), pendingKey = l.hash ∧ (∃ payee c, a = .convict payee c ∧ f = { refund := some { addr := l.refundTo, b := l.bHeld p, pool := l.pool }, convictor := some { addr := payee, dreg := p.D } } ∧ c.entitles env l payee t) ∧ env.acceptsRival l.epoch l.sn = true)
end CardanoKeri.Checkpoint
namespace CardanoKeri.Checkpoint
#check (@CardanoKeri.Checkpoint.Step.convict_iff : ∀ {p : Params} {env : Env} (l : Live) (now : Slot) (payee : Addr) (c : Commitment), Step p env (.convict payee c) now (.checkpointLive l) { refund := some { addr := l.refundTo, b := l.bHeld p, pool := l.pool }, convictor := some { addr := payee, dreg := p.D } } (.checkpointConvicted l.hash) ↔ env.acceptsRival l.epoch l.sn = true ∧ c.entitles env l payee now)
end CardanoKeri.Checkpoint
namespace CardanoKeri.Checkpoint
#check (@CardanoKeri.Checkpoint.conviction_has_spent_tip_comparison : ∀ (p : Params) (env : Env) {a : Action} {t : Slot} {l : Live} {f : Flow} {key : KeyState}, Step p env a t (.checkpointLive l) f (.checkpointConvicted key) → ∃ comparison, env.comparison l.epoch l.sn = some comparison ∧ comparison.tip.epoch = l.epoch ∧ comparison.tip.sn = l.sn ∧ CardanoKeri.CheckpointConviction.accepts comparison.tip comparison.rival = true)
end CardanoKeri.Checkpoint
namespace CardanoKeri.Checkpoint
#check (@CardanoKeri.Checkpoint.old_pair_cannot_convict_new_target : ∀ (epoch sn next : Nat) (context : Duplicity.Context) (rival : Duplicity.SignedEvent) (_old : Duplicity.duplicityAt epoch sn context rival = true) (_later : sn < next), Duplicity.duplicityAt epoch next context rival = false)
end CardanoKeri.Checkpoint
namespace CardanoKeri.Checkpoint
#check (@CardanoKeri.Checkpoint.Env.duplicityAt_iff : ∀ (env : Env) (epoch : Epoch) (sn : Seq), env.duplicityAt epoch sn = true ↔ ∃ context rival, env.convictionContext epoch sn = some context ∧ env.convictionRival epoch sn = some rival ∧ CardanoKeri.Duplicity.duplicityAt epoch sn context rival = true)
end CardanoKeri.Checkpoint
namespace CardanoKeri.Checkpoint
#check (@CardanoKeri.Checkpoint.Env.inception_duplicity_refused : ∀ (env : Env) (epoch : Epoch), env.duplicityAt epoch 0 = false)
end CardanoKeri.Checkpoint
namespace CardanoKeri.Checkpoint
#check (@CardanoKeri.Checkpoint.T5_convict_enabled : ∀ (p : Params) (env : Env) (t : Slot) (l : Live) (payee : Addr) (c : Commitment) (_hdup : env.acceptsRival l.epoch l.sn = true) (_hent : c.entitles env l payee t), ∃ f, Step p env (.convict payee c) t (.checkpointLive l) f (.checkpointConvicted l.hash))
end CardanoKeri.Checkpoint
namespace CardanoKeri.Checkpoint
#check (@CardanoKeri.Checkpoint.T6_dreg_never_a_fee : ∀ (p : Params) (env : Env) {a : Action} {t : Slot} {s s' : State} {f : Flow} (_h : Step p env a t s f s'), Payment?.dreg f.hunter = 0 ∧ (Payment?.dreg f.refund ≠ 0 → Payment?.dreg f.refund = p.D ∧ s.dregHeld p = p.D ∧ s'.dregHeld p = 0) ∧ (Payment?.dreg f.convictor ≠ 0 → Payment?.dreg f.convictor = p.D ∧ s.dregHeld p = p.D ∧ ∃ l, s = .checkpointLive l ∧ s' = .checkpointConvicted l.hash))
end CardanoKeri.Checkpoint
namespace CardanoKeri.Checkpoint
#check (@CardanoKeri.Checkpoint.T8_leaf_never_key_unknown_again : ∀ (p : Params) (env : SystemEnv) {s s' : Sys} (_hs : SysReach p env s) (_h : SysStep p env s s') (aid : AID), (s.leaves aid ≠ .keyUnknown → s'.leaves aid ≠ .keyUnknown) ∧ (s.leaves aid = .keyTerminal → s'.leaves aid = .keyTerminal))
end CardanoKeri.Checkpoint
namespace CardanoKeri.Checkpoint
#check (@CardanoKeri.Checkpoint.T6_dreg_enters_only_at_birth : ∀ (p : Params) (env : Env) {a : Action} {t : Slot} {s s' : State} {f : Flow} (_h : Step p env a t s f s') (_hin : f.dregIn ≠ 0), (∃ refund pool0, a = .register refund pool0 ∧ s = .keyUnknown) ∧ f.dregIn = p.D ∧ f.bIn = p.B ∧ ∃ l', s' = .checkpointLive l' ∧ l'.frozen = false ∧ l'.bornAt = t)
end CardanoKeri.Checkpoint
namespace CardanoKeri.Checkpoint
#check (@CardanoKeri.Checkpoint.T6_deposit_requires_new_keys : ∀ (p : Params) (env : Env) {t : Slot} {l : Live} {f : Flow} {s' : State} {sn' : Seq} {payee : Addr} (_h : Step p env (.rotate sn' .deposit payee) t (.checkpointLive l) f s'), env.depositAuthorized (l.epoch + 1) = true)
end CardanoKeri.Checkpoint
namespace CardanoKeri.Checkpoint
#check (@CardanoKeri.Checkpoint.T10_bonds_are_observable : ∀ (p : Params) (l : Live) (h : Hash), (State.checkpointLive l).dregHeld p ≠ (State.checkpointConvicted h).dregHeld p ∧ (State.checkpointLive l).dregHeld p ≠ State.keyTerminal.dregHeld p ∧ (l.frozen = true → (State.checkpointLive l).bHeld p ≠ p.B))
end CardanoKeri.Checkpoint
namespace CardanoKeri.Registry
#check (@CardanoKeri.Registry.checkpoint_not_convicted_cannot_book : ∀ (p : Params) (s : Sys) (aid booker fee : Nat) (b : CardanoKeri.Registry.TerminationBooking) (c : Carrier) (_hc : carrierAt s aid = some c) (_hp : c.st = .checkpointNotConvicted), bookTermination p s aid booker fee b = .error "keri-conviction-required")
end CardanoKeri.Registry
namespace CardanoKeri.Registry.Examples
#check (@CardanoKeri.Registry.Examples.W6_unconvicted_booking_refused : Reach p env cfg registered ∧ carrierAt registered 11 = some unconvictedCarrier ∧ unconvictedCarrier.st = .checkpointNotConvicted ∧ bookTermination p registered 11 7 1 termination = .error "keri-conviction-required" ∧ minAdaAt registered 11 = 4 ∧ Singular.trieGet registered.trie 11 = .known .active)
end CardanoKeri.Registry.Examples
namespace CardanoKeri.Checkpoint
#check (@CardanoKeri.Checkpoint.T4_current_key_thief_cannot_rotate_or_freeze : ∀ (p : Params) (env : Env) {a : Action} {t : Slot} {l : Live} {f : Flow} {s' : State} (_hthief : ∀ sn', env.rotationTo l.epoch l.sn sn' = false) (_hfreeze : ∀ sn', env.freezeTo l.epoch l.sn sn' = false) (_h : Step p env a t (.checkpointLive l) f s'), a.actor ≠ .nextKeys ∧ (∀ sn' payee, a ≠ .freeze sn' payee))
end CardanoKeri.Checkpoint
namespace CardanoKeri.Checkpoint
#check (@CardanoKeri.Checkpoint.T8_freeze_and_convict_actors_are_proof : ∀ (sn' : Seq) (payee : Addr) (c : Commitment), (Action.freeze sn' payee).actor = .proof ∧ (Action.convict payee c).actor = .proof)
end CardanoKeri.Checkpoint
namespace CardanoKeri.Checkpoint
#check (@CardanoKeri.Checkpoint.key_terminal_holds_no_bonds_or_pool : ∀ (p : Params), State.keyTerminal.dregHeld p = 0 ∧ State.keyTerminal.bHeld p = 0 ∧ State.keyTerminal.poolHeld = 0)
end CardanoKeri.Checkpoint
namespace CardanoKeri.Checkpoint
#check (@CardanoKeri.Checkpoint.T1_rotate_strict : ∀ (p : Params) (env : Env) {t : Slot} {l l' : Live} {f : Flow} {sn' : Seq} {op : BondOp} {payee : Addr} (_h : Step p env (.rotate sn' op payee) t (.checkpointLive l) f (.checkpointLive l')), l.sn < l'.sn)
end CardanoKeri.Checkpoint
namespace CardanoKeri.Checkpoint
#check (@CardanoKeri.Checkpoint.T3_rotation_clears : ∀ (p : Params) (env : Env) {t : Slot} {l l' : Live} {f : Flow} {sn' : Seq} {op : BondOp} {payee : Addr} (_h : Step p env (.rotate sn' op payee) t (.checkpointLive l) f (.checkpointLive l')), l'.poisoned = false)
end CardanoKeri.Checkpoint
namespace CardanoKeri.Checkpoint
#check (@CardanoKeri.Checkpoint.T5_every_bond_option : ∀ (p : Params) (env : Env) (t : Slot) (l : Live) (sn' : Seq) (payee : Addr) (_hev : env.rotationTo l.epoch l.sn sn' = true) (_hsn : l.sn < sn'), ∀ (op : BondOp), env.bondOpOk (l.epoch + 1) op = true → ∃ (f : Flow) (l' : Live), Step p env (.rotate sn' op payee) t (.checkpointLive l) f (.checkpointLive l'))
end CardanoKeri.Checkpoint
namespace CardanoKeri.Checkpoint
#check (@CardanoKeri.Checkpoint.T5_keep_is_rotated : ∀ (p : Params) (env : Env) {t : Slot} {l : Live} {f : Flow} {s' : State} {sn' : Seq} {payee : Addr} (_hk : Step p env (.rotate sn' .keep payee) t (.checkpointLive l) f s'), f = { hunter := p.premium l payee } ∧ s' = .checkpointLive (l.rotated p sn'))
end CardanoKeri.Checkpoint
namespace CardanoKeri.Checkpoint
#check (@CardanoKeri.Checkpoint.T5_deposit_on_full_is_keep : ∀ (p : Params) (env : Env) {t : Slot} {l : Live} {f : Flow} {s' : State} {sn' : Seq} {payee : Addr} (_hfull : l.frozen = false) (_hd : Step p env (.rotate sn' .deposit payee) t (.checkpointLive l) f s'), f = { hunter := p.premium l payee } ∧ f.bIn = 0 ∧ f.dregIn = 0 ∧ f.poolIn = 0 ∧ s' = .checkpointLive (l.rotated p sn') ∧ ∃ l', s' = .checkpointLive l' ∧ l'.bornAt = l.bornAt ∧ l'.frozen = false ∧ l'.sn = sn' ∧ l'.epoch = l.epoch + 1 ∧ l'.poisoned = false ∧ l'.refundTo = l.refundTo ∧ ((p.P ≤ l.pool ∧ f.hunter = some { addr := payee, pool := p.P } ∧ l'.pool + p.P = l.pool) ∨ (l.pool < p.P ∧ f.hunter = none ∧ l'.pool = l.pool)))
end CardanoKeri.Checkpoint
namespace CardanoKeri.Checkpoint
#check (@CardanoKeri.Checkpoint.T5_keep_needs_no_intent : ∀ (p : Params) (env : Env) (t : Slot) (l : Live) (sn' : Seq) (payee : Addr) (_hev : env.rotationTo l.epoch l.sn sn' = true) (_hsn : l.sn < sn'), ∃ (f : Flow) (l' : Live), Step p env (.rotate sn' .keep payee) t (.checkpointLive l) f (.checkpointLive l'))
end CardanoKeri.Checkpoint
namespace CardanoKeri.Checkpoint
#check (@CardanoKeri.Checkpoint.T6_refund_fixed : ∀ (p : Params) (env : Env) {a : Action} {t : Slot} {l l' : Live} {f : Flow} (_h : Step p env a t (.checkpointLive l) f (.checkpointLive l')), l'.refundTo = l.refundTo)
end CardanoKeri.Checkpoint
namespace CardanoKeri.Checkpoint
#check (@CardanoKeri.Checkpoint.T6_refund_fixed_along_trace : ∀ (p : Params) (env : Env) {t : Slot} {l l' : Live} {es : List (Slot × Action)} (_h : Trace p env t (.checkpointLive l) es (.checkpointLive l')), l'.refundTo = l.refundTo)
end CardanoKeri.Checkpoint
namespace CardanoKeri.Checkpoint
#check (@CardanoKeri.Checkpoint.T6_refund_is_registration_address : ∀ (p : Params) (env : Env) {t : Slot} {l : Live} {es : List (Slot × Action)} (_h : Trace p env t .keyUnknown es (.checkpointLive l)), ∃ t0 pool0 rest, es = (t0, .register l.refundTo pool0) :: rest)
end CardanoKeri.Checkpoint
namespace CardanoKeri.Checkpoint
#check (@CardanoKeri.Checkpoint.T6_conviction_refunds_registration_address : ∀ (p : Params) (env : Env) {t t0 now : Slot} {r : Addr} {pool0 : Value} {rest : List (Slot × Action)} {l : Live} {payee : Addr} {c : Commitment} {f : Flow} {s' : State} (_h : Trace p env t .keyUnknown ((t0, .register r pool0) :: rest) (.checkpointLive l)) (_hc : Step p env (.convict payee c) now (.checkpointLive l) f s'), f.refund = some { addr := r, b := l.bHeld p, pool := l.pool })
end CardanoKeri.Checkpoint
namespace CardanoKeri.Checkpoint
#check (@CardanoKeri.Checkpoint.T6_relayer_cannot_park_age_or_close : ∀ (p : Params) (env : Env) {a : Action} {t : Slot} {l : Live} {f : Flow} {s' : State} (_h : Step p env a t (.checkpointLive l) f s') (_hno : env.depositAuthorized (l.epoch + 1) = false) (_hact : a.actor = .nextKeys), ∃ sn' payee, a = .rotate sn' .keep payee)
end CardanoKeri.Checkpoint
namespace CardanoKeri.Checkpoint
#check (@CardanoKeri.Checkpoint.T10_only_deposit_restores : ∀ (p : Params) (env : Env) {a : Action} {t t' : Slot} {l : Live} {f : Flow} {s' : State} (_h : Step p env a t (.checkpointLive l) f s') (_hfrozen : l.frozen = true) (_hc : consumableState p t' s'), (∃ sn' payee, a = .rotate sn' .deposit payee) ∧ ∃ l', s' = .checkpointLive l' ∧ l'.frozen = false ∧ l'.bornAt = l.bornAt ∧ f.bIn = p.B)
end CardanoKeri.Checkpoint
namespace CardanoKeri.Checkpoint
#check (@CardanoKeri.Checkpoint.T15_b_returns_only_by_deposit : ∀ (p : Params) (env : Env) {a : Action} {t : Slot} {l l' : Live} {f : Flow} (_h : Step p env a t (.checkpointLive l) f (.checkpointLive l')) (_hgone : l.frozen = true) (_hback : l'.frozen = false), (∃ sn' payee, a = .rotate sn' .deposit payee) ∧ f.bIn = p.B)
end CardanoKeri.Checkpoint
namespace CardanoKeri.Checkpoint
#check (@CardanoKeri.Checkpoint.Step.rotateKeepPaid_iff : ∀ {p : Params} {env : Env} (l : Live) (now : Slot) (sn' : Seq) (payee : Addr), Step p env (.rotate sn' .keep payee) now (.checkpointLive l) { hunter := some { addr := payee, pool := p.P } } (.checkpointLive { l with sn := sn', epoch := l.epoch + 1, poisoned := false, toppedUp := false, pool := l.pool - p.P }) ↔ env.rotationTo l.epoch l.sn sn' = true ∧ l.sn < sn' ∧ p.P ≤ l.pool)
end CardanoKeri.Checkpoint
namespace CardanoKeri.Checkpoint
#check (@CardanoKeri.Checkpoint.Step.rotateKeepUnpaid_iff : ∀ {p : Params} {env : Env} (l : Live) (now : Slot) (sn' : Seq) (payee : Addr), Step p env (.rotate sn' .keep payee) now (.checkpointLive l) {} (.checkpointLive { l with sn := sn', epoch := l.epoch + 1, poisoned := false, toppedUp := false }) ↔ env.rotationTo l.epoch l.sn sn' = true ∧ l.sn < sn' ∧ l.pool < p.P)
end CardanoKeri.Checkpoint
namespace CardanoKeri.Checkpoint
#check (@CardanoKeri.Checkpoint.Step.rotateDepositPaid_iff : ∀ {p : Params} {env : Env} (l : Live) (now : Slot) (sn' : Seq) (payee : Addr), Step p env (.rotate sn' .deposit payee) now (.checkpointLive l) { bIn := p.B - l.bHeld p, hunter := some { addr := payee, pool := p.P } } (.checkpointLive { l with sn := sn', epoch := l.epoch + 1, poisoned := false, frozen := false, toppedUp := false, pool := l.pool - p.P }) ↔ env.rotationTo l.epoch l.sn sn' = true ∧ l.sn < sn' ∧ env.depositAuthorized (l.epoch + 1) = true ∧ p.P ≤ l.pool)
end CardanoKeri.Checkpoint
namespace CardanoKeri.Checkpoint
#check (@CardanoKeri.Checkpoint.Step.rotateDepositUnpaid_iff : ∀ {p : Params} {env : Env} (l : Live) (now : Slot) (sn' : Seq) (payee : Addr), Step p env (.rotate sn' .deposit payee) now (.checkpointLive l) { bIn := p.B - l.bHeld p } (.checkpointLive { l with sn := sn', epoch := l.epoch + 1, poisoned := false, frozen := false, toppedUp := false }) ↔ env.rotationTo l.epoch l.sn sn' = true ∧ l.sn < sn' ∧ env.depositAuthorized (l.epoch + 1) = true ∧ l.pool < p.P)
end CardanoKeri.Checkpoint
namespace CardanoKeri.Registry
#check (@CardanoKeri.Registry.return_sound : ∀ (s s' : Sys) (u : Singular.EconomicUtxo) (tx : Singular.Rejection) (f : Flow) (_hs : returnRequests s u tx = .ok (f, s')), (∃ interval, tx.transaction.transaction.validity = some interval ∧ tx.members.all (fun m => (returnedRegistration s m).isSome) = true ∧ tx.members.all (returnMemberReady s interval) = true) ∧ Singular.balanced u.ledger tx.transaction.transaction = true ∧ Singular.rejectionAccepted s.toWorld u tx = .ok s'.toWorld ∧ s'.carriers = s.carriers ∧ s'.terminations = s.terminations ∧ s'.config = s.config ∧ s'.trie = s.trie ∧ s'.gen = s.gen ∧ s'.treasury = s.treasury ∧ s'.bindings = s.bindings ∧ s'.nextToken = s.nextToken ∧ f = {})
end CardanoKeri.Registry
namespace CardanoKeri.Registry
#check (@CardanoKeri.Registry.termination_return_refused : ∀ (p : Params) (env : Env) (cfg : Singular.Config) {s : Sys} (_hr : Reach p env cfg s) (ref : Singular.OutRef) (e : TerminationEntry) (_hp : pendingAt s ref = some e) (u : Singular.EconomicUtxo) (tx : Singular.Rejection) (reason : Singular.RejectReason) (_member : (ref, reason) ∈ tx.members), (returnRequests s u tx).toOption = none)
end CardanoKeri.Registry
namespace CardanoKeri.Registry
#check (@CardanoKeri.Registry.return_refund_floor : ∀ (s s' : Sys) (u : Singular.EconomicUtxo) (tx : Singular.Rejection) (f : Flow) (_hs : returnRequests s u tx = .ok (f, s')), ∀ address, Singular.refundOwed (Singular.rejectedRequests s.toWorld tx.members) false address ≤ Singular.refundPaid tx.transaction address)
end CardanoKeri.Registry
namespace CardanoKeri.Registry
#check (@CardanoKeri.Registry.fold_ends_by_deadline : ∀ (p : Params) {s s' : Sys} {gen plugin : Nat} {u : Singular.EconomicUtxo} {tx : Singular.EconomicTransaction} {f : Flow} (_hs : fold p s gen plugin u tx = .ok (f, s')) {b : Singular.RegistrationBooking} (_selected : Singular.FoldMember.registration b ∈ Singular.foldMembers s.toWorld tx), ∃ interval, tx.transaction.validity = some interval ∧ b.request.submittedAt ≤ interval.lower ∧ interval.upper ≤ deadline s.config b.request)
end CardanoKeri.Registry
namespace CardanoKeri.Registry
#check (@CardanoKeri.Registry.return_starts_at_deadline : ∀ (p : Params) {s s' : Sys} (_hw : WellFormed p s) {u : Singular.EconomicUtxo} {tx : Singular.Rejection} {f : Flow} (_hs : returnRequests s u tx = .ok (f, s')) {b : Singular.RegistrationBooking} (_hb : b ∈ s.registrations) {member : Singular.OutRef × Singular.RejectReason} (_named : member ∈ tx.members) (_ref : member.1 = b.request.reference), ∃ interval, tx.transaction.transaction.validity = some interval ∧ deadline s.config b.request ≤ interval.lower)
end CardanoKeri.Registry
namespace CardanoKeri.Registry
#check (@CardanoKeri.Registry.consumed_registration_spends : ∀ (p : Params) (env : Env) {s s' : Sys} (_hw : WellFormed p s) {action : Action} {f : Flow} (_hs : stepFn p env action s = .ok (f, s')) {b : Singular.RegistrationBooking} (_hb : b ∈ s.registrations) (_gone : b ∉ s'.registrations), (∃ gen plugin u tx interval, action = .fold gen plugin u tx ∧ tx.transaction.validity = some interval ∧ interval.upper ≤ deadline s.config b.request) ∨ (∃ u tx interval, action = .returnRequests u tx ∧ tx.transaction.transaction.validity = some interval ∧ deadline s.config b.request ≤ interval.lower))
end CardanoKeri.Registry
namespace CardanoKeri.Registry
#check (@CardanoKeri.Registry.window_spend_is_fold : ∀ (p : Params) (env : Env) {s s' : Sys} (_hw : WellFormed p s) {action : Action} {f : Flow} (_hs : stepFn p env action s = .ok (f, s')) {b : Singular.RegistrationBooking} (_hb : b ∈ s.registrations) (_gone : b ∉ s'.registrations) (_notFold : ∀ gen plugin u tx, action ≠ .fold gen plugin u tx), ∃ u tx interval, action = .returnRequests u tx ∧ tx.transaction.transaction.validity = some interval ∧ deadline s.config b.request ≤ interval.lower)
end CardanoKeri.Registry
namespace CardanoKeri.Registry
#check (@CardanoKeri.Registry.return_pays_refund_address : ∀ (p : Params) {s s' : Sys} (_hw : WellFormed p s) {u : Singular.EconomicUtxo} {tx : Singular.Rejection} {f : Flow} (_hs : returnRequests s u tx = .ok (f, s')) {b : Singular.RegistrationBooking} (_hb : b ∈ s.registrations) {member : Singular.OutRef × Singular.RejectReason} (_named : member ∈ tx.members) (_ref : member.1 = b.request.reference), b.request.contents.lovelace - b.request.declaredTip ≤ Singular.refundPaid tx.transaction b.request.refundAddress)
end CardanoKeri.Registry
namespace CardanoKeri.Registry
#check (@CardanoKeri.Registry.duplicate_returned_after_deadline : ∀ (p : Params) (env : Env) {s s' : Sys} (_hw : WellFormed p s) {action : Action} {f : Flow} (_hs : stepFn p env action s = .ok (f, s')) {b : Singular.RegistrationBooking} (_hb : b ∈ s.registrations) (_gone : b ∉ s'.registrations) (_known : Singular.trieGet s.trie b.request.key = .known .active ∨ Singular.trieGet s.trie b.request.key = .known .terminal), ∃ u tx interval, action = .returnRequests u tx ∧ tx.transaction.transaction.validity = some interval ∧ deadline s.config b.request ≤ interval.lower)
end CardanoKeri.Registry
namespace CardanoKeri.Registry
#check (@CardanoKeri.Registry.termination_custody_only_fold : ∀ (p : Params) (env : Env) {s s' : Sys} {action : Action} {f : Flow} (_hs : stepFn p env action s = .ok (f, s')) (ref : Singular.OutRef) (e : TerminationEntry) (_hp : pendingAt s ref = some e) (_gone : pendingAt s' ref ≠ some e), ConsumesPending ref action)
end CardanoKeri.Registry
namespace CardanoKeri.Registry
#check (@CardanoKeri.Registry.return_interval_present : ∀ (s : Sys) (u : Singular.EconomicUtxo) (r : Singular.Rejection) (_missing : r.transaction.transaction.validity = none), returnRequests s u r = .error "keri-return-interval-missing")
end CardanoKeri.Registry
namespace CardanoKeri.Registry
#check (@CardanoKeri.Registry.return_member_is_registration : ∀ (s : Sys) (interval : Singular.Interval) (member : Singular.OutRef × Singular.RejectReason) (b : Singular.RegistrationBooking) (_found : returnedRegistration s member = some b), Singular.rejectionMemberRefusal s.toWorld interval member = Singular.registrationRejectionGround s.toWorld b.request interval member.2)
end CardanoKeri.Registry
namespace CardanoKeri.Application
open Singular SingularApplicationHeld in
#check (@CardanoKeri.Application.registration_spend_is_fold_or_return : ∀ (i : Interpretation) (env : Env) (rp : CardanoKeri.Registry.Params) (cp : CardanoKeri.Checkpoint.Params) (release : PublishedRelease) (o : Observation) (_ok : accepted i env rp cp release o = true) {input : ObservedOutput} {data : RegistrationData} (_mem : input ∈ o.inputs) (_atApplication : input.credential = release.applicationCredential) (_hd : decoded i.decode input = some (.registration data)), ∃ c, configurationOf i release data.registry o = some c ∧ parametersValid c.parameters = true ∧ approvalBurned i release data o = true ∧ ((∃ index holding, Action.foldRegistration input.reference index ∈ o.actions ∧ o.outputs[index]? = some holding ∧ foldWindow data o.interval = true ∧ delivered i data holding o = true) ∨ (Action.returnRegistration input.reference ∈ o.actions ∧ returnWindow data o.interval = true ∧ input.lovelace - c.parameters.minimumTip ≤ paidTo i o.outputs data.refundAddress)))
end CardanoKeri.Application
namespace CardanoKeri.Application
open Singular SingularApplicationHeld in
#check (@CardanoKeri.Application.before_deadline_only_fold : ∀ (i : Interpretation) (env : Env) (rp : CardanoKeri.Registry.Params) (cp : CardanoKeri.Checkpoint.Params) (release : PublishedRelease) (o : Observation) (_ok : accepted i env rp cp release o = true) {input : ObservedOutput} {data : RegistrationData} (_mem : input ∈ o.inputs) (_atApplication : input.credential = release.applicationCredential) (_hd : decoded i.decode input = some (.registration data)) (_early : o.interval.lower < data.processDeadline), ∃ c index holding, configurationOf i release data.registry o = some c ∧ Action.foldRegistration input.reference index ∈ o.actions ∧ o.outputs[index]? = some holding ∧ delivered i data holding o = true)
end CardanoKeri.Application
namespace CardanoKeri.Application
open Singular SingularApplicationHeld in
#check (@CardanoKeri.Application.return_pays_refund_address : ∀ (i : Interpretation) (env : Env) (rp : CardanoKeri.Registry.Params) (cp : CardanoKeri.Checkpoint.Params) (release : PublishedRelease) (o : Observation) (_ok : accepted i env rp cp release o = true) {input : ObservedOutput} {data : RegistrationData} {c : Configuration} (_named : namedInput o input.reference = some input) (_hd : decoded i.decode input = some (.registration data)) (_hc : configurationOf i release data.registry o = some c) (_returned : Action.returnRegistration input.reference ∈ o.actions), data.processDeadline ≤ o.interval.lower ∧ input.lovelace - c.parameters.minimumTip ≤ paidTo i o.outputs data.refundAddress)
end CardanoKeri.Application
namespace CardanoKeri.Application
open Singular SingularApplicationHeld in
#check (@CardanoKeri.Application.termination_only_by_fold : ∀ (i : Interpretation) (env : Env) (rp : CardanoKeri.Registry.Params) (cp : CardanoKeri.Checkpoint.Params) (release : PublishedRelease) (o : Observation) (_ok : accepted i env rp cp release o = true) {input : ObservedOutput} (_mem : input ∈ o.inputs) (_atApplication : input.credential = release.applicationCredential) (_notRequest : ∀ data, decoded i.decode input ≠ some (.registration data)), ∃ registry key, Action.foldTermination input.reference registry key ∈ o.actions ∧ (configurationOf i release registry o).isSome = true ∧ SingularApplicationHeld.Assets.mintQty o.assets (terminationApproval i.hash i.code release registry key) = -1 ∧ SingularApplicationHeld.Assets.mintQty o.assets (activeAsset i.hash i.code registry key) = -1 ∧ o.assets.invoked.contains registry.policy = true)
end CardanoKeri.Application
namespace CardanoKeri.Application
open Singular SingularApplicationHeld in
#check (@CardanoKeri.Application.treasury_covers_registration_costs : ∀ (i : Interpretation) (env : Env) (rp : CardanoKeri.Registry.Params) (cp : CardanoKeri.Checkpoint.Params) (release : PublishedRelease) (o : Observation) (_ok : accepted i env rp cp release o = true), requiredTreasury i release o ≤ o.donation)
end CardanoKeri.Application
namespace CardanoKeri.Application
open Singular SingularApplicationHeld in
#check (@CardanoKeri.Application.folded_cost_in_donation : ∀ (i : Interpretation) (env : Env) (rp : CardanoKeri.Registry.Params) (cp : CardanoKeri.Checkpoint.Params) (release : PublishedRelease) (o : Observation) (_ok : accepted i env rp cp release o = true) {ref : OutRef} {index : Nat} {input : ObservedOutput} {data : RegistrationData} {p : ApplicationParameters} (_folded : Action.foldRegistration ref index ∈ o.actions) (_hs : spentRequest i release o ref = some (input, data, p)), p.registrationCost ≤ o.donation)
end CardanoKeri.Application
namespace CardanoKeri.Application
open Singular SingularApplicationHeld in
#check (@CardanoKeri.Application.configuration_refuses_retraction : ∀ (i : Interpretation) (release : PublishedRelease) (seed : OutRef) {output : ObservedOutput} (o : Observation) {c : Configuration}, Eq.{1} (configurationDatum i output) (some.{0} c) → Ne.{1} (ApplicationParameters.retractTime (Configuration.parameters c)) 0 → Eq.{1} (createConfiguration i release seed output o) false)
end CardanoKeri.Application
namespace CardanoKeri.Application
open Singular SingularApplicationHeld in
#check (@CardanoKeri.Application.booking_inversion : ∀ (i : Interpretation) (env : Env) (rp : Registry.Params) (cp : Checkpoint.Params) (release : PublishedRelease) (o : Observation) {output : ObservedOutput}, Eq.{1} (bookRegistration i env rp cp release o output) true → Exists.{1} fun data => Exists.{1} fun c => And (Eq.{1} (decoded (Interpretation.decode i) output) (some.{0} (ApplicationDatum.registration data))) (And (Eq.{1} (configurationOf i release (RegistrationData.registry data) o) (some.{0} c)) (And (Eq.{1} (TokenId.policy (RegistrationData.registry data)) (PublishedRelease.statePolicy release)) (And (Eq.{1} (RegistrationData.holdingAddress data) (checkpointAddress (Configuration.checkpointCredential c))) (And (Ne.{1} (Configuration.checkpointCredential c) (PublishedRelease.applicationCredential release)) (And (LE.le.{0} (HAdd.hAdd.{0, 0, 0} (Registry.Params.Mc rp) (Registry.Params.D rp)) (RegistrationData.deposit data)) (And (Eq.{1} (ObservedOutput.lovelace output) (HAdd.hAdd.{0, 0, 0} (HAdd.hAdd.{0, 0, 0} (RegistrationData.deposit data) (ApplicationParameters.registrationCost (Configuration.parameters c))) (ApplicationParameters.minimumTip (Configuration.parameters c)))) (And (Eq.{1} (RegistrationData.bookedAt data) (Interval.upper (Observation.interval o))) (And (Eq.{1} (RegistrationData.processDeadline data) (HAdd.hAdd.{0, 0, 0} (RegistrationData.bookedAt data) (ApplicationParameters.processTime (Configuration.parameters c)))) (And (Eq.{1} (Assets.mintQty (Observation.assets o) (registrationAsset (Interpretation.hash i) (Interpretation.code i) release data)) 1) (And (Eq.{1} (Assets.mintQty (Observation.assets o) (Env.bookingAsset env release (OutRef.index (ObservedOutput.reference output)) data)) 1) (Eq.{1} (initialStateDatum i rp cp data (RegistrationData.initialDatum data)) true))))))))))))
end CardanoKeri.Application
namespace CardanoKeri.Application
open Singular SingularApplicationHeld in
#check (@CardanoKeri.Application.booking_refuses_foreign_registry : ∀ (i : Interpretation) (env : Env) (rp : CardanoKeri.Registry.Params) (cp : CardanoKeri.Checkpoint.Params) (release : PublishedRelease) (o : Observation) {output : ObservedOutput} {data : RegistrationData} (_hd : decoded i.decode output = some (.registration data)) (_foreign : data.registry.policy ≠ release.statePolicy), bookRegistration i env rp cp release o output = false)
end CardanoKeri.Application
namespace CardanoKeri.Application
open Singular SingularApplicationHeld in
#check (@CardanoKeri.Application.booking_refuses_short_deposit : ∀ (i : Interpretation) (env : Env) (rp : CardanoKeri.Registry.Params) (cp : CardanoKeri.Checkpoint.Params) (release : PublishedRelease) (o : Observation) {output : ObservedOutput} {data : RegistrationData} (_hd : decoded i.decode output = some (.registration data)) (_short : data.deposit < rp.Mc + rp.D), bookRegistration i env rp cp release o output = false)
end CardanoKeri.Application
namespace CardanoKeri.Application
open Singular SingularApplicationHeld in
#check (@CardanoKeri.Application.booking_refuses_inexact_contents : ∀ (i : Interpretation) (env : Env) (rp : CardanoKeri.Registry.Params) (cp : CardanoKeri.Checkpoint.Params) (release : PublishedRelease) (o : Observation) {output : ObservedOutput} {data : RegistrationData} {c : Configuration} (_hd : decoded i.decode output = some (.registration data)) (_hc : configurationOf i release data.registry o = some c) (_inexact : output.lovelace ≠ requestLovelace c.parameters data), bookRegistration i env rp cp release o output = false)
end CardanoKeri.Application
namespace CardanoKeri.Application
open Singular SingularApplicationHeld in
#check (@CardanoKeri.Application.fold_refuses_inexact_holding : ∀ (i : Interpretation) (release : PublishedRelease) (o : Observation) {ref : OutRef} {index : Nat} {input holding : ObservedOutput} {data : RegistrationData} (_hh : o.outputs[index]? = some holding) (_inexact : holding.lovelace ≠ data.deposit), spendRegistration i release o (.foldRegistration ref index) input data = false)
end CardanoKeri.Application
namespace CardanoKeri.Application
open Singular SingularApplicationHeld in
#check (@CardanoKeri.Application.windows_are_upstream_phases : ∀ (data : RegistrationData) (interval : Interval) (_noRetraction : data.reclaimEnd = data.processDeadline), (foldWindow data interval = true ↔ classifyPhase data interval = .processing) ∧ (returnWindow data interval = true ↔ classifyPhase data interval = .cleanup))
end CardanoKeri.Application
namespace CardanoKeri.Application
open Singular SingularApplicationHeld in
#check (@CardanoKeri.Application.booking_no_retraction : ∀ {p : ApplicationParameters} {data : RegistrationData} {interval : Interval} (_clock : bookingClock p data interval = true) (_valid : parametersValid p = true), data.reclaimEnd = data.processDeadline)
end CardanoKeri.Application
namespace CardanoKeri.Application
open Singular SingularApplicationHeld in
#check (@CardanoKeri.Application.approval_binds : ∀ (i : Interpretation) (d₁ d₂ : Deployment) (aid₁ aid₂ : Checkpoint.AID) (a₁ a₂ : Address) (h₁ h₂ dep₁ dep₂ : Nat), FiniteEncoding (Interpretation.code i) (approvalDomain i d₁ d₂ aid₁ aid₂ a₁ a₂ h₁ h₂ dep₁ dep₂) → FiniteCollisionFree (Interpretation.hash i) (Interpretation.code i) (approvalDomain i d₁ d₂ aid₁ aid₂ a₁ a₂ h₁ h₂ dep₁ dep₂) → (∀ (x y : Checkpoint.AID), Eq.{1} (Interpretation.keyOf i x) (Interpretation.keyOf i y) → Eq.{1} x y) → Eq.{1} (approval i d₁ aid₁ a₁ h₁ dep₁) (approval i d₂ aid₂ a₂ h₂ dep₂) → And (Eq.{1} (PublishedRelease.applicationPolicy (Deployment.release d₁)) (PublishedRelease.applicationPolicy (Deployment.release d₂))) (And (Eq.{1} (PublishedRelease.statePolicy (Deployment.release d₁)) (PublishedRelease.statePolicy (Deployment.release d₂))) (And (Eq.{1} (Deployment.seed d₁) (Deployment.seed d₂)) (And (Eq.{1} aid₁ aid₂) (And (Eq.{1} a₁ a₂) (And (Eq.{1} h₁ h₂) (Eq.{1} dep₁ dep₂)))))))
end CardanoKeri.Application
namespace CardanoKeri.Application
open Singular SingularApplicationHeld in
#check (@CardanoKeri.Application.approval_ignores_network : ∀ (i : Interpretation) (c c' : ConsumerIdentity.Context), Eq.{1} (ConsumerIdentity.Context.release c) (ConsumerIdentity.Context.release c') → Eq.{1} (ConsumerIdentity.Context.seed c) (ConsumerIdentity.Context.seed c') → ∀ (aid : Checkpoint.AID) (address : Address) (datumHash deposit : Nat), Eq.{1} (approval i (Deployment.ofContext c) aid address datumHash deposit) (approval i (Deployment.ofContext c') aid address datumHash deposit))
end CardanoKeri.Application
namespace CardanoKeri.Application
open Singular SingularApplicationHeld in
#check (@CardanoKeri.Application.request_matches_economic : ∀ (p : ApplicationParameters) (data : RegistrationData) (r : Singular.RegistrationRequest) (_cost : r.registrationCost = p.registrationCost) (_tip : r.declaredTip = p.minimumTip) (_carrier : r.carrierAda = data.deposit), requestLovelace p data = Singular.registrationDeclaredLovelace r ∧ requestLovelace p data - p.minimumTip = r.registrationCost + r.carrierAda)
end CardanoKeri.Application
namespace CardanoKeri.Application
open Singular SingularApplicationHeld in
#check (@CardanoKeri.Application.carrier_floor_matches_economic : ∀ (rp : CardanoKeri.Registry.Params) (cfg : Singular.Config) (b : Singular.RegistrationBooking) (data : RegistrationData) (_carrier : b.request.carrierAda = data.deposit) (_tip : b.request.declaredTip = cfg.minimumTip), CardanoKeri.Registry.registrationShape rp cfg b ↔ rp.Mc + rp.D ≤ data.deposit)
end CardanoKeri.Application
namespace CardanoKeri.Application
open Singular SingularApplicationHeld in
#check (@CardanoKeri.Application.booking_refuses_application_holding : ∀ (i : Interpretation) (env : Env) (rp : Registry.Params) (cp : Checkpoint.Params) (release : PublishedRelease) (o : Observation) {output : ObservedOutput} {data : RegistrationData}, Eq.{1} (decoded (Interpretation.decode i) output) (some.{0} (ApplicationDatum.registration data)) → Eq.{1} (Address.paymentCredential (RegistrationData.holdingAddress data)) (PublishedRelease.applicationCredential release) → Eq.{1} (bookRegistration i env rp cp release o output) false)
end CardanoKeri.Application
namespace CardanoKeri.Application
open Singular SingularApplicationHeld in
#check (@CardanoKeri.Application.booking_refuses_other_holding : ∀ (i : Interpretation) (env : Env) (rp : Registry.Params) (cp : Checkpoint.Params) (release : PublishedRelease) (o : Observation) {output : ObservedOutput} {data : RegistrationData} {c : Configuration}, Eq.{1} (decoded (Interpretation.decode i) output) (some.{0} (ApplicationDatum.registration data)) → Eq.{1} (configurationOf i release (RegistrationData.registry data) o) (some.{0} c) → Ne.{1} (RegistrationData.holdingAddress data) (checkpointAddress (Configuration.checkpointCredential c)) → Eq.{1} (bookRegistration i env rp cp release o output) false)
end CardanoKeri.Application
namespace CardanoKeri.Application
open Singular SingularApplicationHeld in
#check (@CardanoKeri.Application.delivered_address : ∀ {i : Interpretation} {data : RegistrationData} {holding : ObservedOutput} {o : Observation}, Eq.{1} (delivered i data holding o) true → Eq.{1} (ObservedOutput.address holding) (RegistrationData.holdingAddress data))
end CardanoKeri.Application
namespace CardanoKeri.Application
open Singular SingularApplicationHeld in
#check (@CardanoKeri.Application.fold_delivers_to_checkpoint_validator : ∀ (i : Interpretation) (env : Env) (rp : Registry.Params) (cp : Checkpoint.Params) (release : PublishedRelease) {booking o : Observation} {request input : ObservedOutput} {data : RegistrationData}, Eq.{1} (bookRegistration i env rp cp release booking request) true → Eq.{1} (decoded (Interpretation.decode i) request) (some.{0} (ApplicationDatum.registration data)) → Eq.{1} (accepted i env rp cp release o) true → ∀ {ref : OutRef} {index : Nat}, Membership.mem.{0, 0} (Observation.actions o) (Action.foldRegistration ref index) → Eq.{1} (namedInput o ref) (some.{0} input) → Eq.{1} (decoded (Interpretation.decode i) input) (some.{0} (ApplicationDatum.registration data)) → Exists.{1} fun c => Exists.{1} fun holding => And (Eq.{1} (configurationOf i release (RegistrationData.registry data) booking) (some.{0} c)) (And (Eq.{1} (getElem?.{0, 0, 0} (Observation.outputs o) index) (some.{0} holding)) (And (Eq.{1} (delivered i data holding o) true) (And (Eq.{1} (ObservedOutput.credential holding) (Configuration.checkpointCredential c)) (And (Eq.{1} (ObservedOutput.address holding) (RegistrationData.holdingAddress data)) (Ne.{1} (ObservedOutput.credential holding) (PublishedRelease.applicationCredential release)))))))
end CardanoKeri.Application
namespace CardanoKeri.Application
open Singular SingularApplicationHeld in
#check (@CardanoKeri.Application.no_application_input_is_a_checkpoint : ∀ (i : Interpretation) (env : Env) (rp : CardanoKeri.Registry.Params) (cp : CardanoKeri.Checkpoint.Params) (release : PublishedRelease) (o : Observation) (_ok : accepted i env rp cp release o = true) {input : ObservedOutput} {raw : Nat} (_mem : input ∈ o.inputs) (_atApplication : input.credential = release.applicationCredential) (_held : input.datum = .application raw) (_notRequest : ∀ data, i.decode raw ≠ some (.registration data)), False)
end CardanoKeri.Application
namespace CardanoKeri.Application
open Singular SingularApplicationHeld in
#check (@CardanoKeri.Application.delivered_is_genuine : ∀ (i : Interpretation) (env : Env) (rp : CardanoKeri.Registry.Params) (cp : CardanoKeri.Checkpoint.Params) (release : PublishedRelease) {booking fold : Observation} {request holding : ObservedOutput} {data : RegistrationData} {c : Configuration} (_booked : bookRegistration i env rp cp release booking request = true) (_hb : decoded i.decode request = some (.registration data)) (_hc : configurationOf i release data.registry booking = some c) (_hdel : delivered i data holding fold = true), genuine i release c data holding)
end CardanoKeri.Application
namespace CardanoKeri.Application
open Singular SingularApplicationHeld in
#check (@CardanoKeri.Application.before_deadline_delivers_genuine : ∀ (i : Interpretation) (env : Env) (rp : CardanoKeri.Registry.Params) (cp : CardanoKeri.Checkpoint.Params) (release : PublishedRelease) {booking o : Observation} {request input : ObservedOutput} {data : RegistrationData} (_booked : bookRegistration i env rp cp release booking request = true) (_hb : decoded i.decode request = some (.registration data)) (_ok : accepted i env rp cp release o = true) (_mem : input ∈ o.inputs) (_atApplication : input.credential = release.applicationCredential) (_hd : decoded i.decode input = some (.registration data)) (_early : o.interval.lower < data.processDeadline), ∃ c index holding, configurationOf i release data.registry booking = some c ∧ Action.foldRegistration input.reference index ∈ o.actions ∧ o.outputs[index]? = some holding ∧ genuine i release c data holding)
end CardanoKeri.Application
namespace CardanoKeri.Application
open Singular SingularApplicationHeld in
#check (@CardanoKeri.Application.genuine_holds_committed_datum : ∀ {i : Interpretation} {release : PublishedRelease} {c : Configuration} {data : RegistrationData} {holding : ObservedOutput} (_g : genuine i release c data holding) {d : CheckpointDatum.Data} (_committed : data.initialDatum = CheckpointDatum.raw d), holding.datum = .application (CheckpointDatum.raw d))
end CardanoKeri.Application
namespace CardanoKeri.Application
open Singular SingularApplicationHeld in
#check (@CardanoKeri.Application.genuine_checkpoint_consumable_iff : ∀ {i : Interpretation} {release : PublishedRelease} {c : Configuration} {data : RegistrationData} {holding : ObservedOutput} (_g : genuine i release c data holding) (cc : CardanoKeri.ConsumerIdentity.Context) (e : CardanoKeri.ConsumerIdentity.Environment) (p : CardanoKeri.Checkpoint.Params) (now : CardanoKeri.Checkpoint.Slot) (_context : CardanoKeri.ConsumerIdentity.authenticatedContext cc e) (_credential : c.checkpointCredential = cc.checkpointCredential) (_active : activeAsset i.hash i.code data.registry data.key = activeAsset CheckpointDatum.interpretation.hash CheckpointDatum.interpretation.code data.registry data.key) (_registry : data.registry = CardanoKeri.ConsumerIdentity.registryAsset CheckpointDatum.interpretation cc) (_key : data.key = CheckpointDatum.interpretation.keyOf cc.aid) {s : CardanoKeri.Checkpoint.State} {k : CheckpointDatum.KeyMaterial} {d : CheckpointDatum.Data} (_written : CheckpointDatum.datum cc.aid k s = some d) (_bytewise : k.Bytewise) (_committed : data.initialDatum = CheckpointDatum.raw d), CardanoKeri.ConsumerIdentity.consumableHolding CheckpointDatum.interpretation cc e p now holding ↔ CardanoKeri.Checkpoint.consumableState p now s)
end CardanoKeri.Application
namespace CardanoKeri.Application
open Singular SingularApplicationHeld in
#check (@CardanoKeri.Application.initialState_is_registration : ∀ (rp : CardanoKeri.Registry.Params) (cp : CardanoKeri.Checkpoint.Params) (cenv : CardanoKeri.Checkpoint.Env) (refund : CardanoKeri.Checkpoint.Addr) (data : RegistrationData) (s : CardanoKeri.Checkpoint.State), initialState rp cp refund data = some s ↔ ∃ pool f, initialPool rp cp data = some pool ∧ CardanoKeri.Checkpoint.Step cp cenv (.register refund pool) data.bookedAt .keyUnknown f s)
end CardanoKeri.Application
namespace CardanoKeri.Application
open Singular SingularApplicationHeld in
#check (@CardanoKeri.Application.initialState_facts : ∀ {rp : CardanoKeri.Registry.Params} {cp : CardanoKeri.Checkpoint.Params} {refund : CardanoKeri.Checkpoint.Addr} {data : RegistrationData} {s : CardanoKeri.Checkpoint.State} (_h : initialState rp cp refund data = some s), s.datumFacts = .checkpointLive ⟨0, 0, false, false, data.bookedAt, refund, 0, false⟩ ∧ rp.Mc + cp.D + cp.B + cp.P ≤ data.deposit ∧ s.heldValue cp rp = data.deposit)
end CardanoKeri.Application
namespace CardanoKeri.Application
open Singular SingularApplicationHeld in
#check (@CardanoKeri.Application.delivered_initial_state : ∀ {i : Interpretation} {env : Env} {rp : CardanoKeri.Registry.Params} {cp : CardanoKeri.Checkpoint.Params} (cenv : CardanoKeri.Checkpoint.Env) {release : PublishedRelease} {booking fold : Observation} {request holding : ObservedOutput} {data : RegistrationData} (_booked : bookRegistration i env rp cp release booking request = true) (_hb : decoded i.decode request = some (.registration data)) (_h : delivered i data holding fold = true), ∃ d refund pool f s, holding.datum = .application data.initialDatum ∧ i.decodeCheckpoint data.initialDatum = some d ∧ i.keyOf d.aid = data.key ∧ i.refundTo data.refundAddress = some refund ∧ CardanoKeri.Checkpoint.Step cp cenv (.register refund pool) data.bookedAt .keyUnknown f s ∧ d.state = s.datumFacts ∧ holding.lovelace = s.heldValue cp rp ∧ d.state = .checkpointLive ⟨0, 0, false, false, data.bookedAt, refund, 0, false⟩ ∧ pool = data.deposit - (rp.Mc + cp.D + cp.B) ∧ cp.P ≤ pool)
end CardanoKeri.Application
namespace CardanoKeri.Application
open Singular SingularApplicationHeld in
#check (@CardanoKeri.Application.fold_delivers_initial_state : ∀ (i : Interpretation) (env : Env) (rp : CardanoKeri.Registry.Params) (cp : CardanoKeri.Checkpoint.Params) (cenv : CardanoKeri.Checkpoint.Env) (release : PublishedRelease) {booking o : Observation} {request input : ObservedOutput} {data : RegistrationData} (_booked : bookRegistration i env rp cp release booking request = true) (_hb : decoded i.decode request = some (.registration data)) (_ok : accepted i env rp cp release o = true) {ref : OutRef} {index : Nat} (_folded : Action.foldRegistration ref index ∈ o.actions) (_named : namedInput o ref = some input) (_hd : decoded i.decode input = some (.registration data)), ∃ holding d refund pool f s, o.outputs[index]? = some holding ∧ holding.datum = .application data.initialDatum ∧ i.decodeCheckpoint data.initialDatum = some d ∧ i.keyOf d.aid = data.key ∧ i.refundTo data.refundAddress = some refund ∧ CardanoKeri.Checkpoint.Step cp cenv (.register refund pool) data.bookedAt .keyUnknown f s ∧ d.state = s.datumFacts ∧ holding.lovelace = s.heldValue cp rp ∧ d.state = .checkpointLive ⟨0, 0, false, false, data.bookedAt, refund, 0, false⟩ ∧ pool = data.deposit - (rp.Mc + cp.D + cp.B) ∧ cp.P ≤ pool)
end CardanoKeri.Application
namespace CardanoKeri.Application
open Singular SingularApplicationHeld in
#check (@CardanoKeri.Application.booking_refuses_other_state : ∀ (i : Interpretation) (env : Env) (rp : CardanoKeri.Registry.Params) (cp : CardanoKeri.Checkpoint.Params) (release : PublishedRelease) (o : Observation) {output : ObservedOutput} {data : RegistrationData} {d : CardanoKeri.ConsumerIdentity.DecodedDatum} {refund : CardanoKeri.Checkpoint.Addr} (_hd : decoded i.decode output = some (.registration data)) (_hdec : i.decodeCheckpoint data.initialDatum = some d) (_hr : i.refundTo data.refundAddress = some refund) (_other : d.state ≠ .checkpointLive ⟨0, 0, false, false, data.bookedAt, refund, 0, false⟩), bookRegistration i env rp cp release o output = false)
end CardanoKeri.Application
namespace CardanoKeri.Application
open Singular SingularApplicationHeld in
#check (@CardanoKeri.Application.booking_refuses_other_aid : ∀ (i : Interpretation) (env : Env) (rp : CardanoKeri.Registry.Params) (cp : CardanoKeri.Checkpoint.Params) (release : PublishedRelease) (o : Observation) {output : ObservedOutput} {data : RegistrationData} {d : CardanoKeri.ConsumerIdentity.DecodedDatum} (_hd : decoded i.decode output = some (.registration data)) (_hdec : i.decodeCheckpoint data.initialDatum = some d) (_other : i.keyOf d.aid ≠ data.key), bookRegistration i env rp cp release o output = false)
end CardanoKeri.Application
namespace CardanoKeri.Application
open Singular SingularApplicationHeld in
#check (@CardanoKeri.Application.booking_refuses_pool_below_premium : ∀ (i : Interpretation) (env : Env) (rp : CardanoKeri.Registry.Params) (cp : CardanoKeri.Checkpoint.Params) (release : PublishedRelease) (o : Observation) {output : ObservedOutput} {data : RegistrationData} (_hd : decoded i.decode output = some (.registration data)) (_short : data.deposit < rp.Mc + cp.D + cp.B + cp.P), bookRegistration i env rp cp release o output = false)
end CardanoKeri.Application
namespace CardanoKeri.Application
open Singular SingularApplicationHeld in
#check (@CardanoKeri.Application.booking_refuses_unrecorded_refund : ∀ (i : Interpretation) (env : Env) (rp : CardanoKeri.Registry.Params) (cp : CardanoKeri.Checkpoint.Params) (release : PublishedRelease) (o : Observation) {output : ObservedOutput} {data : RegistrationData} (_hd : decoded i.decode output = some (.registration data)) (_unrecorded : i.refundTo data.refundAddress = none), bookRegistration i env rp cp release o output = false)
end CardanoKeri.Application
namespace CardanoKeri.Application
open Singular SingularApplicationHeld in
#check (@CardanoKeri.Application.accepted_mint_is_justified : ∀ (i : Interpretation) (env : Env) (rp : CardanoKeri.Registry.Params) (cp : CardanoKeri.Checkpoint.Params) (release : PublishedRelease) (o : Observation) (_ok : accepted i env rp cp release o = true) {asset : TokenId} (_policy : asset.policy = release.applicationPolicy), SingularApplicationHeld.Assets.mintQty o.assets asset = justifiedQty i release o asset)
end CardanoKeri.Application
namespace CardanoKeri.Application
open Singular SingularApplicationHeld in
#check (@CardanoKeri.Application.accepted_books_once : ∀ (i : Interpretation) (env : Env) (rp : CardanoKeri.Registry.Params) (cp : CardanoKeri.Checkpoint.Params) (release : PublishedRelease) (o : Observation) (_ok : accepted i env rp cp release o = true), (bookedOutputs o).Nodup)
end CardanoKeri.Application
namespace CardanoKeri.Application
open Singular SingularApplicationHeld in
#check (@CardanoKeri.Application.mint_without_booking_refused : ∀ (i : Interpretation) (env : Env) (rp : Registry.Params) (cp : Checkpoint.Params) (release : PublishedRelease) (o : Observation), (∀ (a : Action), Membership.mem.{0, 0} (Observation.actions o) a → Eq.{1} (Action.booking? a) none.{0}) → (∀ (seed : OutRef) (index : Nat), Not (Membership.mem.{0, 0} (Observation.actions o) (Action.createConfiguration seed index))) → ∀ {asset : TokenId}, Eq.{1} (TokenId.policy asset) (PublishedRelease.applicationPolicy release) → LT.lt.{0} 0 (Assets.mintQty (Observation.assets o) asset) → Eq.{1} (accepted i env rp cp release o) false)
end CardanoKeri.Application
namespace CardanoKeri.Application
open Singular SingularApplicationHeld in
#check (@CardanoKeri.Application.duplicate_booking_refused : ∀ (i : Interpretation) (env : Env) (rp : CardanoKeri.Registry.Params) (cp : CardanoKeri.Checkpoint.Params) (release : PublishedRelease) (o : Observation) {index : Nat} (_twice : 2 ≤ (bookedOutputs o).count index), accepted i env rp cp release o = false)
end CardanoKeri.Application
