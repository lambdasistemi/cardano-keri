# Tasks

## Step 1: on-chain-certificates-and-bound

- [x] declare-the-gap: premise text, design page, registry-identities hash
- [x] certificate-policy: validator, tests, refusals
- [x] premint-multi-chunk: final check, tests, refusals; inline path unchanged
- [x] size-bound-2048: one Aiken constant on every guard; Haskell decoder
- [x] generated-vectors: boundaries, 1,050-byte group, 1,181-byte GLEIF Root, certificate names
- [x] deployment-builds-new-scripts: certificate policy loaded, premint parameter applied
- [x] onchain-measurements: certificate mint, premint 1 and 2 chunks, BLAKE2b binding, booking and advance at the bound

## Step 2: builders-and-ckeri

- [x] certificate-transaction-builder
- [x] premint-builder-extended with evaluated or pinned units
- [x] ckeri-register-drives-certificates; refusal above the bound before spending
- [x] ckeri-advance-at-the-bound
- [x] devnet-journey: 1,050-byte group registered, rotated, advanced

## Step 3: preprod-acceptance-and-costs

- [x] preprod-deploy-new-registry
- [x] preprod-group-register-rotate-advance
- [ ] preprod-gleif-root-register
- [x] measurements-page with transaction ids
