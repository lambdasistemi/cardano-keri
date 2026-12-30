#!/usr/bin/env node
/* Mutate an isolated executable definition; compilation failures are setup
 * failures. Each target is an actual previously emitted consumer query.
 * Every mutant of the list must be refused, the list is counted, and two changed
 * copies of this script must be red: one with an empty list, one whose only
 * mutant changes nothing.
 *
 *   node simulator/consumer-model-mutants.mjs <receipt directory>
 */
import fs from 'node:fs';import path from 'node:path';import assert from 'node:assert/strict';
import {spawn,spawnSync} from 'node:child_process';import {createHash} from 'node:crypto';
import {dirname} from 'node:path';import {fileURLToPath} from 'node:url';
import {equal} from './registry-economic-core.mjs';
import {countControls,each,executedAll,loopControls} from './gate-counts.mjs';
import {controlsOf} from './gate-count-controls.mjs';
const here=dirname(fileURLToPath(import.meta.url));
const root=path.resolve(here,'..'),leanRoot=path.join(root,'lean');
if(!process.argv[2])throw Error('receipt directory required');
const out=path.resolve(process.argv[2]),JOBS=6,started=Date.now();fs.mkdirSync(out,{recursive:true});
// the oleans the mutants and the probe import
const build=spawnSync(process.env.LAKE_BIN||'lake',['build','CardanoKeri.ConsumerFixtures','CardanoKeri.ConsumerWire'],{cwd:leanRoot,stdio:'inherit'});
if(build.status!==0)throw Error('SETUP-FAILED build');
const lean=process.env.LEAN_BIN||'lean',sha=s=>createHash('sha256').update(s).digest('hex');
const corpus=JSON.parse(fs.readFileSync(path.join(here,'consumer-corpus.json')));
const cells=[...corpus.fields,...corpus.journey.map(f=>f.consumer)];
const identity=fs.readFileSync(path.join(leanRoot,'CardanoKeri/ConsumerIdentity.lean'),'utf8');
const wire=fs.readFileSync(path.join(leanRoot,'CardanoKeri/ConsumerWire.lean'),'utf8');
const checkpoint=fs.readFileSync(path.join(leanRoot,'CardanoKeri/Checkpoint.lean'),'utf8');
const mutations=[
 ['network','authenticatedContextB','e.network == c.network','true','wrong-network'],
 ['release','authenticatedContextB','e.release == some c.release','true','unknown-release'],
 ...['applicationPolicy','applicationCredential','stateProgram','statePolicy'].map(field=>['release-'+field,'authenticatedContextB','e.release == some c.release',`(e.release.map (fun r => { r with ${field} := c.release.${field} })) == some c.release`,'release-'+({applicationPolicy:'application-policy',applicationCredential:'credential',stateProgram:'state-program',statePolicy:'state-policy'}[field])]),
 ['checkpoint-credential','authenticatedContextB','e.checkpointCredential == some c.checkpointCredential','true','unknown-checkpoint-credential'],
 ['credential','consumableHoldingB','o.credential == c.checkpointCredential','true','holding-credential'],
 ['quantity-zero','consumableHoldingB','AH.quantity o (representativeAsset i c) == 1','decide (AH.quantity o (representativeAsset i c) ≤ 1)','quantity-zero'],
 ['quantity-two','consumableHoldingB','AH.quantity o (representativeAsset i c) == 1','decide (AH.quantity o (representativeAsset i c) > 0)','quantity-two'],
 ['first-entry','consumableHoldingB','AH.quantity o (representativeAsset i c)','((o.assets.find? (fun entry => entry.1 == representativeAsset i c)).map (·.2)).getD 0','duplicate-entries'],
 ['policy','consumableHoldingB','AH.quantity o (representativeAsset i c)','((o.assets.filter (fun entry => entry.1.name == (representativeAsset i c).name)).map (·.2)).sum','wrong-policy'],
 ['name','consumableHoldingB','AH.quantity o (representativeAsset i c)','((o.assets.filter (fun entry => entry.1.policy == (representativeAsset i c).policy)).map (·.2)).sum','wrong-name'],
 ['datum-aid','consumableHoldingB','d.aid == c.aid','true','datum-other-aid'],
 ['datum-category','decoded','| _ => none','| _ => i.decode c.release 711','datum-root'],
 ['decoder','consumableHoldingB','| none => false','| none => true','datum-malformed'],
 ['frozen','consumableStateB','l.frozen == false','true','frozen','checkpoint'],
 ['poisoned','consumableStateB','l.poisoned == false','true','poisoned','checkpoint'],
 ['juvenility','consumableStateB','decide (l.bornAt + p.W ≤ now)','true','maturity-minus-one','checkpoint'],
 ['maturity-boundary','consumableStateB','decide (l.bornAt + p.W ≤ now)','decide (l.bornAt + p.W < now)','positive-anchor','checkpoint'],
 ['convicted','consumableStateB','| .checkpointConvicted _ => false','| .checkpointConvicted _ => true','checkpoint-convicted','checkpoint'],
 ['terminal','consumableStateB','| .keyUnknown | .keyTerminal => false','| .keyUnknown | .keyTerminal => true','key-terminal-datum','checkpoint'],
 ['key','representativeAsset','(i.keyOf c.aid)','(i.keyOf (c.aid + 1))','positive-anchor'],
 ['registry','representativeAsset','(registryAsset i c)','{ policy := c.release.statePolicy, name := 0 }','positive-anchor'],
 ['seed-transaction','registryAsset','c.seed','{ c.seed with tx := 0 }','positive-anchor'],
 ['seed-index','registryAsset','c.seed','{ c.seed with index := c.seed.index + 1 }','positive-anchor'],
];
const probe=`import CardanoKeri.ConsumerFixtures
import CardanoKeri.ConsumerWire
open Lean CardanoKeri.ConsumerIdentity CardanoKeri.ConsumerIdentity.Witness
def main : IO Unit := do
  let input ← (← IO.getStdin).getLine
  let result := do
    let q : Wire.Query ← Lean.fromJson? (← Json.parse input)
    Wire.execute resolveEconomics q
  IO.println (match result with
    | .ok verdict => Json.mkObj [("ok", toJson verdict)]
    | .error reason => Json.mkObj [("error", toJson reason)]).compress
`;
const base=path.join(out,'compiled-baseline');fs.cpSync(path.join(leanRoot,'.lake/build/lib/lean'),base,{recursive:true});
const results=[];
// compiles the definitions with one change and asks the probe for the target query's verdict
async function judge([id,site,needle,replacement,target,owner]){
 const dir=path.join(out,id);fs.mkdirSync(path.join(dir,'CardanoKeri'),{recursive:true});
 const replaced=new Set(['CardanoKeri/ConsumerIdentity.olean','CardanoKeri/ConsumerWire.olean',...(owner==='checkpoint'?['CardanoKeri/Checkpoint.olean']:[])]);
 for(const rel of fs.readdirSync(base,{recursive:true})){const src=path.join(base,rel);if(!fs.statSync(src).isFile()||!rel.endsWith('.olean')||replaced.has(rel))continue;const dest=path.join(dir,rel);fs.mkdirSync(path.dirname(dest),{recursive:true});fs.symlinkSync(src,dest);}
 let source=owner==='checkpoint'?checkpoint:identity;
 if(site){const start=source.indexOf('def '+site+' '),next=source.indexOf('\ndef ',start+1);assert(start>=0,id+':site');const section=source.slice(start,next<0?source.length:next);assert.equal(section.split(needle).length,2,id+':unique-site');source=source.slice(0,start)+section.replace(needle,replacement)+source.slice(next<0?source.length:next);}
 fs.writeFileSync(path.join(dir,'CardanoKeri/ConsumerIdentity.lean'),owner==='checkpoint'?identity:source);
 fs.writeFileSync(path.join(dir,'CardanoKeri/ConsumerWire.lean'),wire);
 if(owner==='checkpoint')fs.writeFileSync(path.join(dir,'CardanoKeri/Checkpoint.lean'),source);
 fs.writeFileSync(path.join(dir,'Probe.lean'),probe);
 const env={...process.env,LEAN_PATH:[dir,path.join(leanRoot,'.lake/packages/singular/.lake/build/lib/lean'),path.join(leanRoot,'.lake/build/lib/lean')].join(':')};
 const commands=[];
 const call=async(args,input)=>{const start=new Date().toISOString(),r=await run(args,{cwd:dir,env},input);const log=r.stdout+r.stderr;const logName='command-'+commands.length+'.log';fs.writeFileSync(path.join(dir,logName),log);commands.push({argv:[lean,...args],start,end:new Date().toISOString(),exit:r.status,log:logName,sha256:sha(log)});fs.writeFileSync(path.join(dir,'commands.json'),JSON.stringify(commands,null,2));return r;};
 for(const module of [...(owner==='checkpoint'?['Checkpoint']:[]),'ConsumerIdentity','ConsumerWire']){const r=await call(['-j1','-o','CardanoKeri/'+module+'.olean','CardanoKeri/'+module+'.lean']);if(r.status!==0)throw Error('SETUP-FAILED '+id+'/'+module);}
 const cell=cells.find(c=>c.name===target);assert(cell,id+':target');
 const r=await call(['-j1','--run','Probe.lean'],JSON.stringify(cell.query)+'\n');if(r.status!==0)throw Error('SETUP-FAILED '+id+'/probe');
 const actual=JSON.parse(r.stdout),killed=!equal(actual,cell.result);if(id==='baseline')assert(!killed,'baseline');else assert(killed,'SURVIVED '+id);
 const result={id,site,target,sourceSha256:sha(source),expected:cell.result,actual,result:id==='baseline'?'BASELINE-PASS':'KILLED'};results.push(result);fs.writeFileSync(path.join(out,'results.json'),JSON.stringify(results,null,2));console.log(JSON.stringify(result));
}
function run(args,options,input){
 return new Promise((resolve,reject)=>{const child=spawn(lean,args,options);let stdout='',stderr='';
  child.stdout.setEncoding('utf8').on('data',chunk=>{stdout+=chunk;});child.stderr.setEncoding('utf8').on('data',chunk=>{stderr+=chunk;});
  child.on('error',reject);child.on('close',status=>resolve({status,stdout,stderr}));child.stdin.end(input??'');});
}
await judge(['baseline',null,null,null,'positive-anchor']);
// the workers share one counted list; a refusal of one mutant does not stop the others
const waiting=each('consumer model mutants',mutations),failures=[];
await Promise.all(Array.from({length:JOBS},async()=>{
 for(const mutation of waiting)try{await judge(mutation);}catch(error){failures.push(error.message);}
}));
failures.push(...executedAll('consumer model mutants refused',mutations.length,results.filter(r=>r.result==='KILLED').length));
if(failures.length){console.error('RED: '+failures.join('\n'));process.exit(1);}
if(!process.argv.includes('--no-controls')){
 const args=name=>[path.join(out,'control-'+name),'--no-controls'];
 await countControls([...loopControls('consumer-model-mutants.mjs',{args:args('empty-list')}),
  ...controlsOf.consumerModelMutants.map(control=>({...control,args:args('changes-nothing')}))]);
}
console.log(`GREEN: ${mutations.length} consumer model mutants, each refused, in ${Math.round((Date.now()-started)/1000)} s`);
