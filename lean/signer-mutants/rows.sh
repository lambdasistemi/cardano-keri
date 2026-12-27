# Sourced by the campaign scripts. A row runs when ONLY is empty or names it. A campaign passes only
# if every name of ONLY is a row of the script, at least one row ran, and every row that ran applied
# its edits and was built (one.sh exits 0).
ran=" "
failed=()
only() { [ -z "${ONLY:-}" ] || [[ " $ONLY " == *" $1 "* ]]; }
finish() {
  local id missing=()
  for id in ${ONLY:-}; do [[ $ran == *" $id "* ]] || missing+=("$id"); done
  if (( ${#missing[@]} )); then echo "no such row: ${missing[*]}" >&2; fi
  if [ "$ran" = " " ]; then echo "no row was run" >&2; fi
  if (( ${#failed[@]} )); then echo "rows that did not apply or did not run: ${failed[*]}" >&2; fi
  [ "$ran" != " " ] && (( ${#missing[@]} == 0 && ${#failed[@]} == 0 ))
}
