# What ckeri prints of the provider's address holds nothing secret

Issue: https://github.com/lambdasistemi/cardano-keri/issues/948

## Story

As a person whose provider's address carries a password or a token, I want `ckeri` to name where an answer came from without repeating the secret, so that I can show my terminal or keep the output.

## Facts the slice builds on

- `status` and `checkpoint` open every answer with `source: <the address as given>`, and `attestation read` prints it too; a user, a password and a query are printed with it.
- An address that cannot be parsed is repeated whole in the refusal of the provider.
- The token of `--koios-token-file` is not printed.

## Requirements

- **shown-parts**: whatever `ckeri`'s own commands print of the provider's address is its scheme, host, port and path; never a user, a password, a query or a fragment.
- **unchanged-without-secrets**: for an address that has none of these the printed text is, character for character, what it was.
- **unparsable-not-repeated**: an address that cannot be parsed is refused without being repeated; the refusal names the flag or the setting it came from.
- **one-function**: one definition decides what is shown, used by the source line, the refusals, `attestation read` and the line of a read that cannot reach the provider (issue 231, which shows the host alone).

## Model position

Below the model: what a command prints.
