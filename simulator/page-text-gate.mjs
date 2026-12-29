#!/usr/bin/env node
/* What the shipped simulator pages show, read at every step of every story: no object is printed as "[object …]".
 * The pages are the ones under docs/simulator. Each has its players here: a page with none is red, and so is a player
 * whose page is gone. Read at each step: the text of everything not hidden, the drawing included, what a canvas was asked
 * to write, the tooltips and the contents of the fields. Besides that settled text, every text given to the page since
 * the step before is searched too: an animation puts a card or a mark on screen and takes it away again.
 *
 *   node page-text-gate.mjs              read the pages
 *   node page-text-gate.mjs --selftest   and require a red for a step left unread and for an object planted in a page
 */
import assert from 'node:assert/strict';
import {readFileSync,readdirSync} from 'node:fs';
import {dirname,join} from 'node:path';
import {fileURLToPath} from 'node:url';
import {createWindow} from './checkpoint-simulator-minidom.mjs';
import {countControls,each,executedAll,loopControls} from './gate-counts.mjs';

const HERE=dirname(fileURLToPath(import.meta.url));
const PAGES=join(HERE,'..','docs','simulator');

/** The pieces of text a reader is shown under `element`. */
function shownText(element,out=[]){
  if(['script','style','template'].includes(element.localName)||element.hasAttribute('hidden'))return out;
  for(const name of ['title','aria-label','alt','placeholder'])if(element.getAttribute(name))out.push(element.getAttribute(name));
  if(['input','textarea'].includes(element.localName)&&!['checkbox','radio','range','hidden'].includes(element.type)&&element.value)out.push(element.value);
  if(element.__ctx)out.push(...element.__ctx.texts);
  for(const child of element.childNodes)if(child.nodeType===3)out.push(child.data);else shownText(child,out);
  return out;
}

// each player takes the page to every one of its steps, reads it there, and says how many steps it found
function stories({w,$,all,choose,read}){
  const ids=all('#story-picker option').map(option=>option.value).filter(value=>value&&!value.startsWith('c:'));
  let found=0;
  for(const id of each('stories read',ids)){
    choose('#story-picker',id);
    const nodes=all('#tree .node').map(node=>node.dataset.node);
    found+=nodes.length;
    for(const node of each('story steps read',nodes)){
      $(`#tree .node[data-node="${node}"]`).dispatchEvent(new w.Event('click'));
      read(`story ${id}, step ${node}`);
    }
  }
  return found;
}
function consumerObservations({w,choose,read}){
  const journey=w.CKC.corpus.journey.map((frame,n)=>n),variations=w.CKC.corpus.fields.map(cell=>cell.name);
  for(const n of each('consumer observations read',journey)){w.CKC.seek(n);read(`consumer observation ${n}`);}
  for(const name of each('consumer variations read',variations)){choose('#consumer-case',name);read(`consumer variation ${name}`);}
  return journey.length+variations.length;
}
function systemTraces({w,all,read}){
  const traces=all('#system-picker option').map(option=>Number(option.value));
  let found=0;
  for(const trace of each('system traces read',traces)){
    w.CKS.select(trace);
    const events=[0];
    while(!w.document.getElementById('system-next').disabled){w.document.getElementById('system-next').dispatchEvent(new w.Event('click'));events.push(events.length);}
    w.CKS.select(trace);
    found+=events.length;
    for(const event of each('system events read',events)){w.CKS.seek(event);read(`system trace ${trace}, event ${event}`);}
  }
  return found;
}
// a free play state holding one entry of each kind of evidence: no story step has it
function freePlayEvidence({w,$,choose,read}){
  choose('#story-picker','');
  for(const kind of each('kinds of evidence ticked',['convictions','convictionTransactions','bookings'])){
    const box=$(`input[data-ev="${kind}"][data-aid="11"]`);
    if(!box.checked){box.checked=true;box.dispatchEvent(new w.Event('change'));}
  }
  assert.deepEqual(Object.values(w.RS.cur().env).map(entries=>entries.length),[1,1,1],'free play: one entry of each kind of evidence');
  read('free play with one entry of each kind of evidence');
  return 1;
}
const PLAYERS={'index.html':[stories,consumerObservations,systemTraces],'registry/index.html':[stories,freePlayEvidence]};

/** Read one page at every step; the problems found, none when the page is clean. */
function readPage(page,html){
  const w=createWindow(html,{search:'?selftest=1',keepTexts:true}),d=w.document;
  const $=selector=>d.querySelector(selector),all=selector=>[...d.querySelectorAll(selector)];
  const choose=(selector,value)=>{$(selector).value=String(value);$(selector).dispatchEvent(new w.Event('change'));};
  let steps=0;
  const objects=[],undrawn=[];
  const read=where=>{
    const text=shownText(d.body),label=$('#scene text')?.textContent;
    if(!label||!text.includes(label))undrawn.push(where);
    const object=[...text,...d.given.splice(0)].find(piece=>piece.includes('[object'));
    if(object)objects.push({where,piece:object.trim().slice(0,160)});
    steps++;
  };
  let found=0;
  for(const player of each('players of a page',PLAYERS[page]))found+=player({w,$,all,choose,read});
  const problems=executedAll(`${page}: steps whose shown text was read`,found,steps);
  if(objects.length)problems.push(`${page}: ${objects.length} of ${steps} steps show an object, first at ${objects[0].where}: «${objects[0].piece}»`);
  if(undrawn.length)problems.push(`${page}: at ${undrawn.length} of ${steps} steps the drawing is not in what was read, first at ${undrawn[0]}`);
  if(w.__errors.length)problems.push(`${page}: the page raised ${w.__errors[0].message}`);
  return {steps,problems};
}

const read=page=>readFileSync(join(PAGES,page),'utf8');
// a fault planted in the text of a shipped page must be found there
function planted(page,needle,replacement){
  const html=read(page);
  assert.equal(html.split(needle).length,2,`control setup: ${page} holds one ${needle}`);
  const {problems}=readPage(page,html.replace(needle,()=>replacement));
  assert(problems.some(problem=>/steps show an object/.test(problem)),`object planted in ${page} at ${needle} was not found: ${problems.join('; ')}`);
}
async function selftest(){
  const faults=[
    ['the drawing','registry/index.html',"s('text',{class:'rlbl',x:x+14,y:34},title)","s('text',{class:'rlbl',x:x+14,y:34},title+{})"],
    ['a tooltip','index.html','title="the start"','title="[object Object]"'],
    ['a card on screen only during its animation','registry/index.html',"fly(card(label,dir<0),actor,'validator'","fly(card(''+r.action,dir<0),actor,'validator'"],
    ['a canvas','index.html',"ctx.fillText('step →', left, H - 6)","ctx.fillText('step →'+{}, left, H - 6)"],
  ];
  for(const [kind,page,needle,replacement] of each('planted objects',faults)){planted(page,needle,replacement);console.log(`planted control: an object in ${kind} of ${page}: RED as expected`);}
  const gate='page-text-gate.mjs';
  await countControls([...loopControls(gate,{modes:{'planted objects':['--selftest']}}),
    {name:'page text: a story left before its last step',script:gate,edits:[["read(`story ${id}, step ${node}`);\n","read(`story ${id}, step ${node}`);break;\n"]],reason:/story steps read: discovered \d+, executed 1/},
    {name:'page text: no step of a story read',script:gate,edits:[["      read(`story ${id}, step ${node}`);\n",""]],reason:/steps whose shown text was read: discovered \d+, executed \d+/},
    {name:'page text: the drawing skipped',script:gate,edits:[["'script','style',"+"'template'","'script','style','svg',"+"'template'"]],reason:/the drawing is not in what was read/},
  ],{jobs:6});
}

try{
  const shipped=readdirSync(PAGES,{recursive:true}).filter(name=>name.endsWith('.html')).sort();
  assert.deepEqual(shipped,Object.keys(PLAYERS).sort(),'the pages under docs/simulator and the pages this gate plays differ');
  const problems=[];
  for(const page of each('shipped pages read',shipped)){
    const result=readPage(page,read(page));
    console.log(`${page}: shown text read at ${result.steps} steps`);
    problems.push(...result.problems);
  }
  assert(!problems.length,problems.join('\n'));
  if(process.argv.includes('--selftest'))await selftest();
}catch(error){console.error(error.message);process.exitCode=1;}
