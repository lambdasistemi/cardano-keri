#!/usr/bin/env bash
# `ckeri --version` names the version and the commit the executable was built from: its first row is
# `ckeri VERSION (commit COMMIT)`, where COMMIT is the commit of the tree that was built (a commit of 40 hexadecimal digits, or the same
# followed by -dirty when the tree had uncommitted changes), and its second row is the wallet library's, which `check-wallet-help-equality.sh` reads.
#
# Refused, each by name: a version that prints no commit, a placeholder in the commit's place, a commit that is not the one the build stands at, another
# version, and a program that prints other than two rows.
#
#   check-ckeri-version.sh CKERI VERSION COMMIT
#   check-ckeri-version.sh --self-test CKERI VERSION COMMIT
#
# The self-test wraps the real `ckeri` so that it is altered in one way at a time and counts a defect as found only when the check ran and gave the diagnostic of that
# defect; it then runs the same controls against a check that accepts everything and one that is missing, and requires each of those to be found out.
set -euo pipefail

self=${BASH_SOURCE[0]}

if [[ ${1:-} == --self-test ]]; then
  shift
  ckeri=${1:?usage: check-ckeri-version.sh --self-test CKERI VERSION COMMIT}
  version=${2:?}
  commit=${3:?}
  scratch=$(mktemp -d)
  trap 'rm -rf "$scratch"' EXIT
  stale=$(printf 'a%.0s' $(seq 40))
  [ "$stale" != "$commit" ] || stale=$(printf 'b%.0s' $(seq 40))
  rewrite() { # NAME SED-SCRIPT: a ckeri whose output goes through sed
    printf '#!%s\n"%s" "$@" | sed -e %q\n' "$BASH" "$ckeri" "$2" >"$scratch/$1"
  }
  rewrite nocommit 's/^\(ckeri [^ ]*\) (commit [^)]*)$/\1/'
  rewrite placeholder 's/^\(ckeri [^ ]* (commit \)[^)]*)/\1unknown)/'
  rewrite stale "s/^\\(ckeri [^ ]* (commit \\)[^)]*)/\\1$stale)/"
  rewrite otherversion 's/^ckeri [^ ]* (commit/ckeri 9.9.9.9 (commit/'
  rewrite norow '2,$d'
  printf '#!%s\n"%s" "$@"\necho extra row\n' "$BASH" "$ckeri" >"$scratch/extrarow"
  chmod +x "$scratch"/*
  # run_controls CHECKER: the number of controls the checker did not detect by their own diagnostic; a checker that is not there counts every control as undetected
  run_controls() {
    local checker=$1 missed=0 entry needle out status
    for entry in nocommit placeholder stale otherversion norow extrarow; do
      case $entry in
        nocommit) needle="names no commit" ;;
        placeholder) needle="names a placeholder commit" ;;
        stale) needle="names another commit" ;;
        otherversion) needle="names another version" ;;
        *) needle="rows, not two" ;;
      esac
      status=0
      if [ -f "$checker" ]; then out=$(bash "$checker" "$scratch/$entry" "$version" "$commit" 2>&1) || status=$?; else out="no such checker: $checker"; status=127; fi
      if [ "$status" -eq 0 ] || [ "$status" -eq 127 ] || ! grep -qF -- "$needle" <<<"$out"; then
        echo "undetected: the $entry control (status $status, wanted: $needle)" >&2
        missed=$((missed + 1))
      else
        echo "control: the $entry program is refused: $needle"
      fi
    done
    return "$missed"
  }
  failed=0
  run_controls "$self" || failed=$?
  [ "$failed" -eq 0 ] || { echo "self-test: $failed of the program controls went undetected" >&2; exit 1; }
  # the controls must be able to fail: against a check that accepts everything, one that is missing and one that fails for another reason, every one is undetected
  printf 'exit 0\n' >"$scratch/accepts-all.sh"
  printf 'echo "something else is wrong" >&2\nexit 1\n' >"$scratch/fails-otherwise.sh"
  for impostor in "$scratch/accepts-all.sh" "$scratch/fails-otherwise.sh" "$scratch/missing.sh"; do
    found=0
    run_controls "$impostor" 2>/dev/null >/dev/null || found=$?
    if [ "$found" -ne 6 ]; then
      echo "self-test: the controls found out $((6 - found)) of 6 defects in $(basename "$impostor"), so they cannot tell a check from its absence" >&2
      exit 1
    fi
  done
  echo "self-test: 6 of 6 program controls detected, and none by an impostor check"
  exit 0
fi

ckeri=${1:?usage: check-ckeri-version.sh CKERI VERSION COMMIT}
version=${2:?}
commit=${3:?}
if ! [[ $commit =~ ^[0-9a-f]{40}(-dirty)?$ ]]; then
  echo "setup: the commit the build stands at is not a commit of 40 hexadecimal digits: '$commit'" >&2
  exit 2
fi
mapfile -t rows < <("$ckeri" --version)
if [ "${#rows[@]}" -ne 2 ]; then
  echo "refused: ckeri --version prints ${#rows[@]} rows, not two" >&2
  exit 1
fi
first=${rows[0]}
if [[ $first != *"(commit "*")" ]]; then
  echo "refused: ckeri --version names no commit: '$first'" >&2
  exit 1
fi
if [[ $first != "ckeri $version (commit "* ]]; then
  echo "refused: ckeri --version names another version than $version: '$first'" >&2
  exit 1
fi
named=${first#"ckeri $version (commit "}
named=${named%")"}
if ! [[ $named =~ ^[0-9a-f]{40}(-dirty)?$ ]]; then
  echo "refused: ckeri --version names a placeholder commit: '$named'" >&2
  exit 1
fi
if [ "$named" != "$commit" ]; then
  echo "refused: ckeri --version names another commit, $named, than the one the build stands at, $commit" >&2
  exit 1
fi
echo "ckeri --version: $first"
