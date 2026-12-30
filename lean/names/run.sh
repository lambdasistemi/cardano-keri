#!/usr/bin/env bash
# Whether a new build of the model is the old one under other names; every difference is named.
# Both directories are lean/ directories already built:
#   lake build CardanoKeri CardanoKeriStatements CardanoKeriFreshness
# usage: run.sh OLD-LEAN-DIR NEW-LEAN-DIR MAP [ALLOWANCE]
# MAP: lines "old full name → new full name". ALLOWANCE: one line for each occurrence, the old
# declaration, the number of the occurrence among the texts of its value, the old text and the new
# one, separated by tabs. The indent of a derived printing function that moved with a field name is
# listed the same way, numbered among the indents of the value. Exit 0: the same model; 1: a
# difference or a refusal.
set -euo pipefail
(( $# == 3 || $# == 4 )) || { echo "usage: run.sh OLD-LEAN-DIR NEW-LEAN-DIR MAP [ALLOWANCE]" >&2; exit 2; }
here=$(cd "$(dirname "$0")" && pwd)
old=$(cd "$1" && pwd)
new=$(cd "$2" && pwd)
map=$(realpath -e "$3")
tmp=$(mktemp -d)
trap 'rm -rf -- "$tmp"' EXIT
if (( $# == 4 )); then allowance=$(realpath -e "$4"); else allowance=$tmp/none; : > "$allowance"; fi
# An inherited search path would be added behind each build's own.
unset LEAN_PATH

# A link or a special file is not a source that can be compared: what stands behind it is neither
# listed nor hashed.
refused=0
for side in old new; do
    (cd "${!side}" && find lakefile.lean lake-manifest.json lean-toolchain retired-singular CardanoKeri.lean CardanoKeri \
        ! -type f ! -type d) > "$tmp/odd"
    while read -r file; do echo "refused the $side directory has a link or a special file among its sources: $file"; refused=1; done < "$tmp/odd"
done
(( refused == 0 )) || exit 1

# The comparison reads the model's own declarations, so the two builds must rest on the same
# foundations: the same package description, compiler and vendored theorems, and Singular as pinned.
# Checked before any call of lake, which may move a checkout.
foundations() { (cd "$1" && find lakefile.lean lake-manifest.json lean-toolchain retired-singular -type f -print0 | xargs -0 sha256sum | LC_ALL=C sort); }
foundations "$old" > "$tmp/old-foundations"
foundations "$new" > "$tmp/new-foundations"
LC_ALL=C comm -3 "$tmp/old-foundations" "$tmp/new-foundations" | sed 's/^.*  //' | LC_ALL=C sort -u > "$tmp/differing"
while read -r file; do echo "refused the two builds differ in $file"; refused=1; done < "$tmp/differing"
pin=$(grep -o '"rev": *"[0-9a-f]\{40\}"' "$old/lake-manifest.json" | sed 's/.*: *"//; s/"//')
for side in old new; do
    checkout=${!side}/.lake/packages/singular
    revision=$(git -C "$checkout" rev-parse HEAD 2>/dev/null) || revision=none
    if [ "$revision" != "$pin" ]; then
        echo "refused the Singular checkout of the $side directory is not at the pinned revision $pin"; refused=1
        continue
    fi
    git -C "$checkout" status --porcelain > "$tmp/changed"
    while read -r _ file; do echo "refused the Singular checkout of the $side directory has a changed file: $file"; refused=1; done < "$tmp/changed"
done
(( refused == 0 )) || exit 1
[ "$(cd "$old" && lake env lean --githash)" = "$(cd "$new" && lake env lean --githash)" ] ||
    { echo "refused the two builds use different versions of Lean"; exit 1; }

# Every source module of the model is compared, so every one must have been built from its present
# source, also one that no library reaches.
unbuilt=0
for side in old new; do
    dir=${!side}
    (cd "$dir" && find CardanoKeri.lean CardanoKeri -name '*.lean' | LC_ALL=C sort | sed 's|\.lean$||; s|/|.|g') > "$tmp/$side"
    while read -r module; do
        [ -f "$dir/.lake/build/lib/lean/${module//.//}.olean" ] || { echo "refused not built in the $side directory: $module"; unbuilt=1; }
    done < "$tmp/$side"
    mapfile -t targets < <(sed 's/^/+/' "$tmp/$side")
    (cd "$dir" && lake build --no-build "${targets[@]}" > "$tmp/stale" 2>&1) ||
        { echo "refused the $side directory is not built from its present sources"; tail -5 "$tmp/stale"; unbuilt=1; }
done
(( unbuilt == 0 )) || exit 1

oldpath=$(cd "$old" && lake env printenv LEAN_PATH)
newpath=$(cd "$new" && lake env printenv LEAN_PATH)
(cd "$new" && lake env lean --run "$here/Compare.lean" "$oldpath" "$newpath" \
    "$tmp/old" "$tmp/new" "$map" "$allowance")
