#!/usr/bin/env bash
# The demo shell holds exactly its seven executables and none of the caller's, entered in the form the skill publishes
#   check-demo-shell.sh REPOSITORY_ROOT
#
# The published entry is the command of AGENTS.md (--ignore-environment, --keep HOME, --keep TERM, the subdirectory reference of the repository,
# shell demo); here the same form on the checked-out tree, through its git+file reference, always with --no-write-lock-file. Two probes, each with a control that
# must make it fail:
#   1. the --command form, from a caller PATH that holds an extra directory with a marker executable: inside, exactly seven executables, entering prints nothing on
#      standard error, the marker is not found, ckeri and singular answer --help. Control: on a copy of the tree without the postHook and shellHook lines the
#      same entry, made without --ignore-environment, must find the marker.
#   2. the interactive form, driven through a pseudo-terminal, with a fixture HOME whose .bashrc prepends and appends the marker directory and prints nothing:
#      seven executables, marker not found. Control: on a copy without the shellHook line the marker is found.
set -euo pipefail
repo=$(cd "${1:?usage: check-demo-shell.sh REPOSITORY_ROOT}" && pwd)
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
marker_dir=$work/marker
fixture_home=$work/home
mkdir -p "$marker_dir" "$fixture_home"
printf '#!/bin/sh\nexit 0\n' >"$marker_dir/demo-marker-executable"
chmod +x "$marker_dir/demo-marker-executable"

# ---- probe 1: the --command form
err=$work/entry.stderr
PATH="$marker_dir:$PATH" nix develop --quiet --no-write-lock-file --ignore-environment --keep HOME --keep TERM "git+file://$repo?dir=offchain#demo" --command bash -c '
  set -eu
  n=0
  IFS=:
  for d in $PATH; do for f in "$d"/*; do [ -e "$f" ] && n=$((n + 1)); done; done
  unset IFS
  [ "$n" -eq 7 ] || { echo "the PATH holds $n executables, not the seven of the shell" >&2; exit 1; }
  for x in ckeri singular devnet sleep bash mktemp rm; do command -v "$x" > /dev/null || { echo "missing $x" >&2; exit 1; }; done
  if command -v demo-marker-executable > /dev/null; then echo "an executable of the caller is visible inside the shell" >&2; exit 1; fi
  ckeri --help > /dev/null
  singular --help > /dev/null
' 2>"$err"
grep -v '^warning:' "$err" >"$err.filtered" || true
if [ -s "$err.filtered" ]; then
  echo "entering the shell printed on standard error:" >&2
  cat "$err.filtered" >&2
  exit 1
fi
echo "probe 1: seven executables, no marker, nothing on standard error"

# ---- probe 2: the interactive form, with the person's own startup file
printf 'export PATH="%s:$PATH:%s"\n' "$marker_dir" "$marker_dir" >"$fixture_home/.bashrc"
probe() { # probe FLAKE-REFERENCE RESULT-FILE
  HOME="$fixture_home" TERM=dumb script -qec "nix develop --quiet --no-write-lock-file --ignore-environment --keep HOME --keep TERM '$1'" /dev/null >"$work/session.log" <<EOS
n=0
IFS=:
for d in \$PATH; do for f in "\$d"/*; do [ -e "\$f" ] && n=\$((n + 1)); done; done
unset IFS
if command -v demo-marker-executable > /dev/null; then found=found; else found=absent; fi
echo "\$n \$found" > "$2"
exit
EOS
}
probe "git+file://$repo?dir=offchain#demo" "$work/result"
[ "$(cat "$work/result")" = "7 absent" ] || {
  echo "interactive entry: expected '7 absent', got '$(cat "$work/result" 2>/dev/null)'" >&2
  exit 1
}
echo "probe 2: seven executables, no marker, with a startup file that adds the marker directory"

# ---- controls
mkdir "$work/copy"
(cd "$repo" && git archive HEAD) | tar -x -C "$work/copy"
before=$(grep -c '^ *shellHook = "export PATH=' "$work/copy/offchain/flake.nix")
sed -i '/^ *shellHook = "export PATH=/d' "$work/copy/offchain/flake.nix"
after=$(grep -c '^ *shellHook = "export PATH=' "$work/copy/offchain/flake.nix" || true)
[ "$before" -eq 1 ] && [ "$after" -eq 0 ] || {
  echo "control: the shellHook line was not removed from the copy" >&2
  exit 1
}
probe "path:$work/copy?dir=offchain#demo" "$work/result-control"
grep -q ' found$' "$work/result-control" || {
  echo "control: without the shellHook the marker was not found, so probe 2 cannot fail ($(cat "$work/result-control" 2>/dev/null))" >&2
  exit 1
}
echo "control 2: without the shellHook line the marker is found"
cp -r "$work/copy" "$work/copy2"
sed -i '/^ *postHook = "export PATH=/d' "$work/copy2/offchain/flake.nix"
if grep -q '^ *postHook = "export PATH=' "$work/copy2/offchain/flake.nix"; then
  echo "control: the postHook line was not removed from the copy" >&2
  exit 1
fi
out=$(PATH="$marker_dir:$PATH" HOME="$fixture_home" nix develop --quiet --no-write-lock-file "path:$work/copy2?dir=offchain#demo" --command bash -c 'n=0; IFS=:; for d in $PATH; do for f in "$d"/*; do [ -e "$f" ] && n=$((n + 1)); done; done; unset IFS; if command -v demo-marker-executable > /dev/null; then echo "$n found"; else echo "$n absent"; fi' 2>/dev/null)
case $out in
  *" found") ;;
  *)
    echo "control: on the copy without the postHook and shellHook lines, entered without --ignore-environment, the marker was not found ('$out'), so probe 1 cannot fail" >&2
    exit 1
    ;;
esac
echo "control 1: on the copy without the postHook and shellHook lines, entered without --ignore-environment, the marker is found ('$out')"
