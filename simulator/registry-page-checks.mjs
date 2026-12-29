#!/usr/bin/env node
/* Actual inline production code driven through the retained player controls. */
import assert from 'node:assert/strict';
import {readFileSync} from 'node:fs';
import {createWindow} from './checkpoint-simulator-minidom.mjs';
import {playStory} from './registry-simulator-backend.mjs';
import {equal,canonical} from './registry-economic-core.mjs';
import {checkScenario} from './registry-simulator-core.mjs';
import {parseScenarioDsl,scenarioToDsl} from './scenario-dsl.mjs';
import {each,executedAll} from './gate-counts.mjs';
const read=name=>readFileSync(new URL(name,import.meta.url),'utf8');
export function checkPage(html, exhaustive=true) {
  const w=createWindow(html,{search:'?selftest=1'}),d=w.document,$=id=>d.getElementById(id),RS=w.RS;
  assert.equal(w.__errors.length,0,w.__errors.map(e=>e.stack).join('\n'));
  assert(w.__selftest?.ok,'page selftest: '+JSON.stringify(w.__selftest));
  for(const id of each('page ids present',read('./registry-page-ids.txt').trim().split('\n')))assert($(id),'missing page id '+id);
  assert.equal(html.match(/<style>([\s\S]*?)<\/style>/)[1].trim(),read('./page-template/page.css').trim(),'shared stylesheet changed');
  const pick=id=>{$('story-picker').value=String(id);$('story-picker').dispatchEvent(new w.Event('change'));};
  pick(1);assert.equal(RS.app.story.id,1);assert(d.querySelector('#tree .node.punch .star'),'punchline');
  assert(d.querySelector('#next-moves .mover.spot .act.glow'),'story spotlight');
  assert(d.querySelector('#next-moves .mover.folded'),'folded cast');$('unfold').click();assert(!d.querySelector('#next-moves .mover.folded'));
  // the box of the drawing says what is presented: one line an entry, three at most, and how many there are
  const evidenceBox=where=>{
    const entries=Object.values(RS.cur().env).reduce((n,xs)=>n+xs.length,0);
    const [title,...lines]=[...d.querySelectorAll('#scene [data-obj="tray"] text')].map(t=>t.textContent);
    assert.equal(lines.length,Math.max(1,Math.min(3,entries)),`${where} evidence box: lines shown for ${entries} entries`);
    assert(!entries||title.includes(`${entries} entr`),`${where} evidence box: title «${title}» does not say it holds ${entries}`);
    assert(lines.every(line=>line.length<=52),`${where} evidence box: a line too long for the box: ${lines}`);
    return lines;
  };
  const played=RS.SCENARIOS.map(s=>s.id);
  let walked=0;
  if(exhaustive)for(const id of played) {
    walked++;pick(id);const expected=playStory(id);
    assert.equal($('tree').querySelectorAll('.node').length,expected.nodes.length,'node census');
    let exact=0;
    for(const node of each('story tree nodes clicked',expected.nodes)){d.querySelector(`#tree .node[data-node="${node.id}"]`).dispatchEvent(new w.Event('click'));
      assert.equal(RS.app.cursor,node.id,'tree click');
      evidenceBox(`story ${id}/${node.id}`);
      assert(equal(RS.cur().state,node.session.state),`story ${id}/${node.id} complete state`);
      assert(!d.querySelector('#ledger .broken'),`story ${id}/${node.id} broken property`);
      if(node.record){assert(d.querySelector('#ledger [data-id="T7"].lit'),`story ${id}/${node.id} no exact oracle match`);exact++;}
    }
    const unmatched=executedAll('story results matched against the oracle',expected.nodes.filter(n=>n.record).length,exact);assert(!unmatched.length,unmatched.join('; '));
  }
  pick(15);const fork=d.querySelector('#branches [data-fork="mixed-custody"]');assert(fork,'mixed custody continuation');fork.click();$('hist-last').click();
  assert.equal(RS.cur().state.terminations.length,0);assert.equal(RS.cur().state.trie.filter(([,l])=>l.known?.s==='terminal').length,2);
  const exported=RS.exportCurrentBranchDsl(),sc=parseScenarioDsl(exported).scenario;assert(checkScenario(sc).ok,'export full-result replay');
  RS.loadScenarioDsl(exported,'exported');assert(!/invalid|mismatch/.test($('dsl-diag').textContent),'export reload');
  // a pasted story may hold evidence that shows nothing: the first story with no signature and no mint where it
  // opens, and its own evidence kept for its step and forks, which replay as before
  const pasted=parseScenarioDsl(read('./registry-simulator-scenarios/01-alice-requests.dsl')).scenario,full=pasted.env;
  const emptied=structuredClone(Object.fromEntries(Object.entries(full).map(([kind,entries])=>[kind,entries.slice(0,1)])));
  emptied.convictions[0].comparison.rival.signatures=[];
  emptied.convictionTransactions[0].observation.transaction.mint=[];
  emptied.bookings[0].assets.mint=[];
  pasted.env=emptied;
  for(const part of [pasted.steps[0],...pasted.forks])part.env??=full;
  assert(checkScenario(pasted).ok,'the story with emptied evidence replays');
  RS.loadScenarioDsl(scenarioToDsl('registry',pasted),'emptied');
  assert(!/invalid|mismatch/.test($('dsl-diag').textContent),'emptied evidence loads: '+$('dsl-diag').textContent);
  assert(equal(RS.cur().env,emptied),'the page opens on the emptied evidence');
  const claimed=evidenceBox('emptied evidence').filter(line=>/signed|mint/.test(line));
  assert.deepEqual(claimed,[],'evidence box: a line says of an entry what it does not hold: '+claimed.join('; '));
  assert(!/signed/.test($('evbody').textContent),'evidence drawer: a rival with no signature is called signed');
  $('btn-reset').click();assert.equal(RS.app.nodes.length,1);
  // free play, one entry of each kind of evidence: no story step holds this
  for(const kind of each('kinds of evidence ticked',['convictions','convictionTransactions','bookings'])){
    const box=d.querySelector(`input[data-ev="${kind}"][data-aid="11"]`);
    if(!box.checked){box.checked=true;box.dispatchEvent(new w.Event('change'));}
  }
  assert.deepEqual(Object.values(RS.cur().env).map(xs=>xs.length),[1,1,1],'free play: one entry of each kind');
  assert.deepEqual(evidenceBox('free play').map(line=>line.split(' · ')[0]),['rival for AID 11','conviction transaction','booking transaction 100'],'free play: the box names each kind');
  $('btn-reset').click();assert.equal(RS.app.nodes.length,1);
  const ev=(actor,kind)=>{const btn=d.querySelector(`#next-moves .ev-quick[data-actor="${actor}"][data-ev="${kind}"]`);assert(btn,`evidence ${actor}/${kind}`);btn.click();};
  const move=(actor,kind)=>{const btn=d.querySelector(`#next-moves .act[data-actor="${actor}"][data-kind="${kind}"]`);assert(btn,`move ${actor}/${kind}`);btn.click();assert(!$('act-submit').disabled,'disabled submit');$('act-submit').click();assert(RS.node(RS.app.cursor).record?.result.ok,`refused ${kind}`);};
  ev('alice','bookings');move('alice','bookRegistration');move('hal','fold');
  assert.equal(RS.cur().state.carriers[0].convictedSpend,null);
  const live=canonical(RS.cur().state);$('slot-plusw').click();$('slot-plus1').click();assert.equal(canonical(RS.cur().state),live,'proposal clock changed state');
  assert(/Only a convicted carrier/.test($('refused-list').textContent),'unconvicted booking refusal explained');
  ev('cora','convictions');ev('cora','convictionTransactions');move('cora','convictCkpt');move('sam','bookTermination');
  assert.equal(RS.cur().state.terminations.length,1);move('hal','fold');assert.equal(RS.cur().state.trie[0][1].known.s,'terminal');
  assert.equal(RS.cur().state.carriers.length,0);assert.equal(RS.cur().state.terminations.length,0);
  pick('c:sweep');assert(! $('challenge').hidden);assert(!RS.app.challenge.won());assert(/convicted/.test($('challenge').textContent));
  const cb=d.querySelector('input[data-ev="convictions"][data-aid="11"]');assert(cb);cb.checked=true;cb.dispatchEvent(new w.Event('change'));
  const mint=d.querySelector('input[data-ev="convictionTransactions"][data-aid="11"]');
  if (!mint.checked) {mint.checked=true;mint.dispatchEvent(new w.Event('change'));}
  move('cora','convictCkpt');move('sam','bookTermination');assert(RS.app.challenge.won(),'conviction premise challenge');
  $('hist-first').click();assert.equal(RS.app.cursor,0);$('hist-last').click();$('hist-prev').click();$('hist-next').click();
  $('scrub').value='0';$('scrub').dispatchEvent(new w.Event('input'));assert.equal(RS.app.cursor,0);
  const theme=d.documentElement.dataset.theme;$('btn-theme').click();assert.notEqual(d.documentElement.dataset.theme,theme);
  assert($('scene').querySelectorAll('[data-obj]').length>=10,'scene entities');
  assert.equal(w.__errors.length,0,w.__errors.map(e=>e.stack).join('\n'));
  if(exhaustive){const short=executedAll('stories played on the page',played.length,walked);assert(!short.length,short.join('; '));}
  return {stories:played.length,fullJourney:'register/fold/unconvicted-booking-refused/convict/book/fold',dsl:'export/reload',controls:'tree/evidence/proposal-clock/challenge/theme'};
}
if(process.argv[1]===new URL(import.meta.url).pathname){try{console.log(JSON.stringify(checkPage(read('./registry-simulator.html'))));}catch(e){console.error(e.stack);process.exitCode=1;}}
