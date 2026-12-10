#!/usr/bin/env bash
# The per-script units of REPORT.md from the raw output of the measurement: make-redeemers.sh raw-output.txt
# Reads the "[#699] REDEEMER" lines (one per redeemer of each measured transaction) and writes a markdown table of what each script used, as the execution-budget evaluation gave them.
set -euo pipefail
raw="${1:?usage: make-redeemers.sh raw-output.txt}"
grep -q '\[#699\] REDEEMER |' "$raw" || { echo "no REDEEMER line in $raw" >&2; exit 1; }
commas() { sed ':a;s/\B[0-9]\{3\}\>/,&/;ta'; }
echo "| transaction | variant | script | evaluated memory | evaluated steps |"
echo "|---|---|---|---|---|"
grep '\[#699\] REDEEMER |' "$raw" | sed 's/^.*\[#699\] REDEEMER | //' | awk -F' \\| ' '
  { o = $4; sub("evaluated memory ", "", o); split(o, p, " steps "); printf "| %s | %s | %s | %s | %s |\n", $1, $2, $3, p[1], p[2] }' | commas
