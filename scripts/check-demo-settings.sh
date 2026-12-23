#!/usr/bin/env bash
# demo-settings on a chain that is not preprod, the state token alone, and a write that fails
#   check-demo-settings.sh FOLDER
#
# FOLDER is empty and is the caller's to remove. The `demo-settings` judged is the one on the PATH; check-demo-shell.sh runs this inside the demo shell,
# so only the shell's own builtins and programs are used here (cat, mkdir, rm).
set -u
work=${1:?usage: check-demo-settings.sh FOLDER}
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
# run ARGS...: demo-settings, its status in $status and its standard error in $said
run() {
  said=$(demo-settings "$@" 2>&1 >/dev/null)
  status=$?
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

fresh token-keeps-keys
printf '{"blueprint": "/x/plutus.json"}\n' >singular.json
mkdir -p "$XDG_CONFIG_HOME/cwt"
printf '%s\nsigning-key-vault: /v\n' "$local_text" >"$wallet"
run --state-token "$token"
expect_file "token beside another key" singular.json '{"state-token": "'"$token"'", "blueprint": "/x/plutus.json"}'
expect_file "token beside another key" "$wallet" "$local_text"$'\nsigning-key-vault: /v'
run --state-token "$other"
expect_file "token replaced beside another key" singular.json '{"state-token": "'"$other"'", "blueprint": "/x/plutus.json"}'

fresh token-empty-home
run --state-token "$token"
[ "$status" -eq 0 ] || fail "token on an empty folder: refused: $said"
expect_file "token on an empty folder" "$wallet" "$preprod_text"
expect_file "token on an empty folder" singular.json $'{\n  "state-token": "'"$token"$'"\n}'

# ---- what cannot be edited or written is refused in one line and the former file is still there
fresh not-an-object
printf 'not json\n' >singular.json
run --state-token "$token"
expect_refusal "a settings file that is not an object" singular.json
expect_file "a settings file that is not an object" singular.json 'not json'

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

[ "$failures" -eq 0 ] || { printf 'check-demo-settings: %s checks failed\n' "$failures" >&2; exit 1; }
printf 'check-demo-settings: another chain, the state token alone and a failed write are as stated\n'
