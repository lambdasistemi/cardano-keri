#!/usr/bin/env node
// One-time conversion of the committed advance split cases to the December wire:
//   - the current keys of every datum (the spent, the successor, the frozen copy and the rotated key material of a freeze)
//     are their exact 44 character qualified texts (code D, then the base64url of the raw key), not 32 raw bytes;
//   - the rotation evidence has five fields (the event bytes, the witness cuts, the witness additions, the controller
//     signatures and the receipts), the position offsets of the earlier wire being gone.
// Nothing else changes: the signed fact keeps the raw keys, as the fact policy verifies signatures with them.
// Running it again changes nothing. The result is checked by the Aiken tests that read it and by
// scripts/advance-split-vectors.mjs --check.
import { readFileSync, writeFileSync } from 'node:fs';
import { join } from 'node:path';
import { root } from './application-support.mjs';

const path = join(root, 'offchain/test/keri-fixtures/fixtures/advance-split-cases.json');
const doc = JSON.parse(readFileSync(path, 'utf8'));

const qualifiedHex = (rawHex) => {
  const raw = Buffer.from(rawHex, 'hex');
  const text = 'D' + Buffer.concat([Buffer.from([0]), raw]).toString('base64url').slice(1);
  if (text.length !== 44) throw new Error('a key does not qualify to 44 characters');
  return Buffer.from(text, 'utf8').toString('hex');
};
const qualifyKeyMaterial = (material) => {
  const keys = material.f[0].l;
  material.f[0].l = keys.map((k) => (k.b.length === 64 ? { b: qualifiedHex(k.b) } : k));
};
// the live datum: Constr 1 [Constr 0 [aid, sn, epoch, poisoned, frozen, born_at, refund, topped_up, key material]]
const qualifyDatum = (datum) => qualifyKeyMaterial(datum.f[0].f[8]);
const reshapeEvidence = (evidence) => {
  if (evidence.f.length === 5) return evidence;
  if (evidence.f.length !== 15) throw new Error('unexpected evidence shape: ' + evidence.f.length);
  return { c: 0, f: [evidence.f[0], evidence.f[11], evidence.f[12], evidence.f[13], evidence.f[14]] };
};

for (const name of ['two_key', 'unwitnessed', 'seven_commitments']) {
  const c = doc[name];
  for (const key of ['oldDatum', 'newDatum', 'frozenOld']) qualifyDatum(c[key]);
  c.evidence = reshapeEvidence(c.evidence);
  qualifyKeyMaterial(c.freezePayload.f[0]);
  c.freezePayload.f[2] = reshapeEvidence(c.freezePayload.f[2]);
}
const note = ' The cases were then converted to the December wire by scripts/advance-split-cases-qualified.mjs: the current keys of every datum are their qualified texts and the evidence has five fields; nothing else changed.';
if (!doc._provenance.includes('advance-split-cases-qualified')) doc._provenance += note;
writeFileSync(path, JSON.stringify(doc));
console.log('advance split cases on the December wire');
