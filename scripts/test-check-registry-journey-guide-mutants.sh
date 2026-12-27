#!/usr/bin/env bash
# The guide check must be able to fail: each mutant of the guide below is a plausible regression of the documented workflow and must make
# check-registry-journey-guide.sh fail (on the control of the unmutated guide it passes first).
#   test-check-registry-journey-guide-mutants.sh PACKAGED_CKERI [OLD_GUIDE.md]
set -uo pipefail
ckeri_bin=${1:?usage: test-check-registry-journey-guide-mutants.sh PACKAGED_CKERI [OLD_GUIDE.md]}
old_guide=${2:-}
here=$(cd "$(dirname "$0")" && pwd)
guide=$here/../docs/user/registry-journey.md
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
bad=0
run() { bash "$here/check-registry-journey-guide.sh" "$ckeri_bin" "$1" "$here/../offchain/deployment-test/fixtures/guide-receipts" ${old_guide:+"$old_guide"} >/dev/null 2>&1; }
run "$guide" && echo "ok   control: the guide passes its check" || { echo "FAIL control: the guide fails its own check"; bad=$((bad + 1)); }
mutant() { # mutant NAME PERL-SUBSTITUTION
  local file=$work/$1.md
  perl -0pe "$2" "$guide" >"$file"
  cmp -s "$file" "$guide" && { echo "FAIL mutant $1: the substitution changed nothing"; bad=$((bad + 1)); return; }
  if run "$file"; then echo "FAIL mutant $1: survived"; bad=$((bad + 1)); else echo "ok   mutant $1: the check fails"; fi
}
mutant line-parser-restored 's/pending="\$\(jq -r [^\n]*\n\[\[ \$pending =~ [^\n]*\n/pending="\$(sed -n \x27s\/^booking-output: \/\/p\x27 booking.json)"\ntest -n "\$pending"\n/'
mutant retired-flag-in-register 's/--kli-export inception\.cesr \\/--kli-export inception.cesr --release-identity "\$work\/release.json" \\/'
mutant retired-flag-in-fold 's/"\$ckeri" registry fold "\$\{chain\[@\]\}" "\$\{release\[@\]\}"/"\$ckeri" registry fold "\${chain[@]}" "\${release[@]}" --funding-address "\$BOB_ADDRESS"/'
mutant bob-uses-alices-wallet 's/bob=\(--signing-key-vault "\$BOB_VAULT" --passphrase-fd 3\)/bob=(--signing-key-vault "\$ALICE_VAULT" --passphrase-fd 3)/'
mutant fold-names-the-reference 's/(registry fold "\$\{chain\[@\]\}" "\$\{release\[@\]\}" --state-token "\$STATE_TOKEN" "\$\{bob\[@\]\}")/$1 --pending "\$pending"/'
mutant fold-without-the-token 's/registry fold "\$\{chain\[@\]\}" "\$\{release\[@\]\}" --state-token "\$STATE_TOKEN"/registry fold "\${chain[@]}" "\${release[@]}"/'
mutant deploy-token-not-read 's/STATE_TOKEN="\$\(jq -r \x27\.stateToken \/\/ empty\x27 deploy\.json\)"/STATE_TOKEN="\$(jq -r \x27.token \/\/ empty\x27 deploy.json)"/'
# the verifier's own false positives (NOTE-316): a shell failure before ckeri, and the closing comparisons that the replay must execute
mutant pending-not-assigned 's/pending="\$\(jq -r [^\n]*\n//'
mutant undefined-variable-in-fold 's/registry fold "\$\{chain\[@\]\}" "\$\{release\[@\]\}" --state-token "\$STATE_TOKEN"/registry fold "\${chain[@]}" "\${release[@]}" --state-token "\$NOPE_TOKEN"/'
# Bob reading what is Alice's, in a console block, which no other part of the check runs: the check must exit non-zero, refusing each guide by the rule about Bob, for the reason given, and by no other check
rule_mutant() { # rule_mutant NAME PERL-SUBSTITUTION REASON
  local file=$work/$1.md
  perl -0pe "$2" "$guide" >"$file"
  cmp -s "$file" "$guide" && { echo "FAIL mutant $1: the substitution changed nothing"; bad=$((bad + 1)); return; }
  bash "$here/check-registry-journey-guide.sh" "$ckeri_bin" "$file" "$here/../offchain/deployment-test/fixtures/guide-receipts" ${old_guide:+"$old_guide"} >"$work/$1.out" 2>&1
  local rc=$?
  if [[ $rc -ne 0 && $(grep -c '^FAIL ' "$work/$1.out") -eq 1 ]] && grep -q "^FAIL every command that writes or signs is one party's" "$work/$1.out" && grep -q "^bob-rule: $3: " "$work/$1.out"; then
    echo "ok   mutant $1: only the rule about Bob fails ($3)"
  else
    echo "FAIL mutant $1: not refused by the rule about Bob alone (exit $rc)"; grep -e '^FAIL ' -e '^bob-rule: ' "$work/$1.out"; bad=$((bad + 1))
  fi
}
rule_mutant bob-returns-alices-duplicate 's/duplicate="\$\(jq -r \x27\.skipped\[0\]\.output\x27 fold\.json\)"/duplicate="\$(jq -r \x27."booking-output"\x27 duplicate.json)"/' 'reads Alice'
rule_mutant bob-returns-through-a-filter-over-two-lines 's/(\$ "\$ckeri" registry return [^\n]*\n    --request )"\$duplicate"( [^\n]*\n\$ echo \$\?\n0\n)/\$ request="\$(jq -r \x27."booking-output"\n    | select(. != null)\x27 duplicate.json)"\n$1"\$request"$2/' 'reads Alice'
rule_mutant bob-folds-with-written-flags 's/^(\$ "\$ckeri" registry fold .*)"\$\{bob\[\@\]\}"( 3<"\$BOB_PASSPHRASE_FILE" > fold\.json)$/$1--signing-key-vault "\$BOB_VAULT" --passphrase-fd 3 --pending "\$pending"$2/m' 'no single party'
rule_mutant bob-folds-a-copy-of-alices-reference 's/^(\$ "\$ckeri" registry fold .*"\$\{bob\[\@\]\}")( 3<"\$BOB_PASSPHRASE_FILE" > fold\.json)$/\$ first="\$pending"\n$1 --pending "\$first"$2/m' 'reads Alice'
mutant closing-comparison-dropped 's/test "\$successor" = "\$\(text_field checkpoint-output after\.txt\)"\n//'
mutant closing-field-block-not-run 's/^field\(\) \{/fieldx() {/m'
# the replayed reads after the advance: a wrong state in the fixture the stand-in replays must fail the check (each fixture is a copy of the receipts folder with one file rewritten)
fixtures=$here/../offchain/deployment-test/fixtures/guide-receipts
after_advance=checkpoint-after-advance-after-the-key-file-route.txt
after_fold=checkpoint-after-fold-after-the-key-file-route.txt
# the control of the fixture mutants: the unchanged receipts pass the check of the read after the advance
bash "$here/check-registry-journey-guide.sh" "$ckeri_bin" "$guide" "$here/../offchain/deployment-test/fixtures/guide-receipts" >"$work/fixture-control.out" 2>&1
if grep -q "^ok   the read after the advance" "$work/fixture-control.out"; then echo "ok   control: the receipts pass the check of the read after the advance"; else echo "FAIL control: the receipts fail the check of the read after the advance"; bad=$((bad + 1)); fi
fixture_mutant() { # NAME FILE SED-EXPRESSION SOURCE-FILE: FILE of a copy of the receipts becomes SOURCE-FILE rewritten by the expression
  local dir=$work/receipts-$1
  mkdir -p "$dir" && cp "$fixtures"/* "$dir"/
  sed -e "$3" "$fixtures/$4" >"$dir/$2"
  cmp -s "$dir/$2" "$fixtures/$2" && { echo "FAIL fixture mutant $1: the substitution changed nothing"; bad=$((bad + 1)); return; }
  # the verdict is read from the one check that judges the read after the advance, not from the exit of the whole check
  bash "$here/check-registry-journey-guide.sh" "$ckeri_bin" "$guide" "$dir" >"$work/$1.out" 2>&1
  if grep -q "^FAIL the read after the advance" "$work/$1.out"; then echo "ok   fixture mutant $1: the check of the read after the advance fails"; else echo "FAIL fixture mutant $1: survived"; bad=$((bad + 1)); fi
}
fixture_mutant removed-witnesses-kept "$after_advance" 's/^sequence-number: 0$/sequence-number: 1/' "$after_fold"
fixture_mutant old-threshold-kept "$after_advance" 's/^witness-threshold: 1$/witness-threshold: 5/' "$after_advance"
fixture_mutant sequence-ten-for-one "$after_advance" 's/^sequence-number: 1$/sequence-number: 10/' "$after_advance"
fixture_mutant sequence-not-moved "$after_advance" 's/^sequence-number: 1$/sequence-number: 0/' "$after_advance"
fixture_mutant one-new-witness-dropped "$after_advance" '/^witness: BNBVr/d' "$after_advance"
exit "$bad"
