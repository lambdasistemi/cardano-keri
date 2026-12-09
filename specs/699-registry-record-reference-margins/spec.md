# Spec: margins of rotation and freeze with one more reference input (#699)

Issue: https://github.com/lambdasistemi/cardano-keri/issues/699
Part of: https://github.com/lambdasistemi/cardano-keri/issues/698
Context: https://github.com/lambdasistemi/singular/issues/855

Model position: Below. A measurement that informs a design decision; no
behaviour of the registry, its scripts or its commands changes.

## User story

As the person deciding whether the checkpoint validator and the change policy
can become generic scripts that learn their registry from a record, I want to
know, from transactions measured on a local devnet, how much of Cardano's
transaction size and execution limits a rotation (advance) and a freeze use
today, and how much one more reference input holding a registry record costs
them, so that I can tell whether the generic shape fits.

## Requirements

- **today-measured**: today's rotation and today's freeze of the attested
  generation (the one with the change policy and the checkpoint validator) are
  built and evaluated on a local devnet; the report gives, per transaction, its
  size in bytes, and per script (per redeemer) its execution memory and steps,
  plus the totals.
- **limits-named**: the limits the margins are taken against are read from the
  devnet's protocol parameters and stated; mainnet's current limits
  (transaction size, transaction execution memory and steps, reference script
  bytes) are stated beside them with their source.
- **extra-input-measured**: the same two transactions are rebuilt with one more
  reference input: a UTxO holding a token that marks it as the registry record
  and an inline datum of a realistic size. No script changes. The report gives
  the same numbers and the difference from today, per script and in total.
- **datum-realistic**: the record datum's fields and byte size are stated and
  justified against what a registry record under the singular#855 shape names
  (at least the registry's identity, the state script hash and the application
  policy), and are no smaller than that.
- **lookup-estimated**: a minimal script that finds that reference input by its
  token and reads two fields of its datum is compiled with the repository's
  pinned Aiken and run on the devnet inside the measured transaction shape; the
  report gives its own execution memory and steps. It is not a shipped
  validator.
- **margins-tabled**: one table, per transaction (rotation, freeze) and per
  variant (today, with the input, with the input plus the lookup estimate),
  gives size, memory and steps used and the margin left against each limit.
- **conclusion-stated**: one paragraph says whether the generic shape fits for
  the checkpoint validator and for the change policy, and what the tightest
  margin is.
- **reproducible**: one command, run from a clean checkout with its own
  temporary directory, reproduces every number in the table; the raw output it
  printed for the reported run is kept beside the report.

## Not in scope

- Any change to a shipped validator, its compiled bytes, the blueprints, the
  `ckeri` command, the demo shell or the runbook.
- Anything on preprod or mainnet.
- Choosing the design: the report measures, the decision is #698's.

## Observable success

The report file exists in the pull request with the table, the conclusion and
the reproducing command; the command rerun on the head prints numbers equal to
the table's; the identity and blueprint checks of the repository are unchanged.
