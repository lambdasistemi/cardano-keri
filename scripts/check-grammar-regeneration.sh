#!/usr/bin/env bash
# The two grammar generators own separate files: scripts/inv-bind-grammar-rows.mjs writes
# inv_bind_grammar.json (13 rows) and the Aiken tests of the grammar, the Python generator
# offchain/test/keri-fixtures/gen_grammar_cases.py writes inv_bind_grammar_frozen.json (35 rows), and
# gen_toplevel_string_cases.py writes inv_bind_toplevel_strings.json (88 rows). Regenerating in either order
# must leave every committed corpus byte for byte as it is.
#
#   bash scripts/check-grammar-regeneration.sh            # the check, both orders
#   bash scripts/check-grammar-regeneration.sh --with FILE # the check over another Python grammar generator
#   bash scripts/check-grammar-regeneration.sh --control  # the check refused when the Python generator is
#                                                         # pointed back at the JavaScript generator's file
#
# Needs python3 and node on the PATH: a missing tool fails the check, it never skips it.
set -euo pipefail

root=$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)
fixtures=$root/offchain/test/keri-fixtures
corpora=(
  offchain/test/keri-fixtures/fixtures/inv_bind_grammar.json
  offchain/test/keri-fixtures/fixtures/inv_bind_grammar_frozen.json
  offchain/test/keri-fixtures/fixtures/inv_bind_toplevel_strings.json
  onchain/lib/cardano_keri/checkpoint/inv_bind_grammar_tests.ak
)

for tool in python3 node sha256sum git; do
  command -v "$tool" >/dev/null || { echo "check-grammar-regeneration: required tool missing: $tool" >&2; exit 127; }
done

digest() { (cd "$root" && sha256sum "${corpora[@]}"); }

# run the generators in the given order against the tree, then compare with the committed digests
regenerate() {
  local order=$1 python_grammar=$2 before after
  before=$(digest)
  if [[ $order == python-first ]]; then
    (cd "$fixtures" && python3 "$python_grammar" >/dev/null && python3 gen_toplevel_string_cases.py >/dev/null)
    (cd "$root" && node scripts/inv-bind-grammar-rows.mjs >/dev/null)
  else
    (cd "$root" && node scripts/inv-bind-grammar-rows.mjs >/dev/null)
    (cd "$fixtures" && python3 "$python_grammar" >/dev/null && python3 gen_toplevel_string_cases.py >/dev/null)
  fi
  after=$(digest)
  if [[ $before != "$after" ]]; then
    echo "check-grammar-regeneration: $order changed a committed corpus:" >&2
    diff <(echo "$before") <(echo "$after") >&2 || true
    return 1
  fi
  echo "check-grammar-regeneration: $order leaves the committed corpora byte for byte (${#corpora[@]} files)"
}

restore() { (cd "$root" && git checkout -- "${corpora[@]}" 2>/dev/null) || true; }

if [[ ${1:-} == --with ]]; then
  # the check over a given Python grammar generator (a file in offchain/test/keri-fixtures), in the first order
  trap restore EXIT
  generator=${2:?usage: --with GENERATOR}
  status=0
  regenerate python-first "$generator" || status=1
  restore
  regenerate js-first "$generator" || status=1
  exit $status
fi

if [[ ${1:-} == --control ]]; then
  # the Python grammar generator pointed back at the JavaScript generator's destination: the check must fail
  control=$fixtures/.gen_grammar_cases.control.py
  sed 's/inv_bind_grammar_frozen\.json/inv_bind_grammar.json/' "$fixtures/gen_grammar_cases.py" >"$control"
  trap 'rm -f "$control"; restore' EXIT
  status=0
  regenerate python-first "$(basename "$control")" 2>"${TMPDIR:-/tmp}/grammar-control.err" || status=1
  restore
  regenerate js-first "$(basename "$control")" 2>>"${TMPDIR:-/tmp}/grammar-control.err" || status=1
  if [[ $status == 0 ]]; then
    echo "check-grammar-regeneration: the control was not refused in either order: the check cannot fail" >&2
    exit 1
  fi
  cat "${TMPDIR:-/tmp}/grammar-control.err"
  echo "check-grammar-regeneration: control refused, as it must be"
  exit 0
fi

trap restore EXIT
status=0
regenerate python-first gen_grammar_cases.py || status=1
regenerate js-first gen_grammar_cases.py || status=1
exit $status
