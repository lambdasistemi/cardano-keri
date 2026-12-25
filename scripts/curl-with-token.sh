# How a script of this repository sends a token to a server. It is sourced, not run.
#
# Every account of a machine can read the arguments of every process, so a token is never one. curl reads the header from a pipe of the shell (`--header @file`):
# printf is part of the shell, so no program is started with the value, and nothing is written to disk. `set +x` keeps the value out of the trace of a caller that
# runs with -x, and the test for the variable expands to "set", not to its value.

# curl_with_token <environment variable> <curl arguments>... : curl, with `Authorization: Bearer <value>` when the variable is set and not empty, and without the header
# otherwise. The status is curl's.
curl_with_token() {
  local name=$1
  shift
  if [[ -n ${!name:+set} ]]; then
    curl --header @<(set +x; printf 'Authorization: Bearer %s\n' "${!name}") "$@"
  else
    curl "$@"
  fi
}
