#!/usr/bin/env bash
# Koios is one provider behind the standard interface, chosen when the provider is built from the settings and nowhere else: a
# case-insensitive "koios" in product code (offchain Haskell sources and the package file, tests excluded) is accepted only in a file
# listed in scripts/koios-confinement.list, under one of four kinds:
#
#   allowed          provider construction, or the --koios-url / --koios-token-file settings and their wiring
#   waiting          a site that still reads or writes through Koios because the standard interface lacks the read, or the site waits for its
#                    port to it; each entry names the reason. The entry must go when its site is ported: the check fails when a
#                    listed file no longer mentions Koios, so the list shrinks as sites are ported
#   pending-removal  a file another change deletes; the check fails when the file no longer exists, so the entry is emptied by the
#                    commit that rebases onto that change
#   pending-line     a line another change removes from a file that stays (the fourth field is the exact text of the line); the
#                    check fails when that text is gone from the file
#
# A file that mentions Koios and is in no list fails the check.
#
#   check-koios-confined.sh              check the working tree this script is in
#   check-koios-confined.sh --self-test  prove the check can fail, on a temporary copy, then that the clean copy passes
#   check-koios-confined.sh --root DIR   check the tree at DIR (used by the self-test)
set -euo pipefail

here=$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)
root=$here
self_test=false
while [[ $# -gt 0 ]]; do
    case "$1" in
        --self-test) self_test=true ;;
        --root)
            shift
            root=$(cd "$1" && pwd)
            ;;
        *)
            echo "usage: $0 [--self-test | --root DIR]" >&2
            exit 2
            ;;
    esac
    shift
done

list_name=scripts/koios-confinement.list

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

# The Koios lines of a file, less the lines a pending-line entry names.
koios_lines() {
    local dir=$1 file=$2 kind path text
    local excluded=()
    while IFS='|' read -r kind path text _; do
        if [[ $kind == pending-line && $path == "$file" ]]; then
            excluded+=("$text")
        fi
    done < <(entries "$dir")
    local lines
    lines=$(counted_lines "$dir/$file" | grep -i koios || true)
    local text_
    for text_ in ${excluded[@]+"${excluded[@]}"}; do
        lines=$(printf '%s\n' "$lines" | grep -v -F -- "$text_" || true)
    done
    printf '%s\n' "$lines" | grep -c . || true
}

# The list's entries: kind|file|reason, or pending-line|file|text|reason.
entries() {
    local dir=$1
    grep -v -E '^[[:space:]]*(#|$)' "$dir/$list_name"
}

check() {
    local dir=$1 failed=0 kind path rest
    if [[ ! -f $dir/$list_name ]]; then
        echo "FAIL: $list_name is missing" >&2
        return 1
    fi
    local product
    product=$(product_files "$dir")
    local listed
    listed=$(entries "$dir" | cut -d'|' -f2 | sort -u)
    local file count
    while IFS= read -r file; do
        [[ -n $file ]] || continue
        count=$(koios_lines "$dir" "$file")
        if ((count > 0)) && ! grep -qx -F -- "$file" <<<"$listed"; then
            echo "FAIL: koios appears in $file ($count line(s)) and the file is in no list of $list_name" >&2
            failed=1
        fi
    done <<<"$product"
    while IFS='|' read -r kind path rest; do
        [[ -n $kind ]] || continue
        case "$kind" in
            allowed | waiting)
                if [[ ! -f $dir/$path ]]; then
                    echo "FAIL: $kind entry $path: the file no longer exists; remove the entry" >&2
                    failed=1
                elif (($(koios_lines "$dir" "$path") == 0)); then
                    echo "FAIL: $kind entry $path: the file no longer mentions koios; remove the entry" >&2
                    failed=1
                fi
                ;;
            pending-removal)
                if [[ ! -f $dir/$path ]]; then
                    echo "FAIL: pending-removal entry $path: the file no longer exists; remove the entry" >&2
                    failed=1
                fi
                ;;
            pending-line)
                local text=${rest%%|*}
                if [[ ! -f $dir/$path ]]; then
                    echo "FAIL: pending-line entry $path: the file no longer exists; remove the entry" >&2
                    failed=1
                elif ! grep -q -F -- "$text" "$dir/$path"; then
                    echo "FAIL: pending-line entry $path: the line '$text' is gone; remove the entry" >&2
                    failed=1
                fi
                ;;
            *)
                echo "FAIL: unknown kind '$kind' in $list_name" >&2
                failed=1
                ;;
        esac
    done < <(entries "$dir")
    return $failed
}

# Run the check on a copy and require the outcome: expect=pass or expect=fail, and for fail the text the diagnostic must hold.
expect() {
    local label=$1 dir=$2 want=$3 mention=${4:-}
    local out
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

    # a Koios call in a product file that is in no list
    local clone victim
    local listed
    listed=$(entries "$clean" | cut -d'|' -f2 | sort -u)
    victim=
    while IFS= read -r f; do
        if [[ $f == *.hs ]] && (($(koios_lines "$clean" "$f") == 0)) && ! grep -qx -F -- "$f" <<<"$listed"; then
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
    local before after
    before=$(cksum <"$clone/$victim")
    printf '\nreadViaKoios :: IO ()\nreadViaKoios = pure ()\n' >>"$clone/$victim"
    after=$(cksum <"$clone/$victim")
    applied "a Koios call added to $victim" "$before" "$after"
    expect "a Koios call added to a file in no list" "$clone" fail "$victim"

    local kind path
    # a waiting or allowed entry whose file no longer mentions Koios
    for kind in allowed waiting; do
        path=$(entries "$clean" | awk -F'|' -v k="$kind" '$1 == k { print $2; exit }')
        [[ -n $path ]] || continue
        clone=$work/stale-$kind
        cp -r "$clean" "$clone"
        before=$(cksum <"$clone/$path")
        sed -i 's/[Kk][Oo][Ii][Oo][Ss]/provider/g' "$clone/$path"
        after=$(cksum <"$clone/$path")
        applied "the file of an entry of kind $kind cleared of koios ($path)" "$before" "$after"
        expect "an entry of kind $kind whose file no longer mentions koios" "$clone" fail "$path"
    done

    # a pending-removal entry whose file is gone
    path=$(entries "$clean" | awk -F'|' '$1 == "pending-removal" { print $2; exit }')
    if [[ -n $path ]]; then
        clone=$work/removed
        cp -r "$clean" "$clone"
        rm "$clone/$path"
        [[ ! -e $clone/$path ]] || { echo "SELF-TEST FAIL: the file was not removed" >&2; exit 1; }
        expect "a pending-removal file that is gone" "$clone" fail "$path"
    fi

    # a pending-line entry whose line is gone
    local text
    while IFS='|' read -r kind path text _; do
        [[ $kind == pending-line ]] || continue
        clone=$work/line-gone
        cp -r "$clean" "$clone"
        before=$(cksum <"$clone/$path")
        grep -v -F -- "$text" "$clone/$path" >"$clone/$path.new" || true
        mv "$clone/$path.new" "$clone/$path"
        after=$(cksum <"$clone/$path")
        applied "a pending line removed from $path" "$before" "$after"
        expect "a pending-line entry whose line is gone" "$clone" fail "$path"
        break
    done < <(entries "$clean")

    echo "self-test passed"
}

if $self_test; then
    run_self_test
    exit 0
fi

if check "$root"; then
    echo "koios is confined: every mention is in a listed file"
else
    exit 1
fi
