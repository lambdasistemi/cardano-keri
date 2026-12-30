// What kills each way of getting the outgoing quorum of a conviction wrong. Every row copies a
// definition out of the model's source, changes one literal site of the copy, and asks Lean that a
// named example changes its verdict. The changed definitions that the model's judgment calls are
// threaded through copies that take them as a parameter, and each such copy is pinned to the
// original. A site that is no longer found exactly once stops the run, so drift is not a kill.
//
// From lean/ after building the library:  node retained-parking/conviction-quorum-mutants.mjs [dir]
import assert from 'node:assert/strict';
import {spawnSync} from 'node:child_process';
import {readFileSync, writeFileSync, mkdtempSync} from 'node:fs';
import {tmpdir} from 'node:os';
import {join, resolve} from 'node:path';
const root = resolve(import.meta.dirname, '..');
const output = process.argv[2] || mkdtempSync(join(tmpdir(), 'conviction-quorum-'));
const read = file => readFileSync(join(root, 'CardanoKeri/' + file + '.lean'), 'utf8');

// The definition of `name` in `file`, renamed, with each [site, replacement] applied to the one
// place that holds the site.
function copy(file, name, renamed, ...edits) {
  const all = read(file);
  const start = all.indexOf('def ' + name + ' ');
  assert(start >= 0, file + ' declares no ' + name);
  let body = all.slice(start, all.indexOf('\n\n', start)).replace('def ' + name + ' ', 'def ' + renamed + ' ');
  for (const [site, replacement] of edits) {
    assert.equal(body.split(site).length, 2, renamed + ' must have one site: ' + site);
    body = body.replace(site, () => replacement);
  }
  return body + '\n';
}

const judgeType = 'WitnessProfile → Predecessor → SignedEvent → Bool';
const judgeArg = `(judge : ${judgeType})`;
const convictsWith = (...edits) => copy('CheckpointConviction', 'accepts', `convictsWith ${judgeArg}`,
  ['tip.profile.rotation previous rival', 'judge tip.profile previous rival'], ...edits);
const tipJudge = '(Tip → Rival → Bool)';

let source = `import CardanoKeri.ConvictionQuorumExamples
namespace CardanoKeri.Checkpoint.ConvictionQuorum.Mutants
open CardanoKeri Duplicity JointWitnessRotation
open CardanoKeri.CheckpointConviction (Tip Rival Comparison)
open CardanoKeri.Checkpoint.Examples (p deployment live rotatedLive)
open CardanoKeri.Application.InceptionPrefix (OpeningReads Kind)
set_option maxRecDepth 10000
set_option maxHeartbeats 2000000

`;
source += convictsWith();
source += copy('WitnessQuorum', 'WitnessProfile.rotation',
  'underWith (quorum : Policy → Predecessor → SignedEvent → Bool)', ['accepts policy', 'quorum policy']);
source += copy('WitnessQuorum', 'accepts', 'quorumWith (count : Predecessor → SignedEvent → List Nat)',
  ['outgoing prior candidate', 'count prior candidate']);
source += `
example : convictsWith WitnessProfile.rotation = CardanoKeri.CheckpointConviction.accepts := rfl
example : underWith CardanoKeri.JointWitnessRotation.accepts = WitnessProfile.rotation := by
  funext profile; cases profile <;> rfl
example : quorumWith outgoing = CardanoKeri.JointWitnessRotation.accepts := rfl

/-- The registry's own judgment, the one every row changes. -/
def honestTip (tip : Tip) (rival : Rival) : Bool := CardanoKeri.CheckpointConviction.accepts tip rival
def bounded : Tip := spent (.joint policy)

def newRoster := signed {writer.event with
  cuts := roster, adds := [20, 21, 22], witnessThreshold := 1,
  extension := [1], eventDigest := "new-roster"} [11] [20, 21, 22]
def handover := signed {writer.event with
  cuts := roster, adds := [20, 21, 22, 23], witnessThreshold := 1,
  eventDigest := "witnessed/handover"} [11] [10, 11, 12, 20]
def handed : Tip := (EventHistory.rotation history0 handover).datum.tip KeyEncoding.symbolic 1 (.joint policy)
def currentRoster := signed {writer.event with
  cuts := roster, adds := [20], witnessThreshold := 1,
  extension := [4], eventDigest := "current-roster"} [11] [20, 21, 22]
def lowThreshold := signed {writer.event with
  witnessThreshold := 1, extension := [5],
  eventDigest := "low-threshold"} [11] [10]
def oneShort := signed {writer.event with
  witnessThreshold := 1, extension := [6],
  eventDigest := "one-short"} [11] [12, 13]
def repeated := signed {writer.event with
  witnessThreshold := 1, extension := [7],
  eventDigest := "repeated"} [11] [12, 13, 13]
def otherBranch : SignedEvent := {attack with receipts := writer.receipts}
def unverified : SignedEvent :=
  let all := signed {writer.event with
    witnessThreshold := 1, extension := [8],
    eventDigest := "unverified"} [11] [11, 12, 13]
  {all with receipts := all.receipts.map fun r => if r.signer == 13 then {r with verified := false} else r}
def unsigned := signed {writer.event with extension := [9], eventDigest := "unsigned"} [] [10, 11, 12]
def shortRosterTip : Tip := {bounded with previous := some {prior with witnesses := [10, 11]}}
def shortRoster := signed {writer.event with
  witnessThreshold := 1, extension := [10],
  eventDigest := "short-roster"} [11] [10, 11]
def noBound : Comparison := CardanoKeri.CheckpointConviction.Fixtures.comparison 11 1 1
def noBoundPrior : Predecessor := ⟨11, 0, false, [11], .count 1, []⟩
`;

const ids = [];
// A row: its definitions, then probes as [what, honest, changed, honest verdict]. The changed verdict
// is always the other one.
function row(id, definitions, probes) {
  assert(!ids.includes(id), id + ' is used twice');
  ids.push(id);
  source += `\nnamespace ${id}\n${definitions}`;
  probes.forEach(([what, honest, changed, verdict], index) => {
    source += `#guard (${honest}) == ${verdict} && (${changed}) == ${!verdict}\n`;
    source += `#eval IO.println s!"${id} ${what} baseline={${honest}} mutant={${changed}}"\n`;
  });
  source += `end ${id}\n`;
}
// The two probes of a change to the shared quorum: the conviction, and the advance it also judges.
const both = (event, rule, verdict) => [
  ['conviction', `honestTip bounded ${event}`, `convictsWith (${rule}) bounded ${event}`, verdict],
  ['advance', `WitnessProfile.rotation (.joint policy) prior ${event}`, `(${rule}) (.joint policy) prior ${event}`, verdict],
];
const quorumRow = (id, event, verdict, ...edits) => row(id,
  copy('WitnessQuorum', 'accepts', 'changed', ...edits), both(event, 'underWith changed', verdict));
const countRow = (id, event, verdict, ...edits) => row(id,
  copy('WitnessQuorum', 'outgoing', 'changed', ...edits), both(event, 'underWith (quorumWith changed)', verdict));

row('judgedByTheOrdinaryRule',
  copy('CheckpointConviction', 'accepts', 'changed', ['tip.profile.rotation previous rival', 'Duplicity.rotationValid previous rival']),
  [['conviction', 'honestTip bounded attack', 'changed bounded attack', false]]);
quorumRow('quorumDroppedForBoth', 'attack', false,
  ['policy.required prior.witnesses.length ≤ (outgoing prior candidate).length', 'true']);

// The bound not carried into the rule: the advance is shown on the system's own rotation history.
row('boundNotCarriedIn',
  copy('WitnessQuorum', 'WitnessProfile.rotation', 'changed', ['| .joint policy => accepts policy', '| .joint _ => rotationValid']) +
  copy('Checkpoint', 'Sys.rotationHistory', `historyWith ${judgeArg}`,
    ['s.witnessProfile.rotation previous.datum.commitments event', 'judge s.witnessProfile previous.datum.commitments event']) +
  `example : historyWith WitnessProfile.rotation = Sys.rotationHistory := rfl
def offered : Env := {env attack 11 with rotationWriter := fun _ _ _ _ => some FiveWitnesses.handover}
`,
  [...both('attack', 'changed', false),
    ['history', '(FiveWitnesses.registered.rotationHistory offered 11 1).isSome',
      '(historyWith changed FiveWitnesses.registered offered 11 1).isSome', false]]);

countRow('countedOnTheRivalsOwnRoster', 'newRoster', false,
  ['prior.witnesses.filter', '(derivedWitnesses prior candidate.event).filter']);
row('countedOnTheCurrentRoster',
  copy('CheckpointConviction', 'accepts', 'changed', ['tip.profile.rotation previous rival',
    `(Duplicity.rotationValid previous rival && (match tip.profile with
        | .abandoned => true
        | .joint bound => decide (bound.required previous.witnesses.length ≤
            (tip.keys.witnesses.flatten.filter (Duplicity.verifiedSigners rival.event rival.receipts).contains).length)))`]),
  [['conviction', 'honestTip handed currentRoster', 'changed handed currentRoster', false]]);
quorumRow('theEventsOwnThreshold', 'lowThreshold', false,
  ['policy.required prior.witnesses.length', 'candidate.event.witnessThreshold']);
quorumRow('oneReceiptFewer', 'oneShort', false,
  ['policy.required prior.witnesses.length', 'policy.required prior.witnesses.length - 1']);
quorumRow('oneReceiptMore', 'rival', true,
  ['policy.required prior.witnesses.length', 'policy.required prior.witnesses.length + 1']);
countRow('aRepeatedReceiptCountedTwice', 'repeated', false,
  ['prior.witnesses.filter (verifiedSigners candidate.event candidate.receipts).contains',
    '((candidate.receipts.filter fun s => s.verified && decide (s.event = candidate.event)).map (·.signer)).filter prior.witnesses.contains']);
countRow('receiptsOverTheOtherBranchCounted', 'otherBranch', false,
  ['verifiedSigners candidate.event candidate.receipts', '((candidate.receipts.filter (·.verified)).map (·.signer)).eraseDups']);
countRow('anUnverifiedReceiptCounted', 'unverified', false,
  ['verifiedSigners candidate.event candidate.receipts',
    '((candidate.receipts.filter fun s => decide (s.event = candidate.event)).map (·.signer)).eraseDups']);
quorumRow('ordinaryValidityDropped', 'unsigned', false, ['rotationValid prior candidate &&', 'true &&']);

// The bound read from the evidence. The system check must refuse a tip that says there is no bound.
row('boundFromTheEvidence',
  copy('Checkpoint', 'Sys.comparisonMatchesWriter', 'changed',
    ['decide (comparison.tip.profile = s.witnessProfile)', 'true']) +
  `def unbound : Env := {env attack 11 with presentedSpend := fun _ _ => some ⟨⟨105, 0⟩, ⟨spent .abandoned, attack⟩⟩}
#guard honestTip (spent .abandoned) attack
`,
  [['system', '(committed attack).comparisonMatchesWriter unbound 11', 'changed (committed attack) unbound 11', false],
    ['another bound',
      'FiveWitnesses.committed.comparisonMatchesWriter (FiveWitnesses.env FiveWitnesses.rival (.joint ⟨0⟩) 11) 11',
      'changed FiveWitnesses.committed (FiveWitnesses.env FiveWitnesses.rival (.joint ⟨0⟩) 11) 11', false]]);
// Only whether there is a bound compared, not which: the case with five witnesses.
row('onlyTheKindOfRuleCompared',
  copy('Checkpoint', 'Sys.comparisonMatchesWriter', 'changed',
    ['decide (comparison.tip.profile = s.witnessProfile)',
      '(match comparison.tip.profile, s.witnessProfile with | .abandoned, .abandoned => true | .joint _, .joint _ => true | _, _ => false)']),
  [['another bound',
    'FiveWitnesses.committed.comparisonMatchesWriter (FiveWitnesses.env FiveWitnesses.rival (.joint ⟨0⟩) 11) 11',
    'changed FiveWitnesses.committed (FiveWitnesses.env FiveWitnesses.rival (.joint ⟨0⟩) 11) 11', false]]);
// The old roster read from the evidence, the rule left right: two receipts of two instead of three of four.
row('oldRosterFromTheEvidence',
  copy('CheckpointEventHistory', 'KeyReads.matchesDatum', 'changed', ['decide (tip.previous = datum.previous)', 'true']) +
  '#guard honestTip shortRosterTip shortRoster\n',
  [['system', 'KeyReads.symbolic.matchesDatum 11 1 history.datum shortRosterTip',
    'changed KeyReads.symbolic 11 1 history.datum shortRosterTip', false]]);
row('wholePredecessorReplaced',
  copy('CheckpointConviction', 'accepts', 'changed', ['tip.profile.rotation previous rival',
    'tip.profile.rotation ⟨tip.writer.aid, tip.writer.sn, false, tip.writer.nextKeys, tip.writer.nextThreshold, tip.keys.witnesses.flatten⟩ rival']),
  [['conviction', 'honestTip bounded rival', 'changed bounded rival', true]]);
row('noBoundTreatedAsABoundOfZero',
  copy('WitnessQuorum', 'WitnessProfile.rotation', 'changed (quorum : Policy → Predecessor → SignedEvent → Bool)',
    ['| .abandoned => rotationValid', '| .abandoned => quorum ⟨0⟩'], ['accepts policy', 'quorum policy']),
  [['conviction', 'honestTip noBound.tip noBound.rival',
    'convictsWith (changed CardanoKeri.JointWitnessRotation.accepts) noBound.tip noBound.rival', true],
  ['advance', 'WitnessProfile.rotation .abandoned noBoundPrior noBound.rival',
    'changed CardanoKeri.JointWitnessRotation.accepts .abandoned noBoundPrior noBound.rival', true]]);

// The kind of the event: without it an inception at the spent position would be a rival.
row('anInceptionMayBeARival',
  copy('Duplicity', 'rotationValid', 'changedValid', ['decide (signed.event.kind = .rotation) &&', 'true &&']) +
  copy('WitnessQuorum', 'accepts', 'changed', ['rotationValid prior candidate &&', 'changedValid prior candidate &&']),
  both('inceptionAsRival', 'underWith changed', false));

// A key that cannot rotate. The opening's binding is threaded through copies of the two
// definitions that read it.
// Spelled out: under CardanoKeri.Checkpoint the short name Evidence is the conviction rival.
const evidence = ['(e : Evidence)', '(e : CardanoKeri.Application.InceptionPrefix.Evidence)'];
const bindingType = 'OpeningReads → List UInt8 → Nat → CardanoKeri.Application.InceptionPrefix.Evidence → Kind → Bool';
source += `
` + copy('InceptionPrefixOpening', 'OpeningReads.accepts', `openingAcceptsWith (binding : ${bindingType})`,
  evidence, ['reads.binding bytes aid e k', 'binding reads bytes aid e k']);
source += copy('Checkpoint', 'Env.initialHistory', `openingWith (binding : ${bindingType})`,
  ['env.inceptionOpening.accepts bytes aid e k', 'openingAcceptsWith binding env.inceptionOpening bytes aid e k']);
source += `example : openingWith OpeningReads.binding = Env.initialHistory := rfl
`;
const openingRow = (id, event, witnesses, profile, ...edits) => {
  const honest = `((Sys.init deployment ${profile}).initialHistory (readsOf "B" ${event} ${witnesses}) 11 (some 777)).isSome`;
  row(id, copy('InceptionPrefixOpening', 'OpeningReads.binding', 'changed', evidence, ...edits),
    [['registration', honest,
      `((openingWith changed (readsOf "B" ${event} ${witnesses}) 11 (some 777)).filter
        ((Sys.init deployment ${profile}).witnessProfile.inception 11)).isSome`, false]]);
};
// The statement on conviction. The smallest edit under which the inception of a checkpoint is judged:
// the arm for a tip with no previous event. One edit is enough, since that arm reads no commitment.
row('aSecondInceptionIsJudged',
  copy('CheckpointConviction', 'accepts', 'changed', ['| none => false',
    '| none => tip.aid == rival.event.aid && tip.sn == rival.event.sn && decide (tip.writer.eventDigest ≠ rival.event.eventDigest)']),
  [['conviction', 'honestTip fixedKeyTip secondInception', 'changed fixedKeyTip secondInception', false]]);

openingRow('aFixedKeyMayNameWitnesses', 'fixedKeyWitnessed', 'roster', '(.joint policy)',
  [' && e.witnesses.isEmpty', '']);
openingRow('aFixedKeyMayPromiseAKey', 'fixedKeyPromising', '[]', '.abandoned',
  ['e.signed.event.nextKeys.isEmpty && ', '']);

// The control of the statement that the owner advances while the short rival is presented: in the
// same state and environment, with only the quorum dropped, a conviction edge leaves it. The judgment
// is threaded through the spend and the edge, and both copies are pinned to the originals.
source += '\nnamespace ControlOfTheRefusedRival\n';
source += copy('CheckpointConviction', 'Comparison.acceptsAt', `compareWith (judge : ${tipJudge})`,
  ['accepts comparison.tip comparison.rival', 'judge comparison.tip comparison.rival']);
source += copy('Checkpoint', 'Env.acceptsRival', `acceptsWith (judge : ${tipJudge})`,
  ['c.acceptsAt epoch sn', 'compareWith judge c epoch sn']);
source += copy('Checkpoint', 'stepFn', `stepWith (judge : ${tipJudge})`,
  ['env.acceptsRival l.epoch l.sn', 'acceptsWith judge env l.epoch l.sn']);
source += copy('CheckpointSystemHistory', 'ConvictionEdge', `edgeWith (judge : ${tipJudge})`,
  ['Step p (env aid) (.convict payee commitment) now (.checkpointLive live) flow (.checkpointConvicted key)',
    'stepWith judge p (env aid) (.convict payee commitment) now (.checkpointLive live) = some (flow, .checkpointConvicted key)']);
source += copy('WitnessQuorum', 'accepts', 'noQuorum',
  ['policy.required prior.witnesses.length ≤ (outgoing prior candidate).length', 'true']);
source += `
example : stepWith CardanoKeri.CheckpointConviction.accepts = stepFn := rfl
example (params env aid key before after) :
    edgeWith CardanoKeri.CheckpointConviction.accepts params env aid key before after ↔
      ConvictionEdge params env aid key before after := by
  simp only [edgeWith, ConvictionEdge,
    show stepWith CardanoKeri.CheckpointConviction.accepts = stepFn from rfl, T7_step_iff_stepFn]

def dropped : Tip → Rival → Bool := convictsWith (underWith noQuorum)
def payout : Flow := { refund := some {addr := rotatedLive.refundTo, b := rotatedLive.bHeld p, pool := rotatedLive.pool},
                       convictor := some {addr := 7, dreg := p.D} }
def after : Sys :=
  ((committed attack).set 11 (.checkpointConvicted rotatedLive.hash) none
    ((env attack 11).convictionSpend rotatedLive.epoch rotatedLive.sn)).retire pledge.marker

#guard (stepFn p (env attack 11) (.convict 7 pledge) 5 (.checkpointLive rotatedLive)).isNone
#guard (committed attack).comparisonMatchesWriter (env attack 11) 11
#guard stepWith dropped p (env attack 11) (.convict 7 pledge) 5 (.checkpointLive rotatedLive) ==
  some (payout, .checkpointConvicted rotatedLive.hash)
example : edgeWith dropped p (env attack) 11 rotatedLive.hash (committed attack) after :=
  ⟨rotatedLive, 5, 7, pledge, payout, rfl, rfl, by decide,
    ⟨by unfold Sys.revealOpen; decide, by decide⟩, rfl⟩
#eval IO.println "ControlOfTheRefusedRival honest=refused without-quorum=convicted"
end ControlOfTheRefusedRival

end CardanoKeri.Checkpoint.ConvictionQuorum.Mutants
`;

const file = join(resolve(output), 'ConvictionQuorumMutants.lean');
writeFileSync(file, source);
const result = spawnSync(process.env.LAKE_BIN || 'lake', ['env', 'lean', file], {cwd: root, encoding: 'utf8'});
process.stdout.write(result.stdout + result.stderr);
if (result.status !== 0) throw Error('Lean baseline/mutation check failed; see the named guard');
const reported = new Set(result.stdout.split('\n').filter(s => s.includes(' baseline=') && s.includes(' mutant='))
  .map(s => s.split(' ')[0]));
assert.deepEqual([...reported].sort(), [...ids].sort(), 'every row reports its verdicts');
assert(result.stdout.includes('without-quorum=convicted'), 'the control reports');
console.log(ids.length + ' changes of the outgoing quorum changed their specified verdicts.');
