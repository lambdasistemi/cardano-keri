# Model pin of the conviction tests

The model is `lean/` of lambdasistemi/cardano-keri main at 270d52a918bf5d75ba5283ce44e436b0a2e224e6 (Lean 4.27.0), merged into this branch. It carries the group-aware rule: a weighted rule is admitted (every clause non-empty and well formed, every nested group earnable, the outer weights of the clause totalling at least one) before the signers authorize it (`Threshold.satisfied`, `Threshold.admitted`, `clausesAdmitted`, `clausesAuthorized`, `Threshold.fitsNextKeys`). Earlier pin: #582 95d97298 with #592 b4f62b65 (superseded; its two files are still produced unchanged by main).

| file | what it is | sha256 |
|---|---|---|
| checkpoint-rival-validity-vectors.json | the output of `lean --run CheckpointRivalValidityVectors.lean` at main; byte-identical to `lean/checkpoint-rival-validity-vectors.json` and to the earlier pin's file | 2f7e5f504119bd8ba7fa2afaf67bff6e34d698ee84c49aa7a374b376e4d150aa |
| rotation-admission.json | the output of `lean --run RotationAdmissionChecks.lean` at main; its `#guard`s hold; byte-identical to the earlier pin's file | 397a542b4229ae6684bec0fcbfa418bff6269936f37de3160ca14bc184513d61 |
| threshold-group-rows.json | the output of `lean --run ThresholdGroupChecks.lean` (new in this branch, additive: no definition or theorem of `CardanoKeri/*` changes); 24 weighted thresholds with every signer subset, next-key fit and ceiling verdicts, the 13 conjuncts of the four `DuplicityExamples` theorems about groups, and 34 rotations with group rules; its `#guard`s hold | 6555dc89d6ed678d1f621a9706abc8d6b99da130176efcddc26ae2bbfba9e962 |

Every expected verdict in the third file is computed by the model's own functions (`Threshold.satisfied`, `Threshold.admitted`, `Threshold.fitsNextKeys`, `Threshold.weightsAtMostOne`, `Threshold.positiveDenominators`, `Duplicity.rotationValid`, `CheckpointConviction.accepts`); none is typed. The example rows are tagged with their theorem and conjunct, and a guard ties each tag to the conjunct order of the theorem.

Regeneration, byte-for-byte: `nix shell --no-write-lock-file path:./lean#lean --command scripts/conviction-model-run.sh <output-dir>` compiles the four declarations the exports need (`Duplicity`, `CheckpointConviction`, `DuplicityExamples`, `CheckpointEventHistory`) and writes the three files above into `<output-dir>`. `scripts/check-conviction-model-pin.sh` runs it and compares each vendored file byte for byte.
