#!/usr/bin/env bash
# `ckeri --version` and every help page of `ckeri` name the version and the commit the executable was built from. The first row of `--version` is
# `ckeri VERSION (commit COMMIT)`, where COMMIT is the commit of the tree that was built (a commit of 40 hexadecimal digits, or the same
# followed by -dirty when the tree had uncommitted changes), and its second row is the wallet library's, which `check-wallet-help-equality.sh` reads.
# Every help page of ckeri's own opens with that first row, whatever SINGULAR_RELEASE_COMMIT holds in the environment. The pages are taken from the
# commands the program lists: the overview (`ckeri`, `ckeri --help`, `ckeri -h`) and, for each command it lists and each command those list, `--help`
# and `-h`. The pages of `ckeri wallet` are the wallet library's (`check-wallet-help-equality.sh`) and are not read here.
#
# Refused, each by name: a version or a page that names no commit, a placeholder in the commit's place, a commit that is not the one the build stands at,
# another version, a `--version` that prints other than two rows, and a program whose list of commands cannot be read.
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
  # rewrite_page NAME ARGUMENTS SED-SCRIPT: a ckeri whose page for exactly ARGUMENTS goes through sed, and which is the real one for every other line
  rewrite_page() {
    printf '#!%s\nif [ "$*" = %q ]; then "%s" "$@" 2>&1 | sed -e %q; else exec "%s" "$@"; fi\n' "$BASH" "$2" "$ckeri" "$3" "$ckeri" >"$scratch/$1"
  }
  rewrite_page page-nocommit 'registry fold --help' '1s/ (commit [^)]*)$//'
  rewrite_page page-noline 'status --help' '1,2d'
  rewrite_page page-placeholder '' '1s/(commit [^)]*)$/(commit unknown)/'
  rewrite_page page-stale 'attestation mint -h' "1s/(commit [^)]*)\$/(commit $stale)/"
  rewrite_page page-otherversion '--help' '1s/^ckeri [^ ]* /ckeri 9.9.9.9 /'
  # a page that takes the commit from the variable of the person's environment
  printf '#!%s\nif [ "$*" = %q ] && [ -n "${SINGULAR_RELEASE_COMMIT:-}" ]; then "%s" "$@" | sed -e "1s/(commit [^)]*)$/(commit $SINGULAR_RELEASE_COMMIT)/"; else exec "%s" "$@"; fi\n' \
    "$BASH" 'registry --help' "$ckeri" "$ckeri" >"$scratch/page-environment"
  # a page that opens as it should and then fails
  printf '#!%s\nif [ "$*" = %q ]; then "%s" "$@"; exit 1; else exec "%s" "$@"; fi\n' "$BASH" 'status --help' "$ckeri" "$ckeri" >"$scratch/page-failing"
  chmod +x "$scratch"/*
  controls=(nocommit placeholder stale otherversion norow extrarow
    page-nocommit page-noline page-placeholder page-stale page-otherversion page-environment page-failing)
  # run_controls CHECKER: the number of controls the checker did not detect by their own diagnostic; a checker that is not there counts every control as undetected
  run_controls() {
    local checker=$1 missed=0 entry needle out status
    for entry in "${controls[@]}"; do
      case $entry in
        nocommit) needle="ckeri --version names no commit" ;;
        placeholder) needle="ckeri --version names a placeholder commit" ;;
        stale) needle="ckeri --version names another commit" ;;
        otherversion) needle="ckeri --version names another version" ;;
        page-nocommit) needle="the page of 'ckeri registry fold --help' names no commit" ;;
        page-noline) needle="the page of 'ckeri status --help' names no commit" ;;
        page-placeholder) needle="the page of 'ckeri' names a placeholder commit" ;;
        page-stale) needle="the page of 'ckeri attestation mint -h' names another commit" ;;
        page-otherversion) needle="the page of 'ckeri --help' names another version" ;;
        page-environment) needle="the page of 'ckeri registry --help' with SINGULAR_RELEASE_COMMIT set names another commit" ;;
        page-failing) needle="the page of 'ckeri status --help' did not end with success" ;;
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
    if [ "$found" -ne "${#controls[@]}" ]; then
      echo "self-test: the controls found out $((${#controls[@]} - found)) of ${#controls[@]} defects in $(basename "$impostor"), so they cannot tell a check from its absence" >&2
      exit 1
    fi
  done
  echo "self-test: ${#controls[@]} of ${#controls[@]} program controls detected, and none by an impostor check"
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
# judge SUBJECT LINE: LINE is `ckeri VERSION (commit COMMIT)` of this build; says why not, and fails
judge() {
  local subject=$1 line=$2 named
  if [[ $line != "ckeri "*"(commit "*")" ]]; then
    echo "refused: $subject names no commit: '$line'" >&2
    return 1
  fi
  if [[ $line != "ckeri $version (commit "* ]]; then
    echo "refused: $subject names another version than $version: '$line'" >&2
    return 1
  fi
  named=${line#"ckeri $version (commit "}
  named=${named%")"}
  if ! [[ $named =~ ^[0-9a-f]{40}(-dirty)?$ ]]; then
    echo "refused: $subject names a placeholder commit: '$named'" >&2
    return 1
  fi
  if [ "$named" != "$commit" ]; then
    echo "refused: $subject names another commit, $named, than the one the build stands at, $commit" >&2
    return 1
  fi
}
judge "ckeri --version" "${rows[0]}" || exit 1
echo "ckeri --version: ${rows[0]}"

other=$(printf 'c%.0s' $(seq 40))
[ "$other" != "$commit" ] || other=$(printf 'd%.0s' $(seq 40))
refused=0
pages=0
# page ARGUMENT...: what `ckeri ARGUMENT...` prints, on either stream (a line with no command lists the commands on standard error)
page() { env -u SINGULAR_RELEASE_COMMIT "$ckeri" "$@" 2>&1 || true; }
# read_page ARGUMENT...: the page opens with the identity line, in an environment with no commit variable and in one that names another commit
read_page() {
  local name="ckeri${*:+ $*}" text
  pages=$((pages + 1))
  text=$(page "$@")
  judge "the page of '$name'" "${text%%$'\n'*}" || refused=$((refused + 1))
  text=$(env SINGULAR_RELEASE_COMMIT="$other" "$ckeri" "$@" 2>&1 || true)
  judge "the page of '$name' with SINGULAR_RELEASE_COMMIT set" "${text%%$'\n'*}" || refused=$((refused + 1))
  # a page asked for by name ends with success; the bare line lists the commands and ends as a refused line does
  [ "$#" -eq 0 ] || env -u SINGULAR_RELEASE_COMMIT "$ckeri" "$@" >/dev/null 2>&1 || { echo "refused: the page of '$name' did not end with success" >&2; refused=$((refused + 1)); }
}
# listed: the first word of each indented line of the "Available commands:" list of the page on standard input
listed() {
  local line listing=0
  while IFS= read -r line; do
    if [[ $line == "Available commands:" ]]; then
      listing=1
    elif [ "$listing" -eq 1 ] && [[ $line =~ ^"  "([a-z][a-z-]*)([[:space:]]|$) ]]; then
      echo "${BASH_REMATCH[1]}"
    fi
  done
}
# walk COMMAND...: reads the pages of the command and of every command its page lists. A word the list only seems to name (the rest of a wrapped
# summary) is answered with the page of COMMAND itself, and is no command
walk() {
  local own word text
  read_page "$@" --help
  read_page "$@" -h
  own=$(page "$@" --help)
  for word in $(listed <<<"$own"); do
    text=$(page "$@" "$word" --help)
    [ "$text" != "$own" ] || continue
    walk "$@" "$word"
  done
}

read_page
read_page --help
read_page -h
commands=$(page --help | listed)
# the list is read from the program; these names are the floor under it, so that a list that cannot be read is not a list of no pages
for word in status checkpoint wallet registry attestation; do
  if ! grep -qxF -- "$word" <<<"$commands"; then
    echo "refused: the overview of ckeri does not list the command $word, so its pages cannot be read" >&2
    exit 1
  fi
done
for word in $commands; do
  [ "$word" != wallet ] || continue
  before=$pages
  walk "$word"
  case $word in
    registry | attestation)
      if [ "$((pages - before))" -le 2 ]; then
        echo "refused: the page of 'ckeri $word --help' lists no command that has a page" >&2
        exit 1
      fi
      ;;
  esac
done
if [ "$refused" -ne 0 ]; then
  echo "refused: $refused readings of the $pages help pages do not open with the identity line of this build" >&2
  exit 1
fi
echo "ckeri help: all $pages pages open with ${rows[0]}"
