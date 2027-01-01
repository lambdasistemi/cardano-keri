#!/usr/bin/env bash
# The user guide's deploy / register / fold workflow (docs/user/registry-journey.md) against the packaged ckeri.
#   check-registry-journey-guide.sh PACKAGED_CKERI [GUIDE.md] [RECEIPT_DIRECTORY] [OLD_GUIDE.md]
#
# Three things are exercised, on the guide's own text, and none may be satisfied by a shell failure that happens before ckeri is reached:
#   1. the argument construction on the PACKAGED command. Every `"$ckeri" ...` command of the guide's bash blocks is run in the shell the guide builds its argument arrays in, with the
#      variables the guide establishes before it, against an unreachable provider and missing
#      vaults and blueprint. A spy in front of the packaged command logs each invocation: a command that never reached ckeri (an unbound variable, a failed expansion) FAILS the check. A
#      command that reached it must be accepted by its reader and stop at the expected DOWNSTREAM refusal: the write commands (deploy, register, fold, advance) at "cannot read the vault
#      file" before any transaction, the read (checkpoint) at "blueprint-unreadable". Controls: the guide's fold with a retired flag appended reaches the same reader and exits 2 with
#      "is not a flag ckeri reads"; the old guide's commands all reach it and its deploy, register and advance are refused.
#   2. the receipt parser, the hand-over and the closing comparisons, by replay: the blocks run in order, to the last one (the closing field()/checkpoint comparisons included), with a
#      stand-in `ckeri` that answers each command with the REAL receipt the packaged command printed on the devnet (RECEIPT_DIRECTORY) and a representative advance receipt. Each block
#      leaves a marker; every command must have been invoked; the stand-in records the arguments of the fold: they must hold no `--pending` and no reference of the registrant (the booking output of the receipt), and
#      they must name Bob's own vault and the registry's state token, and the same arguments handed to the packaged fold must reach its reader. Controls: the old
#      guide's blocks stop before the fold with an empty reference; with a successor reference in the closing read that differs from the advance receipt's, the replay fails AT the
#      closing block (every block before it ran, it did not).
#   3. what Bob reads: every command that writes or signs, in the shell and the console blocks, is one party's, and none of Bob's names a value or a receipt of Alice's commands.
# The folder is given no reference (https://github.com/lambdasistemi/cardano-keri/issues/631): the fold finds the booked request on the chain, and the guide must say so by not naming one.
# The replay is not a live run: ckeri answers from retained receipts (the deploy receipt of one devnet run, the booking and fold receipts of another), kli is stubbed and the advance
# receipt is representative.
set -uo pipefail
unset pending STATE_TOKEN
ckeri_bin=${1:?usage: check-registry-journey-guide.sh PACKAGED_CKERI [GUIDE.md] [RECEIPT_DIRECTORY] [OLD_GUIDE.md]}
here=$(cd "$(dirname "$0")" && pwd)
guide=${2:-$here/../docs/user/registry-journey.md}
receipts=${3:-$here/../offchain/deployment-test/fixtures/guide-receipts}
old_guide=${4:-}
receipts=$(cd "$receipts" && pwd)
ckeri_bin=$(readlink -f "$ckeri_bin")
[[ -z $old_guide ]] || old_guide=$(readlink -f "$old_guide")
guide=$(readlink -f "$guide")
failed=0
check() { # check DESCRIPTION CONDITION-EXIT-STATUS
  if [[ $2 -eq 0 ]]; then printf 'ok   %s\n' "$1"; else printf 'FAIL %s\n' "$1" >&2; failed=$((failed + 1)); fi
}
# the refusal a write command prints for a vault that is not there: it says it came before any transaction, then which vault, then why
vault_refusal_before_any_transaction() { [[ $1 == *"before any transaction: "*"cannot read the vault file"* ]]; }
work=${CHECK_WORK:-$(mktemp -d)}
[[ -n ${CHECK_WORK:-} ]] || trap 'rm -rf "$work"' EXIT

for f in deploy-vault-receipt.json register-receipt-after-the-key-file-route.json fold-receipt-after-the-key-file-route.json checkpoint-after-fold-after-the-key-file-route.txt checkpoint-after-advance-after-the-key-file-route.txt; do
  [[ -s $receipts/$f ]] || { printf 'FAIL the real receipt %s is missing from %s\n' "$f" "$receipts" >&2; exit 1; }
done
real_booking=$(jq -r '."booking-output" // empty' "$receipts/register-receipt-after-the-key-file-route.json")
real_token=$(jq -r '.stateToken // empty' "$receipts/deploy-vault-receipt.json")
real_aid=$(sed -n 's/^identifier: //p' "$receipts/checkpoint-after-fold-after-the-key-file-route.txt")
[[ $real_booking =~ ^[0-9a-f]{64}#[0-9]+$ && $real_token =~ ^[0-9a-f]{56}\.[0-9a-f]{64}$ && -n $real_aid ]]
check "the retained real receipts carry the booking output (a transaction id and index), the registry's state token and the identifier" $?
before_output=$(sed -n 's/^checkpoint-output: //p' "$receipts/checkpoint-after-fold-after-the-key-file-route.txt")
successor_output=$(printf 'd%.0s' {1..64})#1
other_output=$(printf 'e%.0s' {1..64})#1

# the fenced bash blocks of a guide that build the argument arrays, run the packaged command or compare the output references (the closing block), in order, without the ones that build,
# start a chain or write wallet commands; each kept block is followed by a marker line
blocks() { # blocks GUIDE OUTPUT
  awk '
    /^```bash$/ { inblock = 1; buf = ""; keep = 0; next }
    /^```$/ && inblock { if (keep && buf !~ /nix build/ && buf !~ /^devnet / && buf !~ /\ndevnet /) { printf "%s", buf; printf "printf x >>\"${REPLAY_MARKERS:-/dev/null}\"\n" } inblock = 0; next }
    inblock { buf = buf $0 "\n"; if ($0 ~ /"\$ckeri"/ || $0 ~ /^chain=\(/ || $0 ~ /^field\(\)/) keep = 1 }
  ' "$1" >"$2"
}
# the ckeri commands of a block file, each statement joined over its continuation lines and cut before a pipe to tee
statements() { # statements BLOCKS
  awk '
    /"\$ckeri"/ { stmt = ""; collecting = 1 }
    collecting { line = $0; sub(/[[:space:]]*\\$/, "", line); stmt = stmt " " line; if ($0 !~ /\\$/) { sub(/ \| tee [^ ]*/, "", stmt); print stmt; collecting = 0 } }
  ' "$1"
}
environment() { # the variables the guide asks its reader to set (and the reference its booking step extracts), pointing nowhere
  cat <<ENV
export KOIOS_URL=http://127.0.0.1:9/api/v1 NETWORK_TIME=$work/no-network-time
export ALICE_ADDRESS=addr_test1alice BOB_ADDRESS=addr_test1bob ALICE_VAULT=$work/alice.vault BOB_VAULT=$work/bob.vault
export ALICE_PASSPHRASE_FILE=/dev/null BOB_PASSPHRASE_FILE=/dev/null MAX_EQUIVOCATORS=1 AID=$real_aid
blueprint=$work/no-blueprint
STATE_TOKEN=$real_token
pending=$real_booking
ENV
}

# the spy in front of the packaged command: it logs the invocation and runs the packaged command unchanged
cat >"$work/ckeri-spy" <<SPY
#!/usr/bin/env bash
printf '%s\n' "\$*" >>"$work/spy.log"
exec "$ckeri_bin" "\$@"
SPY
chmod +x "$work/ckeri-spy"

# --- 1. the argument construction on the packaged command ---------------------------------------------------------------------------------------------------------------------------------
refusal_markers() { [[ $1 == *"is not a flag ckeri reads"* || $1 == *"is not accepted by"* || $1 == *"Unrecognised args"* || $1 == *"Usage: ckeri"* ]]; }
statement_files() { # statement_files GUIDE LABEL: the blocks, the statements and the arrays of a guide
  blocks "$1" "$work/$2.blocks"
  statements "$work/$2.blocks" >"$work/$2.statements"
  sed -n '/^chain=(/p;/^release=(/p;/^records=(/p;/^alice=(/p;/^bob=(/p' "$work/$2.blocks" >"$work/$2.arrays"
}
run_statement() { # run_statement LABEL STATEMENT: sets st_out, st_rc and st_calls (how many times ckeri was reached)
  local label=$1 line=$2 before after
  before=$(wc -l <"$work/spy.log")
  st_out=$(
    cd "$work" || exit 1
    export ckeri=$work/ckeri-spy
    # shellcheck disable=SC1090
    source <(environment)
    set -u
    eval "$(cat "$work/$label.arrays")"
    eval "$line" 3</dev/null 2>&1
  )
  st_rc=$?
  after=$(wc -l <"$work/spy.log")
  st_calls=$((after - before))
}
: >"$work/spy.log"
statement_files "$guide" new
n=0
problems=0
while IFS= read -r line; do
  [[ -n $line ]] || continue
  n=$((n + 1))
  run_statement new "$line"
  if [[ $st_calls -ne 1 ]]; then
    problems=$((problems + 1))
    printf '     new: the command never reached ckeri (shell failure before it, exit %s): %s\n' "$st_rc" "$(printf '%s' "$st_out" | head -c 160 | tr '\n' ' ')"
  elif refusal_markers "$st_out" || [[ $st_rc -eq 2 ]]; then
    problems=$((problems + 1))
    printf '     new: refused by the reader (exit %s): %s\n' "$st_rc" "$(printf '%s' "$st_out" | head -c 160 | tr '\n' ' ')"
  elif [[ $line == *'"$ckeri" checkpoint'* ]]; then
    [[ $st_rc -eq 1 && $st_out == *"blueprint-unreadable"* ]] || { problems=$((problems + 1)); printf '     new: not the expected downstream refusal (blueprint-unreadable): exit %s: %s\n' "$st_rc" "$(printf '%s' "$st_out" | head -c 200 | tr '\n' ' ')"; }
  else
    [[ $st_rc -eq 10 ]] && vault_refusal_before_any_transaction "$st_out" || { problems=$((problems + 1)); printf '     new: not the expected downstream refusal (missing vault): exit %s: %s\n' "$st_rc" "$(printf '%s' "$st_out" | head -c 200 | tr '\n' ' ')"; }
  fi
done <"$work/new.statements"
[[ $n -ge 6 && $problems -eq 0 ]]
check "every ckeri command of the guide ($n: deploy, register, fold, advance, checkpoint reads) REACHES the packaged command, is accepted by its reader and stops at the expected downstream refusal (missing vault, blueprint-unreadable); the replayed reference is the retained booking-output" $?
fold_line=$(grep 'registry fold' "$work/new.statements" | head -1)
run_statement new "$fold_line --release-identity $work/release.json"
[[ $st_calls -eq 1 && $st_rc -eq 2 && $st_out == *"--release-identity is not a flag ckeri reads"* ]]
check "CONTROL: the guide's fold with a retired flag appended REACHES the same packaged reader and exits 2: '--release-identity is not a flag ckeri reads'" $?
run_statement new "$fold_line"
[[ $st_calls -eq 1 && $st_rc -eq 10 && $st_out == *"registry fold refused by the command, before any transaction: $work/bob.vault: cannot read the vault file"* ]]
check "the guide's fold, as written (it names no --pending), reaches the packaged fold and stops at the expected missing-Bob-vault refusal before any transaction" $?
if [[ -n $old_guide ]]; then
  statement_files "$old_guide" old
  old_refused=0
  old_reached=0
  old_n=0
  while IFS= read -r line; do
    [[ -n $line ]] || continue
    old_n=$((old_n + 1))
    run_statement old "$line"
    [[ $st_calls -eq 1 ]] && old_reached=$((old_reached + 1))
    if [[ $st_calls -eq 1 ]] && { refusal_markers "$st_out" || [[ $st_rc -eq 2 ]]; }; then
      old_refused=$((old_refused + 1))
      printf '     old: refused by the package (exit %s): %s\n' "$st_rc" "$(printf '%s' "$st_out" | head -c 150 | tr '\n' ' ')"
    fi
  done <"$work/old.statements"
  [[ $old_n -ge 1 && $old_reached -eq $old_n && $old_refused -ge 3 ]]
  check "CONTROL: the old guide's $old_n commands all reach the packaged command and $old_refused are refused by its reader (retired --release-identity, --funding-address)" $?
fi

# --- 2. the receipt parser, the hand-over and the closing comparisons, by replay ----------------------------------------------------------------------------------------------------------
cat >"$work/standin" <<STANDIN
#!/usr/bin/env bash
printf '%s\n' "\$*" >>"$work/standin.calls"
case "\$1 \$2" in
  "registry deploy") cat "$receipts/deploy-vault-receipt.json" ;;
  "registry register") printf '%s\n' "\$@" >"$work/register.args"; cat "$receipts/register-receipt-after-the-key-file-route.json" ;;
  "registry fold") printf '%s\n' "\$@" >"$work/fold.args"; cat "$receipts/fold-receipt-after-the-key-file-route.json" ;;
  "registry advance") printf '%s\n' "\$@" >"$work/advance.args"; touch "$work/advanced"; jq -n --arg spent "$before_output" --arg ok "$successor_output" '{"checkpoint-spent": \$spent, "sequence": "0 -> 1", "advance-transaction": "$(printf 'c%.0s' {1..64})", "checkpoint-output": \$ok, "advance-fee": "400000"}' ;;
esac
if [[ \$1 == checkpoint ]]; then
  if [[ \$* == *--qualified-export* || -e "$work/advanced" ]]; then
    shown=$successor_output
    [[ -n \${STANDIN_SUCCESSOR_DIFFERS:-} && \$* != *--qualified-export* ]] && shown=$other_output
    sed "s/^checkpoint-output: .*/checkpoint-output: \$shown/" "$receipts/checkpoint-after-advance-after-the-key-file-route.txt"
  else
    cat "$receipts/checkpoint-after-fold-after-the-key-file-route.txt"
  fi
fi
exit 0
STANDIN
chmod +x "$work/standin"
replay() { # replay GUIDE LABEL [differs]: the guide's blocks in order, ckeri the stand-in, kli a no-op; sets replay_rc and replay_markers
  local file=$1 label=$2 differs=${3:-}
  rm -f "$work/register.args" "$work/fold.args" "$work/advance.args" "$work/advanced" "$work/standin.calls" "$work/$label.markers"
  blocks "$file" "$work/$label.run.blocks"
  (
    cd "$work" || exit 1
    export ckeri=$work/standin REPLAY_MARKERS=$work/$label.markers
    [[ -z $differs ]] || export STANDIN_SUCCESSOR_DIFFERS=1
    # shellcheck disable=SC1090
    source <(environment)
    unset pending STATE_TOKEN
    kli() { printf 'stub export\n'; }
    mkdir -p "$work/guide-run-$label" && cd "$work/guide-run-$label" || exit 1
    printf 'stub\n' >inception.cesr
    printf 'stub\n' >rotation.cesr
    reads_dir=$work/reads-$label
    mkdir -p "$reads_dir"
    set -euo pipefail
    # shellcheck disable=SC1090
    source "$work/$label.run.blocks"
    # the guide works in a directory of its own (and names it $work): keep the two reads it made
    cp before.txt after.txt "$reads_dir"/
  ) >"$work/$label.run.out" 2>"$work/$label.run.err"
  replay_rc=$?
  replay_markers=$(wc -c <"$work/$label.markers" 2>/dev/null | tr -d ' ')
  replay_markers=${replay_markers:-0}
}
blocks "$guide" "$work/new.count.blocks"
total_blocks=$(grep -c '^printf x >>' "$work/new.count.blocks")
closing_index=$(awk '/^field\(\)/ { print n + 1; exit } /^printf x >>/ { n++ }' "$work/new.count.blocks")
replay "$guide" new
[[ $replay_rc -eq 0 && $replay_markers -eq $total_blocks && $total_blocks -ge 8 && -n $closing_index ]]
check "the guide's blocks run to their end on the real receipts: all $total_blocks blocks (deploy, register, fold, reads, advance and the closing field()/checkpoint comparisons), exit $replay_rc, $replay_markers markers" $?
grep -q 'text_field checkpoint-output after.txt' "$work/new.run.blocks"
check "the closing comparisons of the output references are among the blocks that ran (the field()/text_field block comparing the advance receipt with before.txt and after.txt)" $?
# the reads before and after the advance show the identifier as the signed events say: the inception's witnesses and threshold at sequence 0, then, after the first rotation (the handover of the fixture:
# the key kept, the inception's witnesses cut, new ones added), exactly the witnesses and threshold that rotation names at sequence 1, as whole lines and none of the removed ones
handover_export=$here/../offchain/deployment-test/fixtures/keripy-joint-handover.cesr
inception_event=$(grep -a -o '{"v":"KERI[^}]*"t":"icp"[^}]*}' "$handover_export" | head -n 1)
rotation_event=$(grep -a -o '{"v":"KERI[^}]*"t":"rot"[^}]*"s":"1"[^}]*}' "$handover_export" | head -n 1)
inception_witnesses=$(jq -r '.b[]' <<<"$inception_event")
inception_threshold=$(jq -r '.bt' <<<"$inception_event")
added_witnesses=$(jq -r '.ba[]' <<<"$rotation_event")
removed_witnesses=$(jq -r '.br[]' <<<"$rotation_event")
rotation_threshold=$(jq -r '.bt' <<<"$rotation_event")
state_is() { # FILE SEQUENCE WITNESSES THRESHOLD: the file carries these lines, whole, and exactly these witness lines in this order
  grep -qxF "sequence-number: $2" "$1" && [[ $(sed -n 's/^witness: //p' "$1") == "$3" ]] && grep -qxF "witness-threshold: $4" "$1"
}
[[ -n $inception_witnesses && -n $added_witnesses && -n $removed_witnesses && -n $inception_threshold && -n $rotation_threshold ]]
check "the signed fixture names the witnesses and the threshold of its inception and of its first rotation (the handover the replayed reads are compared with)" $?
state_is "$work/reads-new/before.txt" 0 "$inception_witnesses" "$inception_threshold"
check "the read before the advance shows sequence-number 0, the inception's witnesses and its threshold" $?
none_kept() { # FILE WITNESSES: none of these witnesses is a line of the file
  local w
  while read -r w; do grep -qxF "witness: $w" "$1" && return 1; done <<<"$2"
  return 0
}
state_is "$work/reads-new/after.txt" 1 "$added_witnesses" "$rotation_threshold" && none_kept "$work/reads-new/after.txt" "$removed_witnesses"
check "the read after the advance shows sequence-number 1, exactly the witnesses and the threshold of the first rotation, and none of the witnesses it removed" $?
calls_missing=
for call in 'registry deploy' 'registry register' 'registry fold' 'registry advance' 'checkpoint'; do
  [[ $(grep -c "^$call" "$work/standin.calls" 2>/dev/null) -ge 1 ]] || { echo "     no call of '$call' reached the stand-in" >&2; calls_missing=1; }
done
[[ -z $calls_missing && $(grep -c '^checkpoint' "$work/standin.calls") -ge 3 ]]
check "every command of the guide was invoked by the replay (deploy, register, fold, advance, the three checkpoint reads): no block ended before ckeri" $?
[[ -s $work/fold.args ]] && ! grep -qx -e '--pending' "$work/fold.args" && ! grep -qF -e "$real_booking" -e "${real_booking%#*}" "$work/fold.args"
check "the arguments the replay recorded for Bob's fold hold no --pending and nothing of the registration receipt's booking-output ($real_booking); that the command then finds the request on the chain is shown by journey-independent-register, not by this replay" $?
[[ -s $work/fold.args ]] && [[ $(awk '$0 == "--signing-key-vault" { getline; print; exit }' "$work/fold.args") == "$work/bob.vault" ]] &&
  [[ $(awk '$0 == "--signing-key-vault" { getline; print; exit }' "$work/register.args") == "$work/alice.vault" ]]
check "Bob's fold uses Bob's own vault and the registration uses Alice's (two different wallets)" $?
fold_token=$(awk '$0 == "--state-token" { getline; print; exit }' "$work/fold.args" 2>/dev/null)
[[ $fold_token == "$real_token" ]]
check "the fold names the registry by the state token the guide extracted from the real deploy receipt" $?
! grep -q -- '--release-identity\|--reference-record\|--funding-address\|--request-deposit' "$work/fold.args" "$work/register.args"
check "no retired flag reaches the fold or the registration" $?
# the captured fold arguments, handed to the PACKAGED fold: the exact reference reaches the packaged reader, and only the missing vault stops it
mapfile -t fold_argv <"$work/fold.args"
packaged_out=$(cd "$work" && "$ckeri_bin" "${fold_argv[@]}" 3</dev/null 2>&1)
packaged_rc=$?
[[ ${#fold_argv[@]} -gt 4 && $packaged_rc -eq 10 && $packaged_out == *"registry fold refused by the command, before any transaction: $work/bob.vault: cannot read the vault file"* ]]
check "the fold arguments the replay captured, handed to the packaged ckeri, reach its reader and stop at the missing Bob vault before any transaction" $?
vault_refusal_before_any_transaction "$packaged_out" && ! vault_refusal_before_any_transaction "${packaged_out//before any transaction/}" && ! vault_refusal_before_any_transaction "${packaged_out//cannot read the vault file/}"
check "CONTROL: the vault refusal condition holds for the packaged fold's own refusal and fails when 'before any transaction' is removed from it, and when 'cannot read the vault file' is" $?
# the successor reference of the closing read differs from the advance receipt's: the replay fails AT the closing block
replay "$guide" mismatch differs
[[ $replay_rc -ne 0 && -n $closing_index && $replay_markers -eq $((closing_index - 1)) ]]
check "CONTROL: a successor reference in the closing read that differs from the advance receipt's fails the replay AT the closing comparisons (exit $replay_rc: $replay_markers blocks completed, the closing block is number $closing_index of $total_blocks)" $?

# --- 3. what Bob reads ---
# Roles meet only on the chain: Bob's commands name nothing that came from Alice. The bash, sh, shell and console blocks are read, in page order.
# Every command that writes or signs is one party's: any ckeri command that is not one of the reading forms below, and any command with a writing subcommand or an array whatever the binary
# is called. It carries exactly one of the arrays ${alice[@]} and ${bob[@]}, and names no vault, passphrase file or address of the other.
# Exceptions, all of them:
#   - reading forms, which write and sign nothing: checkpoint, status, attestation read, wallet bundle, --help, --version, each without a signing-key or passphrase flag;
#   - a staged write (--wallet-address with --bundle) signs nothing and carries no array: its party is the address variable it names;
#   - `wallet sign BUNDLE` carries no array: its party is the vault variable it names;
#   - `wallet submit BUNDLE` carries no key: its party is Alice's when the bundle is Alice's file, and it is refused otherwise.
# What is Alice's stays Alice's: her vault, passphrase file, address and array, every file one of her commands writes, and every variable or file made from a command that names one of
# these. A variable or file made from something else is cleared. The registry's state token is the one value both name, its public name.
# The rule reads names, so a reference typed as a literal is not seen.
# Kept, refusing too much and never too little: an array spelled out as flags is refused though correct; a path with the same file name in another folder counts as Alice's; overwriting one of her files counts as reading it.
commands() { # commands GUIDE: every command of the shell and console blocks, one a line; a command goes on after a backslash and while a quote is open
  awk '
    function scan(s,   i, c, top) { # stack of what is open: p a parenthesis, d a double quote, q a single quote
      for (i = 1; i <= length(s); i++) {
        c = substr(s, i, 1); top = substr(stack, length(stack), 1)
        if (top == "q") { if (c == "\047") stack = substr(stack, 1, length(stack) - 1); continue }
        if (c == "\\") { i++; continue }
        if (c == "$" && substr(s, i + 1, 1) == "(") { stack = stack "p"; i++; continue }
        if (top == "d") { if (c == "\"") stack = substr(stack, 1, length(stack) - 1); continue }
        if (c == "\047") stack = stack "q"
        else if (c == "\"") stack = stack "d"
        else if (c == "(") stack = stack "p"
        else if (c == ")" && top == "p") stack = substr(stack, 1, length(stack) - 1)
        else if (c == "#" && (i == 1 || substr(s, i - 1, 1) ~ /[[:space:];]/)) return
      }
    }
    function end_of_block() { if (stack != "") print "quote-left-open: " stmt; else if (stmt != "") print stmt; stmt = ""; stack = "" }
    !inblock && /^[[:space:]]*```(bash|sh|shell|console)$/ { inblock = 1; console = ($0 ~ /console$/); indent = index($0, "`") - 1; stmt = ""; stack = ""; next }
    inblock && /^[[:space:]]*```$/ { inblock = 0; end_of_block(); next }
    !inblock { next }
    { line = substr($0, indent + 1) }
    console && stmt == "" && line !~ /^\$ / { next }
    { if (console) sub(/^\$ /, "", line)
      scan(line)
      more = (line ~ /\\$/); sub(/[[:space:]]*\\$/, "", line)
      stmt = stmt line " "
      if (!more && stack == "") { print stmt; stmt = "" } }
    END { end_of_block() }
  ' "$1"
}
bob_rule() { # bob_rule GUIDE: a "bob-rule:" line for each command that breaks the rule, then "seen ALICE_COMMANDS BOB_COMMANDS ALICE_VALUES"
  local line rest name file party a b alices receipt alice_files=" " alice_vars=" alice ALICE_VAULT ALICE_PASSPHRASE_FILE ALICE_ADDRESS " alice_commands=0 bob_commands=0 values=0
  local ckeri_word='(^|[[:space:];|&(])("\$ckeri"|"\$\{ckeri\}"|\$ckeri|\$\{ckeri\}|ckeri)[[:space:]]+'
  local reads_only='(checkpoint|status|attestation[[:space:]]+read|wallet[[:space:]]+bundle|--help|--version)([[:space:]]|$)'
  local writes='[[:space:]](registry[[:space:]]+(deploy|register|advance|fold|return|overlay|rules-package)|attestation[[:space:]]+(publish|mint|burn)|wallet[[:space:]]+(create|seal|sign|sign-tx|send|submit|local-overlay))([[:space:]]|$)'
  local key_flag='--(signing-key|passphrase)'
  local target='(>>?|[[:space:]]tee([[:space:]]+-a)?|--bundle|--qualified-export)[[:space:]]*"?([A-Za-z0-9_./-]+)'
  names() { [[ $1 =~ \$\{?($2)([^A-Za-z0-9_]|$) ]]; } # names LINE VARIABLE_PATTERN
  while IFS= read -r line; do
    if [[ $line == 'quote-left-open: '* ]]; then printf 'bob-rule: quote left open: %s\n' "${line#quote-left-open: }"; continue; fi
    alices='' receipt=''
    for name in $alice_vars; do names "$line" "$name" && alices=1; done
    for file in $alice_files; do [[ $line =~ (^|[^A-Za-z0-9_.-])"$file"([^A-Za-z0-9_.-]|$) ]] && alices=1 receipt=1; done
    party=
    if { [[ $line =~ $ckeri_word ]] && { [[ $line =~ $key_flag ]] || ! [[ $line =~ $ckeri_word$reads_only ]]; }; } || [[ $line =~ $writes || $line == *'"${alice[@]}"'* || $line == *'"${bob[@]}"'* ]]; then
      a='' b=''
      [[ $line == *'${alice[@]}'* ]] && a=1
      [[ $line == *'${bob[@]}'* ]] && b=1
      if [[ -z $a$b ]]; then
        if [[ $line == *--wallet-address* && $line == *--bundle* && ! $line =~ $key_flag ]]; then
          names "$line" ALICE_ADDRESS && a=1
          names "$line" BOB_ADDRESS && b=1
        elif [[ $line =~ [[:space:]]wallet[[:space:]]+sign[[:space:]] ]]; then
          names "$line" ALICE_VAULT && a=1
          names "$line" BOB_VAULT && b=1
        elif ! [[ $line =~ $key_flag ]] && [[ $line =~ [[:space:]]wallet[[:space:]]+submit[[:space:]]+([A-Za-z0-9_./-]+) ]]; then
          [[ $alice_files == *" ${BASH_REMATCH[1]} "* ]] && a=1
        fi
      fi
      if [[ -n $a && -z $b ]] && ! names "$line" 'BOB_(VAULT|PASSPHRASE_FILE|ADDRESS)'; then
        party=alice
        alice_commands=$((alice_commands + 1))
      elif [[ -n $b && -z $a ]] && ! names "$line" 'ALICE_(VAULT|PASSPHRASE_FILE|ADDRESS)'; then
        party=bob
        bob_commands=$((bob_commands + 1))
        [[ -z $alices ]] || printf 'bob-rule: reads Alice: %s\n' "$line"
      else
        printf 'bob-rule: no single party: %s\n' "$line"
      fi
    fi
    # variables: what the line assigns is Alice's when the line names something of hers, and is cleared when a plain assignment does not
    if [[ -n $alices ]]; then
      rest=$line
      while [[ $rest =~ (^|[[:space:];\&|\(\{])([A-Za-z_][A-Za-z0-9_]*)\+?= ]]; do
        name=${BASH_REMATCH[2]}
        rest=${rest#*"${BASH_REMATCH[0]}"}
        [[ $name == STATE_TOKEN || $alice_vars == *" $name "* ]] && continue
        alice_vars+="$name "
        [[ -z $receipt ]] || values=$((values + 1))
      done
      if [[ $line =~ (^|[[:space:];\&|\(\{])(read|mapfile|printf[[:space:]]+-v)[[:space:]]+([^\<\|\;]*) ]]; then
        for name in ${BASH_REMATCH[3]}; do
          if [[ $name =~ ^[A-Za-z_][A-Za-z0-9_]*$ && $alice_vars != *" $name "* ]]; then alice_vars+="$name "; fi
        done
      fi
    elif [[ $line =~ ^[[:space:]]*((export|local|declare|readonly)[[:space:]]+)?([A-Za-z_][A-Za-z0-9_]*)= && ${BASH_REMATCH[3]} != alice ]]; then
      alice_vars=${alice_vars/ ${BASH_REMATCH[3]} / }
    fi
    # files: what the line writes is Alice's when her command writes it or the line names something of hers, and is cleared when it is overwritten by another
    rest=$line
    while [[ $rest =~ $target ]]; do
      file=${BASH_REMATCH[3]} name=${BASH_REMATCH[1]}
      rest=${rest#*"${BASH_REMATCH[0]}"}
      if [[ $party == alice || -n $alices ]]; then
        [[ $alice_files == *" $file "* ]] || alice_files+="$file "
      elif [[ $name != '>>' ]]; then
        alice_files=${alice_files/ $file / }
      fi
    done
    if [[ -n $alices && $line =~ (^|[[:space:];\&|])(cp|mv|ln)[[:space:]].*[[:space:]]\"?([A-Za-z0-9_./-]+)\"?[[:space:]]*$ ]]; then
      alice_files+="${BASH_REMATCH[3]} "
    fi
  done < <(commands "$1")
  echo "seen $alice_commands $bob_commands $values"
}
rule_report=$(bob_rule "$guide")
read -r _ alice_commands bob_commands alice_values <<<"$(tail -n 1 <<<"$rule_report")"
grep '^bob-rule: ' <<<"$rule_report" >&2
! grep -q '^bob-rule: ' <<<"$rule_report" && [[ $alice_commands -gt 0 && $bob_commands -gt 0 && $alice_values -gt 0 ]]
check "every command that writes or signs is one party's ($alice_commands of Alice's, $bob_commands of Bob's), and none of Bob's names any of the $alice_values values read from Alice's receipts" $?

if [[ -n $old_guide ]]; then
  replay "$old_guide" old
  old_rc=$replay_rc
  old_pending=$(awk '$0 == "--pending" { getline; print; exit }' "$work/fold.args" 2>/dev/null)
  [[ $old_rc -ne 0 && -z $old_pending ]]
  check "CONTROL: the old guide's line-oriented parser reads nothing from the JSON registration receipt: the reference is empty, the guide stops (exit $old_rc) before any fold" $?
  sed -n 's/^booking-output: //p' "$receipts/register-receipt-after-the-key-file-route.json" | grep -q . && c=1 || c=0
  check "CONTROL: the old extraction (sed on a booking-output: line) yields an empty string on the real receipt" $c
fi
exit "$failed"
