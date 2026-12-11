# Functions model

Only new or changed signatures. Names are indicative of role; an implementation
that follows repository conventions instead records the final name here.

| id | function | arguments → result | constraints |
|---|---|---|---|
| F-certificate-name | `chunk_certificate_name` (Aiken, and its Haskell twin) | `index: Int, chunk: ByteArray, value: ByteArray -> ByteArray` | 32-byte result; same bytes on both layers (vectors) |
| F-certificate-mint | certificate policy `mint` | `redeemer: (index, chunk), policy_id, tx -> Bool` | computes `chunk_cv(chunk, index)` itself |
| F-premint-mint | `hash_proof.mint` | gains the certificate policy id (parameter) and the claimed values (redeemer) | inline path unchanged at size ≤ 1,024 |
| F-multi-chunk-proven | multi-chunk proof (beside `own_digest.proven`) | `input_bytes, cesr_aid, values, certificate_policy, tx -> Bool` | cuts the preimage itself; certificate in reference input or burned |
| F-event-size-bound | `max_event_size` (Aiken constant) and its Haskell twin | `-> Int` | 2,048 |
| F-chunk-value-hs | Haskell chunk chaining value | `index: Word64, chunk: ByteString -> ByteString` | equals Aiken `chunk_cv` on vectors |
| F-certificate-tx | certificate transaction builder | chunk index and bytes → unsigned transaction | one chunk per transaction |
| F-premint-tx | premint builder | gains the claimed values and the certificate inputs (reference or burn) | declared units not a fixed constant |
