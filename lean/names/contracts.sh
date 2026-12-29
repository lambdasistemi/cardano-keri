#!/usr/bin/env bash
# Whether two checkouts of this repository compile to the same contracts: title, hash and
# compiledCode of every script of the blueprint the offchain flake builds.
# usage: contracts.sh OLD-REPO NEW-REPO      Exit 0: equal; 1: a script differs, and is named.
set -euo pipefail
(( $# == 2 )) || { echo "usage: contracts.sh OLD-REPO NEW-REPO" >&2; exit 2; }
tmp=$(mktemp -d)
trap 'rm -rf -- "$tmp"' EXIT

# The scripts of one checkout, one line each.
listed() { # checkout file
    local blueprint
    blueprint=$(nix build --no-write-lock-file --no-link --print-out-paths \
        "git+file://$(cd "$1" && pwd)?dir=offchain#plutus-blueprint")
    jq -r '.validators[] | [.title, .hash, .compiledCode] | @tsv' "$blueprint" | LC_ALL=C sort > "$2"
    [ -s "$2" ] || { echo "contracts: no script in the blueprint of $1" >&2; exit 2; }
}
listed "$1" "$tmp/old"
listed "$2" "$tmp/new"

LC_ALL=C comm -3 "$tmp/old" "$tmp/new" | sed 's/^\t//' | cut -f1 | LC_ALL=C sort -u > "$tmp/differing"
if [ -s "$tmp/differing" ]; then
    while read -r title; do echo "differs contract $title"; done < "$tmp/differing"
    exit 1
fi
echo "compared $(wc -l < "$tmp/new") scripts: every title, hash and compiledCode equal"
