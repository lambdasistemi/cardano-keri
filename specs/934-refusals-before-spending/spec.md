# ckeri says why it refuses, and refuses before it spends (issues 934, 925, 923, 922, 921)

## Model position

Below. No rule of the registry, no datum and no validator changes. A command refuses earlier or says more; the transactions it sends when it does not refuse are the same.

## Stories

- A controller registers an identifier whose events are large. If the booking cannot fit the chain, they learn it before a certificate or a premint is paid for.
- A controller's wallet holds enough in total but too little that may be spent. They read how much is spendable and how much the step needs.
- The ledger refuses a transaction. The person reads the ledger's reason in one line and finds the whole answer in the receipt.
- A person reads a help page and sees which build it describes.
- A provider drops a submission of a vault write. The recovery page gives a route that works.

## Requirements

- **booking-fits-before-spending (934).** Before `registry register` submits or stages its first transaction, it knows whether the whole chain of them (chunk certificates, premint, booking) fits. It builds them in order over the wallet's outputs and the outputs the earlier ones will make, and evaluates each with the protocol parameters and the time of this run (Singular's `LocalEvaluation`). A booking that does not fit is refused with class client-refusal (exit 10); the refusal names the booking's units and the limits. Nothing is submitted, nothing is staged, and the journal holds no entry of the run.
- **a-fitting-booking-is-unchanged (934).** When the chain fits, the transactions sent are those sent today. The node's own evaluation stays and still decides; a difference between the two evaluations is reported, never hidden.
- **funds-named-before-spending (925).** When the wallet's spendable outputs do not cover what the steps need, the refusal comes at the same place, before anything is staged or sent. It names the lovelace that is spendable, what is needed, and what is held but not spendable (reference scripts, tokens), with the counting rule the deploy command uses since issue 943.
- **ledger-reason-in-one-line (923).** A write of `ckeri` that the ledger refuses prints the names of the ledger's failures in one line, and the receipt holds the ledger's full answer. This covers the writes `ckeri` sends itself. The sentence `ckeri wallet submit` prints belongs to cardano-wallet-tools and is not rebuilt here.
- **one-identity-line (922).** Every help page names the version and commit `ckeri --version` prints, for a build with a commit stamped in and for one without.
- **recovery-that-works (921).** The recovery page gives, for a write signed in the run from a vault, the route that works on what the run leaves on disk: check the saved bundle, sign it again with the same vault, submit until nothing is missing. A test drops a submission and follows the page's commands to the end.
- **shown-at-the-terminal.** Each requirement is proved through the packaged command, with its exit status, what it prints and its receipt, and not only in a unit test. The test that shows the defect comes first and fails on the base.

## Out of scope

The deploy's refusals (912, 914, 920), the rebuild of an expired body (911), and reasons lost inside Singular or cardano-wallet-tools: those are named with their evidence for an upstream report.

**booking-fits-before-spending** does not cover another program spending from the same wallet between the rehearsal and the sending: a second `ckeri` on that wallet and registry is refused by Singular's lock, and for anything else the same gap exists between any two steps of any write.
