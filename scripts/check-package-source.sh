#!/usr/bin/env bash
# The Haskell components are built from their own files only: the package source is the descriptions, licences and data files the two package descriptions name and every
# Haskell file under their source folders, compiled or not; an edit in offchain/ to any other
# file changes the derivation of no library and not of ckeri.
#   check-package-source.sh REPOSITORY_ROOT
#
# Both sides are copies of the committed tree, evaluated as path: flakes, so that neither carries a commit. Evaluation only: nothing is built.
# Control: an edit to a library module must change the derivation of that library and of ckeri, so the comparison can fail.
# nix and nix-store are the runner's, as in the other hosted steps.
set -Eeuo pipefail
trap 'echo "check-package-source: failed at line $LINENO: $BASH_COMMAND" >&2' ERR
die() {
  echo "check-package-source: $*" >&2
  exit 1
}
repo=$(cd "${1:?usage: check-package-source.sh REPOSITORY_ROOT}" && pwd)
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT

mkdir "$work/tree"
git -C "$repo" archive HEAD | tar -x -C "$work/tree"

# the components compared: every library stanza of the two package descriptions, read here so that a new library cannot be left out, and the ckeri executable
expected=$(
  {
    echo cardano-keri-exe-ckeri
    for description in cardano-keri.cabal keri-event-log/keri-event-log.cabal; do
      awk '$1 == "name:" { package = $2 } /^library/ { print package "-lib-" ($2 == "" ? package : $2) }' "$work/tree/offchain/$description"
    done
  } | sort
)

# components TREE OUTPUT: one line per component, its name and its derivation as the flake of TREE has it
components() {
  local roots
  # deployment-tests reaches the libraries ckeri does not link
  roots=$(nix eval --raw --no-write-lock-file "path:$1?dir=offchain#packages.x86_64-linux" \
    --apply 'p: "${p.ckeri.drvPath} ${p.deployment-tests.drvPath} ${p.e2e.drvPath}"')
  # the word splitting is the list of the three derivations
  # shellcheck disable=SC2086
  nix-store --query --requisites $roots |
    sed -n 's%^/nix/store/[a-z0-9]\{32\}-\(\(cardano-keri\|keri-event-log\)-\(lib\|exe\)-.*\)-[0-9.]*\.drv$%\1 &%p' |
    awk -v expected="$expected" 'BEGIN { n = split(expected, names, "\n"); for (i = 1; i <= n; i++) wanted[names[i]] = 1 } $1 in wanted' |
    sort >"$2"
  [ "$(cut -d' ' -f1 "$2")" = "$expected" ] ||
    die "the components found are not those expected; found: $(cut -d' ' -f1 "$2" | tr '\n' ' '); expected: $(tr '\n' ' ' <<<"$expected")"
}

# patterns: the lines under the data-files field of the description of the main package
patterns() { awk '/^data-files:/ { field = 1; next } field && /^  / { print $1; next } field { exit }' "$work/tree/offchain/cardano-keri.cabal"; }

# named: the files the source must hold, relative to offchain/: the project file, each description, the licence and data files it names, and every Haskell file under its source folders
named() (
  cd "$work/tree/offchain"
  {
    echo cabal.project
    for description in cardano-keri.cabal keri-event-log/keri-event-log.cabal; do
      echo "$description"
      folder=$(dirname "$description")
      awk '$1 == "license-file:" { print $2 }' "$description" | sed "s|^|$folder/|"
      for sources in $(sed -n 's/^ *hs-source-dirs: *//p' "$description" | tr ',' ' '); do
        find "$folder/$sources" -name '*.hs'
      done
    done
    while read -r pattern; do
      case $pattern in
        */'*'.*) find "${pattern%/*}" -maxdepth 1 -type f -name "*${pattern##*/\*}" ;;
        *) echo "$pattern" ;;
      esac
    done < <(patterns)
  } | sed 's|^\./||; s|/\./|/|g' | sort -u
)

# edited NAME FILE LINE...: a copy of the tree, named NAME, with a comment line appended to each FILE, which must exist
edited() {
  local name=$1 comment=$2 file
  shift 2
  cp -r "$work/tree" "$work/$name"
  for file; do
    [ -f "$work/$name/$file" ] || die "the file to edit is not in the tree: $file"
    printf '\n%s edited by check-package-source\n' "$comment" >>"$work/$name/$file"
  done
}

components "$work/tree" "$work/base"

# the source of the components of the main package is exactly those files: none missing, none besides
source=$(awk '$1 ~ /^cardano-keri-/ { print $2 }' "$work/base" | xargs -n 1 nix-store --query --binding src | sort -u)
[ -d "$source" ] || die "the components of the main package do not share one source: $source"
diff <(named) <(cd "$source" && find . ! -type d | sed 's|^\./||' | sort) >"$work/files.diff" ||
  die "the package source is not the files expected (< expected and absent, > present and not expected): $(grep '^[<>]' "$work/files.diff" | tr '\n' ' ')"
echo "package source: its $(named | wc -l) files are the project and package descriptions, their licences and data files, and the Haskell files under the source folders"

# the flake, the demo wrapper and a shell script that lies in a Haskell source directory; and a new file no description names, in the second package and in each folder
# the data-files patterns take files from, so that a folder taken whole would let it in
edited outside '#' offchain/flake.nix offchain/demo/kli.py offchain/e2e/journey-guards.sh
for folder in keri-event-log $(patterns | sed 's|/[^/]*$||' | sort -u); do
  echo 'added by check-package-source' >"$work/outside/offchain/$folder/check-package-source.md"
done
components "$work/outside" "$work/outside.list"
cmp -s "$work/base" "$work/outside.list" ||
  die "an edit outside the package source changed: $(comm -13 "$work/base" "$work/outside.list" | cut -d' ' -f1 | tr '\n' ' ')"
echo "package source: an edit to the flake, the demo wrapper and a shard script, and a new unnamed file in each data folder, change none of $(wc -l <"$work/base") derivations"

module=$(cd "$work/tree" && find offchain/lib -name '*.hs' | sort | head -n 1)
[ -n "$module" ] || die "no module found under offchain/lib"
edited module '--' "$module"
components "$work/module" "$work/module.list"
changed=$(comm -13 "$work/base" "$work/module.list" | cut -d' ' -f1)
for name in cardano-keri-lib-cardano-keri cardano-keri-exe-ckeri; do
  grep -qx "$name" <<<"$changed" || die "control: an edit to $module did not change $name, so the comparison cannot fail"
done
echo "package source control: an edit to $module changes $(wc -l <<<"$changed") of them"
