#!/usr/bin/env bash
# #656: which pull requests need the Onchain (Aiken) jobs, and the paths those jobs never read.
#
#   onchain-scope.sh --from-git     decide from the pull request's changed paths (env EVENT_NAME, BASE_SHA, HEAD_SHA);
#                                   writes run=true|false to $GITHUB_OUTPUT when set, and prints it
#   onchain-scope.sh --decide       the same decision from changed paths on standard input, one per line
#   onchain-scope.sh --prune [dir]  delete the paths below from a checkout (default: the current directory)
#   onchain-scope.sh --self-test    the decision and the prune against their controls
#
# The skippable set is what the steps of the Onchain (Aiken) jobs do not read. It was derived by running every step under strace and listing the repository paths
# opened, statted or listed (aiken, node, git, the drift scripts, the mutation controls), then taking the top-level paths that none of them touched. Each job prunes
# these paths from its checkout before its first step, so the steps run on every pull request and every push without them: a step that starts reading one of them
# fails there, not later in a pull request that skipped the jobs. Anything not named here, `.github/` and `scripts/` included, is read or unknown and runs the jobs.
set -euo pipefail

skippable_dirs=(docs skills specs spikes deploy vetting overrides .specify)
skippable_files=(README.md CHANGELOG.md AGENTS.md discussion.md system-discussion.md mkdocs.yml spec1.png)

is_skippable() {
  local path=$1 d f
  for d in "${skippable_dirs[@]}"; do [[ "$path" == "$d"/* ]] && return 0; done
  for f in "${skippable_files[@]}"; do [[ "$path" == "$f" ]] && return 0; done
  return 1
}

# Reads changed paths on standard input. Prints "run=true" or "run=false" and the reason on standard error.
decide() {
  local total=0 needed=0 path
  local -a shown=()
  while IFS= read -r path; do
    [[ -n "$path" ]] || continue
    total=$((total + 1))
    if ! is_skippable "$path"; then
      needed=$((needed + 1))
      [[ ${#shown[@]} -lt 10 ]] && shown+=("$path")
    fi
  done
  if [[ $total -eq 0 ]]; then
    echo "no changed path was listed: running the jobs" >&2
    echo "run=true"
  elif [[ $needed -eq 0 ]]; then
    echo "all $total changed paths are outside what the jobs read: skipping them" >&2
    echo "run=false"
  else
    echo "$needed of $total changed paths are read by the jobs or unknown (first ones: ${shown[*]}): running them" >&2
    echo "run=true"
  fi
}

prune() {
  local dir=${1:-.} d f
  cd "$dir"
  for d in "${skippable_dirs[@]}"; do rm -rf -- "./$d"; done
  for f in "${skippable_files[@]}"; do rm -f -- "./$f"; done
}

from_git() {
  local result
  if [[ "${EVENT_NAME:-}" != pull_request ]]; then
    echo "event ${EVENT_NAME:-unset}: running the jobs" >&2
    result="run=true"
  else
    : "${BASE_SHA:?}" "${HEAD_SHA:?}"
    # --no-renames: a moved file is listed under both paths, so a file moved out of what the jobs read still counts
    result=$(git diff --no-renames --name-only "$BASE_SHA...$HEAD_SHA" | decide)
  fi
  echo "$result"
  [[ -z "${GITHUB_OUTPUT:-}" ]] || echo "$result" >>"$GITHUB_OUTPUT"
}

self_test() {
  local failures=0 name expected got
  expect() { # name, expected, paths...
    name=$1; expected=$2; shift 2
    got=$(printf '%s\n' "$@" | decide 2>/dev/null)
    if [[ "$got" == "run=$expected" ]]; then echo "ok   $name"; else echo "FAIL $name: wanted run=$expected, got $got"; failures=$((failures + 1)); fi
  }
  expect "documentation only skips" false docs/demos/registration-rehearsal.md docs/index.md README.md
  expect "skill text only skips" false skills/ckeri/SKILL.md
  expect "a validator runs the jobs" true onchain/validators/cage.ak
  expect "one validator among documents runs the jobs" true docs/index.md onchain/validators/cage.ak
  expect "the workflow itself runs the jobs" true .github/workflows/ci.yml
  expect "a script runs the jobs" true scripts/joint-witness-vectors.mjs
  expect "a generated corpus runs the jobs" true lean/application-vectors.json
  expect "a fixture runs the jobs" true offchain/test/keri-fixtures/fixtures/registration.json
  expect "a markdown file inside onchain runs the jobs" true onchain/README.md
  expect "a directory that only starts with a skippable name runs the jobs" true docs-extra/page.md
  expect "an unknown top-level path runs the jobs" true something-new/file
  expect "no changed path runs the jobs" true
  # the prune removes exactly the named paths and nothing else
  local tree
  tree=$(mktemp -d)
  mkdir -p "$tree"/{docs,skills/x,onchain,scripts,offchain}
  touch "$tree"/{docs/a.md,skills/x/SKILL.md,README.md,mkdocs.yml,onchain/a.ak,scripts/s.sh,offchain/b.hs}
  (prune "$tree")
  if [[ ! -e "$tree/docs" && ! -e "$tree/skills" && ! -e "$tree/README.md" && ! -e "$tree/mkdocs.yml" && -f "$tree/onchain/a.ak" && -f "$tree/scripts/s.sh" && -f "$tree/offchain/b.hs" ]]; then
    echo "ok   prune removes the named paths and keeps the others"
  else
    echo "FAIL prune"; failures=$((failures + 1))
  fi
  rm -rf "$tree"
  # --from-git on a small repository of its own, the path a pull request takes: git's rename detection names only the new path of a moved file
  local repo base self
  self=$(realpath "${BASH_SOURCE[0]}")
  repo=$(mktemp -d)
  g() { GIT_CONFIG_GLOBAL=/dev/null GIT_CONFIG_SYSTEM=/dev/null git -C "$repo" -c user.name=self-test -c user.email=self-test@example.invalid "$@"; }
  moved() { # moved name, expected, from, to: commit a move of one file and decide from git
    g mv "$3" "$4" && g commit -qm "$1"
    got=$(cd "$repo" && GIT_CONFIG_GLOBAL=/dev/null GIT_CONFIG_SYSTEM=/dev/null EVENT_NAME=pull_request BASE_SHA="$base" HEAD_SHA="$(g rev-parse HEAD)" GITHUB_OUTPUT="$repo/.output" bash "$self" --from-git 2>/dev/null)
    if [[ "$got" == "run=$2" && "$(<"$repo/.output")" == "run=$2" ]]; then echo "ok   $1"; else echo "FAIL $1: wanted run=$2, got $got"; failures=$((failures + 1)); fi
    g reset -q --hard "$base" && rm -f "$repo/.output"
  }
  g init -q
  mkdir -p "$repo/onchain" "$repo/docs"
  seq 50 >"$repo/onchain/v.ak"
  seq 100 150 >"$repo/docs/p.md"
  g add . && g commit -qm base
  base=$(g rev-parse HEAD)
  moved "a file moved out of onchain into the documents runs the jobs" true onchain/v.ak docs/v.md
  moved "a file moved within the documents skips" false docs/p.md docs/q.md
  rm -rf "$repo"
  # every skippable name is a plain top-level name: a slash or a glob would make the prefix test below it unsound
  for name in "${skippable_dirs[@]}" "${skippable_files[@]}"; do
    case "$name" in */* | *'*'* | *'?'* | '') echo "FAIL skippable name '$name' is not a plain top-level name"; failures=$((failures + 1)) ;; esac
  done
  [[ $failures -eq 0 ]] || { echo "$failures self-test failure(s)"; exit 1; }
  echo "self-test passed"
}

case "${1:-}" in
  --from-git) from_git ;;
  --decide) decide ;;
  --prune) prune "${2:-.}" ;;
  --self-test) self_test ;;
  *) echo "usage: $0 --from-git | --decide | --prune [dir] | --self-test" >&2; exit 2 ;;
esac
