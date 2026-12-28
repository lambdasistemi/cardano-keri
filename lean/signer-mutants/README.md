# The mutant harness of the signer's statements

The campaigns recorded in `../SIGNER-STATEMENTS-MUTANTS.md`: one edit to one guard of
`lean/CardanoKeri/Signer/`, then a build of the library, then which declarations fail.

* `mutants.sh`: the first campaign, one mutant per ledger row (89 mutants). `ONLY="id id"` runs a
  chosen few.
* `mutants2.sh`: the second, one mutant per independent guard (108 mutants when the
  campaign was recorded; the script runs 107 now, `P-stake` being retired with its guard). `ONLY` as above.
* `one.sh ID < edits`: applies the edits (three lines each: the file, the text, its replacement; the
  text must occur exactly once or the mutant is reported as not applied), replaces the proofs the
  mutant is expected to break (`sorry_iff.pl`), builds, and prints one line:
  `ID SURVIVED edits=N secs=S`, or `ID WORD edits=N secs=S control: <declaration> evidence:
  <declaration> [<kind>,<role>,<stage>.<round>] ...`. The word is `KILLED` only when the declaration
  the campaign names in `CONTROL` is evaluated to false, `NOT-KILLED` when something else fails and it
  does not, and `FAILS`, which is no verdict, when the campaign names none. The first three campaigns
  name none and were recorded when every failed build was printed as `KILLED`: their verdict is the
  one `gen-table.pl` draws from the evidence of each line. After a failed build every failing declaration is recorded
  and its proof replaced by `sorry`, and the stage is built again, so that a broken helper hides no
  control. The header of `one.sh` defines the kinds (evaluation false, proof break) and the roles
  (states, helper, leaf).
* `closure.pl`: the definitions that depend on an edited declaration, for the role `states`.
* `gen-table.pl SCRIPT RESULTS...`: the tables of `../SIGNER-STATEMENTS-MUTANTS.md`, classified from
  the evidence of each result line, less what the campaign's `nothing-changed` line also reports.
* `mutants3.sh`: the third, the guards of the donation clause (10 mutants). `ONLY` as above.
* `mutants4.sh`: the fourth, what a signer checks outside the inputs and the outputs (16 mutants, and
  one edit that changes nothing, which must not be a kill). `ONLY` as above.
* `mutants5.sh`: the fifth, the level of each row and the two amounts above which a signer is warned
  (10 mutants, and one edit that changes nothing). `ONLY` as above.
* `results-first-campaign.txt`, `results-second-campaign.txt`: the lines the runs printed, the
  last run of each mutant recorded then, with the harness of that time.
  `results-third-campaign.txt`: the third campaign (D7 and D8 as rerun after the `Decidable`
  instance of `DonationIs` was written so that the mutant still builds).
  `results-fourth-campaign.txt`: the fourth. `results-fifth-campaign.txt`: the fifth. `results-whole-address.txt`:
  the sixteen mutants of the first two written again for the whole address of a payment.
  `results-two-requirements.txt`: the twelve mutants of the first two that edit the acceptance of an
  application step or of an opening, run again once each had a requirement more.

A campaign passes only when every row asked for was done. `one.sh` prints `ID NOT-APPLIED` (exit 3)
for an edit that was not made and `ID NOT-RUN` (exit 4) for a build that gave no result: nix or lake
did not start, the build stopped without a diagnostic of Lean, or it ran out of time. The script goes
on with the other rows, then names these and exits 1. It also exits 1, naming them, when `ONLY` holds a
name that is no row of the script, and when no row was run at all (`rows.sh`).

A proof replaced by `sorry` stays within its declaration. A proof written on one line is not replaced,
so a stage where one fails ends `STAGE-NOT-ISOLATED`. A stalled `signer_decide` is first asked again
with `decide`, also when such a proof fails beside it and when `ROUNDS` is spent.

To run, make a work directory `$MUT` holding: a copy of the whole `lean/` project as `$MUT/lean`;
a copy of `lean/CardanoKeri/Signer` as `$MUT/pristine/Signer` (the tree to mutate); an empty
`$MUT/log`; and `one.sh`, `rows.sh`, `closure.pl` and `sorry_iff.pl` beside the campaign script. Export `MUT`
and, to serialise builds on a shared machine, `HEAVY_LOCK` (a lock file path), and run
`mutants.sh` or `mutants2.sh`; `DRY=1` only checks that every edit applies. Run one campaign at a
time in a work directory: a second run there, a dry run included, rewrites the files under the
first. The runs recorded here used the same files; the paths of the machine they ran on were
replaced by `MUT` and `HEAVY_LOCK` when the harness was added to the repository.
