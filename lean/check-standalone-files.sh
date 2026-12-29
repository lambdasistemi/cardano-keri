#!/usr/bin/env bash
# Every Lean file of this project is checked by a hosted job, or is named with the reason why not.
#
# A file that no library root imports is not elaborated by `lake build`: it can stop compiling and
# nobody sees it. This script asks the compiled project which modules it holds, and wants a row of
# standalone-files.tsv for every other file. A file with no row fails the check.
#
# A row has four columns, separated by a tab: path, how, argument, reason. The ways are
#   check      the file must elaborate, with every `#guard` and proof in it
#   run        it must elaborate and its `main` must succeed on the arguments, printing something
#   elsewhere  the named script of a hosted job runs it (used where a second run costs minutes)
#   kept       it is not compiled; the path is a folder, the argument the number of its files
#
# Run from lean/, with lean, lake, git, awk, grep, sed, find and xargs on PATH:
#   bash check-standalone-files.sh
set -euo pipefail
export LC_ALL=C
cd "$(dirname "${BASH_SOURCE[0]}")"
work=$(mktemp -d)
trap 'rm -rf -- "$work"' EXIT
jobs=${STANDALONE_JOBS:-8}

lake build CardanoKeri CardanoKeriStatements CardanoKeriFreshness SingularRetired > "$work/build.log" 2>&1 || {
  cat "$work/build.log"; exit 1; }

# The modules the libraries hold, as the compiler reads them from the built roots. The library
# SingularRetired is built from its folder, not from a root, so each of its files is imported.
{
  find retired-singular/SingularRetired -name '*.lean' |
    sed -e 's|^retired-singular/|import |' -e 's|\.lean$||' -e 's|/|.|g' | sort
  cat <<'LEAN'
import CardanoKeri
import CardanoKeri.RefundCompositionGoals
import CardanoKeri.Statements
import CardanoKeri.Freshness
import Lean
open Lean in
#eval show CoreM Unit from do
  for m in (← getEnv).header.moduleNames do IO.println s!"MODULE {m}"
LEAN
} > "$work/Modules.lean"
lake env lean "$work/Modules.lean" > "$work/modules.log" 2>&1 || { cat "$work/modules.log"; exit 1; }
sed -n 's/^MODULE //p' "$work/modules.log" | sort -u > "$work/modules"
grep -qx CardanoKeri "$work/modules" || { echo 'standalone: the compiled project lists no module' >&2; exit 1; }

git ls-files -co --exclude-standard -- '*.lean' | sort -u | while read -r file; do
  if [[ -f $file ]]; then printf '%s\n' "$file"; fi; done > "$work/files"

# plan FILES TABLE OUT: what to do with every file outside the libraries.
plan() {
  awk -F '\t' -v out="$3" '
    function bad(text) { print "standalone: " text > "/dev/stderr"; failed = 1 }
    FILENAME == ARGV[1] { modules[$1] = 1; next }
    FILENAME == ARGV[2] {
      if ($0 ~ /^#/ || $0 == "") next
      if (NF != 4 || $4 == "") { bad("a row needs four columns: " $0); next }
      if ($1 in how) { bad("two rows for " $1); next }
      if ($2 !~ /^(check|run|elsewhere|kept)$/) { bad("unknown way " $2 " for " $1); next }
      if ($2 == "kept" && $1 !~ /\/$/) { bad("a kept row names a folder: " $1); next }
      how[$1] = $2; argument[$1] = $3; next
    }
    {
      if ($0 == "lakefile.lean") next
      name = $0; sub(/\.lean$/, "", name); sub(/^retired-singular\//, "", name); gsub(/\//, ".", name)
      if (name in modules) { library++; if ($0 in how) bad($0 " is part of a library and has a row"); next }
      if ($0 in how) { seen[$0] = 1; print how[$0] "\t" $0 "\t" argument[$0] > out; next }
      for (row in how) if (how[row] == "kept" && index($0, row) == 1) { seen[row]++; next }
      bad("no library, no row: " $0)
    }
    END {
      for (row in how) {
        if (!(row in seen)) bad("no file for the row " row)
        else if (how[row] == "kept" && seen[row] != argument[row])
          bad(row " holds " seen[row] " files, its row says " argument[row])
      }
      if (library == 0) bad("no file belongs to a library")
      if (failed) exit 1
      print "standalone: " library " files in the libraries"
    }' "$work/modules" "$2" "$1"
}

# one HOW FILE ARGUMENT: carry out a row; its output is shown when it fails.
one() {
  local log words
  read -ra words <<< "$3"
  log=$(mktemp -p "$STANDALONE_WORK" log.XXXXXX)
  case $1 in
    check) lake env lean "$2" > "$log" 2>&1 ;;
    run) lake env lean --run "$2" "${words[@]}" > "$log" 2>&1 < /dev/null && [[ -s $log ]] ;;
    elsewhere) grep -v '^[[:space:]]*#' "../$3" | grep -qF "lean $2" ;;
  esac || { echo "standalone: FAILED $1 $2 $3" >&2; sed 's/^/  /' "$log" >&2; return 1; }
  if grep -q "uses 'sorry'" "$log"; then echo "standalone: $2 uses sorry" >&2; return 1; fi
  echo "standalone: $1 $2 $3"
}
export -f one
export STANDALONE_WORK=$work

plan "$work/files" standalone-files.tsv "$work/plan"
# shellcheck disable=SC2016  # the inner shell expands it
tr '\n' '\0' < "$work/plan" | xargs -0 -P "$jobs" -I '{}' bash -c \
  'IFS=$'"'\t'"' read -r how file argument <<< "$1"; one "$how" "$file" "$argument"' _ '{}' > "$work/done" || {
    echo 'standalone: a file failed, see above' >&2; exit 1; }
sort "$work/done"
[[ $(wc -l < "$work/done") -eq $(wc -l < "$work/plan") ]] || { echo 'standalone: a row was not carried out' >&2; exit 1; }

# The check must refuse each of these, for the reason written beside it.
refuses() { # refuses WHAT REASON COMMAND...
  local what=$1 reason=$2; shift 2
  if "$@" > "$work/control" 2>&1; then echo "standalone: control not refused: $what" >&2; exit 1; fi
  grep -qF "$reason" "$work/control" || {
    echo "standalone: control refused for another reason: $what" >&2; cat "$work/control" >&2; exit 1; }
  echo "standalone: refused, as it must be: $what"
}
{ cat "$work/files"; echo NobodyRunsThis.lean; } > "$work/files.new"
refuses 'a new file reached by nothing' 'no library, no row: NobodyRunsThis.lean' \
  plan "$work/files.new" standalone-files.tsv "$work/unused"
{ cat "$work/files"; echo mutants/witnesses/TH-21.lean; } > "$work/files.kept"
refuses 'a new file in a kept folder' 'mutants/ holds' plan "$work/files.kept" standalone-files.tsv "$work/unused"
grep -vx AttestationChecks.lean "$work/files" > "$work/files.gone"
refuses 'a row whose file is gone' 'no file for the row AttestationChecks.lean' \
  plan "$work/files.gone" standalone-files.tsv "$work/unused"
sed 's/^#guard cp.requiresBoth tx input$/#guard !cp.requiresBoth tx input/' AttestationChecks.lean > "$work/FalseGuard.lean"
# shellcheck disable=SC2016  # the compiler's own words
refuses 'a guard that is false' 'did not evaluate to `true`' one check "$work/FalseGuard.lean" ''
sed '/^  decodeRepayment := /d' AttestationChecks.lean > "$work/MissingField.lean"
refuses 'a fixture that lacks a field of the model' 'Fields missing' one check "$work/MissingField.lean" ''
echo "standalone: $(wc -l < "$work/plan") files outside the libraries checked"
