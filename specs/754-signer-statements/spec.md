# A signer's wallet refuses any ckeri transaction beyond the step's payments and the deployment's scripts

Issue: https://github.com/lambdasistemi/cardano-keri/issues/754. Model position: **Inside**. The work adds declarations under `lean/CardanoKeri/` at the accepted model revision on `main` (52dbd45f). Each new declaration is a check on the signer's side: no existing step's acceptance changes, and no validator changes.

## Stories

### Statements in the model

A signer is about to sign a transaction that a ckeri command built for one step. The signer checks two statements:

- **Nothing but the step's payments.** Every output is placed by the step, or it is change returning to the payer.
- **Only the deployment's scripts.** Every mint, script spend and script run belongs to the ckeri deployment.

The signer signs only when both statements hold and the step itself accepts the transaction. The model states both statements for every step:

- the application steps;
- checkpoint register, rotate (keep and deposit), freeze, top-up and convict;
- commitment open, reveal and sweep;
- freshness attestation mint and burn.

### Protection

When the signer accepts a transaction:

- the payer receives everything the step does not place;
- no script outside the deployment runs.

### The known attacks are refused

Branch `explore/rdf-nothing-but-payments` (commit 2659e018) holds a necessity witness for each step: a transaction the model accepts that breaks one statement. The signer refuses every one of them.

### The honest transaction still passes

The same witnesses, without the alteration, are accepted by the signer. A signer that refuses everything does not count as protection.

### Steps the model cannot see

The model has no transaction for the commitment and attestation steps. For each of them:

- the slice gives the step the transaction shape the statements need;
- that shape is taken from the deployed validator's own checks, cited by file and line;
- the shape is written down as a declaration, so a reader sees it is an assumption the model makes, not a proved fact.

### Rules the wallet runs

A wallet reads the rules as SHACL files. Each rule file:

- cites, in its header, the Lean declarations it implements and the necessity witnesses that make it needed;
- lists any row the transaction graph cannot express yet as waiting, rather than writing a check that pretends to cover it.

The existing burn rule's header also cites `Burn.another_may_be_burnt_instead` and `Burn.both_may_be_burnt`.

Run against the altered devnet transactions recorded in the necessity receipts, each rule refuses them. Run against the unaltered transactions, it passes them. The deployment's script hashes come from `ckeri registry overlay`.

## Acceptance

1. `lake build` under `lean/` is green:
   - no `sorry`;
   - every new theorem's `#print axioms` lists only `propext`, `Classical.choice` and `Quot.sound`;
   - this holds on a clean build.
2. Every guard has a mutant that some theorem kills. The mutants are recorded in `lean/SIGNER-STATEMENTS-MUTANTS.md`.
3. Before any proof was written, the statement audit returned READY-TO-PROVE on the statements commit.
4. The rule checks run as hosted CI steps, alongside `attestation-burn-rule`. Each rule passes the unaltered fixtures and fires on the altered ones, and a malformed input ends the check with an error.
5. `scripts/check-identities.sh`, `scripts/check-lean-traceability.sh` and `scripts/check-consumer-design.sh` are green. The registry-identities Lean revision and the validator conformance fingerprint are updated wherever those checks require it.

## Not in scope

- The rotate-keep discrepancy.
- Any validator change.
- The double-satisfaction lead, which is held separately.
