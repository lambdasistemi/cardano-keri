import Lake
open Lake DSL

package «cardano-keri-lean»

require singular from git
  "https://github.com/lambdasistemi/singular.git" @
  "9607477bd9f70a24d04d847bb428f80e3c19f13b"

@[default_target]
lean_lib CardanoKeri

/-- Exploratory: what the accepted model does not refuse (nothing but the step's
payments, only the deployment's scripts, state escape). -/
@[default_target]
lean_lib CardanoKeriNecessity where
  roots := #[`CardanoKeri.Necessity]

/-- The ACDC, TEL and delegation statements with their proofs and probes.
Not a default target; `lake build CardanoKeriStatements` builds it. -/
lean_lib CardanoKeriStatements where
  roots := #[`CardanoKeri.Statements]

/-- Checkpoint freshness (#725): the attestation policy, the two ways of
consuming a checkpoint and the witnesses' publicity. Not a default target;
`lake build CardanoKeriFreshness` builds it. -/
lean_lib CardanoKeriFreshness where
  roots := #[`CardanoKeri.Freshness]

/-- The checkpoint suspension extension (#734) and its executable stories. -/
lean_lib CardanoKeriCheckpointSuspension where
  roots := #[`CardanoKeri.CheckpointSuspension.Goals, `CardanoKeri.CheckpointSuspension.Scenarios]

/-- Identity declarations and the registry-history guarantees from the same
pinned public Singular tree. This library owns the nested source path without
introducing a second revision. -/
lean_lib SingularApplicationHeld where
  srcDir := ".lake/packages/singular/models/singular-application-held/lean"
  roots := #[`SingularApplicationHeld.Assets, `SingularApplicationHeld.Core,
    `SingularApplicationHeld.RequestShapes, `SingularApplicationHeld.Client,
    `SingularApplicationHeld.Query, `SingularApplicationHeld.Conditions,
    `SingularApplicationHeld.Role, `SingularApplicationHeld.Effects,
    `SingularApplicationHeld.Proofs, `SingularApplicationHeld.DeliveryProofs,
    `SingularApplicationHeld.MintedProofs, `SingularApplicationHeld.History,
    `SingularApplicationHeld.HistoryProofs, `SingularApplicationHeld.HistorySupplyProofs,
    `SingularApplicationHeld.HistoryClaims,
    `SingularApplicationHeld.Statements, `SingularApplicationHeld.PublicProofs,
    `SingularApplicationHeld.Reader, `SingularApplicationHeld.ReaderProofs,
    `SingularApplicationHeld.ReaderStatements,
    `SingularApplicationHeld.StateApplicationProofs, `SingularApplicationHeld.StateApplicationStatements]

/-- The old-model theorems the registry layer imports, as they stood at Singular
`d69ab005c`. Singular retired them in `36309e316`; their definitions are unchanged
upstream. Each file is byte-for-byte the file at that commit. -/
lean_lib SingularRetired where
  srcDir := "retired-singular"
  roots := #[`SingularRetired]
  globs := #[.submodules `SingularRetired]
