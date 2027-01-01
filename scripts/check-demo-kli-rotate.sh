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
#   9. the line the refusal names, typed as it stands, parses for an alias and a keystore that start with a dash;
#  10. a passcode keripy cannot read is not printed, wherever keripy takes one in (first and second ask, --passcode, kli init), and what works without the guard
#      is still taken: hyphens, _ + and /, no passcode at all.
#  11. with 2 of 3 receipts, one witness having been silent, the rotation is made after one line that names `kli witness submit`, with no refusal; with all
#      three, and with no witnesses, there is no such line.
# Not covered: a delegated identifier.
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
silent_witness=
trap 'for pid in $witnesses $silent_witness; do kill -CONT "$pid"; kill "$pid"; done 2>/dev/null || true; rm -rf "$work"' EXIT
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
silent() { # silent LOG WHAT TYPED...: nothing of what was typed is in LOG. The shell looks by itself, before any failure can print the log.
  local text what=$2 typed
  text=$(< "$1")
  shift 2
  for typed in "$@"; do
    [[ $text != *"$typed"* ]] || die "$what: what was typed was printed"
  done
}
at_a_terminal() { # at_a_terminal LOG ARGUMENTS ANSWER...: kli at a terminal, each ANSWER typed when the next passcode prompt shows; sets rc
  local log=$1 arguments=$2 asked=0 answer child
  shift 2
  rm -f keys
  mkfifo keys
  : > "$log"
  timeout 120 script -qec "'$kli' $arguments" /dev/null < keys > "$log" 2>&1 &
  child=$!
  exec 4> keys
  for answer in "$@"; do
    asked=$((asked + 1))
    for _ in $(seq 120); do
      [ "$(grep -oE 'Passcode:|Re-enter passcode:' "$log" | wc -l)" -lt "$asked" ] && kill -0 "$child" 2>/dev/null || break
      sleep 0.5
    done
    sleep 0.5
    if kill -0 "$child" 2>/dev/null; then printf '%b\n' "$answer" >&4; fi
  done
  rc=0
  wait "$child" || rc=$?
  exec 4>&-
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

# A rotation stopped while the witnesses did not answer leaves an event with no receipt. A second rotation can leave the identifier stuck, since the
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

# a keystore and an alias that start with a dash, which the command named in the refusal has to carry
run init --name check --base=-blue --passcode "$passcode" --config-dir "$work/conf" --config-file local
run incept --name check --base=-blue --alias=-alice --passcode "$passcode" --file "$work/incept.json"

# the witnesses take the connection and do not answer
kill -STOP "$witnesses"
timeout 45 "$kli" rotate --name check --alias again --passcode "$passcode" > stopped.log 2>&1 &
first=$!
timeout 45 "$kli" rotate --name check --base=-blue --alias=-alice --passcode "$passcode" > stopped-dash.log 2>&1 &
second=$!
rc=0
wait "$first" || rc=$?
dash=0
wait "$second" || dash=$?
kill -CONT "$witnesses"
[ "$rc" = 124 ] || die "the rotation of a witness pool that does not answer ended with $rc instead of hanging: $(tail -5 stopped.log)"
[ "$dash" = 124 ] || die "the rotation of the identifier -alice ended with $dash instead of hanging: $(tail -5 stopped-dash.log)"
expect_receipts "1 0" "a rotation that was stopped"

rc=0
timeout 45 "$kli" rotate --name check --alias again --passcode "$passcode" > refused.log 2>&1 || rc=$?
[ "$rc" != 0 ] && [ "$rc" != 124 ] || die "a second rotation after a stopped one was not refused (exit $rc): $(tail -5 refused.log)"
grep -qF 'kli witness submit --name check --alias again' refused.log || die "the refusal does not name the kli witness submit line: $(cat refused.log)"
expect_receipts "1 0" "the refused rotation moved nothing"

rc=0
timeout 45 "$kli" rotate --name check --base=-blue --alias=-alice --passcode "$passcode" > refused-dash.log 2>&1 || rc=$?
[ "$rc" != 0 ] && [ "$rc" != 124 ] || die "a second rotation of -alice after a stopped one was not refused (exit $rc): $(tail -5 refused-dash.log)"
named=$(grep -o '`[^`]*witness submit[^`]*`' refused-dash.log | tr -d '`') || die "the refusal of -alice names no kli witness submit line: $(cat refused-dash.log)"
# as it stands, with the passcode given for the prompt: the word `kli` is the program under test, and a line that names another program runs that one
export kli passcode
# shellcheck disable=SC2016
timeout 120 bash -c 'kli() { "$kli" "$@"; }; eval "$1 --passcode \"\$passcode\""' _ "$named" > last.log 2>&1 || die "the named line did not run: $named: $(tail -5 last.log)"
run status --name check --base=-blue --alias=-alice --passcode "$passcode"
grep -q '^Receipts:[[:space:]]*3' last.log || die "the named line, typed as it stands, did not complete the rotation of -alice: $(cat last.log)"
echo "the named line, typed as it stands, completes the rotation of an identifier and a keystore that start with a dash: $named"

# at a terminal, as the person types it: the passcode is asked once, at once
at_a_terminal submit.log "witness submit --name check --alias again" "$passcode"
silent submit.log "kli witness submit" "$passcode"
[ "$rc" = 0 ] || die "kli witness submit ended with $rc: $(cat submit.log)"
! grep -qE 'Last seed missing|Valid passcode required' submit.log || die "kli witness submit prints keripy's two lines of a failed attempt before it asks: $(cat submit.log)"
[ "$(grep -o 'Passcode:' submit.log | wc -l)" = 1 ] || die "kli witness submit asked the passcode more than once: $(cat submit.log)"
expect_receipts "1 3" "kli witness submit completes the stopped rotation"

run rotate --name check --alias again --passcode "$passcode"
expect_receipts "2 3" "a rotation after that is made"

# A passcode keripy cannot read comes back, in clear, in keripy's own error. The shell ends before that, with one line, and shows nothing of what was typed.
spaced='Qz7a Kp3m Xv9d Tr5n W'
refused() { # refused LOG WHAT TYPED...: the run ended with the shell's line, and nothing typed is in it
  silent "$@"
  [ "$rc" != 0 ] || die "$2 was taken"
  grep -qF 'ERR: that is not a passcode' "$1" || die "$2 did not end with the shell's line: $(cat "$1")"
  echo "$2: refused, and not printed"
}
groups=(Qz7a Kp3m Xv9d Tr5n)
for command in "status --name check --alias again" "witness submit --name check --alias again"; do
  at_a_terminal typed.log "$command" "$spaced"
  refused typed.log "kli $command, a passcode typed with spaces" "${groups[@]}"
done
# keripy asks again by itself after a wrong one
at_a_terminal retry.log "status --name check --alias again" zzzzzzzzzzzzzzzzzzzzz "$spaced"
refused retry.log "a passcode with spaces at keripy's second ask" "${groups[@]}"
rc=0
timeout 120 "$kli" status --name check --alias again --passcode "$spaced" > argument.log 2>&1 || rc=$?
refused argument.log "a passcode with spaces given with --passcode" "${groups[@]}"
at_a_terminal init.log "init --name fresh --config-dir '$work/conf' --config-file local" "$spaced" "$spaced"
refused init.log "a passcode with spaces at kli init" "${groups[@]}"
at_a_terminal short.log "status --name check --alias again" Qz7aKp3m
refused short.log "a passcode that is too short" Qz7aKp3m
at_a_terminal bytes.log "status --name check --alias again" 'Qz7aKp3m\0351Xv9dTr5nWq8uL0'
refused bytes.log "a passcode with a byte that is not text" Qz7aKp3m Xv9dTr5nWq8uL0
# the name whose creation was refused is still free
run init --name fresh --passcode "$passcode" --config-dir "$work/conf" --config-file local
run incept --name fresh --alias fresh --passcode "$passcode" --file "$work/incept.json"

# nothing that works without the guard is refused: hyphens between the groups, the two other characters keripy reads, and a keystore with no passcode
at_a_terminal hyphens.log "status --name check --alias again" 01234-56789-abcde-fghij-k
[ "$rc" = 0 ] && grep -q '^Identifier:' hyphens.log || die "a passcode typed with hyphens was not taken (exit $rc): $(cat hyphens.log)"
marks=0123456789_+/abcdefgh
run init --name marks --passcode "$marks" --config-dir "$work/conf" --config-file local
run incept --name marks --alias marks --passcode "$marks" --file "$work/incept.json"
run init --name open --nopasscode --config-dir "$work/conf" --config-file local
at_a_terminal open.log "incept --name open --alias open --file '$work/incept.json'" ''
[ "$rc" = 0 ] || die "a keystore without a passcode was not opened with an empty one (exit $rc): $(cat open.log)"
echo "a passcode with hyphens, with _ + and /, and none at all are taken as before"

# The threshold met and one receipt missing: the rotation is made, after one line. The third witness is a process of its own here, so that it alone can be
# paused; wan and wil stay in the pool's process.
missing='a witness may have missed it, and this rotation may hang'
rotated() { # rotated NAME ALIAS OPTIONS...: a rotation that succeeds, its standard error kept apart; said is 1 when the line is on it
  local name=$1 alias=$2
  shift 2
  timeout 120 "$kli" rotate --name "$name" --alias "$alias" --passcode "$passcode" "$@" > rotated.log 2> warned.log || die "kli rotate of $alias failed: $(tail -5 rotated.log warned.log)"
  said=0
  ! grep -qF "$missing" warned.log || said=1
}
rotated check bare
[ "$said" = 0 ] || die "an identifier without witnesses is told of a missing receipt: $(cat warned.log)"
printf '{"silent":{"dt":"2026-01-01T00:00:00.000000+00:00","curls":["tcp://127.0.0.1:5650/","http://127.0.0.1:5651/"]},"dt":"2026-01-01T00:00:00.000000+00:00","iurls":[]}' \
  > scripts/keri/cf/main/silent.json
PYTHONUNBUFFERED=1 "$kli" witness start --name silent --alias silent --tcp 5650 --http 5651 --config-dir "$work/scripts" --config-file silent > silent.log 2>&1 &
silent_witness=$!
for _ in $(seq 120); do
  if (exec 3<> "/dev/tcp/127.0.0.1/5651") 2>/dev/null; then break; fi
  sleep 0.5
done
third=$(sed -n 's/^Witness silent : //p' silent.log)
[ -n "$third" ] || die "the witness of its own did not start: $(tail -5 silent.log)"
printf '{"dt":"2026-01-01T00:00:00.000000+00:00","iurls":["http://127.0.0.1:5642/oobi/%s/controller","http://127.0.0.1:5643/oobi/%s/controller","http://127.0.0.1:5651/oobi/%s/controller"]}' \
  "$wan" "$wil" "$third" > conf/keri/cf/half.json
printf '{"transferable":true,"wits":["%s","%s","%s"],"toad":2,"icount":1,"isith":"1","ncount":1,"nsith":"1"}' "$wan" "$wil" "$third" > half.json
run init --name half --passcode "$passcode" --config-dir "$work/conf" --config-file half
run incept --name half --alias half --passcode "$passcode" --file "$work/half.json"
rotated half half
[ "$said" = 0 ] || die "a rotation after an event with all its receipts is told of a missing one: $(cat warned.log)"
kill -STOP "$silent_witness"
rc=0
timeout 45 "$kli" rotate --name half --alias half --passcode "$passcode" > half-stopped.log 2>&1 || rc=$?
kill -CONT "$silent_witness"
[ "$rc" = 124 ] || die "the rotation with one silent witness ended with $rc instead of hanging: $(tail -5 half-stopped.log)"
run status --name half --alias half --passcode "$passcode"
grep -q '^Receipts:[[:space:]]*2' last.log || die "one silent witness did not leave two receipts: $(cat last.log)"
# the witness is cut, so the rotation ends: it shows that the line neither refuses nor changes the exit status
rotated half half --witness-cut "$third" --toad 2
[ "$said" = 1 ] || die "a rotation on top of an event with 2 of 3 receipts says nothing: $(cat warned.log)"
grep -qF 'kli witness submit --name half --alias half' warned.log || die "the line does not name the kli witness submit line: $(cat warned.log)"
grep -q '^New Sequence No\.[[:space:]]*3' rotated.log || die "the rotation after the line was not made: $(cat rotated.log)"
echo "a rotation with 2 of 3 receipts is made, after one line: $(cat warned.log)"
kill "$silent_witness"
silent_witness=
