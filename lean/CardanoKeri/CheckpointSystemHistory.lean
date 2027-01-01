import CardanoKeri.CheckpointSystemEvidence
import CardanoKeri.RegistryAuthorization
import CardanoKeri.ConcreteConvictionGoals

namespace CardanoKeri.Checkpoint

/-- The successive states of an actual system execution, newest transition
first. The initial state fixes the deployment and every edge is a SysStep. -/
inductive SystemHistory (p : Params) (env : SystemEnv) (deployment : Deployment) :
    List (Sys × Sys) → Sys → Prop where
  | init (profile : WitnessProfile := .abandoned) : SystemHistory p env deployment [] (Sys.init deployment profile)
  | step {edges before after} : SystemHistory p env deployment edges before →
      SysStep p env before after → SystemHistory p env deployment ((before, after) :: edges) after

/-- Given a reachable system, when its past is retained, then it has a
history from initialization containing precisely accepted system steps. -/
theorem reachable_has_system_history {p : Params} {env : SystemEnv} {s : Sys}
    (reachable : SysReach p env s) : ∃ deployment edges, SystemHistory p env deployment edges s := by
  induction reachable with
  | init d profile => exact ⟨d, [], .init profile⟩
  | step _ next ih =>
    obtain ⟨d, edges, previous⟩ := ih
    exact ⟨d, _, .step previous next⟩

/-- A conviction of this identifier and key state inside one system edge.
The conviction transaction consumes the live input of this identifier, the local step enters
the convicted state at its key state, and the system consumes its open commitment. -/
def ConvictionEdge (p : Params) (env : SystemEnv) (aid : AID) (key : KeyState)
    (before after : Sys) : Prop :=
  ∃ live now payee commitment flow,
    before.states aid = .checkpointLive live ∧ live.hash = key ∧
    Step p (env aid) (.convict payee commitment) now (.checkpointLive live) flow (.checkpointConvicted key) ∧
    (before.revealOpen aid (.convict payee commitment) ∧ before.comparisonMatchesWriter (env aid) aid = true) ∧
    after = (before.set aid (.checkpointConvicted key) none ((env aid).convictionSpend key.epoch key.sn)).retireRevealed (.convict payee commitment)

private theorem checkpoint_convicted_step_origin {p : Params} {env : SystemEnv} {before after : Sys}
    {aid : AID} {key : KeyState} (step : SysStep p env before after)
    (pending : after.states aid = .checkpointConvicted key) :
    (before.states aid = .checkpointConvicted key ∧ after.convictions aid = before.convictions aid) ∨ ConvictionEdge p env aid key before after := by
  cases step with
  | register event =>
    obtain ⟨subject, now, refund, pool, flow, st, rp, re, cfg, receipt, booking, origin,
      _, _, registered, _, _, rfl⟩ := event
    by_cases same : aid = subject
    · subst subject
      have target : st = .checkpointConvicted key := by simpa [Sys.installOrigin, Sys.set] using pending
      subst st
      obtain ⟨_, _, _, _, impossible, _⟩ := checkpoint_convicted_only_by_conviction _ _ registered
      contradiction
    · exact Or.inl ⟨by simpa [Sys.installOrigin, Sys.set, same] using pending, by simp [Sys.installOrigin, Sys.set, same]⟩
  | «local» event =>
    obtain ⟨subject, action, now, flow, st, _, executed, opened, rfl⟩ := event
    by_cases same : aid = subject
    · subst subject
      have target : st = .checkpointConvicted key := by simpa [Sys.set] using pending
      subst st
      obtain ⟨l, payee, c, wasLive, rfl, _, _, atKey⟩ := checkpoint_convicted_only_by_conviction _ _ executed
      rw [wasLive] at executed
      exact Or.inr ⟨l, now, payee, c, flow, wasLive, atKey, executed, ⟨opened.1, by
        simpa [Sys.localWriter] using opened.2⟩, by simp [State.producingSpend]⟩
    · exact Or.inl ⟨by simpa [Sys.set, same] using pending, by simp [Sys.set, same]⟩
  | book event =>
    obtain ⟨_, _, _, _, _, _, _, _, _, _, _, _, _, _, _, _, _, _, _, rfl⟩ := event
    exact Or.inl ⟨pending, rfl⟩
  | complete event =>
    obtain ⟨subject, association, receipt, matching, rfl⟩ := event
    by_cases same : aid = subject
    · subst subject
      simp [Sys.finish, Sys.set] at pending
    · exact Or.inl ⟨by simpa [Sys.finish, Sys.set, same] using pending, by simp [Sys.finish, Sys.set, same]⟩
  | openCommitment event =>
    obtain ⟨c, _, _, rfl⟩ := event
    exact Or.inl ⟨pending, rfl⟩
  | reveal event =>
    obtain ⟨c, now, _, _, _, rfl⟩ := event
    exact Or.inl ⟨pending, rfl⟩
  | sweep event =>
    obtain ⟨c, now, _, _, rfl⟩ := event
    exact Or.inl ⟨pending, rfl⟩

/-- Given an execution from system initialization, when an identifier is
convicted at a particular key state, then an edge of that very execution
convicted the same identifier's live checkpoint at that exact key state. -/
theorem checkpoint_convicted_has_spend_in_system_history {p : Params} {env : SystemEnv}
    {d : Deployment} {edges : List (Sys × Sys)} {s : Sys} {aid : AID} {key : KeyState}
    (history : SystemHistory p env d edges s) (pending : s.states aid = .checkpointConvicted key) :
    ∃ before after, (before, after) ∈ edges ∧ ConvictionEdge p env aid key before after ∧
      s.convictions aid = (env aid).convictionSpend key.epoch key.sn := by
  induction history with
  | init => cases pending
  | step previous step ih =>
    rcases checkpoint_convicted_step_origin step pending with inherited | produced
    · obtain ⟨before, after, mem, edge, same⟩ := ih inherited.1
      exact ⟨before, after, List.mem_cons_of_mem _ mem, edge, inherited.2.trans same⟩
    · refine ⟨_, _, List.mem_cons_self, produced, ?_⟩
      obtain ⟨_, _, _, _, _, _, _, _, _, rfl⟩ := produced
      simp [Sys.set]


/-- Given a convicted state on a system path, a conviction in that path produced it. -/
theorem checkpoint_convicted_has_conviction_in_system_history {p env d edges s aid key}
    (history : SystemHistory p env d edges s) (pending : s.states aid = .checkpointConvicted key) :
    ∃ before after, (before, after) ∈ edges ∧ ConvictionEdge p env aid key before after := by
  obtain ⟨before, after, member, edge, _⟩ := checkpoint_convicted_has_spend_in_system_history history pending
  exact ⟨before, after, member, edge⟩

private theorem history_snapshots {p env d edges s} (history : SystemHistory p env d edges s) :
    OriginsReachable s ∧ PendingReachable s := by
  induction history with
  | init => exact ⟨(CertifiedSys.init _ _).origins, (CertifiedSys.init _ _).pending⟩
  | step _ step ih => exact sysstep_snapshot_reachability p env ih.1 ih.2 step

/-- Given the actual system path to a booking, when the economic entry is
associated, its origin and the producing checkpoint edge read the same
indexed output and the same full comparison, including the rival evidence. -/
theorem booking_uses_producing_spend {p env d edges s next aid association}
    (history : SystemHistory p env d edges s) (book : BookingEvent s next)
    (empty : s.pending aid = none) (installed : next.pending aid = some association) :
    s.states aid = .checkpointConvicted association.keyState ∧
    ∃ observed before after,
      (before, after) ∈ edges ∧ ConvictionEdge p env aid association.keyState before after ∧
      (env aid).convictionSpend association.keyState.epoch association.keyState.sn = some observed ∧
      association.origin.environment.conviction aid = some observed ∧
      association.entry.payload.spend = ⟨observed.output, aid, association.keyState⟩ ∧
      Registry.ConvictionOrigin association.origin.parameters association.origin.environment
        association.origin.configuration aid association.entry.payload.token
        (some association.entry.payload.spend) association.entry.payload.original := by
  obtain ⟨subject, key, origin, prior, booked, booker, fee, b, flow, entry,
    pending, stored, _, extension, placement, lookup, _, identifier, ⟨_, receipt, shared⟩, rfl⟩ := book
  have same : aid = subject := by
    by_cases h : aid = subject
    · exact h
    · simp [Sys.associate, h, empty] at installed
  cases same
  simp [Sys.associate] at installed
  subst association
  obtain ⟨before, after, member, edge, read⟩ := checkpoint_convicted_has_spend_in_system_history history pending
  refine ⟨pending, ?_⟩
  unfold bookingSharesConviction at shared
  cases found : s.convictions aid with
  | none => simp [found] at shared
  | some observed =>
    simp only [found, decide_eq_true_eq] at shared
    refine ⟨observed, before, after, member, edge,
      read.symm.trans found, shared.2, ?_, ?_⟩
    · simpa [shared.1] using receipt
    · have priorReach := extension.reachable ((history_snapshots history).1 aid origin stored)
      have bookedReach := Registry.Reach.next priorReach (action := .bookTermination aid booker fee b) placement
      have authorized := (Registry.reachable_authorization _ _ _ bookedReach).2 entry (List.mem_of_find?_eq_some lookup)
      simpa [identifier] using authorized

private theorem pending_association_source {p env s next aid association}
    (step : SysStep p env s next) (found : next.pending aid = some association) :
    s.pending aid = some association ∨ (BookingEvent s next ∧ s.pending aid = none) := by
  cases step with
  | register event =>
    obtain ⟨subject, _, _, _, _, _, _, _, _, _, _, _, _, _, _, _, _, rfl⟩ := event
    by_cases same : aid = subject
    · simp [Sys.installOrigin, same] at found
    · exact .inl (by simpa [Sys.installOrigin, same] using found)
  | «local» event => exact .inl (by rwa [(local_event_preserves_associations _ _ event).2] at found)
  | book event =>
    have h := event
    obtain ⟨subject, _, _, _, _, _, _, _, _, _, _, _, empty, _, _, _, _, _, _, rfl⟩ := h
    by_cases same : aid = subject
    · exact .inr ⟨event, same ▸ empty⟩
    · exact .inl (by simpa [Sys.associate, same] using found)
  | complete event =>
    obtain ⟨subject, _, _, _, rfl⟩ := event
    by_cases same : aid = subject
    · simp [Sys.finish, same] at found
    · exact .inl (by simpa [Sys.finish, same] using found)
  | openCommitment e => obtain ⟨_, _, _, rfl⟩ := e; exact .inl found
  | reveal e => obtain ⟨_, _, _, _, _, rfl⟩ := e; exact .inl found
  | sweep e => obtain ⟨_, _, _, _, rfl⟩ := e; exact .inl found

private theorem associated_spend_in_history {p env d edges s aid association}
    (history : SystemHistory p env d edges s) (stored : s.pending aid = some association) :
    ∃ observed before after, (before, after) ∈ edges ∧
      ConvictionEdge p env aid association.keyState before after ∧
      (env aid).convictionSpend association.keyState.epoch association.keyState.sn = some observed ∧
      association.origin.environment.conviction aid = some observed ∧
      association.entry.payload.spend = ⟨observed.output, aid, association.keyState⟩ := by
  induction history with
  | init => cases stored
  | step past step ih =>
    rcases pending_association_source step stored with prior | ⟨book, empty⟩
    · obtain ⟨observed, before, after, member, rest⟩ := ih prior
      exact ⟨observed, before, after, List.mem_cons_of_mem _ member, rest⟩
    · obtain ⟨_, observed, before, after, member, edge, localRead, economic, payload, _⟩ :=
        booking_uses_producing_spend past book empty stored
      exact ⟨observed, before, after, List.mem_cons_of_mem _ member, edge, localRead, economic, payload⟩

/-- The executed fold consumed the stored request and recorded the terminal
leaf. Its pending receipt identifies the full observation at a checkpoint
conviction in this system prefix. -/
def RecordedConviction (p : Params) (env : SystemEnv) (edges : List (Sys × Sys))
    (aid : AID) (association : PendingAssociation)
    (receipt : Registry.FoldReceipt association.origin.parameters association.origin.environment
      association.origin.configuration) : Prop :=
    Registry.pendingAt receipt.before association.reference = some association.entry ∧
    Singular.inputsContainReference receipt.transaction.transaction.inputs association.reference = true ∧
    Registry.pendingAt receipt.after association.reference = none ∧
    Singular.trieGet receipt.after.trie aid = .known .terminal ∧
    ∃ observed source target, (source, target) ∈ edges ∧
      ConvictionEdge p env aid association.keyState source target ∧
      (env aid).convictionSpend association.keyState.epoch association.keyState.sn = some observed ∧
      association.origin.environment.conviction aid = some observed ∧
      association.entry.payload.spend = ⟨observed.output, aid, association.keyState⟩ ∧
      CheckpointConviction.accepts observed.comparison.tip observed.comparison.rival = true

/-- Given a system history and its matching executed terminating fold, when the
registry consumes this identifier's request, the exact entry at the spent
reference names the output, position and rival of a conviction in the same
history. The fold removes the request and records the terminal leaf. -/
theorem terminal_fold_traces_to_conviction {p env d edges s aid} {association : PendingAssociation}
    (history : SystemHistory p env d edges s)
    (receipt : Registry.FoldReceipt association.origin.parameters association.origin.environment
      association.origin.configuration) (matching : ReceiptMatches s aid association receipt) :
    RecordedConviction p env edges aid association receipt := by
  obtain ⟨stored, _, _, _, _, exactEntry, completes⟩ := matching
  obtain ⟨_, removed, _, retired, _, _⟩ := Registry.completion_receipt_effects _ _ _ _ _ _ _ completes
  obtain ⟨_, _, _, _, consumed⟩ := completes
  obtain ⟨observed, source, target, member, edge, read, economic, payload⟩ :=
    associated_spend_in_history history stored
  refine ⟨exactEntry, consumed, removed, retired, observed, source, target, member, edge, read, economic, payload, ?_⟩
  obtain ⟨live, _, _, _, _, _, position, executed, _⟩ := edge
  obtain ⟨comparison, selected, _, _, accepted⟩ := conviction_has_spent_tip_comparison _ _ executed
  have raw : (env aid).comparison live.epoch live.sn = some observed.comparison := by
    change ((env aid).convictionSpend live.hash.epoch live.hash.sn).map _ = _
    rw [position, read]
    rfl
  rw [raw] at selected
  cases selected
  exact accepted

/-- Given a system path and any next step on which an identifier's key newly
becomes terminal, that very step completed an executed fold for the identifier; the
conviction it completes was recorded earlier. The consumed registry entry identifies
its earlier accepted checkpoint spend. -/
theorem newly_terminal_key_has_recorded_fold {p env d edges s next aid}
    (history : SystemHistory p env d edges s) (step : SysStep p env s next)
    (wasLive : s.leaves aid ≠ .keyTerminal) (retired : next.leaves aid = .keyTerminal) :
    ∃ (association : PendingAssociation)
      (receipt : Registry.FoldReceipt association.origin.parameters association.origin.environment
        association.origin.configuration),
      ReceiptMatches s aid association receipt ∧ next = s.finish aid ∧
      RecordedConviction p env edges aid association receipt := by
  have reach : SysReach p env s := by
    clear step wasLive retired
    induction history with
    | init profile => exact .init _ profile
    | step _ event ih => exact .step ih event
  have prior : s.states aid ≠ .keyTerminal := by
    intro convicted
    exact wasLive ((T8_leaf_agrees_with_state p env reach aid).trans (by rw [convicted]; rfl))
  have terminal := (T8_leaf_states p env (.step reach step) aid).2 retired
  have localTarget {action time start flow state subject}
      (executed : Step p (env subject) action time start flow state) : state ≠ .keyTerminal := by
    cases executed <;> simp
  have outside {subject st} :
      (if aid = subject then st else s.states aid) = .keyTerminal → st ≠ .keyTerminal → False := by
    by_cases same : aid = subject <;> simp [same, prior]
  cases step with
  | register event =>
    obtain ⟨subject, _, _, _, _, st, _, _, _, _, _, _, _, _, executed, _, _, rfl⟩ := event
    exact False.elim (outside (subject := subject) (st := st) terminal (localTarget executed))
  | «local» event =>
    obtain ⟨subject, _, _, _, st, _, executed, _, rfl⟩ := event
    rw [Sys.retireRevealed_states] at terminal
    exact False.elim (outside (subject := subject) (st := st) terminal (localTarget executed))
  | book event =>
    rw [(booking_event_preserves_checkpoint _ _ event).1] at terminal
    exact False.elim (prior terminal)
  | complete event =>
    obtain ⟨subject, association, receipt, matching, rfl⟩ := event
    by_cases same : aid = subject
    · cases same
      exact ⟨association, receipt, matching, rfl, terminal_fold_traces_to_conviction history receipt matching⟩
    · exact False.elim (prior (by simpa [Sys.finish, Sys.set, same] using terminal))
  | openCommitment e => obtain ⟨_, _, _, rfl⟩ := e; exact False.elim (prior terminal)
  | reveal e => obtain ⟨_, _, _, _, _, rfl⟩ := e; exact False.elim (prior terminal)
  | sweep e => obtain ⟨_, _, _, _, rfl⟩ := e; exact False.elim (prior terminal)

private def WritersQualified (s : Sys) : Prop :=
  ∀ aid history, s.writers aid = some history → s.witnessProfile.qualified aid history = true

private theorem initial_writer_qualified {s : Sys} {env : Env} {aid datum history}
    (installed : s.initialHistory env aid datum = some history) :
    s.witnessProfile.qualified aid history = true := by
  have guard := (Option.filter_eq_some_iff.mp installed).2
  cases history with
  | inception => exact guard
  | rotation => cases guard

private theorem rotation_writer_qualified {s : Sys} {env : Env} {aid sn history}
    (prior : WritersQualified s) (accepted : s.rotationHistory env aid sn = some history) :
    s.witnessProfile.qualified aid history = true := by
  unfold Sys.rotationHistory at accepted
  split at accepted <;> try contradiction
  split at accepted <;> try contradiction
  split at accepted <;> simp_all
  subst history
  simp_all [WitnessProfile.qualified, EventHistory.datum_commitments, WritersQualified]

private theorem local_writer_qualified {s : Sys} {env : Env} {aid action history}
    (prior : WritersQualified s) (stored : (s.localWriter env aid action).join = some history) :
    s.witnessProfile.qualified aid history = true := by
  cases action <;> simp [Sys.localWriter] at stored
  case convict => split at stored <;> contradiction
  case rotate sn op payee =>
    cases found : s.rotationHistory env aid sn <;> simp [found] at stored
    subst history
    exact rotation_writer_qualified prior found
  case freeze sn payee =>
    cases found : s.rotationHistory env aid sn <;> simp [found] at stored

private theorem set_writers_qualified {s : Sys} {aid st writer}
    (prior : WritersQualified s)
    (valid : ∀ h : EventHistory, writer = some h → s.witnessProfile.qualified aid h = true) :
    WritersQualified (s.set aid st writer) := by
  intro a h stored
  by_cases same : a = aid
  · subst a
    cases writer <;> simp_all [Sys.set, WritersQualified]
  · exact prior a h (by simpa [Sys.set, same] using stored)

/-- Given a system reachable from its deployment, when the stored writer of
an identifier is read, then every event back to its registration authenticates
under that identifier and the predecessor installed by the preceding event. -/
theorem reachable_writer_qualified {p : Params} {env : SystemEnv} {s : Sys}
    (reachable : SysReach p env s) {aid history} (stored : s.writers aid = some history) :
    s.witnessProfile.qualified aid history = true := by
  suffices all : WritersQualified s from all aid history stored
  clear stored history aid
  induction reachable with
  | init => intro a h absent; cases absent
  | step _ step prior =>
    cases step with
    | register registration =>
      obtain ⟨a, now, refund, pool, flow, st, rp, re, cfg, receipt, b, origin,
        _, _, _, _, facts, rfl⟩ := registration
      apply set_writers_qualified (st := st) prior
      intro h installed
      cases installed
      exact initial_writer_qualified facts.2
    | «local» transition =>
      obtain ⟨a, action, now, flow, st, _, _, _, rfl⟩ := transition
      have valid := set_writers_qualified (aid := a) (st := st) prior
        (fun _ stored => local_writer_qualified (action := action) (env := env a) prior stored)
      unfold Sys.retireRevealed
      cases action.revealed <;> exact valid
    | book booking =>
      obtain ⟨_, _, _, _, _, _, _, _, _, _, _, _, _, _, _, _, _, _, _, rfl⟩ := booking
      exact prior
    | complete completion =>
      obtain ⟨_, _, _, _, rfl⟩ := completion
      exact set_writers_qualified (st := .keyTerminal) prior (by simp)
    | openCommitment event => obtain ⟨_, _, _, rfl⟩ := event; exact prior
    | reveal event => obtain ⟨_, _, _, _, _, rfl⟩ := event; exact prior
    | sweep event => obtain ⟨_, _, _, _, rfl⟩ := event; exact prior

/-- Given an installed writer, the profile-specific history check implies ordinary authentication. -/
theorem reachable_writer_authenticated {p : Params} {env : SystemEnv} {s : Sys}
    (reachable : SysReach p env s) {aid history} (stored : s.writers aid = some history) :
    history.authenticated aid = true :=
  WitnessProfile.authenticated (reachable_writer_qualified reachable stored)

/-- Given a reachable rotated writer, the datum bound to it and a tip carrying
this registry's rule, when one rival is presented, then the conviction
comparison accepts exactly a KERI duplicity at the spent position that this
registry would have admitted as the advance. -/
theorem rotated_tip_accepts_iff_duplicity_and_admissible {p env s aid previous writer}
    (reachable : SysReach p env s) (stored : s.writers aid = some (.rotation previous writer))
    {reads : KeyReads} {tip : CheckpointConviction.Tip}
    (bound : reads.matches aid (.rotation previous writer) tip = true)
    (ofRegistry : tip.profile = s.witnessProfile) (rival : Duplicity.SignedEvent) :
    CheckpointConviction.accepts tip rival = true ↔
      Duplicity.duplicityAt tip.epoch tip.sn ⟨previous.epoch + 1, previous.predecessor, writer⟩ rival = true ∧
      s.witnessProfile.rotation previous.predecessor rival = true := by
  obtain ⟨prior, content, _, named, epoch, sn⟩ := reads.matches_history bound
  have valid := (stored_rotation_valid (reachable_writer_authenticated reachable stored)).2
  rw [rotation_replaces_previous] at prior
  change tip.writer = writer.event at content
  change tip.epoch = previous.epoch + 1 at epoch
  change tip.sn = writer.event.sn at sn
  change tip.aid = writer.event.aid at named
  rw [CheckpointConviction.accepts_iff, Duplicity.duplicityAt_iff, ofRegistry]
  simp only [prior, Option.some.injEq, exists_eq_left', content, epoch, sn, named, valid,
    true_and]
  have sameAid (x : Duplicity.SignedEvent) (h : Duplicity.rotationValid previous.predecessor x = true) :
      x.event.aid = previous.predecessor.aid := by
    simp only [Duplicity.rotationValid, Bool.and_eq_true, beq_iff_eq] at h
    exact h.1.1.1.2
  constructor
  · rintro ⟨_, _, same, admitted, conflict⟩
    exact ⟨⟨WitnessProfile.rotation_valid admitted, same, conflict⟩, admitted⟩
  · rintro ⟨⟨_, same, conflict⟩, admitted⟩
    exact ⟨Nat.succ_ne_zero _,
      (sameAid writer valid).trans (sameAid rival (WitnessProfile.rotation_valid admitted)).symm,
      same, admitted, conflict⟩

/-- Given the same in a registry with a fault bound, then accepted exactly when
the rival is a duplicity and carries the outgoing minimum of receipts. -/
theorem bounded_registry_accepts_iff_duplicity_and_quorum {p env s aid previous writer policy}
    (reachable : SysReach p env s) (stored : s.writers aid = some (.rotation previous writer))
    {reads : KeyReads} {tip : CheckpointConviction.Tip}
    (bound : reads.matches aid (.rotation previous writer) tip = true)
    (ofRegistry : tip.profile = s.witnessProfile) (bounded : s.witnessProfile = .joint policy)
    (rival : Duplicity.SignedEvent) :
    CheckpointConviction.accepts tip rival = true ↔
      Duplicity.duplicityAt tip.epoch tip.sn ⟨previous.epoch + 1, previous.predecessor, writer⟩ rival = true ∧
      policy.required previous.predecessor.witnesses.length ≤
        (JointWitnessRotation.outgoing previous.predecessor rival).length := by
  rw [rotated_tip_accepts_iff_duplicity_and_admissible reachable stored bound ofRegistry rival, bounded]
  simp only [WitnessProfile.rotation, JointWitnessRotation.accepts, Bool.and_eq_true, decide_eq_true_eq]
  constructor
  · rintro ⟨duplicity, _, quorum⟩
    exact ⟨duplicity, quorum⟩
  · rintro ⟨duplicity, quorum⟩
    exact ⟨duplicity, ((Duplicity.duplicityAt_iff _ _ _ _).mp duplicity).2.2.2.1, quorum⟩

/-- Given the same in a registry without a bound, then accepted exactly when
the rival is a KERI duplicity at the spent position. -/
theorem unbounded_registry_accepts_iff_duplicity {p env s aid previous writer}
    (reachable : SysReach p env s) (stored : s.writers aid = some (.rotation previous writer))
    {reads : KeyReads} {tip : CheckpointConviction.Tip}
    (bound : reads.matches aid (.rotation previous writer) tip = true)
    (ofRegistry : tip.profile = s.witnessProfile) (unbounded : s.witnessProfile = .abandoned)
    (rival : Duplicity.SignedEvent) :
    CheckpointConviction.accepts tip rival = true ↔
      Duplicity.duplicityAt tip.epoch tip.sn ⟨previous.epoch + 1, previous.predecessor, writer⟩ rival = true := by
  rw [rotated_tip_accepts_iff_duplicity_and_admissible reachable stored bound ofRegistry rival, unbounded]
  exact ⟨And.left, fun duplicity =>
    ⟨duplicity, ((Duplicity.duplicityAt_iff _ _ _ _).mp duplicity).2.2.2.1⟩⟩

private def WriterAt (writer : Option EventHistory) (position : KeyState) : Prop :=
  ∃ history, writer = some history ∧ history.epoch = position.epoch ∧
    history.writer.event.sn = position.sn

private def LiveWriters (s : Sys) : Prop :=
  ∀ aid live, s.states aid = .checkpointLive live → WriterAt (s.writers aid) live.hash

/-- Given matching writers at all live identifiers, when one state is updated with its matching writer, then all live identifiers still have matching writers. -/
private theorem set_live_writers {s : Sys} {aid state writer} (old : LiveWriters s)
    (here : ∀ live, state = .checkpointLive live →
      WriterAt (writer.orElse (fun _ => s.writers aid)) live.hash) :
    LiveWriters (s.set aid state writer) := by
  intro other live found
  by_cases same : other = aid
  · subst other
    simpa [Sys.set] using here live (by simpa [Sys.set] using found)
  · simpa [Sys.set, same] using old other live (by simpa [Sys.set, same] using found)

/-- Given an admitted inception read, when the initial history is installed, then it has epoch and native sequence zero. -/
private theorem inception_position {env : Env} {aid datum history}
    (found : env.initialHistory aid datum = some history) : WriterAt (some history) ⟨0, 0⟩ := by
  obtain ⟨_, _, _, _, _, _, _, _, valid, _, rfl⟩ := Env.initialHistory_opening found
  refine ⟨_, rfl, rfl, ?_⟩
  simp only [inceptionWrites, Bool.and_eq_true, beq_iff_eq] at valid
  exact valid.1.1.1.1.1.1.1.2

/-- Given the live source, when its authenticated rotation history is found, then the writer advances one epoch and records the proposed native sequence. -/
private theorem rotation_position {s : Sys} {env aid sn history live}
    (present : s.states aid = .checkpointLive live) (found : s.rotationHistory env aid sn = some history) :
    WriterAt (some history) ⟨live.epoch + 1, sn⟩ := by
  unfold Sys.rotationHistory at found
  rw [present] at found
  cases prev : s.writers aid <;> simp only [prev] at found <;> try contradiction
  split at found <;> try contradiction
  split at found <;> try contradiction
  rename_i valid
  cases found
  simp only [Bool.and_eq_true, beq_iff_eq] at valid
  exact ⟨_, rfl, congrArg (· + 1) valid.1.1.1, valid.1.2⟩

/-- Given matching live writers, when an ordinary local step produces a live output, then its selected writer has that output’s native position. -/
private theorem local_position {p env s aid action now flow state} (old : LiveWriters s)
    (ordinary : ∀ refund pool, action ≠ .register refund pool)
    (executed : Step p env action now (s.states aid) flow state)
    (writer : (s.localWriter env aid action).isSome = true) :
    ∀ live, state = .checkpointLive live →
      WriterAt ((s.localWriter env aid action).join.orElse (fun _ => s.writers aid)) live.hash := by
  generalize src : s.states aid = st at executed
  cases executed <;> intro live target
  case register => exact False.elim (ordinary _ _ rfl)
  case convict => cases target
  all_goals cases target
  case poison | topUp =>
    have kept := old aid _ src
    exact kept
  case freeze =>
    simp only [Sys.localWriter] at *
    generalize found : s.rotationHistory env aid _ = result at writer ⊢
    have kept := old aid _ src
    cases result <;> exact kept
  all_goals
    simp only [Sys.localWriter] at *
    generalize found : s.rotationHistory env aid _ = result at writer ⊢
    cases result with
    | none => simp at writer
    | some h => have atPosition := rotation_position src found; exact atPosition

/-- Given a complete execution from deployment, when its live outputs are read, then each has a stored writer for its position. -/
private theorem reachable_live_writers {p env s} (reach : SysReach p env s) : LiveWriters s := by
  induction reach with
  | init => intro aid live absent; cases absent
  | @step before _ _ step old =>
    cases step with
    | register event =>
      obtain ⟨aid, now, refund, pool, flow, st, rp, re, cfg, receipt, b, origin,
        _, _, executed, _, facts, rfl⟩ := event
      apply set_live_writers old
      intro live target
      generalize src : before.states aid = prior at executed
      cases executed
      cases target
      exact inception_position (Sys.initialHistory_opened facts.2)
    | «local» event =>
      obtain ⟨aid, action, now, flow, st, ordinary, executed, checked, rfl⟩ := event
      have valid := set_live_writers old (local_position old ordinary executed checked.2)
      unfold Sys.retireRevealed
      cases action.revealed <;> exact valid
    | book event =>
      obtain ⟨_, _, _, _, _, _, _, _, _, _, _, _, _, _, _, _, _, _, _, rfl⟩ := event
      exact old
    | complete event =>
      obtain ⟨_, _, _, _, rfl⟩ := event
      apply set_live_writers old
      intro _ impossible
      cases impossible
    | openCommitment event => obtain ⟨_, _, _, rfl⟩ := event; exact old
    | reveal event => obtain ⟨_, _, _, _, _, rfl⟩ := event; exact old
    | sweep event => obtain ⟨_, _, _, _, rfl⟩ := event; exact old

/-- Given a reachable system, when an identifier has a live checkpoint, then
its stored writer exists, authenticates back to that identifier's inception,
and has exactly the epoch and native sequence of this live output. -/
theorem live_has_authenticated_writer {p env s aid live} (reach : SysReach p env s)
    (present : s.states aid = .checkpointLive live) :
    ∃ history, s.writers aid = some history ∧ history.authenticated aid = true ∧
      history.epoch = live.epoch ∧ history.writer.event.sn = live.sn := by
  obtain ⟨history, stored, epoch, sn⟩ := reachable_live_writers reach aid live present
  exact ⟨history, stored, reachable_writer_authenticated reach stored, epoch, sn⟩

private def DataMatches (s : Sys) : Prop :=
  ∀ aid, s.writerData aid = (s.writers aid).map EventHistory.datum

private def ExtendsWriter (s : Sys) (aid : AID) (writer : Option EventHistory) : Prop :=
  ∀ old event, writer = some (.rotation old event) → s.writers aid = some old

private theorem set_data_matches {s : Sys} {aid st w spend}
    (prior : DataMatches s) (extendsPrior : ExtendsWriter s aid w) :
    DataMatches (s.set aid st w spend) := by
  intro a
  by_cases h : a = aid
  · subst a
    simp only [Sys.set, if_true]
    cases w with
    | none => exact prior aid
    | some w =>
      cases w with
      | inception => rfl
      | rotation old event =>
        simp [updateWriterDatum, prior aid, extendsPrior old event rfl, EventHistory.datum]
  · simpa [Sys.set, h] using prior a

private theorem registration_extends {env : Env} {aid raw h}
    (installed : env.initialHistory aid raw = some h) (s : Sys) :
    ExtendsWriter s aid (some h) := by
  obtain ⟨_, _, _, _, _, _, _, _, _, _, rfl⟩ := Env.initialHistory_opening installed
  intro old e rot
  cases rot

private theorem local_extends (s : Sys) (env : Env) (aid : AID) (action : Action) :
    ExtendsWriter s aid (s.localWriter env aid action).join := by
  intro old e found
  cases action <;> simp [Sys.localWriter] at found
  case rotate =>
    unfold Sys.rotationHistory at found
    split at found <;> try contradiction
    split at found <;> try contradiction
    split at found <;> simp_all
  case freeze sn _ => cases h : s.rotationHistory env aid sn <;> simp [h] at found
  case convict => split at found <;> contradiction

/-- Given any reachable system, the bounded datum actually carried for an
identifier agrees with its registration and subsequent writer history. -/
theorem reachable_writer_datum {p env s} (reach : SysReach p env s) (aid : AID) :
    s.writerData aid = (s.writers aid).map EventHistory.datum := by
  suffices all : DataMatches s from all aid
  induction reach with
  | init => intro a; rfl
  | step _ step prior =>
    cases step with
    | register event =>
      obtain ⟨a, _, _, _, _, st, _, _, _, _, _, _, _, _, _, _, facts, rfl⟩ := event
      exact set_data_matches (st := st) (spend := none) prior (registration_extends (Sys.initialHistory_opened facts.2) _)
    | «local» event =>
      obtain ⟨a, act, _, _, st, _, _, _, rfl⟩ := event
      have next := set_data_matches (st := st) (spend := st.producingSpend (env a)) prior
        (local_extends _ (env a) a act)
      unfold Sys.retireRevealed
      cases act.revealed <;> exact next
    | book event =>
      obtain ⟨_, _, _, _, _, _, _, _, _, _, _, _, _, _, _, _, _, _, _, rfl⟩ := event
      exact prior
    | complete event =>
      obtain ⟨_, _, _, _, rfl⟩ := event
      exact set_data_matches (st := .keyTerminal) (w := none) (spend := none) prior (by intro _ _ h; contradiction)
    | openCommitment event => obtain ⟨_, _, _, rfl⟩ := event; exact prior
    | reveal event => obtain ⟨_, _, _, _, _, rfl⟩ := event; exact prior
    | sweep event => obtain ⟨_, _, _, _, rfl⟩ := event; exact prior

/-- Given the reachable writer and a sibling with a distinct own digest at its
sequence that this registry would have admitted, each faithful key encoding
constructs a tip of this registry that matches the system datum and accepts the
comparison. Actual presentation is a later premise. -/
theorem rotated_writer_accepts_with_encoding {p env s aid live previous writer rival}
    (reach : SysReach p env s) (present : s.states aid = .checkpointLive live)
    (stored : s.writers aid = some (.rotation previous writer))
    (admitted : s.witnessProfile.rotation previous.predecessor rival = true)
    (same : writer.event.sn = rival.event.sn) (conflict : writer.event.eventDigest ≠ rival.event.eventDigest)
    {reads : KeyReads} (encoding : KeyEncoding reads) :
    let tip := (EventHistory.rotation previous writer).datum.tip encoding live.epoch s.witnessProfile
    (s.writerData aid).any (fun d => reads.matchesDatum aid live.epoch d tip) = true ∧
      (CheckpointConviction.Comparison.mk tip rival).acceptsAt live.epoch live.sn = true := by
  obtain ⟨history, existsWriter, auth, epoch, sn⟩ := live_has_authenticated_writer reach present
  rw [stored] at existsWriter
  cases existsWriter
  let h := EventHistory.rotation previous writer
  have idEq : h.datum.writer.aid = aid := by
    rw [EventHistory.datum_writer]
    exact EventHistory.authenticated_aid auth
  have matched := h.datum.matches_tip encoding live.epoch s.witnessProfile
  rw [idEq] at matched
  constructor
  · simpa [reachable_writer_datum reach aid, stored, h] using matched
  · have bound : reads.matches aid h (h.datum.tip encoding live.epoch s.witnessProfile) = true := by
      simpa only [KeyReads.matches, h, epoch] using matched
    have dup := (rotated_duplicity_iff_rival_valid auth same conflict).mpr
      (WitnessProfile.rotation_valid admitted)
    have selected := (rotated_tip_accepts_iff_duplicity_and_admissible reach stored bound rfl rival).mpr
      ⟨by simpa only [WriterDatum.tip, ← epoch] using dup, admitted⟩
    exact (Bool.and_eq_true_iff.mpr ⟨by simp [WriterDatum.tip, ← sn, EventHistory.datum_writer], selected⟩)

/-- For every reachable live rotated writer, a conflict at its position that
this registry would have admitted has a matching input of this registry's rule
accepted by the decoded comparison. The construction requires neither a
supplied matching tip nor a transaction observation. -/
theorem reachable_conflict_has_accepted_comparison {p env s aid live previous writer rival}
    (reach : SysReach p env s) (present : s.states aid = .checkpointLive live)
    (stored : s.writers aid = some (.rotation previous writer))
    (admitted : s.witnessProfile.rotation previous.predecessor rival = true)
    (same : writer.event.sn = rival.event.sn) (conflict : writer.event.eventDigest ≠ rival.event.eventDigest) :
    ∃ tip, tip.profile = s.witnessProfile ∧
      (s.writerData aid).any (fun d => KeyReads.symbolic.matchesDatum aid live.epoch d tip) = true ∧
      (CheckpointConviction.Comparison.mk tip rival).acceptsAt live.epoch live.sn = true := by
  exact ⟨(EventHistory.rotation previous writer).datum.tip KeyEncoding.symbolic live.epoch s.witnessProfile,
    rfl, rotated_writer_accepts_with_encoding reach present stored admitted same conflict KeyEncoding.symbolic⟩

/-- When the convictor presents the constructed comparison at the actual
output and the environment attests that claim, both system evidence checks
accept. Commitment, payout and time are separate conditions of the spend. -/
theorem presented_conflict_passes_system_comparison {p env s aid live previous writer rival}
    (reach : SysReach p env s) (present : s.states aid = .checkpointLive live)
    (stored : s.writers aid = some (.rotation previous writer))
    (admitted : s.witnessProfile.rotation previous.predecessor rival = true)
    (same : writer.event.sn = rival.event.sn) (conflict : writer.event.eventDigest ≠ rival.event.eventDigest)
    (encoding : KeyEncoding (env aid).keyReads) (output : Singular.OutRef) :
    let tip := (EventHistory.rotation previous writer).datum.tip encoding live.epoch s.witnessProfile
    let observed : Registry.Conviction := ⟨output, ⟨tip, rival⟩⟩
    (env aid).presentedSpend live.epoch live.sn = some observed →
    (env aid).attestationMinted observed = true →
    s.comparisonMatchesWriter (env aid) aid = true ∧
      (env aid).acceptsRival live.epoch live.sn = true := by
  intro tip observed supplied minted
  have selected : (env aid).comparison live.epoch live.sn = some observed.comparison := by
    have read : (env aid).convictionSpend live.epoch live.sn = some observed :=
      Option.filter_eq_some_iff.mpr ⟨supplied, minted⟩
    simp only [Env.comparison, read, Option.map_some]
  obtain ⟨bound, accepted⟩ :=
    rotated_writer_accepts_with_encoding reach present stored admitted same conflict encoding
  have actual := reachable_writer_datum reach aid
  rw [stored] at actual
  constructor
  · simp only [Sys.comparisonMatchesWriter, actual, present, Option.map_some, selected, Option.getD_some]
    refine Bool.and_eq_true_iff.mpr ⟨decide_eq_true rfl, ?_⟩
    simpa only [actual, Option.map_some, Option.any_some] using bound
  · simp only [Env.acceptsRival, selected, Option.map_some, Option.getD_some]
    exact accepted

/-- Given a reachable system and the conviction edge for one key state,
when its live input is spent, then its stored writer authenticates under
the selected identifier and has the native position named by that edge. -/
theorem conviction_spends_authenticated_writer {p env before after aid key}
    (reach : SysReach p env before) (edge : ConvictionEdge p env aid key before after) :
    ∃ history, before.writers aid = some history ∧ history.authenticated aid = true ∧
      history.epoch = key.epoch ∧ history.writer.event.sn = key.sn := by
  obtain ⟨live, _, _, _, _, present, rfl, _⟩ := edge
  exact live_has_authenticated_writer reach present

/-- Given a conviction edge with a reachable source, when its comparison is
read, then the checkpoint's stored authenticated writer agrees with every
spent key field and the conviction mint accepted the rival at that exact position. -/
theorem conviction_compares_authenticated_writer {p env before after aid key}
    (reach : SysReach p env before) (edge : ConvictionEdge p env aid key before after) :
    ∃ writer comparison, before.writers aid = some writer ∧ writer.authenticated aid = true ∧
      (env aid).comparison key.epoch key.sn = some comparison ∧
      (env aid).keyReads.matches aid writer comparison.tip = true ∧
      comparison.tip.epoch = key.epoch ∧ comparison.tip.sn = key.sn ∧
      CheckpointConviction.accepts comparison.tip comparison.rival = true ∧
      comparison.tip.profile = before.witnessProfile := by
  obtain ⟨writer, stored, authenticated, pos, _⟩ := conviction_spends_authenticated_writer reach edge
  obtain ⟨live, now, payee, c, flow, present, rfl, step, ⟨_, matched⟩, _⟩ := edge
  obtain ⟨comparison, selected, epoch, sn, accepted⟩ := conviction_has_spent_tip_comparison _ _ step
  have both : comparison.tip.profile = before.witnessProfile ∧
      (env aid).keyReads.matches aid writer comparison.tip = true := by
    simpa [Sys.comparisonMatchesWriter, reachable_writer_datum reach, stored, present, selected,
      KeyReads.matches, pos] using matched
  exact ⟨writer, comparison, stored, authenticated, selected, both.2, epoch, sn, accepted, both.1⟩

/-- Given an executed conviction of a rotated identifier in a reachable history,
then the single rival selected by that spend establishes KERI duplicity at that
position. The conclusion needs no rival-validity or decoding hypothesis. -/
theorem rotated_conviction_is_duplicity {p env before after aid key previous writer comparison}
    (reach : SysReach p env before) (edge : ConvictionEdge p env aid key before after)
    (stored : before.writers aid = some (.rotation previous writer))
    (selected : (env aid).comparison key.epoch key.sn = some comparison) :
    Duplicity.duplicityAt key.epoch key.sn
      ⟨previous.epoch + 1, previous.predecessor, writer⟩ comparison.rival = true := by
  obtain ⟨w, obs, hw, _, hs, bound, epoch, sn, accepted, profile⟩ :=
    conviction_compares_authenticated_writer reach edge
  rw [stored] at hw
  cases hw
  rw [selected] at hs
  cases hs
  rw [← epoch, ← sn]
  exact ((rotated_tip_accepts_iff_duplicity_and_admissible reach stored bound profile
    comparison.rival).mp accepted).1

/-- Given a registry with a fault bound and an executed conviction in it, then
the stored writer and the accepted rival share the receipts of more members of
the previous roster than the bound. The roster has no repeated member, so the
count is a count of witnesses. No premise speaks of the writer's receipts. -/
theorem bounded_conviction_has_more_than_F_common_witnesses {p env before after aid key policy}
    (reach : SysReach p env before) (bounded : before.witnessProfile = .joint policy)
    (edge : ConvictionEdge p env aid key before after) :
    ∃ previous writer comparison,
      before.writers aid = some (.rotation previous writer) ∧
      (env aid).comparison key.epoch key.sn = some comparison ∧
      writer.event.eventDigest ≠ comparison.rival.event.eventDigest ∧
      Duplicity.distinct previous.predecessor.witnesses = true ∧
      policy.maxEquivocators <
        (JointWitnessRotation.commonWitnesses previous.predecessor writer comparison.rival).length := by
  obtain ⟨history, comparison, stored, _, selected, bound, _, _, accepted, profile⟩ :=
    conviction_compares_authenticated_writer reach edge
  obtain ⟨matchedPrevious, matchedWriter, _⟩ := (env aid).keyReads.matches_history bound
  obtain ⟨prior, carried, _, _, _, ordinaryRival, differ⟩ :=
    (CheckpointConviction.accepts_iff _ _).mp accepted
  cases history with
  | inception event witnesses =>
    rw [inception_carries_no_previous] at matchedPrevious
    rw [matchedPrevious] at carried
    cases carried
  | rotation previous writer =>
    rw [rotation_replaces_previous] at matchedPrevious
    rw [matchedPrevious, Option.some.injEq] at carried
    subst carried
    rw [profile, bounded] at ordinaryRival
    have qualified := reachable_writer_qualified reach stored
    rw [bounded] at qualified
    have writerQuorum : JointWitnessRotation.accepts policy previous.predecessor writer = true :=
      (Bool.and_eq_true_iff.mp qualified).2
    have ordinary : Duplicity.rotationValid previous.predecessor writer = true :=
      (Bool.and_eq_true_iff.mp writerQuorum).1
    have distinctRoster : Duplicity.distinct previous.predecessor.witnesses = true := by
      simp only [Duplicity.rotationValid, Duplicity.receiptsValid, Bool.and_eq_true] at ordinary
      exact ordinary.2.1.1.1.1.1.1.1
    refine ⟨previous, writer, comparison, stored, selected, ?_, distinctRoster,
      JointWitnessRotation.quorums_share_more_than_F policy previous.predecessor writer comparison.rival
        writerQuorum ordinaryRival⟩
    rw [matchedWriter] at differ
    exact differ

/-- Given a registry with a fault bound and a stored rotated writer, when every
comparison offered for a position shares the receipts of at most F members of
the previous roster with the writer, then there is no conviction at that
position. Nothing is assumed about who signs: the environment ranges over every
evidence, that of a thief with all the controller's keys included. -/
theorem bounded_registry_has_no_conviction_when_at_most_F_signed_both
    {p env before aid key policy previous writer}
    (reach : SysReach p env before) (bounded : before.witnessProfile = .joint policy)
    (stored : before.writers aid = some (.rotation previous writer))
    (few : ∀ comparison, (env aid).comparison key.epoch key.sn = some comparison →
      (JointWitnessRotation.commonWitnesses previous.predecessor writer comparison.rival).length ≤
        policy.maxEquivocators) :
    ∀ after, ¬ ConvictionEdge p env aid key before after := by
  intro after edge
  obtain ⟨previous', writer', comparison, stored', selected, _, _, more⟩ :=
    bounded_conviction_has_more_than_F_common_witnesses reach bounded edge
  rw [stored] at stored'
  cases stored'
  exact Nat.not_lt.mpr (few comparison selected) more

/-- Given an executed reachable conviction, when its input writer is inspected,
it cannot be the inception. That datum has no preceding commitments. -/
theorem inception_conviction_refused {p env before after aid key event witnesses}
    (reach : SysReach p env before)
    (stored : before.writers aid = some (.inception event witnesses)) :
    ¬ ConvictionEdge p env aid key before after := by
  intro edge
  obtain ⟨w, obs, hw, _, _, bound, _, _, accepted⟩ :=
    conviction_compares_authenticated_writer reach edge
  rw [stored] at hw
  cases hw
  have prior := ((env aid).keyReads.matches_history bound).1
  change obs.tip.previous = none at prior
  simp [CheckpointConviction.accepts, prior] at accepted

/-- Given only reachability and an executed conviction, its own transaction
mint, carried predecessor, authenticated writer and single presented rival can
be recovered. The KERI judgment holds for that rival at the spent position. -/
theorem conviction_establishes_duplicity {p env before after aid key}
    (reach : SysReach p env before) (edge : ConvictionEdge p env aid key before after) :
    ∃ previous writer, ∃ (observed : Registry.Conviction),
      before.writers aid = some (.rotation previous writer) ∧
      (env aid).presentedSpend key.epoch key.sn = some observed ∧
      (env aid).attestationMinted observed = true ∧
      observed.comparison.tip.previous = some previous.predecessor ∧
      Duplicity.duplicityAt key.epoch key.sn
        ⟨previous.epoch + 1, previous.predecessor, writer⟩ observed.comparison.rival = true := by
  obtain ⟨writer, comparison, stored, _, selected, bound, _, _, _⟩ :=
    conviction_compares_authenticated_writer reach edge
  cases writer with
  | inception event witnesses => exact False.elim (inception_conviction_refused reach stored edge)
  | rotation previous writer =>
    have judged := rotated_conviction_is_duplicity reach edge stored selected
    have prior := ((env aid).keyReads.matches_history bound).1
    rw [rotation_replaces_previous] at prior
    cases found : (env aid).convictionSpend key.epoch key.sn with
    | none => simp [Env.comparison, found] at selected
    | some observed =>
      obtain ⟨presented, minted⟩ := Env.convictionSpend_attested found
      simp only [Env.comparison, found, Option.map_some, Option.some.injEq] at selected
      subst comparison
      exact ⟨previous, writer, observed, stored, presented, minted, prior, judged⟩

/-- Given any reachable system, when a conviction is executed on a comparison, then its rival is a
rotation: a second inception of the identifier is shown by no conviction. -/
theorem conviction_rival_is_never_an_inception {p env before after aid key comparison}
    (reach : SysReach p env before) (edge : ConvictionEdge p env aid key before after)
    (shown : (env aid).comparison key.epoch key.sn = some comparison) :
    comparison.rival.event.kind = .rotation := by
  obtain ⟨_, _, _, _, selected, _, _, _, accepted, _⟩ :=
    conviction_compares_authenticated_writer reach edge
  rw [shown] at selected
  cases selected
  unfold CheckpointConviction.accepts at accepted
  split at accepted
  · cases accepted
  · simp only [Bool.and_eq_true] at accepted
    have valid := WitnessProfile.rotation_valid accepted.1.2
    simp only [Duplicity.rotationValid, Bool.and_eq_true, decide_eq_true_eq] at valid
    exact valid.1.1.1.1.1.2

/-! ## Identifiers that are keys

The kind of an identifier is what its derivation code says. A key that cannot rotate (codes `B`,
`1AAA`, `1AAC`, `1AAI`) promises no next key: a registry with a fault bound never takes it, and no
reachable system convicts it. -/

/-- Given a key that cannot rotate, when its opening is accepted, then the recorded history is an
inception that promises no next key and names no witness. -/
private theorem nontransferable_opening {env : Env} {aid datum history}
    (kind : Application.InceptionPrefix.kindOf env.inceptionOpening.prefixCode aid = some (.basic false))
    (opened : env.initialHistory aid datum = some history) :
    ∃ event witnesses, history = .inception event witnesses ∧ event.event.nextKeys = [] ∧
      witnesses = [] := by
  obtain ⟨_, _, e, k, _, _, _, read, _, bound, same⟩ := Env.initialHistory_opening opened
  rw [kind] at read
  cases read
  simp only [Application.InceptionPrefix.OpeningReads.binding, Bool.false_or, Bool.and_eq_true,
    List.isEmpty_iff] at bound
  exact ⟨e.signed, e.witnesses, same, bound.2.1.1, bound.2.1.2⟩

/-- Given a registry with a fault bound, when the inception of a key that cannot rotate is offered,
then no history opens: the bound asks for witnesses and such a key names none. -/
theorem nontransferable_never_opens_under_a_bound {s : Sys} {env : Env} {aid datum policy}
    (bounded : s.witnessProfile = .joint policy)
    (kind : Application.InceptionPrefix.kindOf env.inceptionOpening.prefixCode aid = some (.basic false)) :
    s.initialHistory env aid datum = none := by
  cases found : s.initialHistory env aid datum with
  | none => rfl
  | some history =>
    have allowed : s.witnessProfile.inception aid history = true := (Option.filter_eq_some_iff.mp found).2
    obtain ⟨event, witnesses, rfl, _, unwitnessed⟩ :=
      nontransferable_opening kind (Sys.initialHistory_opened found)
    subst unwitnessed
    simp [bounded, WitnessProfile.inception, JointWitnessRotation.witnessedInception] at allowed

/-- Given a registry with a fault bound, when a registration runs, of whichever identifier, then the
origin of a key that cannot rotate is what it was before. -/
theorem registration_keeps_a_fixed_key_origin_under_a_bound {p env s s' aid policy}
    (bounded : s.witnessProfile = .joint policy)
    (kind : Application.InceptionPrefix.kindOf (env aid).inceptionOpening.prefixCode aid =
      some (.basic false))
    (event : RegistrationEvent p env s s') : s'.origins aid = s.origins aid := by
  obtain ⟨registered, _, _, _, _, st, _, _, _, _, b, origin, _, _, _, _, facts, rfl⟩ := event
  by_cases same : aid = registered
  · cases same
    have refused := nontransferable_never_opens_under_a_bound (datum := b.request.datum) bounded kind
    rw [refused] at facts
    cases facts.2
  · simp [Sys.installOrigin, Sys.set, same]

private theorem local_writes_nothing {s : Sys} {env : Env} {aid action}
    (absent : s.writers aid = none) : (s.localWriter env aid action).join = none := by
  have refused : ∀ sn, s.rotationHistory env aid sn = none := fun sn => by
    unfold Sys.rotationHistory
    split <;> simp_all
  cases action <;> simp [Sys.localWriter, refused]
  all_goals (split <;> rfl)

private theorem set_stays_absent {s : Sys} {subject aid : AID} {st : State}
    {writer : Option EventHistory} {spend : Option Registry.Conviction}
    (absent : s.origins aid = none ∧ s.writers aid = none) (nothing : subject = aid → writer = none) :
    (s.set subject st writer spend).origins aid = none ∧ (s.set subject st writer spend).writers aid = none := by
  by_cases same : aid = subject
  · rw [nothing same.symm]; simpa [Sys.set, same] using absent
  · simpa [Sys.set, same] using absent

private theorem never_installed {p env s aid policy} (reach : SysReach p env s)
    (bounded : s.witnessProfile = .joint policy)
    (kind : Application.InceptionPrefix.kindOf (env aid).inceptionOpening.prefixCode aid =
      some (.basic false)) : s.origins aid = none ∧ s.writers aid = none := by
  revert bounded
  induction reach with
  | init => intro _; exact ⟨rfl, rfl⟩
  | step _ step prior =>
    intro bounded
    have earlier := (SysStep.registry_preserved step).2.symm.trans bounded
    have absent := prior earlier
    cases step with
    | register registration =>
      obtain ⟨subject, _, _, _, _, st, _, _, _, _, b, origin, _, _, _, _, facts, rfl⟩ := registration
      have other : aid ≠ subject := by
        intro same
        cases same
        have refused := nontransferable_never_opens_under_a_bound (datum := b.request.datum) earlier kind
        rw [refused] at facts
        cases facts.2
      simpa [Sys.installOrigin, Sys.set, other] using absent
    | «local» transition =>
      obtain ⟨subject, action, _, _, st, _, _, _, rfl⟩ := transition
      have kept := set_stays_absent (subject := subject) (st := st)
        (spend := st.producingSpend (env subject)) absent
        (fun same => show (Sys.localWriter _ (env subject) subject action).join = none from
          local_writes_nothing (same ▸ absent.2))
      unfold Sys.retireRevealed
      cases action.revealed <;> exact kept
    | book booking =>
      obtain ⟨_, _, _, _, _, _, _, _, _, _, _, _, _, _, _, _, _, _, _, rfl⟩ := booking
      exact absent
    | complete completion =>
      obtain ⟨subject, _, _, _, rfl⟩ := completion
      exact set_stays_absent (subject := subject) (st := .keyTerminal) (writer := none)
        (spend := none) absent (fun _ => rfl)
    | openCommitment event => obtain ⟨_, _, _, rfl⟩ := event; exact absent
    | reveal event => obtain ⟨_, _, _, _, _, rfl⟩ := event; exact absent
    | sweep event => obtain ⟨_, _, _, _, rfl⟩ := event; exact absent

/-- Given any reachable system whose registry has a bound, then a key that cannot rotate has no origin
there, and so no live checkpoint. -/
theorem nontransferable_has_no_origin_under_a_bound {p env s aid policy}
    (reach : SysReach p env s) (bounded : s.witnessProfile = .joint policy)
    (kind : Application.InceptionPrefix.kindOf (env aid).inceptionOpening.prefixCode aid =
      some (.basic false)) : s.origins aid = none ∧ ∀ live, s.states aid ≠ .checkpointLive live := by
  have absent := never_installed reach bounded kind
  refine ⟨absent.1, fun live present => ?_⟩
  obtain ⟨_, stored, _⟩ := live_has_authenticated_writer reach present
  rw [absent.2] at stored
  cases stored

/-- Every history stored for this identifier is its inception, and promises no next key. -/
private def OnlyItsInception (s : Sys) (aid : AID) : Prop :=
  ∀ history, s.writers aid = some history →
    ∃ event witnesses, history = .inception event witnesses ∧ event.event.nextKeys = []

private theorem rotation_history_accepted {s : Sys} {env : Env} {aid sn history}
    (accepted : s.rotationHistory env aid sn = some history) :
    ∃ previous event, s.writers aid = some previous ∧
      s.witnessProfile.rotation previous.datum.commitments event = true := by
  unfold Sys.rotationHistory at accepted
  split at accepted <;> try contradiction
  split at accepted <;> try contradiction
  split at accepted
  · rename_i pass
    simp only [Bool.and_eq_true] at pass
    exact ⟨_, _, by assumption, pass.2⟩
  · contradiction

private theorem no_successor_of_an_empty_promise {s : Sys} {env : Env} {aid sn history}
    (only : OnlyItsInception s aid) (accepted : s.rotationHistory env aid sn = some history) : False := by
  obtain ⟨previous, event, written, pass⟩ := rotation_history_accepted accepted
  obtain ⟨_, _, rfl, empty⟩ := only previous written
  have valid := WitnessProfile.rotation_valid pass
  simp [Duplicity.rotationValid, Duplicity.signingValid, EventHistory.datum_commitments,
    EventHistory.predecessor, empty] at valid

private theorem set_only_its_inception {s : Sys} {subject aid : AID} {st : State}
    {writer : Option EventHistory} {spend : Option Registry.Conviction}
    (prior : OnlyItsInception s aid)
    (valid : subject = aid → ∀ history : EventHistory, writer = some history →
      ∃ event witnesses, history = .inception event witnesses ∧ event.event.nextKeys = []) :
    OnlyItsInception (s.set subject st writer spend) aid := by
  intro history stored
  by_cases same : aid = subject
  · cases writer with
    | none => exact prior history (by simpa [Sys.set, same] using stored)
    | some written =>
      simp [Sys.set, same] at stored
      cases stored
      exact valid same.symm _ rfl
  · exact prior history (by simpa [Sys.set, same] using stored)

private theorem local_only_its_inception {s : Sys} {env : Env} {subject aid action successor}
    (same : subject = aid) (prior : OnlyItsInception s aid)
    (stored : (s.localWriter env subject action).join = some successor) :
    ∃ event witnesses, successor = .inception event witnesses ∧ event.event.nextKeys = [] := by
  rw [same] at stored
  cases action <;> simp [Sys.localWriter] at stored
  case convict => split at stored <;> contradiction
  case rotate sn _ _ =>
    cases found : s.rotationHistory env aid sn <;> simp [found] at stored
    exact (no_successor_of_an_empty_promise prior found).elim
  case freeze sn _ =>
    cases found : s.rotationHistory env aid sn <;> simp [found] at stored

private theorem reachable_only_its_inception {p env s aid} (reach : SysReach p env s)
    (kind : Application.InceptionPrefix.kindOf (env aid).inceptionOpening.prefixCode aid =
      some (.basic false)) : OnlyItsInception s aid := by
  induction reach with
  | init => intro history absent; cases absent
  | step _ step prior =>
    cases step with
    | register registration =>
      obtain ⟨subject, _, _, _, _, st, _, _, _, _, b, origin, _, _, _, _, facts, rfl⟩ := registration
      intro history stored
      refine set_only_its_inception (subject := subject) (st := st) (writer := some origin.inception)
        (spend := none) prior ?_ history stored
      intro same installed written
      cases same
      cases written
      obtain ⟨event, witnesses, opened, empty, _⟩ :=
        nontransferable_opening kind (Sys.initialHistory_opened facts.2)
      exact ⟨event, witnesses, opened, empty⟩
    | «local» transition =>
      obtain ⟨subject, action, _, _, st, _, _, _, rfl⟩ := transition
      have kept := set_only_its_inception (subject := subject) (st := st) (aid := aid)
        (spend := st.producingSpend (env subject)) prior
        (fun same _ written =>
          local_only_its_inception (action := action) (env := env subject) same prior written)
      unfold Sys.retireRevealed
      cases action.revealed <;> exact kept
    | book booking =>
      obtain ⟨_, _, _, _, _, _, _, _, _, _, _, _, _, _, _, _, _, _, _, rfl⟩ := booking
      exact prior
    | complete completion =>
      obtain ⟨subject, _, _, _, rfl⟩ := completion
      intro history stored
      exact set_only_its_inception (subject := subject) (st := .keyTerminal) (writer := none)
        (spend := none) prior (by simp) history stored
    | openCommitment event => obtain ⟨_, _, _, rfl⟩ := event; exact prior
    | reveal event => obtain ⟨_, _, _, _, _, rfl⟩ := event; exact prior
    | sweep event => obtain ⟨_, _, _, _, rfl⟩ := event; exact prior

/-- Given any reachable system, with a bound or without, then no conviction edge leaves it for a key
that cannot rotate: its stored history is its inception, and an inception is never convicted. -/
theorem nontransferable_is_never_convicted {p env before after aid key}
    (reach : SysReach p env before)
    (kind : Application.InceptionPrefix.kindOf (env aid).inceptionOpening.prefixCode aid =
      some (.basic false)) :
    ¬ ConvictionEdge p env aid key before after := by
  intro edge
  obtain ⟨writer, _, stored, _⟩ := conviction_compares_authenticated_writer reach edge
  obtain ⟨_, _, rfl, _⟩ := reachable_only_its_inception reach kind writer stored
  exact inception_conviction_refused reach stored edge

/-! ## A key that can rotate

Codes `D`, `1AAB`, `1AAD` and `1AAJ` name a key that can rotate. The identifier fixes that key alone, so whoever
holds it can sign another inception under the same identifier: no registry takes one (issue 1006). -/

/-- Given a key that can rotate, when its opening is offered, then no history opens, in a registry with a
bound or without. -/
theorem transferable_basic_never_opens {s : Sys} {env : Env} {aid datum}
    (kind : Application.InceptionPrefix.kindOf env.inceptionOpening.prefixCode aid = some (.basic true)) :
    s.initialHistory env aid datum = none := by
  cases found : s.initialHistory env aid datum with
  | none => rfl
  | some history =>
    obtain ⟨_, _, _, k, _, _, _, read, _, bound, _⟩ :=
      Env.initialHistory_opening (Sys.initialHistory_opened found)
    rw [kind] at read
    cases read
    simp [Application.InceptionPrefix.OpeningReads.binding] at bound

private theorem rotating_key_untouched {p env s aid} (reach : SysReach p env s)
    (kind : Application.InceptionPrefix.kindOf (env aid).inceptionOpening.prefixCode aid =
      some (.basic true)) :
    s.origins aid = none ∧ s.writers aid = none ∧ s.states aid = .keyUnknown ∧ s.pending aid = none := by
  induction reach with
  | init => exact ⟨rfl, rfl, rfl, rfl⟩
  | step _ step prior =>
    cases step with
    | register registration =>
      obtain ⟨subject, _, _, _, _, st, _, _, _, _, b, origin, _, _, _, _, facts, rfl⟩ := registration
      have other : aid ≠ subject := by
        intro same
        cases same
        have refused := facts.2
        rw [transferable_basic_never_opens kind] at refused
        cases refused
      simpa [Sys.installOrigin, Sys.set, other] using prior
    | «local» transition =>
      obtain ⟨subject, action, _, _, st, notRegister, edge, _, rfl⟩ := transition
      have other : aid ≠ subject := by
        intro same
        cases same
        rw [prior.2.2.1] at edge
        cases edge
        exact notRegister _ _ rfl
      unfold Sys.retireRevealed
      cases action.revealed <;> simpa [Sys.set, Sys.retire, other] using prior
    | book booking =>
      obtain ⟨subject, _, _, _, _, _, _, _, _, _, convicted, _, _, _, _, _, _, _, _, rfl⟩ := booking
      have other : aid ≠ subject := by
        intro same
        cases same
        rw [prior.2.2.1] at convicted
        cases convicted
      simpa [Sys.associate, other] using prior
    | complete completion =>
      obtain ⟨subject, _, _, receipted, rfl⟩ := completion
      have other : aid ≠ subject := by
        intro same
        cases same
        have pending := receipted.1
        rw [prior.2.2.2] at pending
        cases pending
      simpa [Sys.finish, Sys.set, other] using prior
    | openCommitment event => obtain ⟨_, _, _, rfl⟩ := event; exact prior
    | reveal event => obtain ⟨_, _, _, _, _, rfl⟩ := event; exact prior
    | sweep event => obtain ⟨_, _, _, _, rfl⟩ := event; exact prior

/-- Given any reachable system, then a key that can rotate has no origin there, its identifier is still
unknown, so it has no live checkpoint and is not convicted, and no conviction edge leaves the system for it. -/
theorem transferable_basic_is_never_registered {p env s aid} (reach : SysReach p env s)
    (kind : Application.InceptionPrefix.kindOf (env aid).inceptionOpening.prefixCode aid =
      some (.basic true)) :
    s.origins aid = none ∧ s.states aid = .keyUnknown ∧ ∀ after key, ¬ ConvictionEdge p env aid key s after := by
  have absent := rotating_key_untouched reach kind
  refine ⟨absent.1, absent.2.2.1, fun after key edge => ?_⟩
  obtain ⟨_, _, stored, _⟩ := conviction_compares_authenticated_writer reach edge
  rw [absent.2.1] at stored
  cases stored

/-- A stored origin's inception is the history its registration opened, under the profile the system keeps. -/
private theorem stored_origin_opened {p env s} (reach : SysReach p env s) {aid origin}
    (stored : s.origins aid = some origin) :
    ∃ datum, s.initialHistory (env aid) aid datum = some origin.inception := by
  induction reach generalizing origin with
  | init => cases stored
  | step _ step prior =>
    have profile := (SysStep.registry_preserved step).2
    simp only [Sys.initialHistory, profile]
    cases step with
    | register registration =>
      obtain ⟨subject, _, _, _, _, st, _, _, _, _, b, installed, _, _, _, _, facts, rfl⟩ := registration
      by_cases same : aid = subject
      · cases same
        simp [Sys.installOrigin] at stored
        cases stored
        exact ⟨b.request.datum, facts.2⟩
      · simp [Sys.installOrigin, Sys.set, same] at stored
        exact prior stored
    | «local» transition =>
      obtain ⟨_, action, _, _, _, _, _, _, rfl⟩ := transition
      unfold Sys.retireRevealed at stored
      cases revealed : action.revealed <;> simp [revealed, Sys.set, Sys.retire] at stored <;> exact prior stored
    | book booking =>
      obtain ⟨_, _, _, _, _, _, _, _, _, _, _, _, _, _, _, _, _, _, _, rfl⟩ := booking
      exact prior stored
    | complete completion => obtain ⟨_, _, _, _, rfl⟩ := completion; exact prior stored
    | openCommitment event => obtain ⟨_, _, _, rfl⟩ := event; exact prior stored
    | reveal event => obtain ⟨_, _, _, _, _, rfl⟩ := event; exact prior stored
    | sweep event => obtain ⟨_, _, _, _, rfl⟩ := event; exact prior stored

/-- Given a reachable system whose registry has a bound, then every registered identifier is
self-addressing: its first history was opened from bytes whose digest is the identifier. -/
theorem bounded_registry_identifiers_are_self_addressing {p env s aid policy origin}
    (reach : SysReach p env s) (bounded : s.witnessProfile = .joint policy)
    (registered : s.origins aid = some origin) :
    Application.InceptionPrefix.kindOf (env aid).inceptionOpening.prefixCode aid = some .selfAddressing ∧
      ∃ raw bytes, (env aid).initialHistory aid (some raw) = some origin.inception ∧
        (env aid).inceptionBytes aid raw = some bytes ∧
        (env aid).inceptionOpening.deriveIdentifier bytes = some aid := by
  obtain ⟨datum, opened⟩ := stored_origin_opened reach registered
  have history := Sys.initialHistory_opened opened
  obtain ⟨raw, bytes, e, k, rfl, source, _, read, _, bound, _⟩ := Env.initialHistory_opening history
  cases k with
  | basic transferable =>
    cases transferable with
    | true => simp [Application.InceptionPrefix.OpeningReads.binding] at bound
    | false =>
      have refused := nontransferable_never_opens_under_a_bound (datum := some raw) bounded read
      rw [refused] at opened
      cases opened
  | selfAddressing =>
    exact ⟨read, raw, bytes, history, source,
      by simpa [Application.InceptionPrefix.OpeningReads.binding] using bound⟩

end CardanoKeri.Checkpoint
