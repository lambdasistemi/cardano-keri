# Modules (issue 754)

- `lean/CardanoKeri/Signer/` (new): the two statements, the signer's acceptance, and the declared transaction shapes. It depends on the existing step modules (Application, Checkpoint, Freshness, commitment); none of them depends on it.
- `lean/CardanoKeri/Signer/*Goals.lean`: protection, refusal of the witnesses, non-vacuity, and Bool-mirror correctness.
- `rules/`: one SHACL file per statement, or one per step where the graph forces that; plus fixtures.
- The flake app for the rule checks sits beside `attestation-burn-rule`.
