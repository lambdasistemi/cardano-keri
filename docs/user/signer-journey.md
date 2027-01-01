# Sign a ckeri transaction with cwt alone

Someone, or some program, hands you an unsigned [bundle](../wallet.md) of a ckeri transaction and asks for your signature. You have the wallet tool `cwt` and your signing key. You do not have `ckeri`, a node or a network connection when you sign. This page walks through what you do, what `cwt` shows you, and what a refusal looks like.

## Who this is for

You are the person who signs, the payer of the step. Your story:

1. you get the registry's rule set package and its identity from where the registry publishes them;
2. you write your own overlay from your key, which tells the rules who you are;
3. you check the bundle with `cwt bundle check` and your overlay, which opens no key;
4. you let `cwt sign` apply the same rules and show you what the transaction does, before it opens your key;
5. you sign with no network and hand back the witness.

The rules themselves, what each one refuses and what none of them checks yet are on [Check a transaction before you sign it](signer-rules.md). This page is the walk through them with `cwt`, and does not repeat that page.

```mermaid
flowchart TB
    package["the registry's package<br/>and its identity"] --> sign
    key["your signing key"] --> overlay["your overlay<br/>cwt local-overlay"]
    overlay --> check["cwt bundle check<br/>the rules, no key"]
    check --> sign["cwt sign<br/>rules, then the view"]
    bundle["the unsigned bundle"] --> sign
    sign -->|a rule refuses: exit 25, nothing signed, key never opened| stop["do not sign"]
    sign -->|the view is what you expected| witness["your witness<br/>handed back"]
```

Every view and every refusal below is a file produced by `scripts/check-signer-journey.py` from the examples of the committed packages (`rules-packages/`), run with cwt 0.15.0, which is also the release `ckeri wallet` mounts, and the repository's checks write them again and compare them on every change: a page that says what a release prints stays true, or the check fails. The key is the repository's test key; the addresses are test addresses (network magic 42, a development network).

## What you need

- `cwt` [release 0.15.0](https://github.com/lambdasistemi/cardano-wallet-tools/releases/tag/v0.15.0) or later, the release the captures below come from. Release 0.8.0 is the first that reads your own overlay in `cwt sign`; release 0.10.0 is the first in which `cwt bundle check` reads it too; release 0.12.0 is the first that reads the datum of a spent output, which the refund address of a return is read from.
- Your signing key, in an age vault (`--signing-key-vault`) or a plain key file (`--signing-key`, for a test key).
- The unsigned bundle, a version 2 bundle (it carries the transactions that made the outputs the signing transaction spends, which the rules read).
- The registry's rule set package: one folder, and its identity.

## 1. Get the registry's package and its identity

The owner of a registry publishes two things next to the registry's state token and blueprint: the package folder that `ckeri registry rules-package` writes for the registry, and the package's identity, `sha256:` and 64 hex digits. The package is the same for everyone who signs for that registry: it names no payer. Two runs of the command over one registry write the same bytes, whoever runs them.

!!! note "Not published yet"
    The package of the preprod registry is not published yet: publishing it is a release step of the registry's owner. Until then, a package you fetch has no published identity to compare with, and you should not sign by it.

Which package to use for the step you are asked to sign:

| step you are about to sign | package | rules in it |
|---|---|---|
| the burn of an attestation you chose | the package of that registry written for that attestation (`burn-step`) | the burn rule, the payment rule, the rule on carried scripts, the rule on the scripts that run *(from the next release)*, the rule on the registry's tokens *(from the next release)*, the rule on the refund address of a booking *(from the next release)*, the rule on what lies outside the outputs, the two warnings |
| any other step | the package of the registry (`other-steps`) | the payment rule, the rule on carried scripts, the rule on the scripts that run *(from the next release)*, the rule on the registry's tokens *(from the next release)*, the rule on the refund address of a booking *(from the next release)*, the rule on what lies outside the outputs, the two warnings |

The burn package is one per attestation burned, because the burn rule needs to know which attestation you chose; a bundle for any other step is always refused by it. A burn checked with the other package passes the burn although it burns more than you chose, because that package has no burn rule: use the burn package for a burn. The page [Check a transaction before you sign it](signer-rules.md#let-the-wallet-run-the-rules) says what is in each. **A package written by `ckeri` 0.14.1 or earlier does not have the last two**, and nothing says so when you use it: [how to see which package you have](signer-rules.md#an-older-package-keeps-the-older-checks).

Pin the identity you were given when you check and when you sign (steps 3 and 4, `--rules-identity`): a folder that differs by one byte is refused before anything else is read. The identity of a folder you hold is on the first line of what `cwt bundle check` prints, `rule set: <name> <version> <identity>`, so you can compare it with the published one before you trust the folder.

## 2. Write your own overlay

The package is the same for everyone, so it cannot say which address is yours. Your overlay says it:

```text
--8<-- "docs-includes/signer-journey/local-overlay.txt"
```

It names your payment key as `signer.payer` and, under the same key, your address. `cwt local-overlay` reads the key and no network. `cwt address` prints the address of the key, which is the one the bundle's `signers` should name:

```text
--8<-- "docs-includes/signer-journey/address.txt"
```

Your overlay only adds. If it said something about a name the package defines, `cwt sign` would refuse it (`local overlay refused`) before the rules run. If it declared a payment key other than the key that signs, `cwt sign` refuses it too, but only once your key is opened, because it needs the key to compare: the view is shown first, then the passphrase is asked, then that refusal.

## 3. Check the bundle with your overlay

`cwt bundle check` is the first check, and it opens no key. Give it the package, its identity and your overlay (`--local-overlay`; release 0.10.0 is the first in which it takes one). It runs the offline checks of the bundle and the rules of the package with your overlay joined, and it prints the payment key your overlay declares: that key is compared with the key that signs only when you sign. For the honest example of the package:

```text
--8<-- "docs-includes/signer-journey/bundle-check-honest.txt"
```

The example `stranger-output` of the package, the same step with a third output at a payment key that is not yours, is refused with status 22. The command signs nothing in any case:

```text
--8<-- "docs-includes/signer-journey/bundle-check-refused.txt"
```

A rule can also only warn. A fee above 10 ADA, or more than 15 ADA of collateral that is lost if a script fails, goes to the network and to nobody else, so it is shown and refuses nothing: the check ends with status 0. When you sign, the warning is the last thing printed before your passphrase is asked. **Read it before you type the passphrase**: with the parameters of preprod on 24 November 2026 no step has to pay more than 8.942675 ADA, or to put more than 13.414013 ADA of collateral at risk, so whoever built this one asks for more than it needs.

```text
--8<-- "docs-includes/signer-journey/bundle-check-warned.txt"
```

Step 4 runs the same rules again before it shows the view, so a bundle that passes here can still be refused there (for the payment key, which is compared only once the key is open) but one refused here is never signed.

Without `--local-overlay`, `cwt bundle check` has no payer: it reports the package as lacking one (`write it with --payer`, which is the option of `ckeri registry overlay --payer ADDRESS`, the other way to check, with `cq-rdf`; see [Check a transaction before you sign it](signer-rules.md)) and the change of an honest bundle as an output to a stranger, and ends with status 22.

## 4. Check with `cwt sign`, and read the view

`cwt sign` does, in this order: read the package and check its identity, read your overlay and join it to the package's, read the bundle and run its offline checks, apply the rules, and show what each transaction does. Only then does it ask for your passphrase and open the key, and it compares that key with the bundle's signers before it signs: a key that is not one of them is refused. A refusal of the package, of your overlay's names, of the bundle or by a rule comes before that: your key is not opened and no witness is written. Every refusal of `cwt sign` ends with status 25, so the status alone does not say how far it got: an overlay that declares another payment key is refused after the key is opened, and a failure while writing the witness files can leave files that standard error names. Read the line that begins with `cwt:`.

For a vault, `--signing-key-vault alice.age` replaces `--signing-key signer.skey` and the passphrase is asked on the terminal (or read from a descriptor you pass with `--passphrase-fd`). Here the test key is a plain file, so no passphrase is asked. The step below is an example that the package writer builds, not a step of a registry: it spends a made-up output of 50,000,000 lovelace at your address, pays 2,000,000 back to you and 2,000,000 to the registry's application script, and takes a fee of 200,000. It is not balanced: the 45,800,000 lovelace that the inputs hold and the outputs and the fee do not take is not a fee, and a real step balances.

```text
--8<-- "docs-includes/signer-journey/view-payments.txt"
```

What each part means:

| line | what it tells you |
|---|---|
| `network: Development network (magic 42)` | the network that the magic you gave stands for. On a public network the line is `network: Mainnet · real ADA`, `network: Preprod` or `network: Preview` |
| `rule set: ckeri-signer-rules 1 sha256:…` | the package that was read and its identity; it is the one you pinned |
| `local overlay: me.overlay.ttl sha256:…` | your overlay was joined to the package's, and which bytes of it |
| `names: …` | where the names in the view come from: the package, or your overlay where a name is marked `[mine]`. An address or a key that neither names is marked `(unnamed)` |
| `bundle signers listed: N` | every signer the bundle lists, numbered; `[bundle signer N]` beside an address further down says it belongs to one of them |
| `transaction 1 of 1: …` | the transaction's identity, the hash of its body; your witness is a signature over exactly this |
| `net flow by owner:` | what the transaction takes from or gives to each owner in total, in ada, with what that owner spends and receives under it; tokens have their own lines. The total is what the transaction costs if its scripts succeed: the collateral is not in it and has its own lines, and when a bundle of version 1 shows no total the cost is unknown, not zero. `does not balance` says by how much what goes in and what comes out differ, which the ledger would refuse: this made-up step has it, a real step does not |
| `valid from:`, `valid until:` | when the transaction can be included. The line `valid until:` is its deadline, or says `no deadline`. On a development network a bound is shown as a slot, without a date |
| `fee`, and `donation` | what leaves the transaction without going to an output; a treasury donation shows as its own line right after the fee and is absent when there is none, as here |
| `output N: <address> … <amount> ADA, <n> assets` | each place the transaction pays. An address that the package or your overlay names is followed by its names in brackets (`signer.payer [mine]` for your address, `ckeri.application` for the registry's script), and by `[bundle signer N]` when the bundle lists it as a signer. An address that neither you nor the package named is marked `(unnamed)`. Under an output come its datum (`datum:` for an inline one, `datum hash:` for one given by hash) and a `reference script` row when it carries one; this example's outputs have neither |
| `inputs` | each spent output, with its address and value. `[mine]` after a name means the name came from your overlay, not from the package: here the input is at your address, which you named `signer.payer` |
| `collateral inputs`, `reference inputs`, `certificates`, `withdrawals`, `metadata`, `required signers` | a section with nothing in it says `none`, so its absence cannot be mistaken for an omission |
| `witness scripts` | the scripts the transaction carries, by hash and language, with their names from the package |
| `redeemers` | for each script the transaction runs, what it drives (a `spend` of an input, a `mint`, a `reward`, a `certifying`, a `voting`, a `proposing`) and the data it is given, shown as carried; this step runs none |
| the tab-separated rows | the asset flow: one row for the fee and each input, output and mint, with the asset, its quantity and the address, and the name the package or your overlay gives a credential, so a token that moves shows as a row. These rows give ada in lovelace (1 ada is 1,000,000 lovelace) and mark a name from your overlay `[local]`. An output row whose address has no name in brackets is one that neither you nor the package named |
| `cwt: signing with key file signer.skey, bundle signer 1` | the key that was opened, and its number in the list above. This line is printed when no rules were applied too, so it says nothing about them: what does is the `rule set: … sha256:…` line at the top, which you compare with the identity you pinned before you type the passphrase |

Two more examples of the package show the rows that this one has none of. The example that carries scripts, in its witnesses and as a reference script on an output, shows each with its name from the package:

```text
--8<-- "docs-includes/signer-journey/view-scripts.txt"
```

The burn example of the other package shows the mint row with the attestation's policy and name, and the name the burn package gives it, `signer.burn-attestation`, with the quantity `-1`:

```text
--8<-- "docs-includes/signer-journey/view-burn.txt"
```

In the asset flow, an output row whose address has no name in brackets is one that neither you nor the package named; when a step pays an address you did not expect, that is the signal to stop.

## 5. What a refusal looks like

This is the example above with a third output added, of 2,000,000 lovelace at a payment key that is not yours; both original outputs are kept (the example `stranger-output` of the package):

```text
--8<-- "docs-includes/signer-journey/refusal-stranger-output.txt"
```

A rule refusal comes before your key is opened: nothing was signed, no witness was written and no passphrase was asked. What to do: do not sign, and do not ask the sender to fix a detail. Ask whoever built the bundle why it pays an address that is neither yours nor one of the registry's scripts, and sign a new bundle only when you can say.

A rule is about one kind of harm. The burn example of the package built to burn another token of the same policy instead of the chosen attestation (and nothing else) is refused by the burn rule, which reports both that the chosen attestation is not burnt and that another asset is:

```text
--8<-- "docs-includes/signer-journey/refusal-burn-of-another.txt"
```

Read the exit status and the message together. Exit status 0 with `cwt: signing with key file …` means the transaction was signed with that key; it does not say that rules ran. The `rule set: … sha256:…` line at the top does: compare it with the identity you pinned before you type the passphrase. A `violation:` line means a rule refused the transaction, before your key was opened. Any other `cwt:` message with a non-zero exit is a refusal whose text says which input to fix: the package, its identity, your overlay, your key, the bundle, or an output folder that already holds the witness file.

## 6. Sign with no network

Nothing in `cwt sign` reads the network: the transactions come from the bundle and the evidence of what they spend comes with it. To see it, run the same command inside a network namespace that has no network at all, with `unshare -rn`. The command below is the one of step 4 with a destination of its own, `--out offline-witnesses`: `cwt sign` refuses to write a witness file that already exists, so the same command into the folder of step 4 would be refused. The file it writes is the witness. The repository's hosted check runs the same `cwt sign` inside a Nix build, whose sandbox has no network and no home, because its build machine does not allow `unshare -rn`; on a machine that does, the check runs the command shown as well and requires the same output.

```text
--8<-- "docs-includes/signer-journey/offline-signing.txt"
```

The witness file is named for the transaction it signs (its identity) and holds your public verification key and your signature over that identity; your signing key does not leave your machine. Hand it back to whoever sent the bundle: they submit the signed transaction. Signing changes only the witness set, so the transaction you checked is the transaction that goes out.

## Through `ckeri wallet`

`ckeri wallet` is the same tree of commands, mounted in `ckeri` (see [Keep a key, sign and send bundles](../wallet.md)). It is the wallet of cardano-wallet-tools 0.15.0, so `ckeri wallet local-overlay`, `ckeri wallet bundle check` and `ckeri wallet sign` take the words and flags this page gives to `cwt local-overlay`, `cwt bundle check` and `cwt sign`, the rule set package and your own overlay included.

A rule set package is named by `--rules`, by `CWT_RULES` or by `rules` in the wallet configuration file, so leaving out the flag does not by itself mean that no rule applies. When none of the three names one, `sign` applies no rule: it signs what it is given and shows what each transaction pays. Given the honest bundle of the package above and no rules, it says so, signs, and writes the witness:

```text
--8<-- "docs-includes/signer-journey/ckeri-wallet-version-2-bundle.txt"
```

That output is printed by the standalone cwt 0.15.0 (cardano-wallet-tools), the release `ckeri wallet` mounts; the check runs that program, not `ckeri wallet` itself, and reads the commands of `ckeri wallet` from [its page of commands](../wallet.md).

The bundle above is of version 2. A bundle that a registry command of `ckeri` stages is version 2 too: signing it needs `ckeri` 0.14.0 or later, or `cwt` 0.3.0 or later. An older one refuses it before anything is signed: `the bundle's version is 2, and this codec reads only version 1`. A payment bundle that `ckeri wallet send --bundle` writes is version 2 too, or version 1 when the transactions that produced its inputs cannot be read.

A check of this repository fails when this section stops being true: it builds the release that `ckeri wallet` mounts, from the commit `offchain/cabal.project` pins, runs the command above with it and compares what it prints with this page; and it fails when the page uses a command or a flag of `cwt` that the page of `ckeri wallet` does not have.

## What this page does not cover

- A transaction with two signers: each signer's overlay names their own key as the payer, so each sees the other's change as a stranger's output. This is an open question of the repository.
- What the rules do not check yet: [Check a transaction before you sign it](signer-rules.md#checks-that-wait-for-the-graph).
- Fetching the package from a registry that has published one: the preprod registry has not published its package yet (step 1).
