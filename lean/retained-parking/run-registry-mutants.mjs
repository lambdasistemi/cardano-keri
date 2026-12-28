import fs from 'node:fs';
import path from 'node:path';
import { spawn, spawnSync } from 'node:child_process';
import { createHash } from 'node:crypto';

const repo = path.resolve(import.meta.dirname, '../..');
const positional = process.argv.slice(2).filter(a => !a.startsWith('--'));
const flags = Object.fromEntries(process.argv.slice(2).filter(a => a.startsWith('--')).map(a => a.slice(2).split('=')));
const campaign = path.resolve(positional[0] ?? '');
if (!positional[0] || fs.existsSync(campaign)) throw Error('provide a fresh campaign directory');
fs.mkdirSync(campaign, { recursive: true });
const lean = process.env.LEAN_BIN ?? 'lean';
const upstream = path.join(repo, 'lean/.lake/packages/singular/.lake/build/lib/lean');
const model = positional[1] ?? 'Registry';
if (!['Registry', 'Checkpoint', 'Samaritan', 'Application', 'ReaderStatus'].includes(model)) throw Error('unknown model');
// Models whose campaign rebuilds a vector module against the mutated model
// and checks the committed table: the vector module, the table, the manifest.
const vectorCampaigns = {
  Application: ['ApplicationVectors', 'application-vectors.json', 'application-mutants.json'],
  ReaderStatus: ['ReaderStatusVectors', 'reader-status-vectors.json', 'reader-status-mutants.json'] };
const vectorCampaign = vectorCampaigns[model];
// Models whose campaign also requires each mutant to break the theorem its row
// names. Such a campaign states how many cases it has, so a dropped row is
// refused, and may run them in parts side by side.
const theoremModule = { ReaderStatus: 'ReaderStatusGoals' }[model];
const fullSource = fs.readFileSync(path.join(repo, `lean/CardanoKeri/${model}.lean`), 'utf8');
// Economic mutations execute the exact definition prefix without importing
// its proof suffix. A proof elaboration failure cannot count as a runtime kill.
const source = model === 'Samaritan'
  ? fullSource.slice(0, fullSource.indexOf('/-- Given every nonnegative')) + '\nend CardanoKeri.Samaritan\n'
  : fullSource;
if (model === 'Samaritan' && !fullSource.includes('/-- Given every nonnegative')) throw Error('definition-prefix boundary missing');
// The application campaign rebuilds its vectors against the mutated model and
// checks them against the committed table.
const fixtureModule = vectorCampaign ? vectorCampaign[0] : 'RegistryScenarioFixtures';
const fixtures = fs.readFileSync(path.join(repo, `lean/CardanoKeri/${fixtureModule}.lean`), 'utf8');
const subjectArgs = vectorCampaign ? [path.join(repo, 'lean', vectorCampaign[1])] : [];
const manifest = positional[2] ?? (vectorCampaign ? vectorCampaign[2] : `${model.toLowerCase()}-mutants.json`);
const cases = JSON.parse(fs.readFileSync(path.resolve(import.meta.dirname, manifest)));
if (!cases.length || new Set(cases.map(c => c.id)).size !== cases.length) throw Error('invalid mutant inventory');
const sha = text => createHash('sha256').update(text).digest('hex');
const expected = Number(flags.cases);
if (theoremModule && cases.length !== expected)
  throw Error(`${model}: --cases=${flags.cases} stated, the manifest holds ${cases.length}`);
const parts = Math.min(Number(flags.parts ?? 1), cases.length);
if (!Number.isInteger(parts) || parts < 1 || parts > 8) throw Error('--parts is 1 to 8');
if (parts > 1 && !theoremModule) throw Error(`${model}: this campaign does not run in parts`);
if (parts > 1 && flags.part === undefined) {
  fs.mkdirSync(campaign, { recursive: true });
  const children = Array.from({ length: parts }, (_, i) => new Promise(resolve => spawn(process.execPath,
    [import.meta.filename, path.join(campaign, `part-${i}`), model, manifest, `--cases=${expected}`, `--parts=${parts}`, `--part=${i}`],
    { stdio: 'inherit' }).on('close', resolve)));
  const codes = await Promise.all(children);
  const all = codes.flatMap((_, i) => {
    const file = path.join(campaign, `part-${i}`, 'results.json');
    return fs.existsSync(file) ? JSON.parse(fs.readFileSync(file)) : [];
  }).filter(r => !r.id.startsWith('baseline-'));
  fs.writeFileSync(path.join(campaign, 'results.json'), JSON.stringify(all, null, 2));
  const unreported = cases.filter(c => all.filter(r => r.id === c.id && r.verdict === 'KILLED').length !== 1).map(c => c.id);
  if (unreported.length || all.length !== cases.length || codes.some(code => code !== 0)) {
    console.log(`${model} semantic mutants: RED; parts exited ${codes.join(' ')}; not killed once: ${unreported.join(' ')}`);
    process.exit(1);
  }
  console.log(`${model} semantic mutants: ${all.length}/${expected} killed by their rows and their theorems, in ${parts} parts`);
  process.exit(0);
}
const selected = cases.filter((_, k) => k % parts === Number(flags.part ?? 0));
const owners = c => c.owner.split(',').map(name => name.trim());
const everyOwner = theoremModule ? [...new Set(cases.flatMap(owners))] : [];
fs.writeFileSync(path.join(campaign, 'source.json'), JSON.stringify({ model, fullSource: sha(fullSource), executedSource: sha(source), fixtures: sha(fixtures), manifest: sha(JSON.stringify(cases)) }, null, 2));
const results = [];
let unbroken = 0;
function run(c, baseline) {
  const id = baseline ? `baseline-${c.test}` : c.id;
  const dir = path.join(campaign, id);
  fs.mkdirSync(path.join(dir, 'CardanoKeri'), { recursive: true });
  let mutated = source;
  if (!baseline) {
    if (source.split(c.before).length !== 2) throw Error(`${id}: source match must be unique`);
    mutated = source.replace(c.before, c.after);
  }
  const test = fs.readFileSync(path.join(repo, `lean/${c.test}.lean`), 'utf8');
  fs.writeFileSync(path.join(dir, 'Subject.lean'), test);
  fs.writeFileSync(path.join(dir, 'identity.json'), JSON.stringify({ registry: sha(mutated), subject: sha(test) }, null, 2));
  const env = { ...process.env, LEAN_PATH: `${dir}:${path.join(repo, "lean/.lake/build/lib/lean")}:${upstream}` };
  function command(label, args, timeout = 120000) {
    fs.writeFileSync(path.join(dir, `${label}.command.json`), JSON.stringify({ command: lean, args, cwd: dir, LEAN_PATH: env.LEAN_PATH }, null, 2));
    const result = spawnSync(lean, args, { cwd: dir, env, encoding: 'utf8', timeout, maxBuffer: 16 * 1024 * 1024 });
    fs.writeFileSync(path.join(dir, `${label}.log`), result.stdout + result.stderr);
    fs.writeFileSync(path.join(dir, `${label}.exit`), `${result.status}\n`);
    if (result.error || result.signal) throw Error(`${id}: setup/timeout ${label}`);
    return result;
  }
  // Lean resolves the package from the scratch directory. Stage the actual
  // project import closure there, rebuilding any importer of a changed module.
  const staged = new Map();
  const imports = text => [...text.matchAll(/^import (CardanoKeri\.[\w.]+)\s*$/gm)].map(match => match[1]);
  function stage(module) {
    if (staged.has(module)) return staged.get(module);
    const rel = module.replaceAll('.', '/');
    const name = module.slice('CardanoKeri.'.length);
    const input = name === model ? mutated : fs.readFileSync(path.join(repo, 'lean', rel + '.lean'), 'utf8');
    const dependencies = imports(input).map(stage);
    const rebuild = name === model || name === fixtureModule || dependencies.includes(true);
    fs.mkdirSync(path.dirname(path.join(dir, rel)), {recursive:true});
    if (rebuild) {
      fs.writeFileSync(path.join(dir, rel + '.lean'), input);
      if (command('build-' + name, ['-o', rel + '.olean', rel + '.lean']).status !== 0)
        throw Error(id + ': failed to compile ' + module + '; no semantic result');
    } else {
      fs.copyFileSync(path.join(repo, 'lean/.lake/build/lib/lean', rel + '.olean'), path.join(dir, rel + '.olean'),
        fs.constants.COPYFILE_FICLONE);
    }
    staged.set(module, rebuild);
    return rebuild;
  }
  // Elaborate the theorem module against the model staged here and say, for
  // each named theorem, whether it still proves: an error inside it, or sorryAx
  // among its axioms when it rests on a lemma that no longer does.
  function theorems(names) {
    const text = fs.readFileSync(path.join(repo, `lean/CardanoKeri/${theoremModule}.lean`), 'utf8');
    for (const dependency of imports(text)) stage(dependency);
    const body = text.endsWith('\n') ? text : text + '\n';
    const lines = body.split('\n');
    const declared = lines.flatMap((line, at) => {
      const found = /^(?:private )?theorem ([^\s({:]+)/.exec(line);
      if (!found) return [];
      const next = lines.findIndex((l, k) => k > at && /^(\/--|\/-!|theorem |private |def |abbrev |instance|structure |inductive |@\[|namespace |section|end\b|#|open |set_option |example)/.test(l));
      return [{ name: found[1], first: at + 1, last: next < 0 ? lines.length : next }];
    });
    const range = names.map(name => declared.find(d => name === `CardanoKeri.${model}.${d.name}`));
    fs.writeFileSync(path.join(dir, 'Theorems.lean'), body + names.map(n => `#print axioms ${n}\n`).join(''));
    const r = command('theorems', ['--json', 'Theorems.lean'], 900000);
    const messages = r.stdout.split('\n').filter(l => l.startsWith('{')).map(l => JSON.parse(l));
    const errors = messages.filter(m => m.severity === 'error');
    const within = d => errors.some(m => m.pos.line >= d.first && m.pos.line <= d.last);
    return { status: r.status, broke: declared.filter(within).map(d => d.name),
      verdicts: names.map((name, i) => {
        const printed = messages.find(m => m.pos.line === lines.length + i && /depend(s)? on/.test(m.data));
        return { name, declared: Boolean(range[i]), errorInside: Boolean(range[i]) && within(range[i]),
          printed: Boolean(printed), sorry: Boolean(printed) && printed.data.includes('sorryAx') };
      }) };
  }
  for (const dependency of imports(test)) stage(dependency);
  if (!staged.get('CardanoKeri.' + model)) throw Error(id + ': subject does not import the mutated model');
  if (command('elaborate-subject', ['Subject.lean']).status !== 0) throw Error(`${id}: subject failed compilation; not a semantic kill`);
  const r = command('execute', ['--run', 'Subject.lean', ...(c.args ?? []), ...subjectArgs]);
  if (baseline) {
    if (r.status !== 0) throw Error(`${id}: positive baseline failed`);
    if (theoremModule) {
      const t = theorems(everyOwner);
      const unproved = t.verdicts.filter(v => !v.declared || !v.printed || v.sorry || v.errorInside).map(v => v.name);
      if (t.status !== 0 || unproved.length)
        throw Error(`${id}: the unmutated ${theoremModule} does not prove: ${unproved.join(' ')}`);
    }
    results.push({ id, verdict: 'PASS', subject: c.test });
  } else {
    if (r.status === 0) throw Error(`${id}: SURVIVED`);
    // A whole line, printed or thrown: a row whose name begins another row's
    // name is not credited with that row's failure.
    const lines = (r.stdout + r.stderr).split('\n');
    if (![c.failure, `uncaught exception: ${c.failure}`].some(line => lines.includes(line)))
      throw Error(`${id}: failed for an unbound reason`);
    results.push({ id, verdict: 'KILLED', owner: c.owner, failure: c.failure, subject: c.test });
    if (theoremModule) {
      const t = theorems(owners(c));
      const still = t.verdicts.filter(v => !v.declared || !(v.errorInside || v.sorry)).map(v => v.name);
      Object.assign(results.at(-1), { theorems: t.verdicts, broke: t.broke });
      if (still.length) {
        unbroken += 1;
        results.at(-1).verdict = 'OWNER-STANDS';
        console.log(`${id}: still proves or does not exist: ${still.join(' ')}; errors are inside: ${t.broke.join(' ') || 'no theorem'}`);
      }
    }
  }
  fs.writeFileSync(path.join(campaign, 'results.json'), JSON.stringify(results, null, 2));
  console.log(`${id}: ${results.at(-1).verdict}`);
}
for (const test of new Set(selected.map(c => c.test))) run({ test }, true);
for (const c of selected) run(c, false);
if (unbroken) {
  console.log(`${model} semantic mutants: RED; ${unbroken} of ${selected.length} leave a named theorem standing`);
  process.exit(1);
}
console.log(`${model} semantic mutants: ${selected.length}/${selected.length}; every model, fixture and subject compiled`);
