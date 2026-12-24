#!/usr/bin/env bash
# The package lists are updated in one place, tried again when refused, and a
# recipe leaves the network alone when the lists will do. A stand-in takes the
# place of cabal, so no network and no build: it counts its updates, refuses as
# many as it is told to, and writes the lists when it does not. A stand-in for
# nix runs what a recipe would run inside the shell.
#
# Over the justfile, scripts/ and the workflows, one call of the script says
# `update`, in the job "Dev shell" of ci.yml; every other call says `ensure`.
#
#   check-cabal-package-lists.sh [TREE]   the tree to check, default this one
set -euo pipefail

# the files under test go into a repository of this check's own
. "$(dirname "${BASH_SOURCE[0]}")/scratch-git-env.sh"

tree=$(cd "${1:-$(dirname "${BASH_SOURCE[0]}")/..}" && pwd)
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
failures=0

fail() {
    echo "cabal-package-lists: FAIL $*" >&2
    failures=$((failures + 1))
}

mkdir -p "$work/bin"
cat >"$work/bin/cabal" <<'EOF'
#!/usr/bin/env bash
[ "$1" = update ] || exit 0 # building and running are not the subject
echo update >>"$WORK/updates"
if (($(wc -l <"$WORK/updates") <= REFUSE)); then
    echo "Unexpected response 403 for http://mirror.invalid/timestamp.json"
    exit 1
fi
for repository in $WRITES; do
    mkdir -p "$WORK/cache/$repository"
    echo list >"$WORK/cache/$repository/01-index.tar"
done
EOF
cat >"$work/bin/sleep" <<'EOF'
#!/usr/bin/env bash
echo "$1" >>"$WORK/pauses"
EOF
cat >"$work/bin/nix" <<'EOF'
#!/usr/bin/env bash
[ "$1" = develop ] || exit 0 # `nix shell … aiken fmt` has nothing to format
while [ "$1" != -c ]; do shift; done
shift
exec "$@"
EOF
chmod +x "$work/bin/"*

both="hackage.haskell.org cardano-haskell-packages"
echo "remote-repo-cache: $work/cache" >"$work/cabal.config"

# fresh TREE-COPY: only what the script and one recipe read
copy=$work/tree
mkdir -p "$copy/offchain" "$copy/scripts" "$copy/onchain/lib/cardano_keri/checkpoint"
cp "$tree/offchain/cabal.project.devshell" "$copy/offchain/"
cp "$tree/justfile" "$copy/"
[ ! -f "$tree/scripts/cabal-package-lists.sh" ] ||
    cp "$tree/scripts/cabal-package-lists.sh" "$copy/scripts/"
vectors=onchain/lib/cardano_keri/checkpoint/freeze_vectors.ak
echo committed >"$copy/$vectors"
git -C "$copy" init -q
git -C "$copy" add -A
git -C "$copy" -c user.name=check -c user.email=check@invalid commit -qm files

# run REFUSE WRITES COMMAND...: with an empty count; the status is in $status
run() {
    local refuse=$1 writes=$2
    shift 2
    rm -f "$work/updates" "$work/pauses"
    status=0
    WORK=$work REFUSE=$refuse WRITES=$writes CABAL_CONFIG=$work/cabal.config \
        PATH=$work/bin:$PATH "$@" >"$work/log" 2>&1 || status=$?
}
updates() { if [ -f "$work/updates" ]; then wc -l <"$work/updates"; else echo 0; fi; }
pauses() { if [ -f "$work/pauses" ]; then tr '\n' ' ' <"$work/pauses"; fi; }
# expect CASE STATUS UPDATES: STATUS is ok or red
expect() {
    local got=ok
    [ "$status" = 0 ] || got=red
    [ "$got" = "$2" ] && [ "$(updates)" = "$3" ] ||
        fail "$1: $got after $(updates) updates, expected $2 after $3; $(tail -n 3 "$work/log" | tr '\n' ' ')"
}
lists() { rm -rf "$work/cache"; for repository in "$@"; do
    mkdir -p "$work/cache/$repository"
    echo list >"$work/cache/$repository/01-index.tar"
done; }

step=(bash "$copy/scripts/cabal-package-lists.sh")
recipe=(just --justfile "$copy/justfile" --working-directory "$copy" check-freeze-vectors)

lists
run 1 "$both" "${step[@]}" update
expect "the step, refused once" ok 2
[ "$(pauses)" = "10 " ] || fail "the step, refused once: pauses '$(pauses)'"

lists
run 99 "$both" "${step[@]}" update
expect "the step, always refused" red 4
[ "$(pauses)" = "10 20 40 " ] || fail "the step, always refused: pauses '$(pauses)'"
{ grep -q 'the last refusal' "$work/log" && grep -q 'Unexpected response 403' "$work/log"; } ||
    fail "the step, always refused: the refusal is not shown"

lists
run 0 "hackage.haskell.org" "${step[@]}" update
expect "the step, a list still missing after the update" red 1

# shellcheck disable=SC2086 # two names
lists $both
run 99 "$both" "${recipe[@]}"
expect "a recipe with the lists there" ok 0

lists
run 0 "$both" "${recipe[@]}"
expect "a recipe with no lists" ok 1

lists hackage.haskell.org
run 0 "$both" "${recipe[@]}"
expect "a recipe with one list missing" ok 1

# shellcheck disable=SC2086
lists $both
touch -d 2020-01-01 "$work/cache/hackage.haskell.org/01-index.tar"
run 0 "$both" "${recipe[@]}"
expect "a recipe with a list older than the index-state" ok 1

lists
run 1 "$both" "${recipe[@]}"
expect "a recipe, refused once" ok 2

# nothing but the script updates the lists
others=$(cd "$tree" && grep -rnE 'cabal +update' justfile scripts .github/workflows |
    grep -vE '^scripts/(check-)?cabal-package-lists\.sh:|:[0-9]+: *#' || true)
[ -z "$others" ] || fail "cabal update outside the script: $others"

# every call of the script, one line each: file:line, the word after it, the job
cd "$tree"
mapfile -t callers < <(grep -rlF cabal-package-lists.sh justfile scripts .github/workflows |
    grep -vxE 'scripts/(check-)?cabal-package-lists\.sh' | sort)
calls=$(awk '
    FNR == 1 { job = "-" }
    FILENAME ~ /^\.github\/workflows\// && /^  [A-Za-z0-9_-]+:[ \t]*$/ {
        job = $1
        sub(/:$/, "", job)
    }
    /^[ \t]*#/ { next }
    {
        rest = $0
        while (match(rest, /(^|[^A-Za-z0-9_-])cabal-package-lists\.sh/)) {
            rest = substr(rest, RSTART + RLENGTH)
            word = "other"
            if (rest ~ /^["\047]?[ \t]+ensure([ \t;&|"\047)]|$)/) word = "ensure"
            if (rest ~ /^["\047]?[ \t]+update([ \t;&|"\047)]|$)/) word = "update"
            print FILENAME ":" FNR, word, job
        }
    }
' "${callers[@]}" </dev/null)
updaters=()
while read -r at word job; do
    case $word in
    ensure) ;;
    update)
        if [[ $at == .github/workflows/ci.yml:* && $job == devshell ]]; then
            updaters+=("$at")
        else
            fail "$at says update: only the step of the job \"Dev shell\" may"
        fi
        ;;
    "") ;;
    *) fail "$at calls the script without saying ensure or update" ;;
    esac
done <<<"$calls"
((${#updaters[@]} == 1)) ||
    fail ".github/workflows/ci.yml: the job \"Dev shell\" says update at ${#updaters[@]} places, expected one: ${updaters[*]}"

if ((failures)); then
    echo "cabal-package-lists: FAIL $failures cases did not hold" >&2
    exit 1
fi
echo "cabal-package-lists: OK"
