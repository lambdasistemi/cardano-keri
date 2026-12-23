#!/usr/bin/env bash
# The result of a check reaches the cache, or the job says that it did not; and a
# failed build stays failed. Stand-ins take the place of nix, nix-store and
# cachix, so no network, no build and no upload: they record what they are asked
# and answer as each case tells them.
#
# Over the workflows: a check is built through scripts/build-and-upload.sh, in a
# step that has the cache's token and a job that has the cache's action.
#
#   check-build-and-upload.sh [TREE]   the tree to check, default this one
set -euo pipefail

tree=$(cd "${1:-$(dirname "${BASH_SOURCE[0]}")/..}" && pwd)
script=$tree/scripts/build-and-upload.sh
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
failures=0

fail() {
    echo "build-and-upload: FAIL $*" >&2
    failures=$((failures + 1))
}

mkdir -p "$work/bin"
cat >"$work/bin/nix" <<'EOF'
#!/usr/bin/env bash
echo "nix $*" >>"$case/calls"
echo "nix $1 $2 ${CACHIX_AUTH_TOKEN:+has-token}" >>"$case/env"
case "$1 $2" in
"build "*)
    echo "building, says nix" >&2
    status=$(cat "$case/status")
    if [ "$status" = 0 ]; then cat "$case/built"; else echo "error: a check failed, says nix" >&2; fi
    exit "$status"
    ;;
"path-info --derivation")
    [ ! -e "$case/hang-derivation" ] || exec sleep 300
    [ -s "$case/drvs" ] && cat "$case/drvs"
    ;;
"path-info --store")
    [ ! -e "$case/hang-ask" ] || exec sleep 300
    # unless told otherwise, nix answers from what it heard before: here, yes
    [[ "$*" == *"narinfo-cache-positive-ttl 0"* ]] || exit 0
    grep -qxF -- "${!#}" "$case/cache"
    ;;
"path-info "*)
    [ ! -e "$case/hang-valid" ] || exec sleep 300
    grep -qxF -- "${!#}" "$case/valid"
    ;;
*) exit 64 ;;
esac
EOF
cat >"$work/bin/nix-store" <<'EOF'
#!/usr/bin/env bash
echo "nix-store ${CACHIX_AUTH_TOKEN:+has-token}" >>"$case/env"
cat "$case/outputs"
EOF
cat >"$work/bin/cachix" <<'EOF'
#!/usr/bin/env bash
echo "$*" >>"$case/pushed"
echo "cachix ${CACHIX_AUTH_TOKEN:+has-token}" >>"$case/env"
[ ! -e "$case/hang-push" ] || exec sleep 300
[ ! -e "$case/refuse" ] || exit 1
shift 2 # push CACHE
[ -e "$case/lost" ] || printf '%s\n' "$@" >>"$case/cache"
EOF
cat >"$work/bin/rm" <<'EOF'
#!/usr/bin/env bash
[ ! -e "$case/rm-fails" ] || exit 1
exec "$real_rm" "$@"
EOF
chmod +x "$work/bin/"*
real_rm=$(command -v rm)
export real_rm

one=/nix/store/aaaa-one two=/nix/store/bbbb-two

# new NAME: a case where both checks build, the cache is empty and takes what it is given
new() {
    case=$work/$1
    mkdir -p "$case"
    echo 0 >"$case/status"
    printf '%s\n' "$one" "$two" >"$case/built"
    : >"$case/calls"
    : >"$case/pushed"
    : >"$case/cache"
    : >"$case/drvs"
    : >"$case/outputs"
    : >"$case/valid"
    token=a-token
    scratch=${TMPDIR:-/tmp}
    : >"$case/env"
    export case
}

# run ARGS: the script on the stand-ins; its exit, output and time are kept
run() {
    local from=$SECONDS
    got=0
    PATH="$work/bin:$PATH" CACHIX_AUTH_TOKEN=$token CHECK_UPLOAD_SECONDS=8 RUNNER_TEMP=$case TMPDIR=$scratch \
        timeout 60 bash "$script" "$@" >"$case/out" 2>"$case/err" || got=$?
    took=$((SECONDS - from))
    out=$(cat "$case/out" "$case/err")
}

exits() { [ "$got" = "$1" ] || fail "${case##*/}: exit $got, not $1"; }
says() { grep -qF -- "$1" <<<"$out" || fail "${case##*/}: does not say '$1'"; }
never_says() { ! grep -qF -- "$1" <<<"$out" || fail "${case##*/}: says '$1'"; }
pushed() { [ "$(cat "$case/pushed")" = "$1" ] || fail "${case##*/}: pushed '$(cat "$case/pushed")', not '$1'"; }
token_to_cachix_alone() {
    grep -q '^cachix has-token$' "$case/env" || fail "${case##*/}: cachix push is not given the token"
    ! grep -v '^cachix ' "$case/env" | grep -q has-token || fail "${case##*/}: the token reaches $(grep -v '^cachix ' "$case/env" | grep -m1 has-token)"
}
warns() { grep -qE "^::warning::.*$1" <<<"$out" || fail "${case##*/}: no warning names $1"; }

args=(--quiet --no-write-lock-file -L '.#checks.x86_64-linux.one' './offchain#checks.x86_64-linux.two')

new built-or-found
run "${args[@]}"
exits 0
pushed "push paolino $one $two"
says "200 $one"
says "200 $two"
never_says "::warning"
grep -qxF "nix build --print-out-paths ${args[*]}" "$case/calls" || fail "the build is not asked for as given"
token_to_cachix_alone

new refused
: >"$case/refuse"
run "${args[@]}"
exits 0
warns "$one"
warns "$two"

new taken-but-not-there
: >"$case/lost"
run "${args[@]}"
exits 0
warns "$one"
warns "$two"
never_says "200 $one"

new hanging-push
: >"$case/hang-push"
run "${args[@]}"
exits 0
warns "$one"
warns "$two"
[ "$took" -le 14 ] || fail "a hanging push held the job $took s, over its 8 s limit"

new hanging-answer
: >"$case/hang-ask"
run "${args[@]}"
exits 0
warns "$one"
warns "$two"
[ "$took" -le 14 ] || fail "a hanging cache held the job $took s, over its 8 s limit"

# the calls of one job share the time: RUNNER_TEMP is the job's
new second-call-of-a-job
: >"$case/hang-push"
run "${args[@]}"
first=$took
run "${args[@]}"
exits 0
warns "$one"
warns "$two"
[ $((first + took)) -le 9 ] || fail "two hanging calls of one job held it $((first + took)) s, over its 8 s limit"

new no-token
token=
run "${args[@]}"
exits 0
pushed ""
never_says "::warning"
never_says "200 "
[ "$(grep -c 'no cachix token' <<<"$out")" = 1 ] || fail "no-token: not one plain line"

# failed NAME: the build fails after finishing the first of its two checks
failed() {
    new "$1"
    echo 17 >"$case/status"
    printf '%s\n' /nix/store/cccc-one.drv /nix/store/dddd-two.drv >"$case/drvs"
    printf '%s\n' "$one" "$two" >"$case/outputs"
    echo "$one" >"$case/valid"
}

failed one-of-two-failed
run "${args[@]}"
exits 17
says "error: a check failed, says nix"
pushed "push paolino $one"
says "200 $one"
never_says "$two"

failed token-of-a-failed-build
run "${args[@]}"
token_to_cachix_alone

failed nothing-finished
: >"$case/valid"
run "${args[@]}"
exits 17
pushed ""

failed failed-and-refused
: >"$case/refuse"
run "${args[@]}"
exits 17
warns "$one"

failed failed-without-token
token=
run "${args[@]}"
exits 17
pushed ""

failed failed-to-evaluate
: >"$case/drvs"
: >"$case/outputs"
run "${args[@]}"
exits 17
pushed ""

# nothing after the build may replace its verdict: the file of used seconds
# empty, holding junk, or not a file at all
for broken in empty junk directory; do
    for verdict in 0 17; do
        failed "used-seconds-$broken-$verdict"
        echo "$verdict" >"$case/status"
        case $broken in
        empty) : >"$case/check-upload-seconds" ;;
        junk) echo 'not a number' >"$case/check-upload-seconds" ;;
        directory) mkdir "$case/check-upload-seconds" ;;
        esac
        run "${args[@]}"
        exits "$verdict"
    done
done

# no temporary file to be had: the build still runs, plainly, and says so
for verdict in 0 17; do
    new "no-temporary-file-$verdict"
    echo "$verdict" >"$case/status"
    scratch=$work/no-such-folder
    run "${args[@]}"
    exits "$verdict"
    grep -qxF "nix build ${args[*]}" "$case/calls" || fail "${case##*/}: the build did not run"
    says "::warning::"
    ! grep -q has-token "$case/env" || fail "${case##*/}: the token reaches the build"
done

# the temporary file cannot be removed: the verdict is still the build's
for verdict in 0 17; do
    failed "file-not-removed-$verdict"
    echo "$verdict" >"$case/status"
    : >"$case/rm-fails"
    scratch=$case
    run "${args[@]}"
    exits "$verdict"
done

# a failed build of a job whose upload time is used up, or with no token, looks
# nothing up
for spent in time token; do
    failed "failed-no-$spent-left"
    : >"$case/hang-derivation"
    if [ $spent = time ]; then echo 8 >"$case/check-upload-seconds"; else token=; fi
    run "${args[@]}"
    exits 17
    [ "$took" -le 3 ] || fail "${case##*/}: took $took s"
    ! grep -q 'path-info' "$case/calls" || fail "${case##*/}: still looks up what had finished"
done

# its lookups are inside the job's time
for hang in derivation valid; do
    failed "hanging-lookup-$hang"
    : >"$case/hang-$hang"
    run "${args[@]}"
    exits 17
    [ "$took" -le 14 ] || fail "${case##*/}: a hanging lookup held the job $took s, over its 8 s limit"
    says "::warning::"
done

# --- the workflows

# faults FOLDER: one line for each way a check could be built and not uploaded.
# It reads what a person would write in a step, not all a shell could.
faults() {
    local file
    for file in "$1"/*.yml "$1"/*.yaml; do
        [ -e "$file" ] || continue
        yq -o=json '.' "$file" | jq -r --arg file "${file##*/}" '
            (.env // {}) as $top
            | (.jobs // {}) | to_entries[]
            | .key as $job | (.value.env // {}) as $jobenv | (.value.steps // []) as $steps
            | ([$steps[] | (.run // "") | select(test("/build-and-upload\\.sh"))] | length) as $calls
            | (any($steps[]; (.uses // "") | startswith("cachix/cachix-action@"))) as $action
            | "\($file): job \($job)" as $at
            | ( $steps[]
                | . as $step
                | (.run // "") | gsub("\\\\\n"; " ") | . as $run
                | ( # a bare nix build may name only written-out targets that are
                    # not checks; an output link may be any word
                    ($run | split("\n")[]
                      | gsub("(--out-link|-o) +(\"[^\"]*\"|[^ ]+)"; "")
                      | scan("\\bnix(?: +-[^ ]*(?: +[^- ][^ ]*){0,2})* +build\\b[^|;&)]*")
                      | if test("#checks\\.") then "\($at) builds a check with a bare nix build"
                        elif test("\\$") then "\($at) builds what cannot be read with a bare nix build"
                        else empty end),
                    (select(($run | test("nix +flake +check")) and $calls == 0)
                      | "\($at) runs nix flake check and uploads nothing"),
                    (select($run | test("/build-and-upload\\.sh"))
                      | (select(($top + $jobenv + ($step.env // {})).CACHIX_AUTH_TOKEN == null)
                          | "\($at) calls the script without the token in its environment"),
                        (select($action | not) | "\($at) calls the script and has no cachix-action step")) ) ),
              (select($calls > 0) | "CALLS \($calls)")'
    done
}

found=$(faults "$tree/.github/workflows")
calls=$(awk '$1 == "CALLS" { n += $2 } END { print n + 0 }' <<<"$found")
[ "$calls" -gt 0 ] || fail "no workflow step calls the script: the rule would hold of nothing"
while IFS= read -r line; do
    [[ -z $line || $line == CALLS* ]] || fail "$line"
done <<<"$found"

# Each of these, put into a copy of the workflows, has to be refused.
# control NAME WHAT-IS-SAID JOB-TEXT
control() {
    local copy=$work/control-$1
    mkdir -p "$copy"
    cp "$tree"/.github/workflows/*.yml "$copy/"
    if [ "${4:-ci.yml}" = ci.yml ]; then
        printf '\n%s\n' "$3" >>"$copy/ci.yml"
    else
        printf 'on: push\njobs:\n%s\n' "$3" >"$copy/$4"
    fi
    faults "$copy" | grep -qF "job control $2" || fail "control $1: a new job '$2' is not refused"
}
control other-suffix 'builds a check' "  control:
    steps:
      - run: nix build .#checks.x86_64-linux.new" more.yaml
control option-with-a-value 'builds a check' "  control:
    steps:
      - run: nix --option max-jobs 2 build .#checks.x86_64-linux.new"
control shell-variable 'builds what cannot be read' "  control:
    steps:
      - run: |
          check=.#checks.x86_64-linux.new
          nix build --no-write-lock-file \"\$check\""
control step-variable 'builds what cannot be read' "  control:
    steps:
      - run: nix build \"\$CHECK\"
        env:
          CHECK: .#checks.x86_64-linux.new"
control matrix-target 'builds what cannot be read' "  control:
    steps:
      - run: nix build \${{ matrix.target }}"
control bare 'builds a check' "  control:
    steps:
      - run: nix build --quiet .#checks.x86_64-linux.new"
control continued 'builds a check' "  control:
    steps:
      - run: |
          nix build -L \\
            .#checks.x86_64-linux.new"
control folded 'builds a check' "  control:
    steps:
      - run: >-
          nix build --quiet
          .#packages.x86_64-linux.ckeri
          .#checks.x86_64-linux.new"
control matrix 'builds a check' "  control:
    steps:
      - run: nix build .#checks.x86_64-linux.\${{ matrix.check }}"
control flake-check 'runs nix flake check' "  control:
    steps:
      - run: nix flake check --no-eval-cache"
control no-token 'calls the script without the token' "  control:
    steps:
      - uses: cachix/cachix-action@v15
      - run: bash scripts/build-and-upload.sh .#checks.x86_64-linux.new"
control no-action 'calls the script and has no cachix-action' "  control:
    steps:
      - run: bash scripts/build-and-upload.sh .#checks.x86_64-linux.new
        env:
          CACHIX_AUTH_TOKEN: x"

# a written-out target that is not a check needs no script
allowed=$work/allowed
mkdir -p "$allowed"
cat >"$allowed/more.yml" <<'EOF'
on: push
jobs:
  control:
    steps:
      - run: nix build --quiet ./offchain#ckeri --out-link "$RUNNER_TEMP/ckeri"
      - run: |
          bin=$(nix build --no-link --print-out-paths ./offchain#ckeri)
          nix build ./offchain#packages.x86_64-linux.e2e --extra-experimental-features 'nix-command flakes' 2>&1 | tee log
      - run: nix shell ./lean#lean --command lake build
EOF
[ -z "$(faults "$allowed")" ] || fail "a build that names no check is refused: $(faults "$allowed")"

if [ "$failures" -ne 0 ]; then
    echo "build-and-upload: $failures failures" >&2
    exit 1
fi
echo "build-and-upload: OK ($calls calls in the workflows)"
