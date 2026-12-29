#!/usr/bin/env node
/* The checkpoint page's own script shows the state the model is in, under the model's words.
 *
 * Shown: every step of every story is replayed in the built page and what the page shows is
 * compared with the state the model's core computes for that step.
 * Compared: the checkpoint machine has no step into keyTerminal, so no story draws that state. For
 * it, and for every other place, the words the page's own script compares with a state are read
 * from the built page and each must be one of the model's.
 * The old word of a renamed state is then planted in each place that names it, one at a time, and
 * one of the two must fail.
 */
import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';
import { createWindow } from './checkpoint-simulator-minidom.mjs';
import { playStory } from './checkpoint-simulator-backend.mjs';
import { STATE_WORDS, stateWord } from './checkpoint-simulator-core.mjs';

const read = name => readFileSync(new URL(name, import.meta.url), 'utf8');
const BEFORE = { keyUnknown: 'absent', keyTerminal: 'convicted' };

// The page's own script: the built page without the blocks the build writes from the sources,
// which are the blocks that are empty in the page template.
const generated = [...read('./page-template/page-template.html')
  .matchAll(/\/\* @@([A-Za-z:-]+)@@ \*\/\n\/\* @@\1:END@@ \*\//g)].map(m => m[1]);
assert(generated.length >= 5, 'the page template names no generated block');
const ownScript = html => generated.reduce((text, name) => {
  const from = text.indexOf(`/* @@${name}@@ */`), to = text.indexOf(`/* @@${name}:END@@ */`);
  assert(from >= 0 && to > from, 'the built page lacks the block ' + name);
  return text.slice(0, from) + text.slice(to);
}, html);

// Every word the page's own script compares with a state, or uses as the name of one.
function comparedWords(html) {
  const own = ownScript(html), found = [];
  const take = (text, re, ...groups) => { for (const m of text.matchAll(re)) for (const g of groups) found.push(m[g]); };
  take(own, /stateKind\([^()]*(?:\([^()]*\))?[^()]*\)\s*[!=]==\s*'([^']*)'/g, 1);
  // In the functions that hold a state in `k`; elsewhere `k` names actions and attributes.
  const holding = own.split(/^(?=function )/m)
    .filter(fn => /\bk = stateKind\(|const k of Object\.keys\(HUB\)/.test(fn));
  assert.equal(holding.length, 2, 'the functions that hold a state in k');
  for (const fn of holding) take(fn, /\bk [!=]== '([^']*)'/g, 1);
  const table = name => {
    const m = own.match(new RegExp(`^const ${name} = [\\s\\S]*?;$`, 'm'));
    assert(m, 'no table ' + name);
    return m[0];
  };
  take(table('HUB'), /(\w+): \[/g, 1);
  take(table('HUB_EDGES'), /\['(\w+)', '(\w+)', '[^']*'\]/g, 1, 2);
  take(table('RUNGS'), /\['(\w+)', '[^']*'\]/g, 1);
  return found;
}
const modelWords = [...Object.keys(STATE_WORDS), 'present'];
const strangers = html => comparedWords(html).filter(w => !modelWords.includes(w));

// Where what the page shows differs from the model; empty when they agree at every step.
function disagreements(html, stories) {
  const problems = [], seen = new Set();
  let steps = 0, offeredEvidence = 0, enabledEvidence = 0;
  const w = createWindow(html, { search: '' }), d = w.document;
  const $ = s => d.querySelector(s), all = s => [...d.querySelectorAll(s)];
  const picker = $('#story-picker');
  for (const [id, tree] of stories) {
    picker.value = String(id);
    picker.dispatchEvent(w.makeEvent('change'));
    for (const node of tree.nodes) {
      const chip = $(`#tree .node[data-node="${node.id}"]`);
      if (!chip) { problems.push(`story ${id} step ${node.id}: no chip`); continue; }
      chip.dispatchEvent(w.makeEvent('click'));
      steps++;
      const word = stateWord(node.session.params, node.session.state);
      seen.add(word);
      const unknown = word === 'keyUnknown';
      const expect = (ok, what) => { if (!ok) problems.push(`story ${id} step ${node.id} (${word}): ${what}`); };
      expect($('#state-name').textContent === STATE_WORDS[word], 'the state name');
      const lit = all('#hub rect.room.on');
      expect(lit.length === 1 && lit[0].dataset.state === word, 'the lit room');
      expect(all('#hub rect.room.sealed').map(r => r.dataset.state).join() === 'keyTerminal', 'the sealed room');
      expect(!all('#hub text').some(t => /undefined/.test(t.textContent)), 'a room without a name');
      const scene = $('#scene'), words = scene.textContent;
      expect(!!scene.querySelector('rect.utxo.absent') === unknown, 'the output drawn as absent');
      expect(!!scene.querySelector('polygon.token.absent') === unknown, 'the token drawn as absent');
      expect(words.includes('no token') === unknown, 'the token label');
      expect(words.includes('minted once') === unknown, 'the hint under an unminted token');
      offeredEvidence += all('#next-moves .ev-quick').length;
      enabledEvidence += all('#keri-acts .ev-quick').filter(b => !b.disabled).length;
    }
  }
  for (const word of Object.keys(STATE_WORDS)) {
    if (word !== 'keyTerminal' && !seen.has(word)) problems.push(`no story reaches ${word}`);
  }
  if (seen.has('keyTerminal')) problems.push('a story reaches keyTerminal: compare what it shows, as for the others');
  if (!offeredEvidence || !enabledEvidence) problems.push('no evidence control was ever offered');
  for (const e of w.__errors) problems.push('the page raised: ' + e.message);
  return { problems, steps };
}

const html = read('./checkpoint-simulator.html');
const played = [...createWindow(html, { search: '' }).document.querySelectorAll('#story-picker option')]
  .map(o => o.value).filter(v => /^\d+$/.test(v)).map(Number);
assert(played.length, 'the page lists no story');
const stories = played.map(id => [id, playStory(id)]);
const straight = disagreements(html, stories);
assert.deepEqual(straight.problems.slice(0, 8), [], 'the page disagrees with the model');
assert.deepEqual(strangers(html), [], "words compared with a state that are not the model's");

// The places that name a renamed state, in the page's own script.
const places = [];
for (const line of new Set(ownScript(html).split('\n').filter(l => /keyUnknown|keyTerminal/.test(l)))) {
  const at = html.indexOf('\n' + line + '\n');
  if (at < 0) continue; // a line cut at the edge of a generated block
  for (const m of line.matchAll(/keyUnknown|keyTerminal/g)) places.push({ at: at + 1 + m.index, word: m[0], line });
}
assert(places.length >= 10, `only ${places.length} places name a state: the reading of the page is broken`);
const unobserved = [], seenBy = { word: 0, shown: 0 };
for (const p of places) {
  const old = html.slice(0, p.at) + BEFORE[p.word] + html.slice(p.at + p.word.length);
  const byWord = strangers(old).length > 0;
  let shown;
  try { shown = disagreements(old, stories).problems.length > 0; } catch { shown = true; }
  if (byWord) seenBy.word++;
  if (shown) seenBy.shown++;
  if (!byWord && !shown) unobserved.push(`${p.word} in: ${p.line.trim().slice(0, 100)}`);
}
assert.deepEqual(unobserved, [], 'the old word planted here changes nothing this check sees');
console.log(`GREEN: ${straight.steps} steps of ${stories.length} stories show the model's state; ` +
  `${comparedWords(html).length} words compared with a state are the model's; the old word planted in each of ` +
  `${places.length} places turns this check red (by the word ${seenBy.word}, by what is shown ${seenBy.shown})`);
