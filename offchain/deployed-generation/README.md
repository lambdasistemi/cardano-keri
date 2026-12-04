# The deployed generation's blueprint

`plutus.json` is a projection of the Aiken blueprint of the sources of the deployed generation: the validators this
registry publishes or applies (the application, the booking attestation policy, the hash-proof policy, the checkpoint
validator, the four observers, the commitment program, the endpoint board program the census applies and the example consumer of the local-chain journeys), with their titles, redeemer and parameter schemas, compiled
code and hashes, and the schema definitions those use; no description text, and none of the other programs of the full
blueprint (the other programs of the repository and the seeding policy). The full blueprint is
what `nix build .#plutus-blueprint` gives (aiken v1.1.23) for the sources of main at
`811be82cf0fa3a6d7bce24e2e33ee2aaf2e03eab`: the validators of the deployed generation have not changed since it was
deployed. Its checkpoint validator reads the advance observer's withdrawal; it carries neither `event_attestation` nor
`advance_attestation`.

`just check-deployed-blueprint` (the hosted step of the same name) rebuilds the full blueprint of that revision and fails
unless this file is exactly its projection (`scripts/deployed-blueprint.mjs`). The same command runs controls that must
make the equality fail: an excluded validator, a description or an unused definition added back, a kept validator
removed, a compiled program altered.

The observer-era derivations (`deriveV1Scripts`, `deriveRegistryScripts`, the registry deployment), the builders, the
journeys and the identities page's deployed rows are of that generation and run against this file (`KERI_CHECKPOINT_BLUEPRINT`); `ckeri`
takes it by default, and `--blueprint` or `CKERI_BLUEPRINT` select another. The current source build
(`KERI_ATTESTED_BLUEPRINT`) is of the attested generation, which the observer-era derivations refuse; it has identities of its own (the
page lists them in rows of their own). The registry commands (`register`, `fold`, `return`, `advance`) name a registry by its state token and
read its generation from the chain: the derivation runs over the one blueprint given with `--blueprint`, and a blueprint that derives another state
policy than the token's is refused by name (`registry-predates-attestation`) after the reads that decide it, with nothing built or sent
(`RegistryDerivationSpec`, `RegistryGenerationRoutingSpec`). There is no second candidate: over a registry of the attested generation they are run with
the attested blueprint of the revision, built as below. `ckeri checkpoint` and `ckeri status` still use the blueprint they are given and a
reference record of the other generation, or a record that names other policies than the blueprint derives, is refused by name before any
reference output or provider is read (`RegistryReadbackCommandSpec`).

The file's SHA-256 is pinned in `AdvanceAttestationBoundarySpec`; it changes only by a decision to move the deployed
generation.

A caller gets the attested blueprint of the revision it runs by building the flake output
that revision names, which is a file (its SHA-256 is that of `KERI_ATTESTED_BLUEPRINT` in the development shell):

    ATTESTED="$(nix build --no-link --print-out-paths "<flake>#plutus-blueprint")"      # <flake> is the offchain directory of the revision, the same one `ckeri` is built from
    ckeri registry advance --blueprint "$ATTESTED" --state-token POLICY.NAME --aid ... --rotation-export ...

`just check-advance-blueprint` runs exactly that through the installed `ckeri` with no inherited variable and a local provider
(`scripts/check-ckeri-advance-blueprint.sh`). The command does not choose the blueprint itself: the blueprint of the registry's generation is given with `--blueprint`.
