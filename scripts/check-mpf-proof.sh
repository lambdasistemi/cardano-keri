#!/usr/bin/env bash
# The two MPF proof fixtures each run as exactly one passing test, and the fetched MPF package has the v2.1.0 miss() surface.
#   check-mpf-proof.sh --names                    the fixture test names, one a line
#   check-mpf-proof.sh ONCHAIN_DIR RESULTS.json…  the check, over what `aiken check` printed without a terminal
set -euo pipefail
names=(leaf_fork_common_prefix terminal_fork_non_empty_prefix)
if [[ ${1:-} == --names ]]; then
  printf '%s\n' "${names[@]}"
  exit 0
fi
onchain=${1:?usage: check-mpf-proof.sh ONCHAIN_DIR RESULTS.json...}
shift
[[ $# -gt 0 ]] || { echo "mpf-proof-check: no results file given" >&2; exit 2; }
for name in "${names[@]}"; do
  jq -es --arg name "$name" '
    [.[].modules[].tests[] | select(.title == $name)] as $selected
    | if ($selected | length) != 1 then
        error("mpf-proof-check: " + $name + " selected " + ($selected | length | tostring) + " tests, expected exactly 1")
      elif $selected[0].status != "pass" then
        error("mpf-proof-check: " + $name + " failed: " + ($selected[0].assertion // "-") + " " + (($selected[0].traces // []) | join(" | ")))
      else true end
  ' "$@" >/dev/null || { echo "mpf-proof-check: $name did not pass" >&2; exit 1; }
  echo "mpf-proof-check: $name pass"
done
package=$onchain/build/packages/aiken-lang-merkle-patricia-forestry/lib/aiken/merkle-patricia-forestry.ak
grep -Fq "pub fn miss(" "$package" || {
  echo "mpf-proof-check: cached MPF package does not expose pub fn miss( (v2.1.0 surface absent)" >&2
  exit 1
}
echo "mpf-proof-check: miss() surface present"
