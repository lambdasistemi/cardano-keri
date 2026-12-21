# The payment rule reads the repayment datum

Issue: https://github.com/lambdasistemi/cardano-keri/issues/762

## Story

As a signer of a conviction, a sweep, or a return to the refund address, I want the wallet's payment rule to accept the payments these steps make, and still refuse any other payment, so that the honest transactions pass as built.

## Model position

Inside, at the Lean of main 23d15a68:
- `CardanoKeri.Signer.paymentNaming` (Statements.lean): a payment repays the spent input `ref` when it carries no token, no stake credential, and exactly the repayment datum naming `ref` (`Interpretation.repays`);
- the statements that use it: `CardanoKeri.Signer.NothingButPayments` and `CardanoKeri.Signer.CheckpointNothingButPayments`, with `paidToNaming`, `paidToAddressNaming` and `paymentOf`;
- the refusal shapes of `PaymentControls.lean` and `CheckpointRefusals.lean`.

`Interpretation.repays` is the one technical binding. The bytes of the repayment datum are the deployment's on-chain type, which the validators check. The rule reads exactly that encoding and names its source.

## Requirements

- **repayment-accepted**: an output with no token, no stake credential, and the repayment datum naming the input the step repays is accepted as that payment. For a checkpoint step that is the checkpoint's state input. For a return it is the spent request. This follows the statement's own `ref` (`paymentNaming i ref`, `paymentOf`, `requiredReturns`). The datum is read from the graph's plutus data tree (cardano-ledger-rdf 0.6.2.0 and later: `cardano:hasPlutusData`, `PlutusConstr`, `PlutusBytes`, `PlutusInteger`).
- **wrong-input-refused**: a repayment datum naming any other input is reported, whether or not the transaction spends it.
- **other-datum-refused**: any other datum on a bare payment is reported.
- **no-datum-refused**: a payment where the step owes a repayment, carrying no datum, is reported (it is a stranger's output to the rule, as before).
- **token-or-stake-refused**: a repayment datum on an output that carries a token or a stake credential is reported (`paymentNaming` requires neither).
- **payee-owed**: a repayment-tagged output at any address other than the one the step owes for that input is reported (`paidToAddressNaming`; PaymentControls.lean 282-289). For the conviction, the address owed comes from the Convict action (constructor 1 with exactly two fields, the key as bytes and the payout index as an integer): the key it names, on the output whose index it gives. That output is judged before any exemption: it must be at a payment key credential of those bytes, never a script credential of the same bytes, the payer's own address or a script of the deployment, and when the payer is the convictor it must carry the repayment datum naming the checkpoint input. The rule has no string length, so a key of another length is the credential of no output and the payment owed to it is reported. For a return, and for the checkpoint refund of a conviction, the address owed is in the datum of the spent input (`RegistrationData.refund_address`, field 3 of the request datum; `Live.refund_to`, field 6 of the checkpoint datum), and the graph of a transaction with resolved inputs does not carry that datum (cardano-ledger-rdf 0.6.6.0 emits the type, address and value of a resolved output). Those two are a declared gap (upstream request https://github.com/lambdasistemi/cardano-ledger-rdf/issues/151, released as cardano-ledger-rdf v0.7.0.0; this slice stays on 0.6.6.0, the release cwt 0.10.0 links, and the gap closes when a cwt release links 0.7.0.0): the rule passes a return paid to any address with the right repayment datum, the validators still require the owed payment, and a control records the case accepted, so that it fails when the library emits the datum and the rule is extended. Met for the convictor repayment; unmet, declared, for returns and refunds.
- **built-steps-pass**: `nix run .#signer-rules` (offchain) reports every altered transaction, and no transaction as built. The conviction, the sweep and the two returns to the refund address are included, and their held markers are removed.
- **one-checker**: the offchain `cardano-ledger-rdf` input moves to the v0.6.6.0 release. The repository's checks and the wallet then read the same graph and rule subset.
- **messages-name-both-ways**: the payment rule's messages that say "write it with --payer" name both ways a payer reaches the rules: `ckeri registry overlay --payer`, or the signer's `cwt local-overlay` with `cwt sign --local-overlay`.
- **packages-follow**: the rule set packages are rewritten by `ckeri registry rules-package`. Their examples include the conviction, sweep and return steps that pass and the controls that fail. The conviction and the sweep are synthetic, built for the package and labelled so, because the ones the harness builds are reported on purpose; the sweep example has the payer as recipient, a bare payout and the change at the payer, and a control pays the payout to a stranger. The packages' own check follows.
- **docs**: the rule header and docs/user/signer-rules.md list no row of this issue as pending, and say which steps the rule now accepts and why.
- **wallet-receipt**: with the released cwt 0.10.0, `cwt sign --rules --rules-identity --local-overlay` and `cwt bundle check --local-overlay` sign or pass each new satisfying example and refuse each control, online and with no network. cwt 0.10.0 links cardano-ledger-rdf 0.6.6.0, the version of the checker. If cwt 0.10.0 and the 0.6.6.0 checker disagree on any example, that is a finding to report, not to hide.

## Out of scope

- The donation as summed dues (issue 899's rule): not this issue.
- A co-signer's payments (Q-013, which the operator holds): a conviction with two signers may stay refused for that reason alone; the report says so.
- The signer journey page of issue 904 (PR 907): its captures move when a package moves; that follows after both merge.
