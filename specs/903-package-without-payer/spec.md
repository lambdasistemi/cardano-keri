# One rule set package per registry: the payer comes from the signer's own overlay

Issue: https://github.com/lambdasistemi/cardano-keri/issues/903

## Story

As a signer, I want to fetch one rule set package for the registry I sign for, the same for every signer, and add my own address with `cwt local-overlay`. I should not need a package written for me.

## Fact the slice builds on

`cwt local-overlay` (cwt 0.8.0, docs/bundle.md "Local overlay") writes the payer exactly as ckeri's package overlay does today:
- an entity labelled `signer.payer`, with a `PaymentKey` identifier;
- a second entity labelled with the address text, with the same identifier.

The rules match the payer by that label. So the rules need no change. The payer leaves the package and arrives in the signer's overlay.

## Requirements

- **package-without-payer**: `ckeri registry rules-package` takes no payer option, and the package's overlay holds no `signer.payer` entity and no address-labelled payer entity.
- **one-package-per-registry**: two runs over the same registry write byte-identical packages, and a test fails otherwise.
  - Burn-step and other-steps become one package if the attestation burn rule can be limited to transactions that burn, and still report what it reports today. Otherwise the two stay, and the docs say which to use.
- **payer-from-the-local-overlay**: each rule's examples carry a local overlay in cwt's layout. The repository's checks join it to the package overlay, as `cwt sign --local-overlay` does. Every honest example passes, and every altered one is refused.
- **the-local-overlay-adds-only**: no statement of the package's overlay is about a term the local overlay declares. A test feeds cwt 0.8.0 the package with a local overlay and requires no "local overlay refused" line.
- **wallet-receipt**: with the released cwt 0.9.0 binary, `cwt sign --rules DIR --rules-identity ID --local-overlay FILE` on the examples (online, then with no network) signs every honest example and refuses each altered one before asking for the passphrase. `cwt bundle check --rules` takes no local overlay in this release, so without the payer it reports the honest change as an output to a stranger; the receipt records that as the expected result, and the docs say to check with `cwt sign`, which applies the rules and shows the view before the key is opened.

## Model position

Inside: the `CardanoKeri.Signer` statements take the payer as a parameter. The signer now supplies it, and the statements are unchanged.

## Out of scope

- `ckeri wallet local-overlay` (it waits for issue 902's wallet half).
- The signer journey page (issue 904).
