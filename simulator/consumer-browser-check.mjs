#!/usr/bin/env node
/* The shipped page is exercised through DOM controls, not a second UI model.
 * The check then turns itself red twice: with an empty corpus, and with a page that lacks one query of the corpus.
 * nix/consumer-browser.nix runs it with its Playwright and Chromium. */
import fs from 'node:fs';import path from 'node:path';import http from 'node:http';import assert from 'node:assert/strict';
import {each} from './gate-counts.mjs';
const {chromium}=await import(process.env.PLAYWRIGHT_MODULE||'playwright');
const root=path.resolve(import.meta.dirname,'..'),out=process.argv[2];if(!out)throw Error('screenshot directory required');fs.mkdirSync(out,{recursive:true});
const shipped=path.join(root,'simulator/checkpoint-simulator.html');
let served=null; // the page's text when a control serves a changed one
const server=http.createServer((req,res)=>{try{const file=path.resolve(root,'.'+decodeURIComponent(new URL(req.url,'http://localhost').pathname));if(!file.startsWith(root+'/'))throw Error('path');res.setHeader('Content-Type',file.endsWith('.html')?'text/html':file.endsWith('.js')?'text/javascript':'application/octet-stream');res.end(file===shipped&&served!==null?served:fs.readFileSync(file));}catch{res.statusCode=404;res.end('missing');}});
await new Promise(r=>server.listen(0,'127.0.0.1',r));
// no zygote: its forked children call capset, and the CI runners' service kills a process that does
const browser=await chromium.launch({channel:"chromium",headless:true,args:['--no-sandbox','--no-zygote'],...(process.env.CHROMIUM_EXECUTABLE?{executablePath:process.env.CHROMIUM_EXECUTABLE}:{})});
// every assertion the page must pass against a corpus; `shots` is the directory for its screenshots, none for a control
async function check(corpus,shots){
 assert(corpus.journey.length&&corpus.fields.length,'the committed corpus holds no query');
 const page=await browser.newPage({viewport:{width:1440,height:1000}}),errors=[];page.on('pageerror',e=>errors.push(e.message));
 await page.goto(`http://127.0.0.1:${server.address().port}/simulator/checkpoint-simulator.html?story=11`);await page.waitForFunction(()=>window.CKC);
 // first: a page that lacks a query stops its own script, and everything below would fail for that instead
 const names=c=>[...c.journey.map(frame=>frame.consumer.name),...c.fields.map(cell=>cell.name)];
 const held=names(await page.evaluate(()=>({journey:CKC.corpus.journey,fields:CKC.corpus.fields})));
 for(const name of names(corpus))assert(held.includes(name),`the page lacks the query «${name}» of the committed corpus`);
 assert.equal(await page.locator('#consumer-player').getAttribute('open'),'');
 const replay=await page.evaluate(()=>CKC.checkCorpus(CKC.corpus));
 const fieldNames=corpus.fields.map(cell=>cell.name);
 const expectedCount=corpus.journey.length+fieldNames.length;
 const checkCount=count=>assert.equal(count,expectedCount,'consumer query count differs from the committed corpus');
 checkCount(replay.queries);
 for(const [i,frame] of each('journey observations stepped',corpus.journey.entries())){
  const observed=await page.evaluate(()=>CKC.snapshot());
  assert.equal(observed.cursor,i);assert.deepEqual(observed.query,frame.consumer.query);assert.deepEqual(observed.result,frame.consumer.result);
  if(i+1<corpus.journey.length)await page.locator('#consumer-next').click();
 }
 assert(await page.locator('#consumer-next').isDisabled());
 assert.match(await page.locator('#consumer-story').textContent(),/burns the active asset/);
 await page.locator('#consumer-prev').click();assert.equal((await page.evaluate(()=>CKC.snapshot())).cursor,corpus.journey.length-2);
 const options=await page.locator('#consumer-case option').evaluateAll(xs=>xs.map(x=>x.value).filter(Boolean));
 assert.deepEqual(options,fieldNames,'consumer picker differs from the committed corpus');
 for(const cell of each('field queries picked',corpus.fields)){
  await page.locator('#consumer-case').selectOption(cell.name);
  const observed=await page.evaluate(()=>CKC.snapshot());
  assert.equal(observed.field,cell.name);assert.deepEqual(observed.query,cell.query);assert.deepEqual(observed.result,cell.result);
 }
 // One missed query and one repeated query must each fail the replay count check.
 for(const count of [replay.queries-1,replay.queries+1]){
  assert.throws(()=>checkCount(count),/consumer query count differs from the committed corpus/);
 }
 await page.locator('#consumer-case').selectOption('positive-anchor');
 const context=await page.locator('#consumer-context').textContent();
 await page.locator('#consumer-holding').evaluate(el=>{el.closest('details').open=true;});
 const q=await page.evaluate(()=>CKC.snapshot().query);q.holding.assets[0][1]=2;
 await page.locator('#consumer-holding').fill(JSON.stringify(q.holding));await page.locator('#consumer-try').click();
 assert.match(await page.locator('#consumer-result').textContent(),/refuses: quantity/);assert.equal(await page.locator('#consumer-context').textContent(),context);
 await page.locator('#consumer-holding').evaluate(el=>{el.closest('details').open=false;});
 await page.locator('#consumer-reset').click();await page.locator('#consumer-next').click();
 for(const [size,width,height]of [['desktop',1440,1000],['phone',390,844]]){
  await page.setViewportSize({width,height});
  for(const theme of ['light','dark']){
   await page.evaluate(t=>document.documentElement.setAttribute('data-theme',t),theme);
   await page.evaluate(()=>window.scrollTo(0,0));
   if(!shots)continue;
   if(size==='phone')await page.screenshot({path:path.join(shots,`${size}-${theme}.png`)});
   else await page.locator('#consumer-player').screenshot({path:path.join(shots,`${size}-${theme}.png`)});
   const overflow=await page.locator('#consumer-player').evaluate(e=>e.scrollWidth>e.clientWidth+2);assert.equal(overflow,false,`${size} panel overflow`);
  }
 }
 assert.equal(await page.locator('#consumer-properties').evaluate(e=>e.textContent.split('\n').length),27);assert.deepEqual(errors,[]);
 return {pageReplay:replay,journeyControls:corpus.journey.length,candidateControls:options.length,countControls:2,editedHolding:true,fixedContext:true,themes:2,viewports:2,pageErrors:errors};
}
// the check must be red, and for the reason named
async function refused(what,reason,corpus){
 await assert.rejects(check(corpus),error=>reason.test(error.message),what+' was not refused for '+reason);
 console.log(`control «${what}»: RED as expected`);
}
try{
 const corpus=JSON.parse(fs.readFileSync(path.join(root,'simulator/consumer-corpus.json'),'utf8'));
 console.log(JSON.stringify(await check(corpus,out)));
 await refused('an empty corpus',/holds no query/,{...corpus,journey:[],fields:[]});
 const html=fs.readFileSync(shipped,'utf8'),embedded=/^const CONSUMER_CORPUS=(.*);$/m.exec(html);
 assert(embedded,'the page embeds no consumer corpus');
 const fewer=JSON.parse(embedded[1]),dropped=fewer.fields.pop();
 served=html.replace(embedded[1],()=>JSON.stringify(fewer));
 await refused('a page lacking one query of the corpus',new RegExp('the page lacks the query «'+dropped.name+'»'),corpus);
}finally{await browser.close();await new Promise(r=>server.close(r));}
