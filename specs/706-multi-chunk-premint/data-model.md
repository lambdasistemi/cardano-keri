# Data model

## Chunk certificate (D-certificate)

- Redeemer: the chunk index (non-negative integer, the BLAKE3 chunk counter)
  and the chunk bytes (1..1,024 bytes).
- Token: under the certificate policy, quantity exactly 1, name
  `blake2b_256(index_bytes ‖ chunk ‖ value)`, where `value` is the 32-byte
  chunk chaining value computed in the minting transaction and `index_bytes` is
  the index as a fixed-width 8-byte big-endian integer. Fixed widths for index
  and value make the preimage unambiguous.
- No datum, no owner, no authority. Burns of any of its tokens are permitted.

## Premint redeemer (D-premint)

- Existing fields unchanged: the final inception bytes and the raw 32-byte
  identifier payload.
- Added: the claimed chunk values, one 32-byte value per chunk, in chunk order.
  Empty for an event of at most 1,024 bytes (inline path); exactly
  `ceil(size / 1024)` values otherwise.
- The chunks are the 1,024-byte pieces of the digest preimage (the event with
  `d`, and `i` when the identifier is a digest, dressed), cut by the premint;
  all are full except possibly the last, which is non-empty.

## Premint token (D-proof-token)

Unchanged: name `proof_token_name(input bytes, identifier payload)`.

## Size bound (D-bound)

2,048 bytes, inclusive, on every layer listed in the modules model.

## Measurements (D-costs)

Per step: transaction count, transaction size, memory and steps, against
17.5M memory, 10G steps, 16,384 bytes. Steps: certificate mint (full and
partial chunk), premint at one chunk and at two chunks (with the BLAKE2b
binding cost separated), booking and advance at the bound.
