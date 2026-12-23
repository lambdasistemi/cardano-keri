#!/usr/bin/env bash
# The demo shell holds exactly its executables (the list is in the script) and none of the caller's, entered in the form the skill publishes
#   check-demo-shell.sh REPOSITORY_ROOT
#
# The published entry is the command of AGENTS.md (--ignore-environment, --keep HOME, --keep TERM, the subdirectory reference of the repository,
# shell demo); here the same form on the checked-out tree, through its git+file reference, always with --no-write-lock-file. Two probes, each with a control that
# must make it fail:
#   1. the --command form, from a caller PATH that holds an extra directory with a marker executable: inside, exactly those executables, entering prints nothing on
#      standard error, the marker is not found, ckeri and singular answer --help, kli prints the keripy version. Control: on a copy of the tree without the postHook and shellHook lines the
#      same entry, made without --ignore-environment, must find the marker.
#   3. the blueprint the shell exports as CKERI_BLUEPRINT is the current build's (compared by the content hash of the file, not by its path), so that a registry command
#      without --blueprint is of the generation just deployed in the shell. Controls: on a copy that does not export it the variable is empty; on a copy that exports the
#      another blueprint's file the hash differs.
#   2. the interactive form, driven through a pseudo-terminal, with a fixture HOME whose .bashrc prepends and appends the marker directory, prints nothing and runs the measurement at the first prompt:
#      those executables, marker not found. Control: on a copy without the shellHook line the marker is found.
# The same executables are also entered as the package `demo` through `nix shell --ignore-env --keep-env-var HOME --keep-env-var TERM` (the form of AGENTS.md, #711): probes 8 to 10 at the end, each with its controls.
set -Eeuo pipefail
# every failing path says what failed: an unexpected failure names the line and the command, a failed assertion says what it saw
trap 'echo "check-demo-shell: failed at line $LINENO: $BASH_COMMAND" >&2' ERR
die() {
  echo "check-demo-shell: $*" >&2
  exit 1
}
repo=$(cd "${1:?usage: check-demo-shell.sh REPOSITORY_ROOT}" && pwd)
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
marker_dir=$work/marker
fixture_home=$work/home
mkdir -p "$marker_dir" "$fixture_home"
printf '#!/bin/sh\nexit 0\n' >"$marker_dir/demo-marker-executable"
chmod +x "$marker_dir/demo-marker-executable"
# the executables of the shell and the version of keripy its kli is: the one place each is stated (the count is the length of the list)
executables=(ckeri singular devnet kli demo-settings cat ls sleep mkdir bash mktemp rm)
count=${#executables[@]}
keripy_version="Library version: 1.3.5"
echo "environment: TERM=${TERM:-unset} HOME=${HOME:-unset} tools: $(command -v script) $(command -v git) $(command -v tar) $(command -v nix)"

# the measurement both probes make inside the shell: how many files the PATH holds and whether the marker is found
# measure_command RESULT-FILE: shell text that writes "N found|absent" to the file
measure_command() {
  cat <<EOS
n=0; IFS=:; for d in \$PATH; do for f in "\$d"/*; do [ -e "\$f" ] && n=\$((n + 1)); done; done; unset IFS
if command -v demo-marker-executable > /dev/null; then found=found; else found=absent; fi
echo "\$n \$found" > "$1"
EOS
}

# ---- probe 1: the --command form
err=$work/entry.stderr
rc=0
PATH="$marker_dir:$PATH" nix develop --quiet --no-write-lock-file --ignore-environment --keep HOME --keep TERM "git+file://$repo?dir=offchain#demo" --command bash -c '
  set -eu
  count=$1; version=$2; shift 2
  n=0
  IFS=:
  for d in $PATH; do for f in "$d"/*; do [ -e "$f" ] && n=$((n + 1)); done; done
  unset IFS
  [ "$n" -eq "$count" ] || { echo "the PATH holds $n executables, not the $count of the shell: $PATH" >&2; exit 1; }
  for x in "$@"; do command -v "$x" > /dev/null || { echo "missing $x" >&2; exit 1; }; done
  if command -v demo-marker-executable > /dev/null; then echo "an executable of the caller is visible inside the shell" >&2; exit 1; fi
  ckeri --help > /dev/null
  singular --help > /dev/null
  # kli is keripy 1.3.5 under this PATH (libsodium found without the caller'"'"'s help); --help answers without a passcode prompt (input closed: a prompt would end it)
  [ "$(kli version)" = "$version" ] || { echo "kli version printed: $(kli version)" >&2; exit 1; }
  kli incept --help < /dev/null > /dev/null
' bash "$count" "$keripy_version" "${executables[@]}" 2>"$err" || rc=$?
grep -v '^warning:' "$err" >"$err.filtered" || true
if [ "$rc" -ne 0 ] || [ -s "$err.filtered" ]; then
  echo "probe 1: the entry exited $rc and printed on standard error:" >&2
  cat "$err.filtered" >&2
  exit 1
fi
echo "probe 1: $count executables, no marker, kli prints $keripy_version, nothing on standard error"

# ---- probe 2: the interactive form, with the person's own startup file
# The fixture .bashrc prepends and appends the marker directory and prints nothing; it also names the measurement to run at the first prompt, which the shell
# reaches after the startup file and the shell's own hook, so the measurement needs no typed-ahead input (a terminal discards input typed before the shell starts).
probe() { # probe FLAKE-REFERENCE LABEL: the measurement of one interactive entry, or the reason there is none
  local reference=$1 label=$2 result=$work/result-$2 session=$work/session-$2.log status=0
  rm -f "$result"
  measure_command "$result" >"$work/measure-$label.sh"
  echo 'exit' >>"$work/measure-$label.sh"
  printf 'export PATH="%s:$PATH:%s"\nPROMPT_COMMAND=\x27. "%s"\x27\n' "$marker_dir" "$marker_dir" "$work/measure-$label.sh" >"$fixture_home/.bashrc"
  HOME="$fixture_home" SHELL="$(command -v bash)" TERM=dumb script -qec "nix develop --quiet --no-write-lock-file --ignore-environment --keep HOME --keep TERM '$reference'" /dev/null >"$session" 2>&1 </dev/null || status=$?
  if [ ! -s "$result" ]; then
    echo "probe 2 ($label): the interactive session made no measurement (script exited $status); its transcript:" >&2
    cat "$session" >&2
    exit 1
  fi
  cat "$result"
}
measured=$(probe "git+file://$repo?dir=offchain#demo" main)
[ "$measured" = "$count absent" ] || die "probe 2: the interactive entry measured '$measured', expected '$count absent' (the count of executables on the PATH and whether the caller's marker is found); transcript: $(cat "$work/session-main.log")"
echo "probe 2: $count executables, no marker, with a startup file that adds the marker directory"

# ---- controls
mkdir "$work/copy"
(cd "$repo" && git archive HEAD) | tar -x -C "$work/copy"
before=$(grep -c 'demo-hook-begin' "$work/copy/offchain/flake.nix" || true)
sed -i '/demo-hook-begin/,/demo-hook-end/d' "$work/copy/offchain/flake.nix"
after=$(grep -c 'shellHook = ' "$work/copy/offchain/flake.nix" || true)
remaining=$(grep -c 'export PATH=.*demoBin' "$work/copy/offchain/flake.nix" || true)
[ "$before" -eq 1 ] && [ "$remaining" -eq 1 ] || die "control: the shellHook block was not removed from the copy (markers before $before, lines left that set the PATH $remaining: only the postHook should be left)"
measured=$(probe "path:$work/copy?dir=offchain#demo" control)
case $measured in
  *" found") ;;
  *) die "control: without the shellHook line the marker was not found ('$measured'), so probe 2 cannot fail; transcript: $(cat "$work/session-control.log")" ;;
esac
echo "control 2: without the shellHook line the marker is found ('$measured')"
cp -r "$work/copy" "$work/copy2"
sed -i '/^ *postHook = "export PATH=/d' "$work/copy2/offchain/flake.nix"
if grep -q '^ *postHook = "export PATH=' "$work/copy2/offchain/flake.nix"; then
  die "control: the postHook line was not removed from the copy"
fi
out=$(PATH="$marker_dir:$PATH" HOME="$fixture_home" nix develop --quiet --no-write-lock-file "path:$work/copy2?dir=offchain#demo" --command bash -c "$(measure_command "$work/result-command"; echo 'cat "'"$work/result-command"'"')" 2>"$work/control1.stderr") || die "control: the --command entry of the copy failed: $(cat "$work/control1.stderr")"
case $out in
  *" found") ;;
  *) die "control: on the copy without the postHook and shellHook lines, entered without --ignore-environment, the marker was not found ('$out'), so probe 1 cannot fail" ;;
esac
echo "control 1: on the copy without the postHook and shellHook lines, entered without --ignore-environment, the marker is found ('$out')"
# control 3: the diagnostic fires. On a copy of the shell without its ckeri link, entering prints on standard error that ckeri is not on the PATH, with the PATH and
# where ckeri should be; the shell of the tree prints nothing (probe 1).
cp -r "$work/copy" "$work/copy3"
cp "$repo/offchain/flake.nix" "$work/copy3/offchain/flake.nix"
sed -i '/ln -s \${e2eWiring.ckeriRunner}\/bin\/ckeri \$out\/bin\/ckeri$/d' "$work/copy3/offchain/flake.nix"
if grep -q 'ln -s \${e2eWiring.ckeriRunner}/bin/ckeri \$out/bin/ckeri$' "$work/copy3/offchain/flake.nix"; then
  die "control: the ckeri link was not removed from the copy"
fi
rc=0
nix develop --quiet --no-write-lock-file --ignore-environment --keep HOME --keep TERM "path:$work/copy3?dir=offchain#demo" --command bash -c true 2>"$work/control3.stderr" || rc=$?
grep -q 'demo shell: ckeri or singular is not on the PATH' "$work/control3.stderr" || die "control: entering the shell without its ckeri link did not print the diagnostic (exit $rc); standard error: $(cat "$work/control3.stderr")"
echo "control 3: without the ckeri link the entry says: $(grep 'demo shell:' "$work/control3.stderr" | cut -c1-200)"

# ---- probe 3: the blueprint the shell names is the one of this tree's own build
# shell_blueprint FLAKE-REFERENCE: what CKERI_BLUEPRINT is inside the --command form of the shell, empty when it is not set
shell_blueprint() {
  # a delimited line: the entry of a copy may print more than the command does
  nix develop --quiet --no-write-lock-file --ignore-environment --keep HOME --keep TERM "$1" --command bash -c 'printf "\nBLUEPRINT[%s]\n" "${CKERI_BLUEPRINT:-}"' 2>/dev/null | sed -n 's/^BLUEPRINT\[\(.*\)\]$/\1/p'
}
current=$(nix build --quiet --no-write-lock-file --no-link --print-out-paths "git+file://$repo?dir=offchain#plutus-blueprint")
[ -f "$current" ] || die "probe 3: the current build's blueprint is not a file: $current"
want=$(sha256sum <"$current" | cut -d' ' -f1)
named=$(shell_blueprint "git+file://$repo?dir=offchain#demo")
[ -n "$named" ] && [ -f "$named" ] || die "probe 3: CKERI_BLUEPRINT inside the shell is '$named', not a file"
got=$(sha256sum <"$named" | cut -d' ' -f1)
[ "$got" = "$want" ] || die "probe 3: CKERI_BLUEPRINT names a file of hash $got, the current build's is $want"
echo "probe 3: CKERI_BLUEPRINT names the current build's blueprint (sha256 $got)"
# control 4: on a copy that does not export it the variable is empty, so the probe fails
cp -r "$work/copy" "$work/copy4"
cp "$repo/offchain/flake.nix" "$work/copy4/offchain/flake.nix"
sed -i 's/ CKERI_BLUEPRINT=\${demoBlueprint}//; /export CKERI_BLUEPRINT=/d' "$work/copy4/offchain/flake.nix"
if grep -q 'CKERI_BLUEPRINT=' "$work/copy4/offchain/flake.nix"; then die "control: the export of CKERI_BLUEPRINT was not removed from the copy"; fi
[ -z "$(shell_blueprint "path:$work/copy4?dir=offchain#demo")" ] || die "control: a copy of the shell that does not export CKERI_BLUEPRINT has it set, so probe 3 cannot fail"
echo "control 4: on a copy that does not export CKERI_BLUEPRINT it is empty inside the shell"
# control 5: on a copy that exports another blueprint's file (the release blueprint of Singular) the hash differs, so the probe tells the two apart
cp -r "$work/copy" "$work/copy5"
cp "$repo/offchain/flake.nix" "$work/copy5/offchain/flake.nix"
sed -i 's/demoBlueprint = e2eWiring.blueprint or null;/demoBlueprint = inputs.singularBlueprint.packages.${system}.open-datum-blueprint;/' "$work/copy5/offchain/flake.nix"
grep -q 'demoBlueprint = inputs.singularBlueprint.packages.\${system}.open-datum-blueprint;' "$work/copy5/offchain/flake.nix" || die "control: the copy was not changed to another blueprint's file"
other=$(shell_blueprint "path:$work/copy5?dir=offchain#demo")
[ -f "$other" ] && [ "$(sha256sum <"$other" | cut -d' ' -f1)" != "$want" ] || die "control: a copy exporting another blueprint's file has the current build's hash ('$other'), so probe 3 cannot tell them apart"
echo "control 5: on a copy that exports another blueprint's file (the release blueprint of Singular) the hash differs from the current build's"
# control 6: the version check can fail. The entry of probe 1 asked for another version says so and exits non-zero.
rc=0
nix develop --quiet --no-write-lock-file --ignore-environment --keep HOME --keep TERM "git+file://$repo?dir=offchain#demo" --command bash -c '[ "$(kli version)" = "$1" ]' bash "Library version: 0.0.0" 2>/dev/null || rc=$?
[ "$rc" -ne 0 ] || die "control: the shell's kli matched the version Library version: 0.0.0, so the version check of probe 1 cannot fail"
echo "control 6: the same entry asked for another keripy version fails (exit $rc)"
# ---- probe 4: kli init loads the witness introductions, from an empty HOME
# keripy opens the configuration it is given for writing, and a file it cannot open for writing is not read, with no message: the shell's files are read-only in the store, so a
# copy that keeps their mode makes `kli init` load nothing (the person then finds `kli incept` unable to find a witness). `--nopasscode` asks nothing, so the entry needs no typed input;
# the line printed before the introductions are resolved is what is asserted, so the probe does not depend on the witnesses answering.
init_loads() { # init_loads FLAKE-REFERENCE LABEL: whether `kli init` of the shell printed that it loads the three introductions
  local home=$work/init-home-$2 session=$work/init-session-$2.log realize=$work/init-realize-$2.log rc=0 bound=${DEMO_SHELL_REALIZE_SECONDS:-1500}
  rm -rf "$home"; mkdir -p "$home"
  # the shell is realized first, bounded only generously: evaluating and building it takes as long as the host is busy, and that is not what this probe measures. A shell that does not start
  # in that time is reported as a shell that does not start, never as missing introductions.
  HOME="$home" timeout "$bound" nix develop --quiet --no-write-lock-file --ignore-environment --keep HOME --keep TERM "$1" --command bash -c true >"$realize" 2>&1 </dev/null || rc=$?
  [ "$rc" -eq 0 ] || die "probe 4: the demo shell did not start (exit $rc, bound $bound s); this is not a missing introduction; transcript: $(cat "$realize")"
  # the bound that remains covers `kli init` alone, inside the realized shell: the timeout is the check's own program, named by path because the shell holds only its own executables
  # the entry has its own generous outer bound; its transcript has to show the first line of kli init itself, or the entry never reached kli and that is the shell failing, not introductions missing
  rc=0
  HOME="$home" SHELL="$(command -v bash)" TERM=dumb timeout "$bound" script -qec "nix develop --quiet --no-write-lock-file --ignore-environment --keep HOME --keep TERM '$1' --command '$(command -v timeout)' 120 kli init --name probe --nopasscode" /dev/null >"$session" 2>&1 </dev/null || rc=$?
  grep -q "KERI Keystore created at:" "$session" || die "probe 4: the demo shell or kli did not run (exit $rc, bound $bound s); this is not a missing introduction; transcript: $(cat "$session")"
  # keripy prints "Loading N OOBIs" before it waits for the witnesses, so a kli that is stopped by its 120 s bound after that line has still shown what it loads; only a transcript without
  # that line needs kli to have finished (exit 0): a kli that timed out or failed before the count says nothing about the introductions
  local count
  count=$(sed -n 's/^.*Loading \([0-9][0-9]*\) OOBIs.*$/\1/p' "$session" | head -n 1)
  if [ -z "$count" ]; then
    [ "$rc" -eq 0 ] || die "probe 4: kli init did not finish and printed no count of introductions (exit $rc, bound $bound s); this is kli failing, not introductions missing; transcript: $(cat "$session")"
    return 1
  fi
  [ "$count" = 3 ] || die "probe 4: kli init loads $count introductions, not the three of the witness pool; transcript: $(cat "$session")"
}
init_loads "git+file://$repo?dir=offchain#demo" main || die "probe 4: kli init of the shell did not load the three witness introductions; transcript: $(cat "$work/init-session-main.log")"
echo "probe 4: kli init loads the three witness introductions, from an empty HOME"
# control 7: on a copy whose wrapper stages the configuration with the mode of the store file, init loads nothing, so probe 4 fails
cp -r "$work/copy" "$work/copy7"
cp "$repo/offchain/flake.nix" "$work/copy7/offchain/flake.nix"
cp "$repo/offchain/demo/kli.py" "$work/copy7/offchain/demo/kli.py"
sed -i 's/shutil\.copyfile(/shutil.copy(/' "$work/copy7/offchain/demo/kli.py"
grep -q 'shutil\.copy(' "$work/copy7/offchain/demo/kli.py" || die "control: the copy of the wrapper was not changed to copy the mode"
if init_loads "path:$work/copy7?dir=offchain#demo" control; then die "control: a shell that stages the configuration read-only still loaded the introductions, so probe 4 cannot fail"; fi
echo "control 7: on a copy that stages the configuration with the store file's mode, kli init loads no introduction"
# ---- probe 5: demo-settings writes the wallet configuration file and singular.json from typed flags, and refuses to overwrite
# The command is the shell's own (offchain/demo/demo-settings.sh); it runs here inside the shell, in a folder of its own, with only the shell's programs on the PATH.
settings_dir=$work/settings-folder
mkdir -p "$settings_dir"
token=$(printf 'a%.0s' $(seq 1 56)).$(printf 'b%.0s' $(seq 1 64))
settings_probe() { # settings_probe FLAKE-REFERENCE: run the checks of demo-settings inside the shell of that reference, in an empty folder
  rm -rf "$settings_dir"
  mkdir -p "$settings_dir"
  nix develop --quiet --no-write-lock-file --ignore-environment --keep HOME --keep TERM "$1" --command bash -c '
    set -eu
    cd "$1"
    # the wallet configuration file is written where the library reads it: under XDG_CONFIG_HOME, here a folder of this probe, never the caller'\''s own
    export XDG_CONFIG_HOME="$1/config"
    wallet_file="$XDG_CONFIG_HOME/cwt/config.yaml"
    wallet_text=$(printf "koios-url: https://preprod.koios.rest/api/v1\nnetwork-magic: 1")
    demo-settings > /dev/null
    [ "$(<"$wallet_file")" = "$wallet_text" ] || { echo "demo-settings wrote another wallet configuration file than the preprod settings: $(<"$wallet_file")" >&2; exit 1; }
    [ "$(<singular.json)" = "{}" ] || { echo "demo-settings wrote a settings file of the registry that holds more than the registry: $(<singular.json)" >&2; exit 1; }
    if demo-settings 2> /dev/null; then echo "demo-settings replaced an existing file without --force" >&2; exit 1; fi
    [ "$(<"$wallet_file")" = "$wallet_text" ] && [ "$(<singular.json)" = "{}" ] || { echo "a refused demo-settings changed a file" >&2; exit 1; }
    demo-settings --state-token "$2" --force > /dev/null
    [[ "$(<singular.json)" == *"\"state-token\": \"$2\""* ]] || { echo "the state token is not in the file: $(<singular.json)" >&2; exit 1; }
    [[ "$(<singular.json)" != *koios* && "$(<singular.json)" != *network-magic* ]] || { echo "singular.json holds a network or provider setting, which the shared wallet settings own: $(<singular.json)" >&2; exit 1; }
    if demo-settings --state-token abc --force 2> /dev/null; then echo "demo-settings accepted a state token that is not POLICY.NAME in hex" >&2; exit 1; fi
  ' bash "$settings_dir" "$token"
}
rc=0
settings_probe "git+file://$repo?dir=offchain#demo" 2>"$work/settings.stderr" || rc=$?
grep -v '^warning:' "$work/settings.stderr" >"$work/settings.filtered" || true
{ [ "$rc" -eq 0 ] && [ ! -s "$work/settings.filtered" ]; } || die "probe 5: demo-settings inside the shell exited $rc: $(cat "$work/settings.filtered")"
echo "probe 5: demo-settings writes the preprod settings, refuses to overwrite, takes the state token, refuses one that is not a token"
# control 8: on a copy of the shell without the command the probe fails
cp -r "$work/copy" "$work/copy8"
cp "$repo/offchain/flake.nix" "$work/copy8/offchain/flake.nix"
sed -i '/ln -s .*demoSettings.* \$out\/bin\/demo-settings$/d' "$work/copy8/offchain/flake.nix"
if grep -q 'bin/demo-settings' "$work/copy8/offchain/flake.nix"; then die "control: the demo-settings link was not removed from the copy"; fi
if settings_probe "path:$work/copy8?dir=offchain#demo" >/dev/null 2>&1; then die "control: a shell without demo-settings passed probe 5, so it cannot fail"; fi
echo "control 8: on a copy of the shell without demo-settings, probe 5 fails"
# ---- probe 5b: a chain that is not preprod, the state token alone and a failed write (scripts/check-demo-settings.sh), inside the shell, in an empty folder
chain_settings_dir=$work/settings-chain
chain_settings_probe() { # chain_settings_probe FLAKE-REFERENCE: the checks of scripts/check-demo-settings.sh with the demo-settings of that reference
  rm -rf "$chain_settings_dir"
  mkdir -p "$chain_settings_dir"
  nix develop --quiet --no-write-lock-file --ignore-environment --keep HOME --keep TERM "$1" --command bash "$repo/scripts/check-demo-settings.sh" "$chain_settings_dir" "$(command -v ln)" "$(command -v chmod)"
}
rc=0
chain_settings_probe "git+file://$repo?dir=offchain#demo" >"$work/chain-settings.out" 2>"$work/chain-settings.stderr" || rc=$?
grep -v '^warning:' "$work/chain-settings.stderr" >"$work/chain-settings.filtered" || true
{ [ "$rc" -eq 0 ] && [ ! -s "$work/chain-settings.filtered" ]; } || die "probe 5b: demo-settings inside the shell exited $rc: $(cat "$work/chain-settings.filtered")"
echo "probe 5b: $(cat "$work/chain-settings.out")"
# control 8b: on a copy whose demo-settings writes preprod's settings whatever it is given, probe 5b fails
cp -r "$work/copy" "$work/copy8b"
cp "$repo/offchain/flake.nix" "$work/copy8b/offchain/flake.nix"
cat >"$work/copy8b/offchain/demo/demo-settings.sh" <<'ALWAYSPREPROD'
mkdir -p "$XDG_CONFIG_HOME/cwt"
printf 'koios-url: https://preprod.koios.rest/api/v1\nnetwork-magic: 1\n' >"$XDG_CONFIG_HOME/cwt/config.yaml"
printf '{}\n' >singular.json
ALWAYSPREPROD
rc=0
chain_settings_probe "path:$work/copy8b?dir=offchain#demo" >"$work/copy8b.said" 2>&1 || rc=$?
{ [ "$rc" -ne 0 ] && grep -q "check-demo-settings: local chain: config.yaml holds" "$work/copy8b.said"; } ||
  die "control: a demo-settings that always writes preprod's settings was not refused by probe 5b for the chain it writes (exit $rc): $(cat "$work/copy8b.said")"
echo "control 8b: a demo-settings that writes preprod's settings whatever it is given is found"
# ---- probe 6: every command the runbook runs inside the shell is one the shell holds
# One convention marks what is typed where, in the runbook and here. In a code block: ```sh is typed inside the shell and ```sh outside is typed outside it. In a sentence: an inline code span
# that starts with the name of a program followed by an option (`kli status --name alice`, `command -v ckeri`) is typed inside the shell, unless its program is nix or date, which are the person's
# own, outside it. The name at the start of each such line or span is looked up in the shell, and a lookup that could not run is a failure, not an empty answer.
runbook=$repo/skills/ckeri/references/demo-452.md
typed_inside_words() { # typed_inside_words RUNBOOK: the distinct names of the programs the runbook types inside the shell, from its blocks and from its sentences
  awk '
    /^```sh$/ { inside = 1; next }
    /^```/ { inside = 0; next }
    inside { if (NF) print $1; next }
    {
      rest = $0
      while (match(rest, /`[^`]+`/)) {
        span = substr(rest, RSTART + 1, RLENGTH - 2)
        rest = substr(rest, RSTART + RLENGTH)
        if (span ~ /^[a-z][a-z0-9-]* -/) { split(span, part, " "); if (part[1] != "nix" && part[1] != "date") print part[1] }
      }
    }' "$1" | sort -u
}
words=$(typed_inside_words "$runbook")
[ -n "$words" ] || die "probe 6: the runbook has no command typed inside the shell, so the probe would pass on nothing"
missing_in_shell() { # missing_in_shell FLAKE-REFERENCE WORDS...: the words the shell does not hold, one per line; it fails when the lookup did not run to its end
  local reference=$1 answer
  shift
  answer=$(nix develop --quiet --no-write-lock-file --ignore-environment --keep HOME --keep TERM "$reference" --command bash -c 'for word in "$@"; do command -v "$word" > /dev/null || echo "$word"; done; echo lookup-done' bash "$@" 2>"$work/lookup.stderr") || return 1
  [ "$(tail -n 1 <<<"$answer")" = lookup-done ] || return 1
  sed '$d' <<<"$answer"
}
# shellcheck disable=SC2086
absent=$(missing_in_shell "git+file://$repo?dir=offchain#demo" $words) || die "probe 6: the lookup in the shell did not run: $(cat "$work/lookup.stderr")"
[ -z "$absent" ] || die "probe 6: the runbook runs these inside the shell, which does not hold them: $(echo $absent)"
echo "probe 6: every command the runbook runs inside the shell, in its blocks and its sentences, is in the shell ($(echo $words))"
# control 9: a command the shell does not hold is found, in a block and in a sentence
printf '```sh\nfrobnicate --now\n```\nand type `blorp --later` in the shell, but `nix develop --keep HOME` and `date -u` outside it.\n' >"$work/runbook-control.md"
[ "$(typed_inside_words "$work/runbook-control.md" | tr '\n' ' ')" = "blorp frobnicate " ] || die "control: the convention did not read the block and the sentence of the control runbook (got '$(typed_inside_words "$work/runbook-control.md" | tr '\n' ' ')')"
# shellcheck disable=SC2086
absent=$(missing_in_shell "git+file://$repo?dir=offchain#demo" $(typed_inside_words "$work/runbook-control.md")) || die "control: the lookup did not run"
[ "$(echo $absent)" = "blorp frobnicate" ] || die "control: a runbook line with a command the shell does not hold was not found (got '$(echo $absent)'), so probe 6 cannot fail"
echo "control 9: a command the shell does not hold is found, written in a block and written in a sentence"
# control 9b: a lookup that cannot run is a failure
if missing_in_shell "path:$work/does-not-exist?dir=offchain#demo" ls >/dev/null 2>&1; then die "control: a lookup in a shell that cannot be entered was reported as an empty answer"; fi
echo "control 9b: a lookup in a shell that cannot be entered fails"
# ---- probe 7: demo-settings leaves what exists as it is, at the moment of writing
# A look followed by a write is not enough: a link to nothing is not "existing" to a look and is followed by a write, and two runs can both look before either writes. The no-clobber
# is the creation itself. Eight runs started together in an empty folder: exactly one wins; a link to nothing is refused and nothing is made at its target; a refusal names the file.
atomic_dir=$work/settings-atomic
settings_atomic_probe() { # settings_atomic_probe FLAKE-REFERENCE: the checks, in the shell of that reference
  rm -rf "$atomic_dir"
  mkdir -p "$atomic_dir/race" "$atomic_dir/link" "$atomic_dir/homes"
  ln -s nowhere-at-all "$atomic_dir/link/singular.json"
  nix develop --quiet --no-write-lock-file --ignore-environment --keep HOME --keep TERM "$1" --command bash -c '
    set -eu
    # every run has a HOME of its own, made in the work folder of this probe, which is removed at exit: demo-settings writes the wallet configuration file under HOME,
    # and one shared HOME would keep the file of the first run for the next one (and leave it with the person)
    cd "$1/race"
    for run in 1 2 3 4 5 6 7 8; do mkdir "$1/homes/race-$run"; ( HOME="$1/homes/race-$run" demo-settings > /dev/null 2>&1 && echo won >> "$1/winners" ) & done
    wait
    mapfile -t winners < "$1/winners"
    [ "${#winners[@]}" -eq 1 ] || { echo "${#winners[@]} of 8 simultaneous runs wrote singular.json, not one" >&2; exit 1; }
    mkdir "$1/homes/clean"
    refusal=$(HOME="$1/homes/clean" demo-settings 2>&1 > /dev/null || true)
    [[ $refusal == *"singular.json exists"* ]] || { echo "the refusal on a clean HOME does not name singular.json: $refusal" >&2; exit 1; }
    cd "$1/link"
    mkdir "$1/homes/link"
    if HOME="$1/homes/link" demo-settings > /dev/null 2>&1; then echo "demo-settings wrote through a link to nothing" >&2; exit 1; fi
    [ ! -e "$1/link/nowhere-at-all" ] || { echo "demo-settings made a file at the target of the link" >&2; exit 1; }
  ' bash "$atomic_dir"
}
rc=0
settings_atomic_probe "git+file://$repo?dir=offchain#demo" 2>"$work/atomic.stderr" || rc=$?
grep -v '^warning:' "$work/atomic.stderr" >"$work/atomic.filtered" || true
{ [ "$rc" -eq 0 ] && [ ! -s "$work/atomic.filtered" ]; } || die "probe 7: demo-settings is not atomic (exit $rc): $(cat "$work/atomic.filtered")"
echo "probe 7: demo-settings leaves a link to nothing alone, and of eight simultaneous runs exactly one writes"
# control 10: the command as it was (a look, then a write) follows a link to nothing, so probe 7 fails
cp -r "$work/copy" "$work/copy10"
cp "$repo/offchain/flake.nix" "$work/copy10/offchain/flake.nix"
cat >"$work/copy10/offchain/demo/demo-settings.sh" <<'LOOKTHENWRITE'
if [ -e singular.json ]; then echo "demo-settings: singular.json exists here" >&2; exit 1; fi
printf '{}\n' >singular.json
LOOKTHENWRITE
if settings_atomic_probe "path:$work/copy10?dir=offchain#demo" >/dev/null 2>&1; then die "control: a demo-settings that looks and then writes passed probe 7, so it cannot fail"; fi
echo "control 10: a demo-settings that looks and then writes is found"
# ---- the new form (#711): the person's commands run through `nix shell` of the package `demo`, so nix builds the PATH itself, with no setup script and no hook
# The form is the one of AGENTS.md: --ignore-env, --keep-env-var HOME, --keep-env-var TERM, the reference of the repository, #demo; here on the checked-out tree.
# Probes: 8 the PATH, the environment and the programs (per-command), 9 the blueprint (by content hash and by a command whose result depends on it), 10 the interactive entry.
# Each has a control that makes it fail; the controls on copies of the flake are in the order of the probes.
shell_form=(nix shell --quiet --no-write-lock-file --ignore-env --keep-env-var HOME --keep-env-var TERM)
caller_variable=DEMO_CALLER_VARIABLE
# new_form_probe REFERENCE [NIX-SHELL-FLAGS...]: enter the new form from a caller PATH with the marker and a caller variable; prints what the entry found, empty when it passed
new_form_probe() {
  local reference=$1 rc=0
  shift
  PATH="$marker_dir:$PATH" DEMO_CALLER_VARIABLE=1 "${shell_form[@]}" "$@" "$reference" --command bash -c '
    set -eu
    count=$1; version=$2; shift 2
    n=0
    IFS=:
    for d in $PATH; do for f in "$d"/*; do [ -e "$f" ] && n=$((n + 1)); done; done
    unset IFS
    [ "$n" -eq "$count" ] || { echo "the PATH holds $n executables, not the $count of the package: $PATH" >&2; exit 1; }
    for x in "$@"; do command -v "$x" > /dev/null || { echo "missing $x" >&2; exit 1; }; done
    if command -v demo-marker-executable > /dev/null; then echo "an executable of the caller is visible" >&2; exit 1; fi
    if [ -n "${DEMO_CALLER_VARIABLE+x}" ]; then echo "a variable of the caller is visible" >&2; exit 1; fi
    for name in $(compgen -e); do
      case $name in HOME|TERM|PATH|PWD|OLDPWD|SHLVL|_) ;; *) echo "the variable $name crossed into the form" >&2; exit 1 ;; esac
    done
    ckeri --help > /dev/null
    singular --help > /dev/null
    [ "$(kli version)" = "$version" ] || { echo "kli version printed: $(kli version)" >&2; exit 1; }
  ' bash "$count" "$keripy_version" "${executables[@]}" 2>"$work/form.stderr" || rc=$?
  grep -v '^warning:' "$work/form.stderr" >"$work/form.filtered" || true
  if [ "$rc" -ne 0 ] || [ -s "$work/form.filtered" ]; then
    echo "exit $rc: $(cat "$work/form.filtered")"
  fi
}
# a copy of the tree with the flake of the working tree, to be changed by one control
control_copy() { # control_copy NAME
  cp -r "$work/copy" "$work/$1"
  cp "$repo/offchain/flake.nix" "$work/$1/offchain/flake.nix"
}
# changed_copy NAME SED-EXPRESSION DESCRIPTION: the copy whose flake has the change, and the proof that the change applied
changed_copy() {
  control_copy "$1"
  sed -i "$2" "$work/$1/offchain/flake.nix"
  if [[ $(<"$repo/offchain/flake.nix") == "$(<"$work/$1/offchain/flake.nix")" ]]; then die "control: the copy $1 was not changed ($3)"; fi
}
failure=$(new_form_probe "git+file://$repo?dir=offchain#demo")
[ -z "$failure" ] || die "probe 8: the new form failed: $failure"
echo "probe 8: nix shell of the package holds $count executables and nothing of the caller's (no marker, no caller variable, only HOME and TERM crossed), ckeri and singular answer, kli prints $keripy_version, nothing on standard error"
# control 11: without --ignore-env the caller's marker and variable are visible, so the probe fails
rc=0
failure=$(PATH="$marker_dir:$PATH" DEMO_CALLER_VARIABLE=1 nix shell --quiet --no-write-lock-file "git+file://$repo?dir=offchain#demo" --command bash -c 'command -v demo-marker-executable > /dev/null && [ -n "${DEMO_CALLER_VARIABLE+x}" ] && echo both-visible' 2>/dev/null) || rc=$?
[ "$failure" = both-visible ] || die "control: the entry without --ignore-env did not show the caller's marker and variable ('$failure', exit $rc), so probe 8 cannot fail on them"
echo "control 11: without --ignore-env the caller's marker and variable are visible"
# control 12: a package without one of its executables, and a package with one more, fail the probe
changed_copy copy12 '/ln -s \${demoSettings} \$out\/bin\/demo-settings$/d' "the demo-settings link"
failure=$(new_form_probe "path:$work/copy12?dir=offchain#demo")
[ -n "$failure" ] || die "control: a package without demo-settings passed probe 8, so it cannot fail"
echo "control 12: a package without demo-settings fails probe 8 ($failure)"
changed_copy copy12b 's|^\( *\)ln -s \${pkgs.coreutils}/bin/rm \$out/bin/rm$|&\n\1ln -s ${pkgs.coreutils}/bin/wc $out/bin/wc|' "an extra link"
failure=$(new_form_probe "path:$work/copy12b?dir=offchain#demo")
[ -n "$failure" ] || die "control: a package with one more executable passed probe 8, so the count cannot fail"
echo "control 12b: a package with one more executable fails probe 8 ($failure)"
# no hook to skip: the package of a copy without postHook and shellHook (the devShell's only hooks) gives the same result, and the package derivation holds none
changed_copy copy13 '/demo-hook-begin/,/demo-hook-end/d; /^ *postHook = "export PATH=/d' "the hooks"
failure=$(new_form_probe "path:$work/copy13?dir=offchain#demo")
[ -z "$failure" ] || die "probe 8: without postHook and shellHook the new form failed, so it depends on a hook: $failure"
echo "probe 8b: with the postHook and shellHook of the devShell removed the new form gives the same result"
# probe 8c: with a socket on standard input. A call made by an agent tool or a remote shell has one, and the bash of nixpkgs then takes the call for one of rshd or sshd and reads
# /etc/bashrc, which sets the login PATH: the cause of the "ckeri: command not found" of the demo shell, in the nix develop shell and in this form alike. The package's bash is started with
# --norc, which keeps it from doing so. The socket is made by perl (a tool of the check).
cat >"$work/socket-stdin.pl" <<'PERL'
use Socket;
socketpair(my $a, my $b, AF_UNIX, SOCK_STREAM, 0) or die "socketpair: $!";
open(STDIN, "<&", $b) or die "stdin: $!";
exec @ARGV or die "exec: $!";
PERL
socket_path() { # socket_path FLAKE-REFERENCE nix-shell|nix-develop: the PATH a `bash -c` finds inside the entry when standard input is a socket
  if [ "$2" = nix-develop ]; then
    perl "$work/socket-stdin.pl" nix develop --quiet --no-write-lock-file --ignore-environment --keep HOME --keep TERM "$1" --command bash -c 'printf "%s" "$PATH"' 2>/dev/null
  else
    perl "$work/socket-stdin.pl" "${shell_form[@]}" "$1" --command bash -c 'printf "%s" "$PATH"' 2>/dev/null
  fi
}
for kind in nix-shell nix-develop; do
  seen=$(socket_path "git+file://$repo?dir=offchain#demo" "$kind")
  [[ $seen == /nix/store/*-ckeri-demo-bin/bin ]] || die "probe 8c: with a socket on standard input the PATH inside the $kind entry is '$seen', not the package's"
done
echo "probe 8c: with a socket on standard input the PATH inside the nix shell entry and the nix develop entry is the package's"
# control 18: a package whose bash is the plain one of nixpkgs has the login PATH instead
changed_copy copy18 's|ln -s \${demoBash}/bin/bash \$out/bin/bash|ln -s ${pkgs.bashInteractive}/bin/bash $out/bin/bash|' "the bash of the package"
seen=$(socket_path "path:$work/copy18?dir=offchain#demo" nix-shell)
[[ $seen != /nix/store/*-ckeri-demo-bin/bin ]] || die "control: a package with the plain bash had the package's PATH with a socket on standard input ('$seen'), so probe 8c cannot fail"
echo "control 18: a package with the plain bash of nixpkgs has this PATH with a socket on standard input: ${seen:0:80}"

# ---- probe 9: the blueprint a ckeri command without --blueprint uses is the current build's
# by content hash: the default the package's ckeri names, read from inside the form with cat, hashed here; by behaviour: a registry deploy line that reaches the blueprint is refused on the
# another blueprint's file ("not found in production blueprint") and goes on to the provider on the current build's (here an unreachable one: "node-unavailable").
deploy_line=(registry deploy --wallet-address addr_test1vp5d9e7k0xrqdeupuw6qsu9zmn28jvsez7j9elk8kfau8jsyw83gm --bundle "$work/deploy.bundle" --koios-url http://127.0.0.1:1 --network-magic 1 --registration-cost 1000000 --minimum-tip 1500000 --process-time 360000 --booking-width 210000 --max-equivocators 1)
form_default_blueprint() { # form_default_blueprint REFERENCE: the file the package's ckeri names as its default blueprint, empty when it names none
  "${shell_form[@]}" "$1" --command bash -c 'cat "$(command -v ckeri)"' 2>/dev/null | sed -n 's|.*CKERI_BLUEPRINT:-\(/[^}"]*\)}.*|\1|p' | head -n 1
}
form_outcome() { # form_outcome REFERENCE [ckeri-argument...]: the outcome the deploy line reaches inside the form (the receipt's own, not one nested in its session evidence), then ":" and the reason's first words
  local reference=$1
  shift
  "${shell_form[@]}" "$reference" --command ckeri "${deploy_line[@]}" "$@" 2>/dev/null | sed -n 's/^    "outcome": "\(.*\)",$/\1/p; s/^ *"reason": "\(scripts-refused: booking-attestation[^"]*\)".*$/ \1/p' | tr -d '\n' || true
}
named=$(form_default_blueprint "git+file://$repo?dir=offchain#demo")
[ -f "$named" ] || die "probe 9: the default blueprint the package's ckeri names is '$named', not a file"
got=$(sha256sum <"$named" | cut -d' ' -f1)
[ "$got" = "$want" ] || die "probe 9: the package's ckeri names a blueprint of hash $got, the current build's is $want"
echo "probe 9: the package's ckeri names the current build's blueprint (sha256 $got)"
outcome=$(form_outcome "git+file://$repo?dir=offchain#demo")
[ "$outcome" = node-unavailable ] || die "probe 9: the deploy line without --blueprint reached '$outcome', expected node-unavailable (the current build's blueprint, provider unreachable)"
echo "probe 9b: a deploy line without --blueprint inside the form is read against the current build's blueprint (reaches the provider: $outcome)"
# the person's explicit settings keep working: --blueprint, and CKERI_BLUEPRINT set inside the form
# another blueprint: the current build's without the booking attestation validators, which ckeri refuses by name
deployed=$work/other-blueprint.json
perl -MJSON::PP -0777 -e 'my $blueprint = decode_json(<STDIN>); @{$blueprint->{validators}} = grep { index($_->{title}, "booking_attestation.") != 0 } @{$blueprint->{validators}}; print JSON::PP->new->utf8->canonical->encode($blueprint)' <"$current" >"$deployed"
[ "$(sha256sum <"$deployed" | cut -d' ' -f1)" != "$want" ] || die "control: the blueprint without the booking attestation validators has the current build's hash"
outcome=$(form_outcome "git+file://$repo?dir=offchain#demo" --blueprint "$deployed")
case $outcome in *"not found in production blueprint"*) ;; *) die "probe 9: --blueprint of another blueprint was not honoured inside the form ('$outcome')" ;; esac
outcome=$("${shell_form[@]}" "git+file://$repo?dir=offchain#demo" --command bash -c 'export CKERI_BLUEPRINT="$1"; shift; ckeri "$@"' bash "$deployed" "${deploy_line[@]}" 2>/dev/null | sed -n 's/^ *"reason": "\(.*\)",\{0,1\}$/\1/p' | head -n 1 || true)
case $outcome in *"not found in production blueprint"*) ;; *) die "probe 9: CKERI_BLUEPRINT set inside the form was not honoured ('$outcome')" ;; esac
echo "probe 9c: --blueprint and CKERI_BLUEPRINT given by the person still win over the default"
# control 13: a package whose default is another blueprint's file fails both halves of the probe
changed_copy copy14 "s|CKERI_BLUEPRINT:-[$][{]keriBlueprintPath[}]|CKERI_BLUEPRINT:-$deployed|" "the default blueprint of the packaged ckeri"
other=$(form_default_blueprint "path:$work/copy14?dir=offchain#demo")
[ -f "$other" ] && [ "$(sha256sum <"$other" | cut -d' ' -f1)" != "$want" ] || die "control: a package that names another blueprint has the current build's hash ('$other'), so probe 9 cannot fail"
outcome=$(form_outcome "path:$work/copy14?dir=offchain#demo")
case $outcome in *"not found in production blueprint"*) ;; *) die "control: a package that names another blueprint did not reach the refusal of that blueprint ('$outcome'), so probe 9b cannot fail" ;; esac
echo "control 13: a package that names another blueprint differs by hash and is refused ('$outcome')"

# ---- probe 9d: the chain the package's devnet starts at protocol version 11, as the page starts it, has epochs of 900 slots, long enough for the deploy; the same devnet without the flag does not,
# so the reading can tell them apart
devnet_epoch() { # devnet_epoch DIR [FLAG...]: the epoch length in slots that the network time of a chain started by the package's devnet names, empty when it did not come up
  local dir=$1 pid tries folder
  shift
  mkdir -p "$dir"
  setsid "${shell_form[@]}" "git+file://$repo?dir=offchain#demo" --command devnet "$@" --evidence-dir "$dir/evidence" >"$dir/line" 2>"$dir/said" &
  pid=$!
  for ((tries = 0; tries < 600; tries++)); do
    ! grep -q networkTimeDirectory "$dir/line" || break
    kill -0 "$pid" 2>/dev/null || break
    sleep 1
  done
  folder=$(sed -n 's/.*"networkTimeDirectory":[[:space:]]*"\([^"]*\)".*/\1/p' "$dir/line" | head -n 1)
  [ -z "$folder" ] || sed -n 's/.*"epochLength":[[:space:]]*\([0-9]*\).*/\1/p' "$folder/shelley-genesis.json" | head -n 1
  # the chain and its node are one process group
  kill -TERM -- "-$pid" 2>/dev/null || true
  sleep 3
  kill -KILL -- "-$pid" 2>/dev/null || true
  wait "$pid" 2>/dev/null || true
}
epoch=$(devnet_epoch "$work/devnet-11" --protocol-version 11)
[ "$epoch" = 900 ] || die "probe 9d: the package's devnet at protocol version 11 has epochs of '$epoch' slots, not 900: $(cat "$work/devnet-11/said")"
echo "probe 9d: the package's devnet at protocol version 11 has epochs of 900 slots"
epoch=$(devnet_epoch "$work/devnet-10")
{ [ -n "$epoch" ] && [ "$epoch" != 900 ]; } || die "control: the package's devnet without --protocol-version 11 has epochs of '$epoch' slots, so probe 9d cannot tell one chain from another"

# ---- probe 10: the interactive form: `nix shell ... --command bash --noprofile --norc`
# The person's ~/.bashrc is not read (--norc); the bash is the one with line editing. The fixture HOME's .bashrc prepends and appends the marker directory; the measurement is run at the first prompt
# through PROMPT_COMMAND, which this harness (not the form) lets through with one more --keep-env-var, because a terminal discards input typed before the shell starts.
interactive_measure=$work/measure-interactive.sh
cat >"$interactive_measure" <<EOS
$(measure_command "$work/result-interactive" | sed '$d')
if [[ \$- == *i* ]] && bind -P > /dev/null 2>&1; then edit=edit; else edit=noedit; fi
echo "\$n \$found \$edit" > "$work/result-interactive"
exit
EOS
printf 'export PATH="%s:$PATH:%s"\n' "$marker_dir" "$marker_dir" >"$fixture_home/.bashrc"
interactive_entry() { # interactive_entry REFERENCE BASH-ARGUMENTS: the measurement of one interactive entry, the transcript beside it; fails when there is no measurement
  local reference=$1 session=$work/session-interactive.log status=0
  shift
  rm -f "$work/result-interactive"
  HOME="$fixture_home" SHELL="$(command -v bash)" TERM=dumb PROMPT_COMMAND=". '$interactive_measure'" script -qec "nix shell --quiet --no-write-lock-file --ignore-env --keep-env-var HOME --keep-env-var TERM --keep-env-var PROMPT_COMMAND '$reference' --command bash $*" /dev/null >"$session" 2>&1 </dev/null || status=$?
  [ -s "$work/result-interactive" ] || die "probe 10: the interactive session made no measurement (script exited $status); its transcript: $(cat "$session")"
  cat "$work/result-interactive"
}
measured=$(interactive_entry "git+file://$repo?dir=offchain#demo" --noprofile --norc)
[ "$measured" = "$count absent edit" ] || die "probe 10: the interactive entry measured '$measured', expected '$count absent edit' (executables on the PATH, the caller's marker, line editing); transcript: $(cat "$work/session-interactive.log")"
printed=$(tr -d '\r' <"$work/session-interactive.log" | grep -v '^warning:' || true)
[ -z "$printed" ] || die "probe 10: the interactive entry printed '$printed'"
echo "probe 10: the interactive entry has $count executables, no marker, line editing, and prints nothing, with a startup file that adds the marker directory"
# probe 10b: the package's bash reads no startup file whatever its arguments are: a bare `bash` command (the form without --noprofile --norc) does not read the person's .bashrc either
measured=$(interactive_entry "git+file://$repo?dir=offchain#demo")
[ "$measured" = "$count absent edit" ] || die "probe 10b: the interactive entry with a bare bash measured '$measured', expected '$count absent edit'; transcript: $(cat "$work/session-interactive.log")"
echo "probe 10b: a bare bash command of the package reads no startup file either: $count executables, no marker, line editing"
# control 15: the fixture startup file bites. On the package with the plain bash of nixpkgs (the copy of control 18) the bare bash command reads it and the marker is found
measured=$(interactive_entry "path:$work/copy18?dir=offchain#demo")
case $measured in *" found "*) ;; *) die "control: the plain bash without --norc did not read the fixture startup file ('$measured'), so probe 10 cannot fail on the marker" ;; esac
echo "control 15: with the plain bash and without --noprofile --norc the startup file is read and the marker is found ('$measured')"
# control 16: a package whose bash has no line editing fails the probe
changed_copy copy16 's|ln -s \${demoBash}/bin/bash \$out/bin/bash|ln -s ${pkgs.bashNonInteractive}/bin/bash $out/bin/bash|' "the bash of the package"
measured=$(interactive_entry "path:$work/copy16?dir=offchain#demo" --noprofile --norc)
[ "$measured" = "$count absent noedit" ] || die "control: a package with a bash without line editing measured '$measured', so probe 10 cannot fail on line editing"
echo "control 16: a package whose bash has no line editing measures '$measured'"
# control 17: the guard of the copies above can fire: an edit that changes nothing stops the check
if (changed_copy copy17 's/this text is not in the flake//' "a no-op edit") >/dev/null 2>&1; then die "control: an edit that changed nothing was not refused, so the copies above are not known to differ from the tree"; fi
echo "control 17: an edit that changes nothing is refused"
# ---- probe 11: no document gives an entry of the new form without --command (nix would then run the caller's $SHELL, which reads the person's startup files)
entries_without_command() { # entries_without_command FILE...: the entries (each up to the next backtick or the end of its line) that give a `nix shell --ignore-env` entry with no --command
  grep -ohE 'nix shell --ignore-env[^`]*' "$@" | grep -v -- '--command' || true
}
documents=("$repo/AGENTS.md" "$repo/skills/ckeri/SKILL.md" "$repo/skills/ckeri/references/demo-452.md")
given=$(grep -ohE 'nix shell --ignore-env[^`]*' "${documents[@]}" | wc -l)
[ "$given" -gt 0 ] || die "probe 11: no document gives an entry of the new form, so the probe would pass on nothing"
bare=$(entries_without_command "${documents[@]}")
[ -z "$bare" ] || die "probe 11: a document gives an entry of the new form without --command: $bare"
echo "probe 11: the $given entries of the new form in the documents all name --command"
# control 19: a line without --command is found
printf 'enter with `nix shell --ignore-env --keep-env-var HOME github:x/y#demo` and type\n' >"$work/bare-entry.md"
[ -n "$(entries_without_command "$work/bare-entry.md")" ] || die "control: an entry without --command was not found, so probe 11 cannot fail"
echo "control 19: an entry of the new form without --command is found"
