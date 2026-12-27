#!/usr/bin/env bash
# The third set: the guards of the donation clause (issue 899). One mutant per guard.
# Each edit to a statement is made with its Bool mirror, as in the first set.
: "${MUT:?the work directory: lean/ (a copy of the project), pristine/Signer (a copy of lean/CardanoKeri/Signer), log/}"
export MUT
ONE=$MUT/one.sh
# the rows whose edit did not apply, or that did not run: any of them fails the run
failed=()
m() { local id=$1; shift; printf '%s\n' "$@" | $ONE $id || failed+=("$id"); }
S=Statements.lean; H=Shapes.lean; P=Protection.lean
only() { [ -z "${ONLY:-}" ] || [[ " $ONLY " == *" $1 "* ]]; }
mu() { only "$1" && m "$@"; }

APP_P='  DonationIs (requiredTreasury i release o) o'
APP_B='  donationIsB (requiredTreasury i release o) o'
CP_P='  DonationIs (flowDonation flow) o'
CP_B='  donationIsB (flowDonation flow) o'

# --- the clause dropped from each statement
mu D1-application-clause-dropped $S "$APP_P" '  True' $S "$APP_B" '  true'
mu D2-checkpoint-clause-dropped $S "$CP_P" '  True' $S "$CP_B" '  true'
mu D3-shaped-clause-dropped $H '∧ DonationIs 0 o' '∧ True' $H '&& donationIsB 0 o' '&& true'
# --- the dues
mu D4-application-dues-zero $S "$APP_P" '  DonationIs 0 o' $S "$APP_B" '  donationIsB 0 o'
mu D5-checkpoint-dues-one $S "$CP_P" '  DonationIs (flowDonation flow + 1) o' $S "$CP_B" '  donationIsB (flowDonation flow + 1) o'
mu D6-shaped-dues-one $H '∧ DonationIs 0 o' '∧ DonationIs 1 o' $H '&& donationIsB 0 o' '&& donationIsB 1 o'
# --- the clause relaxed to a bound (what the chain checks, and its mirror image)
mu D7-donation-at-least $S 'def DonationIs (dues : Nat) (o : Observation) : Prop := o.donation = dues' 'def DonationIs (dues : Nat) (o : Observation) : Prop := dues ≤ o.donation' $S 'def donationIsB (dues : Nat) (o : Observation) : Bool := o.donation == dues' 'def donationIsB (dues : Nat) (o : Observation) : Bool := decide (dues ≤ o.donation)'
mu D8-donation-at-most $S 'def DonationIs (dues : Nat) (o : Observation) : Prop := o.donation = dues' 'def DonationIs (dues : Nat) (o : Observation) : Prop := o.donation ≤ dues' $S 'def donationIsB (dues : Nat) (o : Observation) : Bool := o.donation == dues' 'def donationIsB (dues : Nat) (o : Observation) : Bool := decide (o.donation ≤ dues)'
# --- the ordinary flow's donation
mu D9-flow-donation-one $S 'def flowDonation (flow : Flow) : Nat := ({ base := flow } : Suspension.SFlow).donation' 'def flowDonation (flow : Flow) : Nat := ({ base := flow } : Suspension.SFlow).donation + 1'
# --- the protection statement
mu D10-protection-dues-dropped $P '    fee + dues' '    fee'
if (( ${#failed[@]} )); then echo "rows that did not apply or did not run: ${failed[*]}" >&2; exit 1; fi
exit 0
