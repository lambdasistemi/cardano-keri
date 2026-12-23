#!/usr/bin/env bash
# check-runs-not-cancelled.sh [--self-test] [FOLDER]: no run outside a pull request is cancelled, or replaced while it waits, by a later run.
#
# Every workflow in FOLDER (.github/workflows) is read, and every concurrency setting in it, of the workflow and of its jobs. In a workflow that also
# runs outside pull requests, a setting passes when cancelling is off, or on for pull requests only, and it is either a line or, for the workflow
# itself, a group of its own for every run outside a pull request. A line is queue: max, which GitHub refuses together with cancelling: one running
# and up to 100 waiting. GitHub keeps one waiting run in any other group, so turning cancelling off is not enough. A job's group outside pull requests
# waits in line.
# Group names span the repository and ignore case, and the arriving run decides about cancelling: the group of such a line may be named by no other
# setting anywhere, pull requests included, unless that setting is the same line.
# Expressions are not evaluated: only known forms are accepted, in a group those none of which can give a line's name (github.workflow is read as the
# workflow's own name), and for cancel-in-progress the one below. Any other wording is refused until it is thought through and added here.
set -euo pipefail

per_run="\${{ github.event_name == 'pull_request' && github.ref || github.run_id }}"
pr_only="\${{ github.event_name == 'pull_request' }}"

settings() { # settings FILE: its concurrency settings, one JSON object each
  yq -o=json '.' "$1" | jq -c --arg file "${1##*/}" '
    (.on | if type == "string" then [.] elif type == "array" then . else keys end) as $events
    | (.name // ".github/workflows/\($file)") as $name
    | (($events | length) > 0 and ($events | all(. == "pull_request"))) as $pr
    | ((select(has("concurrency")) | {at: "the workflow", job: false, c: .concurrency}),
       (.jobs // {} | to_entries[] | select(.value | has("concurrency")) | {at: "job \(.key)", job: true, c: .value.concurrency}))
    | (.c | if type == "string" then {group: .} else . end) as $c
    | ($c.group | tostring) as $group
    | ($group | split("${{ github.workflow }}") | join($name)) as $named
    | {file: $file, pr: $pr, at, job, group: $group, named: ($named | ascii_downcase), max: ($c.queue == "max"),
       cancel: (if $c | has("cancel-in-progress") then $c."cancel-in-progress" else false end)}'
}

faults() { # faults: of the settings on standard input, one line for each that could cancel or replace a run outside a pull request
  jq -rs --arg per_run "$per_run" --arg pr_only "$pr_only" '
    ["github.ref", "github.event.pull_request.number", "github.event.number"] as $known
    | [.[] | select((.pr | not) and .max and (.group | contains($per_run) | not)) | .named] as $lines
    | .[] | . as $s
    | (reduce ($known[] | "${{ \(.) }}") as $e (.named; split($e | ascii_downcase) | join(""))
       | split($per_run | ascii_downcase) | join("") | contains("${{")) as $unknown
    | (if .max and .cancel != false then "queue: max cannot be combined with cancelling"
       elif $unknown then "the group \(.group) uses an expression that is not known to keep it off a waiting line: add it to this check once thought through"
       elif (.max | not) and ($lines | index($s.named)) != null
         then "the group \(.group) is a line that runs outside a pull request wait in, and only that line may name it"
       elif .pr then empty
       elif .cancel != false and .cancel != $pr_only then "cancel-in-progress is \(.cancel), which is not limited to pull requests"
       elif .max then empty
       elif .job then "the group \(.group) has no queue: max, and a job\u0027s group outside pull requests waits in line"
       elif .group | contains($per_run) then empty
       else "the group \(.group) is shared by runs outside a pull request and has no queue: max, so a waiting run is dropped"
       end) as $why
    | "\($s.file): \($s.at): \($why)"'
}

check() { # check FOLDER
  local file all="" one out seen=0
  for file in "$1"/*.yml "$1"/*.yaml; do
    [[ -e $file ]] || continue
    seen=$((seen + 1))
    one=$(settings "$file") || { echo "FAIL: $file could not be read" >&2; return 2; }
    all+=$one$'\n'
  done
  ((seen > 0)) || { echo "FAIL: no workflow found in $1" >&2; return 2; }
  out=$(faults <<<"$all") || { echo "FAIL: the settings of $1 could not be judged" >&2; return 2; }
  [[ -z $out ]] || { sed "s|^|FAIL: |" <<<"$out" >&2; return 1; }
  echo "ok: in $seen workflows no later run cancels or replaces a run outside a pull request"
}

self_test() { # copies of the workflows, each broken in one way, must be refused; the ones that are fine must pass
  local root=$1 work failed=0
  work=$(mktemp -d)
  trap 'rm -rf "${work:?}"' RETURN
  copy() { rm -rf "${work:?}/w" && cp -r "$root" "$work/w" && chmod -R u+w "$work/w"; }
  refused() { # refused NAME NEEDLE: the copy in $work/w is refused, for that reason
    local out rc=0
    out=$(check "$work/w" 2>&1) || rc=$?
    if ((rc == 1)) && grep -qF -- "$2" <<<"$out"; then echo "control $1: refused"; else
      echo "control $1: NOT refused as expected (exit $rc): $out" >&2
      failed=1
    fi
  }
  accepted() { # accepted NAME
    local out
    if out=$(check "$work/w" 2>&1); then echo "control $1: accepted"; else
      echo "control $1: refused: $out" >&2
      failed=1
    fi
  }
  # the setting ci.yml had when a merge cancelled main's run
  copy && yq -i '.concurrency = {"group": "${{ github.workflow }}-${{ github.ref }}", "cancel-in-progress": true}' "$work/w/ci.yml"
  refused main-as-it-was "ci.yml: the workflow: cancel-in-progress is true"
  copy && yq -i '.concurrency = {"group": "${{ github.workflow }}-${{ github.ref }}", "cancel-in-progress": false}' "$work/w/ci.yml"
  refused not-cancelling-in-a-shared-group "ci.yml: the workflow: the group"
  copy && PR_ONLY=$pr_only yq -i '.concurrency = {"group": "${{ github.workflow }}-${{ github.ref }}", "cancel-in-progress": strenv(PR_ONLY)}' "$work/w/ci.yml"
  refused pull-request-cancelling-in-a-shared-group "ci.yml: the workflow: the group"
  copy && yq -i 'del(.jobs.deploy-main.concurrency.queue)' "$work/w/deploy-docs.yml"
  refused job-group-without-a-line "deploy-docs.yml: job deploy-main: the group pages-main"
  copy && GROUP="e2e-$per_run" yq -i '.jobs.e2e.concurrency = {"group": strenv(GROUP), "cancel-in-progress": false}' "$work/w/ci.yml"
  refused end-to-end-shards-on-one-key-per-run "ci.yml: job e2e: the group e2e-"
  copy && printf 'on:\n  pull_request:\nconcurrency:\n  group: release-plan\n  cancel-in-progress: true\njobs: {}\n' >"$work/w/new.yml"
  refused pull-request-workflow-on-the-planner-line "new.yml: the workflow: the group release-plan is a line"
  copy && printf 'on:\n  pull_request:\njobs:\n  a:\n    runs-on: x\n    concurrency:\n      group: Pages-Main\n      cancel-in-progress: true\n    steps: []\n' >"$work/w/new.yml"
  refused pull-request-job-on-the-deploy-line "new.yml: job a: the group Pages-Main is a line"
  copy && printf 'on:\n  pull_request:\njobs:\n  a:\n    runs-on: x\n    concurrency:\n      group: pages-${{ github.base_ref }}\n      cancel-in-progress: true\n    steps: []\n' >"$work/w/new.yml"
  refused pull-request-group-from-the-base-branch 'new.yml: job a: the group pages-${{ github.base_ref }} uses an expression'
  copy && printf 'on:\n  pull_request:\nconcurrency:\n  group: ${{ github.head_ref }}\n  cancel-in-progress: true\njobs: {}\n' >"$work/w/new.yml"
  refused pull-request-group-from-the-head-branch 'new.yml: the workflow: the group ${{ github.head_ref }} uses an expression'
  copy && printf 'name: release-plan\non:\n  pull_request:\nconcurrency:\n  group: ${{ github.workflow }}\n  cancel-in-progress: true\njobs: {}\n' >"$work/w/new.yml"
  refused pull-request-workflow-bearing-a-line-name 'new.yml: the workflow: the group ${{ github.workflow }} is a line'
  copy && yq -i '.concurrency = "release-plan"' "$work/w/release-plan.yml"
  refused group-given-as-a-word "release-plan.yml: the workflow: the group release-plan"
  copy && PR_ONLY=$pr_only yq -i '.concurrency."cancel-in-progress" = strenv(PR_ONLY)' "$work/w/release-plan.yml"
  refused line-with-cancelling "release-plan.yml: the workflow: queue: max cannot be combined"
  copy && printf 'on:\n  push:\njobs:\n  a:\n    runs-on: x\n    steps: []\n' >"$work/w/new.yml"
  accepted a-new-workflow-with-no-setting
  copy && printf 'on:\n  pull_request:\nconcurrency:\n  group: x\n  cancel-in-progress: true\njobs: {}\n' >"$work/w/new.yaml"
  accepted a-pull-request-only-workflow
  copy && printf 'on:\n  pull_request:\nconcurrency:\n  group: release-plan\n  queue: max\njobs: {}\n' >"$work/w/new.yml"
  accepted a-pull-request-workflow-in-the-same-line
  return $failed
}

if [[ ${1:-} == --self-test ]]; then
  folder=${2:-.github/workflows}
  check "$folder"
  self_test "$folder"
else
  check "${1:-.github/workflows}"
fi
