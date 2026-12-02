import CardanoKeri.Checkpoint
import SingularApplicationHeld.Core

namespace CardanoKeri

/-- The registry and checkpoint terms fixed by a published release. -/
structure ReleaseEconomics where
  registry : Registry.Params
  checkpoint : Checkpoint.Params
  deriving DecidableEq

/-- Each role runs the same interpretation of the applied scripts. -/
abbrev ReleaseEconomicsOf := SingularApplicationHeld.PublishedRelease → ReleaseEconomics

/-- At creation the deployer records the credential of the checkpoint validator applied
to the release's terms. Each spender checks that credential on chain through the registry
identity. The model authenticates the configuration record and leaves the hash of the
applied checkpoint program to the release interpretation. -/
def Checkpoint.stepForRelease (economicsOf : ReleaseEconomicsOf)
    (release : SingularApplicationHeld.PublishedRelease) (env : Checkpoint.Env)
    (a : Checkpoint.Action) (now : Checkpoint.Slot) (s : Checkpoint.State) :=
  Checkpoint.stepFn (economicsOf release).checkpoint env a now s

/-- Given a checkpoint validator installed for the release, when the controller, hunter
or convictor spends its output, then its transition and payments follow the checkpoint
step with the terms of that release. -/
theorem Checkpoint.stepForRelease_eq (economicsOf : ReleaseEconomicsOf)
    (release : SingularApplicationHeld.PublishedRelease) (env : Checkpoint.Env)
    (a : Checkpoint.Action) (now : Checkpoint.Slot) (s : Checkpoint.State) :
    Checkpoint.stepForRelease economicsOf release env a now s =
      Checkpoint.stepFn (economicsOf release).checkpoint env a now s := rfl

end CardanoKeri
