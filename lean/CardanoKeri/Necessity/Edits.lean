import CardanoKeri.Necessity.History

/-! Ways to alter a transaction of the run: each keeps the actions, the references, the
interval and the donation, and touches only what its name says. The transaction's spent list
and output asset bags are recomputed from the new inputs and outputs. -/

namespace CardanoKeri.Necessity

open Singular SingularApplicationHeld
open CardanoKeri.Application CardanoKeri.Necessity.History

structure Edit where
  inputs : List ObservedOutput → List ObservedOutput := id
  outputs : List ObservedOutput → List ObservedOutput := id
  view : SingularApplicationHeld.Assets.TxView → SingularApplicationHeld.Assets.TxView := id

def Edit.assets (e : Edit) (assets : SingularApplicationHeld.Assets.TxView)
    (ins outs : List ObservedOutput) : SingularApplicationHeld.Assets.TxView :=
  {e.view assets with spent := (e.inputs ins).map (·.reference),
                      outputs := (e.outputs outs).map fun x => ⟨x.assets⟩}

def Edit.apply (e : Edit) (o : Observation) : Observation :=
  {o with inputs := e.inputs o.inputs, outputs := e.outputs o.outputs,
          assets := e.assets o.assets o.inputs o.outputs}

/-- The same edit on the fold as the registry observes it. -/
def Edit.applyFold (e : Edit) (f : FoldObservation) : FoldObservation :=
  {f with spentOutputs := e.inputs f.spentOutputs, outputs := e.outputs f.outputs,
          assets := e.assets f.assets f.spentOutputs f.outputs}

/-- Editing the fold and then adapting it is adapting it and then editing. -/
theorem Edit.adapted_apply (e : Edit) (f : FoldObservation) (rec_ : ObservedOutput)
    (donation : Nat) :
    adapted (e.applyFold f) rec_ donation = e.apply (adapted f rec_ donation) := rfl

/-- Change the last output: every transaction of the run returns the payer's change there. -/
def changeLast (g : ObservedOutput → ObservedOutput) (outputs : List ObservedOutput) :
    List ObservedOutput :=
  match outputs.getLast? with
  | some change => outputs.dropLast ++ [g change]
  | none => outputs

/-- Take `k` out of the payer's change and leave it at `target`, in a new output with no token
and no datum. -/
def divert (target k : Nat) : Edit where
  outputs := fun outputs =>
    changeLast (fun change => {change with lovelace := change.lovelace - k}) outputs ++
      [⟨⟨(outputs.getLast?.map (·.reference.tx)).getD 0, outputs.length⟩, target, k, .empty, [], none⟩]

/-- A token of a policy outside the deployment, minted into the payer's change. -/
def alien : TokenId := ⟨900, 1⟩

def foreignMint : Edit where
  outputs := changeLast fun change => {change with assets := change.assets ++ [(alien, 1)]}
  view := fun view => {view with mint := view.mint ++ [(alien, 1)], invoked := view.invoked ++ [900]}

/-- A spend of the script output outside the deployment; its value joins the payer's change. -/
def foreignSpend : Edit where
  inputs := (· ++ [foreignOut])
  outputs := changeLast fun change => {change with lovelace := change.lovelace + foreignOut.lovelace}

/-- A script outside the deployment that is invoked with no mint and no spend. The observation
does not say why it ran, so it is not shown to be a withdrawal. -/
def foreignRun : Edit where
  view := fun view => {view with invoked := view.invoked ++ [902]}

end CardanoKeri.Necessity
