#!/usr/bin/env bash
# Run a command with a folder made for this run, and remove the folder however the command ends. On the project's runners a fixed name under
# RUNNER_TEMP can still be there from an earlier job.
#   run-in-fresh-folder.sh NAME COMMAND [ARGUMENT...]     {} in an argument stands for the folder, which is RUNNER_TEMP/NAME.<random>
# RED_REPORT, when set, is a command given the folder after a red result and before the folder goes: nobody can read it on a runner, so what is
# needed from it has to be in the log.
set -uo pipefail
name=$1
shift
folder=$(mktemp -d "${RUNNER_TEMP:-${TMPDIR:-/tmp}}/$name.XXXXXX") || exit 1
trap 'rm -rf -- "$folder"' EXIT
status=0
"${@//\{\}/$folder}" || status=$?
if ((status)) && [[ -n ${RED_REPORT:-} ]]; then
    # shellcheck disable=SC2086 # the report is a command with its first arguments
    $RED_REPORT "$folder" || echo "the report of the red run failed"
fi
exit "$status"
