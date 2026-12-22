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
- **payee-owed**: a repayment-tagged output at an address that is neither the one the step owes for that input nor the payer's own is reported, except, for a claimed checkpoint, at the claimant's address, where the outputs must add up to the claim's stake (issue 935) (`paidToAddressNaming`, `tagged_output_elsewhere_is_refused`). The payer's change may carry the datum and is not counted (`payers_change_naming_the_request_is_not_counted_at_the_refund_address`). For the conviction, the address owed comes from the Convict action (constructor 1 with exactly two fields, the key as bytes and the payout index as an integer): the key it names, on the output whose index it gives. That output is judged before any exemption, whoever is paid there: it must be at a payment key credential of those bytes, never a script credential of the same bytes or a script of the deployment, and at the payer's own address only when the key named is the payer's, and it must carry exactly the repayment datum `Constr 3 [Constr 0 [transaction id, output index]]` naming the checkpoint input this Convict spends (no other field, and not the input of another step the transaction repays), with no token and no stake credential or pointer; the payer's exemption never applies to it. An index that names no output is reported. The rule has no string length, so a key of another length is the credential of no output and the payment owed to it is reported. For a return the address owed is the refund address in the datum of the request it spends (`RegistrationData.refund_address`, field 3 of the request datum), which the graph of a bundle of version 2 carries as the datum of the resolved input (cardano-ledger-rdf 0.7.0.0): a repayment-tagged output that is not at that key or script, and not at the payer's own address, is reported, and so is a repayment-tagged output of a return whose request datum cannot be read. For the checkpoint refund of a conviction the address owed is `Live.refund_to` (field 6 of the checkpoint datum), the ledger bytes of an address, which the graph carries as the hex of the whole address from cardano-ledger-rdf 0.7.1.0 (`cardano:addressBytesHex`): that output is reported at any other address than the payer's own, which is change, and a claimant's (issue 935). Met for the convictor repayment, for returns and for the checkpoint refund of a conviction. A return must also be paid at its refund address (met: no output at that address naming the request is reported; the payer's change that carries the datum does not count; two returns to one address are judged one request at a time). The amount of that refund, the request's lovelace less the registry's minimum tip, is checked too (issue 935): `minimum_tip` is in the configuration record a return reads from a reference input, which cardano-ledger-rdf 0.7.2.0 resolves.
- **built-steps-pass**: `nix run .#signer-rules` (offchain) reports every altered transaction, and no transaction as built. The conviction, the sweep and the two returns to the refund address are included, and their held markers are removed.
- **one-checker**: the offchain `cardano-ledger-rdf` input moves to the v0.7.0.0 release, the one cwt 0.12.0 links. The repository's checks and the wallet then read the same graph and rule subset.
- **messages-name-both-ways**: the payment rule's messages that say "write it with --payer" name both ways a payer reaches the rules: `ckeri registry overlay --payer`, or the signer's `cwt local-overlay` with `cwt sign --local-overlay`.
- **packages-follow**: the rule set packages are rewritten by `ckeri registry rules-package`. Their examples include the conviction, sweep and return steps that pass and the controls that fail, and their producers carry the datums the deployment's scripts hold (a booked request at the application script, a live checkpoint at the checkpoint script). The conviction and the sweep are synthetic, built for the package and labelled so, because the ones the harness builds are reported on purpose; the sweep example has the payer as recipient, a bare payout and the change at the payer, and a control pays the payout to a stranger. The packages' own check follows.
- **docs**: the rule header and docs/user/signer-rules.md list no row of this issue as pending, and say which steps the rule now accepts and why.
- **wallet-receipt**: with the released cwt 0.12.0, `cwt sign --rules --rules-identity --local-overlay` and `cwt bundle check --local-overlay` sign or pass each new satisfying example and refuse each control, online and with no network. cwt 0.12.0 links cardano-ledger-rdf 0.7.0.0, the version of the checker. If cwt 0.12.0 and the 0.7.0.0 checker disagree on any example, that is a finding to report, not to hide.

## Out of scope

- The donation as summed dues (issue 899's rule): not this issue.
- A co-signer's payments (Q-013, which the operator holds): a conviction with two signers may stay refused for that reason alone; the report says so.
- The signer journey page of issue 904 (PR 907): its captures move when a package moves; that follows after both merge.
