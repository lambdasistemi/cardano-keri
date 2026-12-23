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
replaced='what singular.json held before is replaced'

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

# ---- a chain written over a singular.json that held anything but {} says that what it held is replaced
fresh former-replaced
run --force
[[ $out != *"$replaced"* ]] || fail "a chain on an empty folder says something was replaced: $out"
run --force
[[ $out != *"$replaced"* ]] || fail "a chain over {} says something was replaced: $out"
for content in "{\"state-token\": \"$token\"}" '{"state\u002dtoken": "x"}' '{"blueprint": "private value"}'; do
  printf '%s\n' "$content" >singular.json
  run --koios-url "$url" --network-magic 42 --network-time "$chain" --force
  [ "$status" -eq 0 ] || fail "a chain over [$content]: refused: $said"
  expect_file "a chain over [$content]" singular.json '{}'
  [[ $out == *"$replaced"* ]] || fail "a chain over [$content] does not say it is replaced: $out"
  [[ $out$said != *"private value"* ]] || fail "a chain over [$content]: the former content is printed"
done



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
[[ $out == *"not asked"* ]] || fail "show does not say the provider was not asked: $out"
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

[ "$failures" -eq 0 ] || { printf 'check-demo-settings: %s checks failed\n' "$failures" >&2; exit 1; }
printf 'check-demo-settings: another chain, the state token alone, a failed write and --show are as stated\n'
