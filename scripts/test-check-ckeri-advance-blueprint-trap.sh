#!/usr/bin/env bash
# Runs the real scripts/check-ckeri-advance-blueprint.sh against stand-in programs and shows that its trap leaves no
# workspace and no provider behind after a failure of the producer and after an interruption (INT, TERM, HUP, each sent to
# the whole process group, as a terminal or a CI cancellation does), at the producer and, later, while the installed
# command runs; and that its assertions can fail: it passes against a faithful stand-in of the installed command and fails, naming the case, against
# one that submits after a refusal, refuses without saying why, refuses the matching invocation, or reads the provider before the reader refuses.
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

# the stand-ins: the producer in the mode STUB_MODE says, and an installed command that waits (or, in the behaviour scenarios, behaves as the mode file beside it says)
cat >"$stand/deployment-tests" <<'EOF'
#!/usr/bin/env bash
touch "${STUB_PRODUCER_MARK:-/dev/null}"
# the producer: STUB_MODE=fail writes part of its output and fails; hang writes part and waits; ok writes the files of both registries
if [[ -e "$KERI_ATTESTED_REGISTRY_DUMP" ]]; then echo "refused: $KERI_ATTESTED_REGISTRY_DUMP already exists; nothing was written" >&2; exit 1; fi
mkdir -m 700 "$KERI_ATTESTED_REGISTRY_DUMP"
case "$STUB_MODE" in
  fail) echo partial >"$KERI_ATTESTED_REGISTRY_DUMP/state-token.txt"; echo "failed at write (injected)" >&2; exit 1 ;;
  hang) echo partial >"$KERI_ATTESTED_REGISTRY_DUMP/state-token.txt"; touch "$STUB_MARK"; exec sleep 300 ;;
  ok)
    mkdir -m 700 "$KERI_DEPLOYED_REGISTRY_DUMP"
    for pair in "$KERI_ATTESTED_REGISTRY_DUMP aa.bb" "$KERI_DEPLOYED_REGISTRY_DUMP cc.dd"; do
      set -- $pair
      echo '{"asset_info":[{"x":1}],"tx_info":[{}],"tx_cbor":[{}]}' >"$1/answers.json"
      echo "$2" >"$1/state-token.txt"; echo '{}' >"$1/payment.skey"; echo addr_test1stand >"$1/funding-address.txt"
    done ;;
esac
EOF
cat >"$stand/ckeri" <<'EOF'
#!/usr/bin/env bash
# no mode file: the command waits (the interruption scenarios). With one: it behaves as an installed command does, or as a broken one (a mutant).
mode="$(cat "$(dirname "$0")/mode" 2>/dev/null || true)"
if [[ -z "$mode" ]]; then touch "$(dirname "$0")/ckeri-started"; exec sleep 300; fi
blueprint= url= token=
while [[ $# -gt 0 ]]; do
  case "$1" in --blueprint) blueprint="$2"; shift ;; --koios-url) url="$2"; shift ;; --state-token) token="$2"; shift ;; esac
  shift
done
say() { reason="$*"; }
nothing() { :; }
# a refusal of the command is the receipt on standard output, with the status of its class (10 for a client refusal)
receipt() { printf '{"command":"registry advance","outcome":"client-refusal","reason":"%s","spend":"nothing was submitted; nothing was spent"}\n' "$reason"; }
post() { curl -s -X POST "$url/$1" -d '{}'; }
refuse() { # exit-status words
  local status="$1"; shift
  if [[ "$mode" == silent ]]; then echo "ckeri: advance: something went wrong" >&2; exit "$status"; fi
  say "$*"; nothing; receipt
  if [[ "$mode" == submits ]]; then post submittx >/dev/null; fi
  exit "$status"
}
[[ "$mode" != reads-first ]] || post asset_info >/dev/null
[[ -n "$blueprint" ]] || { echo "ckeri: missing --blueprint" >&2; exit 2; }
[[ "$token" =~ ^[0-9a-f]+\.[0-9a-f]+$ ]] || { echo "ckeri: --state-token a state token is POLICY.NAME" >&2; exit 2; }
[[ -r "$blueprint" ]] || refuse 10 "blueprint-unreadable: $blueprint"
body="$(cat "$blueprint")"
[[ "$body" == blueprint || "$body" == "{}" ]] || refuse 10 "blueprint-invalid: not a blueprint"
minted="$(post asset_info)"
[[ "$minted" != "[]" ]] || refuse 10 "advance: registry-unresolved: the chain holds no mint record of the state token"
post tx_info >/dev/null; post tx_cbor >/dev/null
registry=deployed; [[ "$token" == aa.bb ]] && registry=attested
generation=deployed; [[ "$body" == blueprint ]] && generation=attested
if [[ "$mode" == accepts-mismatch ]]; then :
elif [[ "$registry" != "$generation" || "$mode" == refuses-matching ]]; then
  refuse 10 "advance: registry-predates-attestation: the blueprint given with --blueprint derives state policy aa while the token's state policy is bb"
fi
post utxo_info >/dev/null
printf '{"command":"registry advance","outcome":"node-unavailable","reason":"the provider could not be read","spend":"nothing was submitted; nothing was spent"}\n'
exit 12
EOF
chmod +x "$stand/deployment-tests" "$stand/ckeri"
echo blueprint >"$stand/blueprint.json"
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
    bash "$script" "$stand/ckeri" "$stand/blueprint.json" "$stand/deployment-tests" >"$out" 2>&1 &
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
      bash "$script" "$stand/ckeri" "$stand/blueprint.json" "$stand/deployment-tests" >"$out" 2>&1 ) || code=$?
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
    bash "$script" "$stand/ckeri" "$stand/blueprint.json" "$stand/deployment-tests" >"$out" 2>&1 &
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
# the behaviour of the check itself: it passes against a command that behaves as the installed one does (the control), and it FAILS, naming the case, against a command
# that submits after a refusal, that refuses without saying by name why, that refuses the matching invocation, or that reads the provider before the reader has refused
behaviour() { # name mode expected-exit expected-output
  local name="$1" mode="$2" want="$3" text="$4" out="$stand/$1.out" code=0
  echo "$mode" >"$stand/mode"
  ( cd "$stand/work" && STUB_MODE=ok bash "$script" "$stand/ckeri" "$stand/blueprint.json" "$stand/deployment-tests" >"$out" 2>&1 ) || code=$?
  rm -f "$stand/mode"
  echo "scenario $name: exit $code"
  [[ "$code" -eq "$want" ]] || fail "$name: exit $code, expected $want"
  grep -q -- "$text" "$out" || { fail "$name: the output does not say '$text'"; sed 's/^/    output: /' "$out" | tail -12; }
}
behaviour control-faithful-command faithful 0 "check-ckeri-advance-blueprint: ok"
behaviour mutant-submits-after-refusal submits 1 "request(s) to the submission endpoint"
behaviour mutant-refuses-without-saying-why silent 1 "the diagnostic does not say"
behaviour mutant-refuses-the-matching-invocation refuses-matching 1 "refused as a deployment mismatch though the inputs match"
behaviour mutant-reads-before-the-reader-refuses reads-first 1 "the provider was reached"
# the refusal removed: the command accepts a registry of another generation and goes on to read its references, submitting nothing; the check must name both mismatch cases
behaviour mutant-accepts-a-mismatched-generation accepts-mismatch 1 "FAIL: deployed-blueprint-flag"
behaviour mutant-accepts-a-mismatched-generation-other-registry accepts-mismatch 1 "FAIL: other-generation-registry"
if [[ "$failures" -ne 0 ]]; then echo "test-check-ckeri-advance-blueprint-trap: $failures failure(s)"; exit 1; fi
echo "test-check-ckeri-advance-blueprint-trap: ok"
