import CardanoKeri.ApplicationRotationRefusals

/-! **A checkpoint spend the validator refuses is no spend of the model.**

One theorem per refusal. The refusals of the ordinary machine are stated over `SpendEdge`, the
premises of a checkpoint spend: the custody history (`CarrierHistory.spend`) and a transaction's
carried spends (`CarriedSpend`) both take them from it, so neither exists for a refused transaction.
The refusals of the suspended machine are stated over `CarriedSuspension`. All of them hold over any
interpretation, environment, parameters, token and transaction, and state their hypotheses on the
raw fields of the inputs and outputs.

The token of the ordinary machine is the one the history is about; tying it to the identifier is
not stated here. Line numbers are those of `onchain/validators/checkpoint_register.ak`. -/
namespace CardanoKeri.Application.Custody.SpendRefusals

open SingularApplicationHeld
open Singular (TokenId)
open Checkpoint

variable {p : Checkpoint.Params} {env : SystemEnv} {i : Interpretation} {token : TokenId}
  {aid : AID} {w w' : CandidateWorld} {tx : Transaction w w'} {before after : Sys}
  {old out : ObservedOutput} {now : Slot} {flow : Checkpoint.Flow} {state : Checkpoint.State}

/-! ## The actions a spend realizes -/

/-- Given the actions of the ordinary machine, when each is asked whether the validator spends a
checkpoint for it, then the rotation (either bond option), the freeze, the top-up and the conviction
are spends, and the registration and the poison are not. Every constructor is named. -/
theorem spend_realized_actions_are_exactly_the_validators (sn : Seq) (op : BondOp) (payee : Addr)
    (x : Value) (refund : Addr) (pool : Value) (commitment : Commitment) :
    (Checkpoint.Action.rotate sn op payee).realizedBySpend = true ∧
    (Checkpoint.Action.freeze sn payee).realizedBySpend = true ∧
    (Checkpoint.Action.topUp x).realizedBySpend = true ∧
    (Checkpoint.Action.convict payee commitment).realizedBySpend = true ∧
    (Checkpoint.Action.register refund pool).realizedBySpend = false ∧
    Checkpoint.Action.poison.realizedBySpend = false := by
  exact ⟨rfl, rfl, rfl, rfl, rfl, rfl⟩

/-- Given the actions of the suspended machine, when each is asked whether the validator spends a
checkpoint for it, then those of the ordinary machine it spends one for, the suspension, the
settlement, the two refutations and the lift are spends, and the registration and the poison are
not. Every constructor is named. -/
theorem suspended_realized_actions_are_exactly_the_validators (sn : Seq) (op : BondOp)
    (payee : Addr) (r : Suspension.Rotation) (x : Value) (refund : Addr) (pool : Value)
    (commitment : Commitment) :
    (Suspension.SAction.base (.rotate sn op payee)).realizedBySpend = true ∧
    (Suspension.SAction.base (.freeze sn payee)).realizedBySpend = true ∧
    (Suspension.SAction.base (.topUp x)).realizedBySpend = true ∧
    (Suspension.SAction.base (.convict payee commitment)).realizedBySpend = true ∧
    (Suspension.SAction.suspend r payee).realizedBySpend = true ∧
    Suspension.SAction.settle.realizedBySpend = true ∧
    (Suspension.SAction.refute r payee).realizedBySpend = true ∧
    (Suspension.SAction.refuteEarlier r payee).realizedBySpend = true ∧
    (Suspension.SAction.lift r payee).realizedBySpend = true ∧
    (Suspension.SAction.base (.register refund pool)).realizedBySpend = false ∧
    (Suspension.SAction.base .poison).realizedBySpend = false := by
  exact ⟨rfl, rfl, rfl, rfl, rfl, rfl, rfl, rfl, rfl, rfl, rfl⟩

/-! ## The spent output is at the script (issue 779) -/

/-- Given a rotation spend of an output whose credential is no deployed checkpoint script, a key
hash among them, when its premises are asked for, then there are none
(`checkpoint_register.ak:421`). -/
theorem rotation_of_an_output_off_the_script_refused (sn : Seq) (op : BondOp) (payee : Addr)
    (off : i.deployedAt old.credential = none) :
    ¬ SpendEdge p env i token aid tx before after old out (.rotate sn op payee) now flow state := by
  intro edge
  obtain ⟨d, deployed⟩ := edge.spentDeployed rfl
  rw [off] at deployed
  cases deployed

/-- Given a rotation spend of an output with a stake credential, then there are no premises
(`checkpoint_register.ak:422`). -/
theorem rotation_of_a_staked_output_refused (sn : Seq) (op : BondOp) (payee : Addr)
    (staked : old.stakingCredential ≠ none) :
    ¬ SpendEdge p env i token aid tx before after old out (.rotate sn op payee) now flow state := by
  exact fun edge => staked (edge.spentUnstaked rfl)

/-- Given a freeze of an output off the script, then there are no premises
(`checkpoint_register.ak:562`). -/
theorem freeze_of_an_output_off_the_script_refused (sn : Seq) (hunter : Addr)
    (off : i.deployedAt old.credential = none) :
    ¬ SpendEdge p env i token aid tx before after old out (.freeze sn hunter) now flow state := by
  intro edge
  obtain ⟨d, deployed⟩ := edge.spentDeployed rfl
  rw [off] at deployed
  cases deployed

/-- Given a freeze of a staked output, then there are no premises
(`checkpoint_register.ak:563`). -/
theorem freeze_of_a_staked_output_refused (sn : Seq) (hunter : Addr)
    (staked : old.stakingCredential ≠ none) :
    ¬ SpendEdge p env i token aid tx before after old out (.freeze sn hunter) now flow state := by
  exact fun edge => staked (edge.spentUnstaked rfl)

/-- Given a conviction of an output off the script, then there are no premises
(`checkpoint_register.ak:637`). -/
theorem conviction_of_an_output_off_the_script_refused (convictor : Addr) (commitment : Commitment)
    (off : i.deployedAt old.credential = none) :
    ¬ SpendEdge p env i token aid tx before after old out (.convict convictor commitment) now flow
      state := by
  intro edge
  obtain ⟨d, deployed⟩ := edge.spentDeployed rfl
  rw [off] at deployed
  cases deployed

/-- Given a conviction of a staked output, then there are no premises
(`checkpoint_register.ak:638`). -/
theorem conviction_of_a_staked_output_refused (convictor : Addr) (commitment : Commitment)
    (staked : old.stakingCredential ≠ none) :
    ¬ SpendEdge p env i token aid tx before after old out (.convict convictor commitment) now flow
      state := by
  exact fun edge => staked (edge.spentUnstaked rfl)

/-- Given a top-up of an output off the script, then there are no premises
(`checkpoint_register.ak:859`). -/
theorem topUp_of_an_output_off_the_script_refused (amount : Value)
    (off : i.deployedAt old.credential = none) :
    ¬ SpendEdge p env i token aid tx before after old out (.topUp amount) now flow state := by
  intro edge
  obtain ⟨d, deployed⟩ := edge.spentDeployed rfl
  rw [off] at deployed
  cases deployed

/-- Given a top-up of a staked output, then there are no premises
(`checkpoint_register.ak:860`). -/
theorem topUp_of_a_staked_output_refused (amount : Value) (staked : old.stakingCredential ≠ none) :
    ¬ SpendEdge p env i token aid tx before after old out (.topUp amount) now flow state := by
  exact fun edge => staked (edge.spentUnstaked rfl)

/-- The advances of the suspended machine: the rotation of an ordinary or a claimed checkpoint, the
refutation by the claimed rotation, the refutation by an earlier one and the lift
(`validate_advance`). -/
def IsAdvance (action : Suspension.SAction) : Prop :=
  (∃ sn op payee, action = .base (.rotate sn op payee)) ∨
  (∃ r payee, action = .refute r payee) ∨
  (∃ r payee, action = .refuteEarlier r payee) ∨
  (∃ r payee, action = .lift r payee)

/-- Closes the guard of a premise for an advance: the guard is computed for each of the four actions,
so a premise whose guard leaves one of them out fails here. -/
local macro "advancing " advance:ident : tactic =>
  `(tactic| (rcases $advance:ident with ⟨_, _, _, a⟩ | ⟨_, _, a⟩ | ⟨_, _, a⟩ | ⟨_, _, a⟩ <;>
    rw [a] <;> rfl))

/-- What a transaction creates is one of its outputs. -/
private theorem created_is_an_output {tx : Transaction w w'} {x : ObservedOutput}
    (created : tx.creates x) : x ∈ tx.observation.outputs :=
  List.mem_of_getElem? created.1

private theorem mem_scriptOutputs {o : Observation} {script : Nat} {x : ObservedOutput} :
    x ∈ scriptOutputs o script ↔
      x ∈ o.outputs ∧ x.credential = script ∧ x.stakingCredential = none := by
  simp [scriptOutputs]

/-- Given an advance of the suspended machine whose spent output is off the script, then there is no
such step (`checkpoint_register.ak:421`). -/
theorem suspended_advance_of_an_output_off_the_script_refused (s : CarriedSuspension i tx)
    (advance : IsAdvance s.action) (off : i.deployedAt s.old.credential = none) : False := by
  have deployed := s.spentDeployed (by advancing advance)
  rw [off] at deployed
  cases deployed

/-- Given an advance of the suspended machine whose spent output is staked, then there is no such
step (`checkpoint_register.ak:422`). -/
theorem suspended_advance_of_a_staked_output_refused (s : CarriedSuspension i tx)
    (advance : IsAdvance s.action) (staked : s.old.stakingCredential ≠ none) : False := by
  exact staked (s.spentUnstaked (by advancing advance))

/-- Given a freeze carried by the suspended machine whose spent output is off the script, then
there is no such step (`checkpoint_register.ak:562`). -/
theorem suspended_freeze_of_an_output_off_the_script_refused (s : CarriedSuspension i tx)
    (sn : Seq) (hunter : Addr) (action : s.action = .base (.freeze sn hunter))
    (off : i.deployedAt s.old.credential = none) : False := by
  have deployed := s.spentDeployed (by rw [action]; rfl)
  rw [off] at deployed
  cases deployed

/-- Given such a freeze whose spent output is staked, then there is no such step
(`checkpoint_register.ak:563`). -/
theorem suspended_freeze_of_a_staked_output_refused (s : CarriedSuspension i tx) (sn : Seq)
    (hunter : Addr) (action : s.action = .base (.freeze sn hunter))
    (staked : s.old.stakingCredential ≠ none) : False := by
  exact staked (s.spentUnstaked (by rw [action]; rfl))

/-- Given a conviction carried by the suspended machine whose spent output is off the script, then
there is no such step (`checkpoint_register.ak:637`). -/
theorem suspended_conviction_of_an_output_off_the_script_refused (s : CarriedSuspension i tx)
    (convictor : Addr) (commitment : Commitment)
    (action : s.action = .base (.convict convictor commitment))
    (off : i.deployedAt s.old.credential = none) : False := by
  have deployed := s.spentDeployed (by rw [action]; rfl)
  rw [off] at deployed
  cases deployed

/-- Given such a conviction whose spent output is staked, then there is no such step
(`checkpoint_register.ak:638`). -/
theorem suspended_conviction_of_a_staked_output_refused (s : CarriedSuspension i tx)
    (convictor : Addr) (commitment : Commitment)
    (action : s.action = .base (.convict convictor commitment))
    (staked : s.old.stakingCredential ≠ none) : False := by
  exact staked (s.spentUnstaked (by rw [action]; rfl))

/-- Given a suspension whose spent output is off the script, then there is no such step
(`checkpoint_register.ak:762`). -/
theorem suspension_of_an_output_off_the_script_refused (s : CarriedSuspension i tx)
    (r : Suspension.Rotation) (suspender : Addr) (action : s.action = .suspend r suspender)
    (off : i.deployedAt s.old.credential = none) : False := by
  have deployed := s.spentDeployed (by rw [action]; rfl)
  rw [off] at deployed
  cases deployed

/-- Given a suspension of a staked output, then there is no such step
(`checkpoint_register.ak:763`). -/
theorem suspension_of_a_staked_output_refused (s : CarriedSuspension i tx)
    (r : Suspension.Rotation) (suspender : Addr) (action : s.action = .suspend r suspender)
    (staked : s.old.stakingCredential ≠ none) : False := by
  exact staked (s.spentUnstaked (by rw [action]; rfl))

/-- Given a settlement whose spent output is off the script, then there is no such step
(`checkpoint_register.ak:809`). -/
theorem settlement_of_an_output_off_the_script_refused (s : CarriedSuspension i tx)
    (action : s.action = .settle) (off : i.deployedAt s.old.credential = none) : False := by
  have deployed := s.spentDeployed (by rw [action]; rfl)
  rw [off] at deployed
  cases deployed

/-- Given a settlement of a staked output, then there is no such step
(`checkpoint_register.ak:810`). -/
theorem settlement_of_a_staked_output_refused (s : CarriedSuspension i tx)
    (action : s.action = .settle) (staked : s.old.stakingCredential ≠ none) : False := by
  exact staked (s.spentUnstaked (by rw [action]; rfl))

/-- Given a top-up carried by the suspended machine whose spent output is off the script, then
there is no such step (`checkpoint_register.ak:859`). -/
theorem suspended_topUp_of_an_output_off_the_script_refused (s : CarriedSuspension i tx)
    (amount : Value) (action : s.action = .base (.topUp amount))
    (off : i.deployedAt s.old.credential = none) : False := by
  have deployed := s.spentDeployed (by rw [action]; rfl)
  rw [off] at deployed
  cases deployed

/-- Given such a top-up of a staked output, then there is no such step
(`checkpoint_register.ak:860`). -/
theorem suspended_topUp_of_a_staked_output_refused (s : CarriedSuspension i tx) (amount : Value)
    (action : s.action = .base (.topUp amount)) (staked : s.old.stakingCredential ≠ none) :
    False := by
  exact staked (s.spentUnstaked (by rw [action]; rfl))

/-- Given a step of the suspended machine the validator spends a checkpoint for, when the deployment
of its spent script is read, then the registry, its terms and the parameters the step runs under are
that deployment's (`checkpoint_register.ak:140-143`). -/
theorem realized_step_runs_under_its_deployment (s : CarriedSuspension i tx)
    (realized : IsAdvance s.action ∨ (∃ sn who, s.action = .base (.freeze sn who)) ∨
      (∃ amount, s.action = .base (.topUp amount)) ∨
      (∃ who commitment, s.action = .base (.convict who commitment)) ∨
      (∃ r who, s.action = .suspend r who) ∨ s.action = .settle) :
    ∃ d, i.deployedAt s.old.credential = some d ∧
      d.registry = s.registry ∧ d.rp = s.rp ∧ d.p = s.p := by
  rcases realized with advance | ⟨_, _, action⟩ | ⟨_, action⟩ | ⟨_, _, action⟩ | ⟨_, _, action⟩ |
    action
  · exact ⟨⟨s.registry, s.rp, s.p⟩, s.spentDeployed (by advancing advance), rfl, rfl, rfl⟩
  all_goals exact ⟨⟨s.registry, s.rp, s.p⟩, s.spentDeployed (by rw [action]; rfl), rfl, rfl, rfl⟩

/-- Given a freeze, a top-up, a conviction, a suspension or a settlement carried by the suspended
machine, when its token is read, then it is the identifier's active token, as an advance's is
(`advance_token_is_the_identifiers`). -/
theorem realized_token_is_the_identifiers (s : CarriedSuspension i tx)
    (realized : (∃ sn who, s.action = .base (.freeze sn who)) ∨
      (∃ amount, s.action = .base (.topUp amount)) ∨
      (∃ who commitment, s.action = .base (.convict who commitment)) ∨
      (∃ r who, s.action = .suspend r who) ∨ s.action = .settle) :
    s.token = activeAsset i.hash i.code s.registry (i.keyOf s.aid) := by
  rcases realized with ⟨_, _, action⟩ | ⟨_, action⟩ | ⟨_, _, action⟩ | ⟨_, _, action⟩ | action
  all_goals exact (s.tokenNamed (by rw [action]; rfl)).1

/-! ## The successor is at the script (issue 775) -/

/-- The output records the state for the identifier: the datum facts the observer reads for an
ordinary or convicted checkpoint, those the suspended machine's reader reads for a claimed or
suspended one. -/
def Records (i : Interpretation) (aid : AID) (x : ObservedOutput) : Suspension.SState → Prop
  | .base state => checkpointDatum i x = some ⟨aid, state.datumFacts⟩
  | state => ∃ raw, x.datum = OutputDatum.application raw ∧
      i.decodeRecorded raw = some (aid, CheckpointSuspensionDatum.datumFacts state)

/-- A successor in the state reached holds the token and records that state. -/
private theorem carried_state_is_recorded {i : Interpretation} {token : TokenId} {aid : AID}
    {x : ObservedOutput} {state : Suspension.SState} (carries : CarriesState i token aid x state) :
    0 < quantity x token ∧ Records i aid x state := by
  cases state with
  | base state => exact ⟨by rw [carries.1]; exact Nat.one_pos, carries.2⟩
  | checkpointClaimed => exact ⟨by rw [carries.1]; exact Nat.one_pos, carries.2⟩
  | checkpointSuspended => exact ⟨by rw [carries.1]; exact Nat.one_pos, carries.2⟩

/-- Given a suspension no output of which both holds the token and records the claim, then there is
no such step: the successor records the state reached (`checkpoint_register.ak:771`). -/
theorem suspension_successor_recording_another_state_refused (s : CarriedSuspension i tx)
    (r : Suspension.Rotation) (suspender : Addr) (action : s.action = .suspend r suspender)
    (other : ∀ x ∈ tx.observation.outputs, 0 < quantity x s.token → ¬ Records i s.aid x s.after) :
    False := by
  obtain ⟨out, created, carries, -⟩ := s.successor (by rw [action]; rfl)
  have unrecorded := other out (created_is_an_output created)
  generalize s.after = state at carries unrecorded
  cases state <;> exact unrecorded (by rw [carries.1]; exact Nat.one_pos) carries.2

/-- Given such a settlement, then there is no such step (`checkpoint_register.ak:821`). -/
theorem settlement_successor_recording_another_state_refused (s : CarriedSuspension i tx)
    (action : s.action = .settle)
    (other : ∀ x ∈ tx.observation.outputs, 0 < quantity x s.token → ¬ Records i s.aid x s.after) :
    False := by
  obtain ⟨out, created, carries, -⟩ := s.successor (by rw [action]; rfl)
  have unrecorded := other out (created_is_an_output created)
  generalize s.after = state at carries unrecorded
  cases state <;> exact unrecorded (by rw [carries.1]; exact Nat.one_pos) carries.2

/-- Given a freeze whose successor is at another credential or has a stake credential, then there
are no premises (`checkpoint_register.ak:602`). -/
theorem freeze_successor_off_the_script_refused (sn : Seq) (hunter : Addr)
    (off : out.credential ≠ old.credential ∨ out.stakingCredential ≠ none) :
    ¬ SpendEdge p env i token aid tx before after old out (.freeze sn hunter) now flow state := by
  intro edge
  have placed := edge.atScript rfl (fun _ h => by cases h)
  rcases off with elsewhere | staked
  · exact elsewhere placed.1
  · exact staked placed.2

/-- Given a conviction whose successor is at another credential or has a stake credential, then
there are no premises (`checkpoint_register.ak:659`). -/
theorem conviction_successor_off_the_script_refused (convictor : Addr) (commitment : Commitment)
    (off : out.credential ≠ old.credential ∨ out.stakingCredential ≠ none) :
    ¬ SpendEdge p env i token aid tx before after old out (.convict convictor commitment) now flow
      state := by
  intro edge
  have placed := edge.atScript rfl (fun _ h => by cases h)
  rcases off with elsewhere | staked
  · exact elsewhere placed.1
  · exact staked placed.2

/-- Given a freeze carried by the suspended machine every output of which that holds the token and
records the state reached is at another credential or has a stake credential, then there is no such
step (`checkpoint_register.ak:602`). -/
theorem suspended_freeze_successor_off_the_script_refused (s : CarriedSuspension i tx) (sn : Seq) (hunter : Addr)
    (action : s.action = .base (.freeze sn hunter))
    (off : ∀ x ∈ tx.observation.outputs, 0 < quantity x s.token → Records i s.aid x s.after →
      x.credential ≠ s.old.credential ∨ x.stakingCredential ≠ none) : False := by
  obtain ⟨out, created, carries, -, placed, -⟩ := s.successor (by rw [action]; rfl)
  have recorded := carried_state_is_recorded carries
  have atScript := placed (fun _ h => by rw [action] at h; cases h)
  try rw [action] at atScript
  rcases off out (created_is_an_output created) recorded.1 recorded.2 with elsewhere | staked
  · exact elsewhere atScript.1
  · exact staked atScript.2

/-- Given such a conviction, then there is no such step (`checkpoint_register.ak:659`). -/
theorem suspended_conviction_successor_off_the_script_refused (s : CarriedSuspension i tx)
    (convictor : Addr) (commitment : Commitment)
    (action : s.action = .base (.convict convictor commitment))
    (off : ∀ x ∈ tx.observation.outputs, 0 < quantity x s.token → Records i s.aid x s.after →
      x.credential ≠ s.old.credential ∨ x.stakingCredential ≠ none) : False := by
  obtain ⟨out, created, carries, -, placed, -⟩ := s.successor (by rw [action]; rfl)
  have recorded := carried_state_is_recorded carries
  have atScript := placed (fun _ h => by rw [action] at h; cases h)
  try rw [action] at atScript
  rcases off out (created_is_an_output created) recorded.1 recorded.2 with elsewhere | staked
  · exact elsewhere atScript.1
  · exact staked atScript.2

/-- Given such a suspension, then there is no such step (`checkpoint_register.ak:771`). -/
theorem suspension_successor_off_the_script_refused (s : CarriedSuspension i tx)
    (r : Suspension.Rotation) (suspender : Addr)
    (action : s.action = .suspend r suspender)
    (off : ∀ x ∈ tx.observation.outputs, 0 < quantity x s.token → Records i s.aid x s.after →
      x.credential ≠ s.old.credential ∨ x.stakingCredential ≠ none) : False := by
  obtain ⟨out, created, carries, -, placed, -⟩ := s.successor (by rw [action]; rfl)
  have recorded := carried_state_is_recorded carries
  have atScript := placed (fun _ h => by rw [action] at h; cases h)
  try rw [action] at atScript
  rcases off out (created_is_an_output created) recorded.1 recorded.2 with elsewhere | staked
  · exact elsewhere atScript.1
  · exact staked atScript.2

/-- Given such a settlement, then there is no such step (`checkpoint_register.ak:821`). -/
theorem settlement_successor_off_the_script_refused (s : CarriedSuspension i tx)
    (action : s.action = .settle)
    (off : ∀ x ∈ tx.observation.outputs, 0 < quantity x s.token → Records i s.aid x s.after →
      x.credential ≠ s.old.credential ∨ x.stakingCredential ≠ none) : False := by
  obtain ⟨out, created, carries, -, placed, -⟩ := s.successor (by rw [action]; rfl)
  have recorded := carried_state_is_recorded carries
  have atScript := placed (fun _ h => by rw [action] at h; cases h)
  try rw [action] at atScript
  rcases off out (created_is_an_output created) recorded.1 recorded.2 with elsewhere | staked
  · exact elsewhere atScript.1
  · exact staked atScript.2

/-! ## The successor holds exactly (issue 776) -/

/-- Given a freeze whose successor holds other than the lovelace of the frozen state at the terms of
the registration and the token alone, then there are no premises (`checkpoint_register.ak:604`). -/
theorem freeze_successor_value_refused (sn : Seq) (hunter : Addr)
    (wrong : ∀ origin, before.origins aid = some origin →
      out.lovelace ≠ state.heldValue p origin.parameters ∨ exactAssets out [(token, 1)] = false) :
    ¬ SpendEdge p env i token aid tx before after old out (.freeze sn hunter) now flow state := by
  intro edge
  obtain ⟨origin, read, holds⟩ := edge.holdsState rfl
  rcases wrong origin read with lovelace | assets
  · exact lovelace holds.1
  · rw [holds.2] at assets
    cases assets

/-- Given a conviction whose convicted output holds other than the minimum ADA and the token alone,
then there are no premises (`checkpoint_register.ak:661`). -/
theorem conviction_successor_value_refused (convictor : Addr) (commitment : Commitment)
    (wrong : ∀ origin, before.origins aid = some origin →
      out.lovelace ≠ origin.parameters.Mc ∨ exactAssets out [(token, 1)] = false) :
    ¬ SpendEdge p env i token aid tx before after old out (.convict convictor commitment) now flow
      state := by
  intro edge
  obtain ⟨origin, read, holds⟩ := edge.holdsState rfl
  rcases wrong origin read with lovelace | assets
  · apply lovelace
    have executed := edge.executed
    generalize before.states aid = source at executed
    cases executed
    exact holds.1.trans (by simp [State.heldValue, State.hasOutput, State.heldAmounts,
      State.dregHeld, State.bHeld, State.poolHeld])
  · rw [holds.2] at assets
    cases assets

/-- Given a top-up whose successor holds other than the lovelace of the topped-up state and the
token alone, then there are no premises (`checkpoint_register.ak:919`). -/
theorem topUp_successor_value_refused (amount : Value)
    (wrong : ∀ origin, before.origins aid = some origin →
      out.lovelace ≠ state.heldValue p origin.parameters ∨ exactAssets out [(token, 1)] = false) :
    ¬ SpendEdge p env i token aid tx before after old out (.topUp amount) now flow state := by
  intro edge
  obtain ⟨origin, read, holds⟩ := edge.holdsState rfl
  rcases wrong origin read with lovelace | assets
  · exact lovelace holds.1
  · rw [holds.2] at assets
    cases assets

/-- Given a freeze carried by the suspended machine every output of which that holds the token and
records the state reached holds other than the minimum ADA and what that state holds, or holds another
asset, then there is no such step (`checkpoint_register.ak:604`). -/
theorem suspended_freeze_successor_value_refused (s : CarriedSuspension i tx) (sn : Seq)
    (hunter : Addr)
    (action : s.action = .base (.freeze sn hunter))
    (wrong : ∀ x ∈ tx.observation.outputs, 0 < quantity x s.token → Records i s.aid x s.after →
      x.lovelace ≠ s.rp.Mc + s.after.held s.p ∨ exactAssets x [(s.token, 1)] = false) : False := by
  obtain ⟨out, created, carries, -, -, value, -⟩ := s.successor (by rw [action]; rfl)
  have recorded := carried_state_is_recorded carries
  rw [action] at value
  rcases wrong out (created_is_an_output created) recorded.1 recorded.2 with lovelace | assets
  · exact lovelace value.1
  · rw [value.2] at assets
    cases assets

/-- Given such a conviction, then there is no such step (`checkpoint_register.ak:661`). -/
theorem suspended_conviction_successor_value_refused (s : CarriedSuspension i tx)
    (convictor : Addr) (commitment : Commitment)
    (action : s.action = .base (.convict convictor commitment))
    (wrong : ∀ x ∈ tx.observation.outputs, 0 < quantity x s.token → Records i s.aid x s.after →
      x.lovelace ≠ s.rp.Mc + s.after.held s.p ∨ exactAssets x [(s.token, 1)] = false) : False := by
  obtain ⟨out, created, carries, -, -, value, -⟩ := s.successor (by rw [action]; rfl)
  have recorded := carried_state_is_recorded carries
  rw [action] at value
  rcases wrong out (created_is_an_output created) recorded.1 recorded.2 with lovelace | assets
  · exact lovelace value.1
  · rw [value.2] at assets
    cases assets

/-- Given such a top-up, then there is no such step (`checkpoint_register.ak:919`). -/
theorem suspended_topUp_successor_value_refused (s : CarriedSuspension i tx) (amount : Value)
    (action : s.action = .base (.topUp amount))
    (wrong : ∀ x ∈ tx.observation.outputs, 0 < quantity x s.token → Records i s.aid x s.after →
      x.lovelace ≠ s.rp.Mc + s.after.held s.p ∨ exactAssets x [(s.token, 1)] = false) : False := by
  obtain ⟨out, created, carries, -, -, value, -⟩ := s.successor (by rw [action]; rfl)
  have recorded := carried_state_is_recorded carries
  rw [action] at value
  rcases wrong out (created_is_an_output created) recorded.1 recorded.2 with lovelace | assets
  · exact lovelace value.1
  · rw [value.2] at assets
    cases assets

/-- Given a suspension every output of which that holds the token and records the claim holds other
than the spent lovelace and the stake, or holds another asset, then there is no such step
(`checkpoint_register.ak:787`). -/
theorem suspension_successor_value_refused (s : CarriedSuspension i tx)
    (r : Suspension.Rotation) (suspender : Addr)
    (action : s.action = .suspend r suspender)
    (wrong : ∀ x ∈ tx.observation.outputs, 0 < quantity x s.token → Records i s.aid x s.after →
      x.lovelace ≠ s.old.lovelace + s.p.stake ∨ exactAssets x [(s.token, 1)] = false) : False := by
  obtain ⟨out, created, carries, -, -, value, -⟩ := s.successor (by rw [action]; rfl)
  have recorded := carried_state_is_recorded carries
  rw [action] at value
  rcases wrong out (created_is_an_output created) recorded.1 recorded.2 with lovelace | assets
  · exact lovelace value.1
  · rw [value.2] at assets
    cases assets

/-- Given a settlement every output of which that holds the token and records the suspended state holds
other than the spent lovelace less the freeze bond and the claim's stake, or holds another asset, then
there is no such step (`checkpoint_register.ak:828`). -/
theorem settlement_successor_value_refused (s : CarriedSuspension i tx)
    (action : s.action = .settle)
    (wrong : ∀ x ∈ tx.observation.outputs, 0 < quantity x s.token → Records i s.aid x s.after →
      x.lovelace + s.p.base.B + s.before.stakeHeld ≠ s.old.lovelace ∨
        exactAssets x [(s.token, 1)] = false) : False := by
  obtain ⟨out, created, carries, -, -, value, -⟩ := s.successor (by rw [action]; rfl)
  have recorded := carried_state_is_recorded carries
  rw [action] at value
  rcases wrong out (created_is_an_output created) recorded.1 recorded.2 with lovelace | assets
  · exact lovelace value.1
  · rw [value.2] at assets
    cases assets

/-! ## No identifier token is minted or burned (issue 781) -/

/-- Given a rotation whose transaction mints or burns the token, then there are no premises
(`checkpoint_register.ak:493`). -/
theorem rotation_minting_the_token_refused (sn : Seq) (op : BondOp) (payee : Addr)
    (minted : Assets.mintQty tx.observation.assets token ≠ 0) :
    ¬ SpendEdge p env i token aid tx before after old out (.rotate sn op payee) now flow state := by
  exact fun edge => minted (edge.noMint rfl)

/-- Given such a freeze, then there are no premises (`checkpoint_register.ak:589`). -/
theorem freeze_minting_the_token_refused (sn : Seq) (hunter : Addr)
    (minted : Assets.mintQty tx.observation.assets token ≠ 0) :
    ¬ SpendEdge p env i token aid tx before after old out (.freeze sn hunter) now flow state := by
  exact fun edge => minted (edge.noMint rfl)

/-- Given such a conviction, then there are no premises (`checkpoint_register.ak:651`). -/
theorem conviction_minting_the_token_refused (convictor : Addr) (commitment : Commitment)
    (minted : Assets.mintQty tx.observation.assets token ≠ 0) :
    ¬ SpendEdge p env i token aid tx before after old out (.convict convictor commitment) now flow
      state := by
  exact fun edge => minted (edge.noMint rfl)

/-- Given such a top-up, then there are no premises (`checkpoint_register.ak:886`). -/
theorem topUp_minting_the_token_refused (amount : Value)
    (minted : Assets.mintQty tx.observation.assets token ≠ 0) :
    ¬ SpendEdge p env i token aid tx before after old out (.topUp amount) now flow state := by
  exact fun edge => minted (edge.noMint rfl)

/-- Given an advance of the suspended machine whose transaction mints or burns the identifier's
token, then there is no such step (`checkpoint_register.ak:493`). -/
theorem suspended_advance_minting_the_token_refused (s : CarriedSuspension i tx)
    (advance : IsAdvance s.action) (minted : Assets.mintQty tx.observation.assets s.token ≠ 0) :
    False := by
  exact minted (s.noMint (by advancing advance))

/-- Given such a freeze, then there is no such step (`checkpoint_register.ak:589`). -/
theorem suspended_freeze_minting_the_token_refused (s : CarriedSuspension i tx) (sn : Seq)
    (hunter : Addr) (action : s.action = .base (.freeze sn hunter))
    (minted : Assets.mintQty tx.observation.assets s.token ≠ 0) : False := by
  exact minted (s.noMint (by rw [action]; rfl))

/-- Given such a conviction, then there is no such step (`checkpoint_register.ak:651`). -/
theorem suspended_conviction_minting_the_token_refused (s : CarriedSuspension i tx)
    (convictor : Addr) (commitment : Commitment)
    (action : s.action = .base (.convict convictor commitment))
    (minted : Assets.mintQty tx.observation.assets s.token ≠ 0) : False := by
  exact minted (s.noMint (by rw [action]; rfl))

/-- Given such a suspension, then there is no such step (`checkpoint_register.ak:769`). -/
theorem suspension_minting_the_token_refused (s : CarriedSuspension i tx)
    (r : Suspension.Rotation) (suspender : Addr) (action : s.action = .suspend r suspender)
    (minted : Assets.mintQty tx.observation.assets s.token ≠ 0) : False := by
  exact minted (s.noMint (by rw [action]; rfl))

/-- Given such a settlement, then there is no such step (`checkpoint_register.ak:817`). -/
theorem settlement_minting_the_token_refused (s : CarriedSuspension i tx)
    (action : s.action = .settle) (minted : Assets.mintQty tx.observation.assets s.token ≠ 0) :
    False := by
  exact minted (s.noMint (by rw [action]; rfl))

/-- Given such a top-up, then there is no such step (`checkpoint_register.ak:886`). -/
theorem suspended_topUp_minting_the_token_refused (s : CarriedSuspension i tx) (amount : Value)
    (action : s.action = .base (.topUp amount))
    (minted : Assets.mintQty tx.observation.assets s.token ≠ 0) : False := by
  exact minted (s.noMint (by rw [action]; rfl))

/-! ## One token holder, one script input, one script output (issue 782) -/

/-- The successor of the example top-up: 16 lovelace and the token at the checkpoint script. -/
def toppedUpSuccessor (token : TokenId) : ObservedOutput :=
  ⟨⟨103, 0⟩, 111, 16, .application 780, [(token, 1)], none⟩

/-- A second output of 8 at the checkpoint script, where the change should not go. -/
def changeAtTheScript : ObservedOutput := ⟨⟨103, 1⟩, 111, 8, .empty, [], none⟩

/-- Given the top-up of the registered checkpoint of the example that creates its successor and a
second output of 8 at the script, then there are no premises (`checkpoint_register.ak:907`). -/
theorem topUp_sending_its_change_to_the_script_refused
    (outputs : tx.observation.outputs = [toppedUpSuccessor token, changeAtTheScript]) :
    ¬ SpendEdge p env i token aid tx before after (RotationRefusals.spent token)
      (toppedUpSuccessor token) (.topUp 2) now flow state := by
  intro edge
  have sole := edge.scriptOutput 2 rfl
  simp [scriptOutputs, outputs, toppedUpSuccessor, changeAtTheScript, RotationRefusals.spent] at sole

/-- Given a conviction whose transaction has an output holding the token other than the successor,
then there are no premises (`checkpoint_register.ak:653`). -/
theorem conviction_with_two_token_holders_refused (convictor : Addr) (commitment : Commitment)
    (second : ∃ x ∈ tx.observation.outputs, x ≠ out ∧ 0 < quantity x token) :
    ¬ SpendEdge p env i token aid tx before after old out (.convict convictor commitment) now flow
      state := by
  intro edge
  have sole := edge.tokenHolder _ _ rfl
  obtain ⟨x, member, other, holds⟩ := second
  have holder : x ∈ tokenHolders tx.observation token :=
    List.mem_filter.mpr ⟨member, by simpa using holds⟩
  rw [sole] at holder
  exact other (List.mem_singleton.mp holder)

/-- Given a top-up whose transaction also spends another output of the script, staked or not, then
there are no premises (`checkpoint_register.ak:887`). -/
theorem topUp_spending_two_script_inputs_refused (amount : Value)
    (second : ∃ x ∈ tx.observation.inputs, x ≠ old ∧ x.credential = old.credential) :
    ¬ SpendEdge p env i token aid tx before after old out (.topUp amount) now flow state := by
  intro edge
  have sole := edge.scriptInput _ rfl
  obtain ⟨x, member, other, script⟩ := second
  have spent : x ∈ scriptInputs tx.observation old.credential :=
    List.mem_filter.mpr ⟨member, by simpa using script⟩
  rw [sole] at spent
  exact other (List.mem_singleton.mp spent)

/-- Given a top-up that creates no output at the script with no stake credential, then there are no
premises (`checkpoint_register.ak:907`). -/
theorem topUp_with_no_script_output_refused (amount : Value)
    (none_ : ∀ x ∈ tx.observation.outputs,
      x.credential ≠ old.credential ∨ x.stakingCredential ≠ none) :
    ¬ SpendEdge p env i token aid tx before after old out (.topUp amount) now flow state := by
  intro edge
  have sole := edge.scriptOutput _ rfl
  have member : out ∈ scriptOutputs tx.observation old.credential := by
    rw [sole]
    exact List.mem_singleton.mpr rfl
  have at_ := mem_scriptOutputs.mp member
  rcases none_ out at_.1 with elsewhere | staked
  · exact elsewhere at_.2.1
  · exact staked at_.2.2

/-- Given a top-up that creates a second output at the script with no stake credential, then there
are no premises (`checkpoint_register.ak:907`). -/
theorem topUp_with_two_script_outputs_refused (amount : Value)
    (second : ∃ x ∈ tx.observation.outputs,
      x ≠ out ∧ x.credential = old.credential ∧ x.stakingCredential = none) :
    ¬ SpendEdge p env i token aid tx before after old out (.topUp amount) now flow state := by
  intro edge
  have sole := edge.scriptOutput _ rfl
  obtain ⟨x, member, other, script, unstaked⟩ := second
  have created : x ∈ scriptOutputs tx.observation old.credential :=
    mem_scriptOutputs.mpr ⟨member, script, unstaked⟩
  rw [sole] at created
  exact other (List.mem_singleton.mp created)

/-- Given a conviction carried by the suspended machine two outputs of which hold the token, then
there is no such step (`checkpoint_register.ak:653`). -/
theorem suspended_conviction_with_two_token_holders_refused (s : CarriedSuspension i tx)
    (convictor : Addr) (commitment : Commitment)
    (action : s.action = .base (.convict convictor commitment))
    (two : ∃ x ∈ tx.observation.outputs, ∃ y ∈ tx.observation.outputs,
      x ≠ y ∧ 0 < quantity x s.token ∧ 0 < quantity y s.token) : False := by
  obtain ⟨out, -, -, -, -, -, sole, -⟩ := s.successor (by rw [action]; rfl)
  have only := sole _ _ action
  obtain ⟨x, xMember, y, yMember, differ, xHolds, yHolds⟩ := two
  have holder : ∀ z ∈ tx.observation.outputs, 0 < quantity z s.token → z = out := by
    intro z member holds
    have : z ∈ tokenHolders tx.observation s.token :=
      List.mem_filter.mpr ⟨member, by simpa using holds⟩
    rw [only] at this
    exact List.mem_singleton.mp this
  exact differ ((holder x xMember xHolds).trans (holder y yMember yHolds).symm)

/-- Given a top-up carried by the suspended machine that also spends another output of the script,
then there is no such step (`checkpoint_register.ak:887`). -/
theorem suspended_topUp_spending_two_script_inputs_refused (s : CarriedSuspension i tx)
    (amount : Value) (action : s.action = .base (.topUp amount))
    (second : ∃ x ∈ tx.observation.inputs, x ≠ s.old ∧ x.credential = s.old.credential) :
    False := by
  have sole := s.scriptInput _ action
  obtain ⟨x, member, other, script⟩ := second
  have spent : x ∈ scriptInputs tx.observation s.old.credential :=
    List.mem_filter.mpr ⟨member, by simpa using script⟩
  rw [sole] at spent
  exact other (List.mem_singleton.mp spent)

/-- Given such a top-up, then there is no such step: it creates no output at the script for the
checkpoint (`checkpoint_register.ak:907`). -/
theorem suspended_topUp_with_no_script_output_refused (s : CarriedSuspension i tx) (amount : Value)
    (action : s.action = .base (.topUp amount))
    (off : ∀ x ∈ tx.observation.outputs, 0 < quantity x s.token → Records i s.aid x s.after →
      x.credential ≠ s.old.credential ∨ x.stakingCredential ≠ none) : False := by
  obtain ⟨out, created, carries, -, -, -, -, sole⟩ := s.successor (by rw [action]; rfl)
  have recorded := carried_state_is_recorded carries
  have member : out ∈ scriptOutputs tx.observation s.old.credential := by
    rw [sole _ action]
    exact List.mem_singleton.mpr rfl
  have at_ := mem_scriptOutputs.mp member
  rcases off out (created_is_an_output created) recorded.1 recorded.2 with elsewhere | staked
  · exact elsewhere at_.2.1
  · exact staked at_.2.2

/-- Given such a top-up that creates two outputs at the script, then there is no such step
(`checkpoint_register.ak:907`). -/
theorem suspended_topUp_with_two_script_outputs_refused (s : CarriedSuspension i tx)
    (amount : Value) (action : s.action = .base (.topUp amount))
    (two : ∃ x ∈ tx.observation.outputs, ∃ y ∈ tx.observation.outputs, x ≠ y ∧
      x.credential = s.old.credential ∧ x.stakingCredential = none ∧
      y.credential = s.old.credential ∧ y.stakingCredential = none) : False := by
  obtain ⟨out, -, -, -, -, -, -, sole⟩ := s.successor (by rw [action]; rfl)
  have only := sole _ action
  obtain ⟨x, xMember, y, yMember, differ, xScript, xUnstaked, yScript, yUnstaked⟩ := two
  have one : ∀ z ∈ tx.observation.outputs, z.credential = s.old.credential →
      z.stakingCredential = none → z = out := by
    intro z member script unstaked
    have : z ∈ scriptOutputs tx.observation s.old.credential :=
      mem_scriptOutputs.mpr ⟨member, script, unstaked⟩
    rw [only] at this
    exact List.mem_singleton.mp this
  exact differ ((one x xMember xScript xUnstaked).trans (one y yMember yScript yUnstaked).symm)

/-! ## A refutation donates the treasury amount (issue 785) -/

/-- Given an advance of a claimed checkpoint, by the claimed rotation or an earlier one, whose
transaction donates to the treasury other than the treasury amount, then there is no such step
(`checkpoint_register.ak:520`). -/
theorem refutation_donating_another_amount_refused (s : CarriedSuspension i tx)
    (live : Live) (claim : Suspension.Claim) (claimed : s.before = .checkpointClaimed live claim)
    (advance : IsAdvance s.action) (other : tx.observation.donation ≠ s.p.treasuryAmount) :
    False := by
  exact other (s.donation live claim claimed (by advancing advance))

/-- Given the claimed checkpoint's own rotation, whose transaction donates to the treasury other than
the treasury amount, then there is no such step (`checkpoint_register.ak:520`). -/
theorem claimed_rotation_donating_another_amount_refused (s : CarriedSuspension i tx)
    (live : Live) (claim : Suspension.Claim) (claimed : s.before = .checkpointClaimed live claim)
    (sn : Seq) (op : BondOp) (payee : Addr) (action : s.action = .base (.rotate sn op payee))
    (other : tx.observation.donation ≠ s.p.treasuryAmount) : False := by
  exact other (s.donation live claim claimed (by rw [action]; rfl))

/-- Given the refutation of a claim by an earlier rotation, whose transaction donates to the treasury
other than the treasury amount, then there is no such step (`checkpoint_register.ak:520`). -/
theorem earlier_refutation_donating_another_amount_refused (s : CarriedSuspension i tx)
    (live : Live) (claim : Suspension.Claim) (claimed : s.before = .checkpointClaimed live claim)
    (r : Suspension.Rotation) (payee : Addr) (action : s.action = .refuteEarlier r payee)
    (other : tx.observation.donation ≠ s.p.treasuryAmount) : False := by
  exact other (s.donation live claim claimed (by rw [action]; rfl))

/-! ## The attestation names the successor output (issue 780)

The redeemer of an advance or a freeze names the index of the successor output (`successor_index`),
and the attestation the step reads is the one minted for that index
(`checkpoint_register.ak:286-301`). The settlement and the suspension name an index too and read no
attestation here. -/

/-- A read of the machine's snapshot at a slot is a read of its environment. -/
private theorem snapshot_read {e : Suspension.SEnv} {t : Slot} {kind epoch sn next read}
    (selected : (e.snapshot t).advanceReads.spend kind epoch sn next = some read) :
    e.env.advanceReads.spend kind epoch sn next = some read := by
  simp only [Suspension.SEnv.snapshot] at selected
  split at selected
  · exact selected
  · cases selected

/-- A refutation and a settlement the machine executes start from a claimed checkpoint. -/
private theorem claimed_before (s : CarriedSuspension i tx)
    (action : (∃ r who, s.action = .refute r who) ∨ (∃ r who, s.action = .refuteEarlier r who) ∨
      s.action = .settle) : ∃ live claim, s.before = .checkpointClaimed live claim := by
  have executed := s.executed
  cases before : s.before with
  | checkpointClaimed live claim => exact ⟨live, claim, rfl⟩
  | base state =>
    rw [before] at executed
    rcases action with ⟨_, _, a⟩ | ⟨_, _, a⟩ | a <;>
      (rw [a] at executed; simp [Suspension.stepFn] at executed)
  | checkpointSuspended live rotation =>
    rw [before] at executed
    rcases action with ⟨_, _, a⟩ | ⟨_, _, a⟩ | a <;>
      (rw [a] at executed; simp [Suspension.stepFn] at executed)

/-- Given two claims of one spent checkpoint that differ only in the successor output they name, when
the fixtures' policy `advancePolicy` names them, with that policy's own arithmetic name, then the two
tokens differ. This speaks of the fixtures' names only: no step is run and nothing is minted, and a
policy's name is otherwise a parameter (`FaithfulNames`). -/
theorem attestations_naming_different_outputs_differ (kind : Attestation.Change)
    (advances : kind ≠ .convict) (script : Nat) (input : Singular.OutRef) (first second : Nat)
    (other : first ≠ second) :
    Attestation.Fixtures.advancePolicy.asset (.spend (kind.naming first) script input) ≠
      Attestation.Fixtures.advancePolicy.asset (.spend (kind.naming second) script input) := by
  intro same
  have digest : Attestation.Fixtures.name (.spend (kind.naming first) script input) =
      Attestation.Fixtures.name (.spend (kind.naming second) script input) :=
    congrArg Singular.TokenId.name same
  cases kind with
  | convict => exact advances rfl
  | advance =>
    change _ + first * 2 ^ 64 = _ + second * 2 ^ 64 at digest
    omega
  | freeze =>
    change _ + first * 2 ^ 64 = _ + second * 2 ^ 64 at digest
    omega

/-- Given a rotation whose every advance attestation names another output than the successor, then
there are no premises. -/
theorem rotation_attesting_another_output_refused (sn : Seq) (op : BondOp) (payee : Addr)
    (other : ∀ epoch tip read, (env aid).advanceReads.spend .advance epoch tip sn = some read →
      read.successor ≠ out.reference.index) :
    ¬ SpendEdge p env i token aid tx before after old out (.rotate sn op payee) now flow state := by
  intro edge
  have correspondence := edge.created.2.1
  have executed := edge.executed
  generalize before.states aid = source at correspondence executed
  cases executed <;>
    (obtain ⟨_, read, selected, _, _, same⟩ := correspondence
     exact other _ _ read selected same)

/-- Given a freeze whose every freeze attestation names another output than the successor, then there
are no premises. -/
theorem freeze_attesting_another_output_refused (sn : Seq) (hunter : Addr)
    (other : ∀ epoch tip read, (env aid).advanceReads.spend .freeze epoch tip sn = some read →
      read.successor ≠ out.reference.index) :
    ¬ SpendEdge p env i token aid tx before after old out (.freeze sn hunter) now flow state := by
  intro edge
  have correspondence := edge.created.2.1
  have executed := edge.executed
  generalize before.states aid = source at correspondence executed
  cases executed <;>
    (obtain ⟨_, read, selected, _, _, same⟩ := correspondence
     exact other _ _ read selected same)

/-- Given a rotation whose every advance attestation names an index past the outputs, then there are
no premises. -/
theorem rotation_naming_no_output_refused (sn : Seq) (op : BondOp) (payee : Addr)
    (past : ∀ epoch tip read, (env aid).advanceReads.spend .advance epoch tip sn = some read →
      tx.observation.outputs.length ≤ read.successor) :
    ¬ SpendEdge p env i token aid tx before after old out (.rotate sn op payee) now flow state := by
  intro edge
  have correspondence := edge.created.2.1
  have executed := edge.executed
  generalize before.states aid = source at correspondence executed
  cases executed <;>
    (obtain ⟨_, read, selected, _, _, same⟩ := correspondence
     have absent := past _ _ read selected
     have present := (List.getElem?_eq_some_iff.mp edge.created.1.1).1
     omega)

/-- Given a freeze whose every freeze attestation names an index past the outputs, then there are no
premises. -/
theorem freeze_naming_no_output_refused (sn : Seq) (hunter : Addr)
    (past : ∀ epoch tip read, (env aid).advanceReads.spend .freeze epoch tip sn = some read →
      tx.observation.outputs.length ≤ read.successor) :
    ¬ SpendEdge p env i token aid tx before after old out (.freeze sn hunter) now flow state := by
  intro edge
  have correspondence := edge.created.2.1
  have executed := edge.executed
  generalize before.states aid = source at correspondence executed
  cases executed <;>
    (obtain ⟨_, read, selected, _, _, same⟩ := correspondence
     have absent := past _ _ read selected
     have present := (List.getElem?_eq_some_iff.mp edge.created.1.1).1
     omega)

/-- Given an advance of the suspended machine whose every advance attestation names another output
than the redeemer, then there is no such step. -/
theorem suspended_advance_attesting_another_output_refused (s : CarriedSuspension i tx)
    (advance : IsAdvance s.action)
    (other : ∀ epoch tip next read, s.e.env.advanceReads.spend .advance epoch tip next = some read →
      read.successor ≠ s.successorIndex) : False := by
  have executed := s.executed
  have asked : ∃ target op who l, s.action.attestedSpend s.before = some (.rotate target op who, l) := by
    rcases advance with ⟨_, _, _, a⟩ | ⟨_, _, a⟩ | ⟨_, _, a⟩ | ⟨_, _, a⟩ <;>
      (rw [a] at executed ⊢
       cases before : s.before with
       | base state =>
         rw [before] at executed
         cases state <;> first
           | exact ⟨_, _, _, _, rfl⟩
           | simp [Suspension.stepFn, Checkpoint.stepFn] at executed
       | checkpointClaimed live claim =>
         rw [before] at executed
         first
           | exact ⟨_, _, _, _, rfl⟩
           | simp [Suspension.stepFn] at executed
       | checkpointSuspended live rotation =>
         rw [before] at executed
         first
           | exact ⟨_, _, _, _, rfl⟩
           | simp [Suspension.stepFn] at executed)
  obtain ⟨target, op, who, l, attested⟩ := asked
  obtain ⟨_, read, selected, _, _, same⟩ := s.attested _ _ attested
  exact other _ _ _ read (snapshot_read selected) same

/-- Given a freeze of the suspended machine whose every freeze attestation names another output than
the redeemer, then there is no such step. -/
theorem suspended_freeze_attesting_another_output_refused (s : CarriedSuspension i tx) (sn : Seq)
    (hunter : Addr) (action : s.action = .base (.freeze sn hunter))
    (other : ∀ epoch tip next read, s.e.env.advanceReads.spend .freeze epoch tip next = some read →
      read.successor ≠ s.successorIndex) : False := by
  have executed := s.executed
  rw [action] at executed
  have attested : ∃ l, s.action.attestedSpend s.before = some (.freeze sn hunter, l) := by
    rw [action]
    cases before : s.before with
    | base state =>
      rw [before] at executed
      cases state <;> first
        | exact ⟨_, rfl⟩
        | simp [Suspension.stepFn, Checkpoint.stepFn] at executed
    | checkpointClaimed live claim => rw [before] at executed; simp [Suspension.stepFn] at executed
    | checkpointSuspended live rotation => rw [before] at executed; simp [Suspension.stepFn] at executed
  obtain ⟨l, attested⟩ := attested
  obtain ⟨_, read, selected, _, _, same⟩ := s.attested _ _ attested
  exact other _ _ _ read (snapshot_read selected) same

/-- Given an advance of the suspended machine whose redeemer names an index past the outputs, then
there is no such step. -/
theorem suspended_advance_naming_no_output_refused (s : CarriedSuspension i tx)
    (advance : IsAdvance s.action) (past : tx.observation.outputs.length ≤ s.successorIndex) :
    False := by
  obtain ⟨out, created, _, index, _⟩ := s.successor (by advancing advance)
  have index := index (by advancing advance)
  have present := (List.getElem?_eq_some_iff.mp created.1).1
  omega

/-- Given a freeze of the suspended machine whose redeemer names an index past the outputs, then there
is no such step. -/
theorem suspended_freeze_naming_no_output_refused (s : CarriedSuspension i tx) (sn : Seq)
    (hunter : Addr) (action : s.action = .base (.freeze sn hunter))
    (past : tx.observation.outputs.length ≤ s.successorIndex) : False := by
  obtain ⟨out, created, _, index, _⟩ := s.successor (by rw [action]; rfl)
  have index := index (by rw [action]; rfl)
  have present := (List.getElem?_eq_some_iff.mp created.1).1
  omega

/-- Given a suspension whose redeemer names an index past the outputs, then there is no such step
(`checkpoint_register.ak:770`). -/
theorem suspension_naming_no_output_refused (s : CarriedSuspension i tx) (r : Suspension.Rotation)
    (suspender : Addr) (action : s.action = .suspend r suspender)
    (past : tx.observation.outputs.length ≤ s.successorIndex) : False := by
  obtain ⟨out, created, _, index, _⟩ := s.successor (by rw [action]; rfl)
  have index := index (by rw [action]; rfl)
  have present := (List.getElem?_eq_some_iff.mp created.1).1
  omega

/-- Given a settlement whose redeemer names an index past the outputs, then there is no such step
(`checkpoint_register.ak:820`). -/
theorem settlement_naming_no_output_refused (s : CarriedSuspension i tx)
    (action : s.action = .settle) (past : tx.observation.outputs.length ≤ s.successorIndex) :
    False := by
  obtain ⟨out, created, _, index, _⟩ := s.successor (by rw [action]; rfl)
  have index := index (by rw [action]; rfl)
  have present := (List.getElem?_eq_some_iff.mp created.1).1
  omega

/-! ## The number of redeemers (issue 783)

A spend of a claimed checkpoint that pays out of the claim counts the redeemers of its transaction
(`checkpoint_register.ak:515-523`, `:678`, `:819`), so that no other spend of the same transaction
counts the same payment. Each theorem is over every number but the required one, so over one more and
one fewer. -/

/-- Given a rotation of a claimed checkpoint in a transaction that does not have three redeemers, then
there is no such step. -/
theorem claimed_rotation_with_another_number_of_redeemers_refused (s : CarriedSuspension i tx)
    (target : Seq) (op : BondOp) (who : Addr) (action : s.action = .base (.rotate target op who))
    (l : Live) (c : Suspension.Claim) (claimed : s.before = .checkpointClaimed l c)
    (other : tx.observation.redeemers ≠ 3) : False := by
  exact other (s.redeemers 3 (by rw [action, claimed]; rfl))

/-- Given a refutation in a transaction that does not have three redeemers, then there is no such
step. -/
theorem refutation_with_another_number_of_redeemers_refused (s : CarriedSuspension i tx)
    (r : Suspension.Rotation) (who : Addr) (action : s.action = .refute r who)
    (other : tx.observation.redeemers ≠ 3) : False := by
  obtain ⟨live, claim, claimed⟩ := claimed_before s (by rw [action]; simp)
  exact other (s.redeemers 3 (by rw [action, claimed]; rfl))

/-- Given a refutation by an earlier rotation in a transaction that does not have three redeemers,
then there is no such step. -/
theorem earlier_refutation_with_another_number_of_redeemers_refused (s : CarriedSuspension i tx)
    (r : Suspension.Rotation) (who : Addr) (action : s.action = .refuteEarlier r who)
    (other : tx.observation.redeemers ≠ 3) : False := by
  obtain ⟨live, claim, claimed⟩ := claimed_before s (by rw [action]; simp)
  exact other (s.redeemers 3 (by rw [action, claimed]; rfl))

/-- Given a conviction of a claimed checkpoint in a transaction that does not have five redeemers,
then there is no such step. -/
theorem claimed_conviction_with_another_number_of_redeemers_refused (s : CarriedSuspension i tx)
    (who : Addr) (commitment : Checkpoint.Commitment) (action : s.action = .base (.convict who commitment))
    (l : Live) (c : Suspension.Claim) (claimed : s.before = .checkpointClaimed l c)
    (other : tx.observation.redeemers ≠ 5) : False := by
  exact other (s.redeemers 5 (by rw [action, claimed]; rfl))

/-- Given a settlement in a transaction that does not have exactly one redeemer, then there is no such
step. -/
theorem settlement_with_another_number_of_redeemers_refused (s : CarriedSuspension i tx)
    (action : s.action = .settle) (other : tx.observation.redeemers ≠ 1) : False := by
  obtain ⟨live, claim, claimed⟩ := claimed_before s (by rw [action]; simp)
  exact other (s.redeemers 1 (by rw [action, claimed]; rfl))

end CardanoKeri.Application.Custody.SpendRefusals
