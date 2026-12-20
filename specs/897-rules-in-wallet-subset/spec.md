# The wallet loads ckeri's rules (issue 897)

## Story

A person signing a ckeri transaction with the wallet (`cwt bundle check`, `cwt sign`) points it at ckeri's rules. The wallet loads them and checks the transaction:
- an honest transaction of each step passes;
- a transaction with a stranger output, a foreign output or a foreign script added is refused, with the rule's message.

Today the wallet refuses all three rules at load, before checking anything.

## Requirements

- **rules-in-wallet-subset.** Every shipped rule compiles under the rule subset of the cardano-ledger-rdf library that the wallet links:
  - focus by `sh:targetSubjectsOf`;
  - a FILTER holds one comparison;
  - FILTER NOT EXISTS is allowed;
  - no `||`, `&&`, `!` or FILTER EXISTS.
- **checked-by-the-wallet-checker.** CI runs the rules with `cq-rdf` built from cardano-ledger-rdf main 59192b2 (or its 0.5.2.0 release), which uses that library.
- **same-judgements.** The signer-rules and attestation-burn-rule checks keep every report and every control they run today:
  - each rule reports each altered fixture and passes each unaltered one;
  - a missing overlay input is reported;
  - a malformed input ends the check;
  - the held fixtures report more when altered.
- **rule-set-package.** The rules ship as a rule set package (cardano-ledger-rdf docs/rule-set-package.md, format 1):
  - a manifest;
  - the three rules;
  - the overlay;
  - the blueprints of the application's and the checkpoint's datums by applied script hash, where a rule reads a typed datum;
  - for each rule, satisfying and violating examples that are Conway transactions, with their producers where a rule reads a spent output.
  `cq-rdf rules check` passes it in a hosted job, and `cwt bundle check --rules DIR`, built from cardano-wallet-tools main, loads it.
- **package-for-a-payer.** A user makes the package for their own deployment and payer with ckeri once (`ckeri registry overlay --payer` today writes the overlay part), and signs with `cwt` alone afterwards.

## Rejection

- A shipped rule the library refuses fails CI.
- A package the loader refuses fails CI.

## Model position

Below. No Lean change. The rules keep implementing, in part, `CardanoKeri.Signer.NothingButPayments`, `CardanoKeri.Signer.CheckpointNothingButPayments` and `CardanoKeri.Signer.OnlyDeploymentScripts`, and the burn rule keeps `Burn.another_may_be_burnt_instead` and `Burn.both_may_be_burnt`, at main 569af6c3. A rewritten rule reports the same transactions as before. A change to what is reported is out of scope and goes back as a question.
