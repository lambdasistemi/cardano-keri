#!/usr/bin/env bash
# The release's kli file is this tree's offchain/demo/kli.py behind a header that names what it needs, with two lines filled in.
#
#   check-kli-file.sh FILE VERSION COMMIT
#   check-kli-file.sh --self-test FILE VERSION COMMIT
#
# Refused, each by name: no file; another first line; a header that names another release or commit; a program that is not this tree's
# offchain/demo/kli.py; a release line that was not filled in; witness pool files that are not, whole, the two made from deploy/preprod/witnesses.json; needs that are not
# the packages of offchain/test/keri-fixtures/uv.lock, which the demo shell's kli is built from; another Python than that lock's; a header that is not, line for
# line, the expected one, with the date of COMMIT in UTC: a line missing, added, doubled or moved. That date is read with git, so COMMIT must be in the
# history of the tree this script is in.
# The self-test alters the file in one way at a time and requires the check to refuse it for that reason.
set -euo pipefail

self=${BASH_SOURCE[0]}
tree=$(cd "$(dirname "$self")/../.." && pwd)

die() {
  echo "check-kli-file: $*" >&2
  exit 1
}

if [[ ${1:-} == --self-test ]]; then
  shift
  file=${1:?usage: check-kli-file.sh --self-test FILE VERSION COMMIT}
  version=${2:?}
  commit=${3:?}
  work=$(mktemp -d)
  trap 'rm -rf "$work"' EXIT
  bash "$self" "$file" "$version" "$commit" || die "self-test: the file itself is refused, so a refusal of a wrong copy says nothing"
  refused() { # refused REASON SED-SCRIPT: a copy of the file through sed is refused, with REASON
    sed "$2" "$file" >"$work/copy"
    ! cmp -s "$file" "$work/copy" || die "self-test: '$2' changed nothing"
    refused_file "$1" "$work/copy" "$version" "$commit"
  }
  refused_file() { # refused_file REASON FILE VERSION COMMIT
    local reason=$1
    shift
    if bash "$self" "$@" >"$work/out" 2>&1; then die "self-test: accepted, expected the refusal '$reason'"; fi
    grep -qF -- "$reason" "$work/out" || die "self-test: refused for another reason than '$reason': $(cat "$work/out")"
    echo "ok: refused: $reason"
  }
  refused_file "no file" "$work/absent" "$version" "$commit"
  refused_file "names another release or commit" "$file" 9.9.9.9 "$commit"
  refused_file "names another release or commit" "$file" "$version" 0000000000000000000000000000000000000000
  refused "first line" '1s/uv run --script/python3/'
  refused "is not this tree's offchain/demo/kli.py" '$a print("added")'
  refused "release line" 's/^RELEASE = .*/RELEASE = None/'
  refused "witness pool" 's/^\(BUILT_IN = .*\)BCZT7to0flgH8Kb98kiOkexEJYNQcyhuldaS__c5QaLI/\1BCZT7to0flgH8Kb98kiOkexEJYNQcyhuldaS__c5QaLJ/'
  refused "witness pool" 's/witness-2\.preprod\.plutimus\.com/witness-2.example.org/g'
  refused "witness pool" 's/^BUILT_IN = .*/BUILT_IN = None/'
  refused "witness pool" 's/\\"toad\\":2/\\"toad\\":3/'
  refused "witness pool" 's/\\"transferable\\":true/\\"transferable\\":true,\\"estOnly\\":true/'
  refused "witness pool" 's/^BUILT_IN = {/BUILT_IN = {"other.json":"{}",/'
  refused "packages of" 's/"hio==[^"]*"/"hio==0.0.1"/'
  refused "packages of" '/^#     "lmdb==/d'
  refused "another Python" 's/^# requires-python = .*/# requires-python = ">=3.9"/'
  refused "not, line for line" '/^# \[tool\.uv\]$/d; /^# exclude-newer = /d'
  refused "not, line for line" 's/^# exclude-newer = .*/# exclude-newer = "2099-01-01T00:00:00Z"/'
  refused "not, line for line" '/^# \[tool\.uv\]$/a # index-url = "https://example.org/simple"'
  refused "not, line for line" '/^# exclude-newer = /p'
  refused "not, line for line" '/^#     "attrs==/{h;d}; /^#     "blake3==/G'
  # the same file naming, everywhere it names its commit, one that is not there
  sed "s/$commit/0000000000000000000000000000000000000000/g" "$file" >"$work/elsewhere"
  refused_file "is not in this tree's history" "$work/elsewhere" "$version" 0000000000000000000000000000000000000000
  echo "check-kli-file self-test: each wrong copy is refused for its own reason"
  exit 0
fi

file=${1:?usage: check-kli-file.sh FILE VERSION COMMIT}
version=${2:?}
commit=${3:?}
source=$tree/offchain/demo/kli.py
lock=$tree/offchain/test/keri-fixtures/uv.lock
manifest=$tree/deploy/preprod/witnesses.json

[[ -f $file ]] || die "no file at $file"
[[ $(head -n 1 "$file") == '#!/usr/bin/env -S uv run --script' ]] || die "the first line does not run the file with uv: $(head -n 1 "$file")"

keripy=$(sed -n 's/^KERIPY = "\(.*\)"$/\1/p' "$source")
[[ -n $keripy ]] || die "offchain/demo/kli.py names no keripy version"
[[ $(sed -n 2p "$file") == "# ckeri $version (commit $commit): kli of keripy $keripy" ]] ||
  die "the header names another release or commit than $version at $commit: $(sed -n 2p "$file")"
grep -qxF "RELEASE = \"ckeri $version (commit $commit)\"" "$file" || die "the release line does not name $version at $commit"

# the program: everything after the header, with the two filled lines emptied again
sed '1,/^# \/\/\/$/d' "$file" | sed 's/^RELEASE = .*/RELEASE = None/; s/^BUILT_IN = .*/BUILT_IN = None/' | cmp -s - "$source" ||
  die "the program in the file is not this tree's offchain/demo/kli.py"

built=$(sed -n 's/^BUILT_IN = //p' "$file")
# the two files whole, as offchain/flake.nix makes them: the manifest's introductions and witnesses, a threshold of 2, one key now and next
jq -e --slurpfile manifest "$manifest" '
  keys == ["preprod-witness-pool.json", "preprod-witnesses.json"] and
  (."preprod-witnesses.json" | fromjson) == {dt: "2026-12-07T00:00:00.000000+00:00", iurls: ($manifest[0] | map(.oobi))} and
  (."preprod-witness-pool.json" | fromjson) ==
    {transferable: true, wits: ($manifest[0] | map(.aid)), toad: 2, icount: 1, isith: 1, ncount: 1, nsith: 1}' <<<"$built" >/dev/null 2>&1 ||
  die "the witness pool files in the file are not the two made from deploy/preprod/witnesses.json with a threshold of 2 and one key now and next"

needs=$(sed -n '/^# dependencies = \[$/,/^# \]$/s/^#     "\(.*\)",$/\1/p' "$file" | LC_ALL=C sort)
locked=$(awk '
  /^\[\[package\]\]$/ { name = ""; version = "" }
  /^name = / && name == "" { gsub(/"/, "", $3); name = $3 }
  /^version = / && version == "" { gsub(/"/, "", $3); version = $3 }
  /^source = \{ registry = / { print name "==" version }' "$lock" | LC_ALL=C sort)
[[ -n $locked && $needs == "$locked" ]] || die "the needs in the file are not the packages of offchain/test/keri-fixtures/uv.lock"
grep -qxF "keri==$keripy" <<<"$needs" || die "the needs in the file are not the packages of offchain/test/keri-fixtures/uv.lock: keri==$keripy is not one"

python=$(sed -n 's/^requires-python = "\(.*\)"$/\1/p' "$lock" | head -n 1 | tr -d ' ')
{ [[ -n $python ]] && grep -qxF "# requires-python = \"$python\"" "$file"; } || die "the file names another Python than the lock's $python"

# the header whole, line for line: a line that is missing, added, doubled or out of its place is refused. Its date is the commit's, which git is asked for.
command -v git >/dev/null || die "git is needed: the header's date is read from the commit"
git -C "$tree" cat-file -e "$commit^{commit}" 2>/dev/null ||
  die "the commit $commit is not in this tree's history, so the date its packages stop at cannot be read"
date=$(TZ=UTC0 git -C "$tree" show --no-patch --no-show-signature --date=format-local:%Y-%m-%dT%H:%M:%SZ --format=%cd "$commit^{commit}")
want=$(
  printf '%s\n' '#!/usr/bin/env -S uv run --script' "# ckeri $version (commit $commit): kli of keripy $keripy" '# /// script' \
    "# requires-python = \"$python\"" '# dependencies = ['
  sed 's/.*/#     "&",/' <<<"$locked"
  printf '%s\n' '# ]' '# [tool.uv]' "# exclude-newer = \"$date\"" '# ///'
)
got=$(sed -n '1,/^# \/\/\/$/p' "$file")
[[ $got == "$want" ]] ||
  die "the header is not, line for line, the one of this tree at $commit: $(diff <(printf '%s\n' "$want") <(printf '%s\n' "$got") | head -n 4)"

echo "ok: $(basename "$file") is this tree's kli.py for ckeri $version at $commit, with the manifest's witness pool and the locked packages"
