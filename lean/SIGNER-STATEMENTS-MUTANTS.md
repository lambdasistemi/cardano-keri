# The signer's statements: mutant ledger

The ledger names, for each guard of the declarations under `lean/CardanoKeri/Signer/`, one change to
that guard and the theorem expected to fail without it. The tables below are the claims; the
**campaign results** at the end are what running one mutant per row produced (89 mutants: 79
killed, 8 killed by the theorem that states the edited guard only, 1 survived as an equivalent
edit, 1 equivalent edit whose build broke), followed by a second campaign of one mutant per independent guard (108 mutants: 91 killed,
14 killed by the theorem that states the edited guard only, 3 survived as equivalent edits). Where a
result differs from a claim the result stands.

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
| N6 | `places` for return: places nothing | return places any output | every `returnRegistration_diverted_refused` |
| N7 | `isRefund`: the output is a payment naming the return's request (`paymentNaming`: no token, exactly the repayment datum of that request) | the `paymentNaming` test is dropped | `refund_needs_its_request_tag` (no datum, another input's datum), `return_refund_exactness` (token on a refund) |
| N8 | `isRefund`: the address is a refund's, the whole of it | the address test is dropped (an edit that compares less of the address is in `whole-address-mutants/`) | `tagged_output_elsewhere_is_refused` (a payment naming the request, at an address that is no refund address), `refund_needs_its_request_tag` (a stake credential that is not owed) |
| N9 | refunds to others are paid exactly what is owed, request by request (`paidNaming`, `owedNaming`) | the equality becomes `≥` | `return_refund_exactness` (overpaid) |
| N10 | the same, from below | the equality becomes `≤` | `return_refund_exactness` (underpaid), `refund_is_counted_at_its_address` |
| N11 | the payer's own refund (at its whole address, or at its payment part with no stake part: `owedToPayer`) is not matched against what is owed by the statement (the step's own check judges it: `application_acceptance_pays_every_payee`) | the payer test is dropped | `payer_is_not_owed_itself`, `refund_to_the_payer_needs_the_tag` |
| N12 | `places` for booking: the request holds exactly `requestLovelace` | `==` becomes `≤` | `application_amounts_are_exact` (request over and under) |
| N13 | `places` for fold: the holding holds exactly the deposit, carries the active token and nothing else | the token test is dropped | `fold_holding_carries_only_its_own_token` (a token the folder brings in, carried into the holding, is refused; carried back into the folder's change, accepted). **The amount equality of `placement` for the holding and the deposit equality inside `delivered` (`Application.lean:354`) cover each other**: relaxing either one alone leaves `holdingOver` refused by the other, so each single relaxation is an equivalent mutant and is recorded as such; both together are killed by `application_amounts_are_exact` (`holdingOver`) |
| N14 | `places` for fold and terminating fold: the new state output holds exactly what the spent one holds (`spentState`) | `==` becomes `≤` | `application_amounts_are_exact` (state over, terminating state over) |
| N15 | `places` for book termination: the request holds exactly `terminationLovelace`, at the action's index | the amount test or the index test is dropped | `application_amounts_are_exact`, `registry_outputs_have_no_stake_credential_and_termination_is_placed` (misplaced) |
| N16 | `places` for create: record, state and locator hold exactly the creation's stated amounts | `==` becomes `≤` | `application_amounts_are_exact` (record, state, locator over) |
| N17 | `registryState` and `registryLocator`: no stake credential | the test is dropped | `registry_outputs_have_no_stake_credential_and_termination_is_placed` (staked locator and state) |
| N18 | `registryState` and `registryLocator`: credential, exact assets, datum | each test dropped in turn | `registry_outputs_are_exact` (credential, datum, locator token), `registry_state_holds_only_the_registry_token` (the state output's own exact-assets test) |
| N19 | `spentState` selects the registry's own state input by credential and by holding the registry token | either test is dropped | `registry_state_is_selected_by_credential_and_token` (`foldWithDecoyToken`: an earlier input at the state credential holding another token and amount, kills dropping the token test; `foldWithTokenElsewhere`: an earlier input holding the registry token at another credential, kills dropping the credential test); the honest folds kill a `spentState` that selects nothing |
| N20 | the economics every checkpoint amount is read from are the release's own (`releaseTerms i rp p`) | the registry terms are replaced by the example's | `checkpoint_amounts_are_the_releases_own` (a release with `Mc = 3`: successor 15 with change 8 accepted, the example's 16 refused) |
| N21 | a refund names the request of its own return, not another's | `paymentNaming` accepts any repayment datum (`isSome`) | `refund_needs_its_request_tag` (the carrier's datum on a refund), `refund_payments_are_counted_by_the_return` |
| N22 | what is owed and what is paid are counted per request | the owed total sums every return, or the paid total counts payments at every address | `returns_to_one_address_are_paid_request_by_request` (two returns to one address, a payment of 16 naming the first request twice); `payers_change_naming_the_request_is_not_counted_at_the_refund_address` (the payer's change carries the request's datum: it returns to the payer, and the refund address is still paid 16, not 27) |
| N23 | the signer's whole acceptance pays every return, the payer's own included | `moneyRouted` is not read | `application_acceptance_pays_every_payee` |

## Nothing but the step's payments: checkpoint (`Statements.lean`)

| id | guard | mutant | killed by |
|---|---|---|---|
| C1 | at most one successor | the bound is removed | `checkpoint_successor_and_flow_are_exact` (two successors) |
| C2 | the successor is at the spent output's own address | the address test is dropped | `checkpoint_successor_and_payment_are_exact` (successor elsewhere) |
| C3 | the successor holds exactly the checkpoint token | `exactAssets` becomes containment | `checkpoint_successor_and_payment_are_exact` (a further token) |
| C4 | the successor carries the successor state's datum | the datum test is dropped | `checkpoint_successor_and_payment_are_exact` (wrong datum) |
| C5 | each flow payment accounts for one output | `erase` becomes `filter` (removes all equal) | `checkpoint_successor_and_flow_are_exact` (payment twice) |
| C6 | a payment is read as the bytes of its whole address, the form the flow is written in | `ledgerBytes` is ignored | `refund_is_read_in_the_flow_form` |
| C7 | a payment is a `paymentNaming` output (no token, the repayment datum of the spent checkpoint) | the `paymentNaming` test is dropped | `checkpoint_successor_and_payment_are_exact` (payment with a token), `payment_needs_its_checkpoint_tag`, `checkpoint_payment_without_its_tag_is_refused` |
| C8 | the payment's amount is the flow's | the amount test is dropped | `checkpoint_successor_and_flow_are_exact` (payment over) |
| C9 | whatever is left over is empty | `isEmpty` becomes `true` | every `rotateKeep`, `rotateDeposit`, `topUp`, `freeze`, `convict` `_diverted_refused` (Prop side) and `checkpointNothingButPaymentsB_iff` (the mirror: a Bool-only edit is the mirror's mutant, killed by the mirror theorem alone) |
| C10 | the successor holds exactly `State.heldValue` of the release terms | the test is dropped or becomes `≤` | `checkpoint_successor_value_is_exact` (a top-up of two from ten: successor 17 with change 7, and 15 with change 9, are refused; 16 with change 8 is accepted) |
| C11 | a payment names the spent checkpoint, not another input | `paymentNaming` accepts any repayment datum (`isSome`) | `payment_needs_its_checkpoint_tag` (the request's datum on a hunter payment), `paymentOf_names_the_checkpoint` |
| C12 | the signer's whole acceptance pays every payee of the flow, the payer's own included | the `FlowPaid` conjunct of `SpendAccepted` is dropped | `checkpoint_acceptance_pays_every_payee`, `hunter_who_is_the_payer_needs_the_tag`, `convictor_who_is_the_payer_needs_the_tag`, `conviction_refund_to_the_payer_needs_the_tag` |
| C13 | the suspended machine's payments are the base flow's and the stake return's | either list is dropped | `sflowPayments_owe_what_the_flow_owes`. The signer accepts no suspended spend yet (a follow-up of issue 754 tracks it): these two rows are killed by the theorem that states the guard only |

## Only the deployment's scripts (`Statements.lean`)

| id | guard | mutant | killed by |
|---|---|---|---|
| S1 | every minted policy is the deployment's | the leg is dropped | `each_script_leg_refuses_alone` (`mintAlone`: a foreign mint whose policy is not among the invoked scripts; the `foreignMint` rows add the policy to both, so the invoked leg alone also refuses them) |
| S2 | every invoked script is the deployment's | the leg is dropped | `each_script_leg_refuses_alone` (`invokedAlone`), every `*_foreignRun_refused` |
| S3 | every spent script output is at the deployment's | the leg is dropped | `each_script_leg_refuses_alone` (`spentAlone`), every `*_foreignSpend_refused` |
| S4 | a key input is not judged | every input is judged | `key_input_runs_no_script` and every honest acceptance |
| S5 | the deployment's policies and addresses are two lists | one list serves both | the honest fold of every application row (its request input is at 71, an address and not a policy) |

## The signer's acceptance (`Acceptance.lean`)

| id | guard | mutant | killed by |
|---|---|---|---|
| A1 | the step's own acceptance is a conjunct | the conjunct is dropped | application: `signer_needs_the_step`; commitment open, reveal, sweep and attestation mint: `each_family_needs_its_step` (the statements hold, the step's check refuses). Attestation burn: **redundant**, `BurnsOnlyChosen` (the whole mint is one negative entry) implies `attestationBurnAccepts` (`burns_only_chosen_implies_the_validator`); the conjunct stays as the transcription of the validator |
| A2 | nothing but payments is a conjunct | the conjunct is dropped | every `*_diverted_refused` |
| A3 | only the deployment's scripts is a conjunct | the conjunct is dropped | every `*_foreign*_refused`. On a burn the mint leg is masked by `BurnsOnlyChosen` (`burn_mint_leg_is_redundant`); the invoked and spent legs are not (`attestationBurn_foreignRun_refused`, `attestationBurn_foreignSpend_refused`) |
| A4 | the Bool mirrors | each mirror differs from its `Prop` in one conjunct | the `*_iff` theorems |
| A5 | the checkpoint spend premises | `SpendAccepted` is replaced by `True` | `signer_needs_the_checkpoint_step` |
| A6 | each checkpoint row binds one named witness of `CheckpointRun.lean` and one exact alteration | the row is existential over the witness | none needed: the rows quantify over nothing but the worlds the ledger fixes; the witness fields are the necessity study's (`keepWitness`, `depositWitness`, `topUpWitness`, `freezeWitness`, `convictWitness`) |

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
| R4 | one marker is burnt, and nothing else under the policy (`:545`) | the equality becomes containment | `reveal_guards_each_refuse` (no burn, burn two), `reveal_and_sweep_guards_each_refuse_alone` (`revealBurnTwoNames`: the marker and a second name burnt together) |
| R5 | no output holds an asset of the policy (`:549`) | the leg is dropped | `reveal_guards_each_refuse` (marker kept) |
| R6 | the payout is exact: amount, key, no datum, no stake credential, no token (`:518`) | each test is dropped in turn | `reveal_guards_each_refuse`, `reveal_and_sweep_guards_each_refuse_alone` (`revealPayoutWithToken`) |
| R7 | the spent commitment holds exactly its marker and the deposit (`:583`) | the asset test or the deposit test is dropped | `reveal_guards_each_refuse` (short input: the deposit), `reveal_and_sweep_guards_each_refuse_alone` (`revealInputWithToken`: the assets) |
| R8 | the payout is at the named index | the index is ignored | `reveal_guards_each_refuse` |
| R9 | the spent output is the named one | the reference is ignored | `reveal_guards_each_refuse` |
| W1 | sweep: strictly after the expiry (`:711`) | `<` becomes `≤` | `sweep_guards_each_refuse` |
| W2 | sweep: nothing minted under the checkpoint policy (`:722`) | the leg is dropped | `sweep_guards_each_refuse` |
| W3 | sweep: the payout is to the recipient the redeemer names (`:714`) | the key test is dropped | `sweep_guards_each_refuse` |
| W4 | sweep: the whole mint under the policy is the marker burnt once (`:545`) | the equality becomes containment, or the leg is dropped | `reveal_and_sweep_guards_each_refuse_alone` (`sweepNoBurn`, `sweepBurnTwo`, `sweepBurnTwoNames`) |
| W5 | sweep: no output holds an asset of the policy (`:549`) | the leg is dropped | `reveal_and_sweep_guards_each_refuse_alone` (`sweepMarkerKept`) |
| W6 | sweep: the payout is exact | each test is dropped in turn | `reveal_and_sweep_guards_each_refuse_alone` (`sweepPayoutShort`, `sweepPayoutWithToken`, `sweepPayoutWithDatum`) |
| W7 | sweep: the spent commitment holds exactly its marker and the deposit | the asset test or the deposit test is dropped | `reveal_and_sweep_guards_each_refuse_alone` (`sweepInputWithToken`: the assets), `sweep_deposit_reference_and_index_each_refuse` (`sweepInputShort`: the deposit) |
| W8 | sweep: the spent output is the named one, the payout is at the named index | each is ignored | `sweep_deposit_reference_and_index_each_refuse` |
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
| T1 | `PayerKeepsTheRest` splits the inputs into the payer's, the placed, the fee and the step's dues; every placed output holds exactly the step's amount, so what the payer receives is exactly what the step does not place | the dues are dropped from the sum | `payerKeepsTheRest_of_balanced` |
| T3 | `PayerKeepsTheTokens`: the payer keeps every token the step does not place (a burn returns the attestations it does not burn) | the token balance is dropped | `payerKeepsTheRest_of_balanced`, `honest_shape_transactions_balance` (the burn of one of two attestations balances) |
| T2 | each protection theorem needs the ledger's balance | the balance premise is dropped | `payerKeepsTheRest_of_balanced` |

## Open items at the statements checkpoint

* Every "killed by" cell above is a claim; the campaign results below are the run. The Bool mirrors (`*B`) are mutated by a Bool-only edit, which only their `*_iff` theorem sees; every such mutant is attributed to its mirror theorem.
* Amounts the model leaves free, stated by the signer: the lovelace of the registry's state output, locator and configuration record at creation (`GenesisAmounts`), and the state output after a fold (what the spent one held). The model fixes the validator's lower bound only (`Core.lean:367`, `Conditions.lean`); the signer asks for equality.
* `Excludes` of a deployment fixes the three foreign scripts, so rows are over deployments that exclude them; no row speaks for a deployment that contains one.
* The reference script of an output and the signatories of a transaction are absent from the
  observation, so no mutant of a guard on them can exist. The statements are silent on them, and
  the shape of each step names what it does not transcribe.
* The shape controls build each variant by editing an honest transaction of
  `Signer/ShapeRun.lean`; the claim that each variant differs from the honest one in exactly one
  guard is for the audit to check against the definitions.

## Campaign results

Each mutant is one edit (two for a statement and its Bool mirror, made together) applied to a
scratch copy of `lean/CardanoKeri/Signer/`, with the rest of the tree unchanged. The harness is
`signer-mutants/` (see its `README.md`); the lines it printed are
`signer-mutants/results-first-campaign.txt` and `results-second-campaign.txt`, and, for the mutants
run again since, `results-whole-address.txt` and `results-two-requirements.txt`. The tables of the
first two campaigns below are generated from these files, in `signer-mutants/`, with no hand edit but
the row of the retired `P-stake`, which is written by hand:

    for script in mutants.sh mutants2.sh; do
      perl gen-table.pl $script results-fourth-campaign.txt results-first-campaign.txt \
        results-second-campaign.txt results-whole-address.txt results-two-requirements.txt
    done

The last line of a mutant wins, so a later run stands in place of the first. The fourth campaign is
given for one line, the run of an edit that changes nothing: a failure it reports too is evidence of
nothing and is left out.

Four rows later stopped applying, because the Lean they edit had moved: `T1`, `T2` and `A4-of` of
the first campaign and `A-flowpaid-dropped` of the second. Their edits were rewritten to change the
same guards as they are stated now, and each was run again on 27 December 2026. Each fails every
declaration its recorded line names, and `A4-of` also fails
`Controls.commitment_and_attestation_steps_donate_nothing`. `T1` is now the same edit as
`D10-protection-dues-dropped` of the donation campaign. The tables and the recorded results are those
of the earlier runs; the tables print each of these four rows with its edit as the script makes it
now.

**A fault of the harness in the recorded runs.** A pass that replaced proofs by `sorry` ran past a
proof already replaced on its own line and into the declarations after it, among them the `Decidable`
instance of `DonationIs`. `Controls.refutation_donates_its_treasury_amount` then stalled even for an
edit that changed nothing, and the stall was written down as *evaluation false*. The theorem holds,
so on that edit the diagnostic was never a kill. It stands on the recorded lines of the fourth
campaign (17 of 17) and of the fifth (11 of 11), on those of `D7-donation-at-least` and
`D8-donation-at-most` in the third, and on the lines of the runs made for the whole address and for
the two requirements (15 of the 16 and 6 of the 12); on no line of the result files of the first two.
The tables leave it out, as they leave out whatever the unchanged edit of the fourth campaign reports. The harness now keeps a
replacement within its declaration, and where `signer_decide` stalls it asks `decide` alone instead
of recording the stall. Apart from those recorded lines, the runs of 27 December showed this: the
`nothing-changed` of the fourth campaign, built again, fails no declaration; the four rows above do
not report the theorem; `D7-donation-at-least` and `D8-donation-at-most`, built again, still fail it
by evaluation. On 27 December no other row was run again with the repaired harness. On 28 December, on
the merge with the main branch, the 38 rows whose edit or edited declaration had changed ran with it,
with the same classification. The recorded lines stay those of the earlier runs, so where a recorded
line counts that theorem or another stalled proof as evaluation false, that is the word of the earlier
harness.

**What counts as a kill.** A failing declaration stops the modules that import its module, and a
helper lemma whose proof breaks says nothing about the declarations that use it. So after a
failed build the harness records every failing declaration, replaces its proof by `sorry`, and
builds again until the stage builds; each failure is recorded with

* its **kind**: *evaluation false* (`decide` proved the proposition false: a concrete
  transaction or observation is judged the other way) or *proof break* (any other error: the
  proof no longer goes through, which alone says nothing of the statement), and
* its **role**: *states* (the declaration is, or its statement mentions, a definition the edit
  lies in), else *helper* (its name occurs in another declaration of the library), else *leaf*.

A stall of `signer_decide` (the message of its rewriting step, with nothing left to rewrite) is
neither: the proof is asked again with `decide`.

A mutant is **killed** when a leaf fails by evaluation (a named control or a refusal row judges a
transaction the other way) or a `*_iff` mirror theorem fails (an edit to a Bool mirror alone
makes its mirror theorem false). A mutant is **killed by the theorem that states the edited
guard only** when the only failures that are counted are those of declarations that state the edited
guard (the protection theorem of a step, the theorem proving a payer's accounting) and their proofs
no longer go through: that is a weaker kill (the proof reads the guard; no transaction is shown to
be judged the other way), and the table says so. A failure of a helper or of a leaf by proof
break is listed in the last column and is not counted. A mutant none of whose recorded failures
is a kill would be "not independently killed"; none is. An edit argued equivalent is listed as such, whatever its build did. A mutant is **survived** when the whole
library builds; each survivor is argued equivalent below.

Per mutant, the library is built in two stages. Stage B replaces the proofs of the `*_iff`
mirror theorems by `sorry` (the edit is made to a statement and its mirror together) and builds
`Signer.Protection`; stage A also replaces the `*_protection` theorems and builds `Controls`,
`Burn`, `GuardControls` and `PaymentControls`. Mirror mutants (`A4-*`) edit the Bool side only,
nothing is replaced, and the mirror theorem is what kills them.

**What was run.** Both campaigns were run on the tree that carries every control of
`GuardControls.lean` and `PaymentControls.lean` (`PaymentControls` proves that a payment is read
only when it carries no token and exactly the repayment datum of the input it
repays, and that a payer who is also a payee is paid by the step's own check, not by the
statement), on the tree of the commit `005c9dc1`; one control was added after
(`payers_change_naming_the_request_is_not_counted_at_the_refund_address`, a new theorem that
changes no existing declaration), and the one mutant it concerns (`N-paid-at-address`) was run
again on the tree with it.

The model then came to name the whole address of a payment, its stake part included (issue 805), and
the sixteen mutants whose text it changed were written again and run on that tree: `N7`, `N8`, `N11`,
`C6`, `C7`, `C8`, `N-refunds-payer-test`, `A4-nbp-refunds`, `P-repays-any`, `P-repays-or-none`,
`P-reject-tagged`, `P-token`, `N7-another-request`, `C-payment-another-checkpoint`,
`N-paid-per-request` and `N-paid-at-address`. All are killed, each by a control named in its row. Their
lines are `signer-mutants/results-whole-address.txt`. `P-stake` is retired with its guard: the
row that says so is written by hand, the generator prints none for it. The totals of the second campaign
on this page are those of its first run, with `P-stake` in them (108, 91 killed); the generator now
counts 107, 90 killed, 14 by the theorem that states the edited guard only and 3 survived. The files of
the first two campaigns are the runs of their own tree and are not edited.

Two acceptances then gained a requirement each: a booking refunds the signer (`BookingsRefundSigner`)
and a commitment names the signer who pays for it (`CommitmentNamesItsPayer`). The former acceptances
keep their text under the names `ApplicationPaymentsAccepted` and `CommitmentOpenPaymentsAccepted`. The
twelve mutants of those texts (`A1-`, `A2-`, `A3-`, `A4-application`, `A4-application-nothing`,
`A4-application-scripts` and the same six of `open`) apply there unchanged and were run again: the
outcomes are those of their rows, with the mirror theorem under its new name. Their lines are
`signer-mutants/results-two-requirements.txt`. They were run before the control `changeFirst` of
`CommitmentPayeeControls.lean` took the ledger's order of outputs. The mutants of the two
requirements are in `whole-address-mutants/`, with those of the addresses.

Each result line is the last run of its mutant recorded in these files, with the harness as it was
then; a mutant that had been run with an earlier version of it was run again. The runs of
27 December 2026 described under *Campaign results* are not among these lines.

### First campaign: one mutant per ledger row (89)

89 mutants: 79 killed, 8 killed by the theorem that states the edited guard only (`A2-application`,
`A3-application`, `A5`, `B3`, `P1`, `T1`, `T2`, `T3`), 1 survived (`A1-burn`), 1 equivalent edit whose
build broke without the statement changing (`A4-burn`).

| id | the edit | result | independent kill | other failures, not counted |
|---|---|---|---|---|
| N1 | `returnsTo payer x = true` → `True` (and its mirror) | killed | `Controls.payer_means_the_full_address` (control), `Controls.creation_index_is_binding` (control), `Controls.application_amounts_are_exact` (control), … |  |
| N2 | `x.address == payer` → `x.address.paymentCredential == payer.pay…` | killed | `Controls.payer_means_the_full_address` (control) |  |
| N3 | `index == at_ &&` → (nothing) | killed | `Controls.creation_index_is_binding` (control) |  |
| N4 | `index == at_` → `true` | killed | `Controls.booking_index_is_binding` (control) |  |
| N5 | `delivered i data x o` → `true` | killed | `Controls.fold_holding_is_delivered` (control) |  |
| N6 | `none` → `some x.lovelace` | killed | `Refusals.returnRegistration_diverted_refused` (refusal row), `Controls.payer_means_the_full_address` (control), `PaymentControls.tagged_output_elsewhere_is_refused` (control) |  |
| N7 | `&& paymentNaming i entry.1 x` → (nothing) | killed | `PaymentControls.refund_needs_its_request_tag` (control) |  |
| N8 | `i.addressOf entry.2.1 == x.address &&` → (nothing) | killed | `PaymentControls.tagged_output_elsewhere_is_refused` (control), `PaymentControls.refund_needs_its_request_tag` (control) |  |
| N9 | `paidNaming i o.outputs entry.2.1 entry.1 = owedNaming (requiredReturns…` → `owedNaming (requiredReturns i release o)…` (and its mirror) | killed | `Controls.return_refund_exactness` (control) |  |
| N10 | `=` → `≤` (and its mirror) | killed | `Controls.return_refund_exactness` (control), `PaymentControls.refund_is_counted_at_its_address` (control) |  |
| N11 | `owedToPayer i payer entry.2.1 = false` → `True` (and its mirror) | killed | `Controls.payer_is_not_owed_itself` (control), `PaymentControls.refund_to_the_payer_needs_the_tag` (control) |  |
| N12 | `placement i release genesis o index x a == some x.lovelace` → `(placement i release genesis o index x a…` | killed | `Controls.application_amounts_are_exact` (control) |  |
| N13 | `exactAssets x [(activeAsset i.hash i.code data.registry data.key, 1)]` → `true` | killed | `Controls.fold_holding_carries_only_its_own_token` (control) |  |
| N14 | `spentState release data.registry o` → `(spentState release data.registry o).map…` | killed | `Refusals.fold_diverted_refused` (refusal row), `Refusals.fold_foreignMint_refused` (refusal row), `Refusals.fold_foreignSpend_refused` (refusal row), … |  |
| N15 | `index == at_ &&` → (nothing) | killed | `Controls.registry_outputs_have_no_stake_credential_and_termination_is_placed` (control) |  |
| N16 | `genesis.record` → `(genesis.record + 1)` | killed | `Refusals.createConfiguration_diverted_refused` (refusal row), `Refusals.createConfiguration_foreignMint_refused` (refusal row), `Refusals.createConfiguration_foreignSpend_refused` (refusal row), … |  |
| N17 | `x.stakingCredential == none &&` → (nothing) | killed | `Controls.registry_outputs_have_no_stake_credential_and_termination_is_placed` (control) |  |
| N18 | `(match x.datum with \| .root _ => true \| _ => false)` → `true` | killed | `Controls.registry_outputs_are_exact` (control) |  |
| N19 | `&& quantity x registry == 1` → (nothing) | killed | `Controls.registry_state_is_selected_by_credential_and_token` (control) |  |
| N20 | `rp` → `CardanoKeri.Registry.Examples.p` | killed | `Controls.checkpoint_amounts_are_the_releases_own` (control) |  |
| C1 | `(o.outputs.filter (successor i release token aid old state)).length ≤ …` → `True` (and its mirror) | killed | `Controls.checkpoint_successor_and_flow_are_exact` (control) |  |
| C2 | `x.address == old.address &&` → (nothing) | killed | `Controls.checkpoint_successor_and_payment_are_exact` (control) |  |
| C3 | `exactAssets x [(token, 1)]` → `true` | killed | `Controls.checkpoint_successor_and_payment_are_exact` (control) |  |
| C4 | `checkpointDatum i x == some ⟨aid, state.datumFacts⟩` → `true` | killed | `Controls.checkpoint_successor_and_payment_are_exact` (control) |  |
| C5 | `rest.erase (` → `rest.filter (fun r => r !=` | killed | `Controls.checkpoint_successor_and_flow_are_exact` (control) |  |
| C6 | `(i.ledgerBytes x.address).map fun address => (address` → `some (x.credential` | killed | `Controls.refund_is_read_in_the_flow_form` (control), `PaymentControls.payment_needs_its_checkpoint_tag` (control), `PaymentControls.checkpoint_payment_without_its_tag_is_refused` (control) |  |
| C7 | `paymentNaming i ref x` → `true` | killed | `Controls.checkpoint_successor_and_payment_are_exact` (control), `PaymentControls.payment_needs_its_checkpoint_tag` (control), `PaymentControls.checkpoint_payment_without_its_tag_is_refused` (control), … |  |
| C8 | `x.lovelace` → `0` (and its mirror) | killed | `Controls.checkpoint_successor_and_flow_are_exact` (control), `PaymentControls.tagged_payment_is_a_payment` (control) | `Composition.flowPayments_owe_what_the_flow_owes` (proof-break, helper) |
| C9 | `unaccounted i release token aid payer old flow state o = []` → `True` (and its mirror) | killed | `Controls.checkpoint_successor_and_payment_are_exact` (control), `Controls.refund_is_read_in_the_flow_form` (control), `Controls.checkpoint_successor_value_is_exact` (control), … |  |
| C10 | `x.lovelace == state.heldValue (i.economicsOf release).checkpoint (i.ec…` → `true` | killed | `Controls.checkpoint_successor_value_is_exact` (control), `Controls.checkpoint_amounts_are_the_releases_own` (control) |  |
| S1 | `(∀ entry ∈ o.assets.mint, entry.1.policy ∈ d.policies)` → `True` (and its mirror) | killed | `Controls.each_script_leg_refuses_alone` (control), `Controls.burn_mint_leg_is_redundant` (control) |  |
| S2 | `(∀ run ∈ o.assets.invoked, run ∈ d.policies)` → `True` (and its mirror) | killed | `Controls.each_script_leg_refuses_alone` (control) |  |
| S3 | `(∀ x ∈ o.inputs, script x.credential = true → x.credential ∈ d.address…` → `True` (and its mirror) | killed | `Controls.each_script_leg_refuses_alone` (control) |  |
| S4 | `script x.credential = true` → `True` (and its mirror) | killed | `Refusals.createConfiguration_diverted_refused` (refusal row), `Refusals.createConfiguration_foreignMint_refused` (refusal row), `Refusals.createConfiguration_foreignSpend_refused` (refusal row), … |  |
| S5 | `d.addresses` → `d.policies` (and its mirror) | killed | `Refusals.fold_diverted_refused` (refusal row), `Refusals.fold_foreignMint_refused` (refusal row), `Refusals.fold_foreignSpend_refused` (refusal row), … |  |
| A1-application | `accepted i env rp cp release o = true` → `True` (and its mirror) | killed | `Controls.signer_needs_the_step` (control), `PaymentControls.refund_to_the_payer_needs_the_tag` (control) |  |
| A1-open | `commitmentOpenAccepts t seed o = true` → `True` (and its mirror) | killed | `Controls.each_family_needs_its_step` (control) |  |
| A1-reveal | `commitmentRevealAccepts t own index o = true` → `True` (and its mirror) | killed | `Controls.each_family_needs_its_step` (control) |  |
| A1-sweep | `commitmentSweepAccepts t own index payer.paymentCredential o = true` → `True` (and its mirror) | killed | `Controls.each_family_needs_its_step` (control) |  |
| A1-mint | `attestationMintAccepts t o = true` → `True` (and its mirror) | killed | `Controls.each_family_needs_its_step` (control) |  |
| A1-burn | `attestationBurnAccepts t o = true` → `True` (and its mirror) | survived | | |
| A2-application | `NothingButPayments i release genesis payer o` → `True` (and its mirror) | killed by the theorem that states the edited guard only | `Protection.application_protection` (states the edited guard; its proof no longer goes through), `Refusals.stray_refused` (states the edited guard; its proof no longer goes through) |  |
| A3-application | `OnlyDeploymentScripts d script o` → `True` (and its mirror) | killed by the theorem that states the edited guard only | `Protection.application_protection` (states the edited guard; its proof no longer goes through), `Refusals.scripts_refused_of` (states the edited guard; its proof no longer goes through) |  |
| A5 | `SpendAccepted i rp p env token aid tx s old out action now flow state` → `True` | killed by the theorem that states the edited guard only | `Controls.signer_needs_the_checkpoint_step` (states the edited guard; its proof no longer goes through), `CheckpointRefusals.payment_row` (states the edited guard; its proof no longer goes through), `CheckpointRefusals.script_row` (states the edited guard; its proof no longer goes through), … |  |
| O1 | `o.inputs.any (·.reference == seed) &&` → (nothing) | killed | `Controls.opening_guards_each_refuse` (control) |  |
| O2 | `d.marker == t.markerOf seed &&` → (nothing) | killed | `Controls.opening_guards_each_refuse` (control) |  |
| O3 | `nonEmpty o &&` → (nothing) | killed | `Controls.opening_guards_each_refuse` (control) |  |
| O4 | `d.commitUpper == o.interval.upper &&` → (nothing) | killed | `Controls.opening_guards_each_refuse` (control) |  |
| O5 | `mintUnder o t.policy == [(d.marker, 1)]` → `(mintUnder o t.policy).contains (d.marke…` | killed | `Controls.opening_guards_each_refuse` (control) |  |
| O6 | `[out]` → `out :: _` | killed | `Controls.opening_guards_each_refuse` (control) |  |
| O7 | `&& out.lovelace == t.deposit` → (nothing) | killed | `Controls.opening_guards_each_refuse` (control) |  |
| O9 | `x.stakingCredential == none &&` → (nothing) | killed | `Controls.opening_stake_credential_is_the_signers` (control) |  |
| R1 | `d.eligibleAfter ≤ o.interval.lower &&` → (nothing) | killed | `Controls.reveal_guards_each_refuse` (control) |  |
| R2 | `o.interval.upper ≤ d.expiresAt + 1 &&` → (nothing) | killed | `Controls.reveal_guards_each_refuse` (control) |  |
| R3 | `nonEmpty o &&` → (nothing) | killed | `Controls.reveal_guards_each_refuse` (control) |  |
| R4 | `mintUnder o t.policy == [(d.marker, -1)]` → `(mintUnder o t.policy).contains (d.marke…` | killed | `Controls.reveal_and_sweep_guards_each_refuse_alone` (control) |  |
| R5 | `o.outputs.all (fun x => (x.assets.filter fun a => a.1.policy == t.poli…` → `true` | killed | `Controls.reveal_guards_each_refuse` (control) |  |
| R6 | `&& x.lovelace == t.deposit` → (nothing) | killed | `Controls.reveal_guards_each_refuse` (control), `Controls.reveal_and_sweep_guards_each_refuse_alone` (control) |  |
| R7 | `input.lovelace == t.deposit &&` → (nothing) | killed | `Controls.reveal_guards_each_refuse` (control) |  |
| R8 | `index` → `0` | killed | `Controls.reveal_guards_each_refuse` (control) |  |
| R9 | `·.reference == own` → `fun _ => true` | killed | `Controls.reveal_guards_each_refuse` (control) |  |
| W1 | `<` → `≤` | killed | `Controls.sweep_guards_each_refuse` (control) |  |
| W2 | `(mintUnder o d.checkpointPolicy).isEmpty` → `true` | killed | `Controls.sweep_guards_each_refuse` (control) |  |
| W3 | `recipient` → `d.payee` | killed | `Controls.sweep_guards_each_refuse` (control) |  |
| W4 | `mintUnder o t.policy == [(d.marker, -1)]` → `(mintUnder o t.policy).contains (d.marke…` | killed | `Controls.reveal_and_sweep_guards_each_refuse_alone` (control) |  |
| W5 | `o.outputs.all (fun x => (x.assets.filter fun a => a.1.policy == t.poli…` → `true` | killed | `Controls.reveal_and_sweep_guards_each_refuse_alone` (control) |  |
| W6 | `x.assets == [] &&` → (nothing) | killed | `Controls.reveal_and_sweep_guards_each_refuse_alone` (control) |  |
| W7 | `input.lovelace == t.deposit &&` → (nothing) | killed | `Controls.sweep_deposit_reference_and_index_each_refuse` (control) |  |
| W8 | `index` → `0` | killed | `Controls.sweep_deposit_reference_and_index_each_refuse` (control) |  |
| M1 | `false` → `true` | killed | `Controls.attestation_guards_each_refuse` (control) |  |
| M2 | `mintUnder o t.policy == [(name, 1)` → `(mintUnder o t.policy).map (·.2) == [1` | killed | `Controls.attestation_guards_each_refuse` (control) |  |
| M3 | `mintUnder o t.policy == [(name, 1)` → `(mintUnder o t.policy).map (·.1) == [nam…` | killed | `Controls.attestation_guards_each_refuse` (control), `Controls.each_family_needs_its_step` (control) |  |
| B1 | `<` → `≠` | killed | `Controls.attestation_guards_each_refuse` (control) |  |
| B2 | `!entries.isEmpty &&` → (nothing) | killed | `Controls.attestation_guards_each_refuse` (control) |  |
| B3 | `BurnsOnlyChosen t chosen o` → `True` (and its mirror) | killed by the theorem that states the edited guard only | `Protection.attestationBurn_protection` (states the edited guard; its proof no longer goes through) | `ShapeRefusals.attestationBurn_another_refused` (proof-break, leaf), `ShapeRefusals.attestationBurn_both_refused` (proof-break, leaf) |
| P1 | `false` → `true` | killed by the theorem that states the edited guard only | `Protection.attestationMint_protection` (states the edited guard; its proof no longer goes through), `Protection.attestationBurn_protection` (states the edited guard; its proof no longer goes through) | `ShapeRefusals.attestationMint_diverted_refused` (proof-break, leaf), `ShapeRefusals.attestationBurn_diverted_refused` (proof-break, leaf) |
| P2 | `x.credential == pkh && x.stakingCredential == none && x.assets == [] &…` → `x.assets == []` | killed | `Controls.reveal_guards_each_refuse` (control), `Controls.sweep_guards_each_refuse` (control), `Controls.reveal_and_sweep_guards_each_refuse_alone` (control) |  |
| T1 | `+ dues` → (nothing) | killed by the theorem that states the edited guard only | `Protection.payerKeepsTheRest_of_balanced` (states the edited guard; its proof no longer goes through) |  |
| T3 | `+ SingularApplicationHeld.Assets.mintQty o.assets asset` → (nothing) | killed by the theorem that states the edited guard only | `Protection.payerKeepsTheRest_of_balanced` (states the edited guard; its proof no longer goes through) |  |
| T2 | `balancedB o fee = true` → `True` | killed by the theorem that states the edited guard only | `Protection.payerKeepsTheRest_of_balanced` (states the edited guard; its proof no longer goes through) | `Protection.application_protection` (proof-break, leaf), `Protection.checkpoint_protection` (proof-break, leaf), … |
| A4-nothingButPaymentsB | `isRefund i release o x` → `false` | killed | `Statements.nothingButPaymentsB_iff` (mirror theorem), `Refusals.returnRegistration_diverted_refused` (refusal row), `Refusals.returnRegistration_foreignMint_refused` (refusal row), … |  |
| A4-checkpoint | `(unaccounted i release token aid payer old flow state o).isEmpty` → `true` | killed | `Statements.checkpointNothingButPaymentsB_iff` (mirror theorem), `Controls.checkpoint_successor_and_payment_are_exact` (control), `Controls.refund_is_read_in_the_flow_form` (control), … |  |
| A4-scripts | `(o.assets.invoked.all fun run => d.policies.contains run)` → `true` | killed | `Statements.onlyDeploymentScriptsB_iff` (mirror theorem), `Controls.each_script_leg_refuses_alone` (control) |  |
| A4-of | `\|\| placed x` → (nothing) | killed | `Shapes.nothingButPaymentsOfB_iff` (mirror theorem), `ShapeRefusals.opening_diverted_refused` (refusal row), `ShapeRefusals.opening_foreignMint_refused` (refusal row), … |  |
| A4-burns | `o.assets.mint == [(⟨t.policy, chosen⟩, -1)]` → `o.assets.mint.length == 1` | killed | `Shapes.burnsOnlyChosenB_iff` (mirror theorem) |  |
| A4-application | `accepted i env rp cp release o` → `true` | killed | `Acceptance.applicationPaymentsAcceptedB_iff` (mirror theorem), `Controls.signer_needs_the_step` (control), `PaymentControls.refund_to_the_payer_needs_the_tag` (control) |  |
| A4-open | `commitmentOpenAccepts t seed o` → `true` | killed | `Acceptance.commitmentOpenPaymentsAcceptedB_iff` (mirror theorem), `Controls.each_family_needs_its_step` (control) |  |
| A4-burn | `attestationBurnAccepts t o` → `true` | equivalent edit; only the build broke | | Acceptance.attestationBurnSignerAcceptsB_iff  |
| A4-balance | `.all` → `.any` | killed | `Protection.tokensBalancedB_iff` (mirror theorem) |  |


### Reading the first campaign

* **Survived: `A1-burn`.** Dropping the validator's own acceptance from the burn's signer
  acceptance changes nothing, because `BurnsOnlyChosen` (the whole mint is one negative entry)
  implies it (`burns_only_chosen_implies_the_validator`). This is the equivalent mutant the
  ledger row A1 already records; the conjunct stays as the transcription of the validator.
* **Equivalent, though its build broke: `A4-burn`.** The edit replaces `attestationBurnAccepts t o`
  by `true` on the Bool side only, and keeps `burnsOnlyChosenB t chosen o`. When that conjunct is
  false both versions reject; when it is true, `BurnsOnlyChosen` (`Shapes.lean`, `BurnsOnlyChosen`)
  and `burns_only_chosen_implies_the_validator` (`Controls.lean`) give
  `attestationBurnAccepts t o = true`. Either way the edited Bool equals the original, the `Prop`
  is untouched, and `attestationBurnSignerAcceptsB_iff` still holds; only its `simp` proof, which
  lacks that implication, no longer builds. The failure is recorded in the table and is not a kill:
  it is the same implication as for `A1-burn`.
* **Killed by the theorem that states the edited guard only.** `A2-application`, `A3-application`,
  `B3`, `P1` and the eleven like them of the second campaign (`A2-*` and `A3-*` of the commitment, attestation and checkpoint steps) edit a conjunct of a step's
  protection statement (or the `placesNothing` definition it states): the protection theorem
  stops building, and the refusal rows of that step, which are existential witnesses proved by
  construction, stop building too; no `decide` judgment is available for them, so no
  evaluation-false failure exists and none is claimed. `T1`, `T2`, `T3` edit the definitions of
  the payer's accounting or the balance premise: the theorem that proves them
  (`payerKeepsTheRest_of_balanced`) no longer builds. `A5` replaces the checkpoint's spend
  premises by `True`: the control `signer_needs_the_checkpoint_step` no longer builds (its last
  component projects the dropped premise out of the signer's acceptance), and by derivation it is
  false under the edit: the transaction it names is refused by the step, satisfies the other two
  conjuncts of the acceptance, which are components of the same statement, and so would be
  accepted. A concrete control that judges these guards on a transaction is not in the library;
  that limit is stated in the decision record.
* **`O8`** (the commitment's datum decode) is mutated in the second campaign (`O8-decode`, the
  branch that accepts an opening whose datum does not decode) and killed by
  `opening_guards_each_refuse`.
* **`A6`** has no mutant: the rows quantify over nothing but the worlds the ledger fixes.
* **`T2`** drops the balance premise of the protection theorems; the proof of
  `payerKeepsTheRest_of_balanced`, which reads the premise, no longer builds. That shows the proof
  uses the premise; the statement's need for it is argued by the arithmetic (the payer's money is
  the inputs less everything else only when the ledger balances), not shown by a counterexample.
* **`N20`** replaces, in `releaseTerms`, the registry terms of the release by the example's
  (`CardanoKeri.Registry.Examples.p`); `checkpoint_amounts_are_the_releases_own` kills it (a release
  with `Mc = 3`: the successor 15 with change 8 is accepted, the example's 16 refused). An earlier
  attempt named a module the statements do not import, failed to parse, and is not counted.
* **`S1`** (the mint leg of the deployment's scripts) is killed by
  `Controls.each_script_leg_refuses_alone` and `Controls.burn_mint_leg_is_redundant`; **`C7`** (a
  checkpoint's successor and payment) by `Controls.checkpoint_successor_and_payment_are_exact`.
  Earlier runs attributed them to the helper lemmas `Refusals.foreignMint_violates` and
  `CheckpointRefusals.stray_is_a_payment` through which the rows go; a helper that breaks says
  nothing of its users, so the isolation above was added and these two were run again.
* **Isolation incomplete.** In `S4`, `S5` and `A4-of` of this campaign and `C-flow-refund`,
  `C-payer-excluded`, `C-successor-excluded`, `O-script-outputs`, `O-mint-policy` of the next,
  the stage stopped early because a failing declaration was a definition whose proof cannot be
  replaced by `sorry` (the rows `rotateKeep_*`, `convict_*`, `opening_*` and the like). Each of
  these has its independent kill, recorded before the stage stopped; only the later controls are
  not reached.

## Second campaign: one mutant per independent guard

The first campaign's rows grouped guards that a statement or a shape joins by `&&` or `∨`; a row
killed by a theorem that fails when any of its guards goes says nothing about the others. The
second campaign has one mutant for each guard, taken one at a time, over the declarations of
`Statements.lean`, `Shapes.lean`, `Acceptance.lean` and `Protection.lean`: the registry outputs
and the selected state input, each placement, the checkpoint flow, the second conjunct of the
application statement, each conjunct of the commitment shapes (opening, reveal, sweep, attestation
mint and burn), the acceptance conjunctions one family at a time, a Bool-only edit of each
mirror, each field of a payment (`P-repays-any`, `P-repays-or-none`, `P-reject-tagged`, `P-token`,
`P-stake`), a payment that names another request or another checkpoint (`N7-another-request`,
`C-payment-another-checkpoint`), the per-request totals (`N-owed-per-request`,
`N-paid-per-request`, `N-paid-at-address`), the suspended machine's payment list (`S-stake-dropped`,
`S-base-dropped`) and the acceptance's payment premise (`A-flowpaid-dropped`). 108 mutants. The
mutants are `signer-mutants/mutants2.sh`; the edit column is that file's edit without its
unchanged context.

The campaign first left 13 guards alive. Each got a transaction only it refuses (or the argument
for its equivalence); the controls are `Signer/GuardControls.lean`. A later reading found that
the datum and the stake credential of a bare payment had no control of their own; the controls of the payment, as the signer now reads it, are in
`Signer/PaymentControls.lean`. The whole campaign was run again on the tree with them, which is the
table: 108 mutants, 91 killed, 14 killed by the theorem that states the edited guard only, 3
survived.

| id | the edit | result | independent kill | other failures, not counted |
|---|---|---|---|---|
| N19-credential | `x.credential == release.statePolicy &&` → (nothing) | killed | `Controls.registry_state_is_selected_by_credential_and_token` (control) |  |
| N17-state-stake | `x.stakingCredential == none &&` → (nothing) | killed | `Controls.registry_outputs_have_no_stake_credential_and_termination_is_placed` (control) |  |
| N18-state-credential | `x.credential == release.statePolicy && x.stakingCredential` → `x.stakingCredential` | killed | `Controls.registry_outputs_are_exact` (control) |  |
| N18-state-assets | `exactAssets x [(registry, 1)] &&` → (nothing) | killed | `Controls.registry_state_holds_only_the_registry_token` (control) |  |
| N18-state-datum | `(match x.datum with \| .root _ => true \| _ => false)` → `true` | killed | `Controls.registry_outputs_are_exact` (control) |  |
| N17-locator-stake | `x.stakingCredential == none &&` → (nothing) | killed | `Controls.registry_outputs_have_no_stake_credential_and_termination_is_placed` (control) |  |
| N18-locator-credential | `x.credential == release.statePolicy && x.stakingCredential` → `x.stakingCredential` | killed | `Controls.registry_outputs_are_exact` (control) |  |
| N18-locator-assets | `exactAssets x [(locatorAsset i.hash i.code registry, 1)]` → `true` | killed | `Controls.registry_outputs_are_exact` (control) |  |
| N18-locator-datum | `x.datum == .locator seed release.applicationPolicy` → `true` | killed | `Controls.registry_outputs_are_exact` (control) |  |
| N3-shape | `configurationShape i release registry x` → `true` | killed | `GuardControls.creation_record_shape_is_binding` (control) |  |
| N16-state-amount | `genesis.state` → `(genesis.state + 1)` | killed | `Refusals.createConfiguration_diverted_refused` (refusal row), `Refusals.createConfiguration_foreignMint_refused` (refusal row), `Refusals.createConfiguration_foreignSpend_refused` (refusal row), … |  |
| N16-locator-amount | `genesis.locator` → `(genesis.locator + 1)` | killed | `Refusals.createConfiguration_diverted_refused` (refusal row), `Refusals.createConfiguration_foreignMint_refused` (refusal row), `Refusals.createConfiguration_foreignSpend_refused` (refusal row), … |  |
| N16-state-branch | `registryState release registry x` → `false` | killed | `Refusals.createConfiguration_diverted_refused` (refusal row), `Refusals.createConfiguration_foreignMint_refused` (refusal row), `Refusals.createConfiguration_foreignSpend_refused` (refusal row), … |  |
| N16-locator-branch | `registryLocator i release registry seed x` → `false` | killed | `Refusals.createConfiguration_diverted_refused` (refusal row), `Refusals.createConfiguration_foreignMint_refused` (refusal row), `Refusals.createConfiguration_foreignSpend_refused` (refusal row), … |  |
| N4-shape | `registrationShape .none i.hash i.code release x data` → `true` | killed | `GuardControls.booking_request_shape_is_binding` (control) |  |
| N12-booking-amount | `requestLovelace c.parameters data` → `(requestLovelace c.parameters data + 1)` | killed | `Refusals.bookRegistration_diverted_refused` (refusal row), `Refusals.bookRegistration_foreignMint_refused` (refusal row), `Refusals.bookRegistration_foreignSpend_refused` (refusal row), … |  |
| N5-index | `index == holding &&` → (nothing) | killed | `GuardControls.fold_holding_index_is_binding` (control) |  |
| N13-amount | `data.deposit` → `(data.deposit + 1)` | killed | `Refusals.fold_diverted_refused` (refusal row), `Refusals.fold_foreignMint_refused` (refusal row), `Refusals.fold_foreignSpend_refused` (refusal row), … |  |
| N14-state-branch | `registryState release data.registry x` → `false` | killed | `Refusals.fold_diverted_refused` (refusal row), `Refusals.fold_foreignMint_refused` (refusal row), `Refusals.fold_foreignSpend_refused` (refusal row), … |  |
| N14-fold-termination-branch | `registryState release registry x` → `false` | killed | `Refusals.terminatingFold_diverted_refused` (refusal row), `Refusals.terminatingFold_foreignMint_refused` (refusal row), `Refusals.terminatingFold_foreignSpend_refused` (refusal row), … |  |
| N14-fold-termination-amount | `spentState release registry o` → `(spentState release registry o).map (· +…` | killed | `Refusals.terminatingFold_diverted_refused` (refusal row), `Refusals.terminatingFold_foreignMint_refused` (refusal row), `Refusals.terminatingFold_foreignSpend_refused` (refusal row), … |  |
| N15-shape | `terminationShape .none i.hash i.code release x registry key` → `true` | killed | `GuardControls.termination_request_shape_is_binding` (control) |  |
| N15-amount | `terminationLovelace (i.economicsOf release).registry c.parameters` → `(terminationLovelace (i.economicsOf rele…` | killed | `Refusals.bookTermination_diverted_refused` (refusal row), `Refusals.bookTermination_foreignMint_refused` (refusal row), `Refusals.bookTermination_foreignSpend_refused` (refusal row), … |  |
| C-flow-convictor | `, flow.convictor` → (nothing) | killed | `GuardControls.convictor_is_paid_what_the_flow_owes` (control), `PaymentControls.conviction_refund_to_the_payer_needs_the_tag` (control) | `Composition.flowPayments_owe_what_the_flow_owes` (proof-break, helper) |
| C-flow-hunter | `flow.hunter, flow.convictor` → `flow.convictor` | killed | `Controls.checkpoint_successor_and_flow_are_exact` (control), `PaymentControls.tagged_payment_is_a_payment` (control) | `Composition.flowPayments_owe_what_the_flow_owes` (proof-break, helper) |
| C-flow-refund | `flow.refund, flow.hunter` → `flow.hunter` | killed | `CheckpointRefusals.convict_diverted_refused` (refusal row), `CheckpointRefusals.convict_foreignMint_refused` (refusal row), `CheckpointRefusals.convict_foreignSpend_refused` (refusal row), … | `Composition.flowPayments_owe_what_the_flow_owes` (proof-break, helper) |
| C-payer-excluded | `returnsTo payer x && !` → (nothing) | killed | `CheckpointRefusals.rotateKeep_diverted_refused` (refusal row), `CheckpointRefusals.rotateKeep_foreignMint_refused` (refusal row), `CheckpointRefusals.rotateKeep_foreignSpend_refused` (refusal row), … |  |
| C-successor-excluded | `&& !isSuccessor x` → (nothing) | killed | `CheckpointRefusals.rotateKeep_diverted_refused` (refusal row), `CheckpointRefusals.rotateKeep_foreignMint_refused` (refusal row), `CheckpointRefusals.rotateKeep_foreignSpend_refused` (refusal row), … |  |
| N-refunds-payer-test | `owedToPayer i payer entry.2.1` → `false` | killed | `Controls.payer_is_not_owed_itself` (control), `PaymentControls.refund_to_the_payer_needs_the_tag` (control) |  |
| O8-decode | `false` → `true` | killed | `Controls.opening_guards_each_refuse` (control) |  |
| O6-other | `false` → `true` | killed | `Controls.opening_guards_each_refuse` (control) |  |
| O7-assets | `exactAssets out [(⟨t.policy, d.marker⟩, 1)] &&` → (nothing) | killed | `Controls.opening_guards_each_refuse` (control) |  |
| O-script-outputs | `x.credential == policy` → `true` | killed | `ShapeRefusals.opening_diverted_refused` (refusal row), `ShapeRefusals.opening_foreignMint_refused` (refusal row), `ShapeRefusals.opening_foreignSpend_refused` (refusal row), … |  |
| O-mint-policy | `entry.1.policy == policy` → `true` | killed | `ShapeRefusals.opening_foreignMint_refused` (refusal row), `ShapeRefusals.reveal_foreignMint_refused` (refusal row), `ShapeRefusals.sweep_diverted_refused` (refusal row), … |  |
| O3-nonEmpty-lower | `<` → `≤` | killed | `Controls.opening_guards_each_refuse` (control), `Controls.reveal_guards_each_refuse` (control), `Controls.sweep_guards_each_refuse` (control) |  |
| O-placed-credential | `x.credential == t.policy && x.stakingCredential` → `x.stakingCredential` | killed | `GuardControls.opening_commitment_credential_is_binding` (control) |  |
| O-placed-assets | `exactAssets x [(⟨t.policy, d.marker⟩, 1)] &&` → (nothing) | survived | | |
| O-placed-lovelace | `x.lovelace == t.deposit &&` → (nothing) | survived | | |
| O-placed-decode | `t.decode x.datum == some d` → `true` | survived | | |
| R6-credential | `x.credential == pkh && x.stakingCredential` → `x.stakingCredential` | killed | `Controls.reveal_guards_each_refuse` (control), `Controls.sweep_guards_each_refuse` (control) |  |
| R6-stake | `x.stakingCredential == none && x.assets` → `x.assets` | killed | `Controls.reveal_guards_each_refuse` (control) |  |
| R6-assets | `x.assets == [] &&` → (nothing) | killed | `Controls.reveal_and_sweep_guards_each_refuse_alone` (control) |  |
| R6-datum | `x.datum == .empty && x.lovelace` → `x.lovelace` | killed | `Controls.reveal_guards_each_refuse` (control), `Controls.reveal_and_sweep_guards_each_refuse_alone` (control) |  |
| R6-lovelace | `&& x.lovelace == t.deposit` → (nothing) | killed | `Controls.reveal_guards_each_refuse` (control), `Controls.reveal_and_sweep_guards_each_refuse_alone` (control) |  |
| R-credential | `input.credential == t.policy &&` → (nothing) | killed | `GuardControls.reveal_spends_the_program_output` (control) |  |
| R7-assets | `exactAssets input [(⟨t.policy, d.marker⟩, 1)] &&` → (nothing) | killed | `Controls.reveal_and_sweep_guards_each_refuse_alone` (control) |  |
| R-mint-dropped | `mintUnder o t.policy == [(d.marker, -1)] &&` → (nothing) | killed | `Controls.reveal_guards_each_refuse` (control), `Controls.reveal_and_sweep_guards_each_refuse_alone` (control), `Controls.each_family_needs_its_step` (control) |  |
| R-payout-missing | `false` → `true` | killed | `Controls.reveal_guards_each_refuse` (control) |  |
| R-decode | `false` → `true` | killed | `GuardControls.reveal_reads_the_commitment_datum` (control) |  |
| R-input-missing | `false` → `true` | killed | `Controls.reveal_guards_each_refuse` (control) |  |
| W-credential | `input.credential == t.policy &&` → (nothing) | killed | `GuardControls.sweep_spends_the_program_output` (control) |  |
| W7-assets | `exactAssets input [(⟨t.policy, d.marker⟩, 1)] &&` → (nothing) | killed | `Controls.reveal_and_sweep_guards_each_refuse_alone` (control) |  |
| W-nonEmpty | `nonEmpty o &&` → (nothing) | killed | `Controls.sweep_guards_each_refuse` (control) |  |
| W-mint-dropped | `mintUnder o t.policy == [(d.marker, -1)] &&` → (nothing) | killed | `Controls.reveal_and_sweep_guards_each_refuse_alone` (control), `Controls.each_family_needs_its_step` (control) |  |
| W-payout-missing | `false` → `true` | killed | `Controls.sweep_deposit_reference_and_index_each_refuse` (control) |  |
| W-decode | `false` → `true` | killed | `GuardControls.sweep_reads_the_commitment_datum` (control) |  |
| W-input-missing | `false` → `true` | killed | `Controls.sweep_deposit_reference_and_index_each_refuse` (control) |  |
| W-index-reveal-reference | `·.reference == own` → `fun _ => true` | killed | `Controls.sweep_deposit_reference_and_index_each_refuse` (control) |  |
| M-quantity-sign | `mintUnder o t.policy == [(name, 1)]` → `(mintUnder o t.policy).map (·.1) == [nam…` | killed | `Controls.attestation_guards_each_refuse` (control), `Controls.each_family_needs_its_step` (control) |  |
| A2-open | `$OPEN_N` → `True ∧ OnlyDeploymentScripts d script o` | killed | `Controls.opening_stake_credential_is_the_signers` (control), `Controls.commitment_and_attestation_steps_donate_nothing` (control), `GuardControls.opening_commitment_credential_is_binding` (control) |  |
| A3-open | `$OPEN_N` → `NothingButPaymentsOf (fun x => match t.d…` | killed by the theorem that states the edited guard only | `Protection.commitmentOpen_protection` (states the edited guard; its proof no longer goes through), `ShapeRefusals.opening_foreignMint_refused` (states the edited guard; its proof no longer goes through), `ShapeRefusals.opening_foreignSpend_refused` (states the edited guard; its proof no longer goes through), … |  |
| A2-reveal | `$RV_P` → `commitmentRevealAccepts t own index o = …` | killed by the theorem that states the edited guard only | `Protection.commitmentReveal_protection` (states the edited guard; its proof no longer goes through) | `ShapeRefusals.reveal_diverted_refused` (proof-break, leaf) |
| A3-reveal | `$RV_P` → `commitmentRevealAccepts t own index o = …` | killed by the theorem that states the edited guard only | `Protection.commitmentReveal_protection` (states the edited guard; its proof no longer goes through) | `ShapeRefusals.reveal_foreignMint_refused` (proof-break, leaf), `ShapeRefusals.reveal_foreignSpend_refused` (proof-break, leaf), … |
| A2-sweep | `$SW_P` → `commitmentSweepAccepts t own index payer…` | killed by the theorem that states the edited guard only | `Protection.commitmentSweep_protection` (states the edited guard; its proof no longer goes through) | `ShapeRefusals.sweep_diverted_refused` (proof-break, leaf) |
| A3-sweep | `$SW_P` → `commitmentSweepAccepts t own index payer…` | killed by the theorem that states the edited guard only | `Protection.commitmentSweep_protection` (states the edited guard; its proof no longer goes through) | `ShapeRefusals.sweep_foreignMint_refused` (proof-break, leaf), `ShapeRefusals.sweep_foreignSpend_refused` (proof-break, leaf), … |
| A2-mint | `$MT_P` → `attestationMintAccepts t o = true ∧ True…` | killed by the theorem that states the edited guard only | `Protection.attestationMint_protection` (states the edited guard; its proof no longer goes through) | `ShapeRefusals.attestationMint_diverted_refused` (proof-break, leaf) |
| A3-mint | `$MT_P` → `attestationMintAccepts t o = true ∧ Noth…` | killed by the theorem that states the edited guard only | `Protection.attestationMint_protection` (states the edited guard; its proof no longer goes through) | `ShapeRefusals.attestationMint_foreignMint_refused` (proof-break, leaf), `ShapeRefusals.attestationMint_foreignSpend_refused` (proof-break, leaf), … |
| A2-burn | `NothingButPaymentsOf placesNothing payer o` → `True` | killed by the theorem that states the edited guard only | `Protection.attestationBurn_protection` (states the edited guard; its proof no longer goes through) | `ShapeRefusals.attestationBurn_diverted_refused` (proof-break, leaf) |
| A3-burn | `OnlyDeploymentScripts d script o` → `True` | killed by the theorem that states the edited guard only | `Protection.attestationBurn_protection` (states the edited guard; its proof no longer goes through) | `ShapeRefusals.attestationBurn_foreignMint_refused` (proof-break, leaf), `ShapeRefusals.attestationBurn_foreignSpend_refused` (proof-break, leaf), … |
| A2-checkpoint | `$CP` → `True ∧ OnlyDeploymentScripts d script tx…` | killed by the theorem that states the edited guard only | `Protection.checkpoint_protection` (states the edited guard; its proof no longer goes through), `CheckpointRefusals.payment_row` (states the edited guard; its proof no longer goes through), `CheckpointRefusals.script_row` (states the edited guard; its proof no longer goes through) |  |
| A3-checkpoint | `$CP` → `CheckpointNothingButPayments (releaseTer…` | killed by the theorem that states the edited guard only | `Protection.checkpoint_protection` (states the edited guard; its proof no longer goes through), `CheckpointRefusals.payment_row` (states the edited guard; its proof no longer goes through), `CheckpointRefusals.script_row` (states the edited guard; its proof no longer goes through) |  |
| A4-nbp-outputs | `` → `true \|\|` | killed | `Statements.nothingButPaymentsB_iff` (mirror theorem), `Controls.payer_means_the_full_address` (control), `Controls.creation_index_is_binding` (control), … |  |
| A4-nbp-returns | `returnsTo payer x` → `false` | killed | `Statements.nothingButPaymentsB_iff` (mirror theorem), `Refusals.createConfiguration_diverted_refused` (refusal row), `Refusals.createConfiguration_foreignMint_refused` (refusal row), … |  |
| A4-nbp-placed | `o.actions.any (places i release genesis o index x)` → `false` | killed | `Statements.nothingButPaymentsB_iff` (mirror theorem), `Refusals.createConfiguration_diverted_refused` (refusal row), `Refusals.createConfiguration_foreignMint_refused` (refusal row), … |  |
| A4-nbp-refunds | `owedToPayer i payer entry.2.1` → `true` | killed | `Statements.nothingButPaymentsB_iff` (mirror theorem), `Controls.return_refund_exactness` (control), `PaymentControls.returns_to_one_address_are_paid_request_by_request` (control), … |  |
| A4-checkpoint-successor | `decide ((o.outputs.filter (successor i release token aid old state)).l…` → `true` | killed | `Statements.checkpointNothingButPaymentsB_iff` (mirror theorem), `Controls.checkpoint_successor_and_flow_are_exact` (control) |  |
| A4-scripts-mint | `(o.assets.mint.all fun entry => d.policies.contains entry.1.policy)` → `true` | killed | `Statements.onlyDeploymentScriptsB_iff` (mirror theorem), `Controls.each_script_leg_refuses_alone` (control), `Controls.burn_mint_leg_is_redundant` (control) |  |
| A4-scripts-spent | `(o.inputs.all fun x => !script x.credential \|\| d.addresses.contains …` → `true` | killed | `Statements.onlyDeploymentScriptsB_iff` (mirror theorem), `Controls.each_script_leg_refuses_alone` (control) |  |
| A4-application-nothing | `nothingButPaymentsB i release genesis payer o` → `true` | killed | `Acceptance.applicationPaymentsAcceptedB_iff` (mirror theorem) |  |
| A4-application-scripts | `onlyDeploymentScriptsB d script o` → `true` | killed | `Acceptance.applicationPaymentsAcceptedB_iff` (mirror theorem) |  |
| A4-open-nothing | `$OPEN_NB` → `true && onlyDeploymentScriptsB d script …` | killed | `Acceptance.commitmentOpenPaymentsAcceptedB_iff` (mirror theorem), `Controls.opening_stake_credential_is_the_signers` (control), `Controls.commitment_and_attestation_steps_donate_nothing` (control), … |  |
| A4-open-scripts | `$OPEN_NB` → `nothingButPaymentsOfB (fun x => match t.…` | killed | `Acceptance.commitmentOpenPaymentsAcceptedB_iff` (mirror theorem) |  |
| A4-reveal-step | `$RV_B` → `true && nothingButPaymentsOfB (placedPay…` | killed | `Acceptance.commitmentRevealSignerAcceptsB_iff` (mirror theorem), `Controls.each_family_needs_its_step` (control) |  |
| A4-reveal-nothing | `$RV_B` → `commitmentRevealAccepts t own index o &&…` | killed | `Acceptance.commitmentRevealSignerAcceptsB_iff` (mirror theorem) |  |
| A4-reveal-scripts | `$RV_B` → `commitmentRevealAccepts t own index o &&…` | killed | `Acceptance.commitmentRevealSignerAcceptsB_iff` (mirror theorem) |  |
| A4-sweep-step | `$SW_B` → `true && nothingButPaymentsOfB (placedPay…` | killed | `Acceptance.commitmentSweepSignerAcceptsB_iff` (mirror theorem), `Controls.each_family_needs_its_step` (control) |  |
| A4-sweep-nothing | `$SW_B` → `commitmentSweepAccepts t own index payer…` | killed | `Acceptance.commitmentSweepSignerAcceptsB_iff` (mirror theorem) |  |
| A4-sweep-scripts | `$SW_B` → `commitmentSweepAccepts t own index payer…` | killed | `Acceptance.commitmentSweepSignerAcceptsB_iff` (mirror theorem) |  |
| A4-mint-step | `$MT_B` → `true && nothingButPaymentsOfB placesNoth…` | killed | `Acceptance.attestationMintSignerAcceptsB_iff` (mirror theorem), `Controls.each_family_needs_its_step` (control) |  |
| A4-mint-nothing | `$MT_B` → `attestationMintAccepts t o && true && on…` | killed | `Acceptance.attestationMintSignerAcceptsB_iff` (mirror theorem) |  |
| A4-mint-scripts | `$MT_B` → `attestationMintAccepts t o && nothingBut…` | killed | `Acceptance.attestationMintSignerAcceptsB_iff` (mirror theorem) |  |
| A4-burn-chosen | `burnsOnlyChosenB t chosen o` → `true` | killed | `Acceptance.attestationBurnSignerAcceptsB_iff` (mirror theorem) |  |
| A4-burn-nothing | `nothingButPaymentsOfB placesNothing payer o` → `true` | killed | `Acceptance.attestationBurnSignerAcceptsB_iff` (mirror theorem) |  |
| A4-burn-scripts | `onlyDeploymentScriptsB d script o` → `true` | killed | `Acceptance.attestationBurnSignerAcceptsB_iff` (mirror theorem) |  |
| A4-balance-conjunct | `+ SingularApplicationHeld.Assets.mintQty o.assets asset` → (nothing) | killed | `Protection.tokensBalancedB_iff` (mirror theorem), `Controls.honest_shape_transactions_balance` (control) |  |
| P-repays-any | `i.repays x == some ref` → `(i.repays x).isSome` | killed | `PaymentControls.payment_needs_its_checkpoint_tag` (control), `PaymentControls.checkpoint_payment_without_its_tag_is_refused` (control), `PaymentControls.conviction_payments_need_their_checkpoint_tag` (control), … |  |
| P-repays-or-none | `i.repays x == some ref` → `(i.repays x == some ref \|\| i.repays x …` | killed | `PaymentControls.payment_needs_its_checkpoint_tag` (control), `PaymentControls.checkpoint_payment_without_its_tag_is_refused` (control), `PaymentControls.conviction_payments_need_their_checkpoint_tag` (control), … |  |
| P-reject-tagged | `i.repays x == some ref` → `false` | killed | `Refusals.returnRegistration_diverted_refused` (refusal row), `Refusals.returnRegistration_foreignMint_refused` (refusal row), `Refusals.returnRegistration_foreignSpend_refused` (refusal row), … |  |
| P-token | `x.assets == [] &&` → (nothing) | killed | `Controls.checkpoint_successor_and_payment_are_exact` (control), `Controls.return_refund_exactness` (control), `PaymentControls.payment_needs_its_checkpoint_tag` (control) |  |
| P-stake | `x.stakingCredential == none &&` → (nothing) | retired | the guard is gone: a payment is read at the whole address it is owed to, and `whole-address-mutants/` edits that reading | |
| N7-another-request | `paymentNaming i entry.1 x` → `x.assets == [] && (i.repays x).isSome` | killed | `PaymentControls.refund_needs_its_request_tag` (control) |  |
| C-payment-another-checkpoint | `paymentNaming i ref x` → `x.assets == [] && (i.repays x).isSome` | killed | `PaymentControls.payment_needs_its_checkpoint_tag` (control), `PaymentControls.checkpoint_payment_without_its_tag_is_refused` (control), `PaymentControls.conviction_payments_need_their_checkpoint_tag` (control) |  |
| N-owed-per-request | `entry.1 == ref` → `true` | killed | `PaymentControls.returns_to_one_address_are_paid_request_by_request` (control) |  |
| N-paid-per-request | `paymentNaming i ref x` → `x.assets == [] && (i.repays x).isSome` | killed | `PaymentControls.returns_to_one_address_are_paid_request_by_request` (control) |  |
| N-paid-at-address | `x.address == i.addressOf address &&` → (nothing) | killed | `PaymentControls.payers_change_naming_the_request_is_not_counted_at_the_refund_address` (control) |  |
| S-stake-dropped | `++ (flow.stakeOut.map fun entry => (entry.1, entry.2)).toList` → (nothing) | killed by the theorem that states the edited guard only | `Composition.sflowPayments_owe_what_the_flow_owes` (states the edited guard; its proof no longer goes through) |  |
| S-base-dropped | `Signer.flowPayments flow.base ++` → (nothing) | killed by the theorem that states the edited guard only | `Composition.sflowPayments_owe_what_the_flow_owes` (states the edited guard; its proof no longer goes through) |  |
| A-flowpaid-dropped | `FlowPaid i tx.observation.outputs old.reference flow ∧` → (nothing) | killed by the theorem that states the edited guard only | `CheckpointRefusals.keepSpend` (states the edited guard; its proof no longer goes through), `CheckpointRefusals.depositSpend` (states the edited guard; its proof no longer goes through), `CheckpointRefusals.topUpSpend` (states the edited guard; its proof no longer goes through), … |  |

### Reading the second campaign

* **Survived, equivalent: `O-placed-assets`, `O-placed-lovelace`, `O-placed-decode`.** The
  commitment a signer places is judged by `placedCommitment` on an output whose datum decodes
  (`Acceptance.lean`, the opening's placed predicate; `Controls.openingPlaced`). The opening's own
  check admits exactly one output at the program's credential and requires it to hold exactly the
  marker and the deposit (`opening_script_output_is_exact`, proved). So an output the opening
  accepts at that credential already has those assets and that lovelace, and an output at another
  credential is refused by the credential guard (`opening_commitment_credential_is_binding`, the
  control that kills `O-placed-credential`). The decode guard compares the decode of the datum
  with the facts obtained by that same decode, so it is true by construction at every use. They
  are the same Boolean on every transaction the acceptance can see.
* **`N19-credential`.** An earlier launch of this campaign reported it as survived: a dry run of
  another mutant was started in the same scratch directory at that moment and rewrote the files
  under it. Run on a separate copy it is killed by
  `registry_state_is_selected_by_credential_and_token`, as the table shows.
* **The payment.** `paymentNaming` (`Statements.lean`) is no token and
  `i.repays x == some ref`. `P-token` drops the first, `P-repays-any` weakens the
  second to `isSome` (an output naming some input), `P-repays-or-none` accepts an output with no
  datum as well, `P-reject-tagged` accepts no payment, `N7-another-request` and
  `C-payment-another-checkpoint` accept a payment naming another input. Each is killed by
  evaluation of its own controls of `PaymentControls.lean` (`refund_needs_its_request_tag`,
  `payment_needs_its_checkpoint_tag`, `checkpoint_payment_without_its_tag_is_refused`,
  `tagged_payment_is_a_payment`) or of `Controls.lean` (`return_refund_exactness`,
  `checkpoint_successor_and_payment_are_exact`), the token row by the controls that carry a token.
  The address a payment is read at, its stake part included, is edited in `whole-address-mutants/`.
* **The totals are per request.** `N-owed-per-request` sums what every return owes instead of the
  request's own, and is killed by `returns_to_one_address_are_paid_request_by_request` (two
  returns to one address, each paid in an output of its own). `N-paid-per-request` counts every
  payment naming any request at the address, killed by the same control.
* **`N-paid-at-address`.** Counting a payment at every address, not at the refund address only,
  is killed by `payers_change_naming_the_request_is_not_counted_at_the_refund_address` (an output
  that names the request and sits at the payer's address returns to the payer, so the statement
  admits it, and it must not count toward the refund address: 16 paid there, not 27). An earlier
  reading of this row called it an equivalent edit, arguing that the classification clause refuses
  such an output; it does not when the output returns to the payer. The edit was killed only by
  the proof of `refund_payments_are_counted_by_the_return` until this control was added.
* **The suspended machine's payments.** `S-stake-dropped` and `S-base-dropped` edit
  `sflowPayments` (`Composition.lean`), the payments of a suspended checkpoint's flow with its stake
  return. The signer accepts no suspended spend yet (a follow-up of issue 754 tracks it), so no
  signer statement or control reaches it; the theorem `sflowPayments_owe_what_the_flow_owes` states
  the guard and is the only kill.
* **`A-flowpaid-dropped`** removes the step's payment check (`FlowPaid`) from `SpendAccepted`. The
  theorems that state it (`checkpoint_acceptance_pays_every_payee` and the five spend lemmas of
  `CheckpointRefusals.lean`) no longer build. No control judges a transaction the other way, for the
  reason given for `A5`; `hunter_who_is_the_payer_needs_the_tag`,
  `convictor_who_is_the_payer_needs_the_tag` and
  `conviction_refund_to_the_payer_needs_the_tag` show on concrete observations that the statement
  holds and the step's payment check fails when the tag is removed.
* **The thirteen found alive by the first run** were: `N3-shape`, `N4-shape`, `N5-index`,
  `N15-shape` (killed by the creation, booking, termination and fold controls of
  `GuardControls.lean`), `C-flow-convictor` (`convictor_is_paid_what_the_flow_owes`: the run's
  payer is the convictor, so the guard never mattered there), `O-placed-credential`,
  `R-credential`, `R-decode`, `W-credential`, `W-decode` (each its own control), and the three
  equivalent ones above.
* **`R6-credential`** edits the payout's credential test. It is killed by the controls
  `reveal_guards_each_refuse` and `sweep_guards_each_refuse`; the helper `payout_unplaced`, through
  which the refusal rows go, also stops building and is not counted.

## The donation clause (issue 899)

The statements fix the treasury donation to exactly the dues of the step (`DonationIs`,
`donationIsB` in `Statements.lean`; a conjunct of `NothingButPayments`,
`CheckpointNothingButPayments` and `NothingButPaymentsOf`). A third campaign of ten mutants, one per
guard of the clause (`signer-mutants/mutants3.sh`, results in
`signer-mutants/results-third-campaign.txt`): ten killed, none survived. Each edit to a statement is
made with its Bool mirror. The controls are in `Controls.lean`: `fold_donation_is_exactly_the_dues`,
`terminating_fold_donation_is_exactly_the_dues`, `application_step_without_dues_donates_nothing`,
`checkpoint_spend_donates_nothing`, `commitment_and_attestation_steps_donate_nothing` and
`refutation_donates_its_treasury_amount`.

| id | guard | mutant | killed by |
|---|---|---|---|
| D1 | the application statement fixes the donation to `requiredTreasury` | the conjunct is replaced by `True` (and its mirror by `true`) | `Controls.fold_donation_is_exactly_the_dues` (the fold donating one more, one less, or nothing), `terminating_fold_donation_is_exactly_the_dues`, `application_step_without_dues_donates_nothing` (a booking and a return that donate), `Protection.application_protection` |
| D2 | the checkpoint statement fixes the donation to the flow's | the conjunct is dropped | `Controls.checkpoint_spend_donates_nothing`, `Protection.checkpoint_protection` |
| D3 | the shaped steps (commitments, attestations) owe nothing | the conjunct is dropped | `Controls.commitment_and_attestation_steps_donate_nothing` (the five steps donating one lovelace), `Protection.placed_protection` |
| D4 | the application's dues are `requiredTreasury` | the dues are 0 | `Controls.fold_donation_is_exactly_the_dues` (the honest fold is refused), `terminating_fold_donation_is_exactly_the_dues`, `signer_needs_the_step`, the `fold_*_refused` and `terminatingFold_*_refused` rows (the honest fold is refused) |
| D5 | the checkpoint's dues are the flow's donation | the dues are one lovelace | `Controls.checkpoint_spend_donates_nothing` (the honest rotation is refused), `checkpoint_successor_and_flow_are_exact`, the `rotateKeep_*`, `rotateDeposit_*`, `topUp_*`, `freeze_*` and `convict_*` refusal rows |
| D6 | the shaped steps' dues are 0 | the dues are one lovelace | `Controls.commitment_and_attestation_steps_donate_nothing` (the honest steps are refused), `each_family_needs_its_step`, the `opening_*`, `reveal_*`, `sweep_*`, `attestationMint_*` and `attestationBurn_*` refusal rows |
| D7 | the donation is the dues, not at least the dues (what the chain checks) | `dues ≤ donation` | the over-donation legs of `fold_donation_is_exactly_the_dues`, `terminating_fold_donation_is_exactly_the_dues`, `application_step_without_dues_donates_nothing`, `checkpoint_spend_donates_nothing`, `commitment_and_attestation_steps_donate_nothing`, `refutation_donates_its_treasury_amount` |
| D8 | the donation is the dues, not at most the dues | `donation ≤ dues` | the under-donation legs of `fold_donation_is_exactly_the_dues` and `refutation_donates_its_treasury_amount` |
| D9 | the ordinary flow's donation is the model's (`SFlow` default) | one lovelace more | `Controls.checkpoint_spend_donates_nothing` and the checkpoint refusal rows (the honest spend is refused) |
| D10 | the payer keeps the rest less exactly the dues | `PayerKeepsTheRest` drops the dues | `Protection.payerKeepsTheRest_of_balanced` (states the edited guard; its proof no longer goes through) |

### Reading the donation campaign

* **D7 and D8 first run.** The first run killed both only by `donationIsB_iff`: the mutated
  definition made the `Decidable` instance of `DonationIs` fail to build, so no control was
  evaluated. The instance is now written through the definition (`unfold DonationIs; infer_instance`),
  the two mutants were run again, and the table gives that run.
* **What the clause does not bound.** The fee stays unfixed (the wallet shows it). Suspended spends
  have no signer acceptance yet (issue 754 follow-up), so `refutation_donates_its_treasury_amount`
  states the clause over the suspended flow's donation; no statement carries it for those spends
  until they have one. The chain's own check is unchanged (`requiredTreasury ≤ donation`).
* **The statements still need the step.** The fold that donated nothing served as the witness of
  `signer_needs_the_step`; the statements now refuse it, and `foldApprovalKept` (a fold that keeps
  the request's approval) is the witness.

## What lies outside the inputs and the outputs

`OutsideOutputs.lean` states what a signer checks of the fields that are neither inputs nor outputs:
no certificate, proposal or vote, and no withdrawal but the ones the step needs
(`NothingBesideTheStep`), and a collateral return at the whole address of every collateral input, of
which there is at least one
(`CollateralReturnsToItsOwner`). A fourth campaign of sixteen mutants, one per guard and two for the
list of what a step needs (`signer-mutants/mutants4.sh`, results in
`signer-mutants/results-fourth-campaign.txt`): sixteen killed, none survived. Each edit to a statement
is made with its Bool mirror. The controls are in `OutsideControls.lean`. The campaign names, for
each mutant, the control that must be judged the other way, and only that is a kill; it is the first
of the third column, and the others failed too.

| mutant | what it changes | killed by |
|---|---|---|
| `certificates-dropped` | certificates are not asked about | `certificate_is_refused`, `certificate_without_deposit_is_refused`, `conviction_allows_only_its_own_two` |
| `proposals-dropped` | proposals are not asked about | `proposal_is_refused` |
| `votes-dropped` | votes are not asked about | `vote_is_refused` |
| `withdrawals-dropped` | withdrawals are not asked about | `withdrawal_is_refused`, `conviction_allows_only_its_own_two`, `no_application_action_needs_a_withdrawal` |
| `certificates-without-deposit-allowed` | a certificate that takes no deposit is accepted | `certificate_without_deposit_is_refused` |
| `empty-withdrawals-allowed-everywhere` | any withdrawal of no lovelace is accepted, in any step | `withdrawal_is_refused`, `conviction_allows_only_its_own_two`, `no_application_action_needs_a_withdrawal` |
| `conviction-accounts-only` | the conviction's two accounts may bring an amount | `conviction_allows_only_its_own_two` |
| `conviction-needs-none` | the conviction's list is empty | `conviction_passes_the_two_statements` (the honest conviction is refused) |
| `conviction-needs-one` | the conviction's list lacks the entitlement observer | `conviction_passes_the_two_statements` (the honest conviction is refused) |
| `booking-needs-the-convictions` | the booking of a registration has the conviction's list | `no_application_action_needs_a_withdrawal`, `withdrawal_is_refused` |
| `termination-fold-needs-the-convictions` | the fold of a termination has the conviction's list | `no_application_action_needs_a_withdrawal` |
| `return-owner-dropped` | the collateral may come back to anybody | `collateral_return_elsewhere_is_refused`, `collateral_return_with_another_stake_reference_is_refused`, `collateral_of_two_owners_admits_no_return` |
| `return-owner-by-key-only` | the payment part of the address is compared and the stake part is not | `collateral_return_with_another_stake_reference_is_refused` |
| `return-to-one-owner-suffices` | the return may be at one of several owners | `collateral_of_two_owners_admits_no_return` |
| `return-that-nobody-paid-allowed` | a return with no collateral input is accepted | `collateral_return_that_nobody_paid_is_refused` |
| `withdrawal-need-not-run` | the two observations of a transaction need not agree on the scripts that run | `withdrawal_of_a_script_that_does_not_run_is_another_transaction` |

### Reading the campaign

* **`nothing-changed`** is the campaign's own control: an edit that changes a space. It is recorded
  as not killed: the control it names holds. Its recorded line lists one failure,
  `Controls.refutation_donates_its_treasury_amount`, which was the fault of the harness described
  under *Campaign results* and stands on every line of these results as evidence of nothing. This
  campaign's `nothing-changed`, built again with the fault repaired, fails no declaration.
* **A first recording was wrong.** It printed any failed build as a kill, this no-op included. The
  harness now asks for the named control (`signer-mutants/one.sh`), and both campaigns were run again.
* **What a fourth or a fifth campaign does not show.** Two of the six actions of the application have
  a mutant of their own; `no_application_action_needs_a_withdrawal` asks for all six by name.
* **What the statements do not bound.** The fee, and how much of the collateral a failed script gives
  up: `the_whole_collateral_can_be_given_up` exhibits a transaction with no return, and one that
  returns a single lovelace, that both statements accept.
* **A step may leave its withdrawals out.** The statement refuses what the step does not need. It does
  not ask for what the step does need: a conviction with one of its two withdrawals, or none, passes
  it, and the validator refuses it.

## Which rows refuse, and which warn

`RuleLevels.lean` names the level of each row of the rule on what lies outside the outputs: what can
take the signer's money refuses, what can only waste it warns. A fifth campaign of ten mutants
(`signer-mutants/mutants5.sh`, results in `signer-mutants/results-fifth-campaign.txt`): ten killed,
none survived. The controls are in the same file, under `Outside`; the first of the third column is
the one the campaign names.

| mutant | what it changes | killed by |
|---|---|---|
| `certificates-only-warn` | a certificate is warned of and not refused | `the_rows_that_refuse`, `a_stricter_signer_refuses_more` |
| `collateral-return-only-warns` | a collateral return to somebody else is warned of and not refused | `the_rows_that_refuse` |
| `high-fee-refuses` | a high fee refuses | `the_rows_that_refuse` |
| `collateral-at-risk-refuses` | much collateral at risk refuses | `the_rows_that_refuse` |
| `fee-warned-at-the-amount` | 10 ADA of fee is warned of | `the_amounts_themselves_are_not_warned` |
| `collateral-warned-at-the-amount` | 15 ADA of collateral at risk is warned of | `the_amounts_themselves_are_not_warned` |
| `fee-amount-below-what-a-step-pays` | the amount is 8 ADA, under the most a step has to pay at the recorded parameters | `the_amounts_themselves_are_not_warned` |
| `collateral-amount-below-what-a-step-needs` | the amount is 13 ADA, under the most collateral a step has to put at risk at those parameters | `the_amounts_themselves_are_not_warned`, `what_comes_back_is_not_at_risk` |
| `return-not-counted` | what comes back counts as lost | `what_comes_back_is_not_at_risk` |
| `weaker-taken-for-stricter` | a weaker choice of levels passes for a stricter one | `a_weaker_choice_is_not_stricter` |

`nothing-changed` is the control of the campaign, as in the fourth: it is not killed, and the one
failure on its recorded line is that same fault of the harness.
