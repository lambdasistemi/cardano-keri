#!/usr/bin/env node
// The committed blueprint of the deployed generation (offchain/deployed-generation/plutus.json) is a projection of the
// full blueprint of the sources the generation was deployed from: the validators the keptModules below name (the ones this
// registry publishes or applies, the commitment program, the endpoint board program the census applies and the example
// consumer of the local-chain journeys), with their titles, redeemer and parameter schemas, compiled code and hashes, the
// schema definitions those need, and no description text. The other programs of the full blueprint are not read from
// this file.
//
//   node scripts/deployed-blueprint.mjs --project FULL.json            # print the projection
//   node scripts/deployed-blueprint.mjs --check FULL.json              # exit 1 unless the committed file is that projection
//   node scripts/deployed-blueprint.mjs --self-test FULL.json          # the check, and controls that must make it fail
//
// FULL.json is the blueprint `nix build .#plutus-blueprint` gives for the revision named in
// scripts/check-deployed-blueprint.sh.
import { readFileSync } from 'node:fs';
import { fileURLToPath } from 'node:url';
import path from 'node:path';

const root = path.resolve(path.dirname(fileURLToPath(import.meta.url)), '..');
const committedPath = path.join(root, 'offchain/deployed-generation/plutus.json');

// The validator programs of the deployed generation, by the module that holds them; each title of the module is kept.
export const keptModules = [
  'booking_attestation', // the booking attestation policy the application is applied to
  'bounty_commitment', // the commitment program the checkpoint journeys deploy
  'consumer_identity_example', // the example consumer the local-chain consumer journeys spend
  'checkpoint_observer', // the lifecycle, advance, enforcement and entitlement observers
  'checkpoint_register', // the checkpoint validator
  'endpoint_board', // the endpoint board program the registry census applies
  'hash_proof', // the hash-proof policy
  'keri_application', // the application
];

const moduleOf = (title) => title.split('.')[0];
const withoutDescriptions = (node) => {
  if (Array.isArray(node)) return node.map(withoutDescriptions);
  if (node && typeof node === 'object') {
    return Object.fromEntries(Object.entries(node).filter(([k]) => k !== 'description').map(([k, v]) => [k, withoutDescriptions(v)]));
  }
  return node;
};
const refsOf = (node, found = new Set()) => {
  if (Array.isArray(node)) node.forEach((x) => refsOf(x, found));
  else if (node && typeof node === 'object') {
    for (const [k, v] of Object.entries(node)) {
      if (k === '$ref' && typeof v === 'string' && v.startsWith('#/definitions/')) found.add(v.slice('#/definitions/'.length).replaceAll('~1', '/').replaceAll('~0', '~'));
      else refsOf(v, found);
    }
  }
  return found;
};

export function project(full) {
  const validators = full.validators.filter((v) => keptModules.includes(moduleOf(v.title)));
  const wanted = new Set();
  const queue = [...refsOf(validators)];
  while (queue.length > 0) {
    const name = queue.pop();
    if (wanted.has(name)) continue;
    if (!(name in full.definitions)) throw new Error('a kept schema names a definition the blueprint lacks: ' + name);
    wanted.add(name);
    queue.push(...refsOf(full.definitions[name]));
  }
  const definitions = Object.fromEntries(Object.entries(full.definitions).filter(([name]) => wanted.has(name)));
  const out = withoutDescriptions({ preamble: full.preamble, validators, definitions });
  for (const m of keptModules) if (!out.validators.some((v) => moduleOf(v.title) === m)) throw new Error('the full blueprint has no ' + m);
  return out;
}
const render = (doc) => JSON.stringify(doc, null, 2) + '\n';
const load = (file) => JSON.parse(readFileSync(file, 'utf8'));

function main() {
  const [mode, fullFile] = process.argv.slice(2);
  if (!['--project', '--check', '--self-test'].includes(mode) || !fullFile) {
    throw new Error('usage: deployed-blueprint.mjs --project|--check|--self-test FULL.json');
  }
  const full = load(fullFile);
  const projection = render(project(full));
  if (mode === '--project') {
    process.stdout.write(projection);
    return;
  }
  const committed = readFileSync(committedPath, 'utf8');
  if (committed !== projection) {
    console.error('offchain/deployed-generation/plutus.json is not the projection of the blueprint of the deployed generation');
    process.exit(1);
  }
  console.log('the committed blueprint is the projection of the deployed generation (' + project(full).validators.length + ' validators, ' + Object.keys(project(full).definitions).length + ' definitions)');
  if (mode === '--check') return;
  // controls: each edit of the committed file must make the equality fail, and the unedited file must pass
  const doc = JSON.parse(committed);
  const excluded = full.validators.find((v) => !keptModules.includes(moduleOf(v.title)));
  const described = full.validators.find((v) => v.description !== undefined || (v.redeemer && v.redeemer.description !== undefined));
  const controls = [
    ['an excluded validator added back', () => ({ ...doc, validators: [...doc.validators, excluded] })],
    ['a description added back', () => ({ ...doc, preamble: { ...doc.preamble, description: 'an added description' } })],
    ['a kept validator removed', () => ({ ...doc, validators: doc.validators.slice(1) })],
    ['a compiled program altered', () => ({ ...doc, validators: doc.validators.map((v, i) => (i === 0 ? { ...v, compiledCode: v.compiledCode.slice(0, -2) } : v)) })],
    ['an unused definition added back', () => ({ ...doc, definitions: { ...doc.definitions, ...Object.fromEntries(Object.entries(full.definitions).filter(([n]) => !(n in doc.definitions)).slice(0, 1)) } })],
  ];
  if (!excluded) throw new Error('the full blueprint has no excluded validator to add back');
  let bad = 0;
  for (const [name, edit] of controls) {
    const equal = render(edit()) === projection;
    console.log('control ' + name + ': ' + (equal ? 'NOT DETECTED' : 'detected'));
    if (equal) bad++;
  }
  void described;
  if (bad > 0) process.exit(1);
}
main();
