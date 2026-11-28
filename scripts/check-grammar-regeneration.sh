#!/usr/bin/env bash
# The grammar generators own separate files: scripts/inv-bind-grammar-rows.mjs writes
# inv_bind_grammar.json (13 rows) and the Aiken tests of the grammar, the Python generator
# offchain/test/keri-fixtures/gen_grammar_cases.py writes inv_bind_grammar_frozen.json (35 rows), and
# gen_toplevel_string_cases.py writes inv_bind_toplevel_strings.json (88 rows). Regenerating in either order
# must reproduce every committed corpus byte for byte.
#
# The generators run in a scratch copy of the committed tree (git archive of HEAD), never in the working
# checkout, so nothing of the working tree is read or written, and the outputs are removed from the copy
# before each run: a corpus that exists afterwards was written by a generator. The expected bytes are the
# blobs of HEAD. Every step reports its own failure.
#
#   bash scripts/check-grammar-regeneration.sh                  # the check, both orders
#   bash scripts/check-grammar-regeneration.sh --with FILE      # over another Python grammar generator (a path)
#   bash scripts/check-grammar-regeneration.sh --control        # refused when the Python generator is pointed
#                                                               # back at the JavaScript generator's file
#   bash scripts/check-grammar-regeneration.sh --control-failing # refused when a generator exits nonzero
#
# Needs python3, node, git, tar and sha256sum on the PATH: a missing tool fails the check, it never skips it.
set -euo pipefail

root=$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)
corpora=(
  offchain/test/keri-fixtures/fixtures/inv_bind_grammar.json
  offchain/test/keri-fixtures/fixtures/inv_bind_grammar_frozen.json
  offchain/test/keri-fixtures/fixtures/inv_bind_toplevel_strings.json
  onchain/lib/cardano_keri/checkpoint/inv_bind_grammar_tests.ak
)
sources=(offchain/test/keri-fixtures scripts onchain/lib/cardano_keri/checkpoint)

for tool in python3 node git tar sha256sum mktemp; do
  command -v "$tool" >/dev/null || { echo "check-grammar-regeneration: required tool missing: $tool" >&2; exit 127; }
done

# the committed bytes of the corpora, one digest line each
committed=$(cd "$root" && for corpus in "${corpora[@]}"; do
  printf '%s  %s\n' "$(git show "HEAD:$corpus" | sha256sum | cut -d' ' -f1)" "$corpus"
done)

scratch=
trap '[[ -z $scratch ]] || rm -rf "$scratch"' EXIT

# a fresh scratch copy of the committed tree with the corpora removed, and an optional Python generator
# replacing gen_grammar_cases.py in it
fresh_copy() {
  [[ -z $scratch ]] || rm -rf "$scratch"
  scratch=$(mktemp -d)
  (cd "$root" && git archive HEAD -- "${sources[@]}") | tar -x -C "$scratch"
  for corpus in "${corpora[@]}"; do rm -f "$scratch/$corpus"; done
  if [[ -n ${1:-} ]]; then cp -- "$1" "$scratch/offchain/test/keri-fixtures/gen_grammar_cases.py"; fi
}

run_python() { (cd "$scratch/offchain/test/keri-fixtures" && python3 gen_grammar_cases.py >/dev/null && python3 gen_toplevel_string_cases.py >/dev/null); }
run_node() { (cd "$scratch" && node scripts/inv-bind-grammar-rows.mjs >/dev/null); }

# 0 when the order reproduces the committed bytes, 1 with the reason on stderr
regenerate() {
  local order=$1 generator=${2:-} produced corpus
  fresh_copy "$generator"
  if [[ $order == python-first ]]; then
    run_python || { echo "check-grammar-regeneration: $order: the Python generators failed" >&2; return 1; }
    run_node || { echo "check-grammar-regeneration: $order: the JavaScript generator failed" >&2; return 1; }
  else
    run_node || { echo "check-grammar-regeneration: $order: the JavaScript generator failed" >&2; return 1; }
    run_python || { echo "check-grammar-regeneration: $order: the Python generators failed" >&2; return 1; }
  fi
  # a corpus no generator wrote is reported as such in the comparison below, beside what the others wrote
  produced=$(cd "$scratch" && for corpus in "${corpora[@]}"; do
    if [[ -f $corpus ]]; then
      printf '%s  %s\n' "$(sha256sum < "$corpus" | cut -d' ' -f1)" "$corpus" || exit 1
    else
      printf '%s  %s\n' NOT-WRITTEN "$corpus"
    fi
  done) || { echo "check-grammar-regeneration: $order: the digests could not be taken" >&2; return 1; }
  if [[ $produced != "$committed" ]]; then
    echo "check-grammar-regeneration: $order does not reproduce the committed corpora:" >&2
    diff <(echo "$committed") <(echo "$produced") >&2 || true
    return 1
  fi
  echo "check-grammar-regeneration: $order reproduces the committed corpora byte for byte (${#corpora[@]} files)"
}

# both orders, each reported; 0 only when both pass
both_orders() {
  local generator=${1:-} status=0
  regenerate python-first "$generator" || status=1
  regenerate js-first "$generator" || status=1
  return $status
}

case ${1:-} in
  --with)
    both_orders "${2:?usage: --with GENERATOR}"
    ;;
  --control)
    # the Python grammar generator pointed back at the JavaScript generator's destination: the check must fail
    control=$(mktemp)
    sed 's/inv_bind_grammar_frozen\.json/inv_bind_grammar.json/' "$root/offchain/test/keri-fixtures/gen_grammar_cases.py" >"$control"
    if both_orders "$control" 2>"$control.err"; then
      rm -f "$control" "$control.err"
      echo "check-grammar-regeneration: the control was not refused in either order: the check cannot fail" >&2
      exit 1
    fi
    cat "$control.err" >&2
    rm -f "$control" "$control.err"
    echo "check-grammar-regeneration: control refused, as it must be"
    ;;
  --control-failing)
    # a generator that exits nonzero without writing: the check must fail, in both orders
    control=$(mktemp)
    printf 'import sys\nsys.exit(3)\n' >"$control"
    if both_orders "$control" 2>"$control.err"; then
      rm -f "$control" "$control.err"
      echo "check-grammar-regeneration: a failing generator was not refused: the check cannot fail" >&2
      exit 1
    fi
    cat "$control.err" >&2
    rm -f "$control" "$control.err"
    echo "check-grammar-regeneration: failing generator refused, as it must be"
    ;;
  "")
    both_orders
    ;;
  *)
    echo "usage: check-grammar-regeneration.sh [--with GENERATOR | --control | --control-failing]" >&2
    exit 2
    ;;
esac
