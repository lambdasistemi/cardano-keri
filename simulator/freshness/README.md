# Checkpoint freshness simulator

A transcription of `lean/CardanoKeri/Freshness/Machine.lean` (`step`, `replay`, `initial`) with the theorems of `Goals.lean`
as executable properties, played as 33 stories on one page: `docs/simulator/freshness/index.html`.

| file | what it is |
|---|---|
| `core.mjs` | the machine, the session, the vocabulary, one checker row per theorem, the corpus replay; the slices between `@@CORE@@` markers are inlined verbatim into the page |
| `FreshnessTraceDriver.lean` | runs the Lean `step` over the Lean's 28 stories, the story files, 56 seeded traces and a battery of probes; prints JSON through `ToJson` |
| `corpus.json` | the driver's output; the page embeds it with its sha256 |
| `scenarios/` | one story per file: a trunk and forks, each step pinned with its verdict and the theorems it exhibits, each story with labelled bullets tied to a refusal, a theorem or a step |
| `suite.mjs`, `mutants.mjs`, `selftest.mjs` | what the gates share; the twin of each mutant of `lean/freshness-mutants/mutants.tsv`; the controls that prove the gates can fail |
| `trace-gate.mjs`, `scenario-gate.mjs`, `page-gate.mjs` | the three gates; `--selftest` on each |
| `build.mjs`, `page/`, `minidom.mjs` | assembly of the page from the template stylesheet, the body, the slices, the stories, the corpus and the page script; the minimal DOM the page gate drives |
| `repair-controls.mjs`, `repair-controls-8.mjs` | one control per finding of the two independent audits, written for the class of the finding; each finds its defect in the tree before the repair (`--before <commit>`) and none after it |
| `clauses.json` | the pinned clause set of every story, written by `pin-stories.mjs` |
| `gate.mjs` | the one command, with a receipt per gate |
| `LEAN-CLARITY.md` | what the Lean did not decide and what was decided |

Run everything, from the repository root:

    nix shell --no-write-lock-file ./lean#lean --command node simulator/freshness/gate.mjs --selftest

The hosted Simulator gates job runs `trace-gate.mjs` (plain and `--selftest`), `scenario-gate.mjs --selftest`,
`repair-controls-10.mjs` and `repair-controls-11.mjs`, not the rest of `gate.mjs`: `build.mjs --check`, `page-gate.mjs` and the
other three repair controls read the published page, which is no longer in the tree.

`pin-stories.mjs` rewrites each step's pinned verdict and exhibits from the core; review the diff before committing.
After a change of the Lean: `node simulator/freshness/trace-gate.mjs --write` (inside the same shell), then `pin-stories.mjs`,
then `build.mjs`.
