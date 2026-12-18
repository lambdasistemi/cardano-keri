# The signer's statements: mutant ledger

Draft for the statements checkpoint (issue 754). The ledger names, for each guard of the
declarations under `lean/CardanoKeri/Signer/`, one change to that guard and the theorem that is
expected to fail without it. **Nothing here has been run.** The mutant campaign belongs to the
proofs checkpoint; until then every "killed by" cell is a claim for the statement audit to
interrogate, not a result.

A mutant is one edit to one guard of one definition. A theorem kills it when the theorem no
longer holds, or no longer builds, on the edited definition. Theorems are named without their
namespace: `X_refused` rows are in `Signer/Refusals.lean` and `Signer/ShapeRefusals.lean`,
`*_guards_each_refuse` and the other controls in `Signer/Controls.lean`, protection theorems in
`Signer/Protection.lean`.

Alterations of the necessity study: `diverted` (part of the payer's change left at the
application address), `foreignMint`, `foreignSpend`, `foreignRun`.

## Nothing but the step's payments: application (`Statements.lean`)

| id | guard | mutant | killed by |
|---|---|---|---|
| N1 | every output returns to the payer, or is placed, or is a refund | the disjunction is replaced by `true` | every `*_diverted_refused` |
| N2 | `returnsTo` compares the full address | compares the payment credential only | `payer_means_the_full_address` |
| N3 | `places` for create: the configuration shape at its index, or the registry's state, or the locator | the index test is dropped | `creation_index_is_binding` |
| N4 | `places` for booking: the request shape at the action's index | the index test is dropped | `booking_index_is_binding` |
| N5 | `places` for fold: the holding is `delivered` | `delivered` is replaced by `true` | `fold_holding_is_delivered` |
| N6 | `places` for return: places nothing | return places any plain output | every `returnRegistration_diverted_refused` |
| N7 | `isRefund`: the output is `plain` | `plain` is dropped | `return_refund_exactness` (token on a refund) |
| N8 | `isRefund`: the credential is a refund's | the credential test is dropped | every `*_diverted_refused` of return |
| N9 | refunds to others are paid exactly what is owed | the equality becomes `≥` | `return_refund_exactness` (overpaid) |
| N10 | the same, from below | the equality becomes `≤` | `return_refund_exactness` (underpaid) |
| N11 | the payer's own refund is not matched against what is owed | the payer test is dropped | `payer_is_not_owed_itself` |

## Nothing but the step's payments: checkpoint (`Statements.lean`)

| id | guard | mutant | killed by |
|---|---|---|---|
| C1 | at most one successor | the bound is removed | `checkpoint_successor_and_flow_are_exact` (two successors) |
| C2 | the successor is at the spent output's own address | the address test is dropped | `checkpoint_successor_and_payment_are_exact` (successor elsewhere) |
| C3 | the successor holds exactly the checkpoint token | `exactAssets` becomes containment | `checkpoint_successor_and_payment_are_exact` (a further token) |
| C4 | the successor carries the successor state's datum | the datum test is dropped | `checkpoint_successor_and_payment_are_exact` (wrong datum) |
| C5 | each flow payment accounts for one output | `erase` becomes `filter` (removes all equal) | `checkpoint_successor_and_flow_are_exact` (payment twice) |
| C6 | a payment is read in the flow's address form | `refundTo` is ignored | `refund_is_read_in_the_flow_form` |
| C7 | a payment is a bare output | `plain` is dropped | `checkpoint_successor_and_payment_are_exact` (payment with a token) |
| C8 | the payment's amount is the flow's | the amount test is dropped | `checkpoint_successor_and_flow_are_exact` (payment over) |
| C9 | whatever is left over is empty | `isEmpty` becomes `true` | every `rotateKeep`, `rotateDeposit`, `topUp`, `freeze`, `convict` `_diverted_refused` |

## Only the deployment's scripts (`Statements.lean`)

| id | guard | mutant | killed by |
|---|---|---|---|
| S1 | every minted policy is the deployment's | the leg is dropped | every `*_foreignMint_refused` |
| S2 | every invoked script is the deployment's | the leg is dropped | every `*_foreignRun_refused` |
| S3 | every spent script output is at the deployment's | the leg is dropped | every `*_foreignSpend_refused` |
| S4 | a key input is not judged | every input is judged | `key_input_runs_no_script` and every honest acceptance |
| S5 | the deployment's policies and addresses are two lists | one list serves both | the honest fold of every application row (its request input is at 71, an address and not a policy) |

## The signer's acceptance (`Acceptance.lean`)

| id | guard | mutant | killed by |
|---|---|---|---|
| A1 | the step's own acceptance is a conjunct | the conjunct is dropped | `signer_needs_the_step` |
| A2 | nothing but payments is a conjunct | the conjunct is dropped | every `*_diverted_refused` |
| A3 | only the deployment's scripts is a conjunct | the conjunct is dropped | every `*_foreign*_refused` |
| A4 | the Bool mirrors | each mirror differs from its `Prop` in one conjunct | the `*_iff` theorems |
| A5 | the checkpoint spend premises | `SpendAccepted` is replaced by `True` | `signer_needs_the_checkpoint_step` |

## The declared shapes (`Shapes.lean`)

| id | guard | mutant | killed by |
|---|---|---|---|
| O1 | open spends the seed (`bounty_commitment.ak:624`) | the seed test is dropped | `opening_guards_each_refuse` |
| O2 | the marker derives from the seed (`:626`) | the equality is dropped | `opening_guards_each_refuse` |
| O3 | the interval denotes a slot (`:630`) | `nonEmpty` is dropped | `opening_guards_each_refuse` |
| O4 | the upper endpoint is stored (`:633`) | the equality is dropped | `opening_guards_each_refuse` |
| O5 | the whole mint under the policy is the marker once (`:637`) | the equality becomes containment | `opening_guards_each_refuse` (two markers, extra mint) |
| O6 | exactly one script output (`:639`) | the list pattern accepts two | `opening_guards_each_refuse` |
| O7 | the output holds exactly the marker and the deposit (`:641`) | `exactAssets` becomes containment; the deposit test is dropped | `opening_guards_each_refuse` |
| O8 | the output carries the inline datum (`:647`) | the decode is dropped | `opening_guards_each_refuse` |
| O9 | the placed commitment has no stake credential (the signer's own) | the test is dropped | `opening_stake_credential_is_the_signers` |
| R1 | reveal: eligible from the opening slot (`:677`) | the bound is dropped | `reveal_guards_each_refuse` |
| R2 | reveal: unexpired (`:679`) | the bound is dropped | `reveal_guards_each_refuse` |
| R3 | reveal: the interval denotes a slot (`:434`) | `nonEmpty` is dropped | `reveal_guards_each_refuse` |
| R4 | one marker is burnt, and nothing else under the policy (`:545`) | the equality becomes containment | `reveal_guards_each_refuse` (no burn, burn two) |
| R5 | no output holds an asset of the policy (`:549`) | the leg is dropped | `reveal_guards_each_refuse` (marker kept) |
| R6 | the payout is exact: amount, key, no datum, no stake credential (`:518`) | each test is dropped in turn | `reveal_guards_each_refuse` |
| R7 | the spent commitment holds exactly its marker and the deposit (`:583`) | the test is dropped | `reveal_guards_each_refuse` (short input) |
| R8 | the payout is at the named index | the index is ignored | `reveal_guards_each_refuse` |
| R9 | the spent output is the named one | the reference is ignored | `reveal_guards_each_refuse` |
| W1 | sweep: strictly after the expiry (`:711`) | `<` becomes `≤` | `sweep_guards_each_refuse` |
| W2 | sweep: nothing minted under the checkpoint policy (`:722`) | the leg is dropped | `sweep_guards_each_refuse` |
| W3 | sweep: the payout is to the recipient the redeemer names (`:714`) | the key test is dropped | `sweep_guards_each_refuse` |
| M1 | mint: the verdict is a mint (`attestation:44`) | `none` is accepted | `attestation_guards_each_refuse` |
| M2 | mint: the name is the attested name (`:46`) | the name is ignored | `attestation_guards_each_refuse` |
| M3 | mint: exactly one unit (`:45`) | the quantity is ignored | `attestation_guards_each_refuse` |
| B1 | burn: every quantity negative (`burns:11`) | the sign test is dropped | `attestation_guards_each_refuse` |
| B2 | burn: not empty (`burns:10`) | the empty case is accepted | `attestation_guards_each_refuse` |
| B3 | the signer burns the chosen one and nothing else | `BurnsOnlyChosen` is dropped | `attestationBurn_another_refused`, `attestationBurn_both_refused` |
| P1 | the attestation steps place nothing | `placesNothing` becomes `true` | `attestationMint_diverted_refused`, `attestationBurn_diverted_refused` |
| P2 | reveal and sweep place the exact payout | `placedPayout` accepts any lovelace-only output | `reveal_diverted_refused`, `sweep_diverted_refused` |

## Protection (`Protection.lean`)

| id | guard | mutant | killed by |
|---|---|---|---|
| T1 | `PayerKeepsTheRest` splits the inputs into the payer's, the placed and the fee and donation | the donation is dropped from the sum | `payerKeepsTheRest_of_balanced` on any transaction with a donation (the run's fold) |
| T2 | each protection theorem needs the ledger's balance | the balance premise is dropped | `payerKeepsTheRest_of_balanced` |

## Open items at the statements checkpoint

* Every "killed by" cell is a claim; none has been run.
* The reference script of an output and the signatories of a transaction are absent from the
  observation, so no mutant of a guard on them can exist. The statements are silent on them, and
  the shape of each step names what it does not transcribe.
* The shape controls build each variant by editing an honest transaction of
  `Signer/ShapeRun.lean`; the claim that each variant differs from the honest one in exactly one
  guard is for the audit to check against the definitions.
