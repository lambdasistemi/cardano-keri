#!/usr/bin/env node
// Writes the five blueprints the census inventory control judges: the projection of the full blueprint, the full blueprint, each
// without the example consumer, and the projection with the seeding policy of the full blueprint restored.
//
// The projection keeps the validators of the modules below with the definitions they reference and no description text: the groups the
// census names as the ones a registry publishes or applies (the attestation policies, the state validator of the release among them), the commitment program, the endpoint board program and the example consumer.
import { readFileSync, writeFileSync } from 'node:fs';
import path from 'node:path';

const keptModules = [
  'advance_attestation',
  'booking_attestation',
  'bounty_commitment',
  'consumer_identity_example',
  'checkpoint_observer',
  'checkpoint_register',
  'chunk_certificate',
  'endpoint_board',
  'event_attestation',
  'hash_proof',
  'keri_application',
  'singular_state',
  'suspension_claim',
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
const project = (full) => {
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
};

const [fullFile, outDir] = process.argv.slice(2);
const full = JSON.parse(readFileSync(fullFile, 'utf8'));
const projected = project(full);
const without = (doc, module) => ({ ...doc, validators: doc.validators.filter((v) => v.title.split('.')[0] !== module) });
const seeding = full.validators.filter((v) => v.title.split('.')[0] === 'consumer_seed_policy');
if (seeding.length === 0) throw new Error('the full blueprint holds no seeding policy');
const variants = {
  projected,
  full,
  'projected-without-example-consumer': without(projected, 'consumer_identity_example'),
  'full-without-example-consumer': without(full, 'consumer_identity_example'),
  'projected-with-seeding-policy': { ...projected, validators: [...projected.validators, ...seeding] },
};
for (const [name, doc] of Object.entries(variants)) writeFileSync(path.join(outDir, name + '.json'), JSON.stringify(doc));
