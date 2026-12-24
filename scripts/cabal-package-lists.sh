#!/usr/bin/env bash
# The package lists cabal needs to build in the development shell of offchain/
# with cabal.project.devshell: updated here and nowhere else. Run it inside
# `nix develop`, whose CABAL_CONFIG says where the lists are kept.
#
#   update   fetch them now; a refused update is tried again, four times in all,
#            with a pause that doubles
#   ensure   the same, only when a list is missing or was fetched before the
#            project's index-state of its repository; else no network
#
# Neither succeeds without the lists.
set -euo pipefail

tries=4
first_pause=10
project=cabal.project.devshell

cd "$(dirname "${BASH_SOURCE[0]}")/../offchain"

say() {
    echo "package lists: $*" >&2
}

# one "repository time" line for each repository the project's index-state names
states=$(awk '
    /^index-state:/ { on = 1; next }
    on && /^[ \t]/ { gsub(/,/, " "); print $1, $2; next }
    on { exit }
' "$project")
[ -n "$states" ] || {
    say "offchain/$project names no index-state"
    exit 1
}

cache=""
if [ -f "${CABAL_CONFIG:-}" ]; then
    cache=$(sed -n 's/^ *remote-repo-cache: *//p' "$CABAL_CONFIG" | tail -n 1)
fi
[ -n "$cache" ] || {
    say "CABAL_CONFIG names no remote-repo-cache: run this in the development shell of offchain/"
    exit 1
}

# wanting [TIME-TOO]: why the lists will not do, nothing when they will
wanting() {
    local repository state list
    while read -r repository state; do
        list=$cache/$repository/01-index.tar
        if [ ! -s "$list" ]; then
            echo "there is no list of $repository"
        elif [ -n "${1:-}" ] &&
            [ "$(stat -c %Y "$list")" -lt "$(date -u -d "$state" +%s)" ]; then
            echo "the list of $repository was fetched before $state"
        fi
    done <<<"$states"
}

update() {
    local try pause=$first_pause log missing
    log=$(mktemp)
    # shellcheck disable=SC2064 # the name is known now
    trap "rm -f '$log'" EXIT
    for ((try = 1; try <= tries; try++)); do
        if cabal update --project-file="$project" 2>&1 | tee "$log" >&2; then
            missing=$(wanting)
            [ -z "$missing" ] || {
                say "cabal update succeeded, but $missing"
                return 1
            }
            return 0
        fi
        ((try < tries)) || break
        say "refused at try $try of $tries; again in ${pause} s"
        sleep "$pause"
        pause=$((pause * 2))
    done
    say "refused $tries times; the last refusal:"
    tail -n 5 "$log" >&2
    return 1
}

case ${1:-} in
update)
    update
    ;;
ensure)
    why=$(wanting time-too)
    if [ -n "$why" ]; then
        say "$why"
        update
    fi
    ;;
*)
    echo "usage: cabal-package-lists.sh update|ensure" >&2
    exit 2
    ;;
esac
