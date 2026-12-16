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
# The self-test runs the check over a ckeri that is altered in one way at a time and requires it to be refused each time; the real `ckeri` and the real `cwt`
# are wrapped, so a pass of the check is not an artifact of a fixture.
set -euo pipefail

if [[ ${1:-} == --self-test ]]; then
  shift
  ckeri=${1:?usage: check-wallet-help-equality.sh --self-test CKERI CWT PINNED_COMMIT}
  cwt=${2:?}
  pinned=${3:?}
  here=$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)
  scratch=$(mktemp -d)
  trap 'rm -rf "$scratch"' EXIT
  # a ckeri whose pages carry one extra word
  printf '#!/usr/bin/env bash\n"%s" "$@" | sed -e '"'"'s/^Usage:/Usage (altered):/'"'"'\n' "$ckeri" >"$scratch/altered"
  # a ckeri that refuses every wallet page
  printf '#!/usr/bin/env bash\nexit 2\n' >"$scratch/silent"
  # a ckeri whose wallet library carries no commit stamp
  printf '#!/usr/bin/env bash\n"%s" "$@" | sed -e '"'"'s/-commit-[0-9a-f]*/-commit-unknown/'"'"'\n' "$ckeri" >"$scratch/unstamped"
  # a ckeri whose send page carries one more version paragraph
  printf '#!/usr/bin/env bash\n"%s" "$@"\ncase "$*" in\n  "wallet send --help") printf '"'"'\\n  Output version information: 0\\n  switch: --version\\n'"'"' ;;\nesac\n' "$ckeri" >"$scratch/extraversion"
  # a ckeri whose wallet library names an empty release
  printf '#!/usr/bin/env bash\n"%s" "$@" | sed -e '"'"'s/^cardano-wallet-tools [0-9.]*-commit-/cardano-wallet-tools -commit-/'"'"'\n' "$ckeri" >"$scratch/emptyversion"
  # a ckeri that does not print the wallet row at all
  printf '#!/usr/bin/env bash\n"%s" "$@" | sed -e '"'"'/^cardano-wallet-tools /d'"'"'\n' "$ckeri" >"$scratch/norow"
  # a reference whose bundle page cannot be read
  printf '#!/usr/bin/env bash\ncase "$*" in "bundle --help") exit 3 ;; esac\nexec "%s" "$@"\n' "$cwt" >"$scratch/partial"
  chmod +x "$scratch"/*
  for control in altered silent unstamped extraversion emptyversion norow; do
    if bash "$here/check-wallet-help-equality.sh" "$scratch/$control" "$cwt" "$pinned" >"$scratch/out" 2>&1; then
      echo "control failed: the check passed a $control program" >&2
      cat "$scratch/out" >&2
      exit 1
    fi
    echo "control: the $control program is refused"
  done
  if bash "$here/check-wallet-help-equality.sh" "$ckeri" "$scratch/partial" "$pinned" >"$scratch/out" 2>&1; then
    echo "control failed: the check passed a reference whose bundle page cannot be read" >&2
    exit 1
  fi
  echo "control: a reference whose bundle page cannot be read is refused"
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

# the words naming the commands a page lists, one per line
commands_of() {
  awk '
    /^[A-Za-z].*[Cc]ommands?:?[[:space:]]*$/ { inside = 1; next }
    inside && /^[^[:space:]]/ { inside = 0 }
    inside && /^  [a-z][a-z0-9-]*([[:space:]]|$)/ { print $1 }
  '
}

strip() { sed -e 's/[[:space:]]*$//'; }

# The row of the program's own --version is not part of the tree: a mounted tree is a command of a program, which states its own version, and the reference is
# not stamped. Its paragraph is left out of both pages of the overview.
without_version_row() {
  awk -v RS="" -v ORS="\n\n" '$0 !~ /switch: --version/'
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
for required in "" seal sign-tx "bundle" "bundle check" create address sign submit send; do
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
if [ "$compared" -lt 8 ]; then
  echo "setup: only $compared pages were discovered from cwt; the tree has at least 8" >&2
  exit 2
fi
if [ "$failures" -ne 0 ]; then
  echo "wallet help equality: $failures of $compared pages failed" >&2
  exit 1
fi
echo "wallet help equality: $compared pages equal"
