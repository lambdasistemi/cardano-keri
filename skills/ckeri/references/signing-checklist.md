# Before anything is signed

Tell the person, and have them confirm, each line before they run a command that signs or submits:

1. **Network.** Local test chain (magic 42) or preprod (magic 1). The `ckeri registry` commands refuse mainnet; `ckeri wallet` takes its magic (764824073) like any other, so read the magic of a bundle and of a `wallet send` yourself. On **preprod you need the deployment owner's written go** in this conversation, quoted by you; without it, stop and say so. (the help of `ckeri wallet submit` names the magics; the wallet page, `docs/wallet.md`, says the passphrase variable `CWT_PASSPHRASE` is refused on mainnet, preprod and preview.)
2. **Registry.** The state token in the command equals the `state-token` of `singular.json`; for preprod, equals the one the deployment owner named.
3. **Which wallet signs and pays**, and that it is the right role (controller books, folder folds, anyone returns).
4. **What the transaction does and costs**, in one sentence from the journey page and the amounts from `demo-452.md`.
5. **What is signed.** For a staged bundle (`journey-external-signing.md`): show the bundle's content before the person signs it: for each body its step name and identity, its deadline, and the signer address (the help of `ckeri wallet sign`; the skill `skills/singular` has the signing steps). Read the bundle file, do not ask for the person's key.
6. **The passphrase stays with the person**: they type it at their terminal or give it on a descriptor they hold. You never see it.
