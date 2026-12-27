#!/usr/bin/env bash
# The second set: one mutant per independent guard that the first set grouped or skipped.
: "${MUT:?the work directory: lean/ (a copy of the project), pristine/Signer (a copy of lean/CardanoKeri/Signer), log/}"
export MUT
ONE=$MUT/one.sh
# the rows whose edit did not apply, or that did not run: any of them fails the run
failed=()
m() { local id=$1; shift; printf '%s\n' "$@" | $ONE $id || failed+=("$id"); }
mm() { local id=$1; shift; printf '%s\n' "$@" | MODE=mirror $ONE $id || failed+=("$id"); }
S=Statements.lean; H=Shapes.lean; A=Acceptance.lean
only() { [ -z "${ONLY:-}" ] || [[ " $ONLY " == *" $1 "* ]]; }
mu() { only "$1" && m "$@"; }
mi() { only "$1" && mm "$@"; }

# --- registry outputs and the selected state input (Statements.lean)
mu N19-credential $S 'x.credential == release.statePolicy && quantity x registry == 1' 'quantity x registry == 1'
mu N17-state-stake $S '  x.credential == release.statePolicy && x.stakingCredential == none &&¶    exactAssets x [(registry, 1)] &&' '  x.credential == release.statePolicy &&¶    exactAssets x [(registry, 1)] &&'
mu N18-state-credential $S '  x.credential == release.statePolicy && x.stakingCredential == none &&¶    exactAssets x [(registry, 1)] &&' '  x.stakingCredential == none &&¶    exactAssets x [(registry, 1)] &&'
mu N18-state-assets $S '    exactAssets x [(registry, 1)] && (match x.datum with | .root _ => true | _ => false)' '    (match x.datum with | .root _ => true | _ => false)'
mu N18-state-datum $S '    exactAssets x [(registry, 1)] && (match x.datum with | .root _ => true | _ => false)' '    exactAssets x [(registry, 1)] && true'
mu N17-locator-stake $S '  x.credential == release.statePolicy && x.stakingCredential == none &&¶    exactAssets x [(locatorAsset i.hash i.code registry, 1)] &&' '  x.credential == release.statePolicy &&¶    exactAssets x [(locatorAsset i.hash i.code registry, 1)] &&'
mu N18-locator-credential $S '  x.credential == release.statePolicy && x.stakingCredential == none &&¶    exactAssets x [(locatorAsset i.hash i.code registry, 1)] &&' '  x.stakingCredential == none &&¶    exactAssets x [(locatorAsset i.hash i.code registry, 1)] &&'
mu N18-locator-assets $S '    exactAssets x [(locatorAsset i.hash i.code registry, 1)] &&' '    true &&'
mu N18-locator-datum $S '    x.datum == .locator seed release.applicationPolicy' '    true'
# --- placement
mu N3-shape $S 'if index == at_ && configurationShape i release registry x then some genesis.record' 'if index == at_ && true then some genesis.record'
mu N16-state-amount $S 'else if registryState release registry x then some genesis.state' 'else if registryState release registry x then some (genesis.state + 1)'
mu N16-locator-amount $S 'then some genesis.locator' 'then some (genesis.locator + 1)'
mu N16-state-branch $S 'else if registryState release registry x then some genesis.state' 'else if false then some genesis.state'
mu N16-locator-branch $S 'else if registryLocator i release registry seed x then some genesis.locator' 'else if false then some genesis.locator'
mu N4-shape $S 'if registrationShape .none i.hash i.code release x data then' 'if true then'
mu N12-booking-amount $S 'requestLovelace c.parameters data' '(requestLovelace c.parameters data + 1)'
mu N5-index $S 'if index == holding && delivered i data x o &&' 'if delivered i data x o &&'
mu N13-amount $S 'then some data.deposit' 'then some (data.deposit + 1)'
mu N14-state-branch $S 'else if registryState release data.registry x then spentState release data.registry o' 'else if false then spentState release data.registry o'
mu N14-fold-termination-branch $S 'if registryState release registry x then spentState release registry o else none' 'if false then spentState release registry o else none'
mu N14-fold-termination-amount $S 'if registryState release registry x then spentState release registry o else none' 'if registryState release registry x then (spentState release registry o).map (· + 1) else none'
mu N15-shape $S 'if index == at_ && terminationShape .none i.hash i.code release x registry key then' 'if index == at_ && true then'
mu N15-amount $S 'terminationLovelace (i.economicsOf release).registry c.parameters' '(terminationLovelace (i.economicsOf release).registry c.parameters + 1)'
# --- checkpoint flow
mu C-flow-convictor $S '([flow.refund, flow.hunter, flow.convictor].filterMap id)' '([flow.refund, flow.hunter].filterMap id)'
mu C-flow-hunter $S '([flow.refund, flow.hunter, flow.convictor].filterMap id)' '([flow.refund, flow.convictor].filterMap id)'
mu C-flow-refund $S '([flow.refund, flow.hunter, flow.convictor].filterMap id)' '([flow.hunter, flow.convictor].filterMap id)'
mu C-payer-excluded $S '((o.outputs.filter fun x => !returnsTo payer x && !isSuccessor x).map (paymentOf i ref))' '((o.outputs.filter fun x => !isSuccessor x).map (paymentOf i ref))'
mu C-successor-excluded $S '((o.outputs.filter fun x => !returnsTo payer x && !isSuccessor x).map (paymentOf i ref))' '((o.outputs.filter fun x => !returnsTo payer x).map (paymentOf i ref))'
# --- the second conjunct of the application statement
mu N-refunds-payer-test $S '  ((requiredReturns i release o).all fun entry =>¶    entry.2.1 == payer.paymentCredential ||' '  ((requiredReturns i release o).all fun entry =>¶    false ||'
# --- the shapes (Shapes.lean)
mu O8-decode $H '    | none => false¶  | _ => false' '    | none => true¶  | _ => false'
mu O6-other $H '    | none => false¶  | _ => false' '    | none => false¶  | _ => true'
mu O7-assets $H 'exactAssets out [(⟨t.policy, d.marker⟩, 1)] && out.lovelace == t.deposit' 'out.lovelace == t.deposit'
mu O-script-outputs $H '  o.outputs.filter fun x => x.credential == policy' '  o.outputs.filter fun x => true'
mu O-mint-policy $H '  (o.assets.mint.filter fun entry => entry.1.policy == policy).map fun entry => (entry.1.name, entry.2)' '  (o.assets.mint.filter fun entry => true).map fun entry => (entry.1.name, entry.2)'
mu O3-nonEmpty-lower $H 'decide (o.interval.lower < o.interval.upper)' 'decide (o.interval.lower ≤ o.interval.upper)'
mu O-placed-credential $H '  x.credential == t.policy && x.stakingCredential == none &&¶    exactAssets x [(⟨t.policy, d.marker⟩, 1)] && x.lovelace == t.deposit &&' '  x.stakingCredential == none &&¶    exactAssets x [(⟨t.policy, d.marker⟩, 1)] && x.lovelace == t.deposit &&'
mu O-placed-assets $H '    exactAssets x [(⟨t.policy, d.marker⟩, 1)] && x.lovelace == t.deposit &&' '    x.lovelace == t.deposit &&'
mu O-placed-lovelace $H '    exactAssets x [(⟨t.policy, d.marker⟩, 1)] && x.lovelace == t.deposit &&' '    exactAssets x [(⟨t.policy, d.marker⟩, 1)] &&'
mu O-placed-decode $H '    t.decode x.datum == some d' '    true'
mu R6-credential $H '  x.credential == pkh && x.stakingCredential == none && x.assets == [] &&' '  x.stakingCredential == none && x.assets == [] &&'
mu R6-stake $H '  x.credential == pkh && x.stakingCredential == none && x.assets == [] &&' '  x.credential == pkh && x.assets == [] &&'
mu R6-assets $H '  x.credential == pkh && x.stakingCredential == none && x.assets == [] &&' '  x.credential == pkh && x.stakingCredential == none &&'
mu R6-datum $H '    x.datum == .empty && x.lovelace == t.deposit' '    x.lovelace == t.deposit'
mu R6-lovelace $H '    x.datum == .empty && x.lovelace == t.deposit' '    x.datum == .empty'
RV='        input.lovelace == t.deposit && nonEmpty o && d.eligibleAfter ≤ o.interval.lower &&'
mu R-credential $H "      input.credential == t.policy && exactAssets input [(⟨t.policy, d.marker⟩, 1)] &&¶$RV" "      exactAssets input [(⟨t.policy, d.marker⟩, 1)] &&¶$RV"
mu R7-assets $H "      input.credential == t.policy && exactAssets input [(⟨t.policy, d.marker⟩, 1)] &&¶$RV" "      input.credential == t.policy &&¶$RV"
mu R-mint-dropped $H '        o.interval.upper ≤ d.expiresAt + 1 && mintUnder o t.policy == [(d.marker, -1)] &&' '        o.interval.upper ≤ d.expiresAt + 1 &&'
mu R-payout-missing $H '          | some payout => placedPayout t d.payee payout¶          | none => false)' '          | some payout => placedPayout t d.payee payout¶          | none => true)'
mu R-decode $H '          | none => false)¶    | none => false¶  | none => false' '          | none => false)¶    | none => true¶  | none => false'
mu R-input-missing $H '          | none => false)¶    | none => false¶  | none => false' '          | none => false)¶    | none => false¶  | none => true'
SW='        input.lovelace == t.deposit && nonEmpty o && d.expiresAt < o.interval.lower &&'
mu W-credential $H "      input.credential == t.policy && exactAssets input [(⟨t.policy, d.marker⟩, 1)] &&¶$SW" "      exactAssets input [(⟨t.policy, d.marker⟩, 1)] &&¶$SW"
mu W7-assets $H "      input.credential == t.policy && exactAssets input [(⟨t.policy, d.marker⟩, 1)] &&¶$SW" "      input.credential == t.policy &&¶$SW"
mu W-nonEmpty $H 'input.lovelace == t.deposit && nonEmpty o && d.expiresAt < o.interval.lower &&' 'input.lovelace == t.deposit && d.expiresAt < o.interval.lower &&'
mu W-mint-dropped $H '        mintUnder o t.policy == [(d.marker, -1)] &&¶        o.outputs.all (fun x => (x.assets.filter fun a => a.1.policy == t.policy).isEmpty) &&¶        (match o.outputs[index]? with¶          | some payout => placedPayout t recipient payout' '        o.outputs.all (fun x => (x.assets.filter fun a => a.1.policy == t.policy).isEmpty) &&¶        (match o.outputs[index]? with¶          | some payout => placedPayout t recipient payout'
mu W-payout-missing $H '          | some payout => placedPayout t recipient payout¶          | none => false) &&' '          | some payout => placedPayout t recipient payout¶          | none => true) &&'
mu W-decode $H '        (mintUnder o d.checkpointPolicy).isEmpty¶    | none => false¶  | none => false' '        (mintUnder o d.checkpointPolicy).isEmpty¶    | none => true¶  | none => false'
mu W-input-missing $H '        (mintUnder o d.checkpointPolicy).isEmpty¶    | none => false¶  | none => false' '        (mintUnder o d.checkpointPolicy).isEmpty¶    | none => false¶  | none => true'
mu W-index-reveal-reference $H '  match o.inputs.find? (·.reference == own) with¶  | some input =>¶    match t.decode input.datum with¶    | some d =>¶      input.credential == t.policy && exactAssets input [(⟨t.policy, d.marker⟩, 1)] &&¶        input.lovelace == t.deposit && nonEmpty o && d.expiresAt' '  match o.inputs.find? (fun _ => true) with¶  | some input =>¶    match t.decode input.datum with¶    | some d =>¶      input.credential == t.policy && exactAssets input [(⟨t.policy, d.marker⟩, 1)] &&¶        input.lovelace == t.deposit && nonEmpty o && d.expiresAt'
mu M-quantity-sign $H '  | some name => mintUnder o t.policy == [(name, 1)]' '  | some name => (mintUnder o t.policy).map (·.1) == [name] && (mintUnder o t.policy).all (·.2 ≠ 0)'
# --- the acceptance conjunctions, one family at a time (the statement and its mirror together)
OPEN_N='  NothingButPaymentsOf (fun x => match t.decode x.datum with¶    | some facts => placedCommitment t facts x¶    | none => false) payer o ∧¶  OnlyDeploymentScripts d script o'
OPEN_NB='  nothingButPaymentsOfB (fun x => match t.decode x.datum with¶    | some facts => placedCommitment t facts x¶    | none => false) payer o &&¶  onlyDeploymentScriptsB d script o'
mu A2-open $A "$OPEN_N" '  True ∧¶  OnlyDeploymentScripts d script o' $A "$OPEN_NB" '  true &&¶  onlyDeploymentScriptsB d script o'
mu A3-open $A "$OPEN_N" '  NothingButPaymentsOf (fun x => match t.decode x.datum with¶    | some facts => placedCommitment t facts x¶    | none => false) payer o ∧ True' $A "$OPEN_NB" '  nothingButPaymentsOfB (fun x => match t.decode x.datum with¶    | some facts => placedCommitment t facts x¶    | none => false) payer o && true'
RV_P='  commitmentRevealAccepts t own index o = true ∧¶  NothingButPaymentsOf (placedPayout t payer.paymentCredential) payer o ∧¶  OnlyDeploymentScripts d script o'
RV_B='  commitmentRevealAccepts t own index o &&¶  nothingButPaymentsOfB (placedPayout t payer.paymentCredential) payer o &&¶  onlyDeploymentScriptsB d script o'
mu A2-reveal $A "$RV_P" '  commitmentRevealAccepts t own index o = true ∧¶  True ∧¶  OnlyDeploymentScripts d script o' $A "$RV_B" '  commitmentRevealAccepts t own index o &&¶  true &&¶  onlyDeploymentScriptsB d script o'
mu A3-reveal $A "$RV_P" '  commitmentRevealAccepts t own index o = true ∧¶  NothingButPaymentsOf (placedPayout t payer.paymentCredential) payer o ∧¶  True' $A "$RV_B" '  commitmentRevealAccepts t own index o &&¶  nothingButPaymentsOfB (placedPayout t payer.paymentCredential) payer o &&¶  true'
SW_P='  commitmentSweepAccepts t own index payer.paymentCredential o = true ∧¶  NothingButPaymentsOf (placedPayout t payer.paymentCredential) payer o ∧¶  OnlyDeploymentScripts d script o'
SW_B='  commitmentSweepAccepts t own index payer.paymentCredential o &&¶  nothingButPaymentsOfB (placedPayout t payer.paymentCredential) payer o &&¶  onlyDeploymentScriptsB d script o'
mu A2-sweep $A "$SW_P" '  commitmentSweepAccepts t own index payer.paymentCredential o = true ∧¶  True ∧¶  OnlyDeploymentScripts d script o' $A "$SW_B" '  commitmentSweepAccepts t own index payer.paymentCredential o &&¶  true &&¶  onlyDeploymentScriptsB d script o'
mu A3-sweep $A "$SW_P" '  commitmentSweepAccepts t own index payer.paymentCredential o = true ∧¶  NothingButPaymentsOf (placedPayout t payer.paymentCredential) payer o ∧¶  True' $A "$SW_B" '  commitmentSweepAccepts t own index payer.paymentCredential o &&¶  nothingButPaymentsOfB (placedPayout t payer.paymentCredential) payer o &&¶  true'
MT_P='  attestationMintAccepts t o = true ∧ NothingButPaymentsOf placesNothing payer o ∧¶    OnlyDeploymentScripts d script o'
MT_B='  attestationMintAccepts t o && nothingButPaymentsOfB placesNothing payer o &&¶    onlyDeploymentScriptsB d script o'
mu A2-mint $A "$MT_P" '  attestationMintAccepts t o = true ∧ True ∧¶    OnlyDeploymentScripts d script o' $A "$MT_B" '  attestationMintAccepts t o && true &&¶    onlyDeploymentScriptsB d script o'
mu A3-mint $A "$MT_P" '  attestationMintAccepts t o = true ∧ NothingButPaymentsOf placesNothing payer o ∧ True' $A "$MT_B" '  attestationMintAccepts t o && nothingButPaymentsOfB placesNothing payer o && true'
mu A2-burn $A '    NothingButPaymentsOf placesNothing payer o ∧ OnlyDeploymentScripts d script o' '    True ∧ OnlyDeploymentScripts d script o' $A '    nothingButPaymentsOfB placesNothing payer o && onlyDeploymentScriptsB d script o' '    true && onlyDeploymentScriptsB d script o'
mu A3-burn $A '    NothingButPaymentsOf placesNothing payer o ∧ OnlyDeploymentScripts d script o' '    NothingButPaymentsOf placesNothing payer o ∧ True' $A '    nothingButPaymentsOfB placesNothing payer o && onlyDeploymentScriptsB d script o' '    nothingButPaymentsOfB placesNothing payer o && true'
CP='  CheckpointNothingButPayments (releaseTerms i rp p) release token aid payer old flow state¶    tx.observation ∧¶  OnlyDeploymentScripts d script tx.observation'
mu A2-checkpoint $A "$CP" '  True ∧¶  OnlyDeploymentScripts d script tx.observation'
mu A3-checkpoint $A "$CP" '  CheckpointNothingButPayments (releaseTerms i rp p) release token aid payer old flow state¶    tx.observation ∧¶  True'
# --- the Bool mirrors, one conjunct at a time (a Bool-only edit)
mi A4-nbp-outputs $S '  (o.outputs.zipIdx.all fun (x, index) =>' '  (true || o.outputs.zipIdx.all fun (x, index) =>'
mi A4-nbp-returns $S '    returnsTo payer x || o.actions.any (places i release genesis o index x) ||¶      isRefund i release o x) &&' '    false || o.actions.any (places i release genesis o index x) ||¶      isRefund i release o x) &&'
mi A4-nbp-placed $S '    returnsTo payer x || o.actions.any (places i release genesis o index x) ||¶      isRefund i release o x) &&' '    returnsTo payer x || false ||¶      isRefund i release o x) &&'
mi A4-nbp-refunds $S '  ((requiredReturns i release o).all fun entry =>¶    entry.2.1 == payer.paymentCredential ||' '  ((requiredReturns i release o).all fun entry =>¶    true ||'
mi A4-checkpoint-successor $S '  decide ((o.outputs.filter (successor i release token aid old state)).length ≤ 1) &&' '  true &&'
mi A4-scripts-mint $S '  (o.assets.mint.all fun entry => d.policies.contains entry.1.policy) &&' '  true &&'
mi A4-scripts-spent $S '  (o.inputs.all fun x => !script x.credential || d.addresses.contains x.credential)' '  true'
mi A4-application-nothing $A '  accepted i env rp cp release o && nothingButPaymentsB i release genesis payer o &&¶    onlyDeploymentScriptsB d script o' '  accepted i env rp cp release o && true &&¶    onlyDeploymentScriptsB d script o'
mi A4-application-scripts $A '  accepted i env rp cp release o && nothingButPaymentsB i release genesis payer o &&¶    onlyDeploymentScriptsB d script o' '  accepted i env rp cp release o && nothingButPaymentsB i release genesis payer o && true'
mi A4-open-nothing $A "$OPEN_NB" '  true &&¶  onlyDeploymentScriptsB d script o'
mi A4-open-scripts $A "$OPEN_NB" '  nothingButPaymentsOfB (fun x => match t.decode x.datum with¶    | some facts => placedCommitment t facts x¶    | none => false) payer o && true'
mi A4-reveal-step $A "$RV_B" '  true &&¶  nothingButPaymentsOfB (placedPayout t payer.paymentCredential) payer o &&¶  onlyDeploymentScriptsB d script o'
mi A4-reveal-nothing $A "$RV_B" '  commitmentRevealAccepts t own index o &&¶  true &&¶  onlyDeploymentScriptsB d script o'
mi A4-reveal-scripts $A "$RV_B" '  commitmentRevealAccepts t own index o &&¶  nothingButPaymentsOfB (placedPayout t payer.paymentCredential) payer o &&¶  true'
mi A4-sweep-step $A "$SW_B" '  true &&¶  nothingButPaymentsOfB (placedPayout t payer.paymentCredential) payer o &&¶  onlyDeploymentScriptsB d script o'
mi A4-sweep-nothing $A "$SW_B" '  commitmentSweepAccepts t own index payer.paymentCredential o &&¶  true &&¶  onlyDeploymentScriptsB d script o'
mi A4-sweep-scripts $A "$SW_B" '  commitmentSweepAccepts t own index payer.paymentCredential o &&¶  nothingButPaymentsOfB (placedPayout t payer.paymentCredential) payer o &&¶  true'
mi A4-mint-step $A "$MT_B" '  true && nothingButPaymentsOfB placesNothing payer o &&¶    onlyDeploymentScriptsB d script o'
mi A4-mint-nothing $A "$MT_B" '  attestationMintAccepts t o && true &&¶    onlyDeploymentScriptsB d script o'
mi A4-mint-scripts $A "$MT_B" '  attestationMintAccepts t o && nothingButPaymentsOfB placesNothing payer o && true'
mi A4-burn-chosen $A '  attestationBurnAccepts t o && burnsOnlyChosenB t chosen o &&' '  attestationBurnAccepts t o && true &&'
mi A4-burn-nothing $A '    nothingButPaymentsOfB placesNothing payer o && onlyDeploymentScriptsB d script o' '    true && onlyDeploymentScriptsB d script o'
mi A4-burn-scripts $A '    nothingButPaymentsOfB placesNothing payer o && onlyDeploymentScriptsB d script o' '    nothingButPaymentsOfB placesNothing payer o && true'
mi A4-balance-conjunct Protection.lean '    Int.ofNat (quantityOf o.inputs asset) + SingularApplicationHeld.Assets.mintQty o.assets asset ==' '    Int.ofNat (quantityOf o.inputs asset) =='

# --- the fields of a payment (Statements.lean, `paymentNaming`), the payments of the suspended machine and the acceptance's lower bound
mu P-repays-any $S '  x.assets == [] && x.stakingCredential == none && i.repays x == some ref' '  x.assets == [] && x.stakingCredential == none && (i.repays x).isSome'
mu P-repays-or-none $S '  x.assets == [] && x.stakingCredential == none && i.repays x == some ref' '  x.assets == [] && x.stakingCredential == none && (i.repays x == some ref || i.repays x == none)'
mu P-reject-tagged $S '  x.assets == [] && x.stakingCredential == none && i.repays x == some ref' '  x.assets == [] && x.stakingCredential == none && false'
mu P-token $S '  x.assets == [] && x.stakingCredential == none && i.repays x == some ref' '  x.stakingCredential == none && i.repays x == some ref'
mu P-stake $S '  x.assets == [] && x.stakingCredential == none && i.repays x == some ref' '  x.assets == [] && i.repays x == some ref'
mu N7-another-request $S '  (requiredReturns i release o).any fun entry => entry.2.1 == x.credential && paymentNaming i entry.1 x' '  (requiredReturns i release o).any fun entry => entry.2.1 == x.credential && x.assets == [] && x.stakingCredential == none && (i.repays x).isSome'
mu C-payment-another-checkpoint $S '  if paymentNaming i ref x then (i.refundTo' '  if x.assets == [] && x.stakingCredential == none && (i.repays x).isSome then (i.refundTo'
mu N-owed-per-request $S '  ((returns.filter fun entry => entry.1 == ref).map (·.2.2)).sum' '  ((returns.filter fun entry => true).map (·.2.2)).sum'
mu N-paid-per-request $S '  ((outputs.filter fun x => x.credential == address && paymentNaming i ref x).map (·.lovelace)).sum' '  ((outputs.filter fun x => x.credential == address && x.assets == [] && x.stakingCredential == none && (i.repays x).isSome).map (·.lovelace)).sum'
mu N-paid-at-address $S '  ((outputs.filter fun x => x.credential == address && paymentNaming i ref x).map (·.lovelace)).sum' '  ((outputs.filter fun x => paymentNaming i ref x).map (·.lovelace)).sum'
mu S-stake-dropped Composition.lean '  Signer.flowPayments flow.base ++ (flow.stakeOut.map fun entry => (entry.1, entry.2)).toList' '  Signer.flowPayments flow.base'
mu S-base-dropped Composition.lean '  Signer.flowPayments flow.base ++ (flow.stakeOut.map fun entry => (entry.1, entry.2)).toList' '  (flow.stakeOut.map fun entry => (entry.1, entry.2)).toList'
mu A-flowpaid-dropped $A '  (s.localWriter (env aid) aid action).isSome = true ∧¶  FlowPaid i tx.observation.outputs old.reference flow' '  (s.localWriter (env aid) aid action).isSome = true' $A 'obtain ⟨input, created, datum, ordinary, executed, opened, writer, paid⟩ := accepted_¶  exact ⟨_, .spend path tx input created datum ordinary executed opened writer rfl paid⟩' 'obtain ⟨input, created, datum, ordinary, executed, opened, writer⟩ := accepted_¶  exact ⟨_, .spend path tx input created datum ordinary executed opened writer rfl sorry⟩'
if (( ${#failed[@]} )); then echo "rows that did not apply or did not run: ${failed[*]}" >&2; exit 1; fi
exit 0
