# demo-settings: write the settings of the demo: the wallet configuration file of the shared wallet settings (the chain), and singular.json in the working directory (the registry)
#
#   demo-settings [--koios-url URL --network-magic N --network-time DIR] [--state-token POLICY.NAME] [--force]
#   demo-settings --show
#
# The chain (provider address, network magic, network time folder) is made of shared wallet settings, read by every ckeri command, by `ckeri wallet` and by Singular from the wallet
# configuration file $XDG_CONFIG_HOME/cwt/config.yaml (under $HOME/.config when the variable is not set). With no chain flag it is preprod (its Koios address and magic 1), whose network
# time is the recording packaged with the commands, so none is written; any other test chain needs all three. The registry is the other file: singular.json in the working directory holds
# the state token, which is left out before the registry exists (the deploy prints it) and given once it does or when the registry was given to the person.
# --state-token alone changes the state token and nothing else: the wallet configuration file is made (preprod's) only when there is none, and singular.json is written only when
# it is absent or holds nothing but {} or one state token; any other content is left as it is. Otherwise an existing file is not overwritten unless --force says so, and a forced
# write says first what it drops: the names of the keys, and the state token.
# Both files are looked at before either is written. What was written is printed, an address without what it may carry of a password.
# --show writes nothing: it prints what the two files hold of what this script knows, names what is missing, unreadable or unknown, and exits 0 only when all is well. It does not ask
# the provider, it prints no comment, and no value of a key it does not know.
# Only the shell's own builtins, mkdir and rm are used: the shell holds no other program for this.
usage() {
  printf 'usage: demo-settings [--koios-url URL --network-magic N --network-time DIR] [--state-token POLICY.NAME] [--force]\n       demo-settings --show\n' >&2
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
if [ $# -gt 1 ]; then
  for given in "$@"; do
    [ "$given" != --show ] || { printf 'demo-settings: --show takes no other flag\n' >&2; usage; exit 2; }
  done
fi
show_only=no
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
    --show)
      show_only=yes
      shift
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
        '       demo-settings --show' \
        '' \
        '  --koios-url URL            address the commands read the chain through (default: preprod'"'"'s)' \
        '  --network-magic N          number of the test network (default: 1, preprod); mainnet is refused' \
        '  --network-time DIR         network time folder of the chain; needed for every chain but preprod' \
        '  --state-token POLICY.NAME  the registry; alone, it changes nothing else' \
        '  --force                    replace files that exist; what is not kept is said first' \
        '  --show                     print what the two files hold and whether they are complete; writes nothing' \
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
# read_setting LINE: sets key and value of one line of the wallet configuration file, the value without its quotes and without a comment;
# fails on a line that is not a key and a value
read_setting() {
  local text quoted rest quote="'" comment='^[[:space:]]*(#.*)?$'
  [[ $1 =~ ^([A-Za-z0-9_-]+):[[:space:]]*(.*)$ ]] || return 1
  key=${BASH_REMATCH[1]}
  text=${BASH_REMATCH[2]}
  # a quoted value ends at its closing quote; what follows is taken only when it is a comment
  if [[ $text =~ ^$quote(([^$quote]|$quote$quote)*)$quote(.*)$ ]]; then
    quoted=${BASH_REMATCH[1]//$quote$quote/$quote}
    rest=${BASH_REMATCH[3]}
  elif [[ $text =~ ^\"([^\"]*)\"(.*)$ ]]; then
    quoted=${BASH_REMATCH[1]}
    rest=${BASH_REMATCH[2]}
  else
    rest=none
  fi
  if [[ $rest =~ $comment ]]; then
    value=$quoted
  else
    [[ $text != '#'* ]] || text=
    text=${text%%[[:space:]]#*}
    value=${text%"${text##*[![:space:]]}"}
    # YAML's ways of writing no value, unquoted
    [[ $value != @(null|Null|NULL|'~') ]] || value=
  fi
}
# shown_address TEXT: TEXT without what an address may carry of a password: everything up to the last @, and everything from the first ?
# or # on. When an @ comes after a ? or #, nothing tells which part is the password, and only the scheme is left
shown_address() {
  local scheme= rest=$1 query=
  if [[ $1 =~ ^([A-Za-z][A-Za-z0-9+.-]*://)(.*)$ ]]; then
    scheme=${BASH_REMATCH[1]}
    rest=${BASH_REMATCH[2]}
  fi
  if [[ $rest =~ [?#].*@ ]]; then
    printf '%s…' "$scheme"
    return
  fi
  if [[ $rest == *[?#]* ]]; then
    rest=${rest%%[?#]*}
    query='?…'
  fi
  [[ $rest != *@* ]] || rest="…@${rest##*@}"
  printf '%s%s%s' "$scheme" "$rest" "$query"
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
  [[ $url =~ ^https?://[^[:space:]\"\'#{}\\]+$ ]] || refuse "--koios-url is an http or https address without spaces, quotes or #; $(shown_address "$url") is not" 2
  chain_text="network-magic: $magic"
  if [ -n "$time_folder" ]; then
    [[ $time_folder == /* ]] || time_folder=$PWD/$time_folder
    [[ $time_folder != *$'\n'* ]] || refuse "--network-time is one folder; its name holds a line break" 2
    for part in time-manifest.json shelley-genesis.json era-history.cbor; do
      [ -r "$time_folder/$part" ] || refuse "--network-time $time_folder is not a network time folder: no readable $part in it" 2
    done
    chain_text="$chain_text"$'\n'"network-time: $(yaml_value "$time_folder")"
  fi
  wallet_text="koios-url: $(yaml_value "$url")"$'\n'"$chain_text"
  shown_text="koios-url: $(yaml_value "$(shown_address "$url")")"$'\n'"$chain_text"
else
  wallet_text=$'koios-url: https://preprod.koios.rest/api/v1\nnetwork-magic: 1'
  shown_text=$wallet_text
fi
registry_text='{}'
if [ -n "$token" ]; then
  registry_text=$'{\n  "state-token": "'"$token"$'"\n}'
fi
wallet_directory=${XDG_CONFIG_HOME:-${HOME:?demo-settings: HOME is not set}/.config}/cwt
wallet_file=$wallet_directory/config.yaml
# what this script itself writes to singular.json: {} or one state token, white space aside
space='[[:space:]]*'
written_registry="^$space\{$space(\"state-token\"$space:$space\"[0-9a-f]{56}\.[0-9a-f]{64}\"$space)?\}$space\$"

wrong=0
problem() {
  printf 'demo-settings: %s\n' "$1" >&2
  wrong=1
}
# show_chain: the lines of the wallet configuration file, and what the chain lacks
show_chain() {
  local line key value shown_url= shown_magic= shown_time= part
  if ! { [ -f "$wallet_file" ] && [ -r "$wallet_file" ]; }; then
    problem "there is no readable wallet configuration file at $wallet_file"
    return
  fi
  printf '%s:\n' "$wallet_file"
  while IFS= read -r line || [ -n "$line" ]; do
    [[ ! $line =~ ^[[:space:]]*(#.*)?$ ]] || continue
    if ! read_setting "$line"; then
      problem "$wallet_file holds a line this script does not read"
      continue
    fi
    case $key in
      koios-url | network-magic | network-time | koios-token-file | signing-key | signing-key-vault | vault-identity) ;;
      *)
        problem "$wallet_file holds a key this script does not know: $key"
        continue
        ;;
    esac
    if [ -z "$value" ]; then
      # the two that every chain needs are named as missing after the last line
      [[ $key == koios-url || $key == network-magic ]] || problem "$key has no value in $wallet_file"
      continue
    fi
    case $key in
      koios-url)
        shown_url=$value
        printf '  %s: %s\n' "$key" "$(shown_address "$value")"
        ;;
      *)
        [ "$key" != network-magic ] || shown_magic=$value
        [ "$key" != network-time ] || shown_time=$value
        printf '  %s: %s\n' "$key" "$value"
        ;;
    esac
  done <"$wallet_file"
  [ -n "$shown_url" ] || problem "koios-url is missing from $wallet_file"
  [ -n "$shown_magic" ] || problem "network-magic is missing from $wallet_file"
  [ "$shown_magic" != 764824073 ] || problem "network-magic $shown_magic is mainnet; the demo is for test networks only"
  if [ -n "$shown_time" ]; then
    for part in time-manifest.json shelley-genesis.json era-history.cbor; do
      [ -r "$shown_time/$part" ] || problem "network-time $shown_time has no readable $part"
    done
  elif [ -n "$shown_magic" ] && [ "$shown_magic" != 1 ]; then
    problem "network-time is missing from $wallet_file: every chain but preprod needs it"
  fi
}
# show_registry: singular.json of this folder, when it holds only what this script writes
show_registry() {
  if ! { [ -f singular.json ] && [ -r singular.json ]; }; then
    problem "there is no readable singular.json in this folder"
  elif [[ $(<singular.json) =~ $written_registry ]]; then
    printf 'singular.json:\n%s\n' "$(<singular.json)"
  else
    problem "singular.json holds more than a state token, which this script does not show"
  fi
}
if [ "$show_only" = yes ]; then
  show_chain
  show_registry
  printf 'demo-settings: these are the files only; whether the provider answers shows at the first ckeri command that reads the chain (registry deploy or register)\n'
  exit "$wrong"
fi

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
# say_dropped: before a forced write, what the files hold that the new ones will not: the keys of the wallet configuration file by name,
# and the state token of singular.json, which is no secret and is what gives the registry back
say_dropped() {
  local line key value gone= former former_token=
  if [ -e "$wallet_file" ]; then
    while IFS= read -r line || [ -n "$line" ]; do
      [[ ! $line =~ ^[[:space:]]*(#.*)?$ ]] || continue
      if ! read_setting "$line"; then
        gone="$gone, a line this script does not read"
      elif [[ $'\n'$wallet_text$'\n' != *$'\n'"$key: $(yaml_value "$value")"$'\n'* ]]; then
        gone="$gone, $key"
      fi
    done <"$wallet_file"
    [ -z "$gone" ] || printf 'demo-settings: --force replaces %s; what it holds for these is not kept: %s\n' "$wallet_file" "${gone#, }"
  fi
  [ -e singular.json ] || return 0
  former=$(<singular.json)
  [[ $former =~ $written_registry ]] ||
    printf 'demo-settings: --force replaces singular.json, which holds more than a state token: all of it is dropped\n'
  [[ ! $former =~ \"state-token\"[[:space:]]*:[[:space:]]*\"([0-9a-f]{56}\.[0-9a-f]{64})\" ]] || former_token=${BASH_REMATCH[1]}
  [ -z "$former_token" ] || [ "$former_token" = "$token" ] ||
    printf 'demo-settings: the state token of singular.json is dropped; put it back with: demo-settings --state-token %s\n' "$former_token"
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
  [ "$force" != yes ] || say_dropped
  write_file "$wallet_file" "$wallet_text" "$force"
  write_file singular.json "$registry_text" "$force"
  printf 'demo-settings: wrote %s:\n%s\n' "$wallet_file" "$shown_text"
  printf 'demo-settings: wrote singular.json:\n%s\n' "$registry_text"
fi
