# demo-settings: write the settings of the demo: the wallet configuration file of the shared wallet settings (the chain), and singular.json in the working directory (the registry)
#
#   demo-settings [--koios-url URL --network-magic N --network-time DIR] [--state-token POLICY.NAME] [--force]
#
# The chain (provider address, network magic, network time folder) is made of shared wallet settings, read by every ckeri command, by `ckeri wallet` and by Singular from the wallet
# configuration file $XDG_CONFIG_HOME/cwt/config.yaml (under $HOME/.config when the variable is not set). With no chain flag it is preprod (its Koios address and magic 1), whose network
# time is the recording packaged with the commands, so none is written; any other test chain needs all three. The registry is the other file: singular.json in the working directory holds
# the state token, which is left out before the registry exists (the deploy prints it) and given once it does or when the registry was given to the person.
# --state-token alone changes the state token and nothing else: the wallet configuration file is made (preprod's) only when there is none, and every other key of singular.json is kept.
# Otherwise an existing file is not overwritten unless --force says so. What was written is printed.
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
  [[ $magic =~ ^[0-9]+$ ]] || refuse "--network-magic is a number; $magic is not" 2
  [ "$magic" != 764824073 ] || refuse "--network-magic $magic is mainnet; the demo is for test networks only" 2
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

# can_write PATH TEXT: TEXT can be written beside PATH: a full disk or a folder that is not writable is found before PATH is touched
can_write() {
  local trial=$1.new-$$ written=0
  set -o noclobber
  { printf '%s\n' "$2" >"$trial"; } 2>/dev/null || written=1
  set +o noclobber
  rm -f "$trial" 2>/dev/null
  return "$written"
}
# replace_file PATH TEXT: the file that exists is replaced; when it cannot be written it is left as it was
replace_file() {
  local former
  former=$(<"$1")
  can_write "$1" "$2" || refuse "cannot write $1; it is left as it was"
  if ! { printf '%s\n' "$2" >|"$1"; } 2>/dev/null; then
    { printf '%s\n' "$former" >|"$1"; } 2>/dev/null
    refuse "cannot write $1; check what it holds before the next command"
  fi
}
# create_file PATH TEXT: the file is created, or the command refuses. noclobber makes the shell create the file exclusively (O_EXCL), so there is no moment between a look and a write
# in which another run or a link can make the write land on something that exists: a file, a file made a moment ago, a link, even a link to nothing, is left as it is
create_file() {
  local made=0
  can_write "$1" "$2" || refuse "cannot write $1"
  set -o noclobber
  { printf '%s\n' "$2" >"$1"; } 2>/dev/null || made=1
  set +o noclobber
  [ "$made" -eq 0 ] && return
  if [ -e "$1" ] || [ -L "$1" ]; then
    refuse "$1 exists and is left as it is; run it again with --force to replace it"
  fi
  refuse "cannot write $1"
}
# write_file PATH TEXT: told to replace (--force), an existing file is replaced; not told, the file must be new
write_file() {
  if [ "$force" = yes ] && [ -e "$1" ]; then
    replace_file "$1" "$2"
  else
    create_file "$1" "$2"
  fi
}

# with_token TEXT: the flat JSON object TEXT with the state token set and every other key as it was; it fails when TEXT is not such an object
with_token() {
  local string='"([^"\\]|\\.)*"' value member body held
  value="($string|-?[0-9]+(\\.[0-9]+)?([eE][+-]?[0-9]+)?|true|false|null)"
  member="[[:space:]]*$string[[:space:]]*:[[:space:]]*$value[[:space:]]*"
  [[ $1 =~ ^[[:space:]]*\{(($member,)*$member|[[:space:]]*)\}[[:space:]]*$ ]] || return 1
  body=${BASH_REMATCH[1]}
  if [[ $1 =~ (\"state-token\"[[:space:]]*:[[:space:]]*)$value ]]; then
    held=${BASH_REMATCH[0]}
    printf '%s' "${1/"$held"/"${BASH_REMATCH[1]}\"$token\""}"
  elif [[ $body =~ ^[[:space:]]*$ ]]; then
    printf '%s' "$registry_text"
  else
    printf '%s' "${1%%\{*}{\"state-token\": \"$token\", ${1#*\{}"
  fi
}

mkdir -p "$wallet_directory" || refuse "cannot make $wallet_directory"

if [ -n "$token" ] && [ "$chain_given" = no ]; then
  # the state token alone
  [ ! -L singular.json ] || refuse "singular.json is a link; the state token is not written through it"
  if [ -e singular.json ]; then
    registry_text=$(with_token "$(<singular.json)") ||
      refuse "singular.json is not one JSON object of text and number values; it is left as it is"
  fi
  wallet_written=no
  if ! [ -e "$wallet_file" ] && ! [ -L "$wallet_file" ]; then
    create_file "$wallet_file" "$wallet_text"
    wallet_written=yes
  fi
  if [ -e singular.json ]; then
    replace_file singular.json "$registry_text"
  else
    create_file singular.json "$registry_text"
  fi
  if [ "$wallet_written" = yes ]; then
    printf 'demo-settings: wrote %s:\n%s\n' "$wallet_file" "$wallet_text"
  else
    printf 'demo-settings: %s is left as it is\n' "$wallet_file"
  fi
else
  write_file "$wallet_file" "$wallet_text"
  write_file singular.json "$registry_text"
  printf 'demo-settings: wrote %s:\n%s\n' "$wallet_file" "$wallet_text"
fi
printf 'demo-settings: wrote singular.json:\n%s\n' "$registry_text"
