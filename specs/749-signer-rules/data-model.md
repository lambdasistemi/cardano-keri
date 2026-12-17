# Data (issue 749)

- Overlay: the cardano-ledger-rdf overlay document (`entities:`), each entity
  a `name` and one of `script` (a script hash) or `asset` (`policy`, `name`).
- Entity names, stable: `ckeri.application`, `ckeri.state-program`,
  `ckeri.checkpoint`, `ckeri.freshness-attestation-policy` (scripts), and
  `signer.burn-attestation` (asset: the freshness attestation policy and the
  chosen token name), present only when a burn is chosen.
- Validation: every hash is the one the resolver returns for the state token;
  the token name is hexadecimal; the output path does not exist yet.
