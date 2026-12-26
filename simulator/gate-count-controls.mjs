/*
 * gate-count-controls.mjs — the count controls of the five simulator gates, run by
 * each gate's own self-test (mutantRed in gate-counts.mjs).
 *
 * One control per loop a verdict rests on and per mode that gives a verdict: the
 * list emptied or the loop suppressed in a changed copy of the gate.
 *
 * They are kept apart from the gates so that the text a control replaces occurs
 * only once in the file it changes.
 */

const dsl = 'scenario-dsl-gate.mjs';
const ck = 'checkpoint-simulator-scenario-gate.mjs';
const rg = 'registry-simulator-scenario-gate.mjs';
const ckTrace = 'checkpoint-simulator-trace-gate.mjs';
const rgTrace = 'registry-simulator-trace-gate.mjs';
const counts = 'gate-counts.mjs';

// a control that runs a gate's self-test must not start the count controls again
const inSelftest = key => [`countControls(controlsOf.${key});`, ''];
const suppressed = (header, emptied) => [header, emptied];

export const controlsOf = {
  scenarioDsl: [
    { name: 'dsl: no sources found', script: dsl,
      edits: [["return readdirSync(dir).filter(f => f.endsWith('.dsl')).sort().map(f => join(dir, f));", 'return [];']],
      reason: /discovered 0\+0=0|nothing discovered/ },
    { name: 'dsl: compile loop suppressed', script: dsl,
      edits: [suppressed("for (const f of files) {\n      const jsonPath", "for (const f of []) {\n      const jsonPath")],
      reason: /steps 0\/0|executed 0/ },
    { name: 'dsl: page play loop suppressed', script: dsl,
      edits: [suppressed("for (const f of files) {\n      const text", "for (const f of []) {\n      const text")],
      reason: /played.*executed 0/ },
    { name: 'dsl: size cap loop suppressed', script: dsl,
      edits: [suppressed('for (const f of [...discover(CK_DIR), ...discover(RG_DIR)]) {', 'for (const f of []) {')],
      reason: /sources measured: discovered \d+, executed 0/ },
    { name: 'dsl self-test: control list emptied', script: dsl, args: ['--selftest'],
      edits: [['countControls(controlsOf.scenarioDsl);', 'countControls([]);']],
      reason: /count controls: nothing discovered/ },
    { name: 'dsl self-test: control loop suppressed', script: dsl, args: ['--selftest'],
      modules: { [counts]: [suppressed('for (const control of controls) {', 'for (const control of []) {')] },
      reason: /count controls: discovered \d+, executed 0/ },
  ],
  checkpointScenario: [
    { name: 'checkpoint scenarios: no files found', script: ck,
      edits: [["const files = readdirSync(opts.scenarios || SCENARIOS).filter(f => f.endsWith('.json')).sort();", 'const files = [];']],
      reason: /scenario files: 0, expected|nothing discovered/ },
    { name: 'checkpoint scenarios: story loop suppressed', script: ck,
      edits: [suppressed('for (const f of files) {\n    let sc;', 'for (const f of []) {\n    let sc;')],
      reason: /has no scenario|executed 0/ },
    { name: 'checkpoint scenarios: fabricated violation loop suppressed', script: ck,
      edits: [suppressed('for (const f of fab) {', 'for (const f of []) {')],
      reason: /fabricated violations: discovered \d+, executed 0/ },
    { name: 'checkpoint vacuity: no checker rows', script: ck, args: ['--vacuity'],
      edits: [['const names = fabricatedViolations(base).map(f => f.name);', 'const names = [];']],
      reason: /vacuity rows: nothing discovered/ },
    { name: 'checkpoint vacuity: row loop suppressed', script: ck, args: ['--vacuity'],
      edits: [suppressed('for (const name of names) {\n    const t', 'for (const name of []) {\n    const t')],
      reason: /vacuity rows: discovered \d+, executed 0/ },
    { name: 'checkpoint self-test: control list emptied', script: ck, args: ['--selftest'],
      edits: [inSelftest('checkpointScenario'), ['const prepared=[];', 'controls.length = 0; const prepared=[];']],
      reason: /negative controls: nothing discovered/ },
    { name: 'checkpoint self-test: control loop suppressed', script: ck, args: ['--selftest'],
      edits: [inSelftest('checkpointScenario'), suppressed('for (const {control:c,opts} of prepared) {', 'for (const {control:c,opts} of []) {')],
      reason: /negative controls: discovered \d+, executed 0/ },
  ],
  registryScenario: [
    { name: 'registry scenarios: no check script run', script: rg,
      edits: [suppressed("for(const file of ['registry-retained-checks.mjs','registry-property-checks.mjs'])", 'for(const file of [])')],
      reason: /check scripts: / },
    { name: 'registry retained checks: story loop suppressed', script: 'registry-retained-checks.mjs',
      edits: [suppressed('for (const file of files) {', 'for (const file of []) {')],
      reason: /story and fork cell census|executed 0/ },
    { name: 'registry property checks: observation loop suppressed', script: 'registry-property-checks.mjs',
      edits: [suppressed('for (const theorem of THEOREMS) {', 'for (const theorem of []) {')],
      reason: /theorem observations: discovered \d+, executed 0/ },
    { name: 'registry source checks: clause loop suppressed', script: rg,
      modules: { 'registry-source-checks.mjs': [suppressed('for(const clause of clauses.clauses){', 'for(const clause of []){')] },
      reason: /whole story\/fork census|executed 0/ },
    { name: 'registry page checks: story loop suppressed', script: rg,
      modules: { 'registry-page-checks.mjs': [suppressed('if(exhaustive)for(const id of played) {', 'if(exhaustive)for(const id of []) {')] },
      reason: /stories played on the page: discovered \d+, executed 0/ },
    { name: 'registry self-test: source control list emptied', script: rg, args: ['--selftest'],
      edits: [inSelftest('registryScenario')],
      modules: { 'registry-source-checks.mjs': [['for(const[name,mutate,reason]of controls)', 'controls.length=0;for(const[name,mutate,reason]of controls)']] },
      reason: /source controls: nothing discovered/ },
    { name: 'registry self-test: source control loop suppressed', script: rg, args: ['--selftest'],
      edits: [inSelftest('registryScenario')],
      modules: { 'registry-source-checks.mjs': [suppressed('for(const[name,mutate,reason]of controls)', 'for(const[name,mutate,reason]of [])')] },
      reason: /source controls: discovered \d+, executed 0/ },
  ],
  checkpointTrace: [
    { name: 'checkpoint trace: no traces', script: ckTrace,
      edits: [['fresh = JSON.parse(freshRaw); }', 'fresh = { ...JSON.parse(freshRaw), traces: [] }; }']],
      reason: /no traces|nothing discovered/ },
    { name: 'checkpoint trace: replay suppressed', script: ckTrace,
      edits: [suppressed('const replayCorpus = (core, corpus) => core.checkCorpus(corpus);',
        'const replayCorpus = () => ({ reasons: [], applied: 0, refused: 0, cons: 0, theoremChecks: 0, storyCells: 0 });')],
      reason: /steps replayed: discovered \d+, executed 0/ },
    { name: 'checkpoint trace: page replay suppressed', script: ckTrace,
      edits: [suppressed('const r = win.CK.replayCorpus(fresh);', 'const r = { applied: 1, refused: 1, reasons: [] };')],
      reason: /steps replayed through the page: discovered \d+, executed 2/ },
    { name: 'checkpoint trace self-test: control list emptied', script: ckTrace, args: ['--selftest'],
      edits: [inSelftest('checkpointTrace'), ['for (const c of controls) {', 'controls.length = 0; for (const c of controls) {']],
      reason: /negative controls: nothing discovered/ },
    { name: 'checkpoint trace self-test: control loop suppressed', script: ckTrace, args: ['--selftest'],
      edits: [inSelftest('checkpointTrace'), suppressed('for (const c of controls) {', 'for (const c of []) {')],
      reason: /negative controls: discovered \d+, executed 0/ },
  ],
  registryTrace: [
    { name: 'registry trace: no traces', script: rgTrace,
      edits: [['const fresh=freshCorpus(),', 'const fresh={...freshCorpus(),traces:[]},']],
      reason: /trace roster|nothing discovered|mismatch/ },
    { name: 'registry trace: corpus replay suppressed', script: rgTrace,
      edits: [suppressed('const report=checkCorpus(fresh);', 'const report={ok:true,reasons:[],cells:0};')],
      reason: /cells replayed: discovered \d+, executed 0/ },
    { name: 'registry trace: property loop suppressed', script: rgTrace,
      edits: [suppressed('for(const trace of fresh.traces)for(const cell of trace.cells)', 'for(const trace of [])for(const cell of trace.cells)')],
      reason: /cells judged by the properties: discovered \d+, executed 0/ },
    { name: 'registry trace: page replay suppressed', script: rgTrace,
      edits: [suppressed('const fromPage=w.RS.checkCorpus(emb);', 'const fromPage={ok:true,reasons:[],cells:0};')],
      reason: /cells replayed through the page: discovered \d+, executed 0/ },
    { name: 'registry trace self-test: rejections suppressed', script: rgTrace, args: ['--selftest'],
      edits: [inSelftest('registryTrace'), suppressed('const reject=(name,mutate,pattern)=>{', 'const reject=(name,mutate,pattern)=>{return;')],
      reason: /negative controls: discovered \d+, executed \d+/ },
  ],
};
