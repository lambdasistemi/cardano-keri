// The ends of the logs of every mutant case that did not finish as PASS or KILLED, from a campaign folder of
// lean/retained-parking/run-registry-mutants.mjs (one level of part folders, or none).
//   node scripts/print-red-campaign.mjs FOLDER
import fs from 'node:fs';
import path from 'node:path';

const folders = (dir) => fs.readdirSync(dir, { withFileTypes: true }).filter((e) => e.isDirectory()).map((e) => path.join(dir, e.name));
const isCase = (dir) => fs.readdirSync(dir).some((f) => f.endsWith('.command.json'));
const cases = [];
const walk = (dir) => { for (const sub of folders(dir)) if (isCase(sub)) cases.push(sub); else walk(sub); };
walk(path.resolve(process.argv[2]));

let shown = 0;
for (const dir of cases) {
  const results = path.join(path.dirname(dir), 'results.json');
  const done = fs.existsSync(results) ? JSON.parse(fs.readFileSync(results, 'utf8')) : [];
  if (done.some((r) => r.id === path.basename(dir) && (r.verdict === 'PASS' || r.verdict === 'KILLED'))) continue;
  shown += 1;
  for (const log of fs.readdirSync(dir).filter((f) => f.endsWith('.log')).sort()) {
    console.log(`::group::${path.basename(dir)} ${log}`);
    console.log(fs.readFileSync(path.join(dir, log), 'utf8').split('\n').slice(-40).join('\n'));
    console.log('::endgroup::');
  }
}
console.log(`${shown} of ${cases.length} cases in the folder did not finish; their logs are above`);
