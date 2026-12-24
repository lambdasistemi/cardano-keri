#!/usr/bin/env bash
# The demo shell's `kli rotate` keeps an identifier's witness threshold, unless a threshold is given or the witnesses change, and refuses after a stopped rotation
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
#   7. after a rotation stopped while the witnesses did not answer (their process is paused), a second rotation is refused and names `kli witness submit`;
#      that command asks the passcode once, at a terminal, with no line of a failed attempt before it, and completes the first; the next rotation is made.
#   8. an identifier without witnesses, whose threshold is 0, is rotated as before (keripy makes no identifier with witnesses and a threshold of 0).
# Not covered: one witness silent while two answer, and a delegated identifier.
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
trap '[ -z "$witnesses" ] || { kill -CONT "$witnesses"; kill "$witnesses"; } 2>/dev/null || true; rm -rf "$work"' EXIT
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

# An identifier without witnesses has a threshold of 0 and no receipts to wait for: it rotates, and rotates again.
printf '{"transferable":true,"wits":[],"toad":0,"icount":1,"isith":"1","ncount":1,"nsith":"1"}' > bare.json
run incept --name check --alias bare --passcode "$passcode" --file "$work/bare.json"
run rotate --name check --alias bare --passcode "$passcode"
run rotate --name check --alias bare --passcode "$passcode"
run status --name check --alias bare --passcode "$passcode"
bare=$(sed -n 's/^Seq No:[[:space:]]*//p; s/^Threshold:[[:space:]]*//p; s/^Count:[[:space:]]*//p' last.log | tr -d '\r' | paste -sd ' ')
[ "$bare" = "2 0 0" ] || die "an identifier without witnesses, rotated twice: sequence number, witnesses and threshold are '$bare', not '2 0 0': $(cat last.log)"
echo "an identifier without witnesses is rotated twice: sequence number, witnesses and threshold $bare"

# A rotation stopped while the witnesses did not answer leaves an event with no receipt. A second rotation would leave the identifier stuck, since the
# witnesses have not seen the first one: it is refused, and `kli witness submit` completes the first.
receipts() { # receipts: the sequence number and the receipts of the last event of the identifier `again`, as kli status prints them
  run status --name check --alias again --passcode "$passcode"
  sed -n 's/^Seq No:[[:space:]]*//p; s/^Receipts:[[:space:]]*//p' last.log | tr -d '\r' | paste -sd ' '
}
expect_receipts() { # expect_receipts "SEQUENCE RECEIPTS" WHAT
  local got
  got=$(receipts)
  [ "$got" = "$1" ] || die "$2: sequence number and receipts are '$got', not '$1'"
  echo "$2: sequence number and receipts $got"
}
run incept --name check --alias again --passcode "$passcode" --file "$work/incept.json"
expect_receipts "0 3" "a second identifier, witnessed"

# the witnesses take the connection and do not answer
kill -STOP "$witnesses"
rc=0
timeout 45 "$kli" rotate --name check --alias again --passcode "$passcode" > stopped.log 2>&1 || rc=$?
kill -CONT "$witnesses"
[ "$rc" = 124 ] || die "the rotation of a witness pool that does not answer ended with $rc instead of hanging: $(tail -5 stopped.log)"
expect_receipts "1 0" "a rotation that was stopped"

rc=0
timeout 45 "$kli" rotate --name check --alias again --passcode "$passcode" > refused.log 2>&1 || rc=$?
[ "$rc" != 0 ] && [ "$rc" != 124 ] || die "a second rotation after a stopped one was not refused (exit $rc): $(tail -5 refused.log)"
grep -qF 'kli witness submit --name check --alias again' refused.log || die "the refusal does not name the kli witness submit line: $(cat refused.log)"
expect_receipts "1 0" "the refused rotation moved nothing"

# at a terminal, as the person types it: the passcode is asked once, at once
mkfifo keys
: > submit.log
timeout 120 script -qec "'$kli' witness submit --name check --alias again" /dev/null < keys > submit.log 2>&1 &
submit=$!
exec 4> keys
for _ in $(seq 120); do
  ! grep -q 'Passcode:' submit.log || break
  sleep 0.5
done
grep -q 'Passcode:' submit.log || die "kli witness submit asked no passcode: $(cat submit.log)"
printf '%s\n' "$passcode" >&4
rc=0
wait "$submit" || rc=$?
exec 4>&-
[ "$rc" = 0 ] || die "kli witness submit ended with $rc: $(cat submit.log)"
! grep -qE 'Last seed missing|Valid passcode required' submit.log || die "kli witness submit prints keripy's two lines of a failed attempt before it asks: $(cat submit.log)"
[ "$(grep -o 'Passcode:' submit.log | wc -l)" = 1 ] || die "kli witness submit asked the passcode more than once: $(cat submit.log)"
! grep -qF "$passcode" submit.log || die "the passcode is in what kli witness submit printed"
expect_receipts "1 3" "kli witness submit completes the stopped rotation"

run rotate --name check --alias again --passcode "$passcode"
expect_receipts "2 3" "a rotation after that is made"
