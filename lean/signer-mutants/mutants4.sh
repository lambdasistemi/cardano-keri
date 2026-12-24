#!/usr/bin/env bash
# The fourth set: what a signer checks outside the inputs and the outputs. One mutant per guard.
# Each edit to a statement is made with its Bool mirror, as in the first set.
: "${MUT:?the work directory: lean/ (a copy of the project), pristine/Signer (a copy of lean/CardanoKeri/Signer), log/}"
export MUT
ONE=$MUT/one.sh
m() { local id=$1; shift; printf '%s\n' "$@" | $ONE $id; }
O=OutsideOutputs.lean
only() { [ -z "${ONLY:-}" ] || [[ " $ONLY " == *" $1 "* ]]; }
mu() { only "$1" && m "$@"; }

W_P='  ∀ w ∈ b.withdrawals, w ∈ neededWithdrawals v step¶¶def'
W_B='  b.withdrawals.all fun w => decide (w ∈ neededWithdrawals v step)'
CONVICT='=> [⟨v.enforcement, 0⟩, ⟨v.entitlement, 0⟩]'

# --- one part of the first sentence dropped
mu certificates-dropped $O '  b.certificates = [] ∧ b.proposals' '  True ∧ b.proposals' $O '  b.certificates.isEmpty && b.proposals' '  true && b.proposals'
mu proposals-dropped $O '= [] ∧ b.proposals = [] ∧' '= [] ∧ True ∧' $O '&& b.proposals.isEmpty &&' '&& true &&'
mu votes-dropped $O '∧ b.votes = [] ∧' '∧ True ∧' $O '&& b.votes.isEmpty &&' '&& true &&'
mu withdrawals-dropped $O "$W_P" '  True¶¶def' $O "$W_B" '  true'
# --- the first sentence weakened
mu certificates-without-deposit-allowed $O '  b.certificates = [] ∧ b.proposals' '  (∀ c ∈ b.certificates, c.deposit = 0) ∧ b.proposals' $O '  b.certificates.isEmpty && b.proposals' '  (b.certificates.all fun c => c.deposit == 0) && b.proposals'
mu empty-withdrawals-allowed-everywhere $O "$W_P" '  ∀ w ∈ b.withdrawals, w.lovelace = 0¶¶def' $O "$W_B" '  b.withdrawals.all fun w => w.lovelace == 0'
mu conviction-accounts-only $O "$W_P" '  ∀ w ∈ b.withdrawals, w.account ∈ (neededWithdrawals v step).map (·.account)¶¶def' $O "$W_B" '  b.withdrawals.all fun w => decide (w.account ∈ (neededWithdrawals v step).map (·.account))'
# --- the list of what a step needs
mu conviction-needs-none $O "$CONVICT" '=> []'
mu conviction-needs-one $O "$CONVICT" '=> [⟨v.enforcement, 0⟩]'
# --- the second sentence
mu return-owner-dropped $O '∀ paid ∈ b.collateralInputs, back.address = paid.address' '∀ paid ∈ b.collateralInputs, back.address = back.address' $O 'b.collateralInputs.all fun paid => back.address == paid.address' 'b.collateralInputs.all fun _ => true'
mu return-owner-by-key-only $O '∀ paid ∈ b.collateralInputs, back.address = paid.address' '∀ paid ∈ b.collateralInputs, back.credential = paid.credential' $O 'b.collateralInputs.all fun paid => back.address == paid.address' 'b.collateralInputs.all fun paid => back.credential == paid.credential'
mu return-to-one-owner-suffices $O '∀ paid ∈ b.collateralInputs, back.address = paid.address' '∃ paid ∈ b.collateralInputs, back.address = paid.address' $O 'b.collateralInputs.all fun paid => back.address == paid.address' 'b.collateralInputs.any fun paid => back.address == paid.address'
# --- the two observations of one transaction
mu withdrawal-need-not-run $O '→ w.account ∈ o.assets.invoked' '→ True'
# --- the control of the campaign itself: an edit that changes nothing. What it reports is what every mutant above reports whatever it edits, and is evidence of none of them.
mu nothing-changed $O '  b.certificates = [] ∧ b.proposals' '  b.certificates = []  ∧ b.proposals'
