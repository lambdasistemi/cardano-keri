#!/usr/bin/env bash
# The documented explicit invocation of the registry advance command, run through the installed packaged ckeri.
#
# usage: check-ckeri-advance-blueprint.sh CKERI ATTESTED_BLUEPRINT DEPLOYMENT_TESTS DEPLOYED_FIXTURES
#   CKERI                the packaged ckeri (nix build .#ckeri: <out>/bin/ckeri)
#   ATTESTED_BLUEPRINT   the attested generation's blueprint of the SAME revision: the file the flake output
#                        plutus-blueprint is (nix build --no-link --print-out-paths .#plutus-blueprint)
#   DEPLOYMENT_TESTS     the packaged deployment-tests runner of the same revision (nix build .#deployment-tests)
#   DEPLOYED_FIXTURES    the directory holding release-identity.json and reference-outputs.json of a registry of the
#                        deployed generation (offchain/deployment-test/fixtures/registry-v1)
#
# Every invocation of ckeri runs under `env -i`: no CKERI_*, KERI_* or SINGULAR_* variable is inherited, so what decides
# the blueprint is the packaged wrapper's default and the --blueprint flag, and nothing else. The provider is a local
# HTTP recorder (the Koios base URL): a request it records means the command reached the provider; no request means the
# command stopped before it. Matching inputs must reach the recorder; every mismatched pairing must be refused by name,
# with exit status 1, before a single request.
#
# Workspace: this script makes a private workspace with mktemp -d (a fresh, unique directory under the temporary directory,
# announced on the first line it prints) and owns it. The producer of the registry files (the deployment-tests example named
# below) is given a destination inside it that does not exist, refuses one that does, creates its four files without
# replacing anything, and keeps no cleanup of its own: when it fails it reports the path it was writing and leaves what it
# wrote. The script removes the whole workspace, and stops its local provider, on success, on failure and on interruption
# (traps on EXIT, INT, TERM and HUP, installed for the path mktemp returned, as soon as it returned).
# Accepted residue: an interruption between mktemp returning and the traps being installed can leave one empty temporary
# directory behind. The helper is for a developer in their own checkout; do not point the producer at a directory that
# other processes use.
usage() {
  sed -n '2,/^set -uo pipefail/{/^set -uo pipefail/!s/^# \{0,1\}//p}' "$0"
}
if [[ "${1:-}" == "-h" || "${1:-}" == "--help" ]]; then usage; exit 0; fi
if [[ $# -ne 4 ]]; then usage >&2; exit 2; fi
set -uo pipefail

for tool in sed grep wc mktemp realpath sha256sum nix; do
  command -v "$tool" >/dev/null || { echo "check-ckeri-advance-blueprint: required tool missing: $tool" >&2; exit 127; }
done
ckeri="$(realpath -- "$1")"
attested="$(realpath -- "$2")"
deployment_tests="$(realpath -- "$3")"
deployed_fixtures="$(realpath -- "$4")"
worktree="$(pwd -P)"
# The workspace is a fresh, unique, private directory made by mktemp -d under the temporary directory: it cannot collide with
# an existing directory, and no name given by the user is ever a workspace. When it cannot be made the script stops here,
# before anything is written or the producer is invoked. The cleanup is installed for the path mktemp returned, immediately
# after it returned, and removes only that path.
workspace="$(mktemp -d)" || { echo "check-ckeri-advance-blueprint: cannot create a private workspace" >&2; exit 1; }
recorder_pid=
cleanup() {
  [[ -z "$recorder_pid" ]] || { kill "$recorder_pid" 2>/dev/null; wait "$recorder_pid" 2>/dev/null; }
  rm -rf -- "$workspace"
}
trap cleanup EXIT
trap 'exit 130' INT
trap 'exit 143' TERM
trap 'exit 129' HUP
printf 'workspace: %s (private to this script; removed on success, failure and interruption)\n' "$workspace"
nixpkgs=github:NixOS/nixpkgs/753cc8a3a87467296ddd1fa93f0cc3e81120ee46
failures=0
note() { printf '%s\n' "$*"; }
fail() { note "FAIL: $*"; failures=$((failures + 1)); }

# (the deployed-generation blueprint of the flag case is the committed file of the worktree this runs in)
note "binding: ckeri $ckeri sha256 $(sha256sum "$ckeri" | cut -c1-64)"
note "binding: attested blueprint $attested sha256 $(sha256sum "$attested" | cut -c1-64)"
note "binding: deployment-tests $deployment_tests"

# the registry of the attested generation, as the test world deploys it: the identity and the reference record, written by the
# producer into a new directory it creates itself (it refuses a destination that exists)
KERI_ATTESTED_REGISTRY_DUMP="$workspace/attested" "$deployment_tests" --match "the reference files of the attested registry" >"$workspace/dump.txt" 2>&1 \
  || { cat "$workspace/dump.txt"; fail "the attested registry files were not written"; exit 1; }
before="$(sha256sum "$workspace"/attested/* | sha256sum)"
if KERI_ATTESTED_REGISTRY_DUMP="$workspace/attested" "$deployment_tests" --match "the reference files of the attested registry" >"$workspace/redump.txt" 2>&1; then fail "the producer wrote into a destination that exists"; fi
grep -q "already exists; nothing was written" "$workspace/redump.txt" || fail "the producer did not refuse the existing destination by name"
[[ "$(sha256sum "$workspace"/attested/* | sha256sum)" == "$before" ]] || fail "the existing destination was changed"
for f in release-identity.json reference-outputs.json; do
  [[ -s "$workspace/attested/$f" ]] || { fail "no $f written"; exit 1; }
  note "input: attested/$f sha256 $(sha256sum "$workspace/attested/$f" | cut -c1-64)"
  note "input: deployed/$f sha256 $(sha256sum "$deployed_fixtures/$f" | cut -c1-64)"
done
funding="$(cat "$workspace/attested/funding-address.txt")"
cp "$worktree/offchain/deployment-test/fixtures/kli-export-2-of-5-rotation.cesr" "$workspace/rotation.cesr"
note "input: rotation export sha256 $(sha256sum "$workspace/rotation.cesr" | cut -c1-64)"

# the local provider: records one line per request it receives, answers 503
cat >"$workspace/recorder.mjs" <<'EOF'
import { createServer } from 'node:http';
import { appendFileSync, writeFileSync } from 'node:fs';
const [log, portFile] = process.argv.slice(2);
writeFileSync(log, '');
createServer((req, res) => { appendFileSync(log, `${req.method} ${req.url}\n`); res.statusCode = 503; res.end('{}'); })
  .listen(0, '127.0.0.1', function () { writeFileSync(portFile, String(this.address().port)); });
EOF
cat >"$workspace/tamper.mjs" <<'EOF'
import { readFileSync, writeFileSync } from 'node:fs';
const [from, to, field] = process.argv.slice(2);
const record = JSON.parse(readFileSync(from, 'utf8'));
const hash = record[field].script_hash;
record[field].script_hash = (hash[0] === '0' ? '1' : '0') + hash.slice(1);
writeFileSync(to, JSON.stringify(record));
EOF
nix shell "$nixpkgs#nodejs" --command node "$workspace/recorder.mjs" "$workspace/requests.log" "$workspace/port" &
recorder_pid=$!
for _ in $(seq 1 100); do [[ -s "$workspace/port" ]] && break; sleep 0.1; done
[[ -s "$workspace/port" ]] || { fail "the local provider did not start"; exit 1; }
koios="http://127.0.0.1:$(cat "$workspace/port")/api/v1"
note "provider: local recorder at $koios"
node_run() { nix shell "$nixpkgs#nodejs" --command node "$@"; }
node_run "$workspace/tamper.mjs" "$workspace/attested/reference-outputs.json" "$workspace/other-fact.json" fact_policy
node_run "$workspace/tamper.mjs" "$workspace/attested/reference-outputs.json" "$workspace/other-change.json" change_policy

# One invocation, the way a clean caller makes it: no inherited variable; the blueprint only as the flag says.
run_advance() { # name expected-exit expect-requests(yes|no) expected-text blueprint-args... -- identity record
  local name="$1" expected_exit="$2" requests="$3" expected_text="$4"; shift 4
  local blueprint_args=() ; while [[ "$1" != "--" ]]; do blueprint_args+=("$1"); shift; done; shift
  local identity="$1" record="$2" before after code
  before="$(wc -l <"$workspace/requests.log")"
  env -i PATH="$PATH" HOME="$workspace" "$ckeri" registry advance "${blueprint_args[@]}" \
    --koios-url "$koios" --funding-address "$funding" \
    --signing-key-file "$workspace/attested/payment.skey" --release-identity "$identity" --reference-record "$record" \
    --aid DNmP1q8ECaTXNrE7ldaA-DSrwHo-s1ZIJDC_hXV7ecn1 --rotation-export "$workspace/rotation.cesr" \
    --timeout-seconds 5 >"$workspace/$name.out" 2>"$workspace/$name.err"
  code=$?
  sleep 0.3
  after="$(wc -l <"$workspace/requests.log")"
  note "case $name: exit $code, requests $((after - before))"
  sed 's/^/    stderr: /' "$workspace/$name.err" | head -8
  [[ "$code" == "$expected_exit" ]] || fail "$name: exit $code, expected $expected_exit"
  if [[ "$requests" == yes ]]; then
    [[ "$((after - before))" -gt 0 ]] || fail "$name: the provider was not reached"
    grep -q "deployment-refused" "$workspace/$name.err" && fail "$name: refused as a deployment mismatch though the inputs match"
  else
    [[ "$((after - before))" -eq 0 ]] || fail "$name: the provider was reached ($((after - before)) requests) though the inputs do not match"
    grep -q -- "$expected_text" "$workspace/$name.err" || fail "$name: the diagnostic does not say '$expected_text'"
  fi
}

A="$workspace/attested"
# the documented invocation: the attested blueprint named explicitly; matching identity and record
run_advance matching-explicit 1 yes "" --blueprint "$attested" -- "$A/release-identity.json" "$A/reference-outputs.json"
# mismatches, each refused by name before the provider
run_advance packaged-default-blueprint 1 no "checkpoint-validator" -- "$A/release-identity.json" "$A/reference-outputs.json"
run_advance deployed-blueprint-flag 1 no "--blueprint" --blueprint "$worktree/offchain/deployed-generation/plutus.json" -- "$A/release-identity.json" "$A/reference-outputs.json"
run_advance deployed-registry-files 1 no "registry-predates-attestation" --blueprint "$attested" -- "$deployed_fixtures/release-identity.json" "$deployed_fixtures/reference-outputs.json"
run_advance other-fact-policy 1 no "other attestation policies" --blueprint "$attested" -- "$A/release-identity.json" "$workspace/other-fact.json"
run_advance other-change-policy 1 no "other attestation policies" --blueprint "$attested" -- "$A/release-identity.json" "$workspace/other-change.json"

if [[ "$failures" -ne 0 ]]; then note "check-ckeri-advance-blueprint: $failures failure(s)"; exit 1; fi
note "check-ckeri-advance-blueprint: ok"
