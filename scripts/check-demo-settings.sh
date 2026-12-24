#!/usr/bin/env bash
# demo-settings on a chain that is not preprod, the state token alone, and a write that fails
#   check-demo-settings.sh FOLDER [LN CHMOD]
#
# FOLDER is empty and is the caller's to remove. The `demo-settings` judged is the one on the PATH; check-demo-shell.sh runs this inside the demo shell,
# so only the shell's own builtins and programs are used here (cat, mkdir, rm). LN and CHMOD make two fixtures the shell has no program for; they judge nothing.
set -u
work=${1:?usage: check-demo-settings.sh FOLDER [LN CHMOD]}
ln=${2:-ln}
chmod=${3:-chmod}
failures=0
fail() {
  printf 'check-demo-settings: %s\n' "$*" >&2
  failures=$((failures + 1))
}
token=$(printf 'a%.0s' {1..56}).$(printf 'b%.0s' {1..64})
other=$(printf 'c%.0s' {1..56}).$(printf 'd%.0s' {1..64})
url=http://127.0.0.1:39145/api/v1
preprod_text=$'koios-url: https://preprod.koios.rest/api/v1\nnetwork-magic: 1'
chain=$work/chain
mkdir -p "$chain"
for f in time-manifest.json shelley-genesis.json era-history.cbor; do : >"$chain/$f"; done
local_text=$'koios-url: '$url$'\nnetwork-magic: 42\nnetwork-time: '$chain

# fresh NAME: an empty folder of the person with a configuration folder of its own
fresh() {
  mkdir -p "$work/$1"
  cd "$work/$1" || exit 1
  export XDG_CONFIG_HOME="$work/$1/config"
  wallet=$XDG_CONFIG_HOME/cwt/config.yaml
}
# run ARGS...: demo-settings, its status in $status, its standard output in $out and its standard error in $said
run() {
  out=$(demo-settings "$@" 2>"$work/said")
  status=$?
  said=$(<"$work/said")
}
read_file() { [ -e "$1" ] && printf '%s' "$(<"$1")"; }
expect_file() { # expect_file CASE PATH TEXT
  [ "$(read_file "$2")" = "$3" ] || fail "$1: ${2##*/} holds [$(read_file "$2")] and not [$3]"
}
expect_refusal() { # expect_refusal CASE WORD...: the run failed, said one line, and the line names each word
  local case=$1 word
  shift
  [ "$status" -ne 0 ] || fail "$case: accepted"
  [[ $said != *$'\n'* ]] || fail "$case: the refusal is more than one line: $said"
  for word in "$@"; do
    [[ $said == *"$word"* ]] || fail "$case: the refusal does not name $word: $said"
  done
}
expect_nothing_written() { # expect_nothing_written CASE
  [ ! -e "$wallet" ] && [ ! -e singular.json ] || fail "$1: a file was written"
}
# own_wallet: a wallet configuration file the person already has, with a setting this command does not write
own_wallet() {
  mkdir -p "$XDG_CONFIG_HOME/cwt"
  printf '%s\nsigning-key-vault: /v\n' "$local_text" >"$wallet"
}
own_text=$local_text$'\nsigning-key-vault: /v'
token_text=$'{\n  "state-token": "'"$token"$'"\n}'

# ---- a chain that is not preprod is written from typed flags
fresh local
run --koios-url "$url" --network-magic 42 --network-time "$chain"
[ "$status" -eq 0 ] || fail "local chain: refused: $said"
expect_file "local chain" "$wallet" "$local_text"
expect_file "local chain" singular.json '{}'

fresh token-with-chain
run --koios-url "$url" --network-magic 42 --network-time "$chain" --state-token "$token"
[ "$status" -eq 0 ] || fail "chain and token at once: refused: $said"
expect_file "chain and token at once" singular.json $'{\n  "state-token": "'"$token"$'"\n}'

fresh missing-two
run --network-magic 42
expect_refusal "magic alone" --koios-url --network-time
expect_nothing_written "magic alone"

fresh missing-magic
run --koios-url "$url" --network-time "$chain"
expect_refusal "no network magic" --network-magic
expect_nothing_written "no network magic"

fresh mainnet
run --koios-url "$url" --network-magic 764824073 --network-time "$chain"
expect_refusal "mainnet" mainnet
expect_nothing_written "mainnet"

for spelled in 0764824073 042; do
  fresh "leading-zero-$spelled"
  run --koios-url "$url" --network-magic "$spelled" --network-time "$chain"
  expect_refusal "the magic $spelled" --network-magic "leading zero"
  expect_nothing_written "the magic $spelled"
done

fresh no-time-folder
run --koios-url "$url" --network-magic 42 --network-time "$work/absent"
expect_refusal "network time folder that does not exist" "$work/absent"
expect_nothing_written "network time folder that does not exist"

fresh spaced-url
run --koios-url 'http://a b' --network-magic 42 --network-time "$chain"
expect_refusal "address with a space" --koios-url
expect_nothing_written "address with a space"

# ---- the state token alone changes the state token and nothing else
fresh token-alone
run --koios-url "$url" --network-magic 42 --network-time "$chain"
run --state-token "$token"
[ "$status" -eq 0 ] || fail "token alone, no --force: refused: $said"
expect_file "token alone" "$wallet" "$local_text"
expect_file "token alone" singular.json $'{\n  "state-token": "'"$token"$'"\n}'
run --state-token "$other"
expect_file "a second token" singular.json $'{\n  "state-token": "'"$other"$'"\n}'
run --state-token "$token" --force
expect_file "token alone with --force" "$wallet" "$local_text"

# singular.json that holds more than this command writes is left as it is, its content not printed, and no other file is made
n=0
for content in \
  '{"passphrase": "private value"}' \
  '{"blueprint": "/private value/plutus.json"}' \
  '{"registry": "private value"}' \
  '{"state-token": "'"$other"'", "blueprint": "private value"}' \
  '{"state\u002dtoken": "'"$other"'"}' \
  '{"state-token": "private value"}' \
  '{"state-token": "'"$other"'"}{}' \
  'not json: private value' \
  ''; do
  n=$((n + 1))
  fresh "token-beside-$n"
  printf '%s\n' "$content" >singular.json
  for flags in "" --force; do
    run --state-token "$token" $flags
    expect_refusal "token alone on [$content] $flags" singular.json
    expect_file "token alone on [$content] $flags" singular.json "$content"
    [[ $out$said != *"private value"* ]] || fail "token alone on [$content] $flags: the content is printed"
    [ ! -e "$wallet" ] || fail "token alone on [$content] $flags: the wallet configuration file was made"
  done
done

# what this command writes is taken, white space aside, and the wallet configuration file that exists is kept
n=0
for content in '{}' '  { }  ' '{"state-token":"'"$other"'"}' $'{\n\t"state-token" : "'"$other"$'"\n}'; do
  n=$((n + 1))
  fresh "token-over-$n"
  own_wallet
  printf '%s\n' "$content" >singular.json
  run --state-token "$token"
  [ "$status" -eq 0 ] || fail "token alone on [$content]: refused: $said"
  expect_file "token alone on [$content]" singular.json "$token_text"
  expect_file "token alone on [$content]" "$wallet" "$own_text"
done

# ---- both files are looked at before either is written
fresh registry-read-only
own_wallet
printf '{}\n' >singular.json
"$chmod" a-w singular.json
run --force
expect_refusal "a registry file that cannot be written, with --force" singular.json
expect_file "a registry file that cannot be written, with --force" "$wallet" "$own_text"
expect_file "a registry file that cannot be written, with --force" singular.json '{}'
run --state-token "$token"
expect_refusal "a registry file that cannot be written, the token alone" singular.json
rm -f "$wallet"
run --state-token "$token"
expect_refusal "a registry file that cannot be written, the token alone and no wallet file" singular.json
[ ! -e "$wallet" ] || fail "a registry file that cannot be written: the wallet configuration file was made"

fresh registry-link
own_wallet
printf '{}\n' >elsewhere.json
"$ln" -s elsewhere.json singular.json
for flags in --force "--state-token $token"; do
  run $flags
  expect_refusal "a registry file that is a link ($flags)" singular.json link
  expect_file "a registry file that is a link ($flags)" "$wallet" "$own_text"
  expect_file "a registry file that is a link ($flags)" elsewhere.json '{}'
done

fresh registry-without-wallet
printf '{}\n' >singular.json
run
expect_refusal "a registry file that exists and no wallet file" singular.json
[ ! -e "$wallet" ] || fail "a registry file that exists and no wallet file: the wallet configuration file was made"

# ---- the file of a trial is removed only by the run that made it: the script run by `exec` has the number of the shell that made this one
fresh trial-of-another
said=$(bash -c 'printf kept >"singular.json.new-$$"; exec demo-settings --state-token "$1"' bash "$token" 2>&1 >/dev/null)
status=$?
expect_refusal "a file in the way of the trial" singular.json
left=(singular.json.new-*)
expect_file "a file in the way of the trial" "${left[0]}" kept
[ ! -e singular.json ] || fail "a file in the way of the trial: singular.json was written"

fresh token-empty-home
run --state-token "$token"
[ "$status" -eq 0 ] || fail "token on an empty folder: refused: $said"
expect_file "token on an empty folder" "$wallet" "$preprod_text"
expect_file "token on an empty folder" singular.json $'{\n  "state-token": "'"$token"$'"\n}'

# ---- a write that fails is refused in one line and the former file is still there
fresh failed-write
run --state-token "$token"
# a file size limit of nothing makes every write of a byte fail, as a full disk does
said=$(
  trap '' XFSZ
  ulimit -f 0
  demo-settings --state-token "$other" 2>&1 >/dev/null
)
status=$?
[ "$status" -ne 0 ] || fail "failed write: reported as done"
[[ $said == *singular.json* ]] || fail "failed write: the refusal does not name singular.json: $said"
expect_file "failed write" singular.json $'{\n  "state-token": "'"$token"$'"\n}'
for left in *; do
  [ "$left" = singular.json ] || [ "$left" = config ] || fail "failed write: left $left behind"
done

# ---- --show: the present settings of both files and whether they are complete, printing nothing it does not know
fresh show-nothing
run --show
[ "$status" -ne 0 ] || fail "show with no files: reported as complete"
[[ $out$said == *"$wallet"* && $out$said == *singular.json* ]] || fail "show with no files: does not name both: $out$said"
[ ! -e "$wallet" ] && [ ! -e singular.json ] || fail "show wrote a file"
run --koios-url "$url" --network-magic 42 --network-time "$chain"
run --show
[ "$status" -eq 0 ] || fail "show of a local chain: $said"
[[ $out == *"koios-url: $url"* && $out == *"network-magic: 42"* && $out == *"network-time: $chain"* ]] || fail "show does not show the chain: $out"
[[ $out == *"these are the files only"* && $out == *"whether the provider answers"* ]] || fail "show does not say that it read the files alone: $out"
run --state-token "$token"
run --show
[ "$status" -eq 0 ] && [[ $out == *"$token"* ]] || fail "show does not show the state token: $out$said"
printf '%s\n' "network-magik: private value" >>"$wallet"
run --show
[ "$status" -ne 0 ] || fail "show: a key it does not know is accepted"
[[ $out$said == *network-magik* ]] || fail "show does not name the key it does not know: $out$said"
[[ $out$said != *"private value"* ]] || fail "show prints the value of a key it does not know"
printf '%s\n' "koios-url: https://name:private-value@host.example/api/v1" "network-magic: 42" >"$wallet"
run --show
[ "$status" -ne 0 ] || fail "show: a local chain without network time is complete"
[[ $out$said == *network-time* ]] || fail "show does not name the missing network-time: $out$said"
[[ $out$said != *private-value* ]] || fail "show prints a password of an address"
printf '%s\n' '{"blueprint": "private value"}' >singular.json
run --show
[ "$status" -ne 0 ] && [[ $out$said == *singular.json* && $out$said != *"private value"* ]] || fail "show of a singular.json with more in it: $out$said"
run --show --force
[ "$status" -eq 2 ] || fail "show with another flag: not refused as a usage error"

# ---- --show: a value that is empty or only a comment is missing, and a comment after a value is not printed
fresh show-comments
mkdir -p "$XDG_CONFIG_HOME/cwt"
printf '{}\n' >singular.json
for empty in "" "''" '""' "# private-value" "'' # private-value" null Null '~' 'null # private-value'; do
  printf '%s\n' "koios-url: $empty" "network-magic: 1" >"$wallet"
  run --show
  [ "$status" -ne 0 ] || fail "show: the address [$empty] is accepted"
  [[ $said == *"koios-url is missing"* ]] || fail "show: the address [$empty] is not named as missing: $said"
  [[ $out$said != *private-value* ]] || fail "show prints a comment: [$empty]"
done
printf '%s\n' "koios-url: $url" "network-magic: # private-value" >"$wallet"
run --show
[ "$status" -ne 0 ] && [[ $said == *"network-magic is missing"* && $out$said != *private-value* ]] || fail "show: a magic that is only a comment: $out$said"
printf '%s\n' "koios-url: $url" "network-magic: 1" "signing-key-vault: # private-value" >"$wallet"
run --show
[ "$status" -ne 0 ] && [[ $said == *signing-key-vault* && $out$said != *private-value* ]] || fail "show: a vault that is only a comment: $out$said"
printf '%s\n' "koios-url: $url # private-value" "network-magic: 42  # private-value" "network-time: '$chain' # private-value" >"$wallet"
run --show
[ "$status" -eq 0 ] || fail "show: comments after values are not accepted: $said"
[[ $out == *"koios-url: $url"$'\n'* && $out == *"network-magic: 42"$'\n'* && $out == *"network-time: $chain"$'\n'* ]] || fail "show does not show the values without their comments: $out"
[[ $out$said != *private-value* ]] || fail "show prints a comment after a value"

# ---- an address with a password is printed without it, when it is written, shown or refused; the file holds it whole
fresh masked-write
secret='https://private-user:private-word@host.example/api/v1?token=private-key'
run --koios-url "$secret" --network-magic 42 --network-time "$chain"
[ "$status" -eq 0 ] || fail "an address with a password: refused: $said"
[[ $out$said != *private-* && $out == *host.example* ]] || fail "the confirmation of a write prints what the address carries: $out"
expect_file "an address with a password" "$wallet" "koios-url: '$secret'"$'\nnetwork-magic: 42\nnetwork-time: '"$chain"
run --show
[[ $out$said != *private-* && $out == *host.example* ]] || fail "show prints what the address carries: $out"
for address in 'https://private-user:private?word@host.example/api' 'https://private-user:private/word@host.example/api' 'https://host.example/api?key=private-a@private-b'; do
  run --koios-url "$address" --network-magic 42 --network-time "$chain" --force
  [[ $out$said != *private* ]] || fail "the confirmation prints a part of [$address]: $out$said"
done
run --koios-url 'ftp://private-user:private-word@host.example' --network-magic 42 --network-time "$chain" --force
expect_refusal "an address that is not http" --koios-url
[[ $said != *private-* ]] || fail "a refusal prints what the address carries: $said"

# ---- --force says what it drops, before it writes
# before_writing: what the run printed before it said it wrote anything
before_writing() { printf '%s' "${out%%demo-settings: wrote*}"; }
fresh force-drops
mkdir -p "$XDG_CONFIG_HOME/cwt"
printf '%s\n' "koios-url: https://u:private-word@host.example" "network-magic: 42" "network-time: $chain" "signing-key-vault: /private-vault" >"$wallet"
printf '%s\n' "$token_text" >singular.json
run --force
[ "$status" -eq 0 ] || fail "preprod over a local chain: refused: $said"
for named in koios-url network-magic network-time signing-key-vault "demo-settings --state-token $token"; do
  [[ $(before_writing) == *"$named"* ]] || fail "--force does not say before it writes that it drops $named: $out"
done
[[ $out$said != *private-* ]] || fail "--force prints a value it drops: $out"
run --force
[ -z "$(before_writing)" ] || fail "--force with nothing to drop says something is dropped: $out"
run --state-token "$token"
run --koios-url "$url" --network-magic 42 --network-time "$chain" --state-token "$token" --force
[[ $(before_writing) != *state-token* && $(before_writing) == *koios-url* && $(before_writing) != *signing-key* ]] || fail "--force that keeps the token: $out"
printf '%s\n' '{"blueprint": "private value", "state-token": "'"$other"'"}' >singular.json
run --koios-url "$url" --network-magic 42 --network-time "$chain" --force
[[ $(before_writing) == *"more than a state token"* && $(before_writing) == *"demo-settings --state-token $other"* && $out$said != *"private value"* ]] || fail "--force over a singular.json with more in it: $out"
printf '%s\n' '{"blueprint": "private value"}' >singular.json
run --force
[[ $(before_writing) == *"more than a state token"* && $out$said != *"private value"* ]] || fail "--force over a singular.json without a token: $out"

[ "$failures" -eq 0 ] || { printf 'check-demo-settings: %s checks failed\n' "$failures" >&2; exit 1; }
printf 'check-demo-settings: another chain, the state token alone, a failed write and --show are as stated\n'
