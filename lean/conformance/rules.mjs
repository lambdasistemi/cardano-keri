// Reviewed rule-to-source bindings. Each anchor must identify exactly one code line.
// A forked implementation may override a row's "main" or "january" assessment.
const model = name => 'lean/CardanoKeri/' + name + '.lean';
const ck = name => 'onchain/lib/cardano_keri/checkpoint/' + name + '.ak';
const app = name => 'onchain/lib/cardano_keri/application/' + name + '.ak';
const at = (path, text) => ({path, text});
const book = at(model('Application'), 'def bookRegistration ');
const dup = decl => at(model('Duplicity'), 'def ' + decl + ' ');
const prefix = decl => [
  at(model('ApplicationInceptionPrefix'), decl),
  at(model('InceptionPrefixOpening'), decl),
  {...book, note: 'economic inception premise only'},
];
const inception = [
  at(model('ApplicationInceptionPrefix'), 'def inceptionWrites '),
  at(model('CheckpointEventHistory'), 'def inceptionWrites '),
  {...book, note: 'economic inception premise only'},
];
const witness = [dup('receiptsValid')];
const next = [at(model('Duplicity'), 'def Threshold.fitsNextKeys '),
  {...dup('rotationValid'), note: 'no declared-next-rule guard'}];
const reg = text => at(ck('registration'), text);
const adv = text => at(ck('message'), text);
const threshold = text => at(ck('threshold'), text);
const datum = text => at(ck('datum'), text);
const convict = text => at(ck('enforcement'), text);
const issue = text => at(app('attestation'), text);
const booking = text => at(app('registration'), text);

export const entryPoints = {
  january: [
    at('onchain/validators/keri_application.ak', 'application_mint('),
    issue('fn inception_proof('), issue('expect registration_predicate(ctx, d, lovelace, evidence)'),
    at(ck('observer'), 'advance_predicate(spent, new, evidence) == AdvancePredicateValid'),
    at(ck('enforcement_observer'), 'expect convict_predicate(tip, decoded) == ConvictValid'),
  ],
  main: [
    at('onchain/validators/keri_application.ak', 'application_mint('),
    issue('fn inception_proof('), issue('registration_predicate('),
    at(ck('observer'), 'pub fn validate_registration('), at(ck('observer'), 'pub fn validate_advance('),
    at(ck('observer'), 'pub fn validate_freeze('), at('onchain/validators/hash_proof.ak', 'values == [] && proven(input_bytes, cesr_aid)'),
    at(ck('enforcement_observer'), 'expect convict_predicate(tip, decoded) == ConvictValid'),
  ],
};

function row(coverage, rule, models, status, sites, tickets = []) {
  return {coverage, rule, models, status, sites, tickets};
}
const baseRules = [
  row('enforced', 'Booking reads the registry configuration and checks the request shape, checkpoint address, deposit and clock.',
    [book], 'Enforced at the application mint', [booking('configuration_of(application_policy'), booking('registration_shape(application_policy, output, data)'), booking('booking_clock(data,')]),
  row('enforced', 'Booking commits the initial state for the request key and mints exactly one registration approval.',
    [at(model('Application'), 'def initialStateDatum ')], 'Enforced at booking',
    [booking('registration_approval(data),'), at(app('inception'), 'facts.aid == key,')]),
  row('enforced', 'The indexed booking evidence belongs to the request and initial datum being approved.',
    [at(model('InceptionPrefix'), 'def issue '), at(model('Application'), 'def bookingOpening '), {...book,note:'key-level premise'}],
    'Enforced for the indexed attestation', [booking('attested('), issue('expect Some(output) = list.at(tx.outputs, entry.request_index)'), issue('list.all(names, fn(name)')], [576]),
  {...row('enforced', 'Name a booking attestation by the hash of the claim: the tag, the application, the output index, the initial datum and the deposit.',
    [at(model('BookingAttestationName'), 'def NamesBookings '), at(model('Attestation'), 'def FaithfulNames ')],
    'Enforced: an entry whose attestation is minted under another name is refused', [issue('pub fn attestation_name('), issue('pub fn attested(')], [875]),
    january: {coverage: 'enforced', status: 'Enforced at the application mint; the January model states the name only as an abstract digest of the claim',
      sites: [issue('pub fn attestation_name(')]}},
  row('missing', 'Register only an ordinary inception with structurally decoded type, sequence, identifier and signed fields.',
    inception, 'not enforced structurally; the existing predicate compares slices', [reg('if !slice_matches(e.event_bytes, e.off_t'), reg('RegistrationInvalid(E3SequenceMismatch)')], [291,320]),
  row('missing', 'An ordinary inception has no prior digest, witness cuts or witness additions.',
    inception, 'not enforced structurally by the retained registration reader', [reg('pub fn event_binding(')], [291,590]),
  row('enforced', 'The initial controller keys are nonempty and distinct; the initial witnesses are distinct.',
    inception, 'Enforced on the decoded key material', [threshold('if list.is_empty(keys)'),threshold('} else if list.length(list.unique(keys))'),datum('} else if list.length(list.unique(witnesses))')]),
  row('missing', 'Derive a basic prefix from the sole signing key; require numeric signing threshold one.',
    prefix('def OpeningReads.binding '), 'not enforced; the booking issuer requires a digest identifier',
    [issue('expect Some(digest) = aid_digest(aid)'), reg('RegistrationInvalid(E2AidMismatch)')], [590]),
  row('missing', 'A non-transferable basic inception has no next keys, initial witnesses or signed seals.',
    prefix('def OpeningReads.binding '), 'not enforced; basic-prefix registration is unavailable', [issue('expect Some(digest) = aid_digest(aid)')], [590]),
  row('partial', 'For a self-addressing prefix, derive the identifier from the same original signed body.',
    prefix('def OpeningReads.binding '), 'Partial: E-code digest verification and token binding; structural decoding and other admitted digest codes remain open',
    [at('onchain/validators/hash_proof.ak','expect blake3.verify('), issue('let proof_name = proof_token_name(')], [291,590]),
  row('partial', 'Match current and next keys and thresholds, witness list and receipt threshold to the initial datum.',
    [at(model('InceptionPrefix'),'def verify '),at(model('ApplicationInceptionPrefix'),'def verify '),{...book,note:'initial state facts only'}],
    'Partial: the predicate compares all six projections; structural field identity remains open',
    [reg('RegistrationInvalid(E4CurKeysMismatch)'),reg('RegistrationInvalid(E9ToadMismatch)')], [291,590]),
  row('enforced', 'Verify the current controller quorum on the signed inception and the distinct witness receipts for that body.',
    inception, 'Enforced on the supplied event bytes in the registration predicate',
    [reg('let signed = verified_positions('),reg('let witnessed = verified_positions('),reg('let receipts_satisfied = if d.toad == 0')]),
  row('enforced', 'A zero signing threshold never authorizes a registration or advance, including with all signatures.',
    [dup('Threshold.satisfied')], 'Enforced by datum validation before acceptance; the bare quorum evaluator alone accepts zero',
    [datum('when threshold.well_formed(cur_keys'),threshold('if 1 <= m && m <= list.length(keys)'),threshold('Unweighted(m) -> list.length(valid) >= m')], [596]),
  row('enforced', 'Bound the declared next threshold by the available commitments and each individual weight by one.',
    next, 'Enforced for the flat F18 numeric/weighted domain; width and overweight refusal apply at registration and advance',
    [datum('when threshold.well_formed(next_keys'),threshold('if 1 <= m && m <= list.length(keys)'),threshold('} else if num > den {')], [595]),
  row('missing', 'A future numeric zero permits an empty next list, including ordinary abandonment; zero can also accompany a digest at inception.',
    [dup('rotationValid'),...inception], 'not enforced as an admission rule; the next-key codec refuses these valid declarations',
    [datum('when threshold.well_formed(next_keys'),threshold('if list.is_empty(keys)'),threshold('if 1 <= m && m <= list.length(keys)')], [590,591]),
  row('partial', 'Each declared weighted next clause must reach one, including the members of a nested group.',
    next, 'Partial: F18 sums flat clauses. Its weight type has no nested group', [threshold('Valid -> check_clause_sums(clauses)'),threshold('pub type Weight {')], [573,595]),
  row('partial', 'A weighted rule with a nested group whose members total less than one is refused at admission, current and next alike, whatever another key could do on its own.',
    [at(model('Duplicity'), 'def Weight.earnable '), at(model('Duplicity'), 'def clauseAdmitted '), dup('Threshold.satisfied')], 'Partial: F18 sums flat clauses. Its weight type has no nested group', [threshold('Valid -> check_clause_sums(clauses)'),threshold('pub type Weight {')], [573,595]),
  row('enforced', 'A rotation proves its own signing quorum and the predecessor’s next quorum over revealed keys.',
    [dup('signingValid')], 'Enforced on the ordinary advance path', [adv('AdvanceInvalid(Eq6CurrentQuorumUnsatisfied)'),adv('spent.next_threshold,')]),
  row('partial', 'Advance reads a structurally decoded ordinary rotation, bound to the same AID and later native sequence.',
    [dup('rotationValid')], 'Partial: sequence and AID checks exist; structural event type remains open',
    [at(ck('advance'),'if !slice_matches(e.event_bytes, e.off_t'),adv('} else if !(new.seq == spent.seq + 1')], [291,320]),
  row('enforced', 'Each cut removes a previous witness; additions are new and disjoint from cuts.',
    witness, 'Enforced at advance for membership, duplicate entries and overlap', [adv('AdvanceInvalid(EqW1CutInvalid)'),adv('AdvanceInvalid(EqW2AddInvalid)')], [598]),
  // This checkout's successor check is the stronger `key_state_after_rotation_well_formed`: it applies the same receipt threshold
  // rule (`toad_ok`, zero exactly when no witness remains) and admits the abandonment state, so the coverage is unchanged. The
  // January column keeps the published pin's `key_state_well_formed`.
  {...row('enforced', 'Derive the incoming witnesses and require a positive receipt threshold when the resulting set is nonempty.',
    witness, 'Enforced at advance; an empty result permits zero', [adv('when key_state_well_formed(new)'),datum('1 <= toad && toad <= wit_count'),at(ck('advance'),'if e.wit_receipts != []')], [598]),
    main: {sites: [adv('when key_state_after_rotation_well_formed(new) is {'),datum('1 <= toad && toad <= wit_count'),at(ck('advance'),'if e.wit_receipts != []')]}},
  row('enforced', 'Weighted threshold arithmetic accepts satisfiable unreduced weights and denominators above 2^32.',
    [dup('Weight.wellFormed')], 'Enforced: a weight is admitted in any representation (a positive denominator of any size, a numerator between zero and the denominator) and each clause must total at least one', [threshold('fn check_weights('),threshold('} else if num > den {'),threshold('fn check_clause_sums(')]),
  row('missing', 'Each rival rotation independently meets its next-rule width, weight and signing requirements against the common predecessor.',
    [dup('duplicity')], 'not enforced; the conviction predicate uses the installed tip quorum', [convict('} else if evidence.revealed_keys != tip.cur_keys'),convict('verified_positions(tip.cur_keys, evidence.event_bytes, evidence.ctrl_sigs)')], [573,595,596]),
  row('missing', 'Conviction derives the rival’s own witnesses, validates its cuts/additions, and tests its own receipt quorum.',
    [dup('duplicity')], 'not enforced; the conviction receipt check uses the tip witnesses and threshold',
    [convict('} else if count_receipts('),convict(') < tip.toad {')], [573,598]),
  row('missing', 'A valid same-position sibling can convict after abandonment; abandonment alone supplies no conflicting event.',
    [dup('duplicity')], 'not enforced over the model’s full sibling domain; the ordinary abandoning advance is also unavailable',
    [convict('} else if forward_agrees(tip, evidence)'),datum('when threshold.well_formed(next_keys')], [573,591]),
  row('missing', 'Compare distinct authenticated signed event identities for conviction.',
    [dup('duplicity')], 'not enforced; the predicate compares selected forward fields',
    [convict('fn forward_agrees(')], [573]),
  // The model has had this since #573; the validators judge a rival without any registry bound.
  {...row('missing', 'In a registry with a witness fault bound, a rival convicts only with receipts from the outgoing minimum of the earlier witnesses.',
    [at(model('WitnessQuorum'), 'def accepts '), dup('rotationValid')], 'not enforced; the conviction receipt check uses the spent tip’s witnesses and threshold and reads no fault bound',
    [convict('} else if count_receipts('), convict(') < tip.toad {')], [573]),
    january: {status: 'the January model asks no outgoing minimum, and no validator does', sites: []}},
  // The model has had this since #997; no validator does. January has no claim at all.
  {...row('partial', 'Any rotation the checkpoint would accept without the claim refutes it, whatever its number relative to the claimed one.',
    [at(model('Checkpoint'), 'def refute '), dup('rotationValid')], 'a claim is refuted by its own rotation, which at the claimed number must carry the recorded digest, or by one with a lower number; a different rotation at the claimed number or above it is refused',
    [at('onchain/validators/checkpoint_register.ak', 'new_sn < claim.sn'), at('onchain/validators/checkpoint_register.ak', 'new_sn == claim.sn'), at(ck('attest'), 'new_sn != at_sn ||')], [997]),
    january: {coverage: 'missing', status: 'the January source has no claim and no refutation of one', sites: []}},
  // The model has had this since #993; no consumer contract reads a signature.
  {...row('missing', 'Release a payment only on signatures of the checkpoint’s current keys, at its current threshold, over the text of that payment.',
    [at(model('PaymentAuthorization'), 'def released '), at(model('ConsumerIdentity'), 'def consumableHoldingB ')],
    'not enforced: the consumer check reads the checkpoint and verifies no signature',
    [at('onchain/lib/cardano_keri/consumer.ak', 'pub fn consumable_for_release(')], [993]),
    january: {coverage: 'missing', status: 'the January source releases on the checkpoint alone', sites: []}},
  // The model has had this since #1006; main's validator does not.
  {...row('missing', 'Refuse a transferable basic identifier, whatever its inception promises.',
    prefix('def OpeningReads.binding '), 'not enforced: the registration admits a D identifier whose sole current key is the identifier',
    [reg('} else if code == code_d {')], [1006]),
    january: {coverage: 'enforced', status: 'Enforced: the booking issuer requires a digest identifier',
      sites: [issue('expect Some(digest) = aid_digest(aid)'), reg('RegistrationInvalid(E2AidMismatch)')]}},
];

// Main's assessment where the December validators changed what a row says; January keeps the reviewed binding.
const onMain = {
  'A zero signing threshold never authorizes': {coverage: 'enforced', status: 'Enforced twice: the quorum evaluator itself refuses a numeric threshold below one or above the key count, and datum validation refuses it before acceptance',
    sites: [datum('when threshold.well_formed(cur_keys'), threshold('if 1 <= m && m <= list.length(keys)'), threshold('Unweighted(m) -> m >= 1 && m <= n && list.length(valid) >= m')]},
  'Register only an ordinary inception': {coverage: 'enforced', status: 'Enforced: the canonical inception is rebuilt from the datum and compared whole with the signed bytes; type, sequence and identifier are inside the comparison',
    sites: [reg('pub fn event_binding('), reg('|> bytearray.concat("_\\",\\"t\\":\\"icp\\"'), reg('|> bytearray.concat("\\",\\"s\\":")')]},
  'An ordinary inception has no prior digest': {coverage: 'enforced', status: 'Enforced by the rebuilt event, which has none of these fields',
    sites: [reg('pub fn event_binding('), reg('|> bytearray.concat(",\\"c\\":")')]},
  'Derive a basic prefix from the sole signing key': {coverage: 'enforced', status: 'Enforced at registration for B identifiers: the sole current key is the identifier under numeric threshold one; a D identifier is held to the same, and the row on transferable basic identifiers says that the model refuses it',
    sites: [reg('} else if code == code_d {'), at(ck('qualified'), 'pub fn identifier_parts(')]},
  'A non-transferable basic inception has no next keys': {coverage: 'enforced', status: 'Enforced at registration for B identifiers: empty next keys, witnesses and anchor',
    sites: [reg('} else if code == code_b {')]},
  'For a self-addressing prefix': {coverage: 'partial', status: 'Partial: the E identifier is the event\u2019s own digest, verified by blake3 over the dressed preimage at the proof mint (one chunk inline, or chunks bound to certificates); other admitted digest codes remain open',
    sites: [at(ck('own_digest'), 'Some((preimage, digest)) -> single_root(preimage) == digest'), reg('said == q.aid'), issue('let proof_name = proof_token_name(')]},
  'Match current and next keys': {coverage: 'enforced', status: 'Enforced: all six projections and the witness list are inside the rebuilt event, which is compared whole',
    sites: [reg('pub fn event_binding('), reg('|> bytearray.concat(list_json(q.cur_keys))'), reg('let after_toad = ')]},
  'A future numeric zero permits an empty next list': {coverage: 'enforced', status: 'Enforced at inception and at rotation: the empty next set with threshold zero is a valid declaration, and a rotation may create a state that declares no next keys; a checkpoint that declared no next keys cannot be advanced, as in the model\u2019s signing rule',
    sites: [datum('if next_keys == [] && next_threshold == Unweighted(0) {'), datum('pub fn key_state_after_rotation_well_formed(d: KeyStateView) -> DatumVerdict {'), adv('} else if spent.next_keys == [] ||')]},
  'Bound the declared next threshold by the available commitments': {coverage: 'enforced', status: 'Enforced for the declaration of an inception and of a rotation: the weights number at most the commitments, each weight, a group\u2019s outer and member fractions included, lies between zero and one with a positive denominator, each clause totals at least one; the rule a state authorizes with keeps the exact width, which counts a group\u2019s members',
    sites: [datum('threshold.next_declaration_well_formed(next_keys'), threshold('pub fn next_declaration_well_formed('), threshold('} else if sum_lengths(clauses) > list.length(keys) {')]},
  'Each declared weighted next clause must reach one': {coverage: 'enforced', status: 'Enforced at the declaration of an inception and of a rotation, including nested groups: the outer weights of each clause total at least one and so do the members of each group; the clauses need not partition the commitments, and a group\u2019s members count toward the width',
    sites: [threshold('pub fn next_declaration_well_formed('), threshold('Invalid(DeclarationWidth)'), threshold('fn clause_sum_ge_one('), threshold('Group { members, .. } -> sum_ge_one(members)'), threshold('pub type Weight {')]},
  'A weighted rule with a nested group whose members total less than one': {coverage: 'enforced', status: 'Enforced at admission, independent of the signers, on the paths that take a rule: the datum of an inception (current and next rule) and the declaration of the next rule; and at a rotation, where the transaction requires two mint policies and no order of execution between them is claimed: the second policy\u2019s datum transition (transition_ok) refuses a successor whose current or next rule is not admitted, and the first policy (signed_ok) evaluates the signatures and their contributions. Within each clause, whatever the keys that sign, the checks run in keripy\u2019s order: every group\u2019s members total at least one, then the outer weights of the clause, a group counted by its outer weight, total at least one; so a group that cannot earn its outer weight refuses the rule even when an independent key would satisfy the clause. Not enforced for the rules of a rival rotation at conviction: the conviction predicate uses the installed tip quorum (the rival rows below)',
    sites: [datum('when threshold.well_formed(cur_keys'), datum('threshold.next_declaration_well_formed(next_keys'), at(ck('split'), 'pub fn transition_ok('), at(ck('split'), 'when key_state_after_rotation_well_formed(new) is {'), at(ck('split'), 'pub fn signed_ok('), threshold('fn check_clause_sums('), threshold('fn clause_sum_ge_one('), threshold('Group { members, .. } -> sum_ge_one(members)')]},
  'Weighted threshold arithmetic accepts satisfiable unreduced weights': {coverage: 'enforced', status: 'Enforced: a weight is admitted in any representation (a positive denominator of any size, a numerator between zero and the denominator) and each clause must total at least one',
    sites: [threshold('fn check_weights('), threshold('} else if num > den {'), threshold('fn check_clause_sums(')]},
  'A rotation proves its own signing quorum': {coverage: 'enforced', status: 'Enforced on the ordinary advance and freeze paths, including the exact member width of a weighted prior declaration: a declaration of fewer weights than commitments, admitted at an inception, authorizes no rotation',
    sites: [adv('AdvanceInvalid(Eq6CurrentQuorumUnsatisfied)'), adv('} else if spent.next_keys == [] || !threshold.spans('), at(ck('threshold'), 'pub fn spans(')]},
  'Advance reads a structurally decoded ordinary rotation': {coverage: 'enforced', status: 'Enforced: the canonical rotation is rebuilt from the successor datum and the witness deltas and compared whole; sequence and identifier are inside the comparison',
    sites: [at(ck('advance'), 'pub fn event_binding('), at(ck('advance'), 'AdvanceEventInvalid(AEEventNotCanonical)'), adv('} else if !(new.seq == spent.seq + 1')]},
};
export const rules = baseRules.map(rule => {
  const key = Object.keys(onMain).find(k => rule.rule.startsWith(k));
  return key ? {...rule, main: onMain[key]} : rule;
});
