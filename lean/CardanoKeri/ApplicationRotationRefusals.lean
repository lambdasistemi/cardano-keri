import CardanoKeri.ApplicationCustodyHistory
import CardanoKeri.RefundComposition
import CardanoKeri.CheckpointLifecycleExamples

/-! **A rotation whose successor leaves the script, or holds less than its state, is no history.**

The custody history fixes the token and the datum of the successor of a rotation, and with the
two guards of `CarrierHistory.spend` also its address and its value. The four outputs below are the
honest successor of the example rotation with one fault each: the script credential replaced by a key
credential, a stake credential added, one lovelace held instead of the state's, another asset held
beside the token. The first and the third are the two discrepancies the necessity exploration found
(issue 765): the history accepted them and a later transaction put a forged output at the script that
the consumer read as the checkpoint.

Each refusal reads the same way. Given any interpretation that reads datum 778 as the rotated
checkpoint, any environment, any token, and any system and world after the rotation, the history
whose first rotation installs the faulty output does not exist. The environment is arbitrary: the
bond option the rotation takes, the reads it relies on and the payee do not matter. -/
namespace CardanoKeri.Application.Custody.RotationRefusals

open SingularApplicationHeld
open Singular (TokenId)
open Checkpoint Checkpoint.Examples

/-- The checkpoint the example rotation spends: at the checkpoint script (credential 111), holding
fourteen lovelace and the token, with the registered datum. -/
def spent (token : TokenId) : ObservedOutput :=
  ⟨⟨102, 1⟩, 111, 14, .application 777, [(token, 1)], none⟩

/-- The honest successor: the same script credential and no stake credential, thirteen lovelace
(the minimum ADA 4, the deposit 3, the freeze bond 2 and the pool 4 the rotated state holds) and the
token alone, with the rotated datum. -/
def honest (token : TokenId) : ObservedOutput :=
  ⟨⟨103, 0⟩, 111, 13, .application 778, [(token, 1)], none⟩

/-- The successor at a key credential. -/
def offScript (token : TokenId) : ObservedOutput := { honest token with credential := 6 }

/-- The successor at the script with a stake credential. -/
def staked (token : TokenId) : ObservedOutput := { honest token with stakingCredential := some 6 }

/-- The successor holding one lovelace. -/
def hollow (token : TokenId) : ObservedOutput := { honest token with lovelace := 1 }

/-- The successor holding another asset beside the token. -/
def padded (token other : TokenId) : ObservedOutput :=
  { honest token with assets := [(token, 1), (other, 1)] }

/-- An interpretation reads datum 778 as the rotated checkpoint of identifier 11. -/
def ReadsRotated (i : Interpretation) : Prop :=
  i.decodeCheckpoint 778 = some ⟨11, (State.present rotatedLive).datumFacts⟩

/-- The carrier histories of the example in which the rotation installs `successor`: the
registration carrier `spent token` is spent and `successor` is its successor. -/
def RotatesTo (i : Interpretation) (env : SystemEnv) (token : TokenId)
    (successor : ObservedOutput) : Prop :=
  ∃ (s' : Sys) (w' : CandidateWorld),
    CarrierHistory Checkpoint.Examples.p env i token 11
      [(registered, s', successor), (Sys.init deployment, registered, spent token)] s' w' successor

/-- Given a rotation whose successor is at a key credential, when the history of the carrier is
asked for, then there is none: the successor of an advance is at the script of the spent output. -/
theorem checkpoint_token_leaves_the_script_refused (i : Interpretation) (env : SystemEnv)
    (token : TokenId) (reads : ReadsRotated i) : ¬ RotatesTo i env token (offScript token) := by
  sorry

/-- Given a rotation whose successor is at the script with a stake credential, when the history of
the carrier is asked for, then there is none. -/
theorem successor_with_a_stake_credential_refused (i : Interpretation) (env : SystemEnv)
    (token : TokenId) (reads : ReadsRotated i) : ¬ RotatesTo i env token (staked token) := by
  sorry

/-- Given a rotation whose successor holds one lovelace, when the history of the carrier is asked
for, then there is none: the successor of an advance holds exactly what its state holds. -/
theorem checkpoint_value_leaves_the_successor_refused (i : Interpretation) (env : SystemEnv)
    (token : TokenId) (reads : ReadsRotated i) : ¬ RotatesTo i env token (hollow token) := by
  sorry

/-- Given a rotation whose successor holds another asset beside the token, when the history of the
carrier is asked for, then there is none: the successor of an advance holds nothing else. -/
theorem successor_with_another_asset_refused (i : Interpretation) (env : SystemEnv)
    (token other : TokenId) (different : other ≠ token) (reads : ReadsRotated i) :
    ¬ RotatesTo i env token (padded token other) := by
  sorry

/-! ## The suspended machine's advances

The refutation of a claim, by its own rotation or by an earlier one, the ordinary rotation of an ordinary or a
claimed checkpoint and the lift of a suspension are the steps of the suspended machine the checkpoint validator
realizes through `validate_advance`. A transaction that carries one (`CarriedSuspension`) creates a successor at
the script of the spent output holding exactly what the state it reaches holds. -/

/-- Given a carried step of the suspended machine the validator realizes through `validate_advance`, when
its spent output is read, then it holds the minimum ADA and what its state holds. -/
theorem advance_spent_output_holds_its_state {i : Interpretation} {w w' : CandidateWorld}
    {tx : Transaction w w'} (s : CarriedSuspension i tx) (advances : s.action.advances = true) :
    s.old.lovelace = s.rp.Mc + s.before.held s.p := by
  sorry

/-- Given a carried step of the suspended machine the validator realizes through `validate_advance`,
when every output of its transaction is off the script of the spent output or has a stake credential, then
there is no such step: the successor is at the script with no stake credential. -/
theorem earlier_refutation_off_the_script_refused {i : Interpretation} {w w' : CandidateWorld}
    {tx : Transaction w w'} (s : CarriedSuspension i tx) (advances : s.action.advances = true)
    (off : ∀ x ∈ tx.observation.outputs,
      ¬ (x.credential = s.old.credential ∧ x.stakingCredential = none)) : False := by
  sorry

/-- Given a carried step of the suspended machine the validator realizes through `validate_advance`,
when no output of its transaction holds exactly the lovelace of the state it reaches and the token alone,
then there is no such step. -/
theorem earlier_refutation_value_refused {i : Interpretation} {w w' : CandidateWorld}
    {tx : Transaction w w'} (s : CarriedSuspension i tx) (advances : s.action.advances = true)
    (hollow : ∀ x ∈ tx.observation.outputs,
      ¬ (x.lovelace = State.heldValue s.p.base s.rp s.after.checkpoint ∧
        exactAssets x [(s.token, 1)] = true)) : False := by
  sorry

/-- Given a carried step of the suspended machine the validator realizes through `validate_advance`, when
its token is read, then it is the identifier's active token, the one the registry policy and the
identifier's name give, and the spent output holds one of it. -/
theorem advance_token_is_the_identifiers {i : Interpretation} {w w' : CandidateWorld}
    {tx : Transaction w w'} (s : CarriedSuspension i tx) (advances : s.action.advances = true) :
    s.token = activeAsset i.hash i.code s.registry (i.keyOf s.aid) ∧ quantity s.old s.token = 1 := by
  sorry

/-- Given the actions of the suspended machine, when each is asked whether the validator realizes it through
`validate_advance`, then the ordinary or claimed rotation (either bond option), the refutation by the claimed
rotation, the refutation by an earlier rotation and the lift are advances, and every other action is not: the
suspension, the settlement, the poison, the freeze, the top-up, the conviction and the wrapped registration.
Every constructor of `SAction` and of `Action` is named, so no other classifier meets it. -/
theorem advancing_actions_are_exactly_the_validators (sn : Seq) (op : BondOp) (payee : Addr)
    (r : Suspension.Rotation) (who : Addr) (x : Value) (refund : Addr) (pool : Value)
    (commitment : Commitment) :
    (Suspension.SAction.base (.rotate sn op payee)).advances = true ∧
    (Suspension.SAction.refute r who).advances = true ∧
    (Suspension.SAction.lift r who).advances = true ∧
    (Suspension.SAction.refuteEarlier r who).advances = true ∧
    (Suspension.SAction.suspend r who).advances = false ∧
    Suspension.SAction.settle.advances = false ∧
    (Suspension.SAction.base .poison).advances = false ∧
    (Suspension.SAction.base (.freeze sn who)).advances = false ∧
    (Suspension.SAction.base (.topUp x)).advances = false ∧
    (Suspension.SAction.base (.convict who commitment)).advances = false ∧
    (Suspension.SAction.base (.register refund pool)).advances = false := by
  sorry

/-- Given a carried step of the suspended machine the validator realizes through `validate_advance`,
when the deployment of its spent script is read, then the registry, its terms and the parameters of the
suspended machine the step runs under are that deployment's: the transaction chooses none of them
(`checkpoint_register.ak:140-143`). -/
theorem advance_runs_under_its_deployment {i : Interpretation} {w w' : CandidateWorld}
    {tx : Transaction w w'} (s : CarriedSuspension i tx) (advances : s.action.advances = true) :
    ∃ d, i.deployedAt s.old.credential = some d ∧
      d.registry = s.registry ∧ d.rp = s.rp ∧ d.p = s.p := by
  sorry

/-- Given the honest successor of the example rotation, when it is held against the two guards of
the spend edge, then it meets both: it is at the script of the spent output, and it holds the
lovelace of the rotated state at the registry terms of the registration and the token alone. -/
theorem honest_successor_meets_both_guards (token : TokenId) :
    SuccessorAtScript (spent token) (honest token) ∧
    ∃ origin, registered.origins 11 = some origin ∧
      SuccessorHoldsItsState Checkpoint.Examples.p origin.parameters token (.present rotatedLive)
        (honest token) := by
  sorry

end CardanoKeri.Application.Custody.RotationRefusals
