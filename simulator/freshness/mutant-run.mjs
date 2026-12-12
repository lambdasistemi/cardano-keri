#!/usr/bin/env node
// mutant-run.mjs <core.mjs> — runs the corpus parity check and every theorem row over a (mutated) core and prints one JSON line:
// { parity: <problems>, first: <the first problem>, red: [the rows that went red], steps }
import { pathToFileURL } from 'node:url';
import { checkCorpus } from './trace-gate.mjs';
import { loadStories, loadCorpus, evaluate, redRows, witnessRows } from './suite.mjs';

const M = await import(pathToFileURL(process.argv[2]).href);
const corpus = loadCorpus();
const parity = checkCorpus(M, corpus);
const stories = loadStories();
const ev = evaluate(M, corpus, stories);
// a row is red when it fails on a step, or when an existential row loses the capability it exhibits at its witness story
const red = [...new Set([...redRows(ev), ...witnessRows(M, ev, stories)])];
console.log(JSON.stringify({ parity: parity.problems.length, first: parity.problems[0] || '', red, steps: ev.steps }));
