# demo-settings: write the settings of the demo: the wallet configuration file of the shared wallet settings (the chain), and singular.json in the working directory (the registry)
#
#   demo-settings [--koios-url URL --network-magic N --network-time DIR] [--state-token POLICY.NAME] [--force]
#
# The chain (provider address, network magic, network time folder) is made of shared wallet settings, read by every ckeri command, by `ckeri wallet` and by Singular from the wallet
# configuration file $XDG_CONFIG_HOME/cwt/config.yaml (under $HOME/.config when the variable is not set). With no chain flag it is preprod (its Koios address and magic 1), whose network
# time is the recording packaged with the commands, so none is written; any other test chain needs all three. The registry is the other file: singular.json in the working directory holds
# the state token, which is left out before the registry exists (the deploy prints it) and given once it does or when the registry was given to the person.
# --state-token alone changes the state token and nothing else: the wallet configuration file is made (preprod's) only when there is none, and singular.json is written only when
# it is absent or holds nothing but {} or one state token; any other content is left as it is. Otherwise an existing file is not overwritten unless --force says so.
# Both files are looked at before either is written. What was written is printed.
# Only the shell's own builtins, mkdir and rm are used: the shell holds no other program for this.
usage() {
  printf 'usage: demo-settings [--koios-url URL --network-magic N --network-time DIR] [--state-token POLICY.NAME] [--force]\n' >&2
}
refuse() {
  printf 'demo-settings: %s\n' "$1" >&2
  exit "${2:-1}"
}
token=
url=
magic=
time_folder=
force=no
while [ $# -gt 0 ]; do
  case $1 in
    --state-token | --koios-url | --network-magic | --network-time)
      [ $# -ge 2 ] && [ -n "$2" ] || refuse "$1 needs a value" 2
      case $1 in
        --state-token) token=$2 ;;
        --koios-url) url=$2 ;;
        --network-magic) magic=$2 ;;
        --network-time) time_folder=$2 ;;
      esac
      shift 2
      ;;
    --force)
      force=yes
      shift
      ;;
    -h | --help)
      printf '%s\n' \
        'demo-settings writes the settings the demo commands read: the chain in the wallet configuration file, the registry in singular.json.' \
        '' \
        'usage: demo-settings [--koios-url URL --network-magic N --network-time DIR] [--state-token POLICY.NAME] [--force]' \
        '' \
        '  --koios-url URL            address the commands read the chain through (default: preprod'"'"'s)' \
        '  --network-magic N          number of the test network (default: 1, preprod); mainnet is refused' \
        '  --network-time DIR         network time folder of the chain; needed for every chain but preprod' \
        '  --state-token POLICY.NAME  the registry; alone, it changes nothing else' \
        '  --force                    replace files that exist' \
        '' \
        'example: demo-settings --koios-url http://127.0.0.1:39145/api/v1 --network-magic 42 --network-time /home/me/time'
      exit 0
      ;;
    *)
      printf 'demo-settings: %s is not a flag it reads\n' "$1" >&2
      usage
      exit 2
      ;;
  esac
done
if [ -n "$token" ] && ! [[ $token =~ ^[0-9a-f]{56}\.[0-9a-f]{64}$ ]]; then
  refuse "a state token is POLICY.NAME, each part in hex (56 and 64 characters); $token is not" 2
fi

# yaml_value TEXT: TEXT as a value of the wallet configuration file, in quotes when it holds more than plain characters
yaml_value() {
  local quote="'"
  if [[ $1 =~ ^[A-Za-z0-9_./:@%+=-]+$ ]]; then
    printf '%s' "$1"
  else
    printf '%s' "$quote${1//$quote/$quote$quote}$quote"
  fi
}

chain_given=no
if [ -n "$url$magic$time_folder" ]; then
  chain_given=yes
  missing=
  [ -n "$url" ] || missing="$missing --koios-url"
  [ -n "$magic" ] || missing="$missing --network-magic"
  [ -n "$time_folder" ] || [ "$magic" = 1 ] || missing="$missing --network-time"
  [ -z "$missing" ] || refuse "a chain is --koios-url, --network-magic and, when it is not preprod, --network-time; missing:$missing" 2
  [[ $magic =~ ^(0|[1-9][0-9]{0,9})$ ]] || refuse "--network-magic is a number, written without a leading zero; $magic is not" 2
  [ "$magic" -ne 764824073 ] || refuse "--network-magic $magic is mainnet; the demo is for test networks only" 2
  [[ $url =~ ^https?://[^[:space:]\"\'#{}\\]+$ ]] || refuse "--koios-url is an http or https address without spaces, quotes or #; $url is not" 2
  wallet_text="koios-url: $(yaml_value "$url")"$'\n'"network-magic: $magic"
  if [ -n "$time_folder" ]; then
    [[ $time_folder == /* ]] || time_folder=$PWD/$time_folder
    [[ $time_folder != *$'\n'* ]] || refuse "--network-time is one folder; its name holds a line break" 2
    for part in time-manifest.json shelley-genesis.json era-history.cbor; do
      [ -r "$time_folder/$part" ] || refuse "--network-time $time_folder is not a network time folder: no readable $part in it" 2
    done
    wallet_text="$wallet_text"$'\n'"network-time: $(yaml_value "$time_folder")"
  fi
else
  wallet_text=$'koios-url: https://preprod.koios.rest/api/v1\nnetwork-magic: 1'
fi
registry_text='{}'
if [ -n "$token" ]; then
  registry_text=$'{\n  "state-token": "'"$token"$'"\n}'
fi
wallet_directory=${XDG_CONFIG_HOME:-${HOME:?demo-settings: HOME is not set}/.config}/cwt
wallet_file=$wallet_directory/config.yaml

# can_write PATH TEXT: TEXT can be written beside PATH: a full disk or a folder that is not writable is found before PATH is touched. The file of the trial is removed only when this
# run made it
can_write() {
  local trial=$1.new-$$ written=0
  set -o noclobber
  if { : >"$trial"; } 2>/dev/null; then
    { printf '%s\n' "$2" >>"$trial"; } 2>/dev/null || written=1
    rm -f "$trial" 2>/dev/null
  else
    written=1
  fi
  set +o noclobber
  return "$written"
}
# look PATH TEXT MAY_REPLACE: refuses a PATH this run cannot write TEXT to. Both files are looked at before either is written, so a refusal leaves both as they were
look() {
  [ ! -L "$1" ] || refuse "$1 is a link; settings are not written through it, and nothing was written"
  if [ -e "$1" ]; then
    [ "$3" = yes ] || refuse "$1 exists and is left as it is; run it again with --force to replace it"
    [ -f "$1" ] && [ -r "$1" ] && [ -w "$1" ] || refuse "cannot write $1; nothing was written"
  fi
  can_write "$1" "$2" || refuse "cannot write $1; nothing was written"
}
# replace_file PATH TEXT: the file that exists is replaced; when it cannot be written it is left as it was
replace_file() {
  local former
  former=$(<"$1")
  if ! { printf '%s\n' "$2" >|"$1"; } 2>/dev/null; then
    { printf '%s\n' "$former" >|"$1"; } 2>/dev/null
    refuse "cannot write $1; check what it holds before the next command"
  fi
}
# create_file PATH TEXT: the file is created, or the command refuses. noclobber makes the shell create the file exclusively (O_EXCL), so there is no moment between a look and a write
# in which another run or a link can make the write land on something that exists: a file, a file made a moment ago, a link, even a link to nothing, is left as it is
create_file() {
  local made=0
  set -o noclobber
  { printf '%s\n' "$2" >"$1"; } 2>/dev/null || made=1
  set +o noclobber
  [ "$made" -eq 0 ] && return
  if [ -e "$1" ] || [ -L "$1" ]; then
    refuse "$1 exists and is left as it is; run it again with --force to replace it"
  fi
  refuse "cannot write $1"
}
# write_file PATH TEXT MAY_REPLACE: a file that exists is replaced only when it may be; any other file must be new
write_file() {
  if [ "$3" = yes ] && [ -e "$1" ]; then
    replace_file "$1" "$2"
  else
    create_file "$1" "$2"
  fi
}

mkdir -p "$wallet_directory" || refuse "cannot make $wallet_directory"

if [ -n "$token" ] && [ "$chain_given" = no ]; then
  # the state token alone. The shell has no program that reads JSON, so singular.json is written only when it holds nothing this command would have to keep: what this command
  # itself writes, {} or one state token
  there=no
  wallet_there=no
  { [ ! -e "$wallet_file" ] && [ ! -L "$wallet_file" ]; } || wallet_there=yes
  if [ -e singular.json ] && [ ! -L singular.json ]; then
    there=yes
    space='[[:space:]]*'
    written_registry="^$space\{$space(\"state-token\"$space:$space\"[0-9a-f]{56}\.[0-9a-f]{64}\"$space)?\}$space\$"
    [ -f singular.json ] && [ -r singular.json ] || refuse "cannot read singular.json; nothing was written"
    [[ $(<singular.json) =~ $written_registry ]] ||
      refuse "singular.json holds more than a state token, which this command cannot keep; it is left as it is"
  fi
  look singular.json "$registry_text" "$there"
  [ "$wallet_there" = yes ] || look "$wallet_file" "$wallet_text" no
  [ "$wallet_there" = yes ] || create_file "$wallet_file" "$wallet_text"
  write_file singular.json "$registry_text" "$there"
  if [ "$wallet_there" = yes ]; then
    printf 'demo-settings: %s is left as it is\n' "$wallet_file"
  else
    printf 'demo-settings: wrote %s:\n%s\n' "$wallet_file" "$wallet_text"
  fi
  printf 'demo-settings: wrote singular.json:\n%s\n' "$registry_text"
else
  look "$wallet_file" "$wallet_text" "$force"
  look singular.json "$registry_text" "$force"
  former_registry=
  [ ! -e singular.json ] || former_registry=$(<singular.json)
  write_file "$wallet_file" "$wallet_text" "$force"
  write_file singular.json "$registry_text" "$force"
  printf 'demo-settings: wrote %s:\n%s\n' "$wallet_file" "$wallet_text"
  printf 'demo-settings: wrote singular.json:\n%s\n' "$registry_text"
  if [[ $former_registry == *'"state-token"'* ]] && { [ -z "$token" ] || [[ $former_registry != *"$token"* ]]; }; then
    printf 'demo-settings: the state token singular.json held before is not in it any more\n'
  fi
fi
