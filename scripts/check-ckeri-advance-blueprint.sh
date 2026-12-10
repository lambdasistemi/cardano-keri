#!/usr/bin/env bash
# The documented explicit invocation of the registry advance command, run through the installed packaged ckeri.
#
# usage: check-ckeri-advance-blueprint.sh CKERI ATTESTED_BLUEPRINT DEPLOYMENT_TESTS
#   CKERI                the packaged ckeri (nix build .#ckeri: <out>/bin/ckeri)
#   ATTESTED_BLUEPRINT   the attested generation's blueprint of the SAME revision: the file the flake output
#                        plutus-blueprint is (nix build --no-link --print-out-paths .#plutus-blueprint)
#   DEPLOYMENT_TESTS     the packaged deployment-tests runner of the same revision (nix build .#deployment-tests)
#
# A registry is named by its state token and its generation is read from the chain, so a mismatch between the blueprint and
# the registry is found by the command's reads, not before them. The property asserted is that of a user: the mismatch is
# refused by name, with exit status 1, and nothing is built, signed or sent. Every invocation of ckeri runs under `env -i`: no
# CKERI_*, KERI_* or SINGULAR_* variable is inherited, so what decides the blueprint is the --blueprint flag and nothing else.
#
# The provider is a local HTTP replay of recorded answers: the deployment-tests runner deploys a registry of each generation on
# its mock chain and writes what Koios answers to the three reads that decide the generation of a registry (asset_info, tx_info
# and tx_cbor of the transaction that created it). The replay answers those and refuses every other request with 503; it logs
# each request. A request to the submission endpoint is a submission; the others are reads.
#
#   case                         what is run                                       what must hold
#   matching-explicit            attested registry, attested blueprint             the three reads, then the references are read
#                                                                                  (utxo_info): the command got past the
#                                                                                  decision; no generation refusal
#   deployed-blueprint-flag      attested registry, deployed blueprint             registry-predates-attestation, the three
#                                                                                  reads and no other, no submission
#   other-generation-registry    deployed registry, attested blueprint             the same
#   unresolved-token             a token the chain holds no mint record of         registry-unresolved after one read, no submission
#   no-blueprint                 no --blueprint                                    refused by the reader, zero requests
#   unreadable-blueprint         a blueprint path that is not there                blueprint-unreadable, zero requests
#   malformed-blueprint          a file that is not a blueprint                    blueprint-invalid, zero requests
#   malformed-token              --state-token that is not POLICY.NAME             refused by the reader, zero requests
#
# Workspace: this script makes a private workspace with mktemp -d (a fresh, unique directory under the temporary directory,
# announced on the first line it prints) and owns it. The producer of the recorded answers (the deployment-tests examples named
# below) is given destinations inside it that do not exist, refuses one that does, creates its four files without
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
if [[ $# -ne 3 ]]; then usage >&2; exit 2; fi
set -uo pipefail

for tool in sed grep wc mktemp realpath sha256sum nix; do
  command -v "$tool" >/dev/null || { echo "check-ckeri-advance-blueprint: required tool missing: $tool" >&2; exit 127; }
done
ckeri="$(realpath -- "$1")"
attested="$(realpath -- "$2")"
deployment_tests="$(realpath -- "$3")"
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
deployed="$worktree/offchain/deployed-generation/plutus.json"
note "binding: ckeri $ckeri sha256 $(sha256sum "$ckeri" | cut -c1-64)"
note "binding: attested blueprint $attested sha256 $(sha256sum "$attested" | cut -c1-64)"
note "binding: deployed blueprint $deployed sha256 $(sha256sum "$deployed" | cut -c1-64)"
note "binding: deployment-tests $deployment_tests"

# the registry of each generation, as the test world deploys it: the recorded answers of the chain, the state token, a signing key and its address,
# written by the producer into a new directory it creates itself (it refuses a destination that exists)
produce() { KERI_ATTESTED_REGISTRY_DUMP="$workspace/attested" KERI_DEPLOYED_REGISTRY_DUMP="$workspace/deployed" "$deployment_tests" --match "the recorded answers of the registries" "$@"; }
produce >"$workspace/dump.txt" 2>&1 \
  || { cat "$workspace/dump.txt"; fail "the recorded answers of the registries were not written"; exit 1; }
before="$(sha256sum "$workspace"/attested/* "$workspace"/deployed/* | sha256sum)"
if produce >"$workspace/redump.txt" 2>&1; then fail "the producer wrote into a destination that exists"; fi
grep -q "already exists; nothing was written" "$workspace/redump.txt" || fail "the producer did not refuse the existing destination by name"
[[ "$(sha256sum "$workspace"/attested/* "$workspace"/deployed/* | sha256sum)" == "$before" ]] || fail "the existing destination was changed"
for generation in attested deployed; do
  for f in state-token.txt answers.json payment.skey; do
    [[ -s "$workspace/$generation/$f" ]] || { fail "no $f written for the $generation registry"; exit 1; }
    note "input: $generation/$f sha256 $(sha256sum "$workspace/$generation/$f" | cut -c1-64)"
  done
done
[[ "$(cat "$workspace/attested/state-token.txt")" != "$(cat "$workspace/deployed/state-token.txt")" ]] || fail "the two generations deployed the same registry"
cp "$worktree/offchain/deployment-test/fixtures/kli-export-2-of-5-rotation.cesr" "$workspace/rotation.cesr"
note "input: rotation export sha256 $(sha256sum "$workspace/rotation.cesr" | cut -c1-64)"
echo '{"x":' >"$workspace/malformed-blueprint.json"
echo '{"asset_info":[]}' >"$workspace/no-mint-record.json"

# the local provider: answers each request from the recorded answers of the endpoint it names, refuses the others with 503, and logs one line per
# request: the method, the endpoint and whether it was answered
cat >"$workspace/recorder.mjs" <<'EOF'
import { createServer } from 'node:http';
import { appendFileSync, readFileSync, writeFileSync } from 'node:fs';
const [log, portFile, answersFile] = process.argv.slice(2);
writeFileSync(log, '');
const answers = JSON.parse(readFileSync(answersFile, 'utf8'));
createServer((req, res) => {
  req.resume();
  req.on('end', () => {
    const endpoint = req.url.split('?')[0].split('/').pop();
    const known = Object.prototype.hasOwnProperty.call(answers, endpoint);
    appendFileSync(log, `${req.method} ${endpoint} ${known ? 'answered' : 'refused'}\n`);
    res.setHeader('content-type', 'application/json');
    res.statusCode = known ? 200 : 503;
    res.end(known ? JSON.stringify(answers[endpoint]) : '{}');
  });
}).listen(0, '127.0.0.1', function () { writeFileSync(portFile, String(this.address().port)); });
EOF
# one provider per answer set; the first line it prints says where it is
start_provider() { # name answers-file
  [[ -z "$recorder_pid" ]] || { kill "$recorder_pid" 2>/dev/null; wait "$recorder_pid" 2>/dev/null; recorder_pid=; }
  rm -f "$workspace/port"
  nix shell "$nixpkgs#nodejs" --command node "$workspace/recorder.mjs" "$workspace/requests.log" "$workspace/port" "$2" &
  recorder_pid=$!
  for _ in $(seq 1 100); do [[ -s "$workspace/port" ]] && break; sleep 0.1; done
  [[ -s "$workspace/port" ]] || { fail "the local provider did not start"; exit 1; }
  koios="http://127.0.0.1:$(cat "$workspace/port")/api/v1"
  note "provider ($1): local replay at $koios"
}
extract_answers() { # generation: the answers of one registry, one file
  cp "$workspace/$1/answers.json" "$workspace/answers-$1.json"
}
extract_answers attested
extract_answers deployed

# One invocation, the way a clean caller makes it: no inherited variable; the blueprint only as the flag says.
# run_advance name registry-dir blueprint-flag-or-- token-or-- expected-exit expectation expected-text
#   expectation: past (got past the generation decision), refused-after-reads (refused by name after exactly the reads that decide the generation),
#   refused-before-reads (refused before any request)
run_advance() {
  local name="$1" registry="$2" blueprint="$3" token="$4" expected_exit="$5" expectation="$6" expected_text="$7" code reads writes unanswered
  local blueprint_args=() token_args=()
  [[ "$blueprint" == -- ]] || blueprint_args=(--blueprint "$blueprint")
  [[ "$token" == -- ]] && token="$(cat "$workspace/$registry/state-token.txt")"
  token_args=(--state-token "$token")
  : >"$workspace/requests.log"
  env -i PATH="$PATH" HOME="$workspace" "$ckeri" registry advance "${blueprint_args[@]}" \
    --koios-url "$koios" --network-magic 1 \
    --wallet-skey "$workspace/$registry/payment.skey" "${token_args[@]}" \
    --aid DNmP1q8ECaTXNrE7ldaA-DSrwHo-s1ZIJDC_hXV7ecn1 --rotation-export "$workspace/rotation.cesr" \
    >"$workspace/$name.out" 2>"$workspace/$name.err"
  code=$?
  sleep 0.3
  # a refusal of the command is the receipt on standard output, with the exit status of its class; the texts are looked for in it and on standard error
  cat "$workspace/$name.out" "$workspace/$name.err" >"$workspace/$name.said"
  reads="$(grep -c . "$workspace/requests.log")"
  writes="$(grep -ci 'submit' "$workspace/requests.log")"
  unanswered="$(grep -c ' refused$' "$workspace/requests.log")"
  note "case $name: exit $code, requests $reads ($(sed 's/^POST //; s/ answered//; s/ refused/ (refused)/' "$workspace/requests.log" | tr '\n' ',' | sed 's/,$//')), submissions $writes"
  sed "s/^/    stdout: /" "$workspace/$name.out" | head -8
  sed "s/^/    stderr: /" "$workspace/$name.err" | head -8
  [[ "$code" == "$expected_exit" ]] || fail "$name: exit $code, expected $expected_exit"
  [[ "$writes" -eq 0 ]] || fail "$name: $writes request(s) to the submission endpoint"
  if grep -qi "bundle\|submitted tx\|transaction id" "$workspace/$name.out"; then fail "$name: the command printed a built or submitted transaction"; fi
  case "$expectation" in
    past)
      grep -q "^POST utxo_info" "$workspace/requests.log" || fail "$name: the command did not get past the generation decision (no read of the registry's references)"
      grep -q "registry-predates-attestation\|registry-unresolved\|deployment-refused" "$workspace/$name.said" && fail "$name: refused as a deployment mismatch though the inputs match"
      ;;
    refused-after-reads)
      [[ "$reads" -eq 3 && "$unanswered" -eq 0 ]] || fail "$name: expected exactly the three reads that decide the generation, all answered; saw $reads ($unanswered refused)"
      grep -q "$expected_text" "$workspace/$name.said" || fail "$name: the diagnostic does not say '$expected_text'"
      grep -q -- "--blueprint" "$workspace/$name.said" && grep -q "derives state policy" "$workspace/$name.said" && grep -q "token.s state policy is" "$workspace/$name.said" || fail "$name: the refusal does not say what the chain shows (the blueprint, the state policy it derives, the token's)"
      if grep -q "deployed again" "$workspace/$name.said"; then fail "$name: the refusal tells the operator to redeploy"; fi
      grep -q "nothing was submitted; nothing was spent" "$workspace/$name.said" || fail "$name: the refusal does not say that nothing was submitted or spent"
      ;;
    refused-after-one-read)
      [[ "$reads" -eq 1 && "$unanswered" -eq 0 ]] || fail "$name: expected the one read of the mint record; saw $reads ($unanswered refused)"
      grep -q "$expected_text" "$workspace/$name.said" || fail "$name: the diagnostic does not say '$expected_text'"
      grep -q "nothing was submitted; nothing was spent" "$workspace/$name.said" || fail "$name: the refusal does not say that nothing was submitted or spent"
      ;;
    refused-before-reads)
      [[ "$reads" -eq 0 ]] || fail "$name: the provider was reached ($reads requests) though the refusal is the reader's"
      grep -q -- "$expected_text" "$workspace/$name.said" || fail "$name: the diagnostic does not say '$expected_text'"
      ;;
  esac
}

# the documented invocation: the attested blueprint named explicitly, over the attested registry
start_provider attested "$workspace/answers-attested.json"
run_advance matching-explicit attested "$attested" -- 12 past ""
# the generation of a registry is read from the chain: mismatches are refused by name after the reads that decide it, with nothing submitted
run_advance deployed-blueprint-flag attested "$deployed" -- 10 refused-after-reads "registry-predates-attestation"
start_provider deployed "$workspace/answers-deployed.json"
run_advance other-generation-registry deployed "$attested" -- 10 refused-after-reads "registry-predates-attestation"
# a token the chain does not resolve
start_provider no-mint-record "$workspace/no-mint-record.json"
run_advance unresolved-token attested "$attested" -- 10 refused-after-one-read "registry-unresolved"
# what the reader refuses before it asks anything
start_provider none "$workspace/no-mint-record.json"
run_advance no-blueprint attested -- -- 2 refused-before-reads "missing --blueprint"
run_advance unreadable-blueprint attested "$workspace/not-there.json" -- 10 refused-before-reads "blueprint-unreadable"
run_advance malformed-blueprint attested "$workspace/malformed-blueprint.json" -- 10 refused-before-reads "blueprint-invalid"
run_advance malformed-token attested "$attested" "zz" 2 refused-before-reads "--state-token"

if [[ "$failures" -ne 0 ]]; then note "check-ckeri-advance-blueprint: $failures failure(s)"; exit 1; fi
note "check-ckeri-advance-blueprint: ok"
