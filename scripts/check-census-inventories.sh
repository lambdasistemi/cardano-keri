#!/usr/bin/env bash
# The standalone census judges the groups of a blueprint against two inventories fixed in its specification, the groups of
# the committed projection and the groups of the full blueprint of the same sources, and never against the artifact itself.
# This runs the standalone entry point (the hosted census's own scan) over five blueprints: the projection and the full
# blueprint of the pinned sources must pass; each of the example consumer lost from either, and the seeding policy restored
# to the projection, must fail.
set -euo pipefail
root=$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)
revision=811be82cf0fa3a6d7bce24e2e33ee2aaf2e03eab
if ! git -C "$root" cat-file -e "$revision^{commit}" 2>/dev/null; then
  git -C "$root" fetch --quiet origin "$revision"
fi
full=$(nix build --no-link --print-out-paths --no-write-lock-file "git+file://$root?rev=$revision&dir=offchain#plutus-blueprint")
control=$(cd "$root/offchain" && nix build --quiet --no-write-lock-file --no-link --print-out-paths .#s254r-derived-controls)/bin/s254r-derived-controls
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
nix shell github:NixOS/nixpkgs/753cc8a3a87467296ddd1fa93f0cc3e81120ee46#nodejs --command node "$root/scripts/census-inventory-variants.mjs" "$full" "$root/offchain/deployed-generation/plutus.json" "$work"
failures=0
for variant in projected full projected-without-example-consumer full-without-example-consumer projected-with-seeding-policy; do
  case $variant in projected | full) expect=pass ;; *) expect=fail ;; esac
  if KERI_CHECKPOINT_BLUEPRINT="$work/$variant.json" "$control" scan --root "$root" > "$work/$variant.log" 2>&1; then got=pass; else got=fail; fi
  echo "inventory $variant: expected $expect, got $got"
  [[ $got == "$expect" ]] || { failures=$((failures + 1)); tail -3 "$work/$variant.log" >&2; }
done
[[ $failures == 0 ]]
