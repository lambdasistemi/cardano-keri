#!/usr/bin/env bash
# The test of the shared journey guards must be able to fail: each mutant of journey-guards.sh below is a plausible regression, must still be valid shell, and must make
# test-journey-guards.sh fail; the unmutated library passes first (the control).
#   test-journey-guards-mutants.sh [DIRECTORY-OF-THE-SCRIPTS]
set -uo pipefail
here=${1:-$(dirname "$0")}
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
bad=0
bash "$here/test-journey-guards.sh" "$here/journey-guards.sh" >/dev/null 2>&1 && echo "ok   control: the library passes its test" || { echo "FAIL control: the library fails its own test"; bad=$((bad + 1)); }
mutant() { # mutant NAME PERL-SUBSTITUTION
  local name=$1 file=$work/$1.sh
  perl -0pe "$2" "$here/journey-guards.sh" >"$file"
  cmp -s "$file" "$here/journey-guards.sh" && { echo "FAIL mutant $name: the substitution changed nothing"; bad=$((bad + 1)); return; }
  bash -n "$file" || { echo "FAIL mutant $name: not valid shell"; bad=$((bad + 1)); return; }
  if bash "$here/test-journey-guards.sh" "$file" >/dev/null 2>&1; then echo "FAIL mutant $name: survived"; bad=$((bad + 1)); else echo "ok   mutant $name: the test fails"; fi
}
mutant equality-case-long 's/\(tip \/ epoch \+ 1\) \* epoch\)\)/(tip \/ epoch + 1) * epoch - 1))/'
mutant whole-check-dropped 's/def whole: type == "number" and \. == floor and \. >= 0 and \. < 9007199254740992;/def whole: true;/'
mutant identity-unchecked 's/ and \$x\.identity == \$y\.identity//'
mutant count-unchecked 's/elif \(\$rt \| length\) != \(\$bt \| length\) then/elif false then/'
mutant bound-equals-deadline-dropped 's/ and \$x\.deadline != \$y\.deadline/ and false/'
mutant nearest-unjudged 's/\(\(remaining >= need\)\) \|\| refusals=/((remaining >= need)) || : refusals=/'
mutant signer-always-invoked 's/window_check "\$receipt" "\$bundle" "\$need" "immediately before signing" \|\| return 97/window_check "\$receipt" "\$bundle" "\$need" "immediately before signing"/'
mutant refusal-result-not-97 's/  return 97\n\}/  return 1\n}/'
mutant nearest-literal-not-normalised 's/ \| min \| floor/ | min/'
mutant bound-beyond-exact-range-accepted 's/\. < 9007199254740992/. < 18446744073709551616/'
mutant echo-accepted 's/registered_on_chain\(\) \{.*\n\}\n\z/registered_on_chain() { grep -qx "identifier: \$2" "\$1"; }\n/s'
mutant booking-unbound 's/  grep -qx "booking-transaction: \$booking" "\$out" \|\| return 1\n//'
mutant checkpoint-unchecked-at-provider 's/  \[\[ \$\(provider_utxo_rows "\$checkpoint"\) == 1 \]\]/  true/'
exit "$bad"
