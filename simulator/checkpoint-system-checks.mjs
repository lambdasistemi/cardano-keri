#!/usr/bin/env node
import {protectedTrace, rotationTrace} from './joint-witness-traces.mjs';
import {execFileSync} from 'node:child_process';
import {fileURLToPath} from 'node:url';
import assert from 'node:assert/strict';
import {readFileSync} from 'node:fs';
import {each} from './gate-counts.mjs';
import {newSystem,attemptSystem,checkSystemCorpus,validateCommand,replaySystem} from './checkpoint-system-core.mjs';
import {equal} from './registry-economic-core.mjs';
import {SYSTEM_THEOREMS,systemProperties} from './checkpoint-system-properties.mjs';
const corpus=JSON.parse(readFileSync(new URL('./checkpoint-system-corpus.json',import.meta.url)));
const report=checkSystemCorpus(corpus);assert.deepEqual(report,{cells:90,accepted:65,refused:25});
const first=corpus.traces[0].cells[0],initial=newSystem(first.params,first.env,corpus.traces[0].deployment);
const uncompared = structuredClone(first.env);
for (const [, local] of uncompared) local.duplicityAt = [];
assert.throws(() => newSystem(first.params, first.env, corpus.traces[0].deployment, 1), /invalid-system-wire:evidence-rule/,
  'a protected deployment takes no sample comparison');
const protectedRegistry = newSystem(first.params, uncompared, corpus.traces[0].deployment, 1);
assert.deepEqual(attemptSystem(protectedRegistry, first.command).record.result, {error: 'checkpoint-inception-writer-mismatch'}, 'a protected deployment cannot enroll the witnessless historical inception');
const registered=attemptSystem(initial,first.command).session;
assert.equal(initial.state.aids.length,0,'mutated initial state');
assert.throws(()=>{registered.state.aids[0].origin.environment.convictions.push({});},TypeError);
assert.throws(()=>attemptSystem(structuredClone(registered),first.command),/must-start-at-init/);
for(const trace of each('system traces replayed',corpus.traces))assert(equal(replaySystem(trace.cells[0].params,trace.cells[0].env,trace.deployment,trace.cells.map(c=>c.command),trace.maxEquivocators).state,trace.final));
// The bounded journey with one change to its stated comparison is refused before the first command: another number
// (both rules bounded, both asking three receipts), another word, and nothing stated.
const bounded = corpus.traces.find(t => t.name === 'bounded-conviction');
const planted = change => {
  const env = structuredClone(bounded.cells[0].env);
  change(env[0][1]);
  return () => newSystem(bounded.cells[0].params, env, bounded.deployment, bounded.maxEquivocators);
};
assert.doesNotThrow(planted(() => {}));
for (const [name, change] of each('planted comparisons', [
  ['another number', local => { local.stated[0].comparison.comparison.tip.profile.joint.policy.maxEquivocators = 0; }],
  ['another word', local => { local.stated[0].comparison.comparison.tip.profile = 'abandoned'; }],
  ['nothing stated', local => { delete local.stated; }],
])) assert.throws(planted(change), /invalid-system-wire:evidence-rule/, name);
const malformed=[
  x=>{x.register.context.extra=0;},
  x=>{x.register.context.environment.convictions[0].output.index=-1;},
  x=>{x.register.context.parameters.Mr=-1;},
  x=>{x.register.certificate.transaction.extra=true;},
  x=>{x.register.certificate.history[0].bookRegistration.booking.request.contents.lovelace=0.5;},
  x=>{x.register.now=Number.MAX_SAFE_INTEGER+1;},
  x=>{x.register.aid='11';},
  x=>{x.extra={};},
];
for(const mutate of each('malformed system commands',malformed)){const command=structuredClone(first.command);mutate(command);assert.throws(()=>validateCommand(command),/invalid|unsupported|noncanonical/);}
const injected=structuredClone(corpus.traces[0].cells.find(c=>c.name==='complete').command);
injected.complete.environment=first.command.register.context.environment;
assert.throws(()=>validateCommand(injected),/invalid-system-wire/,'completion cannot replace stored context');
const other=corpus.traces.find(t=>t.name==='same-context-other-request').cells.find(c=>c.name==='other-valid-fold-cannot-complete-this-request');
assert.equal(other.result.error,'checkpoint-receipt-mismatch');
const stored=corpus.traces.find(t=>t.name==='stored-origin-environment').cells.at(-1);assert.equal(stored.result.error,'keri-conviction-refused');
const shown=new Set();
for(const trace of each('system traces judged by the properties',corpus.traces))for(const cell of each('system cells judged',trace.cells))for(const[name,row]of each('system property rows',Object.entries(systemProperties(cell)))){assert(row.holds,name+': '+cell.name);if(row.exhibited)shown.add(name);}
assert.deepEqual([...shown].sort(),SYSTEM_THEOREMS.slice().sort(),'system property premise census');
const rotated=corpus.traces[0].cells.find(c=>c.name==='rotate'),bad=structuredClone(rotated.result);
bad.ok.state.aids[0].leaf='keyUnknown';
for(const name of each('leaf properties falsified',['T8_leaf_agrees_with_state','T8_edges_leave_the_leaf','T8_present_implies_registered','T8_leaf_states','T8_utxo_iff_active','T8_leaf_never_key_unknown_again','T8_sysstep_partition']))assert.equal(systemProperties(rotated,bad)[name].holds,false,'fabricated system conclusion '+name);
// A deliberately inconsistent input is a checker control only, not a Reach
// witness or a semantic mutation of the model.
const wrongOrigin=structuredClone(first);wrongOrigin.input.aids=[{...first.result.ok.state.aids[0],leaf:'keyActive'}];
assert.equal(systemProperties(wrongOrigin)['T8_mint_once'].holds,false,'fabricated mint premise check');
// A conviction whose commitment stays open, and a reveal before its window.
const convict=corpus.traces[0].cells.find(c=>c.name==='convict'),kept=structuredClone(convict.result);
kept.ok.state.commitments=convict.input.commitments;
assert.equal(systemProperties(convict,kept)['sys_conviction_consumes_commitment'].holds,false,'fabricated commitment burn check');
const reveal=corpus.traces.find(t=>t.name==='system-premises').cells.find(c=>c.name==='open-commitment');
const early=structuredClone(reveal);early.command={reveal:{marker:1,now:4}};early.input=reveal.result.ok.state;early.result={ok:{...reveal.result.ok,state:{...reveal.result.ok.state,commitments:[]}}};
assert.equal(systemProperties(early,early.result)['commitment_closes_in_or_after_window'].holds,false,'fabricated commitment window check');
// The same retired marker can result from a reveal at expiry or a later sweep.
const checkClosing = (command, expected, label) => {
  const cell = {...early, command};
  assert.equal(systemProperties(cell).commitment_closes_in_or_after_window.holds, expected, label);
};
checkClosing({reveal: {marker: 1, now: 10}}, true, 'reveal at slot 10 reaches the same retired state');
checkClosing({reveal: {marker: 1, now: 20}}, true, 'reveal at expiry');
checkClosing({sweep: {marker: 1, now: 21}}, true, 'sweep after expiry');
checkClosing({reveal: {marker: 1, now: 21}}, false, 'expired reveal');
checkClosing({sweep: {marker: 1, now: 20}}, false, 'sweep at expiry');
checkClosing({reveal: {marker: 2, now: 20}}, false, 'different marker');
const wrongSlot = structuredClone(convict);
wrongSlot.command.local.now = 21;
assert.equal(systemProperties(wrongSlot).commitment_closes_in_or_after_window.holds, false, 'expired conviction');
assert.equal(systemProperties(wrongSlot).sys_conviction_after_opening_slot.holds, false, 'entitlement at actual slot');
const beforeEligibility = structuredClone(convict);
beforeEligibility.command.local.now = convict.command.local.action.convict.commitment.eligibleAfter - 1;
const earlyConviction = systemProperties(beforeEligibility);
for (const name of each('properties judged before eligibility', ['commitment_closes_in_or_after_window', 'sys_conviction_after_opening_slot'])) {
  assert(earlyConviction[name].exhibited, name + ' checked the supplied conviction');
  assert.equal(earlyConviction[name].holds, false, name + ' refused the pre-eligibility slot');
}
// A step that changes the deployment, a top-up that burns an open commitment, a
// conviction accepted on a commitment of another deployment, and a conviction
// consuming a commitment in a system of another deployment.
const moved=structuredClone(rotated.result);moved.ok.state.deployment=rotated.input.deployment+1;
assert.equal(systemProperties(rotated,moved)['sys_step_keeps_deployment'].holds,false,'fabricated deployment change check');
const follows=corpus.traces.find(t=>t.name==='commitment-follows-the-key-state'),topUp=follows.cells.find(c=>c.name==='top-up');
assert.equal(systemProperties(topUp)['sys_commitment_survives_key_state_step'].exhibited,true,'the top-up runs with a commitment open');
const burnt=structuredClone(topUp.result);burnt.ok.state.commitments=[];
assert.equal(systemProperties(topUp,burnt)['sys_commitment_survives_key_state_step'].holds,false,'fabricated commitment survival check');
const elsewhere=corpus.traces.find(t=>t.name==='another-deployment'),foreign=elsewhere.cells.find(c=>c.name==='convict-with-the-other-deployment-commitment-refused');
assert.equal(foreign.result.error,'checkpoint-commitment-not-open');
assert.equal(systemProperties(foreign,elsewhere.cells.at(-1).result)['sys_conviction_refused_for_other_deployment'].holds,false,'fabricated other-deployment acceptance check');
const misplaced=structuredClone(convict);misplaced.input.deployment=convict.input.deployment+1;
assert.equal(systemProperties(misplaced)['sys_conviction_consumes_commitment'].holds,false,'fabricated commitment deployment check');
// The same commands in the other deployment: the first deployment's commitment convicts there no more.
const home=corpus.traces.find(t=>t.name==='another-deployment');
assert(replaySystem(home.cells[0].params,home.cells[0].env,corpus.traces[0].deployment,home.cells.slice(0,5).map(c=>c.command)).records.at(-1).result.ok,'the refused conviction is accepted in the commitment\'s own deployment');
const bookedFacts = 'registration_installs_booked_facts';
const differentBonds = {...first.params, B: first.params.B + 1};
const differentDeploymentTerms = newSystem(differentBonds, first.env, corpus.traces[0].deployment);
const bondResult = attemptSystem(differentDeploymentTerms, first.command).record.result;
assert.equal(bondResult.error, 'checkpoint-registration-facts-mismatch');
assert.equal(systemProperties({...first, params: differentBonds})[bookedFacts].holds, false);
for (const field of each('booked facts altered', ['bornAt', 'refundTo', 'pool'])) {
  const changed = structuredClone(first.result);
  changed.ok.state.aids[0].state.checkpointLive.l[field]++;
  assert.equal(systemProperties(first, changed)[bookedFacts].holds, false, field);
}
const scopeTrace = corpus.traces.find(trace => trace.name === 'identity-bound-authorizations');
for (const cell of each('foreign authorizations refused', scopeTrace.cells.filter(cell => cell.name.startsWith('foreign-')))) {
  assert.equal(cell.result.error, 'checkpoint-local-refused', cell.name);
  const fabricated = {ok: {state: cell.input}};
  assert.equal(systemProperties(cell, fabricated).local_event_uses_own_authorization.holds, false, cell.name);
}
const writerControl = (change, commands) => {
  const env = structuredClone(first.env);
  change(env[0][1].writers);
  return replaySystem(first.params, env, corpus.traces[0].deployment, commands).records.at(-1).result;
};
const registrationOnly = [first.command];
const firstRotation = [first.command, rotated.command];
assert.equal(writerControl(w => w.inceptions[0].datum++, registrationOnly).error, 'checkpoint-inception-writer-mismatch');
assert.equal(writerControl(w => w.inceptions[0].signed.signatures = [], registrationOnly).error, 'checkpoint-inception-writer-mismatch');
assert.equal(writerControl(w => w.rotations = [], firstRotation).error, 'checkpoint-rotation-writer-mismatch');
assert.equal(writerControl(w => w.rotations[0].signed.signatures = [], firstRotation).error, 'checkpoint-rotation-writer-mismatch');
const observed = writerControl(() => {}, firstRotation).ok.state.aids[0];
assert.deepEqual(observed.writer.rotation.previous, observed.origin.inception);
assert.equal(observed.writer.rotation.event.event.sn, observed.state.checkpointLive.l.sn);
// Each change describes an accepted last rotation. The conviction must still
// match that writer, including the witnesses accumulated along its history.
const journey = corpus.traces.find(trace => trace.name === 'retained-associated-completion');
const comparedPrefix = journey.cells.slice(0, journey.cells.findIndex(cell => cell.name === 'convict') + 1);
const beforeClosing = replaySystem(first.params, first.env, journey.deployment,
  comparedPrefix.slice(0, -1).map(cell => cell.command));
assert([...each('records before the closing step', beforeClosing.records)].every(record => record.result.ok));
assert.deepEqual(beforeClosing.state, convict.input);
const revealedAtTen = attemptSystem(beforeClosing, {reveal: {marker: 1, now: 10}}).record;
const sweptAtTwentyOne = attemptSystem(beforeClosing, {sweep: {marker: 1, now: 21}}).record;
assert(revealedAtTen.result.ok && sweptAtTwentyOne.result.ok);
assert.deepEqual(revealedAtTen.result.ok.state, sweptAtTwentyOne.result.ok.state);
assert.equal(revealedAtTen.command.reveal.now, 10);
assert.equal(sweptAtTwentyOne.command.sweep.now, 21);
assert.equal(attemptSystem(beforeClosing, beforeEligibility.command).record.result.error,
  'checkpoint-local-refused', 'conviction before eligibility');
assert(attemptSystem(beforeClosing, convict.command).record.result.ok, 'conviction at eligibility');
const writerChanges = {
  'current keys': event => event.keys.push(19),
  'current threshold': event => { event.threshold = {weighted: {clauses: [[{key: {weight: {numerator:1,denominator:1}}}]]}}; },
  'next keys': event => { event.nextKeys = [19]; },
  'next threshold': event => { event.nextThreshold = {count: {required: 0}}; },
  witnesses: event => { event.adds = [19, 20]; event.witnessThreshold = 1; },
  'witness threshold': event => { event.adds = [19, 20]; event.witnessThreshold = 2; }
};
for (const [field, change] of each('changed last rotations refused', Object.entries(writerChanges))) {
  const evidence = structuredClone(first.env);
  const signed = evidence[0][1].writers.rotations.at(-1).signed;
  change(signed.event);
  for (const signature of signed.signatures) signature.event = signed.event;
  if (signed.event.witnessThreshold > 0)
    signed.receipts = signed.event.adds.map(signer => ({signer, event: signed.event, verified: true}));
  const replay = replaySystem(first.params, evidence, journey.deployment, comparedPrefix.map(cell => cell.command));
  assert([...each('records before a changed writer', replay.records.slice(0, -1))].every(record => record.result.ok), field + ': changed writer must be reachable');
  assert.equal(replay.records.at(-1).result.error, 'checkpoint-rotation-writer-mismatch', field);
}
console.log(JSON.stringify({...report,schemaControls:malformed.length+1,immutableOrigin:true,initOnlySessions:true,systemProperties:shown.size,fabricatedCheckerControls:29}));

// Use the existing funded booking and rotation inputs with the signed histories
// exported by Lean. Rename the two identities bijectively to fit the booking.
const vectors = JSON.parse(readFileSync(new URL('../lean/joint-witness-vectors.json', import.meta.url)));
function runTrace(trace) {
  let current = newSystem(first.params, trace.cells[0].env, trace.deployment, trace.maxEquivocators);
  for (const cell of trace.cells) {
    const attempt = attemptSystem(current, cell.command);
    if (!attempt.record.result.ok) return false;
    current = attempt.session;
  }
  return true;
}
for (const row of each('joint-witness inceptions replayed', vectors.inceptions)) {
  assert.equal(runTrace(protectedTrace(corpus.traces[0], row.name, row.event, row.roster, [], 1)), row.enroll, row.name);
}
for (const row of each('joint-witness rotations replayed', vectors.rotations)) {
  assert.equal(runTrace(rotationTrace(corpus.traces[0], row)), row.replay, row.name);
}
console.log(`Joint-witness registry replay passed ${vectors.inceptions.length} inception and ${vectors.rotations.length} rotation histories.`);

const cli = fileURLToPath(new URL('./checkpoint-system-cli.mjs', import.meta.url));
for (const [name, bound, accepted] of each('command line traces replayed', [['second-with-three', '1', true], ['incoming-only', '1', false], ['complete-replacement', '9007199254740992', false]])) {
  const result = JSON.parse(execFileSync(process.execPath, [cli, '--trace', name, '--max-equivocators', bound]));
  assert.equal(String(result.state.maxEquivocators), bound);
  assert.equal(Boolean(result.records[1].result.ok), accepted);
  if (accepted) assert.equal(result.state.aids[0].state.checkpointLive.l.sn, 2);
}
