# ckeri's wallet moves to cardano-wallet-tools 0.8.0, with cardano-ledger-rdf 0.6.2.0

Issue: https://github.com/lambdasistemi/cardano-keri/issues/902

## Story

As a signer using `ckeri wallet`, I want the wallet the cwt 0.8.0 release ships, so that:
- I can sign with my own overlay (`local-overlay`, `sign --local-overlay`);
- the signer view shows datums, scripts, certificates, withdrawals and the treasury donation.

## Requirements

- **wallet-at-release-0.8.0**: offchain/cabal.project pins cardano-wallet-tools at its v0.8.0 release (19a1fe4b2c05039578baa0c8a03369e12e68c2a1), with its nix32 hash.
- **ledger-rdf-at-release-0.6.2.0**: every pin of cardano-ledger-rdf is at its v0.6.2.0 release (cdd5808da2af25b20fb96d69fdf3a06cc5246955): the cabal project and the flake input that provides the rule checker. The checker and the wallet then read the same graph.
- **one-wallet-tree**: `ckeri wallet <command> --help` equals `cwt <command> --help` for every command at the new pin, `local-overlay` included. `ckeri --version` names the wallet library at the new commit.
- **rules-keep-their-reports**: the signer rules, the attestation burn rule and the rule set package examples report exactly what they reported before. The scripts follow any change in the checker's exit statuses.
- **ckeri-keeps-its-behaviour**: every ckeri command builds and signs the transactions it built before. A change of the wallet library's interface is repaired in ckeri and changes no transaction.

## Model position

Below the model: no behaviour the Lean model observes changes.

## Out of scope

- The package without a payer (issue 903).
- The signer journey page (issue 904).
- The conviction and sweep rules (issue 762).
