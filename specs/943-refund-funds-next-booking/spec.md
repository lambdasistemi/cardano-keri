# Ada this application paid to a wallet pays for its next command

Issue: https://github.com/lambdasistemi/cardano-keri/issues/943

## Story

As a holder whose request was returned, or who sent an advance and was paid its premium, I want that ada to pay for my next `ckeri registry` command, so that my own money does not sit in the wallet with no command able to use it.

## Facts the slice builds on

- A return pays the refund, and an advance the premium, to an output whose inline datum is the application's repayment datum (`HeldDatum.Repayment`, constructor 3, naming the output it repays: onchain/lib/cardano_keri/application/held.ak). The wallet's key alone unlocks it. The off-chain code writes it with `repaymentDatumOf` (Cardano.KERI.Deployment.Registry.Transaction.Types) and has no decoder of it: the off-chain `HeldDatum` holds only the three records.
- `isFundable` and `isPlainFunding` (offchain/registry-builders/Cardano/KERI/Deployment/Registry/Transaction/Balance.hs) leave out every output with a datum, so neither pays a fee nor serves as collateral. The reason given is a published template, which carries a datum.
- The seed of a deploy, the publications, the certificates, the premint, the booking, the return and the attestation commands choose their funding through these two; the fold and the advance are built by Singular's builders with Singular's selection, which tests native assets and a reference script and not the datum.
- From cardano-wallet-tools 0.12.1 `send` leaves alone every output with a datum, so after issue 902 no command would spend this ada.

## Requirements

- **repayment-is-money**: an output at the wallet's own key address whose inline datum decodes as the application's repayment datum, and that carries no reference script, may fund a transaction and be its collateral wherever a plain output may.
- **the-rest-stays-out**: an output with a reference script, with a datum given by hash, with any other inline datum (another held datum, a template, a value that only looks like a repayment), or at an address the wallet's key does not alone unlock, is still left alone. Each has its control.
- **one-codec**: the decoder is written beside `repaymentDatumOf` and is its exact inverse: it takes what that function writes and nothing else (another constructor, another number of fields, a transaction identifier that is not 32 bytes, a negative index), checked against the on-chain type's vectors where they exist.
- **one-rule**: the decision is one definition, used by the seed, the funding and the collateral, and it says which outputs it takes and why. What Singular's selection does with such an output in a fold and an advance is measured and stated; if Singular refuses or mis-spends one, that is a question, not a workaround.
- **signing-accepts-it**: a transaction funded this way is accepted by the evaluation, by the vault's and the external route's bundle check, and by the ledger, with the output as input and as collateral.
- **shown-on-real-payments**: the tests take the refund of a real return and the premium of a real advance on the emulated chain, not an output made for the test: each is refused as funding before the change, and pays for the next booking after it.
- **docs-follow**: the pages and the skill that tell a person to free such ada with `ckeri wallet send` no longer do.

## Model position

Below the model: which of the wallet's own outputs a command spends on fees. The model's repayment datum and the rule that a payment names what it repays are unchanged, and spending the payment afterwards is the wallet's.

## Out of scope

- The wallet's `send` (cardano-wallet-tools issue 116) and the wallet update (issue 902).
