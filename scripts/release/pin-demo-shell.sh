#!/usr/bin/env bash
# Keep in our cache what the demo shell of the released commit needs. The cache deletes what was used least recently; a pin keeps a path and all that it
# refers to. Two pins, each kept for the last two releases pinned:
#   cardano-keri-demo-shell       the package `demo` of offchain, with all it runs on
#   cardano-keri-demo-evaluation  what Nix builds while it evaluates that package (its imports from derivation), held by one path that refers to all of them
# Nix names those itself (`trace-import-from-derivation`), also the ones already built, so the list is not written here and cannot go stale.
# The cache counts pins in the order they are made, not by version: an old release run again takes the place of the older of the two.
# Only the pushed tag v<version of this tree> is pinned. A release does not fail for the cache: what cannot be done is said in one line, and the exit is 0.
#
#   pin-demo-shell.sh [TREE]   the tree of the released commit, default this one
set -euo pipefail

cache=paolino
keep=2
tree=$(cd "${1:-$(dirname "${BASH_SOURCE[0]}")/../..}" && pwd)

# the token is for cachix alone: nothing else started here inherits it
unset token
token=${CACHIX_AUTH_TOKEN:-}
unset CACHIX_AUTH_TOKEN

skip() {
    echo "::warning::the demo shell is not pinned in the cache: $*"
    exit 0
}

[ -n "$token" ] || skip "this run has no cache token"
version=$("$tree/scripts/release/version") || skip "the version of this tree could not be read"
[ "${GITHUB_REF_NAME:-}" = "v$version" ] || skip "the pushed tag '${GITHUB_REF_NAME:-}' is not v$version, the version of this tree"
cd "$tree"
work=$(mktemp -d) || skip "no temporary folder"
trap 'rm -rf "$work"' EXIT

flags=(--extra-experimental-features 'nix-command flakes' --no-write-lock-file)

demo=$(nix build "${flags[@]}" --no-link --print-out-paths ./offchain#demo) || skip "the demo shell did not build"

# not answered from the evaluation cache: an answer found there names no import
nix eval "${flags[@]}" --raw --option trace-import-from-derivation true --option eval-cache false ./offchain#demo.drvPath >/dev/null 2>"$work/trace" ||
    skip "the evaluation of the demo shell failed: $(tail -n 1 "$work/trace")"
mapfile -t imports < <(sed -n "s/^warning: built '\(.*\)' during evaluation due to an import from derivation\$/\1/p" "$work/trace" | sort -u)
# the flake has such imports: none named means they are no longer listed this way
[ "${#imports[@]}" -gt 0 ] || skip "Nix named no import from derivation of the demo shell"
outputs=$(nix path-info "${flags[@]}" "${imports[@]}") || skip "the outputs of the imports from derivation could not be read"

# shellcheck disable=SC2016 # the builder's shell expands $listed and $out, not this one
evaluation=$(OUTPUTS=$outputs nix build "${flags[@]}" --no-link --print-out-paths --impure --expr '
  derivation {
    name = "cardano-keri-demo-evaluation";
    system = builtins.currentSystem;
    builder = "/bin/sh";
    args = [ "-c" "echo \"$listed\" >$out" ];
    listed = map builtins.storePath (builtins.filter (word: builtins.isString word && word != "") (builtins.split "[[:space:]]+" (builtins.getEnv "OUTPUTS")));
  }') || skip "the path that holds the evaluation's outputs could not be made"

CACHIX_AUTH_TOKEN=$token cachix push "$cache" "$demo" "$evaluation" || skip "the push to the cache failed"

pin() { # pin NAME PATH
    CACHIX_AUTH_TOKEN=$token cachix pin "$cache" "$1" "$2" --keep-revisions "$keep" || return 1
    echo "pinned $1 $2"
}
pin cardano-keri-demo-shell "$demo" || skip "cachix could not pin cardano-keri-demo-shell (the token may not be allowed to pin)"
if ! pin cardano-keri-demo-evaluation "$evaluation"; then
    echo "::warning::the demo shell is pinned in the cache, its evaluation is not: cachix could not pin cardano-keri-demo-evaluation, so opening the shell may later build what evaluating it needs"
    exit 0
fi
echo "kept for the last $keep releases pinned: the demo shell and the ${#imports[@]} imports from derivation of its evaluation"
