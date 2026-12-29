#!/usr/bin/env bash
# The comparison of names/contracts.sh, on two clones of this checkout's commit: equal as they are,
# and refused once one constant of a contract is changed in the second.
# usage: contracts-selftest.sh
set -euo pipefail
here=$(cd "$(dirname "$0")" && pwd)
repo=$(cd "$here/../.." && pwd)
work=$(mktemp -d)
trap 'rm -rf -- "$work"' EXIT
git clone --quiet "$repo" "$work/same"
git clone --quiet "$repo" "$work/changed"

bash "$here/contracts.sh" "$work/same" "$work/changed"

file=$work/changed/onchain/lib/cardano_keri/consumer.ak
old='pub const release_waiting_time: Int = 300_000'
[ "$(grep -Fxc "$old" "$file")" = 1 ] || { echo "selftest: the constant to change is not there once" >&2; exit 1; }
sed -i "s/^$old\$/pub const release_waiting_time: Int = 300_001/" "$file"
status=0
bash "$here/contracts.sh" "$work/same" "$work/changed" > "$work/out" || status=$?
cat "$work/out"
[ "$status" = 1 ] && grep -q '^differs contract consumer_identity_example\.' "$work/out" ||
    { echo "selftest: a changed constant was not refused (exit $status)" >&2; exit 1; }
echo "ok      a changed constant is refused"
