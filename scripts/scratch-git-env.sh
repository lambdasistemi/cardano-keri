# shellcheck shell=bash
# Sourced by a script before it touches a scratch repository: from here on git reads neither the caller's repository nor anybody's settings.

# git names the variables that point it at a repository or bring settings in past the configuration files (GIT_DIR, GIT_CONFIG_COUNT and the others),
# as a git alias, a hook or `git rebase --exec` sets them. The assignment stands alone, so that a git that cannot answer stops the script instead of
# unsetting nothing.
git_repository_variables="$(git rev-parse --local-env-vars)"
# shellcheck disable=SC2086 # one name per word
unset $git_repository_variables

# git does not climb out of the temporary folder into a checkout around it, where a scratch repository is missing that a script expects
temporary_folder="$(cd "${TMPDIR:-/tmp}" && pwd -P)"
[[ "$temporary_folder" != *:* ]] || { echo "the temporary folder $temporary_folder has a colon in its path, which git reads as a list of folders: set TMPDIR to one without" >&2; exit 1; }
export GIT_CEILING_DIRECTORIES="$temporary_folder"

# no global or system configuration, and none of the person's ignore or attribute files; the author is given here
export GIT_CONFIG_GLOBAL=/dev/null GIT_CONFIG_NOSYSTEM=1 XDG_CONFIG_HOME=/dev/null
export GIT_AUTHOR_NAME=test GIT_AUTHOR_EMAIL=test@test.invalid GIT_COMMITTER_NAME=test GIT_COMMITTER_EMAIL=test@test.invalid
