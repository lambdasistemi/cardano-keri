// lean-run.mjs — builds the modules the trace driver imports and runs the committed driver, returning its JSON text.
import { execFileSync } from 'node:child_process';
import { readFileSync } from 'node:fs';
import { dirname, join } from 'node:path';
import { fileURLToPath } from 'node:url';

const HERE = dirname(fileURLToPath(import.meta.url));
export const LEAN_DIR = join(HERE, '..', '..', 'lean');
export const DRIVER = join(HERE, 'FreshnessTraceDriver.lean');
const lake = (args, cwd, env) => execFileSync(process.env.LAKE_BIN || 'lake', args,
  { cwd, encoding: 'utf8', stdio: ['ignore', 'pipe', 'pipe'], maxBuffer: 256 * 1024 * 1024, env: { ...process.env, ...(env || {}) } });

// the repository modules the driver imports (its `import` lines minus Lean's own): `lake env lean` resolves them
// only from built .olean files, so a fresh clone with no ignored build output builds them first
export function driverImports(driverPath = DRIVER) {
  return [...readFileSync(driverPath, 'utf8').matchAll(/^import\s+(\S+)/gm)].map(m => m[1]).filter(m => !m.startsWith('Lean'));
}
export function runDriver({ leanDir = LEAN_DIR, driver = DRIVER, build = true } = {}) {
  if (build) lake(['build', ...driverImports(driver)], leanDir);
  return lake(['env', 'lean', driver], leanDir);
}
