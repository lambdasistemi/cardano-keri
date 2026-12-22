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
mutant closing-comparison-dropped 's/test "\$successor" = "\$\(text_field checkpoint-output after\.txt\)"\n//'
mutant closing-field-block-not-run 's/^field\(\) \{/fieldx() {/m'
exit "$bad"
