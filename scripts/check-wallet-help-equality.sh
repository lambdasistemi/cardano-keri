#!/usr/bin/env bash
# The wallet commands of `ckeri` are the wallet command tree of cardano-wallet-tools, mounted unchanged: for every command of the tree,
# `ckeri wallet <command> --help` equals `cwt <command> --help` once the invocation is replaced. The commands are discovered from `cwt` itself, one level at a
# time, so a command the library adds is compared without an edit here. Padding at the end of a line follows the width of the invocation and is not compared.
#
# Refused, each by name: a page that differs (the difference is printed), a command `ckeri wallet` does not answer, an empty discovery (a setup failure and never a
# pass), and a program whose `--version` does not name the wallet library at the commit the project pins.
#
#   check-wallet-help-equality.sh CKERI CWT PINNED_COMMIT
#   check-wallet-help-equality.sh --self-test CKERI CWT PINNED_COMMIT
#
# The self-test runs the check over a ckeri that is altered in one way at a time and over a reference that cannot be read, and counts a defect as found only when the check ran and gave
# the diagnostic of that defect (a check that is missing, that accepts the defect or that fails for another reason does not find it); it then runs the same controls against a check that
# accepts everything, one that is missing and one that fails otherwise, and requires each of those to be found out. The real `ckeri` and the real `cwt` are wrapped, so a pass is not an artifact of a fixture.
set -euo pipefail

self=${BASH_SOURCE[0]}

if [[ ${1:-} == --self-test ]]; then
  shift
  ckeri=${1:?usage: check-wallet-help-equality.sh --self-test CKERI CWT PINNED_COMMIT}
  cwt=${2:?}
  pinned=${3:?}
  scratch=$(mktemp -d)
  trap 'rm -rf "$scratch"' EXIT
  # a ckeri whose pages carry one extra word
  printf '#!/usr/bin/env bash\n"%s" "$@" | sed -e '"'"'s/^Usage:/Usage (altered):/'"'"'\n' "$ckeri" >"$scratch/altered"
  # a ckeri that refuses every wallet page
  printf '#!/usr/bin/env bash\nexit 2\n' >"$scratch/silent"
  # a ckeri whose wallet library carries no commit stamp
  printf '#!/usr/bin/env bash\n"%s" "$@" | sed -e '"'"'s/-commit-[0-9a-f]*/-commit-unknown/'"'"'\n' "$ckeri" >"$scratch/unstamped"
  # a ckeri whose send page carries a version row, which is left out of the overview only
  printf '#!/usr/bin/env bash\n"%s" "$@"\ncase "$*" in\n  "wallet send --help") printf '"'"'  --version                  Output version information: 0\\n'"'"' ;;\nesac\n' "$ckeri" >"$scratch/extraversion"
  # a ckeri whose wallet library names an empty release
  printf '#!/usr/bin/env bash\n"%s" "$@" | sed -e '"'"'s/^cardano-wallet-tools [0-9.]*-commit-/cardano-wallet-tools -commit-/'"'"'\n' "$ckeri" >"$scratch/emptyversion"
  # a ckeri that does not print the wallet row at all
  printf '#!/usr/bin/env bash\n"%s" "$@" | sed -e '"'"'/^cardano-wallet-tools /d'"'"'\n' "$ckeri" >"$scratch/norow"
  # a reference whose bundle page cannot be read
  printf '#!/usr/bin/env bash\ncase "$*" in "bundle --help") exit 3 ;; esac\nexec "%s" "$@"\n' "$cwt" >"$scratch/partial"
  # the interpreter is the bash running this check: a wrapper that asks /usr/bin/env for it cannot start where there is none (the Nix build sandbox)
  for wrapper in "$scratch"/*; do sed -i "1s|.*|#!$BASH|" "$wrapper"; done
  chmod +x "$scratch"/*
  # run_controls CHECKER: the number of controls the checker did not detect by their own diagnostic; a checker that is not there counts every control as undetected
  run_controls() {
    local checker=$1 missed=0 entry name needle out status
    for entry in altered silent unstamped extraversion emptyversion norow; do
      case $entry in
        altered) needle="differs: ckeri wallet" ;;
        silent) needle="refused: ckeri wallet" ;;
        extraversion) needle="differs: ckeri wallet send --help" ;;
        *) needle="does not name the wallet library at the pinned commit" ;;
      esac
      status=0
      if [ -f "$checker" ]; then out=$(bash "$checker" "$scratch/$entry" "$cwt" "$pinned" 2>&1) || status=$?; else out="no such checker: $checker"; status=127; fi
      if [ "$status" -eq 0 ] || [ "$status" -eq 127 ] || ! grep -qF -- "$needle" <<<"$out"; then
        echo "undetected: the $entry control (status $status, wanted: $needle)" >&2
        missed=$((missed + 1))
      else
        echo "control: the $entry program is refused: $needle"
      fi
    done
    status=0
    if [ -f "$checker" ]; then out=$(bash "$checker" "$ckeri" "$scratch/partial" "$pinned" 2>&1) || status=$?; else out="no such checker: $checker"; status=127; fi
    if [ "$status" -eq 0 ] || [ "$status" -eq 127 ] || ! grep -qF -- "setup: cwt bundle --help failed" <<<"$out"; then
      echo "undetected: a reference whose bundle page cannot be read (status $status)" >&2
      missed=$((missed + 1))
    else
      echo "control: a reference whose bundle page cannot be read is refused: setup: cwt bundle --help failed"
    fi
    return "$missed"
  }
  # the controls hold for this checker
  run_controls "$self" || { echo "self-test failed: the checker did not detect every planted defect" >&2; exit 1; }
  # and the control run itself can fail: a checker that accepts everything, one that is not there and one that fails for another reason are each found out
  printf '#!/usr/bin/env bash\nexit 0\n' >"$scratch/accepts-everything"
  printf '#!/usr/bin/env bash\necho "an unrelated failure" >&2\nexit 1\n' >"$scratch/fails-otherwise"
  for impostor in "$scratch/accepts-everything" "$scratch/fails-otherwise"; do sed -i "1s|.*|#!$BASH|" "$impostor"; done
  for impostor in "$scratch/accepts-everything" "$scratch/fails-otherwise" "$scratch/no-such-checker"; do
    if run_controls "$impostor" >"$scratch/impostor.out" 2>&1; then
      echo "self-test failed: the control run passed a checker that is $(basename "$impostor")" >&2
      exit 1
    fi
    echo "meta-control: the control run refuses a checker that is $(basename "$impostor")"
  done
  exit 0
fi

ckeri=${1:?usage: check-wallet-help-equality.sh CKERI CWT PINNED_COMMIT}
cwt=${2:?}
pinned=${3:?}
if ! [[ $pinned =~ ^[0-9a-f]{40}$ ]]; then
  echo "setup: the pinned cardano-wallet-tools commit is not 40 hex characters: '$pinned'" >&2
  exit 2
fi

scratch=$(mktemp -d)
trap 'rm -rf "$scratch"' EXIT

# the words naming the commands a page lists under its `Commands:` heading, one per line
commands_of() {
  awk '
    /^Commands:[[:space:]]*$/ { inside = 1; next }
    inside && /^[^[:space:]]/ { inside = 0 }
    inside && /^  [a-z][a-z0-9-]*([[:space:]]|$)/ { print $1 }
  '
}

strip() { sed -e 's/[[:space:]]*$//'; }

# The row of the program's own --version is not part of the tree: a mounted tree is a command of a program, which states its own version, and the reference is
# not stamped. That option row is left out of both pages of the overview, and of no other page.
without_version_row() {
  sed -e '/^  --version  *Output version information: /d'
}

page_filter() {
  if [ -z "$1" ]; then without_version_row; else cat; fi
}

compared=0
failures=0
seen=()

# compare PATH-WORDS...: one page of the tree, and below it. The page of the reference is read once and its status is looked at: a page that cannot be read is
# a failure, never an empty list of commands.
compare() {
  local label="${*:-}"
  local theirs_page ours_page sub
  if ! theirs_page=$("$cwt" "$@" --help 2>"$scratch/cwt.err"); then
    echo "setup: cwt $label --help failed" >&2
    cat "$scratch/cwt.err" >&2
    failures=$((failures + 1))
    return
  fi
  if ! ours_page=$("$ckeri" wallet "$@" --help 2>"$scratch/ckeri.err"); then
    echo "refused: ckeri wallet $label --help does not answer" >&2
    failures=$((failures + 1))
    return
  fi
  seen+=("$label")
  compared=$((compared + 1))
  printf "%s\n" "$theirs_page" | page_filter "$label" | strip >"$scratch/theirs"
  printf "%s\n" "$ours_page" | sed -e "s/ckeri wallet/cwt/g" | page_filter "$label" | strip >"$scratch/ours"
  if ! diff -u "$scratch/theirs" "$scratch/ours" >"$scratch/diff"; then
    echo "differs: ckeri wallet $label --help is not cwt $label --help" >&2
    cat "$scratch/diff" >&2
    failures=$((failures + 1))
  fi
  while read -r sub; do
    [ -n "$sub" ] || continue
    compare "$@" "$sub"
  done <<<"$(printf "%s\n" "$theirs_page" | commands_of)"
}

compare
# the pages the tree is known to have must all have been reached
required_pages=("" seal sign-tx "bundle" "bundle check" create address local-overlay sign submit send)
for required in "${required_pages[@]}"; do
  found=no
  for page in "${seen[@]}"; do [ "$page" = "$required" ] && found=yes; done
  if [ "$found" = no ]; then
    echo "setup: the page of '$required' was not discovered from cwt" >&2
    failures=$((failures + 1))
  fi
done
# the program names the wallet library it embeds, and the commit is the one the project pins: a missing stamp is a failure
identity=$("$ckeri" --version | sed -n 2p)
if ! [[ $identity =~ ^cardano-wallet-tools\ [0-9]+\.[0-9]+\.[0-9]+-commit-$pinned$ ]]; then
  echo "refused: ckeri --version does not name the wallet library at the pinned commit $pinned: '$identity'" >&2
  failures=$((failures + 1))
fi
if [ "$compared" -lt "${#required_pages[@]}" ]; then
  echo "setup: only $compared pages were discovered from cwt; the tree has at least ${#required_pages[@]}" >&2
  exit 2
fi
if [ "$failures" -ne 0 ]; then
  echo "wallet help equality: $failures of $compared pages failed" >&2
  exit 1
fi
echo "wallet help equality: $compared pages equal"
