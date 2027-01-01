#!/usr/bin/env bash
# Run the release's kli file in clean containers without Nix, as a person on Ubuntu, Debian or Fedora would.
#
#   check-kli-run.sh FILE VERSION COMMIT
#
# Needs docker, curl and tar on the host, and the network: uv is fetched here by its SHA-256, the containers fetch their libsodium package, and uv
# fetches its Python and the packages the file names. The file pins every package by version, not by content.
#
# In each container, with uv and nothing else added:
#   without libsodium  the run ends with one line that names the package to install, and no trace of Python.
#   with libsodium     `version` prints keripy's line alone on standard output, also on uv's first run; `--version` names the release, the commit and
#                      keripy; a Python that has no keripy, or another one, is told so; a Python that has keripy 1.3.5 runs the file; the file installed
#                      as `kli` runs.
# Then the container is taken off the network:
#   the file runs a second time; keripy's own demo witnesses run in the container and are reached over loopback; init, incept, status, export and
#   rotate are typed at a terminal, the passcode at the hidden prompt: it is in no process's arguments and not on the screen (controls: a passcode given
#   on a command line is found in the arguments, and text typed with the echo on is on the screen); what `export` writes is the same as with the
#   passcode given; `init` without a configuration of its own loads the three introductions of the witness pool; Ctrl-C at the prompt ends the command,
#   leaves the echo on, and the exit status is not 0; a failing command's exit status is the one the same program gives without uv.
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

# one_line WHAT PATTERN COMMAND...: the command fails, says PATTERN, and shows no trace of Python
one_line() {
  local what=$1 pattern=$2 rc=0
  shift 2
  timeout 900 "$@" >/tmp/out 2>/tmp/err || rc=$?
  [ "$rc" -ne 0 ] || die "$what: the run succeeded"
  grep -qF -- "$pattern" /tmp/err || die "$what: expected '$pattern', got: $(tail -n 5 /tmp/err)"
  ! grep -qE 'Traceback|File "' /tmp/err /tmp/out || die "$what: a trace of Python: $(cat /tmp/err)"
  ok "$what: $(grep -F -- "$pattern" /tmp/err)"
}

# version_line WHAT COMMAND...: keripy's version line, alone on standard output
version_line() {
  local what=$1 out
  shift
  out=$(timeout 900 "$@" 2>/tmp/err) || die "$what: failed: $(tail -n 5 /tmp/err)"
  [ "$out" = "Library version: 1.3.5" ] || die "$what: standard output is not keripy's version line alone: $out"
  ok "$what"
}

without_sodium() {
  ! /sbin/ldconfig -p | grep -q libsodium || die "this image has libsodium already, so the case without it cannot be seen"
  one_line "without libsodium" "ERR: libsodium is not installed" uv run --script "$file" version
  grep -qF 'libsodium23 on Debian and Ubuntu, libsodium on Fedora' /tmp/err || die "the line does not name the packages: $(cat /tmp/err)"
}

with_sodium() { # with_sodium VERSION COMMIT
  local python envpython out
  version_line "with libsodium, found where the distribution puts it" uv run --script "$file" version
  UV_CACHE_DIR=/tmp/fresh-cache version_line "uv's first run, which installs: nothing of uv on standard output" uv run --script "$file" version
  out=$(uv run --script "$file" --version 2>/tmp/err) || die "--version failed: $(cat /tmp/err)"
  [ "$out" = "ckeri $1 (commit $2), kli of keripy 1.3.5" ] || die "--version printed: $out"
  ok "--version: $out"
  python=$(uv python find '>=3.12.6,<3.13')
  one_line "a Python without keripy" "there is none in this Python" "$python" -I "$file" version
  mkdir -p /tmp/other/keri-1.2.0.dist-info
  printf 'Metadata-Version: 2.1\nName: keri\nVersion: 1.2.0\n' >/tmp/other/keri-1.2.0.dist-info/METADATA
  one_line "a Python with another keripy" "this Python has keripy 1.2.0" env PYTHONPATH=/tmp/other "$python" "$file" version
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

# at_a_terminal LOG COMMAND ANSWER...: COMMAND at a terminal, each ANSWER typed when the next passcode prompt shows; sets rc and seen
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
    if kill -0 "$child" 2>/dev/null; then printf '%b' "$answer" >&4; fi
  done
  rc=0
  wait "$child" || rc=$?
  wait "$sampler"
  exec 4>&-
  seen=$(wc -l </tmp/arguments)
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

offline() {
  local name port wan wil wes rc_uv=0 rc_python=0 envpython echo_state
  # not local: the trap reads it when the script ends
  witnesses=
  ! timeout 10 bash -c 'exec 3<>/dev/tcp/1.1.1.1/443' 2>/dev/null || die "the container is still on the network"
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
  kli witness demo >witnesses.log 2>&1 &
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
  [ "$seen" -gt 0 ] || die "control: a passcode given on a command line was not found in any arguments, so finding none says nothing"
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
  [[ $(head -c 16 typed.cesr) == '{"v":"KERI10JSON' ]] || die "what export wrote does not start with the key event log: $(head -c 200 typed.cesr)"
  same typed.cesr given.cesr || die "what export wrote at the prompt differs from what it writes with the passcode given"
  ok "what export writes into a file is the key event log alone"
  uv run --script "$file" export --name k --alias k --passcode "$passcode" >uv.cesr 2>/dev/null || die "export through uv failed"
  same uv.cesr given.cesr || die "what export writes through uv differs"
  typed rotate.log "kli rotate" "kli rotate --name k --alias k" "$passcode\n"
  grep -q '^New Sequence No\.[[:space:]]*1' rotate.log || die "the rotation was not made: $(cat rotate.log)"
  uv run --script "$file" status --name k --alias k --passcode "$passcode" >after.log 2>&1 || die "status after the rotation failed: $(cat after.log)"
  { grep -q "^Seq No:[[:space:]]*1" after.log && grep -q "^Threshold:[[:space:]]*2" after.log; } || die "after the rotation: $(cat after.log)"
  ok "init, incept, status, export and rotate with witnesses on loopback, the rotation keeping the threshold of 2"

  # the pool the file holds: init with no configuration of its own says it loads three introductions; with no network it then cannot reach them
  PYTHONUNBUFFERED=1 timeout 60 kli init --name pool --nopasscode >pool.log 2>&1 || true
  grep -q 'Loading 3 OOBIs' pool.log || die "kli init did not load the three introductions of the witness pool: $(cat pool.log)"
  ok "kli init loads the three introductions of the witness pool the file holds"

  # Ctrl-C at the hidden prompt. What a script starts with `&` has Ctrl-C ignored, and the `script` of some systems hands that on: it is set back to its
  # default, as it is at a person's terminal.
  at_a_terminal interrupt.log "env --default-signal=INT bash -c 'trap : INT; kli status --name k --alias k; echo ended \$?; stty -a </dev/tty'" '\003'
  grep -qE '^ended [1-9][0-9]*' interrupt.log || die "Ctrl-C at the prompt did not end the command with a failure: $(cat interrupt.log)"
  echo_state=$(grep -oE '(^| )-?echo( |$)' interrupt.log | head -n 1 | tr -d ' ')
  [ "$echo_state" = echo ] || die "after Ctrl-C the terminal's echo is '$echo_state': $(cat interrupt.log)"
  ok "Ctrl-C at the prompt: $(grep -oE '^ended [0-9]+' interrupt.log), and the echo is on"

  envpython=$(uv python find --script "$file")
  uv run --script "$file" status --name k --alias absent --passcode "$passcode" >/dev/null 2>&1 || rc_uv=$?
  "$envpython" "$file" status --name k --alias absent --passcode "$passcode" >/dev/null 2>&1 || rc_python=$?
  [ "$rc_python" -ne 0 ] && [ "$rc_uv" -eq "$rc_python" ] || die "a failing command ends with $rc_uv through uv and $rc_python without it"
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
  esac
  exit 0
fi

# ── on the host ───────────────────────────────────────────────────────
released=$(realpath "${1:?usage: check-kli-run.sh FILE VERSION COMMIT}")
version=${2:?}
commit=${3:?}
self=$(realpath "${BASH_SOURCE[0]}")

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
