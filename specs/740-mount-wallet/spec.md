# Mount the shared wallet command tree as `ckeri wallet` (issue 740)

Model position: Below. Command-line tooling only. No behaviour of the Lean
model changes: registry writes, their bundles and the checks they make are
untouched, and no validator byte moves.

## User stories

1. As a ckeri user, I create a vault, build a payment, sign a bundle and
   submit it with `ckeri wallet …`, without installing `singular` or `cwt`.
2. As a ckeri user who books a registry write with `--bundle`, I sign and
   submit that bundle with `ckeri wallet sign` and `ckeri wallet submit`.
3. As a ckeri user, I set the network, the Koios provider and my signing key
   once, through the shared wallet settings (`CWT_*` variables, the shared
   flags, the wallet configuration file), and every ckeri command reads them.
4. As a ckeri user upgrading from 0.8, a stale `CKERI_KOIOS_URL` in my shell
   or `--wallet-skey` in my script is refused by name, never silently ignored.
5. As a ckeri user or packager, `ckeri --version` tells me which
   cardano-wallet-tools release and commit the program embeds.

## Requirements

- wallet-tree-mounted-unchanged: `ckeri wallet` is the command tree of
  cardano-wallet-tools v0.2.0 mounted under `wallet` with the library's
  `WalletMount`; its commands, flags, variables, configuration keys, help
  pages and exit statuses are the library's. Help of `ckeri wallet <command>`
  equals `cwt <command>` after replacing the invocation, for every command of
  the tree.
- version-names-wallet-library: `ckeri --version` prints, beside ckeri's own
  version, a row naming the wallet library's version and the commit it was
  built from, in opt-env-conf's version row, as Singular does.
- shared-settings-only: every ckeri command, the registry commands,
  `checkpoint` and `status` included, reads the network, the Koios provider,
  the signing key and the vault only through the shared settings of
  cardano-wallet-tools. Settings that belong to ckeri alone (the blueprint,
  the registry, the AID, the node socket of the status backend) stay ckeri's.
- retired-settings-refused-by-name: each removed name is refused by name when
  present, with a non-zero exit, before any network or signing step:
  `CKERI_KOIOS_URL`, `CKERI_KOIOS_TOKEN_FILE`, `CKERI_VAULT`,
  `CKERI_SIGNING_KEY_FILE`, any `CKERI_*` network-magic name, the
  `SINGULAR_*` network, provider, vault and passphrase variables Singular
  2.0.0 removed, `--wallet-skey` (flag and `wallet-skey` key), and the network
  and provider keys of `singular.json` and of ckeri's own configuration file.
- registry-bundles-through-ckeri-wallet: registry writes that offer
  `--bundle` keep doing so; the bundle is signed with `ckeri wallet sign` and
  submitted with `ckeri wallet submit`.
- koios-confined: no Koios call outside provider construction (the existing
  check-koios-confined gate).
- docs-name-real-commands: the ckeri wallet docs page is the generated page of
  the mounted tree, included unchanged; every `singular wallet sign` and
  `singular submit` in the runbooks and in `skills/ckeri` becomes
  `ckeri wallet sign` / `ckeri wallet submit`; the CI check that refuses
  commands the built programs lack covers the new names.
- validator-bytes-unchanged: no deployed script, blueprint or validator hash
  changes. If one would, work stops and the desk is asked.

## Acceptance (observable)

- devnet-wallet-send-sign-submit: in the e2e suite on a devnet,
  `ckeri wallet send`, `ckeri wallet sign` and `ckeri wallet submit` each run
  through ckeri's mount and the result is seen on chain.
- registry-journeys-through-ckeri-wallet: the registry journeys of the e2e
  suite sign and submit through `ckeri wallet` on the devnet.
- preprod-payment-recorded: once, after the devnet rows pass, one payment with
  `ckeri wallet send` from the project's preprod payment key to its own
  address; the ckeri wallet docs page records the command line (paths only),
  the transaction id and a preprod explorer link.

## Rejections

- A retired name present: refused, naming the name and its replacement.
- A wallet configuration file named and absent: refused, as the library
  refuses it.
