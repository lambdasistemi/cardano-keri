#!/usr/bin/env node
// Writes the five blueprints the census inventory control judges: the committed projection, the full blueprint, each
// without the example consumer, and the projection with the seeding policy of the full blueprint restored.
import { readFileSync, writeFileSync } from 'node:fs';
import path from 'node:path';
const [fullFile, projectedFile, outDir] = process.argv.slice(2);
const full = JSON.parse(readFileSync(fullFile, 'utf8'));
const projected = JSON.parse(readFileSync(projectedFile, 'utf8'));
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
