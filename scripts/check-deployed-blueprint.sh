#!/usr/bin/env bash
# The committed blueprint of the deployed generation is the projection of the blueprint of the sources it was deployed from,
# and the check can fail: the controls add an excluded validator, a description, an unused definition back, remove a kept
# validator and alter a compiled program, and each must be detected.
#
# The sources are those of the revision named below on main: the validators of the deployed generation were not changed
# since it was deployed (the later changes of main are tests, vectors and the model), so the blueprint of that revision
# has the programs, hashes and parameter schemas the registries of the deployed generation were created from.
set -euo pipefail
root=$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)
revision=811be82cf0fa3a6d7bce24e2e33ee2aaf2e03eab
if ! git -C "$root" cat-file -e "$revision^{commit}" 2>/dev/null; then
  git -C "$root" fetch --quiet origin "$revision"
fi
full=$(nix build --no-link --print-out-paths --no-write-lock-file "git+file://$root?rev=$revision&dir=offchain#plutus-blueprint")
nix shell github:NixOS/nixpkgs/753cc8a3a87467296ddd1fa93f0cc3e81120ee46#nodejs --command node "$root/scripts/deployed-blueprint.mjs" --self-test "$full"
