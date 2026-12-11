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
  const run = args => execFileSync(lake, args, { cwd: resolve(root, 'lean'), encoding: 'utf8', maxBuffer: 512 * 1024 * 1024 });
  if (build) run(['build', 'CardanoKeri.OobiBoardSupport']);
  const out = run(['env', 'lean', '--run', 'OobiBoardDriver.lean', resolve(root, 'simulator/oobi-board-scenarios')]);
  const lines = out.trim().split('\n');
  return JSON.parse(lines[lines.length - 1]);
}

export function sourceBindings() {
  const sources = ['lean/CardanoKeri/OobiBoard.lean', 'lean/CardanoKeri/OobiBoardGoals.lean', 'lean/OobiBoardDriver.lean',
    'simulator/oobi-board-core.mjs', 'simulator/oobi-board-properties.mjs'];
  return Object.fromEntries(sources.map(path => [path, sha256(readFileSync(resolve(ROOT, path)))]));
}
