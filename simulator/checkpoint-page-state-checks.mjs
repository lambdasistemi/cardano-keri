#!/usr/bin/env node
/* The checkpoint page's own script shows the state the model is in, under the model's words.
 *
 * Shown: every step of every story is replayed in the built page and what the page shows is
 * compared with the state the model's core computes for that step. The overview of the states as
 * rooms is read back by position: each room holds its own state's name, and the edges drawn are
 * the ones listed below, each with its label drawn at it. They are the seven steps the overview
 * draws, not every step of the model: a conviction can take a poisoned checkpoint to convicted
 * custody, and the page draws no arrow for that.
 * Compared: the checkpoint machine has no step into keyTerminal, so no story draws that state. For
 * it, and for every other place, the words the page's own script compares with a state are read
 * from the built page, in any quotes, and each must be one of the model's. The places that name a
 * renamed state are listed one by one below.
 * The old word of a renamed state is then planted in each place that names it, one at a time, and
 * one of the two must fail. Pages that are wrong while every word stays the model's are planted
 * too, and each must be refused by what it shows. Where no step of a story shows the difference,
 * the page must be refused by its words and places.
 */
import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';
import { createWindow } from './checkpoint-simulator-minidom.mjs';
import { playStory } from './checkpoint-simulator-backend.mjs';
import { STATE_WORDS, stateWord, liveOf } from './checkpoint-simulator-core.mjs';

const read = name => readFileSync(new URL(name, import.meta.url), 'utf8');
const BEFORE = { keyUnknown: 'absent', keyTerminal: 'convicted' };
// The places of the page's own script that name a renamed state: the function or table each stands
// in, and its word.
const PLACES = [
  ['RUNGS', 'keyUnknown'], ['RUNGS', 'keyTerminal'],
  ['drawScene', 'keyUnknown'], ['drawScene', 'keyTerminal'], ['drawScene', 'keyUnknown'], ['drawScene', 'keyUnknown'],
  ['drawScene', 'keyUnknown'], ['drawScene', 'keyTerminal'], ['drawScene', 'keyTerminal'],
  ['renderNext', 'keyTerminal'],
  ['HUB', 'keyUnknown'], ['HUB', 'keyTerminal'], ['HUB_EDGES', 'keyUnknown'], ['HUB_EDGES', 'keyTerminal'],
  ['renderHub', 'keyTerminal'], ['renderHub', 'keyTerminal'],
  ['renderCheckpoint', 'keyTerminal'], ['renderCast', 'keyTerminal'],
];
// What the overview must draw: one room a state, holding that state's name, and these edges.
const roomName = state => STATE_WORDS[state] + (state === 'keyTerminal' ? ' · sealed' : '');
const EDGES = [
  ['keyUnknown', 'live', 'register'], ['live', 'poisoned', 'poison'], ['poisoned', 'live', 'rotate'],
  ['live', 'frozen', 'freeze'], ['frozen', 'live', 'deposit'], ['live', 'checkpointConvicted', 'convict'],
  ['checkpointConvicted', 'keyTerminal', 'consuming fold'],
];
const ARROW = 'url(#hub-arrow)';
// How far from its arrow a label may be drawn, in the overview's own units.
const AT_ARROW = 14;

// The page's own script: the built page without the blocks the build writes from the sources,
// which are the blocks that are empty in the page template.
const generated = [...read('./page-template/page-template.html')
  .matchAll(/\/\* @@([A-Za-z:-]+)@@ \*\/\n\/\* @@\1:END@@ \*\//g)].map(m => m[1]);
assert(generated.length >= 5, 'the page template names no generated block');
const blocks = html => generated.map(name => {
  const from = html.indexOf(`/* @@${name}@@ */`), to = html.indexOf(`/* @@${name}:END@@ */`);
  assert(from >= 0 && to > from, 'the built page lacks the block ' + name);
  return [from, to];
}).sort((a, b) => a[0] - b[0]);
const ownScript = html => blocks(html).reduceRight((text, [from, to]) => text.slice(0, from) + text.slice(to), html);

// Every word the page's own script compares with a state, or uses as the name of one, in any quotes.
const QUOTE = '[\'"`]', WORD = QUOTE + '([^\'"`]*)' + QUOTE;
function comparedWords(html) {
  const own = ownScript(html), found = [];
  const take = (text, re, ...groups) => { for (const m of text.matchAll(re)) for (const g of groups) found.push(m[g]); };
  take(own, new RegExp('stateKind\\([^()]*(?:\\([^()]*\\))?[^()]*\\)\\s*[!=]==?\\s*' + WORD, 'g'), 1);
  // In the functions that hold a state in `k`; elsewhere `k` names actions and attributes.
  const holding = own.split(/^(?=function )/m)
    .filter(fn => /\bk = stateKind\(|const k of Object\.keys\(HUB\)/.test(fn));
  assert.equal(holding.length, 2, 'the functions that hold a state in k');
  for (const fn of holding) take(fn, new RegExp('\\bk [!=]==? ' + WORD, 'g'), 1);
  const table = name => {
    const m = own.match(new RegExp(`^const ${name} = [\\s\\S]*?;$`, 'm'));
    assert(m, 'no table ' + name);
    return m[0];
  };
  take(table('HUB'), new RegExp('(\\w+)' + QUOTE + '?: \\[', 'g'), 1);
  take(table('HUB_EDGES'), new RegExp('\\[' + WORD + ', ' + WORD + ', ' + WORD + '\\]', 'g'), 1, 2);
  take(table('RUNGS'), new RegExp('\\[' + WORD + ', ' + WORD + '\\]', 'g'), 1);
  return found;
}
const modelWords = [...Object.keys(STATE_WORDS), 'checkpointLive'];
const strangers = html => comparedWords(html).filter(w => !modelWords.includes(w));

// The places that name a renamed state, each with the top-level declaration it stands in.
function placesOf(html) {
  const cut = blocks(html);
  return [...html.matchAll(/keyUnknown|keyTerminal/g)]
    .filter(m => !cut.some(([from, to]) => m.index >= from && m.index < to))
    .map(m => {
      const before = html.slice(0, m.index);
      const owner = [...before.matchAll(/^(?:async )?(?:function|const|let) (\w+)/gm)].at(-1)?.[1];
      const line = before.slice(before.lastIndexOf('\n') + 1) + html.slice(m.index).split('\n', 1)[0];
      return { at: m.index, word: m[0], owner, line };
    });
}
// What differs between the places found and the places listed; empty when they are the same.
function misplaced(html) {
  const left = placesOf(html).map(p => `${p.owner} ${p.word}`), lost = [];
  for (const entry of PLACES.map(p => p.join(' '))) {
    const i = left.indexOf(entry);
    if (i < 0) lost.push(entry); else left.splice(i, 1);
  }
  return lost.length || left.length ? `places lost: ${lost.join(', ') || 'none'}; places more than listed: ${left.join(', ') || 'none'}` : '';
}

// The overview as drawn: the room a point lies in, the text of each room, and for each edge the
// rooms its two ends touch, the labels drawn at it and the arrow at its end. A label is drawn at
// the arrow nearest to it, when that one is close and no other is as near.
const distance = (x, y, [ax, ay, bx, by]) => {
  const dx = bx - ax, dy = by - ay, t = Math.max(0, Math.min(1, ((x - ax) * dx + (y - ay) * dy) / (dx * dx + dy * dy)));
  return Math.hypot(x - ax - t * dx, y - ay - t * dy);
};
function overview(all) {
  const num = (el, name) => Number(el.getAttribute(name));
  const rooms = all('#hub rect.room').map(r => ({ state: r.dataset.state, x: num(r, 'x'), y: num(r, 'y'), w: num(r, 'width'), h: num(r, 'height') }));
  const roomAt = (x, y, margin) => {
    const hit = rooms.filter(r => x >= r.x - margin && x <= r.x + r.w + margin && y >= r.y - margin && y <= r.y + r.h + margin);
    return hit.length === 1 ? hit[0].state : 'no single room';
  };
  const paths = all('#hub path.edge').map(path => {
    const ends = String(path.getAttribute('d')).match(/^M (\S+) (\S+) L (\S+) (\S+)$/);
    return { line: ends ? ends.slice(1).map(Number) : [NaN, NaN, NaN, NaN], marker: path.getAttribute('marker-end') };
  });
  const labels = all('#hub text.elbl').map(t => {
    const far = paths.map(p => distance(num(t, 'x'), num(t, 'y'), p.line)), near = Math.min(...far);
    return { text: t.textContent, at: near <= AT_ARROW && far.filter(f => f - near < 1).length === 1 ? far.indexOf(near) : -1 };
  });
  const names = all('#hub text')
    .filter(t => !t.classList.contains('elbl') && !t.classList.contains('hub-hint'))
    .map(t => [roomAt(num(t, 'x'), num(t, 'y'), 0), t.textContent]);
  // an end stops a little outside its room
  const edges = paths.map(({ line: [ax, ay, bx, by], marker }, i) =>
    [roomAt(ax, ay, 10), roomAt(bx, by, 10), labels.filter(l => l.at === i).map(l => l.text).join(' + '), marker]);
  return { rooms: rooms.map(r => r.state), names, edges, labels: labels.length };
}
const sorted = rows => JSON.stringify(rows.map(row => JSON.stringify(row)).sort());

// Where what the page shows differs from the model; empty when they agree at every step. A planted
// page needs only one disagreement, so `first` stops at the step that gives it.
function disagreements(html, stories, first = false) {
  const problems = [], seen = new Set();
  let steps = 0, offeredEvidence = 0, enabledEvidence = 0, recaps = 0;
  const w = createWindow(html, { search: '' }), d = w.document;
  const $ = s => d.querySelector(s), all = s => [...d.querySelectorAll(s)];
  const picker = $('#story-picker');
  for (const [id, tree] of stories) {
    picker.value = String(id);
    picker.dispatchEvent(w.makeEvent('change'));
    for (const node of tree.nodes) {
      if (first && problems.length) return { problems, steps };
      const chip = $(`#tree .node[data-node="${node.id}"]`);
      if (!chip) { problems.push(`story ${id} step ${node.id}: no chip`); continue; }
      $('#toast').textContent = '';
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
      const drawn = overview(all);
      expect(sorted(drawn.rooms) === sorted(Object.keys(STATE_WORDS)), 'the rooms drawn');
      expect(sorted(drawn.names) === sorted(Object.keys(STATE_WORDS).map(s => [s, roomName(s)])),
        'the names in the rooms: ' + JSON.stringify(drawn.names));
      expect(drawn.labels === EDGES.length && sorted(drawn.edges) === sorted(EDGES.map(e => [...e, ARROW])),
        'the edges drawn: ' + JSON.stringify(drawn.edges.map(e => e.slice(0, 3))));
      const poisoned = word !== 'poisoned' && liveOf(node.session.state)?.poisoned ? ' · poisoned' : '';
      expect(all('#scene text.state-word').map(t => t.textContent).join('|') === STATE_WORDS[word] + poisoned,
        'the state named in the drawing');
      expect(all('#where .state').map(e => e.textContent).join('|') === STATE_WORDS[word], 'the state in the summary line');
      // the one-line recap of a step that pays someone
      const said = $('#toast').textContent;
      if (said.includes(' · treasury ')) { recaps++; expect(said.split(' · ').includes(STATE_WORDS[word]), 'the state in the recap line'); }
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
  if (!recaps) problems.push('no recap line was ever written');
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

assert.equal(misplaced(html), '', "the places of the page's own script that name a renamed state");
const places = placesOf(html);
const unobserved = [], seenBy = { word: 0, shown: 0 };
for (const p of places) {
  const old = html.slice(0, p.at) + BEFORE[p.word] + html.slice(p.at + p.word.length);
  const byWord = strangers(old).length > 0;
  let shown;
  try { shown = disagreements(old, stories, true).problems.length > 0; } catch { shown = true; }
  if (byWord) seenBy.word++;
  if (shown) seenBy.shown++;
  if (!byWord && !shown) unobserved.push(`${p.word} in: ${p.line.trim().slice(0, 100)}`);
}
assert.deepEqual(unobserved, [], 'the old word planted here changes nothing this check sees');
// Wrong pages: the texts to change, each of which must be in the page once, what takes their place,
// and what the refusal must say. In the first list every compared word is still the model's, and
// only what the page shows can refuse them.
const SHOWN = [
  ['the lit room says Convicted', [['}, STATE_WORDS[k] + (k', "}, (on ? 'Convicted' : STATE_WORDS[k]) + (k"]], /the names in the rooms: .*Convicted/],
  ['the consuming fold leads back to Live', [["['checkpointConvicted', 'keyTerminal', 'consuming fold']", "['checkpointConvicted', 'live', 'consuming fold']"]], /the edges drawn: .*"checkpointConvicted","live","consuming fold"/],
  ['the drawing says Convicted', [['x: 430, y: 108 }, STATE_WORDS[word]', "x: 430, y: 108 }, 'Convicted'"]], /the state named in the drawing/],
  ['the summary line says Convicted', [["word === 'poisoned' ? ' poisoned' : '') }, STATE_WORDS[word]));", "word === 'poisoned' ? ' poisoned' : '') }, 'Convicted'));"]], /the state in the summary line/],
  ['the recap says Convicted', [['bits.push(STATE_WORDS[stateWord(sess.params, sess.state)]', "bits.push('Convicted'"]], /the state in the recap line/],
  ['every edge label is drawn on the registration arrow', [['x: (ax + bx) / 2 + nx * 8, y: (ay + by) / 2 + ny * 8 + 3', 'x: 145, y: 119']], /the edges drawn: .*register \+ poison/],
  ['the labels of two opposite arrows change places', [['x: (ax + bx) / 2 + nx * 8, y: (ay + by) / 2 + ny * 8 + 3', 'x: (ax + bx) / 2 + nx * (8 - 3 * off), y: (ay + by) / 2 + ny * (8 - 3 * off) + 3']], /the edges drawn: .*\["live","poisoned","rotate"\]/],
];
// In these no step of a story shows the difference: the page's own words and places refuse them.
const TWICE = ["const terminal = stateKind(sess.state) === 'keyTerminal';", "const terminal = stateKind(sess.state) === 'keyTerminal' || stateKind(sess.state) === 'keyTerminal';"];
const WRITTEN = [
  ['the terminal datum display asks for an old word, another comparison written twice',
    [["stateKind(sess.state) === 'keyTerminal') dat.append", 'stateKind(sess.state) === "convicted") dat.append'], TWICE],
    /compared with a state: convicted\n.*places lost: renderCheckpoint keyTerminal; places more than listed: renderNext keyTerminal/],
  ['the terminal datum display asks for Live, another comparison written twice',
    [["stateKind(sess.state) === 'keyTerminal') dat.append", "stateKind(sess.state) === 'live') dat.append"], TWICE],
    /places lost: renderCheckpoint keyTerminal; places more than listed: renderNext keyTerminal/],
];
const changed = (what, changes) => changes.reduce((page, [from, to]) => {
  assert.equal(page.split(from).length, 2, `the page does not hold once the text to change: ${what}`);
  return page.replace(from, () => to);
}, html);
const spelt = page => [...strangers(page).map(w => `compared with a state: ${w}`), misplaced(page)].filter(Boolean);
for (const [what, changes, why] of SHOWN) {
  const wrong = changed(what, changes);
  assert.deepEqual(strangers(wrong), [], `${what}: refused by spelling, which proves nothing about what is shown`);
  assert.match(disagreements(wrong, stories, true).problems.join('\n'), why, `${what}: this check does not refuse the page for that`);
}
for (const [what, changes, why] of WRITTEN) {
  assert.match(spelt(changed(what, changes)).join('\n'), why, `${what}: this check does not refuse the page for that`);
}
console.log(`GREEN: ${straight.steps} steps of ${stories.length} stories show the model's state; ` +
  `${comparedWords(html).length} words compared with a state are the model's; the old word planted in each of ` +
  `${places.length} places turns this check red (by the word ${seenBy.word}, by what is shown ${seenBy.shown}); ` +
  `${SHOWN.length} wrong pages in the model's words are refused by what they show and ${WRITTEN.length} more by their words and places`);
