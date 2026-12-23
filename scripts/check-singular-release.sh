#!/usr/bin/env bash
# A release of this repository is built on a released Singular.
#
#   check-singular-release.sh [--repository <path or url of Singular>] [--root <directory>] [--api <base>]
#   check-singular-release.sh --self-test [--repository <path or url of Singular>] [--api <base>]
#
# What the shipped `ckeri` is built against is a commit of Singular. This check requires every such commit to be the commit a Singular release tag (`vMAJOR.MINOR.PATCH`)
# names that has a published GitHub release (the Releases API, not the tag alone: Singular's release workflow pushes the tag first and creates the release in a later job,
# so a tag whose bundle job failed has no release): the two flake inputs of `offchain/flake.lock` that Singular's development chain and registry blueprint come from
# (`singularDevnet`, `singularBlueprint`) and the Aiken and Haskell revisions of `scripts/singular-pins.txt` (every place that carries them is read by
# scripts/check-singular-pins.sh, so the statement stands for the places). A pin at a commit that is on no release tag, or on a tag without a published release, is refused.
#
# The Lean model's own dependency on Singular (the `lean` revision of scripts/singular-pins.txt, `lean/`, and the Lean input of `offchain/flake.lock`) is not read: it
# is what the Lean model is bound to, it is not shipped, and it moves only with the model, not with a release.
#
# The tags are read from Singular's public repository unless --repository names another (a clone or a path); only the references are fetched. The releases are read from
# the Releases API of that repository unless --api names another base (an https URL, or a file: URL of a folder holding releases/tags/<tag>), with the bearer token of
# GITHUB_TOKEN when it is set (the hosted job gives its own). An answer that is neither a release nor "no such release" is a failure, never a pass.
set -euo pipefail

here=$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)
default_root=$(cd "$here/.." && pwd)
statement_name=scripts/singular-pins.txt
lock_name=offchain/flake.lock
inputs=(singularDevnet singularBlueprint)
groups=(aiken haskell)
tmpdirs=()
trap '[[ ${#tmpdirs[@]} -eq 0 ]] || rm -rf -- "${tmpdirs[@]}"' EXIT
hex='[0-9a-f]{40}'
# a Singular release tag has three components: a commit tagged only vMAJOR.MINOR.PATCH.N is not a Singular release
tag_shape='v[0-9]+\.[0-9]+\.[0-9]+'
api=https://api.github.com/repos/lambdasistemi/singular

fail() {
  echo "FAIL: $*" >&2
  exit 1
}

# release_commits and published_release: the one implementation of "is this commit a published release".
# shellcheck source=release-lookup.sh
source "$here/release-lookup.sh"

# statement <root> <key> : the value the statement gives to a key.
statement() {
  sed -nE "s/^$2[[:space:]]+([^[:space:]#]+).*/\\1/p" "$1/$statement_name" | head -n 1
}

# pins <root> : "<what> <revision>", one per line: each pin the shipped build is made of.
pins() {
  local root=$1 name group revision revisions
  [[ -f "$root/$lock_name" ]] || fail "$lock_name is missing"
  for name in "${inputs[@]}"; do
    revisions=$(jq -r --arg name "$name" '(.nodes.root.inputs[$name] | select(type == "string")) as $node | .nodes[$node] | .locked.rev, .original.rev' "$root/$lock_name" | LC_ALL=C sort -u)
    [[ $(grep -c . <<<"$revisions") -ge 1 ]] || fail "$lock_name has no input $name with a locked and an original revision (the file changed shape)"
    while IFS= read -r revision; do echo "flake-input:$name $revision"; done <<<"$revisions"
  done
  for group in "${groups[@]}"; do
    revision=$(statement "$root" "$group")
    [[ -n "$revision" ]] || fail "$statement_name does not state the $group revision"
    echo "statement:$group $revision"
  done
}

# run_check <root> <repository>
run_check() {
  local root=$1 repository=$2 releases what revision tag refused=0 pin_list published candidate
  [[ -f "$root/$statement_name" ]] || fail "$statement_name is missing"
  releases=$(release_commits "$repository" "$tag_shape")
  [[ -n "$releases" ]] || fail "$repository has no release tag (vMAJOR.MINOR.PATCH)"
  pin_list=$(pins "$root") || exit 1
  while read -r what revision; do
    [[ "$revision" =~ ^$hex$ ]] || { echo "FAIL: $what is '$revision', which is not a commit" >&2; refused=1; continue; }
    tag=$(awk -v revision="$revision" '$1 == revision { print $2 }' <<<"$releases" | paste -sd, -)
    published=
    for candidate in $(tr ',' ' ' <<<"$tag"); do
      if published_release "$api" "$candidate"; then published=$candidate; break; fi
    done
    if [[ -n "$published" ]]; then
      echo "ok   $what $revision is the published release $published"
    elif [[ -n "$tag" ]]; then
      echo "FAIL: $what is at $revision, the commit of the tag $tag, which has no published release at $api; a tag is pushed before its release is created and a failed release job leaves the tag alone" >&2
      refused=1
    else
      echo "FAIL: $what is at $revision, which is on no Singular release tag; a release of this repository is built on a released Singular (the Lean model's own dependency is not read)" >&2
      refused=1
    fi
  done <<<"$pin_list"
  [[ $refused -eq 0 ]] || exit 1
}

# --self-test : the check against copies with one thing wrong each time, over the real tags of Singular, and over a repository of our own that holds each shape of tag.
self_test() {
  local repository=$1 work copy fake_rev stated_lean latest_commit latest_tag name group candidate_commit candidate_tag
  work=$(mktemp -d)
  tmpdirs+=("$work")
  fake_rev=0123456789abcdef0123456789abcdef01234567
  stated_lean=$(statement "$default_root" lean)
  # The newest tag that has a published release: a tag whose release job failed is not the release the controls stand on.
  latest_commit=
  while read -r candidate_commit candidate_tag; do
    if published_release "$api" "$candidate_tag"; then latest_commit=$candidate_commit latest_tag=$candidate_tag; break; fi
  done < <(release_commits "$repository" "$tag_shape" | tac)
  [[ "$latest_commit" =~ ^$hex$ ]] || fail "no tag of $repository has a published release at $api"
  # The Lean pin is the commit of an unreleased Singular: the controls need a commit that is on no tag.
  ! release_commits "$repository" "$tag_shape" | grep -q "^$stated_lean " || fail "the lean revision $stated_lean is on a release tag now; the controls need a pin that is on none: name another untagged commit here"

  fresh_copy() {
    copy=$work/$1
    mkdir -p "$copy/$(dirname "$lock_name")" "$copy/$(dirname "$statement_name")"
    cp "$default_root/$lock_name" "$copy/$lock_name"
    cp "$default_root/$statement_name" "$copy/$statement_name"
    # A shipped build on the latest release: every pin the check reads moved to it, the Lean pin left where it is.
    jq --arg rev "$latest_commit" '
      reduce ("singularDevnet", "singularBlueprint") as $name (.;
        .nodes[.nodes.root.inputs[$name]].locked.rev = $rev | .nodes[.nodes.root.inputs[$name]].original.rev = $rev)' \
      "$default_root/$lock_name" > "$copy/$lock_name"
    sed -i -E "s/^(aiken|haskell)([[:space:]]+)[0-9a-f]{40}/\\1\\2$latest_commit/" "$copy/$statement_name"
  }
  # refused <name> <fragment> : run the check on the current copy and require a refusal that names the fragment.
  refused() {
    local out
    if out=$(run_check "$copy" "$repository" 2>&1); then
      echo "FAIL control $1: the check accepted a wrong copy" >&2
      exit 1
    fi
    grep -Fq -- "$2" <<<"$out" || { echo "FAIL control $1: refused for another reason than '$2':" >&2; echo "$out" | tail -n 3 >&2; exit 1; }
    echo "ok   control $1: refused ($2)"
  }
  # accepted <name> : the check on the current copy passes.
  accepted() {
    (run_check "$copy" "$repository") > "$work/accepted.log" 2>&1 || { cat "$work/accepted.log" >&2; fail "control $1: the check refused a copy it must accept"; }
    echo "ok   control $1: accepted"
  }

  fresh_copy released
  accepted "every pin on the release $latest_tag (the Lean pin still at $stated_lean, which is not read)"

  for name in singularDevnet singularBlueprint; do
    fresh_copy "input-$name"
    jq --arg name "$name" --arg rev "$stated_lean" '.nodes[.nodes.root.inputs[$name]].locked.rev = $rev | .nodes[.nodes.root.inputs[$name]].original.rev = $rev' "$copy/$lock_name" > "$copy/lock.tmp" && mv "$copy/lock.tmp" "$copy/$lock_name"
    refused "$name at the unreleased $stated_lean" "flake-input:$name is at $stated_lean"
    fresh_copy "input-$name-original"
    jq --arg name "$name" --arg rev "$fake_rev" '.nodes[.nodes.root.inputs[$name]].original.rev = $rev' "$copy/$lock_name" > "$copy/lock.tmp" && mv "$copy/lock.tmp" "$copy/$lock_name"
    refused "$name with a requested revision that is no release" "flake-input:$name is at $fake_rev"
  done
  for group in aiken haskell; do
    fresh_copy "statement-$group"
    sed -i -E "s/^($group[[:space:]]+)[0-9a-f]{40}/\\1$stated_lean/" "$copy/$statement_name"
    refused "the $group revision at the unreleased $stated_lean" "statement:$group is at $stated_lean"
  done
  fresh_copy fake
  sed -i -E "s/^(haskell[[:space:]]+)[0-9a-f]{40}/\\1$fake_rev/" "$copy/$statement_name"
  refused "a revision that is not a commit of Singular" "statement:haskell is at $fake_rev"

  # The lock loses an input: the shape check refuses, a missing input is not a pass.
  fresh_copy no-input
  jq 'del(.nodes.root.inputs.singularDevnet)' "$copy/$lock_name" > "$copy/lock.tmp" && mv "$copy/lock.tmp" "$copy/$lock_name"
  refused "the lock without the Singular development chain" "has no input singularDevnet"
  fresh_copy no-statement
  sed -i -E '/^haskell[[:space:]]/d' "$copy/$statement_name"
  refused "the statement without the Haskell revision" "does not state the haskell revision"

  # The Lean pin is moved to a release: nothing reads it, so nothing changes (it would move only with the model).
  fresh_copy lean-elsewhere
  sed -i -E "s/^(lean[[:space:]]+)[0-9a-f]{40}/\\1$fake_rev/" "$copy/$statement_name"
  accepted "the Lean revision changed (not read)"

  # Each shape of tag, in a repository of our own, with a Releases API of our own (a folder of answers): an annotated release, a lightweight release, a tag whose release job
  # failed (no release), a draft, a pre-release, a pre-release tag, a tag of four components, a tag that is no version, a branch.
  local own=$work/singular.git api_dir=$work/api
  # from here on every repository is a scratch one: it reads nobody's git settings, neither the person's (configuration, ignore and attribute files)
  # nor the system's. The controls above read the real tags of Singular and keep them (a proxy, certificates).
  export GIT_CONFIG_GLOBAL=/dev/null GIT_CONFIG_NOSYSTEM=1 XDG_CONFIG_HOME=/dev/null
  export GIT_AUTHOR_NAME=test GIT_AUTHOR_EMAIL=test@test.invalid GIT_COMMITTER_NAME=test GIT_COMMITTER_EMAIL=test@test.invalid
  git init -q --bare "$own"
  local workdir=$work/singular-work
  git init -q "$workdir"
  git_in() { git -C "$workdir" "$@"; }
  local annotated lightweight prerelease word branch untagged tagonly draft preflagged fourpart truncated emptied bare incomplete stringy
  for n in annotated lightweight prerelease word branch untagged tagonly draft preflagged fourpart truncated emptied bare incomplete stringy; do
    git_in commit -q --allow-empty -m "$n"
    printf -v "$n" '%s' "$(git_in rev-parse HEAD)"
  done
  git_in tag -a -m annotated v1.0.0 "$annotated"
  git_in tag v1.1.0 "$lightweight"
  git_in tag v1.2.0-rc1 "$prerelease"
  git_in tag stable "$word"
  git_in branch v1.3.0 "$branch"
  git_in tag v1.4.0 "$tagonly"
  git_in tag v1.5.0 "$draft"
  git_in tag v1.6.0 "$preflagged"
  git_in tag v1.7.0.1 "$fourpart"
  git_in tag v1.8.0 "$truncated"
  git_in tag v1.9.0 "$emptied"
  git_in tag v1.10.0 "$bare"
  git_in tag v1.11.0 "$incomplete"
  git_in tag v1.12.0 "$stringy"
  git_in push -q "$own" 'refs/tags/*:refs/tags/*' 'refs/heads/*:refs/heads/*'
  mkdir -p "$api_dir/releases/tags"
  release_answer() { jq -n --arg tag "$1" --argjson draft "$2" --argjson prerelease "$3" '{tag_name: $tag, draft: $draft, prerelease: $prerelease}' > "$api_dir/releases/tags/$1"; }
  release_answer v1.0.0 false false
  release_answer v1.1.0 false false
  release_answer v1.5.0 true false
  release_answer v1.6.0 false true
  release_answer v1.7.0.1 false false
  # answers that are no release of the tag, with a good status: truncated JSON, an empty body, an object without a tag name
  printf '{"tag_name": "v1.8' > "$api_dir/releases/tags/v1.8.0"
  : > "$api_dir/releases/tags/v1.9.0"
  echo '{}' > "$api_dir/releases/tags/v1.10.0"
  echo '{"tag_name": "v1.11.0"}' > "$api_dir/releases/tags/v1.11.0"
  echo '{"tag_name": "v1.12.0", "draft": "false", "prerelease": false}' > "$api_dir/releases/tags/v1.12.0"
  # v1.4.0 has a tag and no release: the answer of the API is a missing file, as the real one is a 404.
  local expected actual
  actual=$(release_commits "$own" "$tag_shape" | awk '{ print $2 }' | paste -sd, -)
  expected=v1.0.0,v1.1.0,v1.4.0,v1.5.0,v1.6.0,v1.8.0,v1.9.0,v1.10.0,v1.11.0,v1.12.0
  [[ "$actual" == "$expected" ]] || fail "control: the release tags of a repository holding each shape of tag are '$actual', not '$expected'"
  [[ "$(release_commits "$own" "$tag_shape" | awk '$2 == "v1.0.0" { print $1 }')" == "$annotated" ]] || fail "control: an annotated tag does not name its commit"
  echo "ok   control the version tags are the annotated and the lightweight vMAJOR.MINOR.PATCH tags, by the commit each names (not a pre-release tag, not a word, not a branch)"
  local from
  api="file://$api_dir"
  for from in lightweight annotated; do
    fresh_copy "own-$from"
    sed -i -E "s/^(aiken|haskell)([[:space:]]+)[0-9a-f]{40}/\\1\\2${!from}/" "$copy/$statement_name"
    jq --arg rev "${!from}" 'reduce ("singularDevnet", "singularBlueprint") as $name (.; .nodes[.nodes.root.inputs[$name]].locked.rev = $rev | .nodes[.nodes.root.inputs[$name]].original.rev = $rev)' "$copy/$lock_name" > "$copy/lock.tmp" && mv "$copy/lock.tmp" "$copy/$lock_name"
    (run_check "$copy" "$own") > "$work/own.log" 2>&1 || { cat "$work/own.log" >&2; fail "control: the $from release was refused"; }
    echo "ok   control the $from release tag with a published release is accepted"
  done
  for from in prerelease word branch untagged fourpart; do
    fresh_copy "own-$from"
    sed -i -E "s/^(haskell[[:space:]]+)[0-9a-f]{40}/\\1${!from}/" "$copy/$statement_name"
    if (run_check "$copy" "$own") > "$work/own.log" 2>&1; then
      fail "control: a pin at the $from commit was accepted"
    fi
    grep -Fq "statement:haskell is at ${!from}" "$work/own.log" || fail "control: the $from commit was refused for another reason"
    echo "ok   control a pin at the $from commit is refused"
  done
  # A tag without a published release: no release at all, a draft, a pre-release.
  for from in tagonly draft preflagged; do
    fresh_copy "own-$from"
    sed -i -E "s/^(haskell[[:space:]]+)[0-9a-f]{40}/\\1${!from}/" "$copy/$statement_name"
    if (run_check "$copy" "$own") > "$work/own.log" 2>&1; then
      fail "control: a pin at the tag of the $from case, which has no published release, was accepted"
    fi
    grep -Fq "statement:haskell is at ${!from}, the commit of the tag" "$work/own.log" && grep -Fq "has no published release" "$work/own.log" || { cat "$work/own.log" >&2; fail "control: the $from case was refused for another reason"; }
    echo "ok   control a pin at a tag with no published release ($from) is refused"
  done
  # A good status with an answer that is no release of the tag is a failure, never an absence: truncated JSON, an empty body, an object without a tag name, an object without a draft flag, a draft flag that is a string.
  for from in truncated emptied bare incomplete stringy; do
    fresh_copy "own-$from"
    sed -i -E "s/^(haskell[[:space:]]+)[0-9a-f]{40}/\\1${!from}/" "$copy/$statement_name"
    if (run_check "$copy" "$own") > "$work/own.log" 2>&1; then
      fail "control: a pin at the $from case, whose release answer cannot be read, was accepted"
    fi
    grep -Fq "the answer is not the release of that tag" "$work/own.log" || { cat "$work/own.log" >&2; fail "control: the $from case was refused for another reason"; }
    echo "ok   control a release answer that is $from is a failure"
  done
  # The API cannot be read: that is a failure, never a pass.
  fresh_copy own-api-down
  sed -i -E "s/^(aiken|haskell)([[:space:]]+)[0-9a-f]{40}/\\1\\2$lightweight/" "$copy/$statement_name"
  jq --arg rev "$lightweight" 'reduce ("singularDevnet", "singularBlueprint") as $name (.; .nodes[.nodes.root.inputs[$name]].locked.rev = $rev | .nodes[.nodes.root.inputs[$name]].original.rev = $rev)' "$copy/$lock_name" > "$copy/lock.tmp" && mv "$copy/lock.tmp" "$copy/$lock_name"
  api=http://127.0.0.1:9
  if (run_check "$copy" "$own") > "$work/own.log" 2>&1; then
    fail "control: a pin was accepted while the Releases API could not be read"
  fi
  grep -Fq "cannot be read from $api" "$work/own.log" || fail "control: the unreadable API was refused for another reason"
  echo "ok   control a Releases API that cannot be read is a failure"
}

repository=https://github.com/lambdasistemi/singular
root=$default_root
mode=check
while (($#)); do
  case "$1" in
    --repository) repository=$2; shift 2 ;;
    --api) api=$2; shift 2 ;;
    --root) root=$2; shift 2 ;;
    --self-test) mode=self-test; shift ;;
    *) fail "unknown argument $1" ;;
  esac
done

case "$mode" in
  check) run_check "$root" "$repository" ;;
  self-test) self_test "$repository" ;;
esac
