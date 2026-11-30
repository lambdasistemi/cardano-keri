#!/usr/bin/env bash
# Runs the real scripts/check-ckeri-advance-blueprint.sh against stand-in programs and shows that its trap leaves no
# workspace and no provider behind after a failure of the producer and after an interruption (INT, TERM, HUP, each sent to
# the whole process group, as a terminal or a CI cancellation does), at the producer and, later, while the installed
# command runs.
#
# usage: test-check-ckeri-advance-blueprint-trap.sh        (from the root of the checkout; needs nix, perl and bash)
set -uo pipefail
worktree="$(pwd -P)"
script="${SCRIPT:-$worktree/scripts/check-ckeri-advance-blueprint.sh}"
[[ -f "$script" ]] || { echo "run from the root of the checkout" >&2; exit 2; }
stand="$(mktemp -d)"
# every scenario runs with a temporary directory of its own inside the stand, never the real one: a mutant of the script that clears its
# temporary directory must not be able to reach anything outside the stand
mkdir "$stand/tmp"; export TMPDIR="$stand/tmp"
trap '[[ -n "${KEEP:-}" ]] || rm -rf "$stand"' EXIT
failures=0
fail() { echo "FAIL: $*"; failures=$((failures + 1)); }

# the stand-ins: the producer in the mode STUB_MODE says, and an installed command that waits
cat >"$stand/deployment-tests" <<'EOF'
#!/usr/bin/env bash
touch "${STUB_PRODUCER_MARK:-/dev/null}"
# the producer: STUB_MODE=fail writes part of its output and fails; hang writes part and waits; ok writes the four files
dest="$KERI_ATTESTED_REGISTRY_DUMP"
if [[ -e "$dest" ]]; then echo "refused: $dest already exists; nothing was written" >&2; exit 1; fi
mkdir -m 700 "$dest"
case "$STUB_MODE" in
  fail) echo partial >"$dest/release-identity.json"; echo "failed at write (injected)" >&2; exit 1 ;;
  hang) echo partial >"$dest/release-identity.json"; touch "$STUB_MARK"; exec sleep 300 ;;
  ok)
    echo '{"fact_policy":{"script_hash":"0a"},"change_policy":{"script_hash":"0b"}}' >"$dest/reference-outputs.json"
    echo '{}' >"$dest/release-identity.json"; echo '{}' >"$dest/payment.skey"; echo addr_test1stand >"$dest/funding-address.txt" ;;
esac
EOF
cat >"$stand/ckeri" <<'EOF'
#!/usr/bin/env bash
touch "$(dirname "$0")/ckeri-started"; exec sleep 300
EOF
chmod +x "$stand/deployment-tests" "$stand/ckeri"
echo blueprint >"$stand/blueprint.json"; mkdir "$stand/deployed"; echo '{}' >"$stand/deployed/release-identity.json"; echo '{}' >"$stand/deployed/reference-outputs.json"
mkdir -p "$stand/work/offchain/deployment-test/fixtures" "$stand/work/offchain/deployed-generation" "$stand/work/scripts"
cp "$worktree/offchain/deployment-test/fixtures/kli-export-2-of-5-rotation.cesr" "$stand/work/offchain/deployment-test/fixtures/"
echo '{}' >"$stand/work/offchain/deployed-generation/plutus.json"

# one scenario: the mode of the producer, the signal (none: let it run), whether to wait for the installed command
scenario() { # name mode signal
  local name="$1" mode="$2" signal="$3" out="$stand/$1.out" mark="$stand/$1.mark" pid code=0
  # the installed command runs under env -i: it says it started by a file beside itself
  [[ "$mode" == ok ]] && mark="$stand/ckeri-started"
  rm -f "$mark"
  # the script is started by perl as the leader of a process group of its own, so that the signal can go to the group
  cd "$stand/work" || return
  STUB_MODE="$mode" STUB_MARK="$mark" \
    perl -e '$SIG{INT}="DEFAULT"; $SIG{QUIT}="DEFAULT"; setpgrp(0, 0); exec @ARGV' \
    bash "$script" "$stand/ckeri" "$stand/blueprint.json" "$stand/deployment-tests" "$stand/deployed" >"$out" 2>&1 &
  pid=$!
  cd "$worktree" || return
  if [[ "$signal" != none ]]; then
    for _ in $(seq 1 3000); do [[ -e "$mark" ]] && break; sleep 0.1; done
    [[ -e "$mark" ]] || { fail "$name: the stand-in never started"; sed "s/^/    output: /" "$out" | tail -15; kill -KILL -- "-$pid" 2>/dev/null; wait "$pid" 2>/dev/null; return; }
    sleep 1
    kill "-$signal" -- "-$pid" 2>/dev/null
  fi
  for _ in $(seq 1 300); do kill -0 "$pid" 2>/dev/null || break; sleep 0.1; done
  if kill -0 "$pid" 2>/dev/null; then fail "$name: the script did not end after the signal"; kill -KILL -- "-$pid" 2>/dev/null; fi
  wait "$pid"; code=$?
  local workspace port
  workspace="$(sed -n 's/^workspace: \([^ ]*\) .*/\1/p' "$out" | head -1)"
  port="$(sed -n 's/^provider: local recorder at http:\/\/127.0.0.1:\([0-9]*\)\/.*/\1/p' "$out" | head -1)"
  echo "scenario $name: exit $code, workspace ${workspace:-none printed}${port:+, provider port $port}"
  [[ -n "$workspace" ]] || fail "$name: no workspace announced"
  [[ -z "$workspace" || ! -e "$workspace" ]] || fail "$name: the workspace $workspace is still there"
  if [[ -n "$port" ]] && (exec 3<>"/dev/tcp/127.0.0.1/$port") 2>/dev/null; then fail "$name: the provider on port $port is still listening"; fi
  case "$signal" in
    INT) [[ "$code" -eq 130 ]] || fail "$name: exit $code, expected 130" ;;
    TERM) [[ "$code" -eq 143 ]] || fail "$name: exit $code, expected 143" ;;
    HUP) [[ "$code" -eq 129 ]] || fail "$name: exit $code, expected 129" ;;
    none) [[ "$code" -ne 0 ]] || fail "$name: the failure was not reported" ;;
  esac
}
[[ -n "${SKIP_FAIL:-}" ]] || scenario producer-fails fail none
for signal in ${SIGNALS:-INT TERM HUP}; do
  scenario "producer-interrupted-$signal" hang "$signal"
  scenario "command-interrupted-$signal" ok "$signal"
done
# the startup of the script: a workspace that cannot be had, and an interruption at each moment after one is made
startup_fails() {
  local out="$stand/acquire.out" code=0 producer="$stand/acquire.producer" before after
  rm -f "$producer"; before="$(ls -A "$stand/work" | sort | tr '\n' ' ')"
  ( cd "$stand/work" && TMPDIR="$stand/absent" STUB_PRODUCER_MARK="$producer" STUB_MODE=ok STUB_MARK="$stand/acquire.mark" \
      bash "$script" "$stand/ckeri" "$stand/blueprint.json" "$stand/deployment-tests" "$stand/deployed" >"$out" 2>&1 ) || code=$?
  after="$(ls -A "$stand/work" | sort | tr '\n' ' ')"
  echo "scenario workspace-acquisition-fails: exit $code"
  [[ "$code" -eq 1 ]] || fail "workspace-acquisition-fails: exit $code, expected 1"
  grep -q "cannot create a private workspace" "$out" || fail "workspace-acquisition-fails: the refusal is not reported"
  grep -q "^workspace:" "$out" && fail "workspace-acquisition-fails: a workspace was announced"
  [[ ! -e "$producer" ]] || fail "workspace-acquisition-fails: the producer was invoked"
  [[ "$before" == "$after" ]] || fail "workspace-acquisition-fails: the working directory changed"
  [[ ! -e /attested && ! -e /dump.txt ]] || fail "workspace-acquisition-fails: something was written at the root of the file system"
}
startup_fails
# what was in the temporary directory before is never touched: the workspace is made beside it, and only it is removed
preserved() { # name mode signal
  local name="$1" mode="$2" signal="$3" base="$stand/base-$1" out="$stand/$1.out" mark="$stand/$1.mark" pid code=0 listing
  mkdir -p "$base/keep-dir"; echo sentinel >"$base/keep-file"; echo sentinel >"$base/keep-dir/inner"; echo sentinel >"$base/ckeri-advance-check.preexisting"
  rm -f "$mark"
  cd "$stand/work" || return
  TMPDIR="$base" STUB_MODE="$mode" STUB_MARK="$mark" \
    perl -e '$SIG{INT}="DEFAULT"; setpgrp(0, 0); exec @ARGV' \
    bash "$script" "$stand/ckeri" "$stand/blueprint.json" "$stand/deployment-tests" "$stand/deployed" >"$out" 2>&1 &
  pid=$!
  cd "$worktree" || return
  if [[ "$signal" != none ]]; then
    for _ in $(seq 1 3000); do [[ -e "$mark" ]] && break; sleep 0.1; done
    sleep 1; kill "-$signal" -- "-$pid" 2>/dev/null
  fi
  for _ in $(seq 1 300); do kill -0 "$pid" 2>/dev/null || break; sleep 0.1; done
  if kill -0 "$pid" 2>/dev/null; then fail "$name: the script did not end"; kill -KILL -- "-$pid" 2>/dev/null; fi
  wait "$pid"; code=$?
  listing="$(ls -A "$base" | sort | tr '\n' ' ')"
  echo "scenario $name: exit $code, the temporary directory then holds: $listing"
  [[ "$listing" == "ckeri-advance-check.preexisting keep-dir keep-file " ]] || fail "$name: the temporary directory holds $listing"
  [[ "$(cat "$base/keep-file" "$base/keep-dir/inner" "$base/ckeri-advance-check.preexisting" | tr -d '\n')" == "sentinelsentinelsentinel" ]] || fail "$name: a sentinel was changed"
}
preserved preserved-after-failure fail none
preserved preserved-after-interruption hang TERM
if [[ "$failures" -ne 0 ]]; then echo "test-check-ckeri-advance-blueprint-trap: $failures failure(s)"; exit 1; fi
echo "test-check-ckeri-advance-blueprint-trap: ok"
