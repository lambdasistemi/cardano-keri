# demo-settings: write singular.json, the one settings file of the demo, in the working directory (the demo shell's own command)
#
#   demo-settings [--state-token POLICY.NAME] [--force]
#
# The provider (preprod's Koios) and the network (magic 1) are built in; the packaged recording of preprod's network time is the default of the commands, so no
# network time is written. The state token is the registry's: leave it out before the registry exists (the deploy prints it), give it once it does or when the
# registry was given to the person. An existing singular.json is not overwritten unless --force says so. What was written is printed.
# Only the shell's own builtins are used: the shell holds no other program for this.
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
text=$(printf '{\n  "koios-url": "https://preprod.koios.rest/api/v1",\n  "network-magic": 1')
if [ -n "$token" ]; then
  text=$text$(printf ',\n  "state-token": "%s"' "$token")
fi
text=$text$(printf '\n}')
if [ "$force" = yes ]; then
  # told to replace: the redirection that truncates
  printf '%s\n' "$text" >|singular.json || { printf 'demo-settings: cannot write singular.json here\n' >&2; exit 1; }
else
  # not told: the file is created, or the command refuses. With noclobber the shell creates the file exclusively (O_EXCL), so there is no moment between a look and a write
  # in which another run or a link can make the write land on something that exists: a file, a file made a moment ago, a link, even a link to nothing, is left as it is
  set -o noclobber
  if ! { printf '%s\n' "$text" >singular.json; } 2>/dev/null; then
    if [ -e singular.json ] || [ -L singular.json ]; then
      printf 'demo-settings: singular.json exists here and is left as it is; run it again with --force to replace it\n' >&2
    else
      printf 'demo-settings: cannot write singular.json here\n' >&2
    fi
    exit 1
  fi
fi
printf 'demo-settings: wrote singular.json:\n%s\n' "$text"
