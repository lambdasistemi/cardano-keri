#!/usr/bin/env bash
# A change of the map of names claims a renaming: the model and the contracts of this checkout are
# then those of the base revision under that map. With the base's map, or none, nothing is claimed.
# usage: since-base.sh BASE-REVISION      needs lake; builds both sides.
set -euo pipefail
(( $# == 1 )) || { echo "usage: since-base.sh BASE-REVISION" >&2; exit 2; }
here=$(cd "$(dirname "$0")" && pwd)
repo=$(cd "$here/../.." && pwd)
base=$(git -C "$repo" rev-parse --verify "$1^{commit}")
map=lean/names/renaming.map
allowance=lean/names/renaming.allowance

had=1
git -C "$repo" cat-file -e "$base:$map" 2>/dev/null || had=0
if [ ! -f "$repo/$map" ]; then
    (( had == 0 )) || { echo "refused the map of names of the base is gone: $map"; exit 1; }
    echo "no map of names: no renaming is claimed"
    exit 0
fi
if (( had )) && git -C "$repo" diff --quiet "$base" -- "$map"; then
    echo "the map of names is the base's: no renaming is claimed"
    exit 0
fi
grep -Eq '^[^#[:space:]][^→]* → [^[:space:]]' "$repo/$map" || { echo "refused the map of names has no line: $map"; exit 1; }

work=$(mktemp -d)
trap 'rm -rf -- "$work"' EXIT
git clone --quiet "$repo" "$work/base"
git -C "$work/base" checkout --quiet "$base"
for side in "$work/base" "$repo"; do
    (cd "$side/lean" && lake build CardanoKeri CardanoKeriStatements CardanoKeriFreshness)
done
arguments=("$work/base/lean" "$repo/lean" "$repo/$map")
[ ! -f "$repo/$allowance" ] || arguments+=("$repo/$allowance")
status=0
bash "$here/run.sh" "${arguments[@]}" || status=1
bash "$here/contracts.sh" "$work/base" "$repo" || status=1
exit $status
