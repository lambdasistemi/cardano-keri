# The mutant harness of the signer's statements

The campaigns recorded in `../SIGNER-STATEMENTS-MUTANTS.md`: one edit to one guard of
`lean/CardanoKeri/Signer/`, then a build of the library, then whether a theorem fails.

* `mutants.sh`: the first campaign, one mutant per ledger row (89 mutants).
* `mutants2.sh`: the second, one mutant per independent guard (95 mutants). `ONLY="id id"` runs a
  chosen few.
* `one.sh ID < edits`: applies the edits (three lines each: the file, the text, its replacement; the
  text must occur exactly once or the mutant is reported as not applied), replaces the proofs the
  mutant is expected to break (`sorry_iff.pl`), builds, and prints `KILLED`, with the
  declarations that failed to build, or `SURVIVED`.
* `gen-table.pl`: the table of `SIGNER-STATEMENTS-MUTANTS.md` from `mutants2.sh` and result files.
* `results-*.txt`: what the runs printed.

To run: copy the project to `$MUT/lean` and `lean/CardanoKeri/Signer` to `$MUT/pristine/Signer`,
export `MUT`, and, to serialise builds on a shared machine, `HEAVY_LOCK` (a lock file path). The
runs recorded here used the same files with the paths of the machine they ran on written in; the
paths were replaced by these two variables when the harness was added to the repository, and the
edit application of the parametrised files was checked, not the builds.
