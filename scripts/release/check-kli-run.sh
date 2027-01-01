#!/usr/bin/env bash
# Run the release's kli file in clean containers without Nix, as a person on Ubuntu, Debian or Fedora would.
#
#   check-kli-run.sh FILE VERSION COMMIT
#
# Needs docker, curl and tar on the host, and the network: uv is fetched here by its SHA-256, the containers fetch their libsodium package, and uv
# fetches its Python and the packages the file names. The file pins every package by version, not by content.
#
# In each container, with uv and nothing else added:
#   without libsodium  the program ends with 1 and one line, which names the package to install, for `version` and for `--version`.
#   with libsodium     `version` prints keripy's line alone on standard output, also on uv's first run; `--version` names the release, the commit and
#                      keripy; a Python that has no keripy, or another one, is told so, for both words; a Python that has keripy 1.3.5 runs the file; the file installed
#                      as `kli` runs.
# Then the container is taken off the network:
#   the file runs a second time; keripy's own demo witnesses run in the container and are reached over loopback; init, incept, status, export and
#   rotate are typed at a terminal, the passcode at the hidden prompt: it is in no process's arguments and not on the screen (controls: a passcode given
#   on a command line is found in the arguments, and text typed with the echo on is on the screen); what `export` writes is key events with their
#   attachments up to the last byte, the same at the prompt, with the passcode given, through uv and in the file `--files` writes; after a rotation stopped by silent witnesses, the line the refusal names is typed as it stands and completes it, with the file started
#   in each documented way (python FILE with no uv, installed as `kli`, `uv run --script FILE`); `init` without a configuration of its own loads the
#   three introductions of the witness pool, and `incept` without a file makes its identifier on the three witnesses of deploy/preprod/witnesses.json
#   with a threshold of 2 (read from the event: they cannot be reached from there); Ctrl-C at the shown prompt ends the command with 130 (control: a command that is not there is refused) and
#   leaves the echo on; a failing command gives keripy's own status and line, through uv and without it.
set -Eeuo pipefail

# debian:stable-slim, fedora:latest and ubuntu, by digest: those of check-linux-install.sh
debian_image=debian@sha256:09afc6087a444deec19abd798c3329eb75ced50e45e37455e4fe638ef4bc84db
fedora_image=fedora@sha256:a7d72ba2745b100a3351087472e5ee7b2450af7cf331e7673007e3817612839c
ubuntu_image=ubuntu@sha256:541f4bc68ba6724c7bbf055e3f8e9fd1be134f690a5521a22e7904249ed82f09
uv_release=https://github.com/astral-sh/uv/releases/download/0.14.0/uv-x86_64-unknown-linux-gnu.tar.gz
uv_sha256=5ef099434875a9c9178db4c6d058b829f9b0619aaf9258ee38dec848acc216b9

die() {
  echo "check-kli-run: ${distro:+$distro: }$*" >&2
  exit 1
}
ok() { echo "ok: $distro: $*"; }

# ── inside the container ──────────────────────────────────────────────

passcode=0123456789abcdefghijk
file=/work/kli.py

# one_line WHAT PATTERN COMMAND...: the program ends with its own status, 1, after one line that says PATTERN, and no other line on either output
one_line() {
  local what=$1 pattern=$2 rc=0
  shift 2
  timeout 900 "$@" >/tmp/out 2>/tmp/err || rc=$?
  [ "$rc" -eq 1 ] || die "$what: ended with $rc, not the program's own 1: $(tail -n 5 /tmp/err)"
  { [ ! -s /tmp/out ] && [ "$(wc -l </tmp/err)" -eq 1 ]; } || die "$what: more than one line: $(cat /tmp/out /tmp/err)"
  grep -qF -- "$pattern" /tmp/err || die "$what: expected '$pattern', got: $(cat /tmp/err)"
  ok "$what: $(cat /tmp/err)"
}

# a connection out of the container, by address: no name has to be resolved
reaches_out() { timeout 10 bash -c 'exec 3<>/dev/tcp/1.1.1.1/443' 2>/dev/null; }

# version_line WHAT COMMAND...: keripy's version line, alone on standard output
version_line() {
  local what=$1 out
  shift
  out=$(timeout 900 "$@" 2>/tmp/err) || die "$what: failed: $(tail -n 5 /tmp/err)"
  [ "$out" = "Library version: 1.3.5" ] || die "$what: standard output is not keripy's version line alone: $out"
  ok "$what"
}

without_sodium() {
  local asked
  ! /sbin/ldconfig -p | grep -q libsodium || die "this image has libsodium already, so the case without it cannot be seen"
  # -q: uv's own lines are left out, so that what is counted is the program's
  for asked in version --version; do
    one_line "without libsodium, $asked" "ERR: libsodium is not installed" uv run -q --script "$file" "$asked"
    grep -qF 'libsodium23 on Debian and Ubuntu, libsodium on Fedora' /tmp/err || die "the line does not name the packages: $(cat /tmp/err)"
  done
}

with_sodium() { # with_sodium VERSION COMMIT
  local asked python envpython out
  reaches_out || die "control: the probe does not reach the network while the container is on it, so its failure later would say nothing"
  version_line "with libsodium, found where the distribution puts it" uv run --script "$file" version
  UV_CACHE_DIR=/tmp/fresh-cache version_line "uv's first run, which installs: nothing of uv on standard output" uv run --script "$file" version
  out=$(uv run --script "$file" --version 2>/tmp/err) || die "--version failed: $(cat /tmp/err)"
  [ "$out" = "ckeri $1 (commit $2), kli of keripy 1.3.5" ] || die "--version printed: $out"
  ok "--version: $out"
  python=$(uv python find '>=3.12.6,<3.13')
  for asked in version --version; do
    one_line "a Python without keripy, $asked" "there is none in this Python" "$python" -I "$file" "$asked"
  done
  mkdir -p /tmp/other/keri-1.2.0.dist-info
  printf 'Metadata-Version: 2.1\nName: keri\nVersion: 1.2.0\n' >/tmp/other/keri-1.2.0.dist-info/METADATA
  for asked in version --version; do
    one_line "a Python with another keripy, $asked" "this Python has keripy 1.2.0" env PYTHONPATH=/tmp/other "$python" "$file" "$asked"
  done
  envpython=$(uv python find --script "$file")
  version_line "a Python that has keripy 1.3.5 runs the file" "$envpython" "$file" version
  install -m 755 "$file" /usr/local/bin/kli
  version_line "installed as kli" kli version
}

# in_arguments PID LOG: while PID runs, the passcode in the arguments of any process is written to LOG. Builtins only: nothing is started that would
# carry the passcode itself.
in_arguments() {
  local process arguments
  : >"$2"
  while kill -0 "$1" 2>/dev/null; do
    for process in /proc/[0-9]*; do
      { mapfile -d '' arguments <"$process/cmdline"; } 2>/dev/null || continue
      [[ "${arguments[*]}" != *"$passcode"* ]] || printf '%s\n' "${arguments[*]}" >>"$2"
    done
    sleep 0.05
  done
}

# at_a_terminal LOG COMMAND ANSWER...: COMMAND at a terminal, each ANSWER typed when the next passcode prompt shows, and not without it; sets rc and seen
at_a_terminal() {
  local log=$1 command=$2 asked=0 answer child sampler
  shift 2
  rm -f /tmp/keys
  mkfifo /tmp/keys
  : >"$log"
  timeout 180 script -qec "$command" /dev/null </tmp/keys >"$log" 2>&1 &
  child=$!
  in_arguments "$child" /tmp/arguments &
  sampler=$!
  exec 4>/tmp/keys
  for answer in "$@"; do
    asked=$((asked + 1))
    for _ in $(seq 240); do
      [ "$(grep -oE 'Passcode:|Re-enter passcode:' "$log" | wc -l)" -lt "$asked" ] && kill -0 "$child" 2>/dev/null || break
      sleep 0.5
    done
    sleep 0.5
    if [ "$(grep -oE 'Passcode:|Re-enter passcode:' "$log" | wc -l)" -ge "$asked" ] && kill -0 "$child" 2>/dev/null; then printf '%b' "$answer" >&4; fi
  done
  rc=0
  wait "$child" || rc=$?
  wait "$sampler"
  exec 4>&-
  seen=$(wc -l </tmp/arguments)
}

# events FILE: the whole of FILE read as key events, each with its attachments, nothing before, between or after them; one line for each: its kind, its
# number, its witness threshold and its witnesses. Read with keripy's readers of one event and of one attachment group, in the file's python: keripy's
# parser of a stream neither fails nor leaves bytes on a stray line, it waits for more.
events() {
  "$python" - "$1" <<'EVENTS'
import sys
from keri import kering
from keri.core import counting, serdering

rest = open(sys.argv[1], "rb").read()
read = []  # printed only once the whole has been read, so that a part of it never reads as all of it
while rest:
    if not rest.startswith(b'{"v":"KERI10JSON'):
        sys.exit(f"after {len(read)} key events, {len(rest)} bytes are no key event: {rest[:80]!r}")
    event = serdering.SerderKERI(raw=rest)  # refuses an event that is not the one its digest names
    rest = rest[event.size:]
    group = counting.Counter(qb64b=rest, gvrsn=kering.Vrsn_1_0)
    size = group.fullSize + group.count * 4
    if group.code != counting.CtrDex_1_0.AttachmentGroup or size > len(rest):
        sys.exit(f"after {len(read)} key events, no whole group of attachments: {rest[:80]!r}")
    rest = rest[size:]
    read.append(" ".join([event.ked["t"], event.ked["s"], event.ked.get("bt", ""), *event.ked.get("b", [])]))
if not read:
    sys.exit("no key event at all")
print("\n".join(read))
EVENTS
}

# same A B: the two files hold the same bytes (a clean Fedora has no cmp)
same() { [ "$(sha256sum <"$1")" = "$(sha256sum <"$2")" ]; }

# typed LOG WHAT COMMAND ANSWER...: at_a_terminal, succeeding, with the passcode neither on the screen nor in any arguments
typed() {
  local log=$1 what=$2
  shift 2
  at_a_terminal "$log" "$@"
  [ "$rc" -eq 0 ] || die "$what ended with $rc: $(cat "$log")"
  grep -qF 'Passcode:' "$log" || die "$what asked no passcode: $(cat "$log")"
  ! grep -qF -- "$passcode" "$log" || die "$what: the passcode is on the screen"
  [ "$seen" -eq 0 ] || die "$what: the passcode is in the arguments of a process: $(head -n 2 /tmp/arguments)"
  ok "$what, typed at the hidden prompt: the passcode is not on the screen and in no arguments"
}

# status_of_k: kli status of the identifier k, into status-k.log
status_of_k() {
  uv run -q --script "$file" status --name k --alias k --passcode "$passcode" >status-k.log 2>&1 || die "kli status failed: $(cat status-k.log)"
}

# named_line WHAT SETUP START EXPECTED: a rotation of k is stopped while the witnesses do not answer; the next one, with the file started as START after
# the shell text SETUP, is refused; the line that refusal names is typed as it stands, after the same SETUP, and completes the stopped rotation. The line
# starts with EXPECTED. The rotation that is stopped is run by $python, the python the file needs, so the time limit ends that process itself.
named_line() {
  local what=$1 setup=$2 start=$3 expected=$4 rc=0 line
  kill -STOP "$witnesses"
  timeout 45 "$python" "$file" rotate --name k --alias k --passcode "$passcode" >stopped.log 2>&1 || rc=$?
  kill -CONT "$witnesses"
  [ "$rc" -eq 124 ] || die "$what: the rotation of witnesses that do not answer ended with $rc instead of hanging: $(tail -n 5 stopped.log)"
  status_of_k
  grep -q '^Receipts:[[:space:]]*0' status-k.log || die "$what: the stopped rotation left another state than an event without receipts: $(cat status-k.log)"
  rc=0
  timeout 120 bash -c "$setup $start rotate --name k --alias k --passcode $passcode" >refused.log 2>&1 || rc=$?
  [ "$rc" -eq 255 ] || die "$what: the rotation after a stopped one ended with $rc, not with the refusal: $(cat refused.log)"
  line=$(grep -o '`[^`]*witness submit[^`]*`' refused.log | tr -d '`') || die "$what: the refusal names no witness submit line: $(cat refused.log)"
  typed submit.log "$what: the named line, $line" "$setup $line" "$passcode\n"
  status_of_k
  grep -q '^Receipts:[[:space:]]*3' status-k.log || die "$what: the named line did not complete the stopped rotation: $(cat status-k.log)"
  [[ $line == "$expected"* ]] || die "$what: the line is '$line', not one that starts with '$expected'"
  ok "$what: after a stopped rotation the line named, $line, completes it"
}

# interrupted LOG COMMAND: COMMAND shows its hidden prompt, and Ctrl-C there ends it with 130 and leaves the echo on. What a script starts with `&` has
# Ctrl-C ignored, and the `script` of some systems hands that on: it is set back to its default, as it is at a person's terminal.
interrupted() {
  local log=$1 echo_state
  at_a_terminal "$log" "env --default-signal=INT bash -c 'trap : INT; $2; echo ended \$?; stty -a </dev/tty'" '\003'
  grep -qF 'Passcode:' "$log" || die "Ctrl-C: no passcode prompt was shown: $(cat "$log")"
  grep -qE '^ended 130([^0-9]|$)' "$log" || die "Ctrl-C at the prompt did not end the command with 130: $(cat "$log")"
  echo_state=$(grep -oE '(^| )-?echo( |$)' "$log" | head -n 1 | tr -d ' ')
  [ "$echo_state" = echo ] || die "after Ctrl-C the terminal's echo is '$echo_state': $(cat "$log")"
}

offline() {
  local name port wan wil wes python aid expected made rc_uv=0 rc_python=0
  # not local: the trap reads it when the script ends
  witnesses=
  ! reaches_out || die "the container is still on the network"
  version_line "a second run, without a network" uv run --script "$file" version
  version_line "installed as kli, without a network" kli version

  mkdir -p /work/run/scripts/keri/cf/main /work/run/conf/keri/cf
  cd /work/run
  export HOME=/work/run/home
  mkdir -p "$HOME"
  # HOME moved: uv keeps its cache where it filled it
  export UV_CACHE_DIR=/root/.cache/uv UV_PYTHON_INSTALL_DIR=/root/.local/share/uv/python
  port=5632
  for name in wan wil wes wit wub wyz; do
    printf '{"%s":{"dt":"2026-01-01T00:00:00.000000+00:00","curls":["tcp://127.0.0.1:%s/","http://127.0.0.1:%s/"]},"dt":"2026-01-01T00:00:00.000000+00:00","iurls":[]}' \
      "$name" "$port" "$((port + 10))" >"scripts/keri/cf/main/$name.json"
    port=$((port + 1))
  done
  # run by the python the file needs, itself: a signal that pauses the witnesses then reaches them, and not a uv in front of them
  python=$(uv python find --script "$file")
  "$python" "$file" witness demo >witnesses.log 2>&1 &
  witnesses=$!
  trap 'kill "$witnesses" 2>/dev/null || true' EXIT
  wan=BBilc4-L3tFUnfM_wJr4S4OJanAv_VmF_dJNN6vkf2Ha
  wil=BLskRTInXnMxWaGqcpSyMgo0nYbalW99cGZESrz3zapM
  wes=BIKKuvBwpmDVA4Ds-EpL5bt9OqPzWPja2LigFYZN2YfX
  for port in 5642 5643 5644; do
    for _ in $(seq 240); do
      if (exec 3<>"/dev/tcp/127.0.0.1/$port") 2>/dev/null; then continue 2; fi
      kill -0 "$witnesses" 2>/dev/null || die "the demo witnesses stopped: $(tail -n 5 witnesses.log)"
      sleep 0.5
    done
    die "no witness answers on port $port: $(tail -n 5 witnesses.log)"
  done
  printf '{"dt":"2026-01-01T00:00:00.000000+00:00","iurls":["http://127.0.0.1:5642/oobi/%s/controller","http://127.0.0.1:5643/oobi/%s/controller","http://127.0.0.1:5644/oobi/%s/controller"]}' \
    "$wan" "$wil" "$wes" >conf/keri/cf/local.json
  printf '{"transferable":true,"wits":["%s","%s","%s"],"toad":2,"icount":1,"isith":"1","ncount":1,"nsith":"1"}' "$wan" "$wil" "$wes" >incept.json

  # the controls of the two readings: a passcode on a command line is found in the arguments, and text typed with the echo on is on the screen
  at_a_terminal control.log "kli status --name absent --alias absent --passcode $passcode"
  # the shell and the timer around it hold the same words: the line wanted is the one of kli's own python
  grep -qE 'python[0-9.]* [^ ]*kli status .*--passcode' /tmp/arguments ||
    die "control: a passcode given on a command line was not found in the arguments of kli, so finding none says nothing: $(cat /tmp/arguments)"
  rm -f /tmp/keys
  mkfifo /tmp/keys
  timeout 30 script -qec 'sleep 1; read -r line' /dev/null </tmp/keys >echo.log 2>&1 &
  exec 4>/tmp/keys
  printf '%s\n' "$passcode" >&4
  wait $! || true
  exec 4>&-
  grep -qF -- "$passcode" echo.log || die "control: text typed with the echo on is not in the transcript, so its absence says nothing"
  ok "controls: a passcode on a command line is found in the arguments, and an echoed one on the screen"

  typed init.log "kli init" "kli init --name k --config-dir /work/run/conf --config-file local" "$passcode\n" "$passcode\n"
  typed incept.log "kli incept" "kli incept --name k --alias k --file /work/run/incept.json" "$passcode\n"
  typed status.log "kli status" "kli status --name k --alias k" "$passcode\n"
  { grep -q "^Witnesses:" status.log && grep -q "^Receipts:[[:space:]]*3" status.log; } || die "the inception has not three receipts: $(cat status.log)"
  typed export.log "kli export into a file" "kli export --name k --alias k >/work/run/typed.cesr" "$passcode\n"
  kli export --name k --alias k --passcode "$passcode" >given.cesr 2>/dev/null || die "kli export with --passcode failed"
  { made=$(events given.cesr 2>events.err) && [ "$made" = "icp 0 2 $wan $wil $wes" ]; } ||
    die "what export wrote is not the key event log of this identifier and nothing else: $(events given.cesr 2>&1 | tail -n 3)"
  same typed.cesr given.cesr || die "what export wrote at the prompt differs from what it writes with the passcode given"
  ok "what export writes into a file is the key event log of the identifier and nothing else"
  uv run --script "$file" export --name k --alias k --passcode "$passcode" >uv.cesr 2>/dev/null || die "export through uv failed"
  same uv.cesr given.cesr || die "what export writes through uv differs"
  # the form of the preprod guide, which writes the file itself, named for the identifier
  typed files.log "kli export --files" "kli export --name k --alias k --files" "$passcode\n"
  aid=$(sed -n 's/^Identifier:[[:space:]]*\([A-Za-z0-9_-]*\).*/\1/p' status.log)
  { [ -n "$aid" ] && [ -f "$aid-kel.cesr" ] && same "$aid-kel.cesr" given.cesr; } ||
    die "kli export --files did not write $aid-kel.cesr with the bytes of the output: $(ls ./*.cesr)"
  ok "what export --files writes, into <identifier>-kel.cesr, is the same"
  typed rotate.log "kli rotate" "kli rotate --name k --alias k" "$passcode\n"
  grep -q '^New Sequence No\.[[:space:]]*1' rotate.log || die "the rotation was not made: $(cat rotate.log)"
  uv run --script "$file" status --name k --alias k --passcode "$passcode" >after.log 2>&1 || die "status after the rotation failed: $(cat after.log)"
  { grep -q "^Seq No:[[:space:]]*1" after.log && grep -q "^Threshold:[[:space:]]*2" after.log; } || die "after the rotation: $(cat after.log)"
  ok "init, incept, status, export and rotate with witnesses on loopback, the rotation keeping the threshold of 2"

  # the line a refusal tells the person to type runs, in each way the releases page starts the file
  chmod 755 "$file"
  named_line "python FILE, no uv on the PATH" "cd /work && PATH=$(dirname "$python"):/usr/bin:/bin && export PATH && ! command -v uv >/dev/null &&" \
    "python ./kli.py" "python ./kli.py witness submit "
  named_line "installed as kli" "" "kli" "kli witness submit "
  named_line "uv run --script FILE" "" "uv run -q --script $file" "uv run --script "

  # the pool the file holds: init with no configuration of its own says it loads three introductions; with no network it then cannot reach them
  PYTHONUNBUFFERED=1 timeout 60 kli init --name pool --passcode "$passcode" >pool.log 2>&1 || true
  grep -q 'Loading 3 OOBIs' pool.log || die "kli init did not load the three introductions of the witness pool: $(cat pool.log)"
  ok "kli init loads the three introductions of the witness pool the file holds"

  # the guide's `kli incept`, which names no file: the pool the file holds. No witness of it can be reached from here, so keripy fails once the event is
  # made; what was made is read, not what is said. The witnesses expected are those of deploy/preprod/witnesses.json
  at_a_terminal pool-incept.log "kli incept --name pool --alias pool" "$passcode\n"
  expected=$("$python" -I -c 'import json, sys; print("icp 0 2", *[witness["aid"] for witness in json.load(open(sys.argv[1]))])' /work/witnesses.json)
  kli export --name pool --alias pool --passcode "$passcode" >pool.cesr 2>pool-export.log ||
    die "the bare kli incept made no identifier: $(tail -n 3 pool-incept.log pool-export.log)"
  made=$(events pool.cesr) || die "the export of the bare kli incept is not a key event log"
  [ "$made" = "$expected" ] || die "the bare kli incept did not name the three witnesses of the manifest with a threshold of 2: '$made', not '$expected'"
  ok "kli incept with no file made an identifier on the manifest's three witnesses with a threshold of 2, and ended with $rc with no network"

  interrupted interrupt.log "kli status --name k --alias k"
  ok "Ctrl-C at the prompt: $(grep -oE '^ended [0-9]+' interrupt.log), and the echo is on"
  # the control: the same reading of a command that is not there, which asks nothing
  ! (interrupted absent.log "kli-that-is-not-there status --name k --alias k") 2>absent.err || die "control: a command that is not there passed for one ended by Ctrl-C"
  grep -qF 'no passcode prompt was shown' absent.err || die "control: refused for another reason: $(cat absent.err)"
  ok "control: a command that is not there is not taken for one ended by Ctrl-C"

  # keripy's own failure, an alias that is not there: its status and its line, not those of a program that did not start
  uv run -q --script "$file" status --name k --alias absent --passcode "$passcode" >uv.out 2>&1 || rc_uv=$?
  "$python" "$file" status --name k --alias absent --passcode "$passcode" >python.out 2>&1 || rc_python=$?
  { [ "$rc_python" -eq 255 ] && [ "$rc_uv" -eq 255 ] && grep -q '^ERR: ' python.out && same uv.out python.out; } ||
    die "a failing command ends with $rc_uv through uv and $rc_python without it: $(cat uv.out python.out)"
  ok "a failing command's exit status is kept: $rc_uv"
}

if [[ ${1:-} == --inside ]]; then
  phase=$2
  distro=$3
  case $phase in
    prepare)
      case $distro in
        fedora) dnf install -q -y util-linux-script >/dev/null ;;
        *) apt-get update -qq ;;
      esac
      ;;
    without-sodium) without_sodium ;;
    sodium)
      case $distro in
        fedora) dnf install -q -y libsodium >/dev/null ;;
        *) apt-get install -qq -y --no-install-recommends libsodium23 >/dev/null ;;
      esac
      ;;
    with-sodium) with_sodium "$4" "$5" ;;
    offline) offline ;;
    *) die "no phase $phase" ;;
  esac
  exit 0
fi

# ── on the host ───────────────────────────────────────────────────────
released=$(realpath "${1:?usage: check-kli-run.sh FILE VERSION COMMIT}")
version=${2:?}
commit=${3:?}
self=$(realpath "${BASH_SOURCE[0]}")
tree=$(cd "$(dirname "$self")/../.." && pwd)

work=$(mktemp -d)
container=
trap '[ -z "$container" ] || docker rm -f "$container" >/dev/null 2>&1 || true; rm -rf "$work"' EXIT

curl -sSfL --retry 3 -o "$work/uv.tar.gz" "$uv_release"
echo "$uv_sha256  $work/uv.tar.gz" | sha256sum -c --quiet
tar -xzf "$work/uv.tar.gz" -C "$work" --strip-components=1

for distro in ubuntu debian fedora; do
  case $distro in
    ubuntu) image=$ubuntu_image ;;
    debian) image=$debian_image ;;
    fedora) image=$fedora_image ;;
  esac
  container=ckeri-kli-check-$distro-$$
  docker run -d --name "$container" "$image" sleep 3600 >/dev/null
  inside() { docker exec "$container" bash /work/check.sh --inside "$1" "$distro" "${@:2}"; }
  docker exec "$container" mkdir -p /work
  docker cp "$released" "$container:/work/kli.py"
  docker cp "$tree/deploy/preprod/witnesses.json" "$container:/work/witnesses.json"
  docker cp "$self" "$container:/work/check.sh"
  docker cp "$work/uv" "$container:/usr/local/bin/uv"
  inside prepare
  inside without-sodium
  inside sodium
  inside with-sodium "$version" "$commit"
  docker network disconnect bridge "$container"
  inside offline
  docker rm -f "$container" >/dev/null
  container=
done
echo "check-kli-run: the file runs in ubuntu, debian and fedora containers"
