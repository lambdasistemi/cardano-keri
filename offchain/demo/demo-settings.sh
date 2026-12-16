# demo-settings: write the settings of the demo: the wallet configuration file of the shared wallet settings (the chain), and singular.json in the working directory (the registry)
#
#   demo-settings [--state-token POLICY.NAME] [--force]
#
# The provider (preprod's Koios) and the network (magic 1) are shared wallet settings, read by every ckeri command, by `ckeri wallet` and by Singular from the wallet configuration file
# $XDG_CONFIG_HOME/cwt/config.yaml (under $HOME/.config when the variable is not set); the packaged recording of preprod's network time is the default of the commands, so no network time is
# written. The registry is the other file: singular.json in the working directory holds the state token, which is left out before the registry exists (the deploy prints it) and given once it
# does or when the registry was given to the person. An existing file is not overwritten unless --force says so. What was written is printed.
# Only the shell's own builtins and mkdir are used: the shell holds no other program for this.
usage() {
  printf 'usage: demo-settings [--state-token POLICY.NAME] [--force]\n' >&2
}
token=
force=no
while [ $# -gt 0 ]; do
  case $1 in
    --state-token)
      [ $# -ge 2 ] || { printf 'demo-settings: --state-token needs a value\n' >&2; usage; exit 2; }
      token=$2
      shift 2
      ;;
    --force)
      force=yes
      shift
      ;;
    -h | --help)
      usage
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
  printf 'demo-settings: a state token is POLICY.NAME, each part in hex (56 and 64 characters); %s is not\n' "$token" >&2
  exit 2
fi
wallet_text=$(printf 'koios-url: https://preprod.koios.rest/api/v1\nnetwork-magic: 1')
registry_text='{}'
if [ -n "$token" ]; then
  registry_text=$(printf '{\n  "state-token": "%s"\n}' "$token")
fi
wallet_directory=${XDG_CONFIG_HOME:-${HOME:?demo-settings: HOME is not set}/.config}/cwt
wallet_file=$wallet_directory/config.yaml

# write_file PATH TEXT: the file is created, or the command refuses. Told to replace (--force), the redirection truncates; not told, noclobber makes the shell create
# the file exclusively (O_EXCL), so there is no moment between a look and a write in which another run or a link can make the write land on something that exists: a file, a file
# made a moment ago, a link, even a link to nothing, is left as it is
write_file() {
  if [ "$force" = yes ]; then
    printf '%s\n' "$2" >|"$1" || { printf 'demo-settings: cannot write %s\n' "$1" >&2; exit 1; }
  else
    set -o noclobber
    if ! { printf '%s\n' "$2" >"$1"; } 2>/dev/null; then
      if [ -e "$1" ] || [ -L "$1" ]; then
        printf 'demo-settings: %s exists and is left as it is; run it again with --force to replace it\n' "$1" >&2
      else
        printf 'demo-settings: cannot write %s\n' "$1" >&2
      fi
      exit 1
    fi
    set +o noclobber
  fi
}
mkdir -p "$wallet_directory" || { printf 'demo-settings: cannot make %s\n' "$wallet_directory" >&2; exit 1; }
write_file "$wallet_file" "$wallet_text"
write_file singular.json "$registry_text"
printf 'demo-settings: wrote %s:\n%s\n' "$wallet_file" "$wallet_text"
printf 'demo-settings: wrote singular.json:\n%s\n' "$registry_text"
