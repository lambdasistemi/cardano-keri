#!/usr/bin/env bash
# Koios is one provider behind the standard interface, chosen when the provider is built from the settings and nowhere else: a
# case-insensitive "koios" in product code (offchain Haskell sources and the package file, tests excluded) is accepted only at the sites
# scripts/koios-confinement.list names. A site is a line: each entry names a file and, under it, the exact text of every line of that file
# that mentions Koios and that the entry covers ("> " and the line). Any other line of the file that mentions Koios fails the check, whatever
# else the file holds, and so does a covered line that is no longer there.
#
#   allowed          provider construction, or the --koios-url / --koios-token-file settings and their wiring
#   waiting          a site that still reads or writes through Koios because the standard interface lacks the read, or the site waits for its
#                    port to it; each entry names the reason. The lines go when their site is ported: the check fails when a covered line is
#                    no longer in the file, so the list shrinks as sites are ported
#   pending-removal  a file another change deletes (it covers all of its lines); the check fails when the file no longer exists, so the
#                    entry is emptied by the commit that rebases onto that change
#   pending-line     lines another change removes from a file that stays
#
#   check-koios-confined.sh                     check the working tree this script is in
#   check-koios-confined.sh --self-test         prove the check can fail, on a temporary copy, then that the clean copy passes
#   check-koios-confined.sh --root DIR          check the tree at DIR (used by the self-test)
#   check-koios-confined.sh --occurrences FILE  print the "> " lines that cover every Koios line of FILE, for writing an entry
set -euo pipefail

here=$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)
root=$here
self_test=false
occurrences=
while [[ $# -gt 0 ]]; do
    case "$1" in
        --self-test) self_test=true ;;
        --root)
            shift
            root=$(cd "$1" && pwd)
            ;;
        --occurrences)
            shift
            occurrences=$1
            ;;
        *)
            echo "usage: $0 [--self-test | --root DIR | --occurrences FILE]" >&2
            exit 2
            ;;
    esac
    shift
done

list_name=scripts/koios-confinement.list
export LC_ALL=C

# The product files: offchain Haskell sources and the package file; every test directory, the end-to-end and demo directories and
# the evidence directory are not product code.
product_files() {
    local dir=$1
    if [[ -e $dir/.git ]]; then
        git -C "$dir" ls-files -- 'offchain/*.hs' 'offchain/cardano-keri.cabal'
    else
        (cd "$dir" && find offchain -type f \( -name '*.hs' -o -name cardano-keri.cabal \) | sort)
    fi | grep -v -E '(^|/)[^/]*-test/|^offchain/(test|e2e|demo|evidence)/|(^|/)(dist-newstyle|result)/'
}

# The lines of a file that count: all of an .hs file; of the package file, what is outside its test-suite stanzas and its test
# fixture globs.
counted_lines() {
    local file=$1
    case "$file" in
        *.cabal)
            awk '/^[A-Za-z]/ { skip = ($1 == "test-suite") } !skip' "$file" | grep -v -- '-test/' || true
            ;;
        *) cat "$file" ;;
    esac
}

# The lines of a file that mention Koios, sorted.
koios_lines() {
    local dir=$1 file=$2
    counted_lines "$dir/$file" | { grep -i koios || true; } | sort
}

# The headers of the list: kind|file|reason.
headers() {
    local dir=$1
    grep -E '^(allowed|waiting|pending-removal|pending-line)\|' "$dir/$list_name" || true
}

# The lines the list covers in a file, sorted: the "> " lines under the entries of that file, none for a pending-removal entry.
covered_lines() {
    local dir=$1 file=$2
    awk -v f="$file" '
        /^(allowed|waiting|pending-removal|pending-line)\|/ { split($0, a, "|"); cur = (a[2] == f && a[1] != "pending-removal"); next }
        /^> / { if (cur) print substr($0, 3) }
    ' "$dir/$list_name" | sort
}

check() {
    local dir=$1 failed=0 kind path rest file line
    if [[ ! -f $dir/$list_name ]]; then
        echo "FAIL: $list_name is missing" >&2
        return 1
    fi
    local work product removed
    work=$(mktemp -d "${TMPDIR:-/tmp}/koios-check.XXXXXX")
    product=$(product_files "$dir")
    removed=$(headers "$dir" | awk -F'|' '$1 == "pending-removal" { print $2 }' | sort -u)
    while IFS= read -r file; do
        [[ -n $file ]] || continue
        if grep -qx -F -- "$file" <<<"$removed"; then
            continue
        fi
        koios_lines "$dir" "$file" >"$work/actual"
        covered_lines "$dir" "$file" >"$work/covered"
        while IFS= read -r line; do
            echo "FAIL: $file: a line that mentions koios is covered by no entry of $list_name: $line" >&2
            failed=1
        done < <(comm -23 "$work/actual" "$work/covered")
        while IFS= read -r line; do
            echo "FAIL: $file: an entry covers a line that is no longer there (remove it from $list_name): $line" >&2
            failed=1
        done < <(comm -13 "$work/actual" "$work/covered")
    done <<<"$product"
    while IFS='|' read -r kind path rest; do
        [[ -n $kind ]] || continue
        if [[ ! -f $dir/$path ]]; then
            echo "FAIL: $kind entry $path: the file no longer exists; remove the entry" >&2
            failed=1
        elif ! grep -qx -F -- "$path" <<<"$product"; then
            echo "FAIL: $kind entry $path: the file is not product code" >&2
            failed=1
        fi
    done < <(headers "$dir")
    rm -rf "$work"
    return $failed
}

# Run the check on a copy and require the outcome: want=pass or want=fail, and for fail the text the diagnostic must hold.
expect() {
    local label=$1 dir=$2 want=$3 mention=${4:-}
    local out got
    if out=$(check "$dir" 2>&1); then
        got=pass
    else
        got=fail
    fi
    if [[ $got != "$want" ]]; then
        echo "SELF-TEST FAIL ($label): expected $want, the check said $got" >&2
        printf '%s\n' "$out" >&2
        exit 1
    fi
    if [[ -n $mention ]] && ! grep -q -F -- "$mention" <<<"$out"; then
        echo "SELF-TEST FAIL ($label): the diagnostic does not name $mention" >&2
        printf '%s\n' "$out" >&2
        exit 1
    fi
    echo "self-test ok: $label ($got)"
}

# A mutant must change its copy: an edit that did not apply would report "caught" while testing nothing.
applied() {
    local label=$1 before=$2 after=$3
    if [[ $before == "$after" ]]; then
        echo "SELF-TEST FAIL ($label): the mutation did not change the copy" >&2
        exit 1
    fi
}

# The file of the first entry of a kind.
file_of_kind() {
    local dir=$1 wanted=$2 kind path rest
    while IFS='|' read -r kind path rest; do
        if [[ $kind == "$wanted" ]]; then
            echo "$path"
            return
        fi
    done < <(headers "$dir")
}

run_self_test() {
    local work
    work=$(mktemp -d "${TMPDIR:-/tmp}/koios-confined.XXXXXX")
    trap "rm -rf '$work'" EXIT
    local clean=$work/clean
    mkdir -p "$clean/scripts"
    local f
    while IFS= read -r f; do
        mkdir -p "$clean/$(dirname "$f")"
        cp "$root/$f" "$clean/$f"
    done < <(product_files "$root")
    cp "$root/$list_name" "$clean/$list_name"

    expect "the clean tree" "$clean" pass

    local clone before after path kind n text listed victim=
    listed=$(headers "$clean" | cut -d'|' -f2 | sort -u)

    # a Koios call in a product file that is in no list
    while IFS= read -r f; do
        if [[ $f == *.hs ]] && (($(koios_lines "$clean" "$f" | grep -c .) == 0)) && ! grep -qx -F -- "$f" <<<"$listed"; then
            victim=$f
            break
        fi
    done < <(product_files "$clean")
    if [[ -z $victim ]]; then
        echo "SELF-TEST FAIL: no unlisted product file to add a Koios call to" >&2
        exit 1
    fi
    clone=$work/added
    cp -r "$clean" "$clone"
    before=$(cksum <"$clone/$victim")
    printf '\nreadViaKoios :: IO ()\nreadViaKoios = pure ()\n' >>"$clone/$victim"
    after=$(cksum <"$clone/$victim")
    applied "a Koios call added to $victim" "$before" "$after"
    expect "a Koios call added to a file in no list" "$clone" fail "$victim"

    # a new Koios occurrence in a file that already has an entry
    for kind in allowed; do
        path=$(file_of_kind "$clean" "$kind")
        [[ -n $path ]] || continue
        clone=$work/new-in-$kind
        cp -r "$clean" "$clone"
        before=$(cksum <"$clone/$path")
        case "$path" in
            *.cabal) sed -i '1a -- newly mentions koios' "$clone/$path" ;;
            *) printf '\nimport Cardano.KERI.Deployment.Koios.NewlyAdded (newlyAdded)\n' >>"$clone/$path" ;;
        esac
        after=$(cksum <"$clone/$path")
        applied "a new Koios occurrence in the file of an entry of kind $kind ($path)" "$before" "$after"
        expect "a new Koios occurrence in a file that has an entry of kind $kind" "$clone" fail "ewly"
    done

    # a covered line that is no longer there
    for kind in allowed; do
        path=$(file_of_kind "$clean" "$kind")
        [[ -n $path ]] || continue
        clone=$work/stale-$kind
        cp -r "$clean" "$clone"
        before=$(cksum <"$clone/$path")
        text=$(counted_lines "$clone/$path" | { grep -i koios || true; } | head -1)
        n=$(grep -n -x -F -- "$text" "$clone/$path" | head -1 | cut -d: -f1)
        sed -i "${n}d" "$clone/$path"
        after=$(cksum <"$clone/$path")
        applied "a covered line removed from the file of an entry of kind $kind ($path)" "$before" "$after"
        expect "an entry of kind $kind that covers a line no longer there" "$clone" fail "no longer there"
    done

    # an entry of a kind that is not allowed, whatever its file: each retired kind and one that never existed is refused by name
    path=$(file_of_kind "$clean" allowed)
    for kind in waiting pending-removal pending-line tolerated; do
        clone=$work/kind-$kind
        cp -r "$clean" "$clone"
        before=$(cksum <"$clone/$list_name")
        printf '\n%s|%s|a site that is promised to go\n' "$kind" "$path" >>"$clone/$list_name"
        after=$(cksum <"$clone/$list_name")
        applied "an entry of kind $kind added to the list" "$before" "$after"
        expect "an entry of the kind $kind" "$clone" fail "$kind entry"
    done

    echo "self-test passed"
}

if [[ -n $occurrences ]]; then
    koios_lines "$root" "$occurrences" | sed 's/^/> /'
    exit 0
fi

if $self_test; then
    run_self_test
    exit 0
fi

if check "$root"; then
    echo "koios is confined: every mention is at a listed site"
else
    exit 1
fi
