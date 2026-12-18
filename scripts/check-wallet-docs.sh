#!/usr/bin/env bash
# The wallet page of the documentation is the page cardano-wallet-tools renders for its own tree, with the words `ckeri wallet` for the invocation, included
# unchanged. This check fails when docs/wallet.md differs from what the built `wallet-docs` prints, and proves it can fail: a copy of the page with one line removed,
# and one with one word changed, must each be found different.
#
#   check-wallet-docs.sh WALLET_DOCS PAGE
set -euo pipefail

program=${1:?usage: check-wallet-docs.sh WALLET_DOCS PAGE}
page=${2:?}

scratch=$(mktemp -d)
trap 'rm -rf "$scratch"' EXIT

"$program" >"$scratch/generated"
if ! [ -s "$scratch/generated" ]; then
  echo "setup: wallet-docs printed nothing" >&2
  exit 2
fi

if ! diff -u "$page" "$scratch/generated" >"$scratch/difference"; then
  echo "$page is not the page of the mounted wallet tree:" >&2
  head -n 40 "$scratch/difference" >&2
  echo "regenerate it with: wallet-docs > docs/wallet.md" >&2
  exit 1
fi

# controls: the same comparison finds a page with a line gone, and a page with a word changed
sed '10d' "$page" >"$scratch/damaged"
if diff -q "$scratch/damaged" "$scratch/generated" >/dev/null; then
  echo "control failed: a page with a line removed compares equal to the generated page" >&2
  exit 1
fi
sed '10s/[A-Za-z][A-Za-z]*/CHANGED/' "$page" >"$scratch/changed"
if diff -q "$scratch/changed" "$scratch/generated" >/dev/null; then
  echo "control failed: a page with a word changed compares equal to the generated page" >&2
  exit 1
fi
if ! grep -q 'ckeri wallet' "$scratch/generated"; then
  echo "control failed: the generated page does not name the invocation ckeri wallet" >&2
  exit 1
fi

echo "wallet docs: docs/wallet.md is the page of the mounted wallet tree"
