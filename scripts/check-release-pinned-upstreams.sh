#!/usr/bin/env bash
# A release of this repository is built on released upstreams.
#
#   check-release-pinned-upstreams.sh [--root <directory>] [--list <file>] [--github <base>] [--api <base>]
#   check-release-pinned-upstreams.sh --self-test
#
# Every program and library a shipped `ckeri` is built from, owned by `lambdasistemi` or `paolino`, is pinned at the commit of a release tag `vMAJOR.MINOR.PATCH` (an optional
# fourth component) that has a published GitHub release. The pins are discovered, not listed: every tracked `flake.lock` (the direct inputs of its root node: an input that
# follows another is that input's, a path input is local) and every `source-repository-package` of every tracked `cabal.project*` (the files are found with `git ls-files` in the
# root). A pin of any other owner is not read, and neither is what an upstream pins in its own lock.
#
# A pin whose upstream has no release yet is named in scripts/unreleased-pins.txt, one line each: `<owner>/<repository> <commit> no release yet`. The list can only shrink: an
# entry whose commit is a published release now, or that no tracked file pins any more, is refused as well, so the list is exactly the set of unreleased pins and nothing else.
#
# The release tags are read with `git ls-remote --tags <github>/<owner>/<repository>` and the releases from `<api>/<owner>/<repository>/releases/tags/<tag>`, with the bearer token
# of GITHUB_TOKEN when it is set (the hosted job gives its own). An answer that is neither a release nor "no such release" is a failure, never a pass. The lookup is the one of
# scripts/release-lookup.sh, which scripts/check-singular-release.sh uses too.
set -euo pipefail

here=$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)
default_root=$(cd "$here/.." && pwd)
list_name=scripts/unreleased-pins.txt
owners_case='^([Ll][Aa][Mm][Bb][Dd][Aa][Ss][Ii][Ss][Tt][Ee][Mm][Ii]|[Pp][Aa][Oo][Ll][Ii][Nn][Oo])$'
hex='^[0-9a-f]{40}$'
# a release tag of any upstream: vMAJOR.MINOR.PATCH, with an optional fourth component
tag_shape='v[0-9]+\.[0-9]+\.[0-9]+(\.[0-9]+)?'
github=https://github.com
api=https://api.github.com/repos
tmpdirs=()
trap '[[ ${#tmpdirs[@]} -eq 0 ]] || rm -rf -- "${tmpdirs[@]}"' EXIT

fail() {
  echo "FAIL: $*" >&2
  exit 1
}

# release_commits and published_release: the one implementation of "is this commit a published release".
# shellcheck source=release-lookup.sh
source "$here/release-lookup.sh"

# github_repository <url> : the owner/repository a GitHub address names (https, ssh and scp forms, with or without .git), nothing for any other address.
github_repository() {
  sed -nE 's#^(git\+)?([a-z]+://)?([^@/]+@)?github\.com[:/]+([^/]+/[^/]+)/?$#\4#p' <<<"$1" | sed -E 's#[.]git$##'
}

# pins <root> : "<place> TAB <owner>/<repository> TAB <commit>", one per pin of an owner in scope, one per place. The files are the tracked ones (git ls-files), whatever their
# path; every input of a lock's root node that is pinned to a git address and every source-repository-package is read; an address that names one of the owners and cannot be
# read as a GitHub repository stops the check, so no pin in scope is skipped silently.
pins() {
  local root=$1 file place kind value rev repository
  while IFS= read -r -d '' file; do
    case "$(basename "$file")" in
      flake.lock)
        jq -r --arg place "$file" '
          . as $lock | ($lock.nodes[$lock.root].inputs // {}) | to_entries[] | select(.value | type == "string")
          | $lock.nodes[.value].locked as $locked | select($locked != null and $locked.type != "path")
          | [$place, ($locked.type // ""), (if $locked.type == "github" then "\($locked.owner)/\($locked.repo)" else ($locked.url // "") end), ($locked.rev // "none")] | @tsv' "$root/$file" ||
          fail "$file is not a lock this check can read"
        ;;
      cabal.project*)
        awk -v place="$file" '
          function flush() { if (location != "") printf "%s\tsource\t%s\t%s\n", place, location, (tag == "" ? "none" : tag); location = ""; tag = "" }
          function value(line) { sub(/^[[:space:]]*[A-Za-z-]+:[[:space:]]*/, "", line); sub(/[[:space:]]+$/, "", line); return line }
          /^[Ss]ource-repository-package/ { flush(); inside = 1; next }
          inside && /^[^[:space:]-]/ { flush(); inside = 0 }
          inside && tolower($0) ~ /^[[:space:]]+location:/ { location = value($0) }
          inside && tolower($0) ~ /^[[:space:]]+tag:/ { tag = value($0) }
          END { if (inside) flush() }' "$root/$file"
        ;;
    esac
  done < <(git -C "$root" ls-files -z -- '*flake.lock' '*cabal.project*') |
    while IFS=$'\t' read -r place kind value rev; do
      if [[ $kind == github ]]; then repository=$value; else repository=$(github_repository "$value"); fi
      if [[ -z "$repository" ]]; then
        if grep -qiE 'lambdasistemi|paolino' <<<"$value"; then fail "$place pins '$value' ($kind), which names a repository of lambdasistemi or paolino that this check cannot read as a GitHub address"; fi
        continue
      fi
      if [[ "${repository%%/*}" =~ $owners_case ]]; then printf '%s\t%s\t%s\n' "$place" "$repository" "$rev"; fi
    done
}

# run_check <root> <list>
run_check() {
  local root=$1 list=$2 place repository commit rest key tag candidate published refused=0 line count
  local -A tags status pinned_at listed
  local pin_list shown=${list#"$root"/}
  pin_list=$(pins "$root") || exit 1
  [[ -n "$pin_list" ]] || fail "no pin of lambdasistemi or paolino was found in the tracked flake.lock and cabal.project files of $root"

  while IFS=$'\t' read -r place repository commit; do
    key="$repository $commit"
    [[ ", ${pinned_at[$key]:-}," == *", $place,"* ]] || pinned_at[$key]+="${pinned_at[$key]:+, }$place"
    [[ -n "${status[$key]:-}" ]] && continue
    if [[ ! "$commit" =~ $hex ]]; then status[$key]="not-a-commit"; continue; fi
    if [[ -z "${tags[$repository]+set}" ]]; then
      tags[$repository]=$(release_commits "$github/$repository" "$tag_shape")
    fi
    tag=$(awk -v commit="$commit" '$1 == commit { print $2 }' <<<"${tags[$repository]}" | paste -sd, -)
    published=
    for candidate in $(tr ',' ' ' <<<"$tag"); do
      if published_release "$api/$repository" "$candidate"; then published=$candidate; break; fi
    done
    if [[ -n "$published" ]]; then status[$key]="released $published"
    elif [[ -n "$tag" ]]; then status[$key]="tag-without-release $tag"
    else status[$key]="no-tag"
    fi
  done <<<"$pin_list"

  # the list of pins that have no release yet
  if [[ -f "$list" ]]; then
    count=0
    while IFS= read -r line || [[ -n "$line" ]]; do
      count=$((count + 1))
      [[ -z "${line//[[:space:]]/}" || "$line" =~ ^[[:space:]]*# ]] && continue
      read -r repository commit rest <<<"$line"
      if [[ ! "$repository" =~ ^[A-Za-z0-9_.-]+/[A-Za-z0-9_.-]+$ || ! "$commit" =~ $hex || "$rest" != "no release yet" ]]; then
        echo "FAIL: $shown line $count is not '<owner>/<repository> <commit> no release yet': $line" >&2; refused=1; continue
      fi
      key="$repository $commit"
      if [[ -n "${listed[$key]+set}" ]]; then echo "FAIL: $shown lists $key twice" >&2; refused=1; continue; fi
      listed[$key]=1
    done < "$list"
  fi

  while read -r key; do
    case "${status[$key]}" in
      released*)
        if [[ -n "${listed[$key]+set}" ]]; then
          echo "FAIL: $shown lists $key as having no release yet, but it is the published release ${status[$key]#released }; remove the entry" >&2; refused=1
        else
          echo "ok   $key (${pinned_at[$key]}) is the published release ${status[$key]#released }"
        fi ;;
      *)
        if [[ -n "${listed[$key]+set}" ]]; then
          echo "ok   $key (${pinned_at[$key]}) has no release yet, and says so in $shown"
        else
          case "${status[$key]}" in
            not-a-commit) echo "FAIL: ${pinned_at[$key]}: ${key% *} is pinned at '${key#* }', which is not a commit" >&2 ;;
            tag-without-release*) echo "FAIL: ${pinned_at[$key]}: ${key% *} is pinned at ${key#* }, the commit of the tag ${status[$key]#tag-without-release }, which has no published release at $api/${key% *}; a tag is pushed before its release is created and a failed release job leaves the tag alone; name the pin in $shown while it has no release" >&2 ;;
            *) echo "FAIL: ${pinned_at[$key]}: ${key% *} is pinned at ${key#* }, which no published release names; name the pin in $shown while it has no release" >&2 ;;
          esac
          refused=1
        fi ;;
    esac
  done < <(printf '%s\n' "${!status[@]}" | LC_ALL=C sort)
  for key in "${!listed[@]}"; do
    [[ -n "${pinned_at[$key]+set}" ]] || { echo "FAIL: $shown lists $key, which no tracked flake.lock or cabal.project pins any more; remove the entry" >&2; refused=1; }
  done
  [[ $refused -eq 0 ]] || exit 1
}

# --self-test : the check over a repository of our own whose upstreams hold each shape of release (a folder of repositories and a folder of Releases API answers), one thing wrong at a time.
self_test() {
  local work=$1 base=$work/upstream apis=$work/api
  # every repository here is a scratch one: it reads nobody's git settings, neither the person's (configuration, ignore and attribute files) nor the
  # system's. The check itself, which asks GitHub, is not run from here and keeps them.
  export GIT_CONFIG_GLOBAL=/dev/null GIT_CONFIG_NOSYSTEM=1 XDG_CONFIG_HOME=/dev/null
  export GIT_AUTHOR_NAME=test GIT_AUTHOR_EMAIL=test@test.invalid GIT_COMMITTER_NAME=test GIT_COMMITTER_EMAIL=test@test.invalid
  mkdir -p "$base" "$apis"
  git_in() { local dir=$1; shift; git -C "$dir" "$@"; }
  # make_upstream <owner/repository> : sets released, four, tagonly, draft, untagged (the commits) for it
  make_upstream() {
    local repository=$1 dir=$work/make/$1 n
    mkdir -p "$dir" "$apis/$repository/releases/tags"
    git init -q "$dir"
    for n in released four tagonly draft untagged truncated emptied bare incomplete stringy; do
      git_in "$dir" commit -q --allow-empty -m "$repository $n"
      printf -v "$n" '%s' "$(git_in "$dir" rev-parse HEAD)"
    done
    git_in "$dir" tag -a -m released v1.0.0 "$released"
    git_in "$dir" tag v1.2.0.1 "$four"
    git_in "$dir" tag v1.1.0 "$tagonly"
    git_in "$dir" tag v1.3.0 "$draft"
    git_in "$dir" tag v1.4.0 "$truncated"
    git_in "$dir" tag v1.5.0 "$emptied"
    git_in "$dir" tag v1.6.0 "$bare"
    git_in "$dir" tag v1.7.0 "$incomplete"
    git_in "$dir" tag v1.8.0 "$stringy"
    mkdir -p "$base/$repository"
    git init -q --bare "$base/$repository"
    git_in "$dir" push -q "$base/$repository" 'refs/tags/*:refs/tags/*'
    jq -n '{tag_name: "v1.0.0", draft: false, prerelease: false}' > "$apis/$repository/releases/tags/v1.0.0"
    jq -n '{tag_name: "v1.2.0.1", draft: false, prerelease: false}' > "$apis/$repository/releases/tags/v1.2.0.1"
    jq -n '{tag_name: "v1.3.0", draft: true, prerelease: false}' > "$apis/$repository/releases/tags/v1.3.0"
    # answers that are no release of the tag, with a good status: truncated JSON, an empty body, an object without a tag name
    printf '{"tag_name": "v1.4' > "$apis/$repository/releases/tags/v1.4.0"
    : > "$apis/$repository/releases/tags/v1.5.0"
    echo '{}' > "$apis/$repository/releases/tags/v1.6.0"
    # an answer with the tag name and no draft or pre-release flag, and one whose flag is a string
    echo '{"tag_name": "v1.7.0"}' > "$apis/$repository/releases/tags/v1.7.0"
    echo '{"tag_name": "v1.8.0", "draft": "false", "prerelease": false}' > "$apis/$repository/releases/tags/v1.8.0"
  }
  local alpha_released alpha_four alpha_tagonly alpha_draft alpha_untagged alpha_truncated alpha_emptied alpha_bare alpha_incomplete alpha_stringy beta_released beta_untagged other_untagged
  make_upstream lambdasistemi/alpha; alpha_released=$released alpha_four=$four alpha_tagonly=$tagonly alpha_draft=$draft alpha_untagged=$untagged alpha_truncated=$truncated alpha_emptied=$emptied alpha_bare=$bare alpha_incomplete=$incomplete alpha_stringy=$stringy
  make_upstream paolino/beta; beta_released=$released beta_untagged=$untagged
  make_upstream someone/other; other_untagged=$untagged
  github=$base
  api=file://$apis

  # write_lock <file> <owner/repository> <commit> : a lock with a pinned input, a local path input and an input that follows another
  write_lock() {
    mkdir -p "$(dirname "$1")"
    jq -n --arg owner "${2%/*}" --arg repo "${2#*/}" --arg rev "$3" '{
      version: 7, root: "root",
      nodes: {
        root: {inputs: {dep: "dep", local: "local", follow: ["dep"]}},
        dep: {locked: {type: "github", owner: $owner, repo: $repo, rev: $rev}},
        local: {locked: {type: "path", path: "./x"}}}}' > "$1"
  }
  # write_cabal <file> <owner/repository> <commit> [<owner/repository> <commit>] : stanzas pinning the given repositories
  write_cabal() {
    local file=$1; shift
    { printf -- '-- a comment\npackages: .\n\n'
      while (($#)); do
        printf 'source-repository-package\n  type: git\n  location: https://github.com/%s.git\n  tag: %s\n  --sha256: x\n\n' "$1" "$2"; shift 2
      done
      printf 'allow-newer: all\n'; } > "$file"
  }
  # write_lock_with <file> <root node name> <type> <address> <commit> : a lock whose root node has another name, with one input pinned to a git address of another form
  write_lock_with() {
    mkdir -p "$(dirname "$1")"
    jq -n --arg root "$2" --arg type "$3" --arg url "$4" --arg rev "$5" '{
      version: 7, root: $root,
      nodes: {($root): {inputs: {dep: "dep"}}, dep: {locked: {type: $type, url: $url, rev: $rev}}}}' > "$1"
  }
  # write_cabal_location <file> <location field as written> <commit> : one stanza whose location is written as given
  write_cabal_location() {
    printf 'packages: .\n\nsource-repository-package\n  type: git\n  %s\n  tag: %s\n' "$2" "$3" > "$1"
  }
  # fixture <name> : a tracked repository holding released pins in every kind of file, and an empty list
  fixture() {
    local dir=$work/case/$1
    rm -rf "$dir"; mkdir -p "$dir/scripts"
    git init -q "$dir"
    write_lock "$dir/flake.lock" lambdasistemi/alpha "$alpha_released"
    write_lock "$dir/sub/dir/flake.lock" paolino/beta "$beta_released"
    write_lock "$dir/foreign/flake.lock" someone/other "$other_untagged"
    write_cabal "$dir/cabal.project" lambdasistemi/alpha "$alpha_four" paolino/beta "$beta_released" someone/other "$other_untagged"
    write_cabal "$dir/cabal.project.devshell" lambdasistemi/alpha "$alpha_four"
    printf '# the pins that have no release yet\n' > "$dir/$list_name"
    echo "$dir"
  }
  track() { git -C "$1" add -A; }
  accepted() {
    track "$1"
    (run_check "$1" "$1/$list_name") > "$work/log" 2>&1 || { cat "$work/log" >&2; fail "control $2: the check refused what it must accept"; }
    echo "ok   control $2: accepted"
  }
  refused() {
    track "$1"
    if (run_check "$1" "$1/$list_name") > "$work/log" 2>&1; then
      cat "$work/log" >&2; fail "control $2: the check accepted what it must refuse"
    fi
    grep -Fq -- "$3" "$work/log" || { cat "$work/log" >&2; fail "control $2: refused for another reason than '$3'"; }
    echo "ok   control $2: refused ($3)"
  }

  local dir
  dir=$(fixture released); accepted "$dir" "every pin is a published release, in a root lock, a nested lock, cabal.project and cabal.project.devshell (a fourth-component tag included; an owner not in scope, a path input and a followed input are not read)"
  dir=$(fixture flake-untagged); write_lock "$dir/flake.lock" lambdasistemi/alpha "$alpha_untagged"
  refused "$dir" "a flake input at a commit no release names" "flake.lock: lambdasistemi/alpha is pinned at $alpha_untagged, which no published release names"
  dir=$(fixture cabal-untagged); write_cabal "$dir/cabal.project" lambdasistemi/alpha "$alpha_four" paolino/beta "$beta_untagged"
  refused "$dir" "a source-repository-package at a commit no release names" "cabal.project: paolino/beta is pinned at $beta_untagged, which no published release names"
  dir=$(fixture devshell-untagged); write_cabal "$dir/cabal.project.devshell" lambdasistemi/alpha "$alpha_untagged"
  refused "$dir" "the second cabal.project file" "cabal.project.devshell: lambdasistemi/alpha is pinned at $alpha_untagged"
  dir=$(fixture nested-tagonly); write_lock "$dir/sub/dir/flake.lock" paolino/beta "$beta_untagged"
  refused "$dir" "a nested lock found by listing tracked files" "sub/dir/flake.lock: paolino/beta is pinned at $beta_untagged"
  dir=$(fixture tag-without-release); write_lock "$dir/flake.lock" lambdasistemi/alpha "$alpha_tagonly"
  refused "$dir" "the commit of a tag that has no release" "the commit of the tag v1.1.0, which has no published release"
  dir=$(fixture draft); write_lock "$dir/flake.lock" lambdasistemi/alpha "$alpha_draft"
  refused "$dir" "the commit of a tag whose release is a draft" "the commit of the tag v1.3.0, which has no published release"
  dir=$(fixture not-a-commit); write_cabal "$dir/cabal.project" lambdasistemi/alpha v1.0.0
  refused "$dir" "a source-repository-package named by a tag, not a commit" "is pinned at 'v1.0.0', which is not a commit"
  dir=$(fixture untracked); write_lock "$dir/loose/flake.lock" lambdasistemi/alpha "$alpha_untagged"; echo loose/ >> "$dir/.git/info/exclude"
  accepted "$dir" "an unpinned-by-git file (untracked) is not read: the files are found by listing the tracked ones"
  dir=$(fixture listed); write_lock "$dir/flake.lock" lambdasistemi/alpha "$alpha_untagged"; echo "lambdasistemi/alpha $alpha_untagged no release yet" >> "$dir/$list_name"
  accepted "$dir" "a pin with no release yet, named in the list"
  dir=$(fixture list-wrong-commit); write_lock "$dir/flake.lock" lambdasistemi/alpha "$alpha_untagged"; echo "lambdasistemi/alpha $beta_untagged no release yet" >> "$dir/$list_name"
  refused "$dir" "a list that names another commit than the pinned one: the pin is refused" "flake.lock: lambdasistemi/alpha is pinned at $alpha_untagged"
  refused "$dir" "and the entry that pins nothing is refused as well" "lists lambdasistemi/alpha $beta_untagged, which no tracked flake.lock or cabal.project pins any more"
  dir=$(fixture list-released); echo "lambdasistemi/alpha $alpha_released no release yet" >> "$dir/$list_name"
  refused "$dir" "a listed pin that is a published release now" "is the published release v1.0.0; remove the entry"
  dir=$(fixture list-unpinned); echo "lambdasistemi/alpha $alpha_untagged no release yet" >> "$dir/$list_name"
  refused "$dir" "a listed pin that no file pins" "which no tracked flake.lock or cabal.project pins any more; remove the entry"
  dir=$(fixture list-malformed); echo "lambdasistemi/alpha $alpha_untagged soon" >> "$dir/$list_name"
  refused "$dir" "a list line that is not '<repository> <commit> no release yet'" "is not '<owner>/<repository> <commit> no release yet'"
  dir=$(fixture list-twice); write_lock "$dir/flake.lock" lambdasistemi/alpha "$alpha_untagged"; printf 'lambdasistemi/alpha %s no release yet\nlambdasistemi/alpha %s no release yet\n' "$alpha_untagged" "$alpha_untagged" >> "$dir/$list_name"
  refused "$dir" "a pin listed twice" "lists lambdasistemi/alpha $alpha_untagged twice"
  dir=$(fixture no-pins); rm -rf "$dir/sub" "$dir/foreign" "$dir/flake.lock" "$dir/cabal.project" "$dir/cabal.project.devshell"; printf 'unrelated\n' > "$dir/README"
  refused "$dir" "no flake.lock or cabal.project pins anything of an owner in scope" "no pin of lambdasistemi or paolino was found"
  dir=$(fixture spaced-path); write_lock "$dir/new package/flake.lock" lambdasistemi/alpha "$alpha_untagged"
  refused "$dir" "a lock in a tracked path with a space" "new package/flake.lock: lambdasistemi/alpha is pinned at $alpha_untagged"
  dir=$(fixture other-root); write_lock_with "$dir/flake.lock" project git "https://github.com/lambdasistemi/alpha.git" "$alpha_untagged"
  refused "$dir" "a lock whose root node is not named root" "flake.lock: lambdasistemi/alpha is pinned at $alpha_untagged"
  dir=$(fixture ssh-lock); write_lock_with "$dir/flake.lock" root git "ssh://git@github.com/paolino/beta.git" "$beta_untagged"
  refused "$dir" "a flake input at an ssh address" "flake.lock: paolino/beta is pinned at $beta_untagged"
  dir=$(fixture ssh-cabal); write_cabal_location "$dir/cabal.project" "location: git@github.com:paolino/beta.git" "$beta_untagged"
  refused "$dir" "a source-repository-package at an scp-style address" "cabal.project: paolino/beta is pinned at $beta_untagged"
  dir=$(fixture unspaced-location); write_cabal_location "$dir/cabal.project" "location:https://github.com/paolino/beta" "$beta_untagged"
  refused "$dir" "a location field written without a space" "cabal.project: paolino/beta is pinned at $beta_untagged"
  dir=$(fixture unreadable-address); write_lock_with "$dir/flake.lock" root tarball "https://example.invalid/lambdasistemi/alpha/archive/$alpha_untagged.tar.gz" "$alpha_untagged"
  refused "$dir" "an input of an owner in scope at an address that is no GitHub repository" "which names a repository of lambdasistemi or paolino that this check cannot read as a GitHub address"
  for from in truncated emptied bare; do
    local pinned=alpha_$from
    dir=$(fixture "answer-$from"); write_lock "$dir/flake.lock" lambdasistemi/alpha "${!pinned}"
    refused "$dir" "a release answer that is $from, with a good status" "the answer is not the release of that tag"
  done
  # an answer that names the tag but lacks a true or false draft or pre-release flag is no release and no absence: it fails the check for an unlisted pin and for a listed pin alike
  for from in incomplete stringy; do
    local pinned=alpha_$from
    dir=$(fixture "answer-$from"); write_lock "$dir/flake.lock" lambdasistemi/alpha "${!pinned}"
    refused "$dir" "a release answer that is $from, for an unlisted pin" "the answer is not the release of that tag"
    dir=$(fixture "answer-$from-listed"); write_lock "$dir/flake.lock" lambdasistemi/alpha "${!pinned}"; echo "lambdasistemi/alpha ${!pinned} no release yet" >> "$dir/$list_name"
    refused "$dir" "a release answer that is $from, for a listed pin (not read as having no release yet)" "the answer is not the release of that tag"
  done
  dir=$(fixture list-without-newline); printf 'lambdasistemi/alpha %s no release yet' "$alpha_untagged" >> "$dir/$list_name"
  refused "$dir" "a stale last list row with no newline after it" "which no tracked flake.lock or cabal.project pins any more; remove the entry"
  dir=$(fixture api-down); track "$dir"
  api=http://127.0.0.1:9
  refused "$dir" "a Releases API that cannot be read" "cannot be read from http://127.0.0.1:9"
  api=file://$apis
  dir=$(fixture repository-gone); write_lock "$dir/flake.lock" lambdasistemi/vanished "$alpha_released"
  refused "$dir" "an upstream whose tags cannot be read" "the tags of $base/lambdasistemi/vanished cannot be read"
}

root=$default_root
list=
mode=check
while (($#)); do
  case "$1" in
    --root) root=$2; shift 2 ;;
    --list) list=$2; shift 2 ;;
    --github) github=$2; shift 2 ;;
    --api) api=$2; shift 2 ;;
    --self-test) mode=self-test; shift ;;
    *) fail "unknown argument $1" ;;
  esac
done

case "$mode" in
  check) run_check "$root" "${list:-$root/$list_name}" ;;
  self-test)
    work=$(mktemp -d)
    tmpdirs+=("$work")
    self_test "$work"
    ;;
esac
