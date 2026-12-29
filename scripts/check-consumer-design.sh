#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")/.."
# Fresh model output, all sampled theorem properties, generic CLI parity and
# source/story bindings. The full Lean trust inventory is a separate gate.
node simulator/consumer-gate.mjs
node simulator/checkpoint-simulator-build.mjs --check
consumer_mutation_receipts=$(mktemp -d)
trap 'rm -rf -- "$consumer_mutation_receipts"' EXIT
node simulator/consumer-js-mutants.mjs "$consumer_mutation_receipts"
# The same conditions changed in the model's own definitions, each refused.
node simulator/consumer-model-mutants.mjs "$consumer_mutation_receipts/model"
# The protected replay and advance rows come directly from the accepted Lean predicates.
(
  cd lean
  lake build CardanoKeri.JointWitnessRotation
  lake env lean --run JointWitnessVectors.lean | node -e '
    const {readFileSync} = require("node:fs");
    if (!readFileSync(0).equals(readFileSync("joint-witness-vectors.json"))) {
      console.error("joint-witness-vectors.json differs from the Lean output");
      process.exit(1);
    }'
)
node simulator/checkpoint-system-checks.mjs
# The checkpoint page's own script shows the model's states under the model's words; the old words,
# planted back, turn it red.
node simulator/checkpoint-page-state-checks.mjs
# Concrete consumer identity bytes (#489): the committed vectors are the Lean's
# output, every committed row and field is checked against the consumer
# predicate, and Singular's independent preimage table at the pinned revision
# is reproduced byte for byte.
(
  cd lean
  lake build CardanoKeri.ConsumerBytesVectors
  generated=$(mktemp)
  lake env lean --run ConsumerBytesDriver.lean >"$generated"
  node -e 'const fs=require("fs");if(fs.readFileSync(process.argv[1],"utf8")!==fs.readFileSync(process.argv[2],"utf8")){console.error("consumer-identity-vectors.json differs from the Lean output");process.exit(1)}' \
    consumer-identity-vectors.json "$generated"
  rm -f -- "$generated"
  lake env lean --run ConsumerBytesDriver.lean --check consumer-identity-vectors.json
  lake env lean --run ConsumerBytesDriver.lean --singular \
    .lake/packages/singular/offchain/test/fixtures/preimage-vectors.json
)
# The version 2 checkpoint datum and the consumer's decoder (#498): the
# committed vectors are the Lean's output, every committed row is checked
# against the decoder and the consumer predicate, every changed field fails
# and every node of every accepted datum changed in kind is refused.
(
  cd lean
  lake build CardanoKeri.CheckpointDatumVectors
  generated=$(mktemp)
  lake env lean --run CheckpointDatumDriver.lean >"$generated"
  node -e 'const fs=require("fs");if(fs.readFileSync(process.argv[1],"utf8")!==fs.readFileSync(process.argv[2],"utf8")){console.error("checkpoint-datum-vectors.json differs from the Lean output");process.exit(1)}' \
    checkpoint-datum-vectors.json "$generated"
  rm -f -- "$generated"
  lake env lean --run CheckpointDatumDriver.lean --check checkpoint-datum-vectors.json
)
# The claimed and suspended checkpoint datums (#734): the committed vectors are
# the Lean's output, every committed row is checked against the readers, every
# changed field fails and every node changed in kind is refused.
(
  cd lean
  lake build CardanoKeri.CheckpointSuspensionDatumVectors
  generated=$(mktemp)
  lake env lean --run CheckpointSuspensionDatumDriver.lean >"$generated"
  node -e 'const fs=require("fs");if(fs.readFileSync(process.argv[1],"utf8")!==fs.readFileSync(process.argv[2],"utf8")){console.error("checkpoint-suspension-datum-vectors.json differs from the Lean output");process.exit(1)}' \
    checkpoint-suspension-datum-vectors.json "$generated"
  rm -f -- "$generated"
  lake env lean --run CheckpointSuspensionDatumDriver.lean --check checkpoint-suspension-datum-vectors.json
)
# The Aiken test module generated from those vectors (#343) is exactly what
# the committed vectors generate: one decoder test and one consumer test per row.
node scripts/checkpoint-datum-vectors.mjs --check
# The checkpoint output's value (#502): the committed vectors are the Lean's
# output, every committed row is checked against the Lean and every changed
# field fails.
(
  cd lean
  lake build CardanoKeri.CheckpointValueVectors
  generated=$(mktemp)
  lake env lean --run CheckpointValueDriver.lean >"$generated"
  node -e 'const fs=require("fs");if(fs.readFileSync(process.argv[1],"utf8")!==fs.readFileSync(process.argv[2],"utf8")){console.error("checkpoint-value-vectors.json differs from the Lean output");process.exit(1)}' \
    checkpoint-value-vectors.json "$generated"
  rm -f -- "$generated"
  lake env lean --run CheckpointValueDriver.lean --check checkpoint-value-vectors.json
)
# The checkpoint writer's Aiken tests (#339) are exactly what the committed
# vectors of the version 2 datum and of the output's value generate.
node scripts/checkpoint-writer-vectors.mjs --check
# The deposit intent's signed bytes (#517): the committed vectors are the
# Lean's output, every committed row is checked against the Lean and every
# changed field fails.
(
  cd lean
  lake build CardanoKeri.CheckpointDepositVectors
  generated=$(mktemp)
  lake env lean --run CheckpointDepositDriver.lean >"$generated"
  node -e 'const fs=require("fs");if(fs.readFileSync(process.argv[1],"utf8")!==fs.readFileSync(process.argv[2],"utf8")){console.error("checkpoint-deposit-vectors.json differs from the Lean output");process.exit(1)}' \
    checkpoint-deposit-vectors.json "$generated"
  rm -f -- "$generated"
  lake env lean --run CheckpointDepositDriver.lean --check checkpoint-deposit-vectors.json
)
# The commitment a conviction reveals (#534): the committed vectors are the
# Lean's output, every committed row is checked against the Lean, every changed
# field fails, each entitling fact of the honest conviction changed alone is
# refused, and each other fact of the convicted output changed alone leaves it
# accepted.
(
  cd lean
  lake build CardanoKeri.CheckpointCommitmentVectors
  generated=$(mktemp)
  lake env lean --run CheckpointCommitmentDriver.lean >"$generated"
  node -e 'const fs=require("fs");if(fs.readFileSync(process.argv[1],"utf8")!==fs.readFileSync(process.argv[2],"utf8")){console.error("checkpoint-commitment-vectors.json differs from the Lean output");process.exit(1)}' \
    checkpoint-commitment-vectors.json "$generated"
  rm -f -- "$generated"
  lake env lean --run CheckpointCommitmentDriver.lean --check checkpoint-commitment-vectors.json
)
# The registration request lifecycle (#468): the committed vectors are the
# Lean's output, every committed row is checked against the Lean and every
# changed field fails.
(
  cd lean
  lake build CardanoKeri.RequestLifecycleVectors
  generated=$(mktemp)
  lake env lean --run RequestLifecycleDriver.lean >"$generated"
  node -e 'const fs=require("fs");if(fs.readFileSync(process.argv[1],"utf8")!==fs.readFileSync(process.argv[2],"utf8")){console.error("request-lifecycle-vectors.json differs from the Lean output");process.exit(1)}' \
    request-lifecycle-vectors.json "$generated"
  rm -f -- "$generated"
  lake env lean --run RequestLifecycleDriver.lean --check request-lifecycle-vectors.json
)
# The reader's status (#353): the committed vectors are the Lean's output,
# every committed row's own evidence gets its committed answer, every changed
# field fails and each of the five statuses has a row.
(
  cd lean
  lake build CardanoKeri.ReaderStatusVectors
  generated=$(mktemp)
  lake env lean --run ReaderStatusDriver.lean >"$generated"
  node -e 'const fs=require("fs");if(fs.readFileSync(process.argv[1],"utf8")!==fs.readFileSync(process.argv[2],"utf8")){console.error("reader-status-vectors.json differs from the Lean output");process.exit(1)}' \
    reader-status-vectors.json "$generated"
  rm -f -- "$generated"
  lake env lean --run ReaderStatusDriver.lean --check reader-status-vectors.json
)
# KERI's application on the application-held model (#526): the committed
# vectors (approval bytes, configuration record, bookings, folds, returns and
# termination spends) are the Lean's output, every committed row is checked
# against the Lean and every changed field fails.
(
  cd lean
  lake build CardanoKeri.ApplicationVectors
  generated=$(mktemp)
  lake env lean --run ApplicationDriver.lean >"$generated"
  node -e 'const fs=require("fs");if(fs.readFileSync(process.argv[1],"utf8")!==fs.readFileSync(process.argv[2],"utf8")){console.error("application-vectors.json differs from the Lean output");process.exit(1)}' \
    application-vectors.json "$generated"
  rm -f -- "$generated"
  lake env lean --run ApplicationDriver.lean --check application-vectors.json
)
