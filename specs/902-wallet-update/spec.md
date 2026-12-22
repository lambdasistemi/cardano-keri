# ckeri's wallet is the one cardano-wallet-tools 0.13.1 ships

Issue: https://github.com/lambdasistemi/cardano-keri/issues/902 (its text names 0.8.0; the target is the current release)

## Story

As a signer or a deployer using `ckeri wallet`, I want the wallet of the current cardano-wallet-tools release, so that `send` never spends the scripts my registry runs on, a lost answer from the provider is waited out instead of ending my run, I can sign with my own overlay and rules, and I can read a bundle of any party that uses the current wallet.

## Facts the slice builds on

- The wallet is pinned at cardano-wallet-tools v0.2.0 (cb9ba31c) and Singular at 668b7ac3, each named in several places: offchain/cabal.project, offchain/cabal.project.devshell, offchain/flake.nix and its lock, scripts/singular-pins.txt; `singular-pin-agreement` compares Singular's. cardano-ledger-rdf is a flake input used by checks only.
- Singular c7c5cef3 mounts cardano-wallet-tools v0.13.1 (6917aba3) and cardano-ledger-rdf v0.7.2.0 (586593f3, tx-rdf-core and tx-rdf-rules). Its next release, v3.2.0, carries them; between the two pins its registry validators, builders and provider did not change.
- A vault made by either wallet opens in the other. A version 1 bundle is read by 0.13.1. A staged bundle is now written as version 2, carrying the transactions that produced its inputs; ckeri 0.13 and cwt before 0.3.0 refuse it before anything is signed: `the bundle's version is 2, and this codec reads only version 1`.
- 0.13.1 refuses a bundle holding an address of the other kind of network than its magic.
- A submission the provider accepted and that is not seen yet is looked for again until the confirmation timeout (600 s) and then ends with status 13; status 15 is left for a submission whose own answer was lost.
- `submit` prints a summary at a terminal and JSON otherwise or with `--json`; `submit` reads the witnesses `sign` wrote beside the bundle; `sign` and `bundle check` take rule packages and the signer's own overlay; help pages are one screen.

## Requirements

- **pins-by-release**: Singular is pinned at its release v3.2.0, cardano-wallet-tools at v0.13.1 and cardano-ledger-rdf at v0.7.2.0, by the commit of the release tag and in every place each is named; the agreement check covers them. Until the tag exists the branch builds on c7c5cef3 and does not land.
- **wallet-matches-the-library**: `ckeri wallet` help equals the pinned `cwt` for every command, docs/wallet.md is regenerated, and `ckeri --version` names the wallet's release.
- **deployer-keeps-its-scripts**: `ckeri wallet send` from the wallet that deployed a registry spends none of its published scripts; shown failing on the pin of today first.
- **old-bundles-still-work**: a version 1 bundle written by ckeri 0.13.1 is read, signed and submitted by the new `ckeri`; the refusal of an address of the other kind of network has its own case with the text the person sees.
- **version-2-is-announced**: the release notes (as a breaking change), the external-signing pages and the skill say that the signer needs ckeri 0.14.0 or cwt 0.3.0 or later, and quote the old refusal.
- **statuses-follow**: the refusals page, the recovery page and every test that names status 15 say what 13 and 15 mean now.
- **journeys-check-version-2**: the external journeys stage a version 2 bundle, and each altered copy is still refused for its own reason.
- **rules-still-hold**: the signer rules and their packages pass at the new ledger-rdf.
- **docs-follow**: the pages and the skill on sending, signing, submitting and recovery describe the current commands.

## Model position

Below the model: which wallet library is mounted and how a staged transaction travels to its signer. The signer statements keep their meaning; no validator or script hash changes.

## In the same pull request, specified apart

- Ada this application paid a wallet pays for its next command: issue 943.

## Out of scope

- The rebuild of an expired body and its report through Singular's exported wait ending: issue 911.
