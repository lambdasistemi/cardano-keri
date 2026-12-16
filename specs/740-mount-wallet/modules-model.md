# Modules (issue 740)

- ckeri entry point (`offchain/app/Ckeri.hs`): dispatches `wallet …` to the
  mounted tree before any ckeri reading; owns nothing of the tree.
- wallet mount (Singular's `Singular.CLI.WalletMount`, reused, or a thin
  ckeri module only if Singular's is not reusable for program name "ckeri"):
  invocation words, identity line, shared settings handed to the registry
  reading. Dependency direction: ckeri → Singular registry-cli →
  cardano-wallet-tools `wallet` sublibrary → haskell-lockness backend.
- shared settings reading (`Cardano.KERI.CLI.SharedSettings`, registry command
  line, backend settings): reads network/provider/signer only through the
  library's settings parser; refuses retired names. See data-model rows
  retired-name and shared-setting.
- e2e journeys and their nix wiring: call `ckeri wallet` for sign and submit.
- docs and `skills/ckeri`: wallet page generated from the mounted tree.
