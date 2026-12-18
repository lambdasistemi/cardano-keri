# Modules (issue 749)

- `Cardano.KERI.Deployment.Registry.Command.Overlay` (registry-commands):
  the overlay command. Depends on the registry resolver
  (`Command.Common`) and on the freshness attestation policy's application
  (as `Command.Attestation` applies it); nothing depends on it but the
  command line. It renders the overlay (data-model.md) and writes it.
- `Cardano.KERI.Deployment.Registry.Command.Line` and `Cardano.KERI.CLI`:
  gain the `overlay` verb in the registry group, read by Singular's reader
  like the other registry verbs.
- `rules/` (repository root): the shipped rule files, one per rule, with
  their fixtures under `rules/fixtures/`.
- The rule check: a flake check of the offchain flake that runs `cq-rdf` over
  the fixtures; the devnet part lives in the attestation journey's e2e module.
