#!/usr/bin/env bash
# The demo shell's `kli rotate` keeps an identifier's witness threshold, unless a threshold is given or the witnesses change
#   check-demo-kli-rotate.sh KLI
#
# keripy 1.3.5 computes a new threshold when `kli rotate` is given none: 3 for three witnesses, whatever the inception chose. The shell's kli incepts with 2 of 3, so
# a plain rotation would ask for all three receipts. keripy's own demo witnesses run on this machine, reached over loopback only (it starts six and
# three are used); an identifier with a threshold of 2 is rotated and its threshold is read with `kli status` each time:
#   1. a plain rotation keeps 2;
#   2. --toad 3 is obeyed: 3. This is also the control: the reading follows the identifier and can say something other than 2;
#   3. a plain rotation after that keeps 3, so what is kept is the identifier's own threshold and not the pool's;
#   4. a threshold in an options file (--file) is obeyed: 2;
#   5. a rotation that names the same three witnesses again keeps 2;
#   6. a rotation that cuts two of the three witnesses and names no threshold is made, with keripy's default for one witness: 1. Keeping 2 there would be refused after
#      the key manager had moved on.
# Not covered: a witness that does not answer. keripy's kli waits for every witness of the event, whatever the threshold.
# Test passcode, in a keystore that is removed at the end.
set -Eeuo pipefail
trap 'echo "check-demo-kli-rotate: failed at line $LINENO: $BASH_COMMAND" >&2' ERR
die() {
  echo "check-demo-kli-rotate: $*" >&2
  exit 1
}
kli=$(realpath "${1:?usage: check-demo-kli-rotate.sh KLI}")
work=$(mktemp -d)
witnesses=
trap '[ -z "$witnesses" ] || kill "$witnesses" 2>/dev/null || true; rm -rf "$work"' EXIT
export HOME="$work/home"
mkdir -p "$HOME" "$work/scripts/keri/cf/main"
cd "$work"
passcode=0123456789abcdefghijk

# the witnesses `kli witness demo` starts, their ports fixed by keripy; each is told the address it answers at
port=5632
for name in wan wil wes wit wub wyz; do
  printf '{"%s":{"dt":"2026-01-01T00:00:00.000000+00:00","curls":["tcp://127.0.0.1:%s/","http://127.0.0.1:%s/"]},"dt":"2026-01-01T00:00:00.000000+00:00","iurls":[]}' \
    "$name" "$port" "$((port + 10))" > "scripts/keri/cf/main/$name.json"
  port=$((port + 1))
done
"$kli" witness demo > witnesses.log 2>&1 &
witnesses=$!

wan=BBilc4-L3tFUnfM_wJr4S4OJanAv_VmF_dJNN6vkf2Ha
wil=BLskRTInXnMxWaGqcpSyMgo0nYbalW99cGZESrz3zapM
wes=BIKKuvBwpmDVA4Ds-EpL5bt9OqPzWPja2LigFYZN2YfX
for port in 5642 5643 5644; do
  for _ in $(seq 120); do
    if (exec 3<> "/dev/tcp/127.0.0.1/$port") 2>/dev/null; then continue 2; fi
    kill -0 "$witnesses" 2>/dev/null || die "the demo witnesses stopped: $(tail -5 witnesses.log)"
    sleep 0.5
  done
  die "no witness answers on port $port: $(tail -5 witnesses.log)"
done

run() { # run COMMAND...: kli, bounded, its output kept for the message of a failure
  timeout 120 "$kli" "$@" > last.log 2>&1 || die "kli $1 failed (exit $?): $(tail -5 last.log)"
}
threshold() { # the witness threshold and the sequence number, as kli status prints them
  run status --name check --alias check --passcode "$passcode"
  sed -n 's/^Seq No:[[:space:]]*//p; s/^Threshold:[[:space:]]*//p' last.log | tr -d '\r' | paste -sd ' '
}
expect() { # expect "SEQUENCE THRESHOLD" WHAT
  local got
  got=$(threshold)
  [ "$got" = "$1" ] || die "$2: sequence number and witness threshold are '$got', not '$1'"
  echo "$2: sequence number and witness threshold $got"
}

mkdir -p conf/keri/cf
printf '{"dt":"2026-01-01T00:00:00.000000+00:00","iurls":["http://127.0.0.1:5642/oobi/%s/controller","http://127.0.0.1:5643/oobi/%s/controller","http://127.0.0.1:5644/oobi/%s/controller"]}' \
  "$wan" "$wil" "$wes" > conf/keri/cf/local.json
printf '{"transferable":true,"wits":["%s","%s","%s"],"toad":2,"icount":1,"isith":"1","ncount":1,"nsith":"1"}' "$wan" "$wil" "$wes" > incept.json
run init --name check --passcode "$passcode" --config-dir "$work/conf" --config-file local
run incept --name check --alias check --passcode "$passcode" --file "$work/incept.json"
expect "0 2" "the inception, with a threshold of 2 of 3"
run rotate --name check --alias check --passcode "$passcode"
expect "1 2" "a plain rotation keeps the threshold"
run rotate --name check --alias check --passcode "$passcode" --toad 3
expect "2 3" "a rotation with --toad 3 changes it"
run rotate --name check --alias check --passcode "$passcode"
expect "3 3" "a plain rotation keeps the changed threshold"
printf '{"isith":null,"ncount":1,"toad":2}' > options.json
run rotate --name check --alias check --passcode "$passcode" --file "$work/options.json"
expect "4 2" "a threshold in an options file is obeyed"
run rotate --name check --alias check --passcode "$passcode" --witnesses "$wes" --witnesses "$wan" --witnesses "$wil"
expect "5 2" "a rotation that names the same witnesses again keeps the threshold"
run rotate --name check --alias check --passcode "$passcode" --witness-cut "$wil" --witness-cut "$wes"
expect "6 1" "a rotation that cuts two witnesses takes keripy's default for the one left"
