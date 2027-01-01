/* Finite certificate interpreter for Checkpoint's associated system events.
 * The oracle is CheckpointCertificate: successful Lean execution constructs an
 * actual SysStep witness. Public sessions start at Sys.init of one deployment and accept command
 * histories; an uploaded state cannot manufacture an origin or receipt.
 * Local Checkpoint integers retain that simulator's explicit safe-Number bound.
 * Registry values use exact wire integers. Schema errors are not model refusals. */
import * as C from './checkpoint-simulator-core.mjs';
import { nextRuleFits, registryAdmits, registryProfile } from './checkpoint-conviction.mjs';
import * as R from './registry-simulator-core.mjs';
import * as W from './registry-wire.mjs';
import * as E from './registry-economic-core.mjs';
const own=(x,k)=>Object.hasOwn(x,k);
function fields(x,names,path) {
  if(!x||typeof x!=='object'||Array.isArray(x)||Object.keys(x).length!==names.length||names.some(k=>!own(x,k)))throw Error('invalid-system-wire:'+path);
}
const nat=(x,path)=>{if(typeof E.toInternal(x)!=='bigint'||E.toInternal(x)<0n)throw Error('invalid-system-wire:'+path);};
const localNat=(x,path)=>{if(!C.isNat(x))throw Error('unsupported-checkpoint-integer:'+path);};
const require=(ok,reason)=>{if(!ok)throw new E.ModelRefusal(reason);};
function certificate(c) {
  fields(c,['history','unspent','transaction'],'certificate');
  if(!Array.isArray(c.history))throw Error('invalid-system-wire:history');
  c.history.forEach(W.validateAction);W.validateUtxo(c.unspent);W.validateEconomicTransaction(c.transaction);
}
export function validateCommand(command) {
  if(!command||typeof command!=='object'||Array.isArray(command)||Object.keys(command).length!==1)throw Error('invalid-system-wire:command');
  const kind=Object.keys(command)[0],a=command[kind];
  const keys={register:['aid','now','refund','pool','context','certificate','booking','index'],local:['aid','now','action'],book:['aid','booker','fee','history','booking'],complete:['aid','certificate'],
    openCommitment:['commitment'],reveal:['marker','now'],sweep:['marker','now']};
  if(!own(keys,kind))throw Error('invalid-system-wire:command-kind');fields(a,keys[kind],kind);
  if(kind==='openCommitment') {
    const probe=C.normalizeAction({convict:{payee:0,commitment:a.commitment}});
    if(!probe.ok)throw Error('invalid-system-wire:commitment:'+probe.reason+':'+probe.field);
    return command;
  }
  if(kind==='reveal'||kind==='sweep') {localNat(a.marker,'marker');localNat(a.now,'now');return command;}
  nat(a.aid,'aid');
  if(kind==='register') {
    ['now','refund','pool'].forEach(k=>localNat(a[k],k));localNat(a.index,'index');
    fields(a.context,['parameters','environment','configuration'],'context');
    W.validateParams(a.context.parameters);W.validateEnv(a.context.environment);W.validateConfig(a.context.configuration);
    certificate(a.certificate);W.validateRegistrationBooking(a.booking);
  } else if(kind==='local') {
    localNat(a.now,'now');const action=C.normalizeAction(a.action);if(!action.ok)throw Error('invalid-system-wire:local-action:'+action.reason);
  } else if(kind==='book') {
    nat(a.booker,'booker');nat(a.fee,'fee');W.validateTerminationBooking(a.booking);
    if(!Array.isArray(a.history))throw Error('invalid-system-wire:history');a.history.forEach(W.validateAction);
  } else certificate(a.certificate);
  return command;
}
// The status the lifecycle state of an identifier warrants (ReaderStatus.lifecycleStatus):
// what a reader answers on complete evidence that realizes the system.
export const statusOf=state=>({keyUnknown:'never-registered',checkpointLive:'checkpoint-live',checkpointConvicted:'checkpoint-convicted',keyTerminal:'key-terminal'})[C.stateKind(state)];
const contextOf=origin=>({parameters:origin.parameters,environment:origin.environment,configuration:origin.configuration});
function registryStep(context,state,action) {
  const r=R.stepFn(context.parameters,context.environment,action,state);
  if(r.error)throw new E.ModelRefusal(r.error);
  return r.ok;
}
function registryReplay(context,start,history) {
  return history.reduce((state,action)=>registryStep(context,state,action).state,start);
}
function replayFold(context,start,c) {
  const before=registryReplay(context,start,c.history);
  const result=registryStep(context,before,{fold:{expectedGen:before.gen,expectedPlugin:before.config.applicationPolicy,unspent:c.unspent,transaction:c.transaction}});
  return {before,...result,transaction:c.transaction};
}
function localStep(p,env,action,now,state,aid) {
  const result=C.step(p,env,action,now,state,aid);
  if(!result.ok&&['invalid-nat','invalid-params','invalid-state','invalid-action','invalid-evidence'].includes(result.reason))throw Error('unsupported-checkpoint-input:'+result.reason+':'+result.field);
  require(result.ok,'checkpoint-local-refused');return result;
}
const pendingAt=(state,ref)=>state.terminations.find(e=>E.equal(e.booking.request.reference,ref))??null;
const contains=(inputs,ref)=>inputs.some(i=>E.equal(i.ref,ref));
// The open commitments of the release's commitment program, listed by marker.
const openAt=(state,marker)=>state.commitments.find(c=>c.marker===marker)??null;
const withCommitments=(state,commitments)=>({...state,commitments:[...commitments].sort((x,y)=>x.marker-y.marker)});
const retire=(state,marker)=>withCommitments(state,state.commitments.filter(c=>c.marker!==marker));
function commitmentStep(state,kind,a) {
  if(kind==='openCommitment') {
    const c=a.commitment;
    require(openAt(state,c.marker)===null,'commitment-marker-taken');
    require(c.eligibleAfter===c.openedAt+1&&c.eligibleAfter<=c.expiresAt,'commitment-not-well-formed');
    return withCommitments(state,[...state.commitments,c]);
  }
  const c=openAt(state,a.marker);require(c!==null,'commitment-not-open');
  if(kind==='reveal')require(c.eligibleAfter<=a.now&&a.now<=c.expiresAt,'commitment-outside-window');
  else require(c.expiresAt<a.now,'commitment-not-expired');
  return retire(state,a.marker);
}
function validateWriterTable(table) {
  const invalid = () => { throw Error('invalid-system-wire:writer'); };
  const list = (xs, check) => { if (!Array.isArray(xs)) invalid(); xs.forEach(check); };
  const integer = x => localNat(x, 'writer');
  const bool = x => { if (typeof x !== 'boolean') invalid(); };
  function fraction(f) {
    fields(f, ['numerator','denominator'], 'fraction');
    integer(f.numerator);
    integer(f.denominator);
  }
  function threshold(t) {
    if (t?.count) {
      fields(t, ['count'], 'threshold');
      fields(t.count, ['required'], 'count');
      integer(t.count.required);
      return;
    }
    fields(t, ['weighted'], 'threshold');
    fields(t.weighted, ['clauses'], 'weighted');
    list(t.weighted.clauses, clause => list(clause, term => {
      if (term?.key) {
        fields(term, ['key'], 'weight');
        fields(term.key, ['weight'], 'key');
        fraction(term.key.weight);
      } else {
        fields(term, ['group'], 'weight');
        fields(term.group, ['weight','members'], 'group');
        fraction(term.group.weight);
        list(term.group.members, fraction);
      }
    }));
  }
  function content(e) {
    fields(e, ['aid','sn','kind','priorDigest','keys','threshold','nextKeys','nextThreshold',
      'cuts','adds','witnessThreshold','extension','eventDigest'], 'event');
    if (typeof e.eventDigest !== 'string') invalid();
    if (!['inception','rotation','interaction','delegatedInception','delegatedRotation'].includes(e.kind)) invalid();
    for (const k of ['aid','sn','priorDigest','witnessThreshold']) integer(e[k]);
    for (const k of ['keys','nextKeys','cuts','adds','extension']) list(e[k], integer);
    threshold(e.threshold);
    threshold(e.nextThreshold);
  }
  function signature(sig) {
    fields(sig, ['signer','event','verified'], 'signature');
    integer(sig.signer);
    content(sig.event);
    bool(sig.verified);
  }
  function signed(s) {
    fields(s, ['event','structureVerified','signatures','receipts'], 'signed-event');
    content(s.event);
    bool(s.structureVerified);
    list(s.signatures, signature);
    list(s.receipts, signature);
  }
  const hasPrefixes = own(table, 'prefixes');
  fields(table, hasPrefixes ? ['inceptions', 'rotations', 'prefixes'] : ['inceptions', 'rotations'], 'writers');
  if (hasPrefixes) {
    const {codes, digests} = table.prefixes;
    fields(table.prefixes, ['codes', 'digests'], 'prefixes');
    for (const [entries, key, value] of [
      [codes, integer, code => { if (typeof code !== 'string') invalid(); }],
      [digests, content, integer],
    ]) list(entries, pair => {
      if (!Array.isArray(pair) || pair.length !== 2) invalid();
      key(pair[0]);
      value(pair[1]);
    });
  }
  list(table.inceptions, row => {
    fields(row, ['aid','datum','signed','witnesses'], 'inception-row');
    integer(row.aid);
    integer(row.datum);
    signed(row.signed);
    list(row.witnesses, integer);
  });
  list(table.rotations, row => {
    fields(row, ['aid','epoch','sn','signed'], 'rotation-row');
    integer(row.aid);
    integer(row.epoch);
    integer(row.sn);
    signed(row.signed);
  });
}

function inceptionWriter(writers, aid, datum, maxEquivocators) {
  const row = writers.inceptions.find(r => E.equal(r.aid, aid) && E.equal(r.datum, datum));
  require(row, 'checkpoint-inception-writer-mismatch');
  const {signed, witnesses} = row;
  const e = signed.event;
  const receipts = C.verifiedSigners(e, signed.receipts);
  // Existing traces without a decoder table use digest identifiers, each row's bytes deriving the row's own.
  const code = writers.prefixes ? writers.prefixes.codes.find(([id]) => E.equal(id, aid))?.[1] : 'E';
  const basic = E.equal(e.keys, [aid]) && e.threshold.count?.required === 1;
  let bound = false;
  // A key that can rotate (D, 1AAB, 1AAD, 1AAJ) is refused (issue 1006): nothing binds it.
  if (['B', '1AAA', '1AAC', '1AAI'].includes(code))
    bound = basic && !e.nextKeys.length && !witnesses.length && !e.extension.length;
  if (['E', 'F', 'G', 'H', 'I', '0D', '0E', '0F', '0G'].includes(code)) {
    const derived = writers.prefixes
      ? writers.prefixes.digests.find(([body]) => body.eventDigest === e.eventDigest && E.equal(body, e))?.[1]
      : row.aid;
    bound = derived !== undefined && E.equal(derived, aid);
  }
  require((maxEquivocators === undefined || (e.witnessThreshold > 0 && e.witnessThreshold <= witnesses.length)) &&
    bound && nextRuleFits(e.nextThreshold, e.nextKeys.length) &&
    E.equal(e.aid, aid) && e.sn === 0 && e.kind === 'inception' && signed.structureVerified &&
    e.priorDigest === 0 && e.cuts.length === 0 && e.adds.length === 0 &&
    C.admittedWeights(e.threshold) && C.admittedWeights(e.nextThreshold) &&
    e.keys.length > 0 && new Set(e.keys).size === e.keys.length &&
    new Set(witnesses).size === witnesses.length &&
    C.thresholdSatisfied(e.threshold, e.keys, C.verifiedSigners(e, signed.signatures)) &&
    (e.witnessThreshold === 0 ? signed.receipts.length === 0 :
      witnesses.filter(w => receipts.includes(w)).length >= e.witnessThreshold),
    'checkpoint-inception-writer-mismatch');
  return {inception: {event: signed, witnesses}};
}

function commitments(datum) {
  const {aid, sn, nextKeys, nextThreshold} = datum.writer;
  return {aid, sn, delegated: false, nextKeys, nextThreshold, witnesses: datum.witnesses};
}

function advanceDatum(spent, event) {
  const previous = commitments(spent);
  return {writer: event, witnesses: C.derivedWitnesses(previous, event), previous};
}

// The live datum carries one predecessor. The conviction does not walk the log.
function matchesWriter(aid, epoch, datum, tip, maxEquivocators) {
  const last = datum.writer, keys = tip.keys;
  const singletonKeys = values => values.map(value => [value]);
  // The tip is one of this registry: it carries the rule the registry was created with.
  return E.equal(tip.profile, registryProfile(maxEquivocators)) && E.equal(tip.previous, datum.previous) && E.equal(tip.writer, last) &&
    E.equal(tip.aid, aid) && E.equal(tip.aid, last.aid) && tip.epoch === epoch && tip.sn === last.sn &&
    E.equal(keys.curKeys, singletonKeys(last.keys)) && E.equal(keys.curThreshold, last.threshold) &&
    E.equal(keys.nextKeys, singletonKeys(last.nextKeys)) && E.equal(keys.nextThreshold, last.nextThreshold) &&
    E.equal(keys.witnesses, singletonKeys(datum.witnesses)) && E.equal(keys.toad, last.witnessThreshold);
}

function rotationWriter(writers, row, action, maxEquivocators) {
  const kind = C.actionKind(action);
  if (kind !== 'rotate' && kind !== 'freeze') return row.writer;
  const target = action[kind]["sn'"];
  const live = row.state.checkpointLive.l;
  const last = row.writerDatum.writer;
  const next = writers.rotations.find(r => E.equal(r.aid, row.aid) && r.epoch === live.epoch &&
    r.sn === live.sn && r.signed.event.sn === target);
  const prior = commitments(row.writerDatum);
  require(last.sn === live.sn && next && registryAdmits(registryProfile(maxEquivocators), prior, next.signed), 'checkpoint-rotation-writer-mismatch');
  return kind === 'freeze' ? row.writer : {rotation: {previous: row.writer, event: next.signed}};
}

export function evidenceFor(table, aid) {
  return table.find(([subject]) => E.equal(subject, aid))?.[1] ??
    {rotationTo: [], depositAuthorized: [], quorum: [], duplicityAt: []};
}
function transition(p,table,state,command) {
  validateCommand(command);
  const kind=Object.keys(command)[0],a=command[kind];
  if(['openCommitment','reveal','sweep'].includes(kind))return {ok:{state:commitmentStep(state,kind,a),checkpointFlow:null,registryFlow:null}};
  const {writers = {inceptions: [], rotations: []}, ...env} = evidenceFor(table, a.aid);
  const row=state.aids.find(x=>E.equal(x.aid,a.aid))??{aid:a.aid,leaf:'keyUnknown',state:'keyUnknown',status:statusOf('keyUnknown'),origin:null,pending:null};
  let next=row,checkpointFlow=null,registryFlow=null;
  if(kind==='register') {
    require(row.leaf==='keyUnknown','checkpoint-registration-leaf');require(row.origin===null,'checkpoint-origin-already-bound');
    const local=localStep(p,env,{register:{refund:a.refund,pool0:a.pool}},a.now,row.state,a.aid);
    const receipt=replayFold(a.context,R.init(a.context.configuration),a.certificate);
    const binding=receipt.state.bindings.find(([aid])=>E.equal(aid,a.aid));require(!!binding,'checkpoint-registration-alias-missing');
    const output=receipt.transaction.outputs[a.index];require(!!output,'checkpoint-registration-output-missing');
    const booking = E.toInternal(a.booking.request);
    const registry = E.toInternal(a.context.parameters);
    require(booking.submittedAt === BigInt(a.now) && booking.refundAddress === BigInt(a.refund) &&
      registry.D === BigInt(p.D) + BigInt(p.B) && booking.carrierAda === registry.Mc + registry.D + BigInt(a.pool),
      'checkpoint-registration-facts-mismatch');
    const before=E.toInternal(receipt.before),tx=E.toInternal(receipt.transaction);
    const world={registry:{config:before.config,trie:before.trie,held:before.carriers.map(c=>c.original)},pending:before.registrations,terminations:before.terminations.map(e=>e.booking),treasury:before.treasury};
    const selected=E.foldMembers(world,tx).some(m=>m.kind==='registration'&&E.equal(m.booking,a.booking));
    require(selected&&E.equal(a.booking.request.key,a.aid)&&E.equal(output.singularTags,[E.singularTag(E.toInternal(receipt.before.config),E.toInternal(a.aid))])&&E.equal(output.output.address,a.booking.request.destination)&&E.equal(output.output.datumValue,a.booking.request.datum)&&E.equal(output.output.lovelace,a.booking.request.carrierAda),'checkpoint-registration-delivery-mismatch');
    const writer = inceptionWriter(writers, a.aid, a.booking.request.datum, state.maxEquivocators);
    const origin={inception:writer,...a.context,registered:receipt.state,token:binding[1],registrationRef:a.booking.request.reference,carrierRef:{tx:receipt.transaction.identity,index:a.index}};
    next={aid:a.aid,leaf:C.leafOf(local.state),state:local.state,origin,writer,writerDatum:{writer:writer.inception.event.event,witnesses:writer.inception.witnesses,previous:null},conviction:null,pending:null};checkpointFlow=local.flow;registryFlow=receipt.flow;
  } else if(kind==='local') {
    require(C.actionKind(a.action)!=='register','checkpoint-registration-receipt-required');
    const local=localStep(p,env,a.action,a.now,row.state,a.aid);
    const writer = rotationWriter(writers, row, a.action, state.maxEquivocators);
    let conviction = null;
    // a conviction also reveals its commitment: open, for this AID and this deployment, then burnt
    if(C.actionKind(a.action)==='convict') {
      const {epoch, sn} = row.state.checkpointLive.l;
      conviction = C.observedSpend(env, a.aid, epoch, sn);
      require(conviction && matchesWriter(a.aid, epoch, row.writerDatum, conviction.comparison.tip, state.maxEquivocators), 'checkpoint-rotation-writer-mismatch');
      const c=a.action.convict.commitment;
      require(E.equal(openAt(state,c.marker),c)&&E.equal(c.aid,a.aid)&&c.deployment===state.deployment,'checkpoint-commitment-not-open');
      state=retire(state,c.marker);
    }
    const writerDatum = !local.state.checkpointLive ? null : writer === row.writer ? row.writerDatum :
      advanceDatum(row.writerDatum, writer.rotation.event.event);
    next={...row,writer,writerDatum,conviction,state:local.state,leaf:C.leafOf(local.state)};checkpointFlow=local.flow;
  } else if(kind==='book') {
    require(C.stateKind(row.state)==='checkpointConvicted','checkpoint-not-convicted');
    require(row.origin!==null,'checkpoint-origin-missing');require(row.pending===null,'checkpoint-already-associated');
    const context=contextOf(row.origin),before=registryReplay(context,row.origin.registered,a.history);
    const result=registryStep(context,before,{bookTermination:{aid:a.aid,booker:a.booker,fee:a.fee,booking:a.booking}});
    const entry=pendingAt(result.state,a.booking.request.reference);require(entry!==null,'checkpoint-booking-entry-missing');
    const {convictedReference, position, ...publicBooking} = a.booking;
    const expectedSpend = {reference: convictedReference, aid: a.aid, position: row.state.checkpointConvicted.h};
    const economicConviction = context.environment.convictions.find(c => E.equal(c.comparison.tip.aid, a.aid));
    require(row.conviction && E.equal(row.conviction.output, convictedReference) &&
      E.equal(row.conviction, economicConviction), 'checkpoint-booking-binding');
    require(E.equal(entry.booking,publicBooking)&&E.equal(entry.payload.aid,a.aid)&&E.equal(entry.payload.token,row.origin.token)&&E.equal(entry.payload.spend,expectedSpend),'checkpoint-booking-binding');
    next={...row,pending:{origin:row.origin,keyState:row.state.checkpointConvicted.h,reference:a.booking.request.reference,entry,booked:result.state}};registryFlow=result.flow;
  } else {
    const association=row.pending;require(association!==null,'checkpoint-association-missing');
    const receipt=replayFold(contextOf(association.origin),association.booked,a.certificate);
    const entry=pendingAt(receipt.before,association.reference);
    require(E.equal(row.state,{checkpointConvicted:{h:association.keyState}})&&E.equal(receipt.before.config,{...association.origin.registered.config,root:receipt.before.config.root})&&E.equal(entry,association.entry)&&entry!==null&&E.equal(entry.payload.aid,a.aid)&&E.equal(entry.payload.token,association.origin.token)&&contains(receipt.transaction.transaction.inputs,association.reference),'checkpoint-receipt-mismatch');
    next={...row,leaf:'keyTerminal',state:'keyTerminal',conviction:null,pending:null};registryFlow=receipt.flow;
  }
  next={...next,status:statusOf(next.state)};
  const aids=state.aids.some(x=>E.equal(x.aid,a.aid))?state.aids.map(x=>E.equal(x.aid,a.aid)?next:x):[...state.aids,next];
  return {ok:{state:{...state,aids},checkpointFlow,registryFlow}};
}
const sessions=new WeakSet();
function freeze(value) {if(value&&typeof value==='object'&&!Object.isFrozen(value)){Object.values(value).forEach(freeze);Object.freeze(value);}return value;}
function session(value) {const copy=freeze(structuredClone(value));sessions.add(copy);return copy;}
export function newSystem(params,env,deployment,maxEquivocators) {
  fields(params,['D','B','P','W'],'params');
  if (C.validateParams(params) || !Array.isArray(env)) throw Error('invalid-system-wire:checkpoint-context');
  for (const pair of env) {
    if (!Array.isArray(pair) || pair.length !== 2) throw Error('invalid-system-wire:evidence-row');
    const [aid, evidence] = pair;
    nat(aid, 'evidence-aid');
    const {writers, ...local} = evidence;
    if (writers !== undefined) validateWriterTable(writers);
    fields(local, ['mintTransactions','rotationTo','depositAuthorized','quorum','duplicityAt',
      ...(local.stated === undefined ? [] : ['stated'])], 'env');
    if (C.validateEnv(local)) throw Error('invalid-system-wire:checkpoint-context');
  }
  localNat(deployment,'deployment');
  if (maxEquivocators !== undefined) nat(maxEquivocators, 'maxEquivocators');
  // A comparison a table states is one of this system, at a position the table presents; a system with a bound has no
  // other, so every position it judges is stated.
  const rule = registryProfile(maxEquivocators);
  const at = (epoch, sn) => E.canonical(E.toInternal([epoch, sn]));
  for (const [, local] of env) {
    const stated = local.stated ?? [], presented = local.duplicityAt.map(([epoch, sn]) => at(epoch, sn));
    const ownRule = stated.every(row => E.equal(row.comparison.comparison.tip.profile, rule) && presented.includes(at(row.epoch, row.sn)));
    const complete = maxEquivocators === undefined || presented.every(position => stated.some(row => at(row.epoch, row.sn) === position));
    if (!ownRule || !complete) throw Error('invalid-system-wire:evidence-rule');
  }
  const state = {deployment, commitments: [], aids: []};
  if (maxEquivocators !== undefined) state.maxEquivocators = maxEquivocators;
  return session({params,env,state,records:[]});
}
export function attemptSystem(current,command) {
  if(!sessions.has(current))throw Error('system-session-must-start-at-init');
  let result;
  try{result=transition(current.params,current.env,current.state,command);}catch(error){if(!(error instanceof E.ModelRefusal))throw error;result={error:error.message};}
  const record={input:current.state,command,result};
  return {record,session:session({...current,state:result.ok?.state??current.state,records:[...current.records,record]})};
}
export function replaySystem(params,env,deployment,commands,maxEquivocators) {return commands.reduce((s,c)=>attemptSystem(s,c).session,newSystem(params,env,deployment,maxEquivocators));}
export function checkSystemCorpus(corpus) {
  if(corpus.schema!=='cardano-keri.checkpoint.system'||corpus.version!==3||corpus.traces.length!==12)throw Error('system-corpus-schema/roster');
  let cells=0,accepted=0,refused=0;
  for(const trace of corpus.traces) {
    if(!trace.cells.length)throw Error('empty-system-trace');
    let current=newSystem(trace.cells[0].params,trace.cells[0].env,trace.deployment,trace.maxEquivocators);
    if(!E.equal(current.state,trace.initial))throw Error('system-initial-mismatch');
    for(const cell of trace.cells) {
      if(!E.equal(current.state,cell.input)||!E.equal(current.params,cell.params)||!E.equal(current.env,cell.env))throw Error('system-disconnected:'+cell.name);
      const got=attemptSystem(current,cell.command);
      if(!E.equal(got.record.result,cell.result))throw Error('system-result-mismatch:'+cell.name+' '+E.canonical(got.record.result));
      current=got.session;cells++;cell.result.ok?accepted++:refused++;
    }
    if(!E.equal(current.state,trace.final))throw Error('system-final-mismatch');
  }
  return {cells,accepted,refused};
}
