# Plan

Changes behaviour: on-chain code, decoders, builders and the command line.

## Constraints

- Limits in force: 17.5M memory, 10G steps, 16,384 bytes per transaction.
- One full chunk value costs about 10.06M memory and 5.43G steps (#709), so a
  transaction computes at most one full chunk beside its other work.
- Library: `onchain/lib/cardano_keri/blake3_stream.ak` (`chunk_cv`,
  `root_from_chunks`). Single-chunk path: `own_digest.proven`.
- Validator bytes move (new policy, changed premint, changed bounds): the
  deployment tests and the deployed-blueprint check gate this, not only
  `aiken check`.
- Overlap: #698 (draft PR 704) and PR 695 touch the same on-chain and off-chain
  areas. When main moves, a signed merge of origin/main; no rebase, no force
  push.

## Steps (one pull request, in order, each leaving the repository green)

1. **on-chain-certificates-and-bound** — declare the gap (lean premise text,
   design page, registry-identities hash); the chunk-certificate policy; the
   premint's multi-chunk path; the 2,048-byte bound on every on-chain guard and
   both decoders; generated vectors; Aiken measurements of certificate mint,
   premint at 1 and 2 chunks with the BLAKE2b binding, and booking and advance
   decode at the bound. The deployment code builds the new policy and applies
   whatever parameter the premint takes, so the repository builds and the
   deployment tests pass.
2. **builders-and-ckeri** — builders for certificate transactions and the
   extended premint; `ckeri registry register` drives them for events over
   1,024 bytes; the premint's declared units come from evaluation or a pinned
   measured table, not a fixed constant; `advance` accepts events up to the
   bound; a devnet journey registers the 1,050-byte group and advances it
   after a rotation.
3. **preprod-acceptance-and-costs** — deploy a registry with the new scripts on
   preprod; register the 1,050-byte group, rotate it on a private copy of the
   KERIA and witness stack, advance; register the GLEIF Root inception; write
   transaction ids and per-step measurements in the docs.

