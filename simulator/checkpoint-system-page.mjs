/* Page controller: actual connected certificates, separate from local play.
 * C/E/S/P are the byte-bound shared modules supplied by the page build. */
const element=id=>document.getElementById(id);
const picker=element('system-picker'),body=element('system-state'),editor=element('system-command');
let traceIndex=0,cursor=0,current=null,last=null;
const traces = [...SYSTEM_CORPUS.traces, ...JOINT_ROWS.map(row => rotationTrace(SYSTEM_CORPUS.traces[0], row))];
const boundInput = element('system-bound');
const selected=()=>traces[traceIndex];
const text=(id,value)=>{element(id).textContent=value;};
function rebuild() {
  const trace=selected(),first=trace.cells[0];
  const protectedMode = trace.maxEquivocators !== undefined;
  // A trace that states its comparisons states them under one bound.
  boundInput.disabled = !protectedMode || first.env.some(([, local]) => local.stated !== undefined);
  let bound;
  if (protectedMode) {
    try { bound = parseBound(boundInput.value); }
    catch (error) { text('system-result', error.message); return; }
  }
  current=S.newSystem(first.params,first.env,trace.deployment,bound);last=null;
  for(const cell of trace.cells.slice(0,cursor)) {
    const attempt=S.attemptSystem(current,cell.command);
    if(cell.result && !E.equal(attempt.record.result,cell.result))throw Error('system-page-oracle:'+cell.name);
    current=attempt.session;last={cell,result:attempt.record.result};
  }
  draw();
}
function draw() {
  const trace=selected(),cell=trace.cells[cursor];
  text('system-position',`${cursor} / ${trace.cells.length} events`);
  element('system-prev').disabled=cursor===0;element('system-next').disabled=!cell;
  const ledger=`Deployment ${current.state.deployment} · open commitments ${current.state.commitments.length?current.state.commitments.map(c=>`marker ${c.marker} (AID ${c.aid}, deployment ${c.deployment}, epoch ${c.keyState.epoch}, sequence ${c.keyState.sn})`).join("; "):"none"}\n\n`;
  body.textContent=current.state.aids.length?ledger+current.state.aids.map(row=>{
    const kind=C.stateKind(row.state),held=C.held(current.params,row.state);
    const key=kind==='checkpointLive'?row.state.checkpointLive.l:row.state[kind]?.h;
    const place=kind==='checkpointConvicted'?(row.pending?', asset with the termination request':', asset at the convicted checkpoint'):'';
    return `AID ${row.aid} · ${C.STATE_WORDS[C.stateWord(current.params,row.state)]} · registry ${{keyUnknown:'key unknown',keyActive:'key active',keyTerminal:'key terminal'}[row.leaf]} · reader answers ${row.status.replaceAll('-',' ')}${place}\n`+
      `Output ${C.hasOutput(row.state)?'retained':'absent'} · representative ${C.representativeHeld(row.state)} · key ${key?`epoch ${key.epoch}, sequence ${key.sn}`:'none'}\n`+
      `Bonds D=${held.dreg}, B=${held.b}; pool=${held.pool} · origin ${row.origin?'fixed by registration receipt':'none'} · pending request ${row.pending?JSON.stringify(row.pending.reference):'none'}`;
  }).join('\n\n'):`Sys.init of deployment ${current.state.deployment}: every AID's key is unknown, so a reader answers never registered for each; no origin or pending association.`;
  text('system-result',last?`${last.cell?.name??'Edited command'}: ${last.result.ok?'accepted':'refused: '+last.result.error}`:'Choose Next to deliver the actual registration receipt.');
  const rows=last?.cell?.result?P.systemProperties(last.cell,last.result):{};
  text('system-properties',Object.entries(rows).filter(([,r])=>r.exhibited).map(([n,r])=>(r.holds?'✓ ':'✗ ')+n).join('\n')||'No sampled system property is claimed before an event or for an edited command.');
  text('system-observation',JSON.stringify({state:current.state,checkpointFlow:last?.result.ok?.checkpointFlow??null,registryFlow:last?.result.ok?.registryFlow??null},null,2));
  editor.value=cell?JSON.stringify(cell.command,null,2):'';
}
for(const [i,trace] of traces.entries()) {
  const option=document.createElement('option');option.value=String(i);option.textContent=(trace.maxEquivocators === undefined ? 'Historical · ' : 'Protected · ') + trace.name.replaceAll('-',' ');picker.append(option);
}
picker.addEventListener('change',()=>{traceIndex=Number(picker.value);boundInput.value=String(selected().maxEquivocators ?? 0);cursor=0;rebuild();});
boundInput.addEventListener('change',()=>{cursor=0;rebuild();});
element('system-next').addEventListener('click',()=>{if(cursor<selected().cells.length){cursor++;rebuild();}});
element('system-prev').addEventListener('click',()=>{if(cursor){cursor--;rebuild();}});
element('system-reset').addEventListener('click',()=>{cursor=0;rebuild();});
element('system-try').addEventListener('click',()=>{
  try {const command=C.parseJsonExact(editor.value),out=S.attemptSystem(current,command);current=out.session;last={result:out.record.result};draw();}
  catch(error){text('system-result','Input unsupported: '+error.message);}
});
window.CKS={checkCorpus:S.checkSystemCorpus,corpus:SYSTEM_CORPUS,newSystem:S.newSystem,attempt:S.attemptSystem,
  select:index=>{if(!Number.isInteger(index)||index<0||index>=traces.length)throw Error('trace index');traceIndex=index;boundInput.value=String(selected().maxEquivocators ?? 0);picker.value=String(index);cursor=0;rebuild();},
  seek:index=>{if(!Number.isInteger(index)||index<0||index>selected().cells.length)throw Error('event index');cursor=index;rebuild();},
  snapshot:()=>structuredClone({trace:traceIndex,cursor,state:current.state,last}),properties:P.systemProperties};
rebuild();
