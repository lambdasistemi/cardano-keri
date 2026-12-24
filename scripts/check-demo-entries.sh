#!/usr/bin/env bash
# The new demo entry form finds its programs every time it is entered, entered several times in a row, from folders of their own, and several at once
#   check-demo-entries.sh REPOSITORY_ROOT [ROUNDS]
#
# An intermittent failure of the form (a call that finds no ckeri) shows only over repetition, so this check repeats: ROUNDS entries one after the other (default 12), each from a
# new empty folder, and then four rounds of four entries started together. An entry passes when, inside `nix shell --ignore-env ... '<reference>#demo'`, ckeri and singular
# answer --help and the executables of the package are all found.
# The calls differ in what stands on their standard input: a call made by an agent tool or a remote shell has a socket there, and the bash of nixpkgs then takes the call for one of
# rshd or sshd and reads /etc/bashrc, which replaces the PATH by the login PATH (this was the "ckeri: command not found" of the demo shell). The odd entries of the sequence and all the
# concurrent entries have a socket on standard input (made by perl), the others have /dev/null.
# Controls, so that the check can fail: a package without its ckeri link fails every entry; a package whose bash is the plain one of nixpkgs fails exactly the entries with a socket.
set -Eeuo pipefail
trap 'echo "check-demo-entries: failed at line $LINENO: $BASH_COMMAND" >&2' ERR
die() {
  echo "check-demo-entries: $*" >&2
  exit 1
}
repo=$(cd "${1:?usage: check-demo-entries.sh REPOSITORY_ROOT [ROUNDS]}" && pwd)
rounds=${2:-12}
# the checked-out tree, addressed as the entry line of the demo's page addresses the release
tree=$(bash "$repo/scripts/release/demo-entry" tree-reference)
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
executables=(ckeri singular devnet kli demo-settings cat ls sleep mkdir bash mktemp rm)
cat >"$work/socket-stdin.pl" <<'PERL'
use Socket;
socketpair(my $a, my $b, AF_UNIX, SOCK_STREAM, 0) or die "socketpair: $!";
open(STDIN, "<&", $b) or die "stdin: $!";
exec @ARGV or die "exec: $!";
PERL

# entry REFERENCE FOLDER socket|null: enter the form from a new folder and use the programs; the status is the entry's
entry() {
  local reference=$1 folder=$2 standard_input=$3 prefix=()
  mkdir -p "$folder"
  if [ "$standard_input" = socket ]; then prefix=(perl "$work/socket-stdin.pl"); fi
  (
    cd "$folder"
    if [ "$standard_input" != socket ]; then exec </dev/null; fi
    "${prefix[@]}" nix shell --quiet --no-write-lock-file --ignore-env --keep-env-var HOME --keep-env-var TERM "$reference" --command bash -c '
      set -eu
      for x in "$@"; do command -v "$x" > /dev/null || { echo "missing $x on the PATH $PATH" >&2; exit 1; }; done
      ckeri --help > /dev/null
      singular --help > /dev/null
    ' bash "${executables[@]}"
  ) 2>"$folder.stderr"
}
# repetition REFERENCE LABEL: the number of entries that failed, over the sequential rounds and the concurrent ones; one line per entry in $work/LABEL.entries:
# the kind of its standard input (socket or null), its status, and the file of its standard error
repetition() {
  local reference=$1 label=$2 failed=0 round i pids kind rc
  : >"$work/$label.entries"
  for round in $(seq 1 "$rounds"); do
    kind=null
    if [ $((round % 2)) -eq 1 ]; then kind=socket; fi
    rc=0
    entry "$reference" "$work/$label-seq-$round" "$kind" || rc=$?
    printf '%s %s %s\n' "$kind" "$rc" "$work/$label-seq-$round.stderr" >>"$work/$label.entries"
    if [ "$rc" -ne 0 ]; then failed=$((failed + 1)); echo "$label: entry $round ($kind) failed: $(grep -v '^warning:' "$work/$label-seq-$round.stderr" | head -n 3)" >&2; fi
  done
  for round in 1 2 3 4; do
    pids=()
    for i in 1 2 3 4; do
      entry "$reference" "$work/$label-par-$round-$i" socket &
      pids+=($!)
    done
    for i in 0 1 2 3; do
      rc=0
      wait "${pids[$i]}" || rc=$?
      printf '%s %s %s\n' socket "$rc" "$work/$label-par-$round-$((i + 1)).stderr" >>"$work/$label.entries"
      if [ "$rc" -ne 0 ]; then failed=$((failed + 1)); echo "$label: concurrent entry $round-$((i + 1)) failed: $(grep -v '^warning:' "$work/$label-par-$round-$((i + 1)).stderr" | head -n 3)" >&2; fi
    done
  done
  echo "$failed"
}
# boundary_holds LABEL KIND PATTERN: every entry of that kind of the repetition failed, and its standard error holds PATTERN (the failure is the intended one, not an evaluation error)
boundary_holds() {
  local label=$1 kind=$2 pattern=$3 line_kind rc file seen=0
  while read -r line_kind rc file; do
    [ "$line_kind" = "$kind" ] || continue
    seen=$((seen + 1))
    [ "$rc" -ne 0 ] || die "control $label: an entry with standard input $kind passed, so the control does not make it fail"
    grep -q -- "$pattern" "$file" || die "control $label: an entry failed, but not at the intended boundary ($pattern); its standard error: $(head -n 5 "$file")"
  done <"$work/$label.entries"
  [ "$seen" -gt 0 ] || die "control $label: no entry of kind $kind"
}
# none_fail LABEL KIND: no entry of that kind failed
none_fail() {
  local label=$1 kind=$2 line_kind rc file seen=0
  while read -r line_kind rc file; do
    [ "$line_kind" = "$kind" ] || continue
    seen=$((seen + 1))
    [ "$rc" -eq 0 ] || die "control $label: an entry with standard input $kind failed ($(head -n 3 "$file")), though the control is to leave it alone"
  done <"$work/$label.entries"
  [ "$seen" -gt 0 ] || die "control $label: no entry of kind $kind"
}
total=$((rounds + 16))
sockets=$(((rounds + 1) / 2 + 16))
# the copies of the controls, made before anything runs: the flake of the working tree without its ckeri link, and with the plain bash of nixpkgs
mkdir "$work/copy"
(cd "$repo" && git archive HEAD) | tar -x -C "$work/copy"
cp "$repo/offchain/flake.nix" "$work/copy/offchain/flake.nix"
cp -r "$work/copy" "$work/copy-bash"
sed -i '/ln -s \${e2eWiring.ckeriRunner}\/bin\/ckeri \$out\/bin\/ckeri$/d' "$work/copy/offchain/flake.nix"
if grep -q 'ln -s \${e2eWiring.ckeriRunner}/bin/ckeri \$out/bin/ckeri$' "$work/copy/offchain/flake.nix"; then die "control: the ckeri link was not removed from the copy"; fi
sed -i 's|ln -s \${demoBash}/bin/bash \$out/bin/bash|ln -s ${pkgs.bashInteractive}/bin/bash $out/bin/bash|' "$work/copy-bash/offchain/flake.nix"
if grep -q 'ln -s \${demoBash}/bin/bash' "$work/copy-bash/offchain/flake.nix"; then die "control: the bash of the copy was not changed to the plain one"; fi

repeats_of_the_tree() {
  failed=$(repetition "$tree" main)
  [ "$failed" -eq 0 ] || die "$failed of $total entries of the new form failed"
  echo "$total entries of the new form ($rounds one after the other from new folders, 16 in four rounds of four at once; $sockets with a socket on standard input): none failed"
}
repeats_without_ckeri() {
  failed=$(repetition "path:$work/copy?dir=offchain#demo" controlnockeri 2>/dev/null)
  [ "$failed" -eq "$total" ] || die "control: a package without its ckeri link failed $failed of $total entries, not all, so the repetition cannot be trusted to turn red"
  boundary_holds controlnockeri socket 'missing ckeri on the PATH /nix/store/'
  boundary_holds controlnockeri null 'missing ckeri on the PATH /nix/store/'
  echo "control: a package without its ckeri link fails all $total entries, each because ckeri is not on the package's PATH"
}
repeats_with_plain_bash() {
  failed=$(repetition "path:$work/copy-bash?dir=offchain#demo" controlbash 2>/dev/null)
  [ "$failed" -eq "$sockets" ] || die "control: a package with the plain bash of nixpkgs failed $failed entries, not the $sockets with a socket on standard input, so the socket entries cannot be trusted to turn red"
  boundary_holds controlbash socket 'missing ckeri on the PATH /run/wrappers/bin'
  none_fail controlbash null
  echo "control: a package with the plain bash of nixpkgs fails the $sockets entries that have a socket on standard input, each with the login PATH, and passes the others"
}

# The three repetitions run side by side, so at most twelve entries at once (four in each, in their concurrent rounds) and three otherwise. Each has a HOME and a TMPDIR of
# its own, which is what an entry keeps of them; nix itself goes on reading the caller's cache and configuration.
export XDG_CACHE_HOME=${XDG_CACHE_HOME:-$HOME/.cache} XDG_CONFIG_HOME=${XDG_CONFIG_HOME:-$HOME/.config}
export XDG_DATA_HOME=${XDG_DATA_HOME:-$HOME/.local/share} XDG_STATE_HOME=${XDG_STATE_HOME:-$HOME/.local/state}
names=(repeats_of_the_tree repeats_without_ckeri repeats_with_plain_bash)
# every repetition defined here is launched: a function named repeats_… that the list above leaves out fails the check before anything runs
never_launched() { # never_launched NAME...: the repeats_ functions that are not among the names
  local f
  for f in $(declare -F | awk '$3 ~ /^repeats_/ {print $3}'); do [[ " $* " == *" $f "* ]] || echo "$f"; done
}
(
  repeats_never_launched() { :; }
  never_launched "${names[@]}" | grep -qx repeats_never_launched
) || die "a repetition that is defined and not launched is not reported"
missed=$(never_launched "${names[@]}")
[ -z "$missed" ] || die "defined and never launched: ${missed//$'\n'/ }"
pids=()
for name in "${names[@]}"; do
  mkdir "$work/$name.home" "$work/$name.tmp"
  (
    export HOME=$work/$name.home TMPDIR=$work/$name.tmp
    "$name"
  ) >"$work/$name.log" 2>&1 &
  pids+=($!)
done
red=()
# each one's output whole, one after the other
for i in "${!pids[@]}"; do
  rc=0
  wait "${pids[$i]}" || rc=$?
  cat "$work/${names[$i]}.log"
  [ "$rc" -eq 0 ] || red+=("${names[$i]}")
done
[ "${#red[@]}" -eq 0 ] || die "failed: ${red[*]}"
