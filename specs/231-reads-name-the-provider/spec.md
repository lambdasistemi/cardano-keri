# A read that cannot reach the provider says so in one line

Issue: https://github.com/lambdasistemi/cardano-keri/issues/231 (its part on the commands that read the chain; catching every other exception at the top level, and a flag that shows the trace, stay open there)

## Story

As a person who runs `ckeri status` or `ckeri checkpoint` while the provider drops connections, I want one line that says what could not be read and that I can try again, so that I do not take a network fault for a crash or for an answer about the identifier.

## Facts the slice builds on

- With a provider that refuses the connection, `status`, `checkpoint` and `attestation read` end with status 1 and print `ckeri: Uncaught exception …ProviderUnreadable`, the message `the provider could not be read: ProviderUnavailable <not published>` and a call stack.
- The registry write commands end the same condition with status 12, `node-unavailable` (`preflight`, offchain/registry-commands/Cardano/KERI/Deployment/Registry/Write.hs). `providerOutage` (SessionReads.hs) says which failures are the provider's; `unreadable` (Derivation.hs) throws `ProviderUnreadable`.
- An identifier with no checkpoint is an answer: `checkpoint: none (…)`, with a status of its own.

## Requirements

- **one-line**: a command that only reads the chain and cannot read the provider prints one line on standard error: what could not be read, the host of the provider, and that the command sent nothing and can be run again. No exception name, no call stack, no path, query, user or token of the address, and nothing the provider answered.
- **status-12**: it ends with status 12 and prints nothing on standard output, whether the provider refuses the connection, does not answer in time or answers what cannot be read.
- **answers-keep-theirs**: an identifier that is not registered, a link that does not verify and a refused argument keep their texts and statuses.
- **every-reader**: the commands that read the chain are listed with what each does today, and those that share the function are repaired together: at least `status`, `checkpoint` and `attestation read`.
- **docs-follow**: the refusals page and the page on reading say the line and the status, and that it says nothing about the identifier.

## Model position

Below the model: what a read command prints when it has no answer.

## Out of scope

- Any other uncaught exception, and a flag that shows the trace: issue 231.
