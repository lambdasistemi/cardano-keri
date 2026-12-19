#!/usr/bin/env bash
# The three Singular revisions this repository is built against, and how they relate.
#
#   check-singular-pins.sh [--repository <path or url of Singular>] [--root <directory>]
#   check-singular-pins.sh --self-test [--repository <path or url of Singular>]
#
# The Lean model is bound to one Singular commit (group "lean"), the Aiken package consumer and the staged registry package to another (group "aiken"), and the Haskell
# code is built against a third (group "haskell"). The three are written in `scripts/singular-pins.txt` together with the relations between them, and every place that carries one of them is listed in this file. The check
# reads each place (it edits none), requires every place to carry the revision of its group, requires each group to be exactly the one the statement names, and
# requires the relation the statement names to hold in Singular's own history. A pin that moves without the statement moving with it fails; so does a place nobody
# listed that carries one of the three revisions.
#
# Singular is read from its public repository unless --repository names another (a clone or a path); only the commit graph is fetched.
set -euo pipefail

here=$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)
default_root=$(cd "$here/.." && pwd)
statement_name=scripts/singular-pins.txt
tmpdirs=()
trap '[[ ${#tmpdirs[@]} -eq 0 ]] || rm -rf -- "${tmpdirs[@]}"' EXIT
hex='[0-9a-f]{40}'

# group@file@how@argument@how many revisions the place must carry
#   match  : the first capture group of the extended expression on each line of the file
#   jq     : each value the filter prints
#   cabal  : the tag of each Singular source-repository-package (the registry library and the two provider packages it needs, one per subdirectory)
#   literal: the text of the argument itself, which takes the revision from the input of the place (a checkout that follows its input)
#   nixrev : the `rev` of the Nix attribute block named by the argument
locations=(
  "aiken@onchain/stage-dependencies.sh@match@revision=($hex)@1"
  "aiken@aiken-singular-consumer/check.sh@match@expected=($hex)@1"
  "aiken@aiken-singular-consumer/flake.nix@match@lambdasistemi/singular/($hex)\"@1"
  "aiken@aiken-singular-consumer/flake.lock@jq@.nodes.singular.locked.rev, .nodes.singular.original.rev@2"
  "aiken@aiken-singular-consumer/lib/singular_compatibility/interface_tests.ak@match@^//// ($hex), issues@1"
  "lean@lean/flake.nix@match@lambdasistemi/singular/($hex)\"@1"
  "lean@lean/flake.nix@literal@rev = singular.rev;@1"
  "lean@lean/flake.lock@jq@.nodes.singular.locked.rev, .nodes.singular.original.rev@2"
  "lean@lean/lake-manifest.json@jq@.packages[] | select(.name == \"singular\") | .rev, .inputRev@2"
  "lean@lean/lakefile.lean@match@\"($hex)\"@1"
  "lean@lean/check-singular-dependency.sh@match@expected=($hex)@1"
  "lean@lean/CardanoKeri/ConsumerBytesVectors.lean@match@\\(\"singular\", toJson \"($hex)\"\\)@1"
  "lean@lean/CardanoKeri/ReaderStatusVectors.lean@match@\\(\"singular\", toJson \"($hex)\"\\)@1"
  "lean@lean/consumer-identity-vectors.json@jq@.singular@1"
  "lean@lean/reader-status-vectors.json@jq@.singular@1"
  "lean@lean/retained-parking/theorem-stories.json@jq@.singular@1"
  "lean@lean/retained-parking/story-bindings.mjs@match@singular:'($hex)'@1"
  "lean@simulator/consumer-bindings.mjs@match@singular:'($hex)'@1"
  "lean@simulator/consumer-model-bindings.json@jq@.singular@1"
  "lean@specs/400-offered-interface/model-provenance.json@jq@.publicSingularCommit@1"
  "lean@offchain/test/keri-fixtures/fixtures/reader-status-vectors.json@jq@.singular@1"
  "lean@offchain/flake.lock@jq@.nodes.singular.locked.rev, .nodes.singular.original.rev@2"
  "aiken@offchain/flake.nix@nixrev@aikenSingularRegistry@1"
  "haskell@offchain/cabal.project@cabal@@3"
  "haskell@offchain/cabal.project.devshell@cabal@@3"
  "haskell@offchain/flake.nix@match@lambdasistemi/singular/($hex)\\?dir=@2"
  "haskell@offchain/flake.lock@jq@.nodes.singularDevnet.locked.rev, .nodes.singularDevnet.original.rev, .nodes.singularBlueprint.locked.rev, .nodes.singularBlueprint.original.rev@4"
)

fail() {
  echo "FAIL: $*" >&2
  exit 1
}

# values <root> <file> <how> <argument> : the revisions the place carries, one per line.
values() {
  local root=$1 file=$2 how=$3 arg=$4
  [[ -f "$root/$file" ]] || { echo "missing:$file"; return 0; }
  case "$how" in
    match) sed -nE "s#^.*${arg}.*\$#\\1#p" "$root/$file" ;;
    jq) jq -r "$arg" "$root/$file" ;;
    literal) grep -F -- "$arg" "$root/$file" | sed -e "s/.*/literal/" ;;
    cabal)
      awk '/^source-repository-package/ { found = 0 } /location: https:\/\/github.com\/lambdasistemi\/singular$/ { found = 1 } found && /tag:/ { print $2; found = 0 }' "$root/$file"
      ;;
    nixrev)
      awk -v name="$arg" '$0 ~ name " = " { inside = 1 } inside && /rev = "/ { gsub(/.*rev = "|".*/, ""); print; exit }' "$root/$file"
      ;;
    *) echo "unknown how: $how" >&2; return 1 ;;
  esac
}

# statement <root> <key> : the value the statement gives to a key.
statement() {
  sed -nE "s/^$2[[:space:]]+([^[:space:]#]+).*/\\1/p" "$1/$statement_name" | head -n 1
}

# check_places <root> : every place carries the revision of its group, and no unlisted place carries either revision.
check_places() {
  local root=$1 lean aiken haskell entry group file how arg count want found line
  lean=$(statement "$root" lean)
  aiken=$(statement "$root" aiken)
  haskell=$(statement "$root" haskell)
  [[ "$lean" =~ ^$hex$ ]] || fail "$statement_name does not state the lean revision"
  [[ "$aiken" =~ ^$hex$ ]] || fail "$statement_name does not state the aiken revision"
  [[ "$haskell" =~ ^$hex$ ]] || fail "$statement_name does not state the haskell revision"
  for entry in "${locations[@]}"; do
    IFS='@' read -r group file how arg count <<<"$entry"
    case "$group" in lean) want=$lean ;; aiken) want=$aiken ;; haskell) want=$haskell ;; *) fail "unknown group $group" ;; esac
    found=$(values "$root" "$file" "$how" "$arg")
    [[ "$found" != missing:* ]] || fail "$file is listed as carrying the $group revision and is not there"
    [[ $(grep -c . <<<"$found") -eq $count ]] || fail "$file carries $(grep -c . <<<"$found") revisions where $count are expected (the place changed shape, or the revision was removed)"
    while IFS= read -r line; do
      [[ "$line" == "$want" || ( "$how" == literal && "$line" == literal ) ]] || fail "$file carries $line; the statement gives the $group revision as $want"
    done <<<"$found"
    echo "ok   $group  $want  $file"
  done
  # A place nobody listed that carries one of the three revisions: a pin the check does not read. The files that only state or name them are not places: the statement, the list of
  # pins with no release yet (read by scripts/check-release-pinned-upstreams.sh) and this script.
  local listed unlisted
  listed=$(printf '%s\n' "${locations[@]}" | cut -d'@' -f2 | LC_ALL=C sort -u)
  unlisted=$(
    cd "$root"
    { grep -rlIE -e "$lean" -e "$aiken" -e "$haskell" --exclude-dir=.git --exclude-dir=dist-newstyle --exclude-dir=build --exclude-dir=.lake --exclude-dir=node_modules . || true; } \
      | sed 's|^\./||' | grep -vE '\.md$|^scripts/singular-pins\.txt$|^scripts/unreleased-pins\.txt$|^scripts/check-singular-pins\.sh$' | LC_ALL=C sort -u \
      | LC_ALL=C comm -23 - <(printf '%s\n' "$listed")
  )
  [[ -z "$unlisted" ]] || fail "a file carries a Singular revision and is not listed in $(basename "$0"): $(tr '\n' ' ' <<<"$unlisted")"
  echo "ok   no unlisted file carries either revision"
}

# relations <root> : the relations the statement names, one per line, each as "<earlier group> <later group>".
relations() {
  local root=$1 line known=$'lean-is-an-ancestor-of-aiken\naiken-is-an-ancestor-of-haskell' stated
  stated=$(sed -nE 's/^relation[[:space:]]+([^[:space:]#]+).*/\1/p' "$root/$statement_name" | LC_ALL=C sort)
  [[ "$stated" == "$(LC_ALL=C sort <<<"$known")" ]] || fail "$statement_name states the relations '$(tr '\n' ' ' <<<"$stated")', and this check knows exactly '$(tr '\n' ' ' <<<"$known")'"
  sed -E 's/^(.*)-is-an-ancestor-of-(.*)$/\1 \2/' <<<"$known"
}

# check_relation <root> <repository> : each relation the statement names holds in Singular's history.
check_relation() {
  local root=$1 repository=$2 work earlier later earlier_rev later_rev parent
  relations "$root" > /dev/null
  work=$(mktemp -d)
  tmpdirs+=("$work")
  if [[ -d "$repository/.git" || -f "$repository/HEAD" ]]; then
    git -c safe.directory='*' clone -q --bare --filter=blob:none --no-local "$repository" "$work/singular.git" 2>/dev/null \
      || git clone -q --bare "$repository" "$work/singular.git"
  else
    git clone -q --bare --filter=blob:none "$repository" "$work/singular.git"
  fi
  local git_singular=(git -C "$work/singular.git")
  while read -r earlier later; do
    earlier_rev=$(statement "$root" "$earlier")
    later_rev=$(statement "$root" "$later")
    "${git_singular[@]}" cat-file -e "$earlier_rev^{commit}" || fail "the $earlier revision $earlier_rev is not a commit of Singular"
    "${git_singular[@]}" cat-file -e "$later_rev^{commit}" || fail "the $later revision $later_rev is not a commit of Singular"
    "${git_singular[@]}" merge-base --is-ancestor "$earlier_rev" "$later_rev" \
      || fail "the $earlier revision $earlier_rev is not an ancestor of the $later revision $later_rev in Singular"
    echo "ok   $earlier $earlier_rev is an ancestor of $later $later_rev ($("${git_singular[@]}" rev-list --count "$earlier_rev..$later_rev") commits apart)"
    # The control: the same question asked about a commit and its own parent must be refused.
    parent=$("${git_singular[@]}" rev-parse "$later_rev^")
    if "${git_singular[@]}" merge-base --is-ancestor "$later_rev" "$parent"; then
      fail "control: the relation holds from a commit to its own parent, so it cannot tell a wrong pair"
    fi
    echo "ok   control: a commit is not an ancestor of its own parent"
  done < <(relations "$root")
}

run_check() {
  local root=$1 repository=$2
  [[ -f "$root/$statement_name" ]] || fail "$statement_name is missing"
  check_places "$root"
  check_relation "$root" "$repository"
}

# --self-test : the check against copies of the places with one thing wrong each time. Each wrong copy must be refused for the reason named; the unchanged copy must pass.
self_test() {
  local repository=$1 work copy case_name expected fake_rev stated_lean stated_aiken stated_haskell file
  work=$(mktemp -d)
  tmpdirs+=("$work")
  fake_rev=0123456789abcdef0123456789abcdef01234567
  stated_lean=$(statement "$default_root" lean)
  stated_aiken=$(statement "$default_root" aiken)
  stated_haskell=$(statement "$default_root" haskell)

  fresh_copy() {
    copy=$work/$1
    mkdir -p "$copy"
    (
      cd "$default_root"
      { printf '%s\n' "$statement_name"; printf '%s\n' "${locations[@]}" | cut -d'@' -f2; } | LC_ALL=C sort -u | while read -r f; do
        mkdir -p "$copy/$(dirname "$f")"
        cp "$f" "$copy/$f"
      done
    )
  }
  # refused <name> <reason fragment> : run the check on the current copy and require a refusal that names the fragment.
  refused() {
    local out
    if out=$(run_check "$copy" "$repository" 2>&1); then
      echo "FAIL control $1: the check accepted a wrong copy" >&2
      exit 1
    fi
    grep -Fq -- "$2" <<<"$out" || { echo "FAIL control $1: refused for another reason than '$2':" >&2; echo "$out" | tail -n 3 >&2; exit 1; }
    echo "ok   control $1: refused ($2)"
  }

  fresh_copy unchanged
  run_check "$copy" "$repository" > "$work/unchanged.log" 2>&1 || { cat "$work/unchanged.log" >&2; fail "the unchanged copy was refused"; }
  echo "ok   the places as committed pass"

  # One place of each group, and of each way of reading a place, carries another revision.
  for file in onchain/stage-dependencies.sh aiken-singular-consumer/flake.lock lean/lakefile.lean lean/consumer-identity-vectors.json offchain/flake.nix offchain/cabal.project; do
    fresh_copy "moved-$(tr '/' '_' <<<"$file")"
    sed -i "0,/$stated_lean/s//$fake_rev/;0,/$stated_aiken/s//$fake_rev/;0,/$stated_haskell/s//$fake_rev/" "$copy/$file"
    refused "a revision moved in $file" "$file carries $fake_rev"
  done

  # The statement moves without the places.
  fresh_copy statement-moved
  sed -i "s/^haskell .*/haskell $fake_rev/" "$copy/$statement_name"
  refused "the statement moved alone" "the statement gives the haskell revision as $fake_rev"

  # The checkout of Singular in lean/flake.nix stops following its input and names a revision of its own.
  fresh_copy checkout-pinned
  sed -i "s/rev = singular.rev;/rev = $fake_rev;/" "$copy/lean/flake.nix"
  refused "the checkout names its own revision" "lean/flake.nix carries 0 revisions"

  # A place that is read for a revision holds the word the literal check prints instead.
  fresh_copy word-for-revision
  jq '.publicSingularCommit = "literal"' "$copy/specs/400-offered-interface/model-provenance.json" > "$copy/provenance.tmp" && mv "$copy/provenance.tmp" "$copy/specs/400-offered-interface/model-provenance.json"
  refused "the word literal as a revision" "specs/400-offered-interface/model-provenance.json carries literal"

  # A place loses its revision: the shape check refuses, not the comparison.
  fresh_copy shape-changed
  sed -i "s/$stated_aiken//" "$copy/onchain/stage-dependencies.sh"
  refused "a place lost its revision" "onchain/stage-dependencies.sh carries 0 revisions"

  # Of the three Singular stanzas of a cabal project, the last one moves; and one is dropped.
  fresh_copy last-stanza-moved
  tac "$copy/offchain/cabal.project" | sed "0,/$stated_haskell/s//$fake_rev/" | tac > "$copy/cabal.tmp" && mv "$copy/cabal.tmp" "$copy/offchain/cabal.project"
  refused "the last Singular stanza moved" "offchain/cabal.project carries $fake_rev"
  fresh_copy stanza-dropped
  tac "$copy/offchain/cabal.project.devshell" | sed "0,/location: https:\/\/github.com\/lambdasistemi\/singular$/s//location: https:\/\/example.invalid\/singular/" | tac > "$copy/cabal.tmp" && mv "$copy/cabal.tmp" "$copy/offchain/cabal.project.devshell"
  refused "a Singular stanza dropped" "offchain/cabal.project.devshell carries 2 revisions where 3 are expected"

  # A place nobody listed carries a revision.
  fresh_copy unlisted
  mkdir -p "$copy/extra"
  echo "singular $stated_haskell" > "$copy/extra/new-pin.txt"
  refused "an unlisted place" "extra/new-pin.txt"

  # The relation is stated wrongly: the Haskell commit is one that does not contain the aiken commit (an older commit of Singular, d69ab005c, the pin before design E).
  fresh_copy swapped
  sed -i "s/^haskell .*/haskell d69ab005c3b710aeebf033d3c5cd08c56feb5643/" "$copy/$statement_name"
  # the places no longer agree with the altered statement, so the relation is asked directly
  if (check_relation "$copy" "$repository") > "$work/swapped.log" 2>&1; then
    fail "control: the relation held for a Haskell commit that does not contain the aiken commit"
  fi
  grep -Fq 'is not an ancestor of the haskell revision' "$work/swapped.log" || fail "control: the older Haskell commit was refused for another reason"
  echo "ok   control: the relation is refused for a Haskell commit that does not contain the aiken commit"

  # The same for the other relation: the Aiken commit is an older one that does not contain the Lean commit.
  fresh_copy swapped-aiken
  sed -i "s/^aiken .*/aiken d69ab005c3b710aeebf033d3c5cd08c56feb5643/" "$copy/$statement_name"
  if (check_relation "$copy" "$repository") > "$work/swapped-aiken.log" 2>&1; then
    fail "control: the relation held for an Aiken commit that does not contain the lean commit"
  fi
  grep -Fq 'is not an ancestor of the aiken revision' "$work/swapped-aiken.log" || fail "control: the older Aiken commit was refused for another reason"
  echo "ok   control: the relation is refused for an Aiken commit that does not contain the lean commit"
}

repository=https://github.com/lambdasistemi/singular
root=$default_root
mode=check
while (($#)); do
  case "$1" in
    --repository) repository=$2; shift 2 ;;
    --root) root=$2; shift 2 ;;
    --self-test) mode=self-test; shift ;;
    *) fail "unknown argument $1" ;;
  esac
done

case "$mode" in
  check) run_check "$root" "$repository" ;;
  self-test) self_test "$repository" ;;
esac
