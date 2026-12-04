#!/usr/bin/env node
/* Command-line adapter for the same connected system histories as the page. */
import {readFileSync} from 'node:fs';
import {replaySystem} from './checkpoint-system-core.mjs';
import {parseJsonExact} from './checkpoint-simulator-core.mjs';
try {
  const args=process.argv.slice(2);
  if (args[0] !== '--trace' || ![2, 4].includes(args.length) ||
      (args.length === 4 && (args[2] !== '--max-equivocators' || !/^(0|[1-9]\d*)$/.test(args[3])))) {
    throw Error('usage: checkpoint-system-cli.mjs --trace NAME [--max-equivocators NATURAL]');
  }
  const bound = args.length === 4 ? parseJsonExact(args[3]) : undefined;
  const corpus=parseJsonExact(readFileSync(new URL('./checkpoint-system-corpus.json',import.meta.url),'utf8'));
  const trace=corpus.traces.find(t=>t.name===args[1]);if(!trace)throw Error('unknown system trace');
  const first=trace.cells[0],result=replaySystem(first.params,first.env,trace.deployment,trace.cells.map(c=>c.command),bound);
  console.log(JSON.stringify({name:trace.name,state:result.state,records:result.records}));
}catch(error){console.error(error.message);process.exitCode=1;}
