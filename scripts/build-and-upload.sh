#!/usr/bin/env bash
# build-and-upload.sh <the arguments of nix build>
#
# Builds them, then puts their results into the cache by name, whether they were
# built now or found already in the store. The daemon of cachix-action uploads
# only what the job's own nix builds, so a result found ready is never sent, and
# a request still waiting when the job ends is dropped without a word.
#
# The exit is the build's: nothing after the build can change it, and a result
# that does not reach the cache is a warning. A call that fails still sends the
# results it finished.
set -euo pipefail

cache=paolino
# the most that all that follows the build may add to one job, in seconds, over
# all its calls: RUNNER_TEMP is the job's own folder
limit=${CHECK_UPLOAD_SECONDS:-110}
used_file=${RUNNER_TEMP:+$RUNNER_TEMP/check-upload-seconds}
# the token is for `cachix push` alone: nothing else started here inherits it
unset upload_token
upload_token=${CACHIX_AUTH_TOKEN:-}
unset CACHIX_AUTH_TOKEN

installables=()
eval_flags=()
for arg in "$@"; do
    case $arg in
    *'#'*) installables+=("$arg") ;;
    --no-write-lock-file) eval_flags+=("$arg") ;;
    esac
done

if ! printed=$(mktemp); then
    echo "::warning::no temporary file: the results of this build are not uploaded"
    exec nix build "$@"
fi
trap 'rm -f "$printed" || :' EXIT
status=0
nix build --print-out-paths "$@" >"$printed" || status=$?

# run a command in what is left of the job's time
within() {
    local left=$((deadline - SECONDS))
    [ "$left" -gt 0 ] && timeout --kill-after=1 "$left" "$@"
}

not_uploaded() { # <why> <name...>
    local why=$1 name
    shift
    for name in "$@"; do
        echo "::warning::not uploaded, $why: $name"
    done
}

# the results of this call, put into the cache and asked for
send() {
    local paths=() drvs drv_list path left pushed=0
    if [ "$status" = 0 ]; then
        mapfile -t paths <"$printed"
    # nix names no result of a failed call: ask which of the results it was to
    # produce are in the store
    else
        if drvs=$(within nix path-info --derivation "${eval_flags[@]}" "${installables[@]}" 2>/dev/null) &&
            [ -n "$drvs" ]; then
            mapfile -t drv_list <<<"$drvs"
            while IFS= read -r path; do
                if within nix path-info "$path" >/dev/null 2>&1; then paths+=("$path"); fi
            done < <(within nix-store --query --outputs "${drv_list[@]}")
        fi
        if [ "$SECONDS" -ge "$deadline" ]; then
            echo "::warning::the upload time ran out while looking up what the failed build had finished"
        fi
    fi
    [ "${#paths[@]}" -gt 0 ] || return 0

    left=$((deadline - SECONDS))
    if [ "$left" -lt 4 ]; then
        not_uploaded "this job has used its upload time" "${paths[@]}"
        return 0
    fi
    CACHIX_AUTH_TOKEN=$upload_token \
        timeout --kill-after=5 $((left * 3 / 4)) cachix push "$cache" "${paths[@]}" || pushed=$?

    # asked, not believed; nothing nix remembers hearing may answer for now
    for path in "${paths[@]}"; do
        if within nix path-info --store "https://$cache.cachix.org" \
            --option narinfo-cache-negative-ttl 0 --option narinfo-cache-positive-ttl 0 \
            "$path" >/dev/null 2>&1; then
            echo "200 $path"
        else
            echo "::warning::not at the cache: $path (cachix push exit $pushed)"
        fi
    done
}

# all that follows the build; the token and the spent time are asked first
upload() {
    local used=0 from=$SECONDS deadline names
    if [ -z "$upload_token" ]; then
        echo "no cachix token in this run: the results are not uploaded"
        return 0
    fi
    if [ -n "$used_file" ] && [ -f "$used_file" ]; then read -r used <"$used_file" || true; fi
    [[ $used =~ ^[0-9]+$ ]] || used=0
    deadline=$((from + limit - used))
    if [ $((limit - used)) -lt 4 ]; then
        # a failed build has printed no result: name what it was asked for
        names=("${installables[@]}")
        if [ "$status" = 0 ]; then mapfile -t names <"$printed"; fi
        not_uploaded "this job has used its upload time" "${names[@]}"
        return 0
    fi
    send
    [ -z "$used_file" ] || echo $((used + SECONDS - from)) >"$used_file"
}

# a failure in there ends the subshell or warns, and the build's verdict stands
(upload) || echo "::warning::the upload after the build did not run to its end" || true
exit "$status"
