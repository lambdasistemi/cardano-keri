/* Fresh Lean generation shared by the build and the replay gate. The caller owns resource
 * limits. Expected story outcomes never enter the Lean evaluator. */
import { execFileSync } from 'node:child_process';
import { readFileSync } from 'node:fs';
import { createHash } from 'node:crypto';
import { dirname, resolve } from 'node:path';
import { fileURLToPath } from 'node:url';

export const HERE = dirname(fileURLToPath(import.meta.url));
export const ROOT = resolve(HERE, '..');
export const sha256 = bytes => createHash('sha256').update(bytes).digest('hex');

export function freshCorpus(root = ROOT, build = true) {
  const lake = process.env.LAKE_BIN || 'lake';
  const run = args => execFileSync(lake, args, { cwd: resolve(root, 'lean'), encoding: 'utf8', maxBuffer: 256 * 1024 * 1024 });
  if (build) run(['build', 'CardanoKeri.WitnessBoard']);
  const out = run(['env', 'lean', '--run', 'WitnessBoardDriver.lean', resolve(root, 'simulator/witness-board-scenarios')]);
  const lines = out.trim().split('\n');
  return JSON.parse(lines[lines.length - 1]);
}

export function sourceBindings() {
  const sources = ['lean/CardanoKeri/WitnessBoard.lean', 'lean/CardanoKeri/WitnessBoardGoals.lean', 'lean/WitnessBoardDriver.lean',
    'simulator/witness-board-core.mjs', 'simulator/witness-board-properties.mjs'];
  return Object.fromEntries(sources.map(path => [path, sha256(readFileSync(resolve(ROOT, path)))]));
}
