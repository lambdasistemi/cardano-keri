#!/usr/bin/env bash
# From lean/ after building the library, run
#   lake env bash earlier-refutation-mutants/run.sh
# The faults of the refutation by an earlier rotation, applied to the accepted
# suspension machine by the runner of its mutant ledger.
exec bash "$(dirname "$0")/../checkpoint-suspension-mutants/run.sh" earlier-refutation-mutants
