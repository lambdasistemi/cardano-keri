#!/usr/bin/env bash
# The fifth set: the levels of the rows, and the two amounts above which a signer is warned.
: "${MUT:?the work directory: lean/ (a copy of the project), pristine/Signer (a copy of lean/CardanoKeri/Signer), log/}"
export MUT
ONE=$MUT/one.sh
m() { local id=$1; shift; printf '%s\n' "$@" | $ONE $id; }
L=RuleLevels.lean
only() { [ -z "${ONLY:-}" ] || [[ " $ONLY " == *" $1 "* ]]; }
mu() { only "$1" && m "$@"; }

REFUSES='  | .certificates | .proposals | .votes | .withdrawals | .collateralReturn => .refuses'
WARNS='  | .highFee | .collateralAtRisk => .warns'
# --- a row that can take the money only warns
mu certificates-only-warn $L "$REFUSES¶$WARNS" '  | .proposals | .votes | .withdrawals | .collateralReturn => .refuses¶  | .certificates | .highFee | .collateralAtRisk => .warns'
mu collateral-return-only-warns $L "$REFUSES¶$WARNS" '  | .certificates | .proposals | .votes | .withdrawals => .refuses¶  | .collateralReturn | .highFee | .collateralAtRisk => .warns'
# --- a row that can waste it refuses
mu high-fee-refuses $L "$REFUSES¶$WARNS" '  | .certificates | .proposals | .votes | .withdrawals | .collateralReturn | .highFee => .refuses¶  | .collateralAtRisk => .warns'
mu collateral-at-risk-refuses $L "$REFUSES¶$WARNS" '  | .certificates | .proposals | .votes | .withdrawals | .collateralReturn | .collateralAtRisk => .refuses¶  | .highFee => .warns'
# --- the amounts
mu fee-warned-at-the-amount $L 'feeWarnedAbove < fee' 'feeWarnedAbove ≤ fee'
mu collateral-warned-at-the-amount $L 'collateralWarnedAbove < collateralGivenUp b' 'collateralWarnedAbove ≤ collateralGivenUp b'
mu fee-amount-below-an-honest-fee $L 'def feeWarnedAbove : Nat := 10000000' 'def feeWarnedAbove : Nat := 8000000'
mu collateral-amount-below-an-honest-one $L 'def collateralWarnedAbove : Nat := 15000000' 'def collateralWarnedAbove : Nat := 13000000'
mu return-not-counted $L 'collateralWarnedAbove < collateralGivenUp b' 'collateralWarnedAbove < (b.collateralInputs.map (·.lovelace)).sum'
# --- a weaker choice passed off as a stricter one
mu weaker-taken-for-stricter $L '  ∀ r, levels r = .refuses → stricter r = .refuses' '  ∀ r, stricter r = .refuses → levels r = .refuses'
# --- the control of the campaign itself: an edit that changes nothing
mu nothing-changed $L "$WARNS" '  | .highFee  | .collateralAtRisk => .warns'
