/* Observations of the actual associated system corpus. These contracts
 * require SysReach or SysStep and therefore are not lamps on a bare local Step
 * session. The caller first verifies connected replay from Sys.init against
 * the Lean certificate producer; arbitrary uploaded states carry no premise. */
import {evidenceFor} from './checkpoint-system-core.mjs';
import {equal} from './registry-economic-core.mjs';
import {stateKind,leafOf,hasOutput,actionKind,entitles} from './checkpoint-simulator-core.mjs';
export const SYSTEM_THEOREMS=['T8_leaf_agrees_with_state','T8_edges_leave_the_leaf','T8_present_implies_registered','T8_leaf_states','T8_utxo_iff_active','T8_leaf_never_key_unknown_again','T8_mint_once','T8_sysstep_partition','sys_conviction_consumes_commitment','sys_conviction_after_opening_slot','commitment_closes_in_or_after_window',
  'registration_installs_booked_facts','local_event_uses_own_authorization','sys_step_keeps_deployment','sys_commitment_survives_key_state_step','sys_conviction_refused_for_other_deployment'];
const rowAt=(state,aid)=>state.aids.find(r=>equal(r.aid,aid))??{aid,state:'keyUnknown',leaf:'keyUnknown',status:'never-registered',origin:null,pending:null};
export function systemProperties(cell,result=cell.result) {
  const kind=Object.keys(cell.command)[0],command=cell.command[kind],before=cell.input;
  const after=result.ok?.state??before,old=rowAt(before,command.aid),next=rowAt(after,command.aid),accepted=!!result.ok;
  const rows={};
  const row=(name,premise,claim)=>{rows[name]={exhibited:premise,holds:!premise||claim(),by:[name],notes:[]};if(!rows[name].holds)rows[name].notes.push('sampled system conclusion differs');};
  row('T8_leaf_agrees_with_state',true,()=>after.aids.every(r=>r.leaf===leafOf(r.state)));
  const localKind=kind==='register'?'register':kind==='local'?actionKind(command.action):null;
  row('T8_edges_leave_the_leaf',accepted&&localKind!==null,()=>equal(before.aids.map(r=>[r.aid,r.leaf]),after.aids.map(r=>[r.aid,r.leaf]))===(localKind!=='register'));
  row('T8_present_implies_registered',after.aids.some(r=>r.state!=='keyUnknown'),()=>after.aids.every(r=>r.state==='keyUnknown'||r.leaf!=='keyUnknown'));
  row('T8_leaf_states',true,()=>after.aids.every(r=>(r.leaf==='keyActive')===hasOutput(r.state)&&(r.leaf!=='keyTerminal'||r.state==='keyTerminal')));
  row('T8_utxo_iff_active',true,()=>after.aids.every(r=>hasOutput(r.state)===(r.leaf==='keyActive')));
  row('T8_leaf_never_key_unknown_again',accepted&&before.aids.some(r=>r.leaf!=='keyUnknown'),()=>before.aids.every(r=>{const n=rowAt(after,r.aid);return(r.leaf==='keyUnknown'||n.leaf!=='keyUnknown')&&(r.leaf!=='keyTerminal'||n.leaf==='keyTerminal');}));
  row('registration_installs_booked_facts', accepted && kind === 'register', () => {
    const live = next.state.checkpointLive?.l;
    const booking = command.booking.request;
    const registry = command.context.parameters;
    return !!live && equal(next.origin.registrationRef, booking.reference) && equal(booking.key, command.aid) &&
      equal(live.bornAt, booking.submittedAt) && equal(live.refundTo, booking.refundAddress) &&
      BigInt(registry.D) === BigInt(cell.params.D) + BigInt(cell.params.B) &&
      BigInt(booking.carrierAda) === BigInt(registry.Mc) + BigInt(registry.D) + BigInt(live.pool);
  });
  row('local_event_uses_own_authorization', accepted && kind === 'local', () => {
    const evidence = evidenceFor(cell.env, command.aid);
    const live = old.state.checkpointLive?.l;
    if (localKind === 'poison') return !!live && evidence.quorum.some(([e]) => e === live.epoch);
    if (localKind !== 'rotate' && localKind !== 'freeze') return true;
    const action = command.action[localKind];
    return !!live && evidence.rotationTo.some(([e, sn, target]) =>
      e === live.epoch && sn === live.sn && target === action["sn'"]) &&
      (action.op !== 'deposit' || evidence.depositAuthorized.some(([e]) => e === live.epoch + 1));
  });
  row('T8_mint_once',accepted&&localKind==='register',()=>old.leaf==='keyUnknown');
  // The complete oracle result includes both value flows and every stored
  // origin/association field; success was constructed with the actual event.
  row('T8_sysstep_partition',accepted,()=>['register','local','book','complete','openCommitment','reveal','sweep'].includes(kind)&&equal(result,cell.result));
  // A live output that is convicted was convicted on an open
  // commitment naming this AID and this deployment, entitling its payee now; the step burnt it.
  const convicted=accepted&&kind==='local'&&stateKind(old.state)==='checkpointLive'&&stateKind(next.state)==='checkpointConvicted';
  row('sys_conviction_consumes_commitment',convicted,()=>{
    const c=command.action?.convict?.commitment,payee=command.action?.convict?.payee;
    return !!c&&before.commitments.some(o=>equal(o,c))&&equal(c.aid,command.aid)&&c.deployment===before.deployment&&
      !after.commitments.some(o=>o.marker===c.marker)&&
      entitles(evidenceFor(cell.env,command.aid),c,old.state.checkpointLive.l,payee,command.now,command.aid);
  });
  row('sys_conviction_after_opening_slot', convicted, () => {
    const action = command.action?.convict;
    return !!action && rows.sys_conviction_consumes_commitment.holds &&
      action.commitment.openedAt < command.now;
  });
  const closed = accepted ? before.commitments.filter(c => !after.commitments.some(n => n.marker === c.marker)) : [];
  row('commitment_closes_in_or_after_window', closed.length > 0, () => closed.every(c => {
    const inWindow = c.eligibleAfter <= command.now && command.now <= c.expiresAt;
    if (kind === 'reveal') return command.marker === c.marker && inWindow;
    if (kind === 'sweep') return command.marker === c.marker && c.expiresAt < command.now;
    return convicted && equal(command.action?.convict?.commitment, c) &&
      rows.sys_conviction_consumes_commitment.holds && inWindow;
  }));
  // Every step keeps the system's deployment.
  row('sys_step_keeps_deployment',accepted,()=>after.deployment===before.deployment);
  // A step that replaces a live output by a different one with the same key state (a
  // top-up, a freeze or a poison) opens and burns no commitment, and every open
  // commitment entitles its payee at the new output exactly when it did at the old.
  const live=s=>stateKind(s)==='checkpointLive'?s.checkpointLive.l:null,was=live(old.state),now=live(next.state);
  const kept=accepted&&kind==='local'&&!!was&&!!now&&!equal(was,now)&&was.epoch===now.epoch&&was.sn===now.sn&&before.commitments.length>0;
  // Three times per commitment; the row holds only when that many comparisons were made and all agreed.
  row('sys_commitment_survives_key_state_step',kept,()=>equal(after.commitments,before.commitments)&&
    before.commitments.flatMap(o=>[o.eligibleAfter,o.expiresAt,command.now].filter(t=>
      entitles(evidenceFor(cell.env,command.aid),o,now,o.payee,t,command.aid)===entitles(evidenceFor(cell.env,command.aid),o,was,o.payee,t,command.aid))).length===before.commitments.length*3);
  // A conviction revealing a commitment that names another deployment is refused.
  const revealed=kind==='local'&&actionKind(command.action)==='convict'?command.action.convict.commitment:null;
  row('sys_conviction_refused_for_other_deployment',!!revealed&&revealed.deployment!==before.deployment,()=>!accepted);
  return rows;
}
