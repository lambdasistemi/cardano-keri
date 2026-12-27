#!/usr/bin/env bash
# From lean/ after building the library, run
#   lake env bash whole-address-mutants/run.sh
# A ledger directory can be given; the default is this one.
#
# A mutant is one literal edit of a place that reads the address of a payment: what the application counts
# towards a return (`paidToNaming`), what the signer reads as a refund, sums and leaves free at the payer's
# address (`isRefund`, `paidNaming`, `owedToPayer`), and what it reads as a checkpoint's payment
# (`paymentOf`), what the checkpoint's validator sums (`paidToAddressNaming`), the totals of a transaction
# (`paidTo`, `paidToAddress`), how the vectors read and write a real address (`Vectors.addressOf`,
# `Vectors.ledgerBytes`), what the signer asks of the refund address of a booking (`BookingsRefundSigner`
# and its Bool form) and of the key a commitment names (`CommitmentNamesItsPayer` and its Bool form). It is killed only if both hold: every probe its row names turns false, and every theorem
# its row names no longer elaborates. A proof that breaks for another reason, with a probe still true, is
# not a kill (the rule of the other mutant ledgers). A row whose probe column is `-` names no probe: it
# edits a proposition that no computation reads, and only its theorems judge it. The first line of the
# ledger says how many rows it has: a ledger that is empty or has lost a row is refused.
set -euo pipefail
cd "$(dirname "$0")/.."
dir=${1:-whole-address-mutants}
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
declare -A source=(
  [Application]=CardanoKeri/Application.lean [Totals]=CardanoKeri/Application.lean
  [Custody]=CardanoKeri/ApplicationCustodyHistory.lean
  [Composed]=CardanoKeri/RefundComposition.lean [Vectors]=CardanoKeri/ApplicationVectors.lean
  [Statements]=CardanoKeri/Signer/Statements.lean
  [Acceptance]=CardanoKeri/Signer/Acceptance.lean [Counted]=CardanoKeri/ApplicationWholeAddress.lean
  [Signer]=CardanoKeri/Signer/WholeAddress.lean [Controls]=CardanoKeri/Signer/WholeAddressControls.lean
  [Booking]=CardanoKeri/Signer/BookingRefund.lean
  [BookingControls]=CardanoKeri/Signer/BookingRefundControls.lean
  [Opening]=CardanoKeri/Signer/Acceptance.lean [Payee]=CardanoKeri/Signer/CommitmentPayee.lean
  [PayeeControls]=CardanoKeri/Signer/CommitmentPayeeControls.lean)
sha256sum "${source[@]}" "$dir"/{Probes.lean,mutants.tsv} whole-address-mutants/run.sh
for part in Counted Signer Controls Booking BookingControls Payee PayeeControls; do cp "${source[$part]}" "$work/$part.lean"; done
# Of the larger modules, only what is stated about payments and acceptance: the part of a file from the line
# that starts with $2 up to the line that starts with $3, in the file's own namespace.
excerpt() {
  awk -v from="$2" -v to="$3" '/^(namespace|open) / && !/^namespace Custody$/ && !on {print} index($0, from) == 1 {on = 1}
    on && index($0, to) == 1 {on = 0; done = 1; exit} on {print} END {exit !done}' "${source[$1]}" > "$work/$1.lean"
  sed -n '/^namespace Custody$/d; s/^namespace /end /p' "${source[$1]}" >> "$work/$1.lean"
}
excerpt Totals 'def paidTo ' '/-- The output reference an output'
excerpt Application 'def paidToNaming' 'end CardanoKeri.Application'
excerpt Custody 'def paidToAddressNaming' '/-- **The payments of a checkpoint spend'
excerpt Composed 'def paidToAddress ' '/-- The addresses a flow'
excerpt Vectors 'def network' 'theorem credentialIn_some'
excerpt Statements "/-! ## Nothing but the step's payments: the application's steps" "/-! ## Only the deployment's scripts"
excerpt Acceptance '/-! ## Application steps' '/-! ## Checkpoint steps'
excerpt Opening '/-! ## Commitment steps' '/-- The signer accepts the reveal of a commitment'

# Elaborate the parts in $1 and the probes as one disposable module, in a namespace whose names come before
# those of the imported originals. Leaves rows (probes), names, and failed (the declarations with an error).
probe() {
  local at=$1
  {
    echo 'import CardanoKeri.Signer.BookingRefundControls'
    echo 'import CardanoKeri.Signer.CommitmentPayeeControls'
    for part in Totals Application Custody Composed Vectors Statements Acceptance Counted Signer Controls Booking BookingControls Opening Payee PayeeControls; do sed '/^import /d' "$at/$part.lean"; done
    sed '/^import /d' "$dir/Probes.lean"
  } | sed -E 's/^(namespace|end) CardanoKeri\.Application\.(Vectors|Custody)$/\1 CardanoKeri.Application/' |
    sed -E 's/^namespace CardanoKeri\.Application$/namespace CardanoKeri.Signer.Probe\nopen CardanoKeri.Application/;
               s/^open Singular SingularApplicationHeld$/open Singular hiding Action\nopen SingularApplicationHeld/;
               s/^end CardanoKeri\.Application$/end CardanoKeri.Signer.Probe/;
               s/^(namespace|end) CardanoKeri\.Signer$/\1 CardanoKeri.Signer.Probe/;
               s/^(namespace|end) CardanoKeri\.Signer\.(WholeAddressControls|BookingRefundControls|CommitmentPayeeControls)$/\1 CardanoKeri.Signer.Probe.\2/' \
    > "$at/Test.lean"
  status=0
  lean "$at/Test.lean" > "$at/out" 2>&1 || status=$?
  awk '/^PROBE / {if (NF != 3 || $3 !~ /^(true|false)$/ || seen[$2]++) exit 1
                   print $2, $3; n++} END {if (!n) exit 1}' "$at/out" > "$at/rows" ||
    { cat "$at/out" >&2; return 1; }
  cut -d' ' -f1 "$at/rows" > "$at/names"
  # The declaration enclosing each error line.
  sed -n 's/^.*Test\.lean:\([0-9]*\):[0-9]*: error.*$/\1/p' "$at/out" |
    while read -r line; do
      awk -v line="$line" 'NR > line {exit}
        /^(private )?(theorem|def|structure|inductive|abbrev|instance) / {
          name = ($1 == "private") ? $3 : $2; sub(/[({:].*/, "", name)}
        END {print name}' "$at/Test.lean"
    done | sort -u > "$at/failed"
}

# One row of the ledger, in a folder of its own.
mutant() {
  local id=$1 find=$2 replacement=$3 theorems=$4 expect=$5 at=$work/$1 target='' n name
  mkdir "$at"
  # A row may name only a theorem the runner loads: a name declared in no loaded file could never be
  # reported failed, and the row would be a kill on paper.
  for name in ${theorems//,/ }; do
    grep -Eq "^(private )?theorem ${name}([[:space:]]|$)" "$work/Test.lean" ||
      { echo "$id names $name, which no loaded file declares"; return 1; }
  done
  for part in "${!source[@]}"; do
    cp "$work/$part.lean" "$at/$part.lean"
    n=$(F="$find" perl -0777 -ne '$f=$ENV{F}; $f =~ s/\\n/\n/g; $n = () = /\Q$f\E/g; print $n' "$at/$part.lean")
    [[ $n == 0 ]] || { [[ $n == 1 && -z $target ]] && target=$part; } || { echo "$id matches=$n in $part"; return 1; }
  done
  [[ -n $target ]] || { echo "$id matches no file"; return 1; }
  F="$find" R="$replacement" perl -0777 -pe '
    ($f,$r)=@ENV{qw(F R)}; s/\\n/\n/g for $f,$r; s/\Q$f\E/$r/
  ' "$work/$target.lean" > "$at/$target.lean"
  probe "$at" || return 1
  cmp "$work/names" "$at/names" || return 1
  if [[ $expect != - ]]; then
    for name in ${expect//,/ }; do
      grep -Fxq "$name false" "$at/rows" || { echo "$id SURVIVED probe=$name"; return 1; }
    done
  fi
  for name in ${theorems//,/ }; do
    grep -Fxq "$name" "$at/failed" ||
      { echo "$id SURVIVED theorem=$name failed=$(paste -sd, "$at/failed")"; return 1; }
  done
  echo "$id KILLED expected=$expect theorems=$theorems false=$(awk '$2=="false"{print $1}' "$at/rows" | paste -sd,) failed=$(paste -sd, "$at/failed")"
}

probe "$work"
[[ $status == 0 ]] || { cat "$work/out" >&2; exit 1; }
! grep -q ' false$' "$work/rows" || { cat "$work/rows" "$work/out" >&2; exit 1; }
echo "MODEL checks=$(wc -l < "$work/rows") false=0 errors=0"
declare -A seen=()
running=()
while IFS=$'\t' read -r id find replacement theorems expect; do
  [[ -n $id && $id != '#'* ]] || continue
  [[ -n $expect && -z ${seen[$id]+x} ]]
  seen[$id]=1
  # Four at a time: each takes one core.
  (( ${#running[@]} < 4 )) || { wait "${running[0]}" || failed=1; running=("${running[@]:1}"); }
  mutant "$id" "$find" "$replacement" "$theorems" "$expect" &
  running+=($!)
done < "$dir/mutants.tsv"
for pid in "${running[@]}"; do wait "$pid" || failed=1; done
rows=$(sed -n '1s/^# rows: \([1-9][0-9]*\)$/\1/p' "$dir/mutants.tsv")
if [[ ${#seen[@]} == 0 || ${#seen[@]} != "$rows" ]]; then
  echo "the ledger says ${rows:-nothing} on its first line and has ${#seen[@]} rows" >&2
  exit 1
fi
if [[ -n ${failed-} ]]; then exit 1; fi
echo "KILLED ${#seen[@]} mutants"
