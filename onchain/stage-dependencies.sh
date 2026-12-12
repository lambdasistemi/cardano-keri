#!/usr/bin/env bash
# Stage the Singular registry package for compiling this project.
#
# `aiken.toml` names `singular/registry`, which is not a GitHub release of its
# own: it is the `onchain/` project of the public Singular repository at one
# commit. This script fetches that commit, requires its content hash to be the
# pinned one, and places its sources where Aiken looks for a downloaded
# package, `build/packages/singular-registry`. Every other dependency is
# resolved by Aiken as before.
#
# Run it before `aiken check`, `aiken build` or any script that copies this
# directory to compile it:
#
#   bash onchain/stage-dependencies.sh [<onchain directory>]
#
# `aiken-singular-consumer/flake.nix` pins the same commit.
set -euo pipefail

revision=9607477bd9f70a24d04d847bb428f80e3c19f13b
nar_hash='sha256-RCF8hZTN4+GK4UJupcHft2iG75HBTdPV4FuoHwu0lgU='

here=$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)
target=$(realpath "${1:-$here}")
[[ -f "$target/aiken.toml" ]] || { echo "no aiken.toml in $target" >&2; exit 1; }

prefetch=$(nix flake prefetch --json "github:lambdasistemi/singular/$revision")
fetched_hash=$(sed -nE 's/.*"hash":"([^"]*)".*/\1/p' <<< "$prefetch")
source_path=$(sed -nE 's/.*"storePath":"([^"]*)".*/\1/p' <<< "$prefetch")
[[ "$fetched_hash" == "$nar_hash" ]] || {
  echo "fetched content hash $fetched_hash is not the pinned $nar_hash" >&2
  exit 1
}

packages="$target/build/packages"
rm -rf "$packages/singular-registry"
mkdir -p "$packages"
cp -r "$source_path/onchain" "$packages/singular-registry"
rm -rf "$packages/singular-registry/build"
chmod -R u+w "$packages/singular-registry"

# Aiken trusts a package directory listed here and does not fetch it.
if [[ ! -f "$packages/packages.toml" ]] || ! grep -Fq 'name = "singular/registry"' "$packages/packages.toml"; then
  cat >> "$packages/packages.toml" <<'EOF'
[[packages]]
name = "singular/registry"
version = "0.0.0"
requirements = []
source = "github"

EOF
fi
echo "staged singular/registry at $revision into $packages/singular-registry"

# The other dependencies of aiken.toml, staged the same way, so that a run which copies this directory (the mutation
# controls) compiles without the compiler downloading anything: a runner step is not promised network access of its own, and
# the nix-built checks (aiken-singular-consumer/flake.nix) stage the same three at the same hashes.
stage_github() {
  local owner_repo=$1 tag=$2 want_hash=$3 dir=$4 name=$5
  local fetched fetched_hash path
  fetched=$(nix flake prefetch --json "github:$owner_repo/$tag")
  fetched_hash=$(sed -nE 's/.*"hash":"([^"]*)".*/\1/p' <<< "$fetched")
  path=$(sed -nE 's/.*"storePath":"([^"]*)".*/\1/p' <<< "$fetched")
  [[ "$fetched_hash" == "$want_hash" ]] || {
    echo "fetched content hash $fetched_hash of $owner_repo $tag is not the pinned $want_hash" >&2
    exit 1
  }
  rm -rf "${packages:?}/$dir"
  cp -r "$path" "$packages/$dir"
  chmod -R u+w "$packages/$dir"
  if ! grep -Fq "name = \"$name\"" "$packages/packages.toml"; then
    printf '[[packages]]\nname = "%s"\nversion = "%s"\nrequirements = []\nsource = "github"\n\n' "$name" "$tag" >> "$packages/packages.toml"
  fi
  echo "staged $name at $tag into $packages/$dir"
}
stage_github aiken-lang/stdlib v2.2.0 'sha256-BDaM+JdswlPasHsI03rLl4OR7u5HsbAd3/VFaoiDTh4=' aiken-lang-stdlib aiken-lang/stdlib
stage_github aiken-lang/merkle-patricia-forestry v2.1.0 'sha256-c+ZM1bvR0Zpuz5hCB+F6VWfDThagBHxgoNWHvEUQT/4=' aiken-lang-merkle-patricia-forestry aiken-lang/merkle-patricia-forestry
stage_github cardano-foundation/cardano-mpfs-onchain v0.1.0 'sha256-1NplnTMCKeK7ZasAmn+28bGM6CcWqJp7SvBqhCkuSJM=' cardano-foundation-cardano-mpfs-onchain cardano-foundation/cardano-mpfs-onchain
