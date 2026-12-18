# Data (issue 749)

- Overlay: the cardano-ledger-rdf overlay document in its Turtle form, read by
  `cq-rdf overlay --in`: each entity a `cardano:Entity` with an `rdfs:label`
  (its name) and one `cardano:hasIdentifier`, an identifier of leaf type
  `PaymentScript` (a script hash) or `AssetClass` (policy and token name bytes,
  as the transaction graph spells them). The YAML form cannot spell a token
  name of raw bytes.
- Entity names, stable: `ckeri.application`, `ckeri.state-program`,
  `ckeri.checkpoint`, `ckeri.freshness-attestation-policy` (script identifiers), and
  `signer.burn-attestation` (an asset identifier: the freshness attestation policy
  and the chosen token name), present only when a burn is chosen.
- Validation: every hash is the one the resolver returns for the state token;
  the token name is hexadecimal; the output path does not exist yet.
