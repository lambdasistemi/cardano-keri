# Historical attested registry

This is the complete silent Aiken blueprint built from the tracked onchain tree at
`328f9c311ab362c7a3ff6084e2398433994f9a32`, immediately before the joint-witness
registry. Its SHA-256 is `94de48905d03419306b0e321f45f906bb97aa5fb2f220ba296dc68b901624b04`.
At that revision, build it with `nix build ./offchain#plutus-blueprint`.
The historical policy-identity, arity and transaction-size tests run against these
bytes. Current deployment uses the creator's witness bound and the current source
build. A historical reader uses this artifact only when its derived scripts match
the supplied identity and reference record. The observer-era artifact is kept under
`offchain/deployed-generation`.
