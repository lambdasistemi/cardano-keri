//// The size bound of a signed establishment event, in bytes.
////
//// Two BLAKE3 chunks: an event over 1,024 bytes is hashed in chunks by the chunk-certificate scheme (see the premint,
//// `hash_proof`), and no certificate scheme here reaches a third. The structural reader, the own-digest proof and the
//// registration, advance and enforcement binders all refuse above this size, with the length error where they have one.
//// The Haskell twin is `maxEventSize` in `Cardano.KERI.AID.Checkpoint.EventDecoder`; the generated vectors keep the two equal.

/// The inclusive upper bound of the size of an establishment event.
pub const max_event_size: Int = 2048
