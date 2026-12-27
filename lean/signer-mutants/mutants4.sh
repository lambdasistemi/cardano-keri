#!/usr/bin/env bash
# The fourth set: what a signer checks outside the inputs and the outputs. One mutant per guard.
# Each edit to a statement is made with its Bool mirror, as in the first set.
: "${MUT:?the work directory: lean/ (a copy of the project), pristine/Signer (a copy of lean/CardanoKeri/Signer), log/}"
export MUT
ONE=$MUT/one.sh
# the rows whose edit did not apply, or that did not run: any of them fails the run
failed=()
# m ID CONTROL FILE OLD NEW...: CONTROL is the declaration of this file whose failure is the kill (one.sh)
m() { local id=$1 control=OutsideControls.$2; shift 2; printf '%s\n' "$@" | CONTROL=$control $ONE $id || failed+=("$id"); }
O=OutsideOutputs.lean
only() { [ -z "${ONLY:-}" ] || [[ " $ONLY " == *" $1 "* ]]; }
mu() { only "$1" && m "$@"; }

W_P='  ∀ w ∈ b.withdrawals, w ∈ neededWithdrawals v step¶¶def'
W_B='  b.withdrawals.all fun w => decide (w ∈ neededWithdrawals v step)'
CONVICT='=> [⟨v.enforcement, 0⟩, ⟨v.entitlement, 0⟩]'

# --- one part of the first sentence dropped
mu certificates-dropped certificate_is_refused $O '  b.certificates = [] ∧ b.proposals' '  True ∧ b.proposals' $O '  b.certificates.isEmpty && b.proposals' '  true && b.proposals'
mu proposals-dropped proposal_is_refused $O '= [] ∧ b.proposals = [] ∧' '= [] ∧ True ∧' $O '&& b.proposals.isEmpty &&' '&& true &&'
mu votes-dropped vote_is_refused $O '∧ b.votes = [] ∧' '∧ True ∧' $O '&& b.votes.isEmpty &&' '&& true &&'
mu withdrawals-dropped withdrawal_is_refused $O "$W_P" '  True¶¶def' $O "$W_B" '  true'
# --- the first sentence weakened
mu certificates-without-deposit-allowed certificate_without_deposit_is_refused $O '  b.certificates = [] ∧ b.proposals' '  (∀ c ∈ b.certificates, c.deposit = 0) ∧ b.proposals' $O '  b.certificates.isEmpty && b.proposals' '  (b.certificates.all fun c => c.deposit == 0) && b.proposals'
mu empty-withdrawals-allowed-everywhere withdrawal_is_refused $O "$W_P" '  ∀ w ∈ b.withdrawals, w.lovelace = 0¶¶def' $O "$W_B" '  b.withdrawals.all fun w => w.lovelace == 0'
mu conviction-accounts-only conviction_allows_only_its_own_two $O "$W_P" '  ∀ w ∈ b.withdrawals, w.account ∈ (neededWithdrawals v step).map (·.account)¶¶def' $O "$W_B" '  b.withdrawals.all fun w => decide (w.account ∈ (neededWithdrawals v step).map (·.account))'
# --- the list of what a step needs
mu conviction-needs-none conviction_passes_the_two_statements $O "$CONVICT" '=> []'
mu conviction-needs-one conviction_passes_the_two_statements $O "$CONVICT" '=> [⟨v.enforcement, 0⟩]'
mu booking-needs-the-convictions no_application_action_needs_a_withdrawal $O '  | .application (.bookRegistration _) => []' "  | .application (.bookRegistration _) $CONVICT"
mu termination-fold-needs-the-convictions no_application_action_needs_a_withdrawal $O '  | .application (.foldTermination _ _ _) => []' "  | .application (.foldTermination _ _ _) $CONVICT"
# --- the second sentence
mu return-owner-dropped collateral_return_elsewhere_is_refused $O '∀ paid ∈ b.collateralInputs, back.address = paid.address' '∀ paid ∈ b.collateralInputs, back.address = back.address' $O 'b.collateralInputs.all fun paid => back.address == paid.address' 'b.collateralInputs.all fun _ => true'
mu return-owner-by-key-only collateral_return_with_another_stake_reference_is_refused $O '∀ paid ∈ b.collateralInputs, back.address = paid.address' '∀ paid ∈ b.collateralInputs, back.credential = paid.credential' $O 'b.collateralInputs.all fun paid => back.address == paid.address' 'b.collateralInputs.all fun paid => back.credential == paid.credential'
mu return-to-one-owner-suffices collateral_of_two_owners_admits_no_return $O '∀ paid ∈ b.collateralInputs, back.address = paid.address' '∃ paid ∈ b.collateralInputs, back.address = paid.address' $O 'b.collateralInputs.all fun paid => back.address == paid.address' 'b.collateralInputs.any fun paid => back.address == paid.address'
mu return-that-nobody-paid-allowed collateral_return_that_nobody_paid_is_refused $O 'b.collateralInputs ≠ [] ∧ ∀ paid' '∀ paid' $O '!b.collateralInputs.isEmpty && b.collateralInputs.all' 'b.collateralInputs.all'
# --- the two observations of one transaction
mu withdrawal-need-not-run withdrawal_of_a_script_that_does_not_run_is_another_transaction $O '→ w.account ∈ o.assets.invoked' '→ True'
# --- the control of the campaign itself: an edit that changes nothing must not be a kill
mu nothing-changed certificate_is_refused $O '  b.certificates = [] ∧ b.proposals' '  b.certificates = []  ∧ b.proposals'
if (( ${#failed[@]} )); then echo "rows that did not apply or did not run: ${failed[*]}" >&2; exit 1; fi
exit 0
