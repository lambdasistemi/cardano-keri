#!/usr/bin/env bash
set -euo pipefail

# The tools this check runs: a missing one fails the check, it never skips an assertion.
for tool in rg grep sed awk realpath mktemp nix-store; do
  command -v "$tool" >/dev/null || { echo "check-ckeri-cli: required tool missing: $tool" >&2; exit 127; }
done

ckeri="$(realpath -- "${1:?usage: check-ckeri-cli.sh CKERI}")"
worktree="$(pwd -P)"
workspace="$(mktemp -d)"
trap 'rm -rf "$workspace"' EXIT
outside="$workspace/outside-checkout"
mkdir "$outside"

"$worktree/scripts/check-ckeri-closure-no-cli.sh" "$ckeri"

top_help="$("$ckeri" --help | sed 's/\x1b\[[0-9;]*m//g')"
# the command list names exactly the kept commands, as lines of the "Available commands" block; the five removed V1 commands are not listed (the control: each kept name is found by the same pattern)
for listed in status checkpoint registry attestation; do
  grep -qE "^  $listed +[A-Z]" <<<"$top_help" || { printf 'ckeri --help does not list the command %s\n' "$listed" >&2; exit 1; }
done
for removed in deploy register advance freeze top-up manifest board list payer; do
  if grep -qE "^  $removed +[A-Z]" <<<"$top_help"; then printf 'ckeri --help still lists the removed command %s\n' "$removed" >&2; exit 1; fi
done
"$ckeri" --help | grep -q "status"
"$ckeri" status --help | grep -q "AID"
"$ckeri" status --help | grep -q "CKERI_AID"

# A word that could be a provider address is never repeated with its user, password, query or fragment. Every row runs
# the built command on a whole line, so that the word is the only thing wrong with it, and reads the status, the first
# line and the whole output. All rows run before the script stops, so one run names every row that fails.
stray_home="$workspace/stray"
mkdir "$stray_home"
stray_failed=0
secret='https://user:SECRET-PW@example.invalid/path?probe=SECRET-QUERY#SECRET-FRAGMENT'
shown='https://example.invalid/path'
broken='https://user:SECRET-1/SECRET-2?SECRET-3#SECRET-4@example.invalid/path'
no_scheme='user:SECRET-PW@example.invalid/path'
hidden='(an address, not shown)'
read_line=(--aid x --koios-url https://one.invalid --network-magic 42)
some_token="$(printf '1%.0s' {1..56}).$(printf '1%.0s' {1..64})"

stray_variable=() # NAME=VALUE pairs the rows that follow run with
stray_run() { # stray_run ARGUMENT...: sets stray_output and stray_status
  stray_status=0
  stray_output="$(cd "$stray_home" && env -i HOME="$stray_home" "${stray_variable[@]}" "$ckeri" "$@" 2>&1 </dev/null)" || stray_status=$?
}
stray_wrong() { # stray_wrong WHY ARGUMENT...
  local why="$1"
  shift
  printf 'ckeri %s\n  %s (status %s):\n%s\n' "$*" "$why" "$stray_status" "$(sed 's/^/    /' <<<"$stray_output" | head -4)" >&2
  stray_failed=1
}
silent() { # silent STATUS ARGUMENT...: the status, and no secret anywhere
  local wanted="$1"
  shift
  stray_run "$@"
  if grep -q SECRET <<<"$stray_output"; then stray_wrong 'printed a secret part of an address' "$@"
  elif [[ "$stray_status" -ne "$wanted" ]]; then stray_wrong "should end with status $wanted" "$@"; fi
}
says() { # says STATUS FIRST_LINE ARGUMENT...: as 'silent', and the first line
  local wanted="$1" first="$2"
  shift 2
  stray_run "$@"
  if grep -q SECRET <<<"$stray_output"; then stray_wrong 'printed a secret part of an address' "$@"
  elif [[ "$stray_status" -ne "$wanted" || "${stray_output%%$'\n'*}" != "$first" ]]; then stray_wrong "should say '$first' and end with status $wanted" "$@"; fi
}

for verb in status checkpoint; do
  says 1 "ckeri: not a command ckeri supports: $verb $shown" "$verb" "${read_line[@]}" "$secret"
  says 1 "ckeri: --koios-ur is not a flag ckeri reads" "$verb" "${read_line[@]}" "--koios-ur=$secret"
  says 1 "ckeri: --koios-ur is not a flag ckeri reads" "$verb" "${read_line[@]}" --koios-ur "$secret"
  for flag in --aid --state-token --blueprint --config-file --qualified-export; do
    says 1 "ckeri: $flag is given twice: give it once" "$verb" "${read_line[@]}" "$flag" x "$flag" "$secret"
  done
  says 2 "ckeri: --koios-url is given twice: give it once" "$verb" "${read_line[@]}" --koios-url "$secret"
  says 2 "ckeri: --network-magic is given twice: give it once" "$verb" "${read_line[@]}" --network-magic "$secret"
  says 1 "ckeri: --yes is not a flag ckeri reads" "$verb" "${read_line[@]}" --yes "$secret"
done
says 1 "ckeri: not a command ckeri supports: status foo $shown bar" status "${read_line[@]}" foo "$secret" bar
says 1 "ckeri: not a command ckeri supports: status HTTPS://example.invalid/path" status "${read_line[@]}" 'HTTPS://user:SECRET-PW@example.invalid/path?probe=SECRET-QUERY'
says 1 "ckeri: not a command ckeri supports: status $hidden $hidden" status "${read_line[@]}" "$no_scheme" "$broken"
says 1 "ckeri: $hidden is not a flag ckeri reads" status "${read_line[@]}" "-x$secret"
silent 1 status "${read_line[@]}" --version "$secret"

# a word in the command's place: the sentence, then the available commands as before
says 1 "ckeri: not a command ckeri supports: $shown" "$secret"
[[ "$(sed -n 2p <<<"$stray_output")" == 'available commands:' ]] || stray_wrong 'should go on with the available commands' "$secret"
grep -q '^checkpoint: ' <<<"$stray_output" || stray_wrong 'should list the commands' "$secret"

# the shared wallet settings, read by every command that reaches the provider
says 2 "ckeri: --koios-url is given twice: give it once" registry fold "${read_line[@]:2}" --koios-url "$secret"
says 2 "ckeri: --network-magic is given twice: give it once" attestation read "${read_line[@]:2}" --network-magic "$secret"

# `--yes` answers the question register asks when a booking is already pending (#713): it takes no value, so a word after it is a stray word, shown
# without its secret parts, and no command that asks no question takes it
says 2 "ckeri: not a command ckeri supports: registry register $shown" registry register "${read_line[@]:2}" --state-token "$some_token" --blueprint none.json --signing-key no-key --kli-export none.cesr --yes "$secret"
for verb in deploy fold return advance lift settle; do
  says 2 "ckeri: --yes is not accepted by registry $verb" registry "$verb" "${read_line[@]:2}" --yes
done
# a switch takes no value: given one it is refused, and the value is not repeated
says 2 "ckeri: --yes takes no value" registry register "${read_line[@]:2}" --state-token "$some_token" "--yes=$secret"
says 2 "ckeri: --replace takes no value" registry use --state-token "$some_token" "--replace=$secret"
says 2 "ckeri: --help takes no value" status "${read_line[@]}" "--help=$secret"
says 2 "ckeri: --debug-optparse takes no value" checkpoint "${read_line[@]}" "--debug-optparse=$secret"
says 2 "ckeri: -h takes no value" status "${read_line[@]}" "-h$secret"

# refusals that repeat a file path, when the path given is an address
says 2 "ckeri: --config names an address, not a settings file" status "${read_line[@]}" --config "$secret"
says 2 "ckeri: the wallet configuration file does not exist: $shown" status "${read_line[@]}" --wallet-config "$secret"
says 1 "ckeri: blueprint-unreadable: $shown: no such file" status --aid ED9EB3sEfZ0Uu8wCzH2iXhRgyNUTqXzJ4bBRT8T1Hfu1 "${read_line[@]:2}" --state-token "$some_token" --blueprint "$secret"
for flag in --signing-key --signing-key-vault; do
  silent 10 registry fold "${read_line[@]:2}" --state-token "$some_token" --blueprint none.json "$flag" "$secret"
done
silent 10 registry fold "${read_line[@]:2}" --state-token "$some_token" --blueprint none.json --signing-key no-key --pending "$secret"
silent 10 registry return "${read_line[@]:2}" --state-token "$some_token" --blueprint none.json --signing-key no-key --request "$secret"

# An address is no settings file's name: every command that reads a settings file refuses it, named by the variable or
# reached through a link, and a request for help or for the version is answered all the same.
settings_readers=(status checkpoint 'registry deploy' 'registry register' 'registry advance' 'registry lift' 'registry claim' 'registry settle' 'registry fold'
  'registry return' 'registry overlay' 'registry rules-package' 'registry use' 'attestation publish' 'attestation mint'
  'attestation read' 'attestation burn' wallet 'wallet seal' 'wallet sign-tx' 'wallet bundle' 'wallet create'
  'wallet address' 'wallet local-overlay' 'wallet sign' 'wallet submit' 'wallet send')
refused_by_every_reader() { # refused_by_every_reader SENTENCE
  local command words
  for command in "${settings_readers[@]}"; do
    read -ra words <<<"$command"
    says 2 "ckeri: $1" "${words[@]}"
  done
}
answered_all_the_same() {
  local command words
  silent 0 --help
  silent 0 --version
  for command in "${settings_readers[@]}"; do
    read -ra words <<<"$command"
    silent 0 "${words[@]}" --help
  done
}
stray_variable=("SINGULAR_CONFIG=$secret")
refused_by_every_reader 'SINGULAR_CONFIG names an address, not a settings file'
answered_all_the_same
stray_variable=()
ln -s "$secret" "$stray_home/singular.json"
refused_by_every_reader 'singular.json is a link that leads to an address'
answered_all_the_same
rm "$stray_home/singular.json"

# an address given for another file, by a variable or an option, where ckeri says what went wrong
stray_variable=("CWT_CONFIG_FILE=$secret")
says 2 "ckeri: the wallet configuration file does not exist: $shown" status "${read_line[@]}"
says 2 "ckeri: the wallet configuration file does not exist: $shown" registry fold "${read_line[@]:2}"
for variable in CWT_SIGNING_KEY CWT_SIGNING_KEY_VAULT; do
  stray_variable=("$variable=$secret")
  silent 10 registry fold "${read_line[@]:2}" --state-token "$some_token"
done
stray_variable=()
silent 10 registry overlay "${read_line[@]:2}" --state-token "$some_token" --overlay-out "$secret"

# what stays as it was: a known option with no value, and two signers, which is no option given twice
says 1 "Unrecognised args: --qualified-export" status "${read_line[@]}" --qualified-export
says 2 "ckeri: Unrecognised args: --signing-key-vault b" registry fold "${read_line[@]:2}" --signing-key a --signing-key-vault b
# Behind dashes, a word that is no option's name is an address like any other, whole or cut at its "=".
like_an_option='--user:SECRET-PW=x@example.invalid/path?probe=SECRET-QUERY'
says 1 "ckeri: --$hidden is not a flag ckeri reads" status "${read_line[@]}" "$like_an_option"
says 2 "ckeri: --$hidden is not a flag ckeri reads" registry fold "${read_line[@]:2}" "$like_an_option"

# The switches the command-line library takes of its own: it reads such a line itself and prints what it finds there.
# The lines are the product of the command, the switch, where the switch stands, where the address stands and whether
# the line is complete, and none of them may print a part of the address or end with a status its kind of line does
# not end with, a time-out among them. Four run at a time.
keyed='https://SECRET-USER:SECRET-PW@example.invalid/path?probe=SECRET-QUERY#SECRET-FRAGMENT'
# no scheme, and a password holding "=": behind dashes it looks like an option with a value
keyed_like_an_option='--SECRET-USER:SECRET-PW=x@example.invalid/path?probe=SECRET-QUERY'
switch_lines() { # one line of words a case; no word holds a space
  local command switch position place line words rest
  for command in none status checkpoint registry 'registry deploy' 'registry status'; do
    for switch in --version --render-man-page --render-reference-documentation --render-nix-options \
      --bash-completion-script --zsh-completion-script --fish-completion-script --query-opt-env-conf-completion \
      --run-settings-check --debug-optparse --help --settings-capabilities-disable-x --settings-capabilities-enable-x none; do
      for position in before after end; do
        for place in bare misspelled-joined misspelled provider second dashed dashed-option short twice aid config; do
          for line in complete incomplete; do
            rest=()
            if [[ $line == complete ]]; then
              rest=(--network-magic 42)
              [[ $place == aid ]] || rest+=(--aid x)
              [[ $place == provider ]] || rest+=(--koios-url https://one.invalid)
            elif [[ $place == second ]]; then
              rest=(--koios-url https://one.invalid)
            fi
            case $place in
              bare) rest+=("$keyed") ;;
              misspelled-joined) rest+=("--koios-ur=$keyed") ;;
              misspelled) rest+=(--koios-ur "$keyed") ;;
              provider | second) rest+=(--koios-url "$keyed") ;;
              dashed) rest+=("--$keyed") ;;
              dashed-option) rest+=("$keyed_like_an_option") ;;
              short) rest+=("-x$keyed") ;;
              twice) rest+=("$keyed=$keyed") ;;
              aid) rest+=(--aid "$keyed") ;;
              config) rest+=(--config-file "$keyed") ;;
            esac
            words=()
            [[ $switch == none || $position != before ]] || words+=("$switch")
            [[ $command == none ]] || words+=("$command")
            [[ $switch == none || $position != after ]] || words+=("$switch")
            words+=("${rest[@]}")
            [[ $switch == none || $position != end ]] || words+=("$switch")
            printf '%s\n' "${words[*]}"
          done
        done
      done
    done
  done
}
switch_statuses() { # switch_statuses LINE: the statuses a line of this kind may end with, between spaces
  case $1 in
    registry*' --help'* | registry*' --version'*) echo ' 0 2 ' ;;
    registry*) echo ' 2 ' ;;
    *--help*) echo ' 0 ' ;;
    *--run-settings-check*) echo ' 0 1 ' ;;
    *"--koios-url $keyed"*) echo ' 1 2 ' ;;
    *) echo ' 1 ' ;;
  esac
}
switch_part() { # switch_part PART: every fourth line from the PART-th, naming each that is wrong
  local number=0 line words said status
  while read -r line; do
    ((number++ % 4 == $1)) || continue
    read -ra words <<<"$line"
    status=0
    said="$(cd "$stray_home" && env -i HOME="$stray_home" timeout 60 "$ckeri" "${words[@]}" 2>&1 </dev/null)" || status=$?
    [[ "$said" != *SECRET-* ]] || printf 'printed a part of the address: ckeri %s\n' "$line"
    [[ "$(switch_statuses "$line")" == *" $status "* ]] || printf 'ended with status %s: ckeri %s\n' "$status" "$line"
  done <"$stray_home/lines"
}
switch_lines | sort -u >"$stray_home/lines"
switch_count="$(wc -l <"$stray_home/lines")"
[[ "$switch_count" -ge 4800 ]] || { printf 'only %s switch lines were made\n' "$switch_count" >&2; exit 1; }
switch_parts=()
for part in 0 1 2 3; do
  switch_part "$part" >"$stray_home/printed.$part" &
  switch_parts+=("$!")
done
for part in "${switch_parts[@]}"; do wait "$part"; done
switch_printed="$(cat "$stray_home"/printed.[0-3])"
if [[ -n "$switch_printed" ]]; then
  printf '%s findings in the %s lines of the product, among them:\n%s\n' \
    "$(wc -l <<<"$switch_printed")" "$switch_count" "$(sort <<<"$switch_printed" | head -20)" >&2
  stray_failed=1
fi

# A good line with a keyed provider address runs, to the refusal a run gives where no registry is chosen; so does a
# line with a capability switch of the library. A diagnostic switch that would run the command on the address cut down
# is refused instead, and the command does not run.
reaches_the_run() { # reaches_the_run ARGUMENT...
  stray_run "$@"
  if grep -q SECRET <<<"$stray_output"; then stray_wrong 'printed a secret part of an address' "$@"
  elif [[ "$stray_status" -ne 1 ]] || ! grep -q '^ckeri: registry-not-selected: ' <<<"$stray_output"; then
    stray_wrong 'should run as far as the choice of a registry' "$@"
  fi
}
for address in https://one.invalid "$keyed"; do
  reaches_the_run status --aid x --koios-url "$address" --network-magic 42
done
for address in https://one.invalid "$keyed"; do
  for switch in --settings-capabilities-disable-x --settings-capabilities-enable-x; do
    reaches_the_run status --aid x --koios-url "$address" --network-magic 42 "$switch"
  done
done
reaches_the_run status "${read_line[@]}" --debug-optparse
stray_run status --aid x --koios-url "$keyed" --network-magic 42 --debug-optparse
if grep -q SECRET <<<"$stray_output" || grep -q 'registry-not-selected' <<<"$stray_output" ||
  ! grep -q '^ckeri: not run: ' <<<"$stray_output" || [[ "$stray_status" -ne 1 ]]; then
  stray_wrong 'should be refused without running' status --aid x --koios-url "$keyed" --network-magic 42 --debug-optparse
fi

[[ "$stray_failed" -eq 0 ]] || exit 1
echo "ckeri refusals repeat no user, password, query or fragment of an address: OK"

# A checkpoint is alive until it is convicted: the packaged parser must
# report close and reopen as unrecognised commands. status is recognised
# (it fails only for its missing options) and an invented name is refused
# the same way, so the detection is shown able to answer both ways.
parser_verdict() {
  local output
  output="$("$ckeri" "$1" 2>&1 || true)"
  if sed 's/\x1b\[[0-9;]*m//g' <<<"$output" | grep -qF "ckeri: not a command ckeri supports: $1"; then
    echo unrecognised
  else
    echo recognised
  fi
}

expect_parser_verdict() {
  local actual
  actual="$(parser_verdict "$1")"
  if [[ "$actual" != "$2" ]]; then
    printf 'ckeri %s: expected the parser to answer %s, got %s\n' \
      "$1" "$2" "$actual" >&2
    exit 1
  fi
}

expect_parser_verdict close unrecognised
expect_parser_verdict reopen unrecognised
expect_parser_verdict no-such-command unrecognised
# The five historical V1 commands are removed (#622): the flat parser must refuse each as an unrecognised command, with its own parse-failure status (1, opt-env-conf's exitFailure; the registry reader's 2 does not apply to the flat parser) and a diagnostic that names the command. The control above discards the status; these rows do not.
expect_removed_command() {
  local command_name="$1" output status=0
  output="$("$ckeri" "$command_name" 2>&1)" || status=$?
  if [[ "$status" -ne 1 ]]; then
    printf 'ckeri %s: expected the flat parser to exit 1 for a removed command, got %s\n' "$command_name" "$status" >&2
    exit 1
  fi
  if ! sed 's/\x1b\[[0-9;]*m//g' <<<"$output" | grep -qF "ckeri: not a command ckeri supports: $command_name"; then
    printf 'ckeri %s: expected the diagnostic "ckeri: not a command ckeri supports: %s", got:\n%s\n' "$command_name" "$command_name" "$output" >&2
    exit 1
  fi
}

# controls: commands that are already refused pass the same rows, so the rows can pass; only the five are expected to fail on a binary that still parses them
for refused_command in close reopen no-such-command; do
  expect_removed_command "$refused_command"
done
for removed_command in deploy register advance freeze top-up manifest board list payer; do
  expect_removed_command "$removed_command"
done
# the control of the five rows: a kept command is not refused as unrecognised, and its status is read the same way
[[ "$(parser_verdict status)" == recognised ]] || { echo 'ckeri status: expected the parser to recognise it' >&2; exit 1; }

# #351, read by Singular's reader since #621: the registry group. A line that lacks something is refused for what it lacks and prints its usage, so the
# usage of a verb is read from such a line: the flags it prints are the flags the reader takes. `registry deploy` names every option of the terms and of the
# provider; the five commands that act on a registry name it by its state token or its address, and offer nothing that means a store, a manifest, a node
# socket, a record file or cardano-cli.
"$ckeri" --help | grep -q "registry"
registry_usage() { "$ckeri" registry "$1" 2>&1 </dev/null || true; }
# a flag is in a usage as a whole word: `--release-identity-out` is not `--release-identity`
has_flag() { grep -qE -- "--$1([^a-z-]|\$)" <<<"$2"; }
require_flags() {
  local verb="$1" usage="$2"; shift 2
  local option
  for option in "$@"; do
    has_flag "$option" "$usage" || { printf 'registry %s usage does not offer --%s\n' "$verb" "$option" >&2; exit 1; }
  done
}
refuse_flags() {
  local verb="$1" usage="$2" why="$3"; shift 3
  local option
  for option in "$@"; do
    if has_flag "$option" "$usage"; then printf 'registry %s usage offers --%s (%s)\n' "$verb" "$option" "$why" >&2; exit 1; fi
  done
}
retired_flags=(node-socket funding-address signing-key-file release-identity reference-record snapshot snapshot-out koios-token store manifest cardano-cli)
provider_and_signer_flags=(network-magic blueprint koios-url koios-token-file network-time signing-key-vault vault-identity passphrase-fd signing-key wallet-address bundle)
registry_deploy_usage="$(registry_usage deploy)"
require_flags deploy "$registry_deploy_usage" "${provider_and_signer_flags[@]}" \
  reference-lovelace release-identity-out reference-record-out registration-cost minimum-tip process-time booking-width max-equivocators
# the files a deploy writes are named by `--release-identity-out` and `--reference-record-out`: those are the deploy's own, and the only ones
refuse_flags deploy "$registry_deploy_usage" "#351: no store, manifest, node socket, record file to read or cardano-cli" \
  node-socket funding-address signing-key-file release-identity reference-record snapshot snapshot-out koios-token store manifest cardano-cli
# the minimum ADA of a checkpoint output is the release's, not a deploy term (#677)
refuse_flags deploy "$registry_deploy_usage" "#677: the minimum ADA is the release's" minimum-ada
if grep -q 'CKERI_CARDANO_CLI\|CKERI_STORE\|CKERI_MANIFEST' <<<"$registry_deploy_usage"; then
  echo 'registry deploy usage offers a retired variable (#351)' >&2; exit 1
fi

# the five commands that act on a registry
registry_flags=(registry state-token)
for verb in register fold return advance lift claim settle; do
  verb_usage="$(registry_usage "$verb")"
  require_flags "$verb" "$verb_usage" "${provider_and_signer_flags[@]}" "${registry_flags[@]}"
  refuse_flags "$verb" "$verb_usage" "#621: a registry is its state token; nothing of a deployment is read from a file" "${retired_flags[@]}"
  refuse_flags "$verb" "$verb_usage" "#351: no registry term" booking-width process-time registration-cost premium
done
# register takes the controller's export; the fold takes none (the booking attested the inception) and is told the requests it folds
require_flags register "$(registry_usage register)" kli-export yes
for verb in deploy fold return advance lift settle; do
  refuse_flags "$verb" "$(registry_usage "$verb")" "#713: only a booking and a claim ask" yes
done
refuse_flags fold "$(registry_usage fold)" "the booking attested the inception: the fold takes no export" kli-export
require_flags fold "$(registry_usage fold)" pending
# `registry return` is given the request by its booking output and nothing of what the request holds: no key export, no refund address, no amount
require_flags return "$(registry_usage return)" request
refuse_flags return "$(registry_usage return)" "#351: the request holds the refund address and the amounts" kli-export refund tip deposit
require_flags advance "$(registry_usage advance)" aid rotation-export
require_flags lift "$(registry_usage lift)" aid rotation-export
# a claim asks before it locks the stake, as a booking beside another does, and `--yes` answers it
require_flags claim "$(registry_usage claim)" aid rotation-export yes
require_flags settle "$(registry_usage settle)" aid
refuse_flags settle "$(registry_usage settle)" "a settlement reads no export: the checkpoint records what it writes" rotation-export

# #546, #553: the registry commands run on Koios (a URL and an optional token file, whose bytes are read by the transport) and sign with a wallet
# vault, the recommended way, beside the key file and the address with a bundle that stay accepted; the descriptor is a command-line option alone, no
# variable of ours carries it, and none offers a token by value
for verb in deploy register fold return advance lift claim settle; do
  usage="$(registry_usage "$verb")"
  has_flag koios-url "$usage"; has_flag koios-token-file "$usage"; has_flag network-time "$usage"
  has_flag signing-key-vault "$usage"; has_flag vault-identity "$usage"; has_flag passphrase-fd "$usage"
  if grep -q "CKERI_PASSPHRASE_FD" <<<"$usage"; then
    printf 'registry %s offers CKERI_PASSPHRASE_FD (#553: the descriptor is an option alone)\n' "$verb" >&2; exit 1
  fi
  if grep -q -- '--cardano-cli\|CKERI_CARDANO_CLI' <<<"$usage"; then
    printf 'registry %s still exposes retired cardano-cli configuration\n' "$verb" >&2; exit 1
  fi
done

# the installed commands refuse a missing or doubled signer, a missing provider, a missing registry or blueprint, and every flag they no longer read, by name,
# before they read any file: every file they are given is a named pipe that this script holds open and keeps empty, so a command that reads one never
# ends, and `timeout` says so
unreadable="$outside/unreadable"
mkdir "$unreadable"
for name in blueprint export rotation vault key; do
  mkfifo "$unreadable/$name"
done
# one `exec` for each: when the caller already holds one of these numbers, bash keeps the old descriptor on 10 or above until that `exec`
# ends and then closes that number, so a single `exec` for all five closed the vault and key pipes it had just put there
exec 7<>"$unreadable/blueprint"
exec 8<>"$unreadable/export"
exec 9<>"$unreadable/rotation"
exec 10<>"$unreadable/vault"
exec 11<>"$unreadable/key"
held=7
for name in blueprint export rotation vault key; do
  if ! [[ -p "$unreadable/$name" && /dev/fd/$held -ef "$unreadable/$name" ]]; then
    printf 'descriptor %s does not hold the named pipe %s open: the refusal checks below would prove nothing (#553)\n' "$held" "$name" >&2
    exit 1
  fi
  held=$((held + 1))
done
state_token="$(printf 'aa%.0s' {1..28}).$(printf 'bb%.0s' {1..32})"
provider_wait=20
provider_expect_hang=
# registry_refusal VERB WANTED ARGUMENT...: the line the command is given is the registry, the blueprint and the verb's own arguments, then ARGUMENTs
registry_refusal() {
  local verb="$1" wanted="$2" refused status=0
  local -a verb_arguments
  shift 2
  case "$verb" in
    fold) verb_arguments=(--pending "$(printf 'a%.0s' {1..64})#0") ;;
    register) verb_arguments=(--kli-export "$unreadable/export") ;;
    return) verb_arguments=(--request "$(printf 'a%.0s' {1..64})#0") ;;
    advance | lift | claim) verb_arguments=(--aid "$(printf 'E%.0s' {1..44})" --rotation-export "$unreadable/rotation") ;;
    settle) verb_arguments=(--aid "$(printf 'E%.0s' {1..44})") ;;
  esac
  refused="$(cd "$outside" && timeout "$provider_wait" "$ckeri" registry "$verb" --network-magic 42 --blueprint "$unreadable/blueprint" \
    --state-token "$state_token" "${verb_arguments[@]}" "$@" 2>&1 </dev/null)" || status=$?
  provider_status="$status"
  provider_output="$refused"
  [[ -z "$provider_expect_hang" ]] || return 0
  if [[ "$status" != 1 && "$status" != 2 ]]; then
    printf 'registry %s exited %s on a line that is refused (#546; 124 is a command that read a file and waited)\n' "$verb" "$status" >&2
    exit 1
  fi
  if ! grep -qF -- "$wanted" <<<"$refused"; then
    printf 'registry %s was not refused as "%s": %s\n' "$verb" "$wanted" "$refused" >&2
    exit 1
  fi
  if grep -qE "unreadable" <<<"$(grep -v "^ckeri: Unrecognised args:" <<<"$refused")"; then
    printf 'registry %s read a file before it refused the line (#546, #553)\n' "$verb" >&2
    exit 1
  fi
}
for verb in register fold return advance lift claim settle; do
  # no signer, two signers, no provider (a token file does not stand for one), a node socket, a token by value, a record file
  registry_refusal "$verb" "no signer" --koios-url http://koios.invalid/api/v1
  registry_refusal "$verb" "--signing-key-vault FILE (recommended)" --koios-url http://koios.invalid/api/v1
  registry_refusal "$verb" "Unrecognised args: --signing-key-vault" --koios-url http://koios.invalid/api/v1 \
    --signing-key "$unreadable/key" --signing-key-vault "$unreadable/vault" --passphrase-fd 0
  registry_refusal "$verb" "Missing option: --koios-url" --signing-key "$unreadable/key"
  registry_refusal "$verb" "Missing option: --koios-url" --signing-key "$unreadable/key" --koios-token-file "$unreadable/key"
  registry_refusal "$verb" "--node-socket was removed" --signing-key "$unreadable/key" --koios-url http://koios.invalid/api/v1 --node-socket absent.socket
  registry_refusal "$verb" "--koios-token is not a flag" --signing-key "$unreadable/key" --koios-url http://koios.invalid/api/v1 --koios-token x
  # an empty directory of the network time is refused by name before any file is read, from the option, and the retired variable and the key of the configuration file are refused as removed names, an empty one too (the
  # configuration file (A-135): the pipes are held open and empty, so a command that went on to read one would end with status 124
  registry_refusal "$verb" "--network-time needs a nonempty value" --signing-key "$unreadable/key" --koios-url http://koios.invalid/api/v1 --network-time ""
  SINGULAR_NETWORK_TIME="" registry_refusal "$verb" "SINGULAR_NETWORK_TIME was removed: " --signing-key "$unreadable/key" --koios-url http://koios.invalid/api/v1
  printf '{"network-time":""}\n' >"$outside/empty-network-time.json"
  registry_refusal "$verb" "\"network-time\" is a wallet setting, not a setting of this file" --signing-key "$unreadable/key" --koios-url http://koios.invalid/api/v1 --config "$outside/empty-network-time.json"
  registry_refusal "$verb" "--release-identity is not a flag" --signing-key "$unreadable/key" --koios-url http://koios.invalid/api/v1 --release-identity "$unreadable/key"
  registry_refusal "$verb" "--reference-record is not a flag" --signing-key "$unreadable/key" --koios-url http://koios.invalid/api/v1 --reference-record "$unreadable/key"
done
# a line with no registry is refused for it, naming the flag, before any file is read (a line with no blueprint is not refused by the packaged command: the variable CKERI_BLUEPRINT
# it exports names one; the refusal that names the option and the variable is the unwrapped command's, checked by the deployment tests)
for verb in register fold return advance lift claim settle; do
  refused="$(cd "$outside" && timeout 20 "$ckeri" registry "$verb" --network-magic 42 --blueprint "$unreadable/blueprint" --signing-key "$unreadable/key" \
    --koios-url http://koios.invalid/api/v1 2>&1 </dev/null || true)"
  grep -qF -- "missing --state-token" <<<"$refused"
done
# the check can fail: a valid line with the same pipes reads the blueprint and waits, which `timeout` ends with status 124, and that is what the refusals
# above must never do
provider_wait=3 provider_expect_hang=1 registry_refusal register unused --signing-key "$unreadable/key" --koios-url http://koios.invalid/api/v1
if [[ "$provider_status" != 124 ]]; then
  printf 'the refusal check cannot tell a command that reads a file from one that refuses: status %s, not 124 (#546)\n' "$provider_status" >&2
  printf 'the command said: %s\n' "$provider_output" >&2
  printf 'load of the machine: %s\n' "$(cat /proc/loadavg 2>/dev/null || echo unknown)" >&2
  exit 1
fi
provider_wait=20 provider_expect_hang=

# a spelling outside the group is not a command
registry_verdict() {
  local output
  output="$("$ckeri" "$@" 2>&1 </dev/null || true)"
  if grep -qF "not a command ckeri supports" <<<"$output"; then
    echo unrecognised
  else
    echo recognised
  fi
}
for verb in deploy register fold return advance lift claim settle; do
  [[ "$(registry_verdict registry "$verb")" == recognised ]]
done
[[ "$(registry_verdict registry book)" == unrecognised ]]
[[ "$(registry_verdict registry-deploy)" == unrecognised ]]




# #731: the attestation group. publish, mint and burn spend: they take Singular's signer and provider flags and the registry (its state token or address) the
# policy is applied to; read spends nothing, takes the provider and the registry and no signer. A line that lacks something is refused for it, by name, before any
# file is read, and nothing a secret is ever a value of a flag.
"$ckeri" --help | grep -q "attestation"
attestation_usage() { "$ckeri" attestation "$1" 2>&1 </dev/null || true; }
for verb in publish mint read burn; do
  usage="$(attestation_usage "$verb")"
  grep -q "^Usage: ckeri attestation $verb" <<<"$usage" || { printf 'attestation %s has no usage of its own
' "$verb" >&2; exit 1; }
  require_flags "attestation $verb" "$usage" network-magic blueprint koios-url koios-token-file network-time registry state-token
  refuse_flags "attestation $verb" "$usage" "#621: a registry is its state token; nothing of a deployment is read from a file" "${retired_flags[@]}"
  refuse_flags "attestation $verb" "$usage" "a secret is never the value of a flag" passphrase seed secret mnemonic
done
for verb in publish mint burn; do
  require_flags "attestation $verb" "$(attestation_usage "$verb")" signing-key wallet-address bundle signing-key-vault passphrase-fd
done
refuse_flags "attestation read" "$(attestation_usage read)" "read spends nothing and takes no signer" signing-key wallet-address bundle signing-key-vault passphrase-fd
require_flags "attestation publish" "$(attestation_usage publish)" attestation-reference-out
refuse_flags "attestation publish" "$(attestation_usage publish)" "publish writes the record, it does not read one" attestation-reference aid replies token-name
require_flags "attestation mint" "$(attestation_usage mint)" aid replies attestation-reference
refuse_flags "attestation mint" "$(attestation_usage mint)" "a mint is of the replies it is given" attestation-reference-out token-name
require_flags "attestation read" "$(attestation_usage read)" aid
refuse_flags "attestation read" "$(attestation_usage read)" "read names its attestations by what the chain holds" replies token-name attestation-reference attestation-reference-out
require_flags "attestation burn" "$(attestation_usage burn)" token-name attestation-reference
refuse_flags "attestation burn" "$(attestation_usage burn)" "a burn is of a unit named" aid replies attestation-reference-out

# the refusals, whole, before any file is read: every file named is a pipe held open and empty, so a command that read one would end with status 124
attestation_refusal() { # attestation_refusal VERB WANTED ARGUMENT...
  local verb="$1" wanted="$2" refused status=0
  local -a own
  shift 2
  case "$verb" in
    publish) own=(--attestation-reference-out "$outside/attestation-reference.json") ;;
    mint) own=(--aid "$(printf 'E%.0s' {1..44})" --replies "$unreadable/export" --attestation-reference "$unreadable/rotation") ;;
    burn) own=(--token-name "$(printf 'ab%.0s' {1..32})" --attestation-reference "$unreadable/rotation") ;;
    read) own=(--aid "$(printf 'E%.0s' {1..44})") ;;
  esac
  refused="$(cd "$outside" && timeout 20 "$ckeri" attestation "$verb" --network-magic 42 --blueprint "$unreadable/blueprint"     --state-token "$state_token" "${own[@]}" "$@" 2>&1 </dev/null)" || status=$?
  if [[ "$status" != 1 && "$status" != 2 ]]; then
    printf 'attestation %s exited %s on a line that is refused (124 is a command that read a file and waited)
' "$verb" "$status" >&2
    exit 1
  fi
  grep -qF -- "$wanted" <<<"$refused" || { printf 'attestation %s was not refused as "%s": %s
' "$verb" "$wanted" "$refused" >&2; exit 1; }
  if grep -qE "unreadable" <<<"$(grep -v "^ckeri: Unrecognised args:" <<<"$refused")"; then printf 'attestation %s read a file before it refused the line
' "$verb" >&2; exit 1; fi
}
for verb in publish mint burn; do
  attestation_refusal "$verb" "no signer" --koios-url http://koios.invalid/api/v1
  attestation_refusal "$verb" "Unrecognised args: --signing-key-vault" --koios-url http://koios.invalid/api/v1     --signing-key "$unreadable/key" --signing-key-vault "$unreadable/vault" --passphrase-fd 0
  attestation_refusal "$verb" "Missing option: --koios-url" --signing-key "$unreadable/key"
  attestation_refusal "$verb" "--node-socket was removed" --signing-key "$unreadable/key" --koios-url http://koios.invalid/api/v1 --node-socket absent.socket
  attestation_refusal "$verb" "--release-identity is not a flag" --signing-key "$unreadable/key" --koios-url http://koios.invalid/api/v1 --release-identity "$unreadable/key"
done
attestation_refusal read "--signing-key is not accepted by attestation read" --koios-url http://koios.invalid/api/v1 --signing-key "$unreadable/key"
attestation_refusal read "Missing option: --koios-url"
for verb in publish mint read burn; do
  refused="$(cd "$outside" && timeout 20 "$ckeri" attestation "$verb" --network-magic 42 --blueprint "$unreadable/blueprint" --koios-url http://koios.invalid/api/v1     --signing-key "$unreadable/key" 2>&1 </dev/null || true)"
  grep -qF -- "missing --state-token" <<<"$refused" || [[ "$verb" == read ]] || { printf 'attestation %s with no registry was not refused for it: %s
' "$verb" "$refused" >&2; exit 1; }
done
refused="$(cd "$outside" && timeout 20 "$ckeri" attestation read --network-magic 42 --blueprint "$unreadable/blueprint" --koios-url http://koios.invalid/api/v1 2>&1 </dev/null || true)"
grep -qF -- "missing --state-token" <<<"$refused" || { printf 'attestation read with no registry was not refused for it: %s
' "$refused" >&2; exit 1; }
# the command of a verb that does not exist is no command of the group
[[ "$(registry_verdict attestation publish)" == recognised ]]
[[ "$(registry_verdict attestation mint)" == recognised ]]
[[ "$(registry_verdict attestation read)" == recognised ]]
[[ "$(registry_verdict attestation burn)" == recognised ]]
[[ "$(registry_verdict attestation freeze)" == unrecognised ]]

# rg answers 0 for a match, 1 for none and 2 for an error: only 1 passes
optparse_status=0
rg -n \
  'Options\.Applicative|optparse-applicative' \
  offchain/cardano-keri.cabal \
  offchain/deployment \
  offchain/app || optparse_status=$?
case "$optparse_status" in
  1) ;;
  0)
    echo "ckeri must use opt-env-conf exclusively" >&2
    exit 1
    ;;
  *)
    echo "check-ckeri-cli: the optparse-applicative search failed (rg exit $optparse_status)" >&2
    exit 1
    ;;
esac

expect_failure_path() {
  local expected="$1"
  shift
  local output
  if output="$("$@" 2>&1)"; then
    echo "expected ckeri to reject the deliberately absent $expected" >&2
    exit 1
  fi
  grep -q "$expected" <<<"$output"
}

reject_contains() {
  local label="$1"
  local needle="$2"
  local output="$3"
  if grep -Fq -- "$needle" <<<"$output"; then
    printf '%s: output must not contain %s; got:\n%s\n' \
      "$label" "$needle" "$output" >&2
    exit 1
  fi
}


# option, environment and configuration file reach the command in that order, for the settings Singular's reader takes from each (the blueprint is one:
# it is named by the option, by SINGULAR_BLUEPRINT and by the key of the configuration file, each a path that is not there and is named in the refusal);
# a setting that is the command's own, as the files a deploy writes, is a command-line option alone and a configuration file that names it is refused
printf '{"type":"PaymentSigningKeyShelley_ed25519","description":"","cborHex":"5820%s"}\n' \
  "$(printf 'ab%.0s' $(seq 1 32))" >"$workspace/none.skey"
precedence_line=(
  registry fold --network-magic 42 --state-token "$state_token" --pending "$(printf 'a%.0s' {1..64})#0"
  --koios-url http://koios.invalid/api/v1 --signing-key "$workspace/none.skey"
)
printf '{"blueprint":"registry-config-marker/plutus.json"}\n' >"$workspace/registry.json"
expect_failure_path \
  "registry-config-marker" \
  "$ckeri" "${precedence_line[@]}" --config "$workspace/registry.json"
expect_failure_path \
  "registry-environment-marker" \
  env SINGULAR_BLUEPRINT=registry-environment-marker/plutus.json \
  "$ckeri" "${precedence_line[@]}" --config "$workspace/registry.json"
expect_failure_path \
  "registry-option-marker" \
  env SINGULAR_BLUEPRINT=registry-environment-marker/plutus.json \
  "$ckeri" "${precedence_line[@]}" --config "$workspace/registry.json" --blueprint registry-option-marker/plutus.json
# a fold that names no request is a line the reader accepts (#631): the booked request is found on the chain, so the line reaches the blueprint it is given, as the line that names one does
no_pending_line=(
  registry fold --network-magic 42 --state-token "$state_token"
  --koios-url http://koios.invalid/api/v1 --signing-key "$workspace/none.skey"
)
expect_failure_path \
  "registry-config-marker" \
  "$ckeri" "${no_pending_line[@]}" --config "$workspace/registry.json"
no_pending_output="$("$ckeri" "${no_pending_line[@]}" --config "$workspace/registry.json" 2>&1)" || true
reject_contains no-pending-fold "pending" "$no_pending_output"
printf '{"release-identity-out":"registry-config-marker/identity.json"}\n' >"$workspace/own-key.json"
own_refused="$("$ckeri" registry deploy --config "$workspace/own-key.json" --koios-url http://koios.invalid/api/v1 --network-magic 42 \
  --signing-key "$workspace/none.skey" --blueprint "$workspace/none.skey" --registration-cost 1 --minimum-tip 1 --process-time 1 --booking-width 1 \
  --max-equivocators 0 2>&1 </dev/null || true)"
grep -qF -- 'release-identity-out" cannot come from a file' <<<"$own_refused"

# The blueprint a registry command builds for is the one the line, the variable SINGULAR_BLUEPRINT or the configuration file names, in that order, observed as the
# file the process opens (a registry command opens its blueprint before it reaches the provider). When none of those names one, the variable CKERI_BLUEPRINT does, as it does
# for `ckeri verify`; the packaged ckeri exports it, so that a line with no blueprint takes the one it names.
#
# Each invocation has its own trace and passes only on what its own trace records: the tracer must
# have run to the end of the traced process (a missing or empty trace is a failure, never a
# fallback to an earlier one), and the blueprint named is a file that invocation opened. The packaged
# variable is set beside the flag, so a caller that already points at a blueprint by it cannot stand in for the flag.
printf '{"type":"PaymentSigningKeyShelley_ed25519","description":"","cborHex":"5820%s"}\n' \
  "$(printf 'ab%.0s' $(seq 1 32))" >"$workspace/none.skey"
printf '{}\n' >"$workspace/request.json"
printf '{"validators":[]}\n' >"$workspace/override-plutus.json"
printf '{"validators":[]}\n' >"$workspace/flag-plutus.json"
return_args=(
  registry return --network-magic 1 --koios-url http://koios.invalid/api/v1
  --signing-key "$workspace/none.skey"
  --state-token "$state_token"
  --request "$workspace/request.json"
)
nixpkgs=github:NixOS/nixpkgs/753cc8a3a87467296ddd1fa93f0cc3e81120ee46
tracer=(nix shell "$nixpkgs#strace" --command strace)
# The traced command records its own pid (a process of the tracee, not a line of the trace) and then
# becomes the command, so the pid is the command's whatever the trace says.
# The blueprint files one invocation opened to a file descriptor, from a trace of its own that
# records the exit of that command: a missing or empty trace, a trace of other processes' exits only
# (the threads and children of a traced process exit ahead of it), and an open that returned an
# error (any errno, not only ENOENT) are failures. The command's own exit status is read from its
# exit record and must be a normal exit; that it is nonzero here (the fixture record is of an earlier
# form) is not a failure.
blueprints_opened() {
  local trace command_pid
  trace="$(mktemp "$workspace/trace.XXXXXX")"
  pidfile="$(mktemp "$workspace/pid.XXXXXX")"
  "${tracer[@]}" -f -e trace=openat -o "$trace" \
    sh -c 'printf "%s\n" "$$" >"$1"; shift; exec "$@"' sh "$pidfile" "$@" >/dev/null 2>&1 || true
  command_pid="$(cat "$pidfile" 2>/dev/null || true)"
  [[ "$command_pid" =~ ^[0-9]+$ ]] || { echo "the command did not run: $*" >&2; return 1; }
  grep -aqE "^$command_pid \+\+\+ exited with [0-9]+ \+\+\+$" "$trace" \
    || { echo "the trace does not record the exit of the command ($command_pid): $*" >&2; return 1; }
  { grep -aE '^[0-9]+ openat\(.*plutus.json".*\) = [0-9]+$' "$trace" \
      | grep -o '"[^"]*plutus.json"' | tr -d '"' | sort -u; } || true
}
# One file, and it is the expected one, by path.
only_opened() {
  local opened
  opened="$(blueprints_opened "${@:2}")" || return 1
  [[ -n "$opened" && "$(printf '%s\n' "$opened" | wc -l)" -eq 1 ]] || {
    echo "expected one blueprint opened, got: ${opened:-none}" >&2; return 1; }
  [[ "$opened" == "$1" ]] || { echo "expected ${1}, opened $opened" >&2; return 1; }
}
# the option names the blueprint, with the packaged variable beside it: the option's file is the one opened
only_opened "$workspace/flag-plutus.json" env CKERI_BLUEPRINT="$workspace/override-plutus.json" \
  "$ckeri" "${return_args[@]}" --blueprint "$workspace/flag-plutus.json" \
  || { echo "--blueprint did not win over CKERI_BLUEPRINT" >&2; exit 1; }
# the variable of the reader names it when the option does not, and the option wins over it
only_opened "$workspace/override-plutus.json" env SINGULAR_BLUEPRINT="$workspace/override-plutus.json" \
  "$ckeri" "${return_args[@]}" \
  || { echo "SINGULAR_BLUEPRINT did not name the blueprint" >&2; exit 1; }
only_opened "$workspace/flag-plutus.json" env SINGULAR_BLUEPRINT="$workspace/override-plutus.json" \
  "$ckeri" "${return_args[@]}" --blueprint "$workspace/flag-plutus.json" \
  || { echo "--blueprint did not win over SINGULAR_BLUEPRINT" >&2; exit 1; }
# the variable alone names the blueprint, and SINGULAR_BLUEPRINT wins over it
only_opened "$workspace/override-plutus.json" env CKERI_BLUEPRINT="$workspace/override-plutus.json" "$ckeri" "${return_args[@]}" \
  || { echo "CKERI_BLUEPRINT alone did not name the blueprint" >&2; exit 1; }
only_opened "$workspace/override-plutus.json" env CKERI_BLUEPRINT="$workspace/flag-plutus.json" SINGULAR_BLUEPRINT="$workspace/override-plutus.json" "$ckeri" "${return_args[@]}" \
  || { echo "SINGULAR_BLUEPRINT did not win over CKERI_BLUEPRINT" >&2; exit 1; }

# Controls, each shown able to fail, after valid traces exist. A control is a tracer that does not
# produce the trace the check requires, or a file the command cannot open.
refused() { # the invocation must be refused by only_opened
  local what="$1"; shift
  if "$@" 2>/dev/null; then echo "control: $what" >&2; exit 1; fi
}
flag_invocation=("$ckeri" "${return_args[@]}" --blueprint "$workspace/flag-plutus.json")
# a wrong expectation: the variable's file taken for the flag's file
refused "the variable's file was taken for the flag's file" \
  only_opened "$workspace/override-plutus.json" "${flag_invocation[@]}"
# a tracer that does not trace, and one that fails
refused "a tracer that did not run passed" \
  bash -c "$(declare -f blueprints_opened only_opened); workspace='$workspace'; tracer=(true); only_opened '$workspace/flag-plutus.json' \"\$@\"" _ "${flag_invocation[@]}"
refused "a failed tracer passed" \
  bash -c "$(declare -f blueprints_opened only_opened); workspace='$workspace'; tracer=(false); only_opened '$workspace/flag-plutus.json' \"\$@\"" _ "${flag_invocation[@]}"
# a trace of thread exits only: the command ran, the trace records the exit of another process and
# the open of the expected file, but not the exit of the command
thread_exit_only_tracer() { # strace -f -e trace=openat -o FILE command...: the FILE is the fifth argument
  local out="$5"; shift 5
  "$@" >/dev/null 2>&1 || true
  printf '%s openat(AT_FDCWD, "%s", O_RDONLY) = 3\n%s +++ exited with 0 +++\n' \
    424242 "$workspace/override-plutus.json" 424242 >"$out"
}
refused "a trace of another process's exit passed" \
  bash -c "$(declare -f blueprints_opened only_opened thread_exit_only_tracer); workspace='$workspace'; tracer=(thread_exit_only_tracer); only_opened '$workspace/override-plutus.json' \"\$@\"" _ \
  "$ckeri" "${return_args[@]}" --blueprint "$workspace/override-plutus.json"
# a failed open at the expected path, with a normal exit of the command in the trace: first a trace
# written to say so, then the real thing, a file the process may not read (EACCES, not ENOENT)
failed_open_tracer() { # the command ran; its trace records the expected open as an error
  local out="$5"; shift 5
  "$@" >/dev/null 2>&1 || true
  printf '%s openat(AT_FDCWD, "%s", O_RDONLY) = -1 EACCES (Permission denied)\n%s +++ exited with 1 +++\n' \
    "$(cat "$pidfile")" "$workspace/override-plutus.json" "$(cat "$pidfile")" >"$out"
}
refused "an open that failed with EACCES passed" \
  bash -c "$(declare -f blueprints_opened only_opened failed_open_tracer); workspace='$workspace'; tracer=(failed_open_tracer); only_opened '$workspace/override-plutus.json' \"\$@\"" _ \
  "$ckeri" "${return_args[@]}" --blueprint "$workspace/override-plutus.json"
if [[ "$(id -u)" != 0 ]]; then
  printf '{"validators":[]}\n' >"$workspace/denied-plutus.json"
  chmod 000 "$workspace/denied-plutus.json"
  refused "a blueprint the process could not read passed" \
    only_opened "$workspace/denied-plutus.json" \
    "$ckeri" "${return_args[@]}" --blueprint "$workspace/denied-plutus.json"
fi


# #661: checkpoint and status read the settings the registry commands read: singular.json in the working directory (here a blueprint that is not a file, so that the
# path the command names is the setting it read), the file of --config, the variable SINGULAR_BLUEPRINT over the file, CKERI_BLUEPRINT last, with nothing in the
# environment but HOME. The control: with no file the command is refused for naming no registry, so the check can tell a setting that was read from one that
# was not. The refusals the registry commands give for the file (a passphrase in it, text that is not JSON) are the read commands' too.
settings_dir="$(mktemp -d "$workspace/settings.XXXXXX")"
settings_token="$(printf 'aa%.0s' $(seq 1 28)).$(printf 'bb%.0s' $(seq 1 32))"
settings_aid=EK2yEfOqPealBis14Qsz0SryEboxaAu9CG24ttSxUKW9
# the network and the provider are the shared wallet settings: they come from the CWT_ variables, and a file of ckeri names none of them (a key for one is refused by name)
shared_settings=(CWT_KOIOS_URL=http://127.0.0.1:9/api/v1 CWT_NETWORK_MAGIC=42)
settings_ran() { # settings_ran VARIABLES... -- ARGUMENTS...: what the built command printed in the settings folder with only HOME and the variables given
  local variables=()
  while [[ "$1" != -- ]]; do variables+=("$1"); shift; done
  shift
  (cd "$settings_dir" && env -i HOME="$settings_dir" "${shared_settings[@]}" "${variables[@]}" "$ckeri" "$@" 2>&1 </dev/null) || true
}
settings_expect() { # settings_expect WHAT TEXT OUTPUT
  grep -qF -- "$2" <<<"$3" || { printf 'ckeri settings: %s: expected "%s" in: %s\n' "$1" "$2" "$3" >&2; exit 1; }
}
printf '{"state-token":"%s","blueprint":"from-the-file.json"}\n' "$settings_token" >"$settings_dir/singular.json"
for verb in checkpoint status; do
  settings_expect "$verb reads singular.json" "blueprint-unreadable: from-the-file.json" "$(settings_ran -- "$verb" --aid "$settings_aid")"
  settings_expect "$verb: the line over the file" "blueprint-unreadable: from-the-line.json" "$(settings_ran -- "$verb" --aid "$settings_aid" --blueprint from-the-line.json)"
  settings_expect "$verb: the variable over the file" "blueprint-unreadable: from-the-variable.json" "$(settings_ran SINGULAR_BLUEPRINT=from-the-variable.json -- "$verb" --aid "$settings_aid")"
  settings_expect "$verb: --config" "blueprint-unreadable: from-the-file.json" "$(cd "$settings_dir" && cp singular.json named.json && rm singular.json && env -i HOME="$settings_dir" "${shared_settings[@]}" "$ckeri" "$verb" --aid "$settings_aid" --config named.json 2>&1 </dev/null; cp named.json singular.json || true)"
  printf '{"state-token":"%s"}\n' "$settings_token" >"$settings_dir/no-blueprint.json"
  settings_expect "$verb: CKERI_BLUEPRINT last" "blueprint-unreadable: from-the-shell.json" "$(settings_ran SINGULAR_CONFIG=no-blueprint.json CKERI_BLUEPRINT=from-the-shell.json -- "$verb" --aid "$settings_aid")"
  printf '{"passphrase":"x"}\n' >"$settings_dir/refused.json"
  settings_expect "$verb: a passphrase in the file" "a passphrase is never read from a file" "$(settings_ran -- "$verb" --aid "$settings_aid" --config refused.json)"
  printf 'koios-url: nothing\n' >"$settings_dir/refused.json"
  settings_expect "$verb: text that is not JSON" "is not JSON" "$(settings_ran -- "$verb" --aid "$settings_aid" --config refused.json)"
done
rm -f "$settings_dir/singular.json"
settings_expect "no file: no registry is chosen" "registry-not-selected" "$(settings_ran -- checkpoint --aid "$settings_aid")"
echo "ckeri registry commands: blueprint named by the option, then SINGULAR_BLUEPRINT, then the configuration file, then CKERI_BLUEPRINT: OK"
echo "ckeri opt-env-conf surface and option/environment/YAML precedence: OK"
echo "ckeri checkpoint and status read singular.json, SINGULAR_BLUEPRINT, --config and CKERI_BLUEPRINT as the registry commands do: OK"
