#!/usr/bin/env bash
# The vendored model outputs of the conviction tests are what a fresh Lean run at the checked-out lean/
# produces, byte for byte (specs/573-conviction/model/PIN.md). Needs `lean` on PATH:
#   nix shell --no-write-lock-file path:./lean#lean --command scripts/check-conviction-model-pin.sh
set -euo pipefail
root=$(cd "$(dirname "$0")/.." && pwd)
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
"$root/scripts/conviction-model-run.sh" "$work"
status=0
for f in checkpoint-rival-validity-vectors rotation-admission threshold-group-rows; do
  if cmp -s "$work/$f.json" "$root/specs/573-conviction/model/$f.json"; then
    echo "pin: $f.json equals a fresh run ($(sha256sum "$work/$f.json" | cut -d' ' -f1))"
  else
    echo "pin: $f.json differs from a fresh run" >&2
    status=1
  fi
  grep -q "$(sha256sum "$work/$f.json" | cut -d' ' -f1)" "$root/specs/573-conviction/model/PIN.md" || {
    echo "pin: PIN.md does not record the digest of $f.json" >&2
    status=1
  }
done
exit $status
