# shellcheck shell=bash

set unstable := true

# List available recipes
default:
    @just --list

# --- offchain (Haskell) ---

# Format Haskell/cabal/nix sources
format-offchain:
    cd offchain && nix run --quiet --no-write-lock-file .#format

# Check Haskell/cabal formatting without modifying files
format-check-offchain:
    cd offchain && nix run --quiet --no-write-lock-file .#format-check

# Run hlint over Haskell sources
hlint:
    cd offchain && nix run --quiet --no-write-lock-file .#hlint

# Run offchain unit tests (executes the binary)
unit match="":
    #!/usr/bin/env bash
    set -euo pipefail
    args=()
    if [[ '{{ match }}' != "" ]]; then
        args+=(--match "{{ match }}")
    fi
    cd offchain && nix run --quiet --no-write-lock-file .#unit-tests -- "${args[@]}"

# Build the offchain library + tests
build-offchain:
    cd offchain && nix build --quiet --no-write-lock-file .#checks.x86_64-linux.unit-tests

# Run the release-script derivation and manifest unit tests. An optional
# match narrows the suite to one focused population (#254 S254-1B).
deployment-unit match="":
    #!/usr/bin/env bash
    set -euo pipefail
    args=()
    if [[ '{{ match }}' != "" ]]; then
        args+=(--match "{{ match }}")
    fi
    cd offchain && nix run --quiet --no-write-lock-file .#deployment-tests -- "${args[@]}"

# Run the focused cli-tests suite plus the packaged ckeri status/checkpoint
# --help surface and the absence of the first deployment's commands and flags
# through one strict-PATH app (node-free, deterministic).
backend-check:
    cd offchain && nix run --quiet --no-write-lock-file .#backend-check

# #181 Slice 1: the TransactionRuntime call-order/fail-closed/signing proofs.
transaction-path-check:
    cd offchain && nix develop --quiet --no-write-lock-file -c cabal test deployment-tests -O0 \
        --test-options='--match "classifyEvaluation" --match "signWithCardanoCliKey" --match "runTransactionOperation"'

# Production CLI composition under a PATH containing Nix but no cardano-cli:
# the packaged executable's complete Nix closure is checked before it evaluates
# and renders help in the same restricted environment.
cli-composition-path-check:
    #!/usr/bin/env bash
    set -euo pipefail
    restricted_path="$(dirname "$(command -v nix)")"
    if [[ -n "${CKERI_RESTRICTED_PATH:-}" ]]; then
        restricted_path="$CKERI_RESTRICTED_PATH"
    fi
    echo "cli-composition-path-check: PATH=$restricted_path"
    if PATH="$restricted_path" command -v cardano-cli >/dev/null 2>&1; then
        echo "cli-composition-path-check: cardano-cli is reachable under the restricted PATH; the control is not meaningful" >&2
        exit 1
    fi
    echo "cli-composition-path-check: cardano-cli absent from the restricted PATH (expected)"
    package="$(PATH="$restricted_path" nix build --quiet --no-link --no-write-lock-file --print-out-paths ./offchain#ckeri)"
    ./scripts/check-ckeri-closure-no-cli.sh "$package/bin/ckeri"
    PATH="$restricted_path" nix run --quiet --no-write-lock-file ./offchain#ckeri -- --help >/dev/null
    echo "cli-composition-path-check: packaged ckeri closure is clean and rendered help without cardano-cli"

# #257 lasting focused recipe: the provider-neutral chain-query algebra, its
# #257: flake-owned check (offchain/flake.nix checks.<system>.query-algebra /
# apps.<system>.query-algebra) so `nix flake check` actually executes the
# preflight + focused proof suite, not just a manually-run justfile body.
query-algebra-check:
    cd offchain && nix run --quiet --no-write-lock-file .#query-algebra

# Audit exact production UPLC extraction and the complete pinned Blaster graph.
blaster:
    cd offchain && nix run --quiet --no-write-lock-file .#blaster

# Check the opt-env-conf CLI surface and option/environment/YAML precedence.
check-ckeri-cli:
    cd offchain && nix build --quiet --no-write-lock-file .#ckeri
    nix shell github:NixOS/nixpkgs/753cc8a3a87467296ddd1fa93f0cc3e81120ee46#ripgrep github:NixOS/nixpkgs/753cc8a3a87467296ddd1fa93f0cc3e81120ee46#gnugrep github:NixOS/nixpkgs/753cc8a3a87467296ddd1fa93f0cc3e81120ee46#gnused github:NixOS/nixpkgs/753cc8a3a87467296ddd1fa93f0cc3e81120ee46#gawk github:NixOS/nixpkgs/753cc8a3a87467296ddd1fa93f0cc3e81120ee46#coreutils github:NixOS/nixpkgs/753cc8a3a87467296ddd1fa93f0cc3e81120ee46#nix --command ./scripts/check-ckeri-cli.sh ./offchain/result/bin/ckeri
    ./scripts/check-ckeri-signer-flags.sh --self-test
    ./scripts/check-ckeri-signer-flags.sh ./offchain/result/bin/ckeri

# The grammar generators own separate corpora: regenerating in either order leaves them byte for byte.
check-grammar-regeneration:
    nix shell github:NixOS/nixpkgs/753cc8a3a87467296ddd1fa93f0cc3e81120ee46#nodejs github:NixOS/nixpkgs/753cc8a3a87467296ddd1fa93f0cc3e81120ee46#python3 github:NixOS/nixpkgs/753cc8a3a87467296ddd1fa93f0cc3e81120ee46#git github:NixOS/nixpkgs/753cc8a3a87467296ddd1fa93f0cc3e81120ee46#gnutar github:NixOS/nixpkgs/753cc8a3a87467296ddd1fa93f0cc3e81120ee46#gnused github:NixOS/nixpkgs/753cc8a3a87467296ddd1fa93f0cc3e81120ee46#coreutils github:NixOS/nixpkgs/753cc8a3a87467296ddd1fa93f0cc3e81120ee46#diffutils --command bash scripts/check-grammar-regeneration.sh

# Run the keripy admission acceptance (#589): every kept case through keripy 1.3.5 and through the
# repository's own verdicts (Lean model, Aiken predicates, Aiken threshold codec); red on any
# disagreement that is not a named, ticketed exception. The receipts land in ./result.
check-keripy-admission:
    cd offchain && nix build --quiet --no-write-lock-file -L .#checks.x86_64-linux.keripy-admission

# Check the raw M1 registration transcript and its settled transaction facts.
check-register-acceptance:
    ./scripts/check-register-acceptance-transcript.sh

# Check the raw M1 rotation/advance transcript, signing package, and tx facts.
check-advance-acceptance:
    ./scripts/check-advance-acceptance-transcript.sh

# Check the raw M1 register/close transcript, signatures, refund, and tx facts.
check-close-acceptance:
    ./scripts/check-close-acceptance-transcript.sh

# Build the whole offchain project (incl. e2e test component) from the dev shell,
# CHaP-offline via the Nix-local CHaP repo (issue #99 S9c) — no fetch of the
# secure https CHaP index (hackage over http + the git SRPs stay live). The
# package lists come first, when they are missing or older than the index-state
# (scripts/cabal-package-lists.sh): the CHaP index cache is generated from the
# nix-store repo (offline) and hackage refreshed (http); the build then compiles
# the CHaP stack + local project + e2e-tests from local source.
# cabal.project.devshell drops the https CHaP repository.
devshell-offchain:
    cd offchain && nix develop --quiet --no-write-lock-file -c bash -c '../scripts/cabal-package-lists.sh ensure && cabal build all --enable-tests -O0 --project-file=cabal.project.devshell'

# Run all live-boundary withDevnet smokes (Linux-only): the existing #99 cage
# positive plus the #114 permissionless checkpoint lifecycle boundary.
e2e:
    cd offchain && nix build --quiet --no-write-lock-file -L .#checks.x86_64-linux.e2e

# Run only the #136 register-small vertical.
e2e-checkpoint:
    cd offchain && nix run --quiet --no-write-lock-file .#e2e

# --- checkpoint fixtures (#68) ---

# Regenerate the committed Aiken checkpoint fixtures from the Haskell encoder.
# One Haskell computation (reusing the Slice-2/3 codec modules) is the sole
# source of truth for every canonical byte string; `aiken fmt` then canonicalizes
# the emitted module so it also satisfies `format-check-onchain`.
gen-checkpoint-vectors:
    mkdir -p onchain/lib/cardano_keri/checkpoint
    cd offchain && nix develop --quiet --no-write-lock-file -c bash -c '../scripts/cabal-package-lists.sh ensure && cabal run -v0 -O0 --project-file=cabal.project.devshell gen-checkpoint-vectors -- ../onchain/lib/cardano_keri/checkpoint/vectors.ak'
    cd onchain && nix shell github:NixOS/nixpkgs/753cc8a3a87467296ddd1fa93f0cc3e81120ee46#aiken --command aiken fmt lib/cardano_keri/checkpoint/vectors.ak

# Drift check: regenerate the fixtures and fail if the committed copy diverges
# from a fresh regenerate (stale fixtures must FAIL the gate).
check-checkpoint-vectors: gen-checkpoint-vectors
    git diff --exit-code onchain/lib/cardano_keri/checkpoint/vectors.ak

# Regenerate the committed Aiken enforcement vectors (#106) from the committed
# keripy fixtures via GenEnforcementVectors.hs. OFFLINE — reads the committed
# JSON, no keripy. One Haskell computation is the source of truth for the tip +
# evidence each scenario feeds convict_predicate; `aiken fmt`
# then canonicalizes the emitted module.
gen-enforcement-vectors:
    mkdir -p onchain/lib/cardano_keri/checkpoint
    cd offchain && nix develop --quiet --no-write-lock-file -c bash -c '../scripts/cabal-package-lists.sh ensure && cabal run -v0 -O0 --project-file=cabal.project.devshell gen-enforcement-vectors -- ../onchain/lib/cardano_keri/checkpoint/enforcement_vectors.ak'
    cd onchain && nix shell github:NixOS/nixpkgs/753cc8a3a87467296ddd1fa93f0cc3e81120ee46#aiken --command aiken fmt lib/cardano_keri/checkpoint/enforcement_vectors.ak

# Drift check: regenerate the enforcement vectors and fail if the committed copy
# diverges from a fresh regenerate (stale vectors must FAIL the gate).
check-enforcement-vectors: gen-enforcement-vectors
    git diff --exit-code onchain/lib/cardano_keri/checkpoint/enforcement_vectors.ak

# Regenerate the committed Aiken registration vectors (#114) from the committed
# keripy registration.json via GenRegistrationVectors.hs. OFFLINE — reads the
# committed JSON (signatures re-derived from the exported signer seeds), no
# keripy. One Haskell computation is the source of truth for every scenario's
# context/datum/evidence AND its verdict (the generator asserts the Haskell
# predicate verdict before emitting); `aiken fmt` then canonicalizes the module.
gen-registration-vectors:
    mkdir -p onchain/lib/cardano_keri/checkpoint
    cd offchain && nix develop --quiet --no-write-lock-file -c bash -c '../scripts/cabal-package-lists.sh ensure && cabal run -v0 -O0 --project-file=cabal.project.devshell gen-registration-vectors -- ../onchain/lib/cardano_keri/checkpoint/registration_vectors.ak'
    cd onchain && nix shell github:NixOS/nixpkgs/753cc8a3a87467296ddd1fa93f0cc3e81120ee46#aiken --command aiken fmt lib/cardano_keri/checkpoint/registration_vectors.ak

# Drift check: regenerate the registration vectors and fail if the committed
# copy diverges from a fresh regenerate (stale vectors must FAIL the gate).
check-registration-vectors: gen-registration-vectors
    git diff --exit-code onchain/lib/cardano_keri/checkpoint/registration_vectors.ak

# Regenerate the committed Aiken advance vectors (#115) from the committed
# keripy advance.json via GenAdvanceVectors.hs. OFFLINE — reads the committed
# JSON (signatures re-derived from the exported signer seeds), no keripy. One
# Haskell computation is the source of truth for every scenario's spent
# context/created datum/evidence AND its verdict (the generator asserts the
# Haskell predicate verdict before emitting); `aiken fmt` then canonicalizes
# the module.
gen-advance-vectors:
    mkdir -p onchain/lib/cardano_keri/checkpoint
    cd offchain && nix develop --quiet --no-write-lock-file -c bash -c '../scripts/cabal-package-lists.sh ensure && cabal run -v0 -O0 --project-file=cabal.project.devshell gen-advance-vectors -- ../onchain/lib/cardano_keri/checkpoint/advance_vectors.ak'
    cd onchain && nix shell github:NixOS/nixpkgs/753cc8a3a87467296ddd1fa93f0cc3e81120ee46#aiken --command aiken fmt lib/cardano_keri/checkpoint/advance_vectors.ak

# Drift check: regenerate the advance vectors and fail if the committed copy
# diverges from a fresh regenerate (stale vectors must FAIL the gate).
check-advance-vectors: gen-advance-vectors
    git diff --exit-code onchain/lib/cardano_keri/checkpoint/advance_vectors.ak

# Regenerate the committed Aiken vectors of the chunk certificates, the multi-chunk
# premint and the 2,048-byte event bound (#706) from the two committed public
# inceptions via GenMultiChunkVectors.hs. OFFLINE. The Haskell BLAKE3 chunk values,
# tree roots, certificate names and event decoder are the source of truth.
gen-multi-chunk-vectors:
    mkdir -p onchain/lib/cardano_keri/checkpoint
    cd offchain && nix develop --quiet --no-write-lock-file -c bash -c '../scripts/cabal-package-lists.sh ensure && cabal run -v0 -O0 --project-file=cabal.project.devshell gen-multi-chunk-vectors -- test/keri-fixtures/fixtures ../onchain/lib/cardano_keri/checkpoint/multi_chunk_vectors.ak'
    cd onchain && nix shell github:NixOS/nixpkgs/753cc8a3a87467296ddd1fa93f0cc3e81120ee46#aiken --command aiken fmt lib/cardano_keri/checkpoint/multi_chunk_vectors.ak

# Drift check: regenerate the multi-chunk vectors and fail if the committed copy
# diverges from a fresh regenerate.
check-multi-chunk-vectors: gen-multi-chunk-vectors
    git diff --exit-code onchain/lib/cardano_keri/checkpoint/multi_chunk_vectors.ak

# Regenerate the isolated #116 freeze-bond parity vectors from the Haskell
# model. The generator is the sole source of wire bytes, role constants,
# parameter verdicts, and raw deadline-boundary verdicts.
gen-freeze-bond-vectors:
    mkdir -p onchain/lib/cardano_keri/checkpoint
    cd offchain && nix develop --quiet --no-write-lock-file -c bash -c '../scripts/cabal-package-lists.sh ensure && cabal run -v0 -O0 --project-file=cabal.project.devshell gen-freeze-bond-vectors -- ../onchain/lib/cardano_keri/checkpoint/freeze_bond_vectors.ak'
    cd onchain && nix shell github:NixOS/nixpkgs/753cc8a3a87467296ddd1fa93f0cc3e81120ee46#aiken --command aiken fmt lib/cardano_keri/checkpoint/freeze_bond_vectors.ak

# Drift check: a fresh Haskell regenerate must reproduce the committed module.
check-freeze-bond-vectors: gen-freeze-bond-vectors
    git diff --exit-code onchain/lib/cardano_keri/checkpoint/freeze_bond_vectors.ak

# --- one-step freeze (#345) ---

# Regenerate the freeze wire parity vectors from the Haskell encoders: the
# bytes of the Freeze redeemer, the freeze evidence and the observer envelope
# beside the typed inputs the Aiken suite serialises and compares.
gen-freeze-vectors:
    mkdir -p onchain/lib/cardano_keri/checkpoint
    cd offchain && nix develop --quiet --no-write-lock-file -c bash -c '../scripts/cabal-package-lists.sh ensure && cabal run -v0 -O0 --project-file=cabal.project.devshell gen-freeze-vectors -- ../onchain/lib/cardano_keri/checkpoint/freeze_vectors.ak'
    cd onchain && nix shell github:NixOS/nixpkgs/753cc8a3a87467296ddd1fa93f0cc3e81120ee46#aiken --command aiken fmt lib/cardano_keri/checkpoint/freeze_vectors.ak

# Drift check: a fresh Haskell regenerate must reproduce the committed module.
check-freeze-vectors: gen-freeze-vectors
    git diff --exit-code onchain/lib/cardano_keri/checkpoint/freeze_vectors.ak

# Regenerate the freeze cells of the Lean corpus, for both layers.
gen-checkpoint-freeze-vectors:
    nix shell github:NixOS/nixpkgs/753cc8a3a87467296ddd1fa93f0cc3e81120ee46#nodejs --command node scripts/checkpoint-freeze-vectors.mjs
    cd onchain && nix shell github:NixOS/nixpkgs/753cc8a3a87467296ddd1fa93f0cc3e81120ee46#aiken --command aiken fmt validators/checkpoint_register_freeze_corpus_tests.ak

# Drift check: the committed freeze cells equal the Lean corpus's.
check-checkpoint-freeze-vectors:
    nix shell github:NixOS/nixpkgs/753cc8a3a87467296ddd1fa93f0cc3e81120ee46#nodejs --command node scripts/checkpoint-freeze-vectors.mjs --check

# Regenerate the checkpoint validator's tests of the Lean suspension rows.
gen-checkpoint-suspension-vectors:
    nix shell github:NixOS/nixpkgs/753cc8a3a87467296ddd1fa93f0cc3e81120ee46#aiken github:NixOS/nixpkgs/753cc8a3a87467296ddd1fa93f0cc3e81120ee46#nodejs --command node scripts/checkpoint-suspension-vectors.mjs

# Drift check: the committed suspension tests equal what the Lean rows give.
check-checkpoint-suspension-vectors:
    nix shell github:NixOS/nixpkgs/753cc8a3a87467296ddd1fa93f0cc3e81120ee46#aiken github:NixOS/nixpkgs/753cc8a3a87467296ddd1fa93f0cc3e81120ee46#nodejs --command node scripts/checkpoint-suspension-vectors.mjs --check

# One mutation control per premise of the freeze: each removed check must make
# a freeze test fail, and the harness's own controls must behave.
check-freeze-mutants: stage-onchain
    nix shell github:NixOS/nixpkgs/753cc8a3a87467296ddd1fa93f0cc3e81120ee46#aiken github:NixOS/nixpkgs/753cc8a3a87467296ddd1fa93f0cc3e81120ee46#nodejs --command node scripts/check-freeze-mutants.mjs

# --- the conviction predicate (#573) ---

# Regenerate the Aiken tests of the conviction predicate from the vendored rows of
# the draft model (specs/573-conviction/model); `aiken fmt` canonicalizes them.
gen-rival-vectors:
    nix shell github:NixOS/nixpkgs/753cc8a3a87467296ddd1fa93f0cc3e81120ee46#nodejs --command node scripts/rival-vectors.mjs
    cd onchain && nix shell github:NixOS/nixpkgs/753cc8a3a87467296ddd1fa93f0cc3e81120ee46#aiken --command aiken fmt lib/cardano_keri/checkpoint/rival_vectors.ak

# Drift check: regenerate the rows and fail if the committed copy diverges.
check-rival-vectors: gen-rival-vectors
    git diff --exit-code onchain/lib/cardano_keri/checkpoint/rival_vectors.ak

# Mutation controls for the listed clauses of the conviction predicate (not an
# exhaustive decomposition): each listed edit must make a rival test fail, the
# selected test count must be the written one, and the harness's own controls
# must behave. It needs `script` (util-linux) for the compiler's diagnostics.
check-rival-mutants: stage-onchain
    nix shell github:NixOS/nixpkgs/753cc8a3a87467296ddd1fa93f0cc3e81120ee46#aiken github:NixOS/nixpkgs/753cc8a3a87467296ddd1fa93f0cc3e81120ee46#nodejs github:NixOS/nixpkgs/753cc8a3a87467296ddd1fa93f0cc3e81120ee46#util-linux --command node scripts/check-rival-mutants.mjs

# Regenerate the signed-byte cases of the conviction (#573) from the keripy fixtures.
gen-rival-bytes-vectors:
    nix shell github:NixOS/nixpkgs/753cc8a3a87467296ddd1fa93f0cc3e81120ee46#nodejs --command node scripts/rival-bytes-vectors.mjs
    cd onchain && nix shell github:NixOS/nixpkgs/753cc8a3a87467296ddd1fa93f0cc3e81120ee46#aiken --command aiken fmt lib/cardano_keri/checkpoint/rival_bytes_vectors.ak

# Drift check: regenerate the cases and fail if the committed copy diverges.
check-rival-bytes-vectors: gen-rival-bytes-vectors
    git diff --exit-code onchain/lib/cardano_keri/checkpoint/rival_bytes_vectors.ak

# Mutation controls for the listed edits of the signed-byte opening (same harness,
# the evidence set).
check-rival-evidence-mutants: stage-onchain
    nix shell github:NixOS/nixpkgs/753cc8a3a87467296ddd1fa93f0cc3e81120ee46#aiken github:NixOS/nixpkgs/753cc8a3a87467296ddd1fa93f0cc3e81120ee46#nodejs github:NixOS/nixpkgs/753cc8a3a87467296ddd1fa93f0cc3e81120ee46#util-linux --command node scripts/check-rival-mutants.mjs evidence

# The vendored model outputs of the conviction tests equal a fresh Lean run (specs/573-conviction/model/PIN.md).
check-conviction-model-pin:
    nix shell --no-write-lock-file path:./lean#lean github:NixOS/nixpkgs/753cc8a3a87467296ddd1fa93f0cc3e81120ee46#bash github:NixOS/nixpkgs/753cc8a3a87467296ddd1fa93f0cc3e81120ee46#coreutils github:NixOS/nixpkgs/753cc8a3a87467296ddd1fa93f0cc3e81120ee46#diffutils github:NixOS/nixpkgs/753cc8a3a87467296ddd1fa93f0cc3e81120ee46#gnugrep --command bash scripts/check-conviction-model-pin.sh

# Drift check of the rival label regression tests (D09, D10) against their retained rows.
check-rival-label-tests:
    nix shell github:NixOS/nixpkgs/753cc8a3a87467296ddd1fa93f0cc3e81120ee46#nodejs --command node scripts/check-rival-label-tests.mjs

# --- the bounded top-up (#346, #522) ---

# Regenerate the top-up and registration cells of the Lean corpus, for both
# layers.
gen-checkpoint-topup-vectors:
    nix shell github:NixOS/nixpkgs/753cc8a3a87467296ddd1fa93f0cc3e81120ee46#nodejs --command node scripts/checkpoint-topup-vectors.mjs
    cd onchain && nix shell github:NixOS/nixpkgs/753cc8a3a87467296ddd1fa93f0cc3e81120ee46#aiken --command aiken fmt validators/checkpoint_register_topup_corpus_tests.ak

# Drift check: the committed top-up cells equal the Lean corpus's.
check-checkpoint-topup-vectors:
    nix shell github:NixOS/nixpkgs/753cc8a3a87467296ddd1fa93f0cc3e81120ee46#nodejs --command node scripts/checkpoint-topup-vectors.mjs --check

# Regenerate the top-up wire parity vectors from the Haskell encoders: the
# bytes of the TopUp spend redeemer and of a live datum with the mark clear and
# set, beside the typed inputs the Aiken suite serialises and compares.
gen-topup-vectors:
    mkdir -p onchain/lib/cardano_keri/checkpoint
    cd offchain && nix develop --quiet --no-write-lock-file -c bash -c '../scripts/cabal-package-lists.sh ensure && cabal run -v0 -O0 --project-file=cabal.project.devshell gen-topup-vectors -- ../onchain/lib/cardano_keri/checkpoint/topup_vectors.ak'
    cd onchain && nix shell github:NixOS/nixpkgs/753cc8a3a87467296ddd1fa93f0cc3e81120ee46#aiken --command aiken fmt lib/cardano_keri/checkpoint/topup_vectors.ak

# Drift check: a fresh Haskell regenerate must reproduce the committed module.
check-topup-vectors: gen-topup-vectors
    git diff --exit-code onchain/lib/cardano_keri/checkpoint/topup_vectors.ak

# One mutation control per premise of the top-up, of the registration's first
# pool, of the rotation's cleared mark and of the freeze's kept mark: each
# changed check must make a test fail, and the harness's own controls must
# behave.
check-topup-mutants: stage-onchain
    nix shell github:NixOS/nixpkgs/753cc8a3a87467296ddd1fa93f0cc3e81120ee46#aiken github:NixOS/nixpkgs/753cc8a3a87467296ddd1fa93f0cc3e81120ee46#nodejs --command node scripts/check-topup-mutants.mjs

# --- the refutation of a suspension claim (#997) ---

# One mutation control per thing the rule of refutation asks of a rotation and
# does not ask: each changed check must make its named tests fail, and the
# harness's own controls must behave.
check-refutation-mutants: stage-onchain
    nix shell github:NixOS/nixpkgs/753cc8a3a87467296ddd1fa93f0cc3e81120ee46#aiken github:NixOS/nixpkgs/753cc8a3a87467296ddd1fa93f0cc3e81120ee46#nodejs --command node scripts/check-refutation-mutants.mjs

# --- the deposit option of Advance (#345) ---

# Regenerate the rows of the Lean deposit vectors with their signatures, for
# both layers (the Aiken data module and its row tests, the Haskell module).
gen-checkpoint-deposit-vectors:
    nix shell github:NixOS/nixpkgs/753cc8a3a87467296ddd1fa93f0cc3e81120ee46#nodejs --command node scripts/checkpoint-deposit-vectors.mjs
    cd onchain && nix shell github:NixOS/nixpkgs/753cc8a3a87467296ddd1fa93f0cc3e81120ee46#aiken --command aiken fmt lib/cardano_keri/checkpoint/deposit_vectors.ak validators/checkpoint_register_deposit_vector_tests.ak

# Drift check: the committed deposit rows equal the Lean vectors', re-encoded.
check-checkpoint-deposit-vectors:
    nix shell github:NixOS/nixpkgs/753cc8a3a87467296ddd1fa93f0cc3e81120ee46#nodejs --command node scripts/checkpoint-deposit-vectors.mjs --check

# Regenerate the deposit wire parity vectors from the Haskell encoders: the
# bytes of the Advance spend redeemer with each bond option and of a deposit
# intent beside the typed inputs the Aiken suite serialises and compares.
gen-deposit-vectors:
    mkdir -p onchain/lib/cardano_keri/checkpoint
    cd offchain && nix develop --quiet --no-write-lock-file -c bash -c '../scripts/cabal-package-lists.sh ensure && cabal run -v0 -O0 --project-file=cabal.project.devshell gen-deposit-vectors -- ../onchain/lib/cardano_keri/checkpoint/deposit_wire_vectors.ak'
    cd onchain && nix shell github:NixOS/nixpkgs/753cc8a3a87467296ddd1fa93f0cc3e81120ee46#aiken --command aiken fmt lib/cardano_keri/checkpoint/deposit_wire_vectors.ak

# Drift check: a fresh Haskell regenerate must reproduce the committed module.
check-deposit-vectors: gen-deposit-vectors
    git diff --exit-code onchain/lib/cardano_keri/checkpoint/deposit_wire_vectors.ak

# One mutation control per premise of the deposit option: each changed check
# must make a deposit test fail, and the harness's own controls must behave.
check-deposit-mutants: stage-onchain
    nix shell github:NixOS/nixpkgs/753cc8a3a87467296ddd1fa93f0cc3e81120ee46#aiken github:NixOS/nixpkgs/753cc8a3a87467296ddd1fa93f0cc3e81120ee46#nodejs --command node scripts/check-deposit-mutants.mjs

# Regenerate the deposit cells of the Lean corpus, for both layers.
gen-checkpoint-deposit-corpus:
    nix shell github:NixOS/nixpkgs/753cc8a3a87467296ddd1fa93f0cc3e81120ee46#nodejs --command node scripts/checkpoint-deposit-corpus.mjs
    cd onchain && nix shell github:NixOS/nixpkgs/753cc8a3a87467296ddd1fa93f0cc3e81120ee46#aiken --command aiken fmt validators/checkpoint_register_deposit_corpus_tests.ak

# Drift check: the committed deposit cells equal the Lean corpus's.
check-checkpoint-deposit-corpus:
    nix shell github:NixOS/nixpkgs/753cc8a3a87467296ddd1fa93f0cc3e81120ee46#nodejs --command node scripts/checkpoint-deposit-corpus.mjs --check

# --- migration shared types (#254) ---

# Regenerate the committed #254 shared migration-type parity vectors from the
# Haskell wire codec (Cardano.KERI.AID.Migration.Types) via
# GenMigrationTypesVectors.hs. OFFLINE. The module is never hand edited: it
# carries both the inputs the Aiken suite builds its values from and the
# expected encodings, and the generator refuses to emit a set whose named
# mutations collide. `aiken fmt` then canonicalizes the emitted module.
gen-migration-types-vectors:
    mkdir -p onchain/lib/cardano_keri/migration
    cd offchain && nix develop --quiet --no-write-lock-file -c bash -c '../scripts/cabal-package-lists.sh ensure && cabal run -v0 -O0 --project-file=cabal.project.devshell gen-migration-types-vectors -- ../onchain/lib/cardano_keri/migration/types_vectors.ak'
    cd onchain && nix shell github:NixOS/nixpkgs/753cc8a3a87467296ddd1fa93f0cc3e81120ee46#aiken --command aiken fmt lib/cardano_keri/migration/types_vectors.ak

# Drift check: Haskell is the sole source of the shared migration wire bytes,
# so a stale or hand-touched vector module must FAIL the gate.
check-migration-types-vectors: gen-migration-types-vectors
    git diff --exit-code onchain/lib/cardano_keri/migration/types_vectors.ak

# #271 S271-1 / #254 S254-E: the adopted component's own parity gate. One
# Haskell computation is the sole source of every committed canonical byte
# string, commitment hash and marker name, and the checker carries its own
# negative control.
check-bounty-commitment-vectors:
    ./scripts/check-bounty-commitment-vectors.sh

# #254 S254-E: regenerate the entitlement-layer parity vectors from
# GenBountyEntitlementVectors.hs. OFFLINE. The module is never hand edited.
# The generator refuses to emit a set in which two evidence-field mutants share
# a digest, in which a mutant reproduces the honest digest, in which the honest
# verdict row is not accepted, or in which every verdict row agrees — so a
# vector set that could not distinguish anything never ships.
gen-bounty-entitlement-vectors:
    cd offchain && nix develop --quiet --no-write-lock-file -c bash -c '../scripts/cabal-package-lists.sh ensure && cabal run -v0 -O0 --project-file=cabal.project.devshell gen-bounty-entitlement-vectors -- ../onchain/lib/cardano_keri/checkpoint/entitlement_vectors.ak'
    cd onchain && nix shell github:NixOS/nixpkgs/753cc8a3a87467296ddd1fa93f0cc3e81120ee46#aiken --command aiken fmt lib/cardano_keri/checkpoint/entitlement_vectors.ak

# Drift check: Haskell is the sole source of the canonical enforcement-evidence
# digest and of the shared matcher's verdicts, so a stale or hand-touched
# vector module must FAIL. The checker carries its own negative control.
check-bounty-entitlement-vectors:
    ./scripts/check-bounty-entitlement-vectors.sh

# #254 T254-109: announce the corrected register's deployment identity from the
# live blueprint, and prove under the pinned CEK machine that the exact
# compiled program settles at its declared parameters and refuses one more.
checkpoint-register-blaster:
    cd offchain && nix run --quiet --no-write-lock-file .#checkpoint-register-blaster

# #254 T254-109: permanent census of every residual version reference on the
# deployment, derivation, blueprint, serialization and manifest surfaces. Each
# match is either cut or allowlisted with a concrete consumer. The self-test
# runs first, so every invocation shows the scanner still able to fail before
# its pass is believed.
check-version-remnant-sweep:
    ./scripts/check-version-remnant-sweep.sh --self-test
    ./scripts/check-version-remnant-sweep.sh

# #254 S254-E: prove the EXACT compiled entitlement family, derived from
# current source (never the frozen M8 baseline, which does not even contain the
# commitment program), accepts the honest matured reveal and rejects the named
# entitlement, age, scope and payout mutants under the pinned CEK machine.
# Emits one identity line per target and one row per mutant.
bounty-entitlement-blaster:
    cd offchain && nix run --quiet --no-write-lock-file .#bounty-entitlement-blaster

# Check the retirement ledger, compiled proof trust, contracts and story bindings.
check-lean-traceability:
    nix shell nixpkgs#ripgrep nixpkgs#gawk nixpkgs#gnused nixpkgs#gnugrep nixpkgs#coreutils nixpkgs#diffutils nixpkgs#nodejs --command bash scripts/check-lean-traceability.sh

# Standing repository-CI contract (#234 Stage-D): every identity documented in
# the Blaster trust-base table must byte-match its authoritative flake.lock
# node. One canonical executable, shared by this recipe, ci-offchain, the
# workflow job, and the Stage-D gate.
check-blaster-identity-consistency:
    ./scripts/check-blaster-identity-consistency.sh

# --- onchain (Aiken) ---

# Format Aiken sources
format-onchain:
    cd onchain && nix shell github:NixOS/nixpkgs/753cc8a3a87467296ddd1fa93f0cc3e81120ee46#aiken --command aiken fmt

# Check Aiken formatting without modifying files
format-check-onchain:
    cd onchain && nix shell github:NixOS/nixpkgs/753cc8a3a87467296ddd1fa93f0cc3e81120ee46#aiken --command aiken fmt --check

# Stage the public Singular registry package that onchain/ compiles against
# (onchain/build/packages/singular-registry, at the pinned commit; see
# onchain/stage-dependencies.sh). Every recipe that compiles onchain/ depends on it.
stage-onchain:
    bash onchain/stage-dependencies.sh

# Run Aiken tests + type-check
check-onchain: stage-onchain
    cd onchain && nix shell github:NixOS/nixpkgs/753cc8a3a87467296ddd1fa93f0cc3e81120ee46#aiken --command aiken check

# Measure the schema-layer enforcement predicate ex-units (#106 Slice 6).
# An INVOCATION, not a headroom ASSERTION: aiken cannot assert its own ex-units
# in-test, so this runs the measurement tests with `--plain-numbers` (printing
# exact mem/cpu per test) and fails only if a measurement test fails to run/pass.
# The headroom verdict is the re-verifiable claim in specs/106-enforcement/MEASUREMENTS.md.
measure-enforcement: stage-onchain
    cd onchain && nix shell github:NixOS/nixpkgs/753cc8a3a87467296ddd1fa93f0cc3e81120ee46#aiken --command aiken check --plain-numbers -m measure_convict

# Measure the hash-proof minting policy ex-units at the three size tiers
# (#114 S4: ~300 B class, 966 B GEDA-scale, 1024 B boundary). Same caveat as
# measure-enforcement: an INVOCATION printing exact mem/cpu per cell, not a
# headroom assertion — the verdict lives in specs/114-registration/MEASUREMENTS.md.
measure-hash-proof: stage-onchain
    cd onchain && nix shell github:NixOS/nixpkgs/753cc8a3a87467296ddd1fa93f0cc3e81120ee46#aiken --command aiken check --plain-numbers -m measure_hash_proof

# #307 T307-004: focused fail-closed MPF proof-verification regressions.
# Selects each frozen gate-fixture test (leaf fork + terminal fork)
# individually and requires exactly that one test to run and pass. Proves
# the active cached MPF package exposes `pub fn miss(` (the v2.1.0
# surface) and that the cache metadata resolves v2.1.0. Fails closed on a
# zero-match or wrong-title selection, any test failure, or a compilation
# failure (empty JSON; rerun the aiken invocation in a TTY for errors).
mpf-proof-check: stage-onchain
    #!/usr/bin/env bash
    set -euo pipefail
    results="$(mktemp -d)"
    trap 'rm -rf "$results"' EXIT
    cd onchain
    nix shell github:NixOS/nixpkgs/753cc8a3a87467296ddd1fa93f0cc3e81120ee46#aiken github:NixOS/nixpkgs/753cc8a3a87467296ddd1fa93f0cc3e81120ee46#jq --command bash -euo pipefail -c '
      results="$1"
      mapfile -t names < <(bash ../scripts/check-mpf-proof.sh --names)
      files=()
      for name in "${names[@]}"; do
        out="$results/$name.json"
        rc=0
        aiken check -m "$name" >"$out" 2>"$out.err" || rc=$?
        if ! test -s "$out"; then
          echo "mpf-proof-check: empty JSON for $name (aiken rc=$rc); compilation likely failed - rerun the aiken invocation in a TTY for diagnostics" >&2
          exit 1
        fi
        files+=("$out")
      done
      bash ../scripts/check-mpf-proof.sh . "${files[@]}"
      if ! grep -Eq "version = \"v2\.1\.0\"" build/packages/packages.toml; then
        echo "mpf-proof-check: cache metadata packages.toml does not resolve v2.1.0" >&2
        exit 1
      fi
      echo "mpf-proof-check: cache resolves v2.1.0"
    ' _ "$results"

# #254 S254-E: measure and mechanically gate the four applied #271
# commitment-program ACCEPT paths. The component became part of a settlement
# path in S254-E — a hunter opens, matures and reveals a reservation inside the
# same story that arms or convicts — so its cost is now part of the entitled
# family's cost and needs its own row. Same caveat as measure-enforcement: an
# INVOCATION printing exact mem/cpu, plus an explicit title set and 25%-headroom
# limits over the measured maxima (517.76 K mem, 222.00 M cpu).
measure-bounty-commitment: stage-onchain
    #!/usr/bin/env bash
    set -euo pipefail
    results="$(mktemp)"
    trap 'rm -f "$results"' EXIT
    cd onchain
    nix shell github:NixOS/nixpkgs/753cc8a3a87467296ddd1fa93f0cc3e81120ee46#aiken github:NixOS/nixpkgs/753cc8a3a87467296ddd1fa93f0cc3e81120ee46#jq --command bash -euo pipefail -c '
      aiken check --plain-numbers -m measure_bounty_commitment | tee "$1"
      jq -e '\''
        [
          "measure_bounty_commitment_open",
          "measure_bounty_commitment_reveal",
          "measure_bounty_commitment_sweep",
          "measure_bounty_commitment_retire"
        ] as $required
        | [.modules[].tests[] | select(.title | startswith("measure_bounty_commitment"))] as $tests
        | ($tests | map(.title)) as $actual
        | if ($actual | sort) != ($required | sort) then
            error("commitment measurement title mismatch: expected \($required | sort); actual \($actual | sort)")
          elif any($tests[]; .status != "pass") then
            error("commitment measurement did not pass: \([$tests[] | select(.status != "pass") | {title, status}])")
          elif any($tests[]; ((.execution_units? | type) != "object") or ((.execution_units.mem? | type) != "number") or ((.execution_units.cpu? | type) != "number")) then
            error("commitment measurement lacks execution units: \([$tests[] | select(((.execution_units? | type) != "object") or ((.execution_units.mem? | type) != "number") or ((.execution_units.cpu? | type) != "number")) | .title])")
          elif any($tests[]; .execution_units.mem > 650000 or .execution_units.cpu > 280000000) then
            error("commitment measurement exceeds hard limit: \([$tests[] | select(.execution_units.mem > 650000 or .execution_units.cpu > 280000000) | {title, execution_units}])")
          else
            $tests | map({title, status, execution_units})
          end
      '\'' "$1"
    ' _ "$results"

# --- BLAKE3 spike (pinned Aiken) ---

# Format the BLAKE3 spike with its pinned compiler
format-blake3:
    cd spikes/88-blake3-plutus && nix develop --quiet -c bash -euc 'nixfmt flake.nix; aiken fmt'

# Check BLAKE3 spike formatting with its pinned compiler
format-check-blake3:
    cd spikes/88-blake3-plutus && nix develop --quiet -c bash -euc 'nixfmt --check flake.nix; aiken fmt --check'

# Run BLAKE3 spike tests + type-check with its pinned compiler
check-blake3:
    cd spikes/88-blake3-plutus && nix develop --quiet -c aiken check

# Verify the pinned BLAKE3 compiler artifact and version
compiler-check-blake3:
    cd spikes/88-blake3-plutus && nix flake check --no-eval-cache

# --- aggregate ---

# Format everything
format: format-offchain format-onchain format-blake3

# Check formatting everywhere
format-check: format-check-offchain format-check-onchain format-check-blake3

# Onchain CI gate (mirrors the Onchain job)
ci-onchain: format-check-onchain check-onchain measure-enforcement measure-hash-proof

# BLAKE3 spike CI gate (mirrors the BLAKE3 job)
ci-blake3: compiler-check-blake3 format-check-blake3 check-blake3

# Offchain CI gate (mirrors the Offchain + Dev shell jobs)
ci-offchain: build-offchain unit deployment-unit query-algebra-check backend-check check-keripy-admission check-ckeri-cli check-register-acceptance check-advance-acceptance check-close-acceptance hlint format-check-offchain devshell-offchain check-checkpoint-vectors check-enforcement-vectors check-registration-vectors check-advance-vectors check-multi-chunk-vectors check-freeze-bond-vectors check-freeze-vectors check-deposit-vectors check-migration-types-vectors check-bounty-commitment-vectors check-bounty-entitlement-vectors check-grammar-regeneration check-lean-traceability check-blaster-identity-consistency check-version-remnant-sweep

# #259: shared flake-lock guard — declared/locked reconciliation, justfile +
# workflow invocation guarding, and caller parity (INV-259-PARITY: required
# caller of both this recipe and .github/workflows/ci.yml).
check-flake-lock-guard:
    ./scripts/check-flake-lock-guard.sh

# Every Lean file is compiled or run, or has a row in lean/standalone-files.tsv that says why not; identical to CI.
check-lean-standalone-files:
    cd lean && nix shell --no-write-lock-file .#lean github:NixOS/nixpkgs/753cc8a3a87467296ddd1fa93f0cc3e81120ee46#bash github:NixOS/nixpkgs/753cc8a3a87467296ddd1fa93f0cc3e81120ee46#coreutils github:NixOS/nixpkgs/753cc8a3a87467296ddd1fa93f0cc3e81120ee46#findutils github:NixOS/nixpkgs/753cc8a3a87467296ddd1fa93f0cc3e81120ee46#gawk github:NixOS/nixpkgs/753cc8a3a87467296ddd1fa93f0cc3e81120ee46#git github:NixOS/nixpkgs/753cc8a3a87467296ddd1fa93f0cc3e81120ee46#gnugrep github:NixOS/nixpkgs/753cc8a3a87467296ddd1fa93f0cc3e81120ee46#gnused --command bash check-standalone-files.sh

# Full CI gate (mirrors .github/workflows/ci.yml). INV-259-ASSERT: asserts
# offchain/flake.lock is byte-identical after every dependency below has run,
# and fails with the diff if not — every direct invocation in the
# dependencies above must therefore already carry --no-write-lock-file.
# Calls the shared script's own --assert-lock-unchanged mode rather than
# inlining the check, so its one property proof (in the script's own
# --self-test) exercises the exact code this recipe runs, not a copy of it;
# the guard's own INV-259-ASSERT caller-presence check requires this exact
# invocation to remain in this recipe.
ci: check-flake-lock-guard ci-release-scripts check-singular-lean check-lean-standalone-files check-singular-aiken check-consumer-vectors check-consumer-identity-vectors check-freshness-vectors check-freshness-mint-vectors check-reader-corpus-copy check-inv-bind-grammar-rows check-inv-bind-frozen-rows check-inv-bind-nested-weight-rows check-nested-weight-vectors check-threshold-spelling-rows check-rival-binder-rows check-largest-denominator-row check-rotation-width-vectors check-link9-exports check-link2-exports check-joint-witness-vectors check-empty-next-inceptions check-checkpoint-datum-vectors check-checkpoint-suspension-rows check-checkpoint-suspension-vectors check-refutation-mutants check-checkpoint-writer-vectors check-checkpoint-freeze-vectors check-freeze-mutants check-conviction-model-pin check-rival-vectors check-rival-mutants check-rival-bytes-vectors check-rival-evidence-mutants check-rival-label-tests check-deposit-mutants check-checkpoint-deposit-vectors check-checkpoint-deposit-corpus check-application-configuration-vectors check-application-vectors check-identities ci-onchain ci-blake3 mpf-proof-check ci-offchain check-offered-interface check-census-inventories check-january-591-vectors
    ./scripts/check-flake-lock-guard.sh --assert-lock-unchanged

# #478: clean exact-compiler build and public proposition controls, identical to CI.
check-singular-lean:
    cd lean && nix build --no-write-lock-file --no-link -L .#checks.x86_64-linux.singular-dependency

# #477: the reusable KERI Aiken libraries compiled and tested together with the
# published Singular registry package, with interface controls; identical to CI.
check-singular-aiken:
    cd aiken-singular-consumer && nix build --no-write-lock-file --no-link -L .#checks.x86_64-linux.aiken-singular-consumer

# KERI application: regenerate the configuration-record vectors from
# lean/application-vectors.json and the public singular_state script.
gen-application-configuration-vectors: stage-onchain
    nix shell github:NixOS/nixpkgs/753cc8a3a87467296ddd1fa93f0cc3e81120ee46#aiken github:NixOS/nixpkgs/753cc8a3a87467296ddd1fa93f0cc3e81120ee46#nodejs --command node scripts/application-configuration-vectors.mjs

# KERI application: the committed configuration-record vectors are exactly what the Lean vectors and the public script generate; identical to CI.
check-application-configuration-vectors: stage-onchain
    nix shell github:NixOS/nixpkgs/753cc8a3a87467296ddd1fa93f0cc3e81120ee46#aiken github:NixOS/nixpkgs/753cc8a3a87467296ddd1fa93f0cc3e81120ee46#nodejs --command node scripts/application-configuration-vectors.mjs --check

# KERI application: regenerate the request, booking, fold, return and approval vectors (and their tests) from lean/application-vectors.json and the public singular_state script.
gen-application-vectors: stage-onchain
    nix shell github:NixOS/nixpkgs/753cc8a3a87467296ddd1fa93f0cc3e81120ee46#aiken github:NixOS/nixpkgs/753cc8a3a87467296ddd1fa93f0cc3e81120ee46#nodejs --command node scripts/application-vectors.mjs

# KERI application: the committed row vectors and tests are exactly what the Lean vectors and the public script generate; identical to CI.
check-application-vectors: stage-onchain
    nix shell github:NixOS/nixpkgs/753cc8a3a87467296ddd1fa93f0cc3e81120ee46#aiken github:NixOS/nixpkgs/753cc8a3a87467296ddd1fa93f0cc3e81120ee46#nodejs --command node scripts/application-vectors.mjs --check

# The booking attestation: regenerate the claim, name and redeemer parity vectors (the Aiken tests and the fixture the Haskell encoder reads).
gen-attestation-vectors:
    nix shell github:NixOS/nixpkgs/753cc8a3a87467296ddd1fa93f0cc3e81120ee46#aiken github:NixOS/nixpkgs/753cc8a3a87467296ddd1fa93f0cc3e81120ee46#nodejs --command node scripts/attestation-vectors.mjs

# The booking attestation: the committed parity vectors are exactly what the generator writes; identical to CI.
check-attestation-vectors:
    nix shell github:NixOS/nixpkgs/753cc8a3a87467296ddd1fa93f0cc3e81120ee46#aiken github:NixOS/nixpkgs/753cc8a3a87467296ddd1fa93f0cc3e81120ee46#nodejs --command node scripts/attestation-vectors.mjs --check

# #343: regenerate the consumer corpus vectors from simulator/consumer-corpus.json.
gen-consumer-vectors:
    nix shell github:NixOS/nixpkgs/753cc8a3a87467296ddd1fa93f0cc3e81120ee46#nodejs --command node scripts/consumer-vectors.mjs

# #343: the committed consumer vectors are exactly what the corpus generates; identical to CI.
check-consumer-vectors:
    nix shell github:NixOS/nixpkgs/753cc8a3a87467296ddd1fa93f0cc3e81120ee46#nodejs --command node scripts/consumer-vectors.mjs --check

# #353: the reader corpus the offchain tests read is a byte copy of the Lean corpus.
check-reader-corpus-copy:
    git diff --no-index --exit-code lean/reader-status-vectors.json offchain/test/keri-fixtures/fixtures/reader-status-vectors.json

# #343: regenerate the concrete identity vectors from lean/consumer-identity-vectors.json.
gen-consumer-identity-vectors:
    nix shell github:NixOS/nixpkgs/753cc8a3a87467296ddd1fa93f0cc3e81120ee46#nodejs --command node scripts/consumer-identity-vectors.mjs

# #343: the committed identity vectors are exactly what the Lean vectors generate; identical to CI.
check-consumer-identity-vectors:
    nix shell github:NixOS/nixpkgs/753cc8a3a87467296ddd1fa93f0cc3e81120ee46#nodejs --command node scripts/consumer-identity-vectors.mjs --check

# #731: regenerate the freshness check vectors (Aiken and Haskell) from simulator/freshness/corpus.json.
gen-freshness-vectors:
    nix shell github:NixOS/nixpkgs/753cc8a3a87467296ddd1fa93f0cc3e81120ee46#nodejs github:NixOS/nixpkgs/753cc8a3a87467296ddd1fa93f0cc3e81120ee46#aiken --command node scripts/freshness-vectors.mjs

# #731: the committed freshness vectors are exactly what the oracle and the encoding generate; identical to CI.
check-freshness-vectors:
    nix shell github:NixOS/nixpkgs/753cc8a3a87467296ddd1fa93f0cc3e81120ee46#nodejs github:NixOS/nixpkgs/753cc8a3a87467296ddd1fa93f0cc3e81120ee46#aiken --command node scripts/freshness-vectors.mjs --check

# #731: regenerate the attestation mint vectors (Aiken and Haskell) from the oracle's mint cells and the real replies.
gen-freshness-mint-vectors:
    nix shell github:NixOS/nixpkgs/753cc8a3a87467296ddd1fa93f0cc3e81120ee46#nodejs github:NixOS/nixpkgs/753cc8a3a87467296ddd1fa93f0cc3e81120ee46#aiken --command node scripts/freshness-mint-vectors.mjs

# #731: the committed mint vectors are exactly what the oracle and the real replies generate; identical to CI.
check-freshness-mint-vectors:
    nix shell github:NixOS/nixpkgs/753cc8a3a87467296ddd1fa93f0cc3e81120ee46#nodejs github:NixOS/nixpkgs/753cc8a3a87467296ddd1fa93f0cc3e81120ee46#aiken --command node scripts/freshness-mint-vectors.mjs --check

# The transition rows of the suspended checkpoint machine, computed by the Lean; hosted by the lean job.
gen-checkpoint-suspension-rows:
    nix shell --no-write-lock-file path:./lean#lean github:NixOS/nixpkgs/753cc8a3a87467296ddd1fa93f0cc3e81120ee46#bash --command bash -c 'cd lean && lake build CardanoKeri.CheckpointSuspensionScenarios && lake env lean --run CheckpointSuspensionDriver.lean > checkpoint-suspension-rows.jsonl'

check-checkpoint-suspension-rows:
    nix shell --no-write-lock-file path:./lean#lean github:NixOS/nixpkgs/753cc8a3a87467296ddd1fa93f0cc3e81120ee46#bash github:NixOS/nixpkgs/753cc8a3a87467296ddd1fa93f0cc3e81120ee46#coreutils github:NixOS/nixpkgs/753cc8a3a87467296ddd1fa93f0cc3e81120ee46#diffutils --command bash scripts/check-checkpoint-suspension-rows.sh

# #343: regenerate the checkpoint datum vectors from lean/checkpoint-datum-vectors.json.
gen-checkpoint-datum-vectors:
    nix shell github:NixOS/nixpkgs/753cc8a3a87467296ddd1fa93f0cc3e81120ee46#nodejs --command node scripts/checkpoint-datum-vectors.mjs

# #343: the committed datum vector tests are exactly what the Lean vectors generate; also run in CI by scripts/check-consumer-design.sh.
# The grammar rows of the INV-BIND gate are what their generator writes, for the Aiken and the Haskell reader.
check-link9-exports:
    nix shell github:NixOS/nixpkgs/753cc8a3a87467296ddd1fa93f0cc3e81120ee46#nodejs --command node scripts/link9-exports.mjs --check

check-link2-exports:
    nix shell github:NixOS/nixpkgs/753cc8a3a87467296ddd1fa93f0cc3e81120ee46#nodejs --command node scripts/link2-exports.mjs --check

check-joint-witness-vectors:
    nix shell github:NixOS/nixpkgs/753cc8a3a87467296ddd1fa93f0cc3e81120ee46#nodejs github:NixOS/nixpkgs/753cc8a3a87467296ddd1fa93f0cc3e81120ee46#b3sum github:NixOS/nixpkgs/753cc8a3a87467296ddd1fa93f0cc3e81120ee46#aiken --command node scripts/joint-witness-vectors.mjs --check

check-empty-next-inceptions:
    nix shell github:NixOS/nixpkgs/753cc8a3a87467296ddd1fa93f0cc3e81120ee46#nodejs github:NixOS/nixpkgs/753cc8a3a87467296ddd1fa93f0cc3e81120ee46#b3sum --command node scripts/empty-next-inceptions.mjs --check

check-inv-bind-frozen-rows:
    nix shell github:NixOS/nixpkgs/753cc8a3a87467296ddd1fa93f0cc3e81120ee46#nodejs --command node scripts/inv-bind-frozen-rows.mjs --check

check-inv-bind-grammar-rows:
    nix shell github:NixOS/nixpkgs/753cc8a3a87467296ddd1fa93f0cc3e81120ee46#nodejs --command node scripts/inv-bind-grammar-rows.mjs --check

check-inv-bind-nested-weight-rows:
    nix shell github:NixOS/nixpkgs/753cc8a3a87467296ddd1fa93f0cc3e81120ee46#nodejs --command node scripts/inv-bind-nested-weight-rows.mjs --check

check-rotation-width-vectors:
    nix shell github:NixOS/nixpkgs/753cc8a3a87467296ddd1fa93f0cc3e81120ee46#nodejs --command node scripts/rotation-width-vectors.mjs --check

check-threshold-spelling-rows:
    nix shell github:NixOS/nixpkgs/753cc8a3a87467296ddd1fa93f0cc3e81120ee46#nodejs --command node scripts/threshold-spelling-rows.mjs --check

check-rival-binder-rows:
    nix shell github:NixOS/nixpkgs/753cc8a3a87467296ddd1fa93f0cc3e81120ee46#nodejs --command node scripts/rival-binder-rows.mjs --check

check-largest-denominator-row:
    nix shell github:NixOS/nixpkgs/753cc8a3a87467296ddd1fa93f0cc3e81120ee46#nodejs --command node scripts/largest-denominator-row.mjs --check

check-nested-weight-vectors:
    nix shell github:NixOS/nixpkgs/753cc8a3a87467296ddd1fa93f0cc3e81120ee46#nodejs --command node scripts/nested-weight-vectors.mjs --check

# #591: the Plutus Data of the January rotation journeys is what the signed fixtures give, signatures verified.
check-january-591-vectors:
    nix shell github:NixOS/nixpkgs/753cc8a3a87467296ddd1fa93f0cc3e81120ee46#nodejs --command node scripts/january-591-vectors.mjs --check

check-checkpoint-datum-vectors:
    nix shell github:NixOS/nixpkgs/753cc8a3a87467296ddd1fa93f0cc3e81120ee46#nodejs --command node scripts/checkpoint-datum-vectors.mjs --check

# #339: the committed writer tests are exactly what the Lean vectors generate; also run in CI by scripts/check-consumer-design.sh.
check-checkpoint-writer-vectors:
    nix shell github:NixOS/nixpkgs/753cc8a3a87467296ddd1fa93f0cc3e81120ee46#nodejs --command node scripts/checkpoint-writer-vectors.mjs --check

# Validate the offered-interface schemas and generate its MkDocs reference.
check-offered-interface:
    nix shell github:NixOS/nixpkgs/753cc8a3a87467296ddd1fa93f0cc3e81120ee46#nodejs github:NixOS/nixpkgs/753cc8a3a87467296ddd1fa93f0cc3e81120ee46#cddl github:NixOS/nixpkgs/753cc8a3a87467296ddd1fa93f0cc3e81120ee46#python3 --command bash scripts/check-offered-interface.sh

# Release script fixture suites — changelog generation, planner control flow,
# and version selection. Same executables CI runs.
ci-release-scripts:
    ./scripts/release/test-changelog
    ./scripts/release/test-plan
    ./scripts/release/test-next-version
    ./scripts/release/test-version-consistency

# The hosted job "Names": the model and contract comparisons against their planted differences, then
# the comparison with a base revision when the map of names differs from its.
check-names-comparison base="origin/main":
    cd lean && nix shell --no-write-lock-file .#lean github:NixOS/nixpkgs/753cc8a3a87467296ddd1fa93f0cc3e81120ee46#bash github:NixOS/nixpkgs/753cc8a3a87467296ddd1fa93f0cc3e81120ee46#coreutils github:NixOS/nixpkgs/753cc8a3a87467296ddd1fa93f0cc3e81120ee46#findutils github:NixOS/nixpkgs/753cc8a3a87467296ddd1fa93f0cc3e81120ee46#git github:NixOS/nixpkgs/753cc8a3a87467296ddd1fa93f0cc3e81120ee46#gnugrep github:NixOS/nixpkgs/753cc8a3a87467296ddd1fa93f0cc3e81120ee46#gnused github:NixOS/nixpkgs/753cc8a3a87467296ddd1fa93f0cc3e81120ee46#jq github:NixOS/nixpkgs/753cc8a3a87467296ddd1fa93f0cc3e81120ee46#perl --command bash names/selftest.sh
    nix shell github:NixOS/nixpkgs/753cc8a3a87467296ddd1fa93f0cc3e81120ee46#bash github:NixOS/nixpkgs/753cc8a3a87467296ddd1fa93f0cc3e81120ee46#coreutils github:NixOS/nixpkgs/753cc8a3a87467296ddd1fa93f0cc3e81120ee46#findutils github:NixOS/nixpkgs/753cc8a3a87467296ddd1fa93f0cc3e81120ee46#git github:NixOS/nixpkgs/753cc8a3a87467296ddd1fa93f0cc3e81120ee46#gnugrep github:NixOS/nixpkgs/753cc8a3a87467296ddd1fa93f0cc3e81120ee46#gnused github:NixOS/nixpkgs/753cc8a3a87467296ddd1fa93f0cc3e81120ee46#jq github:NixOS/nixpkgs/753cc8a3a87467296ddd1fa93f0cc3e81120ee46#perl --command bash lean/names/contracts-selftest.sh
    cd lean && nix shell --no-write-lock-file .#lean github:NixOS/nixpkgs/753cc8a3a87467296ddd1fa93f0cc3e81120ee46#bash github:NixOS/nixpkgs/753cc8a3a87467296ddd1fa93f0cc3e81120ee46#coreutils github:NixOS/nixpkgs/753cc8a3a87467296ddd1fa93f0cc3e81120ee46#findutils github:NixOS/nixpkgs/753cc8a3a87467296ddd1fa93f0cc3e81120ee46#git github:NixOS/nixpkgs/753cc8a3a87467296ddd1fa93f0cc3e81120ee46#gnugrep github:NixOS/nixpkgs/753cc8a3a87467296ddd1fa93f0cc3e81120ee46#gnused github:NixOS/nixpkgs/753cc8a3a87467296ddd1fa93f0cc3e81120ee46#jq github:NixOS/nixpkgs/753cc8a3a87467296ddd1fa93f0cc3e81120ee46#perl --command bash names/since-base.sh {{base}}

# Exact consumer model corpus, simulator, properties and targeted JavaScript mutations.
check-consumer-design:
    nix shell --no-write-lock-file path:./lean#lean nixpkgs#nodejs --command bash scripts/check-consumer-design.sh

# The identities page states the revisions, script hashes and sizes of this generation; every value is recomputed and a difference fails; the same command as the hosted step.
check-identities:
    nix shell github:NixOS/nixpkgs/753cc8a3a87467296ddd1fa93f0cc3e81120ee46#bash github:NixOS/nixpkgs/753cc8a3a87467296ddd1fa93f0cc3e81120ee46#coreutils github:NixOS/nixpkgs/753cc8a3a87467296ddd1fa93f0cc3e81120ee46#diffutils github:NixOS/nixpkgs/753cc8a3a87467296ddd1fa93f0cc3e81120ee46#gnugrep github:NixOS/nixpkgs/753cc8a3a87467296ddd1fa93f0cc3e81120ee46#gnused github:NixOS/nixpkgs/753cc8a3a87467296ddd1fa93f0cc3e81120ee46#gawk github:NixOS/nixpkgs/753cc8a3a87467296ddd1fa93f0cc3e81120ee46#git --command bash scripts/check-identities.sh

# The standalone census judges a blueprint against inventories fixed in its specification: the projection and the full blueprint pass, a lost or a restored group fails.
check-census-inventories:
    ./scripts/check-census-inventories.sh

# The shared checks of the journeys that sign outside the run (the window of a staged bundle, the strict staging phase, the chain-derived readback), with no
# chain: every refusal beside its companion, the signer a stand-in that records whether it was invoked, and the same test run against mutants of the library.
check-journey-guards:
    nix shell github:NixOS/nixpkgs/753cc8a3a87467296ddd1fa93f0cc3e81120ee46#jq github:NixOS/nixpkgs/753cc8a3a87467296ddd1fa93f0cc3e81120ee46#perl --command bash -c './offchain/e2e/test-journey-guards.sh && ./offchain/e2e/test-journey-guards-mutants.sh'

# The user guide's deploy / register / fold workflow against the packaged command: the guide's commands are accepted by its reader, and the reference extracted from a real registration
# receipt is not handed to Bob's fold: the fold is given no reference and finds the booked request on the chain (#631); the old guide is the control, and mutants of the guide must fail the check.
check-registry-journey-guide:
    ckeri="$(nix build --quiet --no-link --no-write-lock-file --print-out-paths ./offchain#ckeri)/bin/ckeri" \
        && old="$(mktemp)" && git show 622fd76a6794e8060820dcdd79e1a32058169233:docs/user/registry-journey.md >"$old" \
        && nix shell nixpkgs#jq nixpkgs#perl --command bash -c './scripts/check-registry-journey-guide.sh "$0" docs/user/registry-journey.md offchain/deployment-test/fixtures/guide-receipts "$1" && ./scripts/test-check-registry-journey-guide-mutants.sh "$0" "$1"' "$ckeri" "$old"
