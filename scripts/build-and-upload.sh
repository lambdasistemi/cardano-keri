#!/usr/bin/env bash
# build-and-upload.sh <the arguments of nix build>
#
# Builds them, then puts their results into the cache by name, whether they were
# built now or found already in the store. The daemon of cachix-action uploads
# only what the job's own nix builds, so a result found ready is never sent, and
# a request still waiting when the job ends is dropped without a word.
#
# The exit is the build's. A result that does not reach the cache is a warning.
# A call that fails still sends the results it finished.
set -euo pipefail

cache=paolino
# the most the uploads and the questions after them may add to one job, in
# seconds, over all its calls: RUNNER_TEMP is the job's own folder
limit=${CHECK_UPLOAD_SECONDS:-110}
used_file=${RUNNER_TEMP:+$RUNNER_TEMP/check-upload-seconds}

installables=()
eval_flags=()
for arg in "$@"; do
    case $arg in
    *'#'*) installables+=("$arg") ;;
    --no-write-lock-file) eval_flags+=("$arg") ;;
    esac
done

printed=$(mktemp)
trap 'rm -f "$printed"' EXIT
status=0
nix build --print-out-paths "$@" >"$printed" || status=$?

paths=()
if [ "$status" = 0 ]; then
    mapfile -t paths <"$printed"
# nix names no result of a failed call: ask which of the results it was to
# produce are in the store
elif drvs=$(nix path-info --derivation "${eval_flags[@]}" "${installables[@]}" 2>/dev/null) && [ -n "$drvs" ]; then
    mapfile -t drv_list <<<"$drvs"
    while IFS= read -r path; do
        if nix path-info "$path" >/dev/null 2>&1; then paths+=("$path"); fi
    done < <(nix-store --query --outputs "${drv_list[@]}")
fi
[ "${#paths[@]}" -gt 0 ] || exit "$status"

if [ -z "${CACHIX_AUTH_TOKEN:-}" ]; then
    echo "no cachix token in this run: the results are not uploaded"
    exit "$status"
fi

used=0
if [ -n "$used_file" ] && [ -r "$used_file" ]; then read -r used <"$used_file"; fi
left=$((limit - used))
if [ "$left" -lt 4 ]; then
    for path in "${paths[@]}"; do
        echo "::warning::not uploaded, this job has used its upload time: $path"
    done
    exit "$status"
fi

from=$SECONDS
deadline=$((from + left))
pushed=0
timeout --kill-after=5 $((left * 3 / 4)) cachix push "$cache" "${paths[@]}" || pushed=$?

# asked, not believed; nothing nix remembers hearing may answer for now
for path in "${paths[@]}"; do
    remaining=$((deadline - SECONDS))
    if [ "$remaining" -gt 0 ] &&
        timeout --kill-after=1 "$remaining" nix path-info --store "https://$cache.cachix.org" \
            --option narinfo-cache-negative-ttl 0 --option narinfo-cache-positive-ttl 0 \
            "$path" >/dev/null 2>&1; then
        echo "200 $path"
    else
        echo "::warning::not at the cache: $path (cachix push exit $pushed)"
    fi
done
[ -z "$used_file" ] || echo $((used + SECONDS - from)) >"$used_file"
exit "$status"
