# A signer's wallet checks ckeri's transactions against ckeri's rules (issue 749)

Model position: the attestation burn rule is Inside, at the Lean revision
`ff51de7c65bf8a372e7afeadc612c48adf2b7d87`: it enforces the freshness
attestation burn (`CardanoKeri.Freshness.Action.burn`,
`CardanoKeri.Freshness.burn_ok_iff`: the acting holder erases one chosen
token, and nothing else changes), with the chosen token taken from the
signer's configuration. The overlay command is Below: it reads the registry
and writes the deployment's identities and the signer's choice; no behaviour
the model observes changes and no validator byte moves.

## User stories

1. As a holder of freshness attestations, I give my wallet a rule file and an
   overlay that names the attestation I chose to burn, and the wallet refuses
   a burn transaction that burns any other attestation, or more than the one
   I chose, before I sign it. The chain accepts any burn without evidence;
   this is my only protection.
2. As a signer, I write the overlay for a registry with one `ckeri` command,
   from the registry's state token alone, without computing applied script
   hashes by hand.
3. As a reader, I learn from one page what the rules protect, how to
   configure them, which rules wait for features of the transaction graph and
   which checks are left to whoever assembles the transaction.

## Requirements

- overlay-names-the-deployment: `ckeri registry overlay`, given the registry the way the other registry
  commands are (`--registry` or `--state-token`), writes to `--overlay-out` an
  overlay file (the cardano-ledger-rdf overlay format) whose
  entities name the registry's deployed scripts by their applied hashes, as
  the chain resolves them for that state token: the application, the state
  program, the checkpoint validator and the freshness attestation policy.
  Entity names are stable and documented; they are the names rule files join
  on.
- overlay-names-the-chosen-burn: with `--burn-attestation <token name>`, the
  overlay also names the chosen attestation as an asset under the
  registry's freshness attestation policy.
- overlay-refusals: a state token the chain does not resolve, a registry of an
  earlier generation, a token name that is not hexadecimal, or an output file
  that already exists is refused by name, with a non-zero exit, before
  anything is written.
- overlay-help-snapshot: the command's help is bound to a golden file, like
  the other registry commands' refusal tails.
- burn-only-the-chosen-attestation: the rule file
  `rules/attestation-burn-only-chosen.shacl.ttl` reports a violation on a
  transaction, when the overlay names a chosen attestation, unless the
  transaction's mint has exactly one negative entry, and that entry is the
  chosen attestation with quantity −1. The rule names its Lean source. It
  uses only the supported subset of the wallet's rule checker (basic graph
  patterns, `FILTER` with comparisons and boolean connectives, `FILTER EXISTS`
  and `FILTER NOT EXISTS`) and lists the features it uses in its header.
- rule-fires-and-passes: the rule passes on the real burn transaction of the
  devnet attestation journey, checked with the overlay `ckeri registry
  overlay` wrote for that registry; it fires on a burn of a different
  attestation and on a burn of two attestations. The checks run
  `cq-rdf shacl` in hosted CI.
- signer-rules-page: a documentation page, published with the site, carries
  the stories above, a diagram of the signing flow (bundle, graph, overlay,
  rule, verdict), the overlay's entity names, the rule, the rules that wait
  for typed ckeri datums and redeemers in the graph, and the checks left to
  transaction assembly (collateral, where reference scripts and premint
  tokens go, where a return's tip goes), each with why.

## Rejection behaviour

A line the command cannot read (a missing or unknown flag, a burn token name
that is not 64 hexadecimal digits) is refused like every registry command's:
one line naming the cause, then the usage and the hint, exit 2. A refusal while
running (a state token the chain does not resolve, a registry of an earlier
generation, an output file that already exists) is said as the other registry
commands say it, with the cause and that nothing was spent, with the client
refusal's exit status (10), before anything is written.

## Observable success

The commands of plan.md "Checks" exit zero on the final candidate, and hosted
CI is green on the pushed head.

## Not in this issue

Rules reading fields inside ckeri's datums and redeemers; rules for kinds no
`ckeri` command writes; changes to cardano-ledger-rdf or to the wallet.
