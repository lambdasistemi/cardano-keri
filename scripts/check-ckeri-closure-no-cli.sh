#!/usr/bin/env bash
set -euo pipefail

# The tools this check runs: a missing one fails the check, it never reports a closure it did not read.
for tool in nix-store realpath dirname; do
  command -v "$tool" >/dev/null || { echo "ckeri closure check: required tool missing: $tool" >&2; exit 127; }
done

ckeri="$(realpath -- "${1:?usage: check-ckeri-closure-no-cli.sh CKERI}")"
package_root="$(dirname -- "$(dirname -- "$ckeri")")"

if [[ ! -x "$ckeri" ]]; then
  printf 'ckeri closure check: executable is missing: %s\n' "$ckeri" >&2
  exit 1
fi

# the query's own status counts: a process substitution would discard it
if ! closure_text="$(nix-store --query --requisites "$package_root")"; then
  printf 'ckeri closure check: the closure of %s could not be queried\n' "$package_root" >&2
  exit 1
fi
mapfile -t closure <<<"$closure_text"
if [[ -z "$closure_text" || ${#closure[@]} -eq 0 ]]; then
  printf 'ckeri closure check: the closure of %s is empty\n' "$package_root" >&2
  exit 1
fi
for store_path in "${closure[@]}"; do
  if [[ -x "$store_path/bin/cardano-cli" ]]; then
    printf 'ckeri closure check: forbidden cardano-cli runtime dependency: %s\n' \
      "$store_path" >&2
    exit 1
  fi
done

printf 'ckeri closure check: cardano-cli absent from %s (%d closure paths inspected)\n' \
  "$package_root" "${#closure[@]}"
