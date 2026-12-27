#!/usr/bin/env bash
# The fifth set: the levels of the rows, and the two amounts above which a signer is warned.
: "${MUT:?the work directory: lean/ (a copy of the project), pristine/Signer (a copy of lean/CardanoKeri/Signer), log/}"
export MUT
ONE=$MUT/one.sh
# the rows whose edit did not apply, or that did not run: any of them fails the run
failed=()
# m ID CONTROL FILE OLD NEW...: CONTROL is the declaration of this file whose failure is the kill (one.sh)
m() { local id=$1 control=RuleLevels.$2; shift 2; printf '%s\n' "$@" | CONTROL=$control $ONE $id || failed+=("$id"); }
L=RuleLevels.lean
only() { [ -z "${ONLY:-}" ] || [[ " $ONLY " == *" $1 "* ]]; }
mu() { only "$1" && m "$@"; }

REFUSES='  | .certificates | .proposals | .votes | .withdrawals | .collateralReturn => .refuses'
WARNS='  | .highFee | .collateralAtRisk => .warns'
# --- a row that can take the money only warns
mu certificates-only-warn the_rows_that_refuse $L "$REFUSES¶$WARNS" '  | .proposals | .votes | .withdrawals | .collateralReturn => .refuses¶  | .certificates | .highFee | .collateralAtRisk => .warns'
mu collateral-return-only-warns the_rows_that_refuse $L "$REFUSES¶$WARNS" '  | .certificates | .proposals | .votes | .withdrawals => .refuses¶  | .collateralReturn | .highFee | .collateralAtRisk => .warns'
# --- a row that can waste it refuses
mu high-fee-refuses the_rows_that_refuse $L "$REFUSES¶$WARNS" '  | .certificates | .proposals | .votes | .withdrawals | .collateralReturn | .highFee => .refuses¶  | .collateralAtRisk => .warns'
mu collateral-at-risk-refuses the_rows_that_refuse $L "$REFUSES¶$WARNS" '  | .certificates | .proposals | .votes | .withdrawals | .collateralReturn | .collateralAtRisk => .refuses¶  | .highFee => .warns'
# --- the amounts
mu fee-warned-at-the-amount the_amounts_themselves_are_not_warned $L 'feeWarnedAbove < fee' 'feeWarnedAbove ≤ fee'
mu collateral-warned-at-the-amount the_amounts_themselves_are_not_warned $L 'collateralWarnedAbove < collateralGivenUp b' 'collateralWarnedAbove ≤ collateralGivenUp b'
mu fee-amount-below-what-a-step-pays the_amounts_themselves_are_not_warned $L 'def feeWarnedAbove : Nat := 10000000' 'def feeWarnedAbove : Nat := 8000000'
mu collateral-amount-below-what-a-step-needs the_amounts_themselves_are_not_warned $L 'def collateralWarnedAbove : Nat := 15000000' 'def collateralWarnedAbove : Nat := 13000000'
mu return-not-counted what_comes_back_is_not_at_risk $L 'collateralWarnedAbove < collateralGivenUp b' 'collateralWarnedAbove < (b.collateralInputs.map (·.lovelace)).sum'
# --- a weaker choice passed off as a stricter one
mu weaker-taken-for-stricter a_weaker_choice_is_not_stricter $L '  ∀ r, levels r = .refuses → stricter r = .refuses' '  ∀ r, stricter r = .refuses → levels r = .refuses'
# --- the control of the campaign itself: an edit that changes nothing must not be a kill
mu nothing-changed the_rows_that_refuse $L "$WARNS" '  | .highFee  | .collateralAtRisk => .warns'
if (( ${#failed[@]} )); then echo "rows that did not apply or did not run: ${failed[*]}" >&2; exit 1; fi
exit 0
