# Sign outside the run: stage a bundle, then Singular signs and sends it

Sources: the usage a registry command prints when it is refused for a missing setting (the registry commands have no help text; "a write needs --koios-url, --network-magic and a signer: --signing-key-vault FILE (recommended), or --wallet-address ADDR with --bundle FILE, or --signing-key FILE"); the demo run (`demo-452.md`). **Signing and sending belong to Singular and are written up in its own skill, `skills/singular` in lambdasistemi/singular (`references/sign-and-submit.md`): load that skill for them; this page does not repeat it.**

Use this route when the person wants to see what is signed before signing, or signs on another machine.

## The ckeri half: stage (writes a bundle, signs nothing, sends nothing)

The same command as the journey, with the signer `--wallet-address ADDR --bundle FILE` in place of `--signing-key-vault`. Example for a registration:

```sh
ckeri registry register --koios-url <KOIOS_URL> --network-time <NETWORK_TIME_DIR> --network-magic <MAGIC> --blueprint <BLUEPRINT> --state-token <STATE_TOKEN> --wallet-address <CONTROLLER_ADDRESS> --bundle <BUNDLE_FILE> --kli-export <INCEPTION_EXPORT>
```

`BUNDLE_FILE` must not exist yet. It prints a JSON receipt with `outcome` `waiting-for-signatures` and **exits 19**: expected here, not a failure. `bundle.written` names the bundle, `bundle.signers` the address that must sign, and `expected` holds what the transactions will produce once sent (for a booking: `booking-output`, `deadline-ms`).

**What the signer needs.** A bundle that a registry command stages is version 2: it carries the transactions that made what its bodies spend. Signing it takes `ckeri` 0.14.0 or later, or `cwt` 0.3.0 or later. An older one refuses it before anything is signed: `the bundle's version is 2, and this codec reads only version 1`. Say so before the bundle is sent to another machine.

## Read the bundle before it is signed

The bundle is an asset: read it yourself and tell the person, for each body, its step name, its identity, its **deadline** and the signer address; compare the signer with the person's address (`signing-checklist.md`). A body whose deadline has passed is refused later as expired: stage again. How long a booking's bodies stay valid is the registry's booking width (`journey-deploy.md`); the receipt's `actual-width-ms` is the booking's own interval, and each body's deadline in the bundle is what decides whether it is still valid.

## Then

The person signs with Singular (`ckeri wallet sign`, the person's vault and passphrase) and sends (`ckeri wallet submit`): follow `skills/singular`. After the send, the receipt's `identity` of the booking equals `expected.booking-transaction`. A provider failure on the send: `koios-recovery.md`.
