# A write that signs in the run rebuilds a body whose window closed

Issue: https://github.com/lambdasistemi/cardano-keri/issues/911 (the rebuild during one run; resuming a run that stopped partial is https://github.com/lambdasistemi/cardano-keri/issues/939)

## Story

As a person running a registry write that signs in the run (a key file), I want a transaction whose validity window closed before it reached the chain to be rebuilt and sent again by the command itself, so that I do not have to run the whole command again near an epoch boundary or on a slow signer, and so that nothing is spent twice.

## Facts the slice builds on

- The writes build each body with this program's builders and hand it to Singular's submit core one at a time (`leaveThrough`, offchain/registry-commands/Cardano/KERI/Deployment/Registry/Write.hs, over `submitBuilt` of Singular.CLI.Session). Today the build handed to `submitBuilt` returns a body already built.
- When a submitted transaction's validity window closes with no block taking it, the submit core ends that wait with a typed failure (Singular's `WaitFailure`, reported by Singular.CLI.Finish as "not on the chain and nothing was spent by it: run the command again"). The run then ends, and the person runs the whole command again.
- A staged run (`--bundle`, signed outside) only stages bodies; it cannot sign again.

## Requirements

- **rebuild-expired**: in a run that signs in the run, when the submit core reports that a transaction's validity window closed and the transaction is not on the chain (its first output is not live and nothing it spends was spent by it), the command rebuilds that body from the current tip (new validity interval, the same inputs and outputs where still live) and hands it again. It does so at most two times for one body; a third closed window ends the run as today.
- **nothing-twice**: a body is never handed again when the chain shows it or any transaction that spends its outputs; a rebuilt body replaces the expired one, which can no longer land. The transactions after it are built on the rebuilt one.
- **said-in-output**: each rebuild is named in the output at a terminal (one line: which step, the closed window, the new one) and in the JSON receipt (the step, how many rebuilds, the expired transaction's identifier and the one sent).
- **staged-unchanged**: a staged run (`--bundle`) keeps today's behaviour.
- **docs-follow**: the user guide's and the ckeri skill's description of a write that signs in the run say that an expired body is rebuilt at most twice and how it shows; refusals-and-exit-codes keeps the end after the second rebuild.

## Model position

Below the model: how the command submits the transactions it built. No transition, guard, value flow, validator or script hash changes; a rebuilt body carries the same effect.

## Out of scope

- Resuming a run that stopped partial after a provider drop (a new run sending only what the chain lacks): issue 939, built on Singular issue 897 first.
- Staged bundles.
- A vault run. It stages its bundle and hands it to the wallet, so it still stops with "run the command again"; the rebuild there needs https://github.com/lambdasistemi/singular/issues/898 first.
