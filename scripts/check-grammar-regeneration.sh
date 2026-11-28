#!/usr/bin/env bash
# The grammar generators own separate files: scripts/inv-bind-grammar-rows.mjs writes
# inv_bind_grammar.json (13 rows) and the Aiken tests of the grammar, the Python generator
# offchain/test/keri-fixtures/gen_grammar_cases.py writes inv_bind_grammar_frozen.json (35 rows), and
# gen_toplevel_string_cases.py writes inv_bind_toplevel_strings.json (88 rows). Regenerating in either order
# must reproduce every committed corpus byte for byte.
#
# The generators run in a scratch copy of the committed tree (git archive of HEAD), never in the working
# checkout, and the Python generators are pointed at the scratch fixtures whatever FIXTURES_OUT the
# environment holds. The corpora are removed from the copy first: a corpus that exists afterwards was
# written by a generator. The expected bytes are the blobs of HEAD, compared byte for byte with cmp.
# Every preparation and comparison step reports its own failure: the functions below run on the left of
# || (Bash does not stop on an error inside them), so each command carries its own || return.
#
#   bash scripts/check-grammar-regeneration.sh                    # the check, both orders
#   bash scripts/check-grammar-regeneration.sh --with FILE        # over another Python grammar generator
#   bash scripts/check-grammar-regeneration.sh --control          # refused: the Python generator pointed back
#                                                                 # at the JavaScript generator's file
#   bash scripts/check-grammar-regeneration.sh --control-failing  # refused: a generator exits nonzero
#   bash scripts/check-grammar-regeneration.sh --control-preparation # refused: the scratch copy cannot be made
#   bash scripts/check-grammar-regeneration.sh --control-comparison  # refused: the comparison itself fails
#   bash scripts/check-grammar-regeneration.sh --control-inherited-out # passes, and a FIXTURES_OUT inherited from
#                                                                 # the environment stays untouched
#
# Needs python3, node, git, tar, cmp, mktemp and cp on the PATH: a missing tool fails the check.
set -euo pipefail

root=$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)
corpora=(
  offchain/test/keri-fixtures/fixtures/inv_bind_grammar.json
  offchain/test/keri-fixtures/fixtures/inv_bind_grammar_frozen.json
  offchain/test/keri-fixtures/fixtures/inv_bind_toplevel_strings.json
  onchain/lib/cardano_keri/checkpoint/inv_bind_grammar_tests.ak
)
sources=(offchain/test/keri-fixtures scripts onchain/lib/cardano_keri/checkpoint)
scratch_fixtures=offchain/test/keri-fixtures/fixtures

for tool in python3 node git tar cmp mktemp cp rm sed; do
  command -v "$tool" >/dev/null || { echo "check-grammar-regeneration: required tool missing: $tool" >&2; exit 127; }
done

scratch=
trap '[[ -z $scratch ]] || rm -rf "$scratch"' EXIT

# a fresh scratch copy of the committed tree with the corpora removed, the committed blobs of the corpora
# beside it, and an optional Python generator replacing gen_grammar_cases.py in the copy
prepare() {
  local generator=${1:-} corpus
  if [[ -n $scratch ]]; then rm -rf "$scratch" || return 1; fi
  scratch=$(mktemp -d) || return 1
  mkdir "$scratch/tree" "$scratch/committed" || return 1
  (cd "$root" && git archive HEAD -- "${sources[@]}") >"$scratch/tree.tar" || return 1
  tar -x -C "$scratch/tree" -f "$scratch/tree.tar" || return 1
  for corpus in "${corpora[@]}"; do
    mkdir -p "$scratch/committed/$(dirname "$corpus")" || return 1
    (cd "$root" && git show "HEAD:$corpus") >"$scratch/committed/$corpus" || return 1
    rm -f "$scratch/tree/$corpus" || return 1
  done
  if [[ -n $generator ]]; then
    cp -- "$generator" "$scratch/tree/offchain/test/keri-fixtures/gen_grammar_cases.py" || return 1
  fi
}

# the Python generators write into the scratch fixtures, whatever FIXTURES_OUT the environment holds
run_python() {
  (
    cd "$scratch/tree/offchain/test/keri-fixtures" || exit 1
    export FIXTURES_OUT="$scratch/tree/$scratch_fixtures"
    python3 gen_grammar_cases.py >/dev/null || exit 1
    python3 gen_toplevel_string_cases.py >/dev/null || exit 1
  )
}
run_node() { (cd "$scratch/tree" && node scripts/inv-bind-grammar-rows.mjs >/dev/null); }

# 0 when the order reproduces the committed bytes, 1 with the reason on stderr
regenerate() {
  local order=$1 generator=${2:-} corpus status wrong=0
  prepare "$generator" || { echo "check-grammar-regeneration: $order: the scratch copy could not be prepared" >&2; return 1; }
  if [[ $order == python-first ]]; then
    run_python || { echo "check-grammar-regeneration: $order: the Python generators failed" >&2; return 1; }
    run_node || { echo "check-grammar-regeneration: $order: the JavaScript generator failed" >&2; return 1; }
  else
    run_node || { echo "check-grammar-regeneration: $order: the JavaScript generator failed" >&2; return 1; }
    run_python || { echo "check-grammar-regeneration: $order: the Python generators failed" >&2; return 1; }
  fi
  for corpus in "${corpora[@]}"; do
    if [[ ! -f $scratch/tree/$corpus ]]; then
      echo "check-grammar-regeneration: $order: no generator wrote $corpus" >&2
      wrong=1
      continue
    fi
    status=0
    cmp -s "$scratch/committed/$corpus" "$scratch/tree/$corpus" || status=$?
    case $status in
      0) ;;
      1) echo "check-grammar-regeneration: $order: $corpus differs from the committed bytes" >&2; wrong=1 ;;
      *) echo "check-grammar-regeneration: $order: the comparison of $corpus failed (cmp exit $status)" >&2; return 1 ;;
    esac
  done
  if [[ $wrong != 0 ]]; then
    echo "check-grammar-regeneration: $order does not reproduce the committed corpora" >&2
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

# a control that must be refused: it runs the check in a subshell with a prepared environment
refused() {
  local label=$1 log
  shift
  log=$(mktemp) || exit 1
  if "$@" 2>"$log"; then
    cat "$log" >&2
    rm -f "$log"
    echo "check-grammar-regeneration: $label was not refused: the check cannot fail" >&2
    exit 1
  fi
  cat "$log" >&2
  rm -f "$log"
  echo "check-grammar-regeneration: $label refused, as it must be"
}

shim_dir=
cleanup_shims() { if [[ -n $shim_dir ]]; then rm -rf "$shim_dir"; fi; }
trap 'cleanup_shims; [[ -z $scratch ]] || rm -rf "$scratch"' EXIT

case ${1:-} in
  --with)
    both_orders "${2:?usage: --with GENERATOR}"
    ;;
  --control)
    control=$(mktemp)
    sed 's/inv_bind_grammar_frozen\.json/inv_bind_grammar.json/' "$root/offchain/test/keri-fixtures/gen_grammar_cases.py" >"$control"
    refused "the Python generator pointed back at the JavaScript file" both_orders "$control"
    rm -f "$control"
    ;;
  --control-failing)
    control=$(mktemp)
    printf 'import sys\nsys.exit(3)\n' >"$control"
    refused "a generator that exits nonzero" both_orders "$control"
    rm -f "$control"
    ;;
  --control-preparation)
    # the scratch copy cannot be made: tar fails
    shim_dir=$(mktemp -d)
    printf '#!/bin/sh\nexit 1\n' >"$shim_dir/tar"
    chmod +x "$shim_dir/tar"
    refused "a scratch copy that cannot be prepared" env PATH="$shim_dir:$PATH" bash "$0" --internal-check
    ;;
  --control-comparison)
    # the comparison itself fails (cmp answers trouble, exit 2): neither equal nor different
    shim_dir=$(mktemp -d)
    printf '#!/bin/sh\nexit 2\n' >"$shim_dir/cmp"
    chmod +x "$shim_dir/cmp"
    refused "a comparison that fails" env PATH="$shim_dir:$PATH" bash "$0" --internal-check
    ;;
  --control-inherited-out)
    # a FIXTURES_OUT inherited from the environment is a disposable sentinel: the check passes, and the
    # sentinel stays untouched
    sentinel=$(mktemp -d)
    both=0
    FIXTURES_OUT=$sentinel both_orders || both=1
    left=$(ls -A "$sentinel" | wc -l)
    rm -rf "$sentinel"
    if [[ $both != 0 ]]; then echo "check-grammar-regeneration: the check failed with FIXTURES_OUT set" >&2; exit 1; fi
    if [[ $left != 0 ]]; then echo "check-grammar-regeneration: a generator wrote into the inherited FIXTURES_OUT ($left entries)" >&2; exit 1; fi
    echo "check-grammar-regeneration: an inherited FIXTURES_OUT stayed untouched, and the corpora reproduce"
    ;;
  --internal-check | "")
    both_orders
    ;;
  *)
    echo "usage: check-grammar-regeneration.sh [--with GENERATOR | --control | --control-failing | --control-preparation | --control-comparison | --control-inherited-out]" >&2
    exit 2
    ;;
esac
