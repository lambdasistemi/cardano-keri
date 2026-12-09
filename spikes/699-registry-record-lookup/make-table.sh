#!/usr/bin/env bash
# The margins table of REPORT.md from the raw output of the measurement: make-table.sh raw-output.txt
# Reads the "[#699] TABLE" lines the example prints and writes a markdown table, one row per transaction and variant.
set -euo pipefail
raw="${1:?usage: make-table.sh raw-output.txt}"
rows="$(grep -c '\[#699\] TABLE |' "$raw" || true)"
[[ "$rows" -ge 1 ]] || { echo "no TABLE line in $raw" >&2; exit 1; }
commas() { sed ':a;s/\B[0-9]\{3\}\>/,&/;ta'; }
echo "| transaction | variant | size, bytes (left) | declared memory (left) | declared steps (left) | evaluated memory (left) | evaluated steps (left) | reference script bytes (left) |"
echo "|---|---|---|---|---|---|---|---|"
grep '\[#699\] TABLE |' "$raw" | sed 's/^.*\[#699\] TABLE | //' | awk -F' \\| ' '
  function num(s, key,   t) { t = s; sub(".*" key " ", "", t); sub("[^0-9-].*", "", t); return t }
  function first(s) { sub(" .*", "", s); return s }
  function left(s,   t) { t = s; sub(".*\\(left ", "", t); sub("\\).*", "", t); return t }
  {
    size = $3; obs = $4; dec = $5; ref = $6
    # obs: "evaluated memory M (left x) steps S (left y)"
    split(obs, o, " steps ")
    split(dec, d, " steps ")
    printf "| %s | %s | %s (%s) | %s (%s) | %s (%s) | %s (%s) | %s (%s) | %s (%s) |\n", $1, $2,
      num(size, "size"), left(size),
      num(d[1], "memory"), left(d[1]),
      first(d[2]), left(d[2]),
      num(o[1], "memory"), left(o[1]),
      first(o[2]), left(o[2]),
      num(ref, "bytes"), left(ref)
  }' | commas
