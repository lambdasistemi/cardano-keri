//// The consumer check library of checkpoint freshness (#731): the Lean
//// `fresh` (lean/CardanoKeri/Freshness/Machine.lean) over an attestation's
//// facts, the checkpoint a consumer reads, its own requirement and the
//// transaction's upper validity bound, and the name of the token that carries
//// an attestation.
////
//// Lean name -> Aiken: Attestation -> Attestation, Requirement ->
//// Requirement, Comparison -> Comparison, Attestation.namesState ->
//// names_state, Attestation.namesLatest -> names_latest, fresh -> fresh,
//// the refusals noAttestation, notMinted, notCheckpointState, notLatestEvent,
//// tooFewWitnesses, tooOld -> NoAttestation, NotMinted, NotCheckpointState,
//// NotLatestEvent, TooFewWitnesses, TooOld.
////
//// The library is a pure read. It consumes nothing: a token is only looked
//// for among the outputs it is handed, and neither its holder, its datum nor
//// whether it is an input or a reference input is read.
////
//// Technical choices, declared on the design page (docs/design/checkpoint-freshness.md,
//// "Technical choices and the consumer check library") before this code relies on them:
////
//// - The token name: `blake2b_256` of the canonical serialisation of one
////   Plutus Data record, `Constr 0 [domain, registry, aid, s, d, ee, k, n,
////   attested_at, count]`, where `domain` is the byte string
////   `cardano-keri/freshness-attestation/v1`, `k` and `n` are `Constr 0
////   [digests, threshold]`, the digests a list of byte strings and the
////   threshold the datum's own Data. Protocol surface: byte-identical in
////   Haskell (`Cardano.KERI.AID.Freshness`) by generated vectors.
//// - Time: `attested_at` and `upper` are POSIX milliseconds and `max_age`
////   a duration in milliseconds. A transaction without a finite upper bound
////   cannot be judged; its consumer refuses it before calling `fresh`.
//// - Minted: an output among the given outputs holds a positive quantity
////   of the asset (attestation policy, the token name).
//// - Names the checkpoint state: the attestation's registry is the
////   consumer's, its identifier and its `ee`, `k` and `n` are the version 2
////   Live datum's `aid`, `sn`, and key material (current keys with their
////   threshold, next-key digests with their threshold). A datum that does not
////   decode as a Live checkpoint is the Lean's `checkpointState = none`.
//// - Binding by content: the attestation is bound by its facts, not by an
////   output reference.
////
//// The checkpoint the consumer passes in is the datum of the output it has
//// already authenticated (`cardano_keri/consumer`); nothing here checks the
//// address or the representative asset.

use aiken/builtin
use aiken/collection/list
use cardano/assets.{PolicyId, quantity_of}
use cardano/transaction.{Output}
use cardano_keri/consumer_checkpoint_datum.{
  bool, byte_string, key_material, nat,
}

/// Key digests with their threshold, as the version 2 datum's `KeyMaterial`
/// holds them. The threshold is the datum's own Data, compared and hashed as
/// bytes of the Data.
pub type Keys {
  digests: List<ByteArray>,
  threshold: Data,
}

/// Lean `Attestation`: `s` and `d` name the latest event, `ee` the
/// establishment event, `k` its current keys, `n` its next-key digests,
/// `attested_at` the oldest reply's date and `count` the distinct witnesses.
pub type Attestation {
  s: Int,
  d: ByteArray,
  ee: Int,
  k: Keys,
  n: Keys,
  attested_at: Int,
  count: Int,
}

/// An attestation with the registry and the identifier it is for.
pub type PresentedAttestation {
  registry: ByteArray,
  aid: ByteArray,
  attestation: Attestation,
}

/// Lean `Requirement`.
pub type Requirement {
  min_count: Int,
  max_age: Int,
}

/// Lean `Comparison`. The latest-event comparison carries the position the
/// consumer reads and the said of the log's event there (none: no such event).
pub type Comparison {
  Establishment
  LatestEvent { view: Int, said: Option<ByteArray> }
}

/// The refusals of Lean `fresh`, in the order it checks them.
pub type Refusal {
  NoAttestation
  NotMinted
  NotCheckpointState
  NotLatestEvent
  TooFewWitnesses
  TooOld
}

pub type Verdict {
  Accepted
  Refused(Refusal)
}

/// The domain tag of the token name.
pub const attestation_domain: ByteArray =
  "cardano-keri/freshness-attestation/v1"

/// The wallet's window is given in minutes.
pub const milliseconds_per_minute: Int = 60_000

fn keys_data(k: Keys) -> Data {
  builtin.constr_data(
    0,
    [builtin.list_data(list.map(k.digests, builtin.b_data)), k.threshold],
  )
}

/// The record of the facts the token name hashes, as Plutus Data.
pub fn attestation_data(p: PresentedAttestation) -> Data {
  let a = p.attestation
  builtin.constr_data(
    0,
    [
      builtin.b_data(attestation_domain),
      builtin.b_data(p.registry),
      builtin.b_data(p.aid),
      builtin.i_data(a.s),
      builtin.b_data(a.d),
      builtin.i_data(a.ee),
      keys_data(a.k),
      keys_data(a.n),
      builtin.i_data(a.attested_at),
      builtin.i_data(a.count),
    ],
  )
}

/// The canonical serialisation the token name hashes.
pub fn serialise_attestation(p: PresentedAttestation) -> ByteArray {
  builtin.serialise_data(attestation_data(p))
}

/// The name of the token that carries the attestation.
pub fn attestation_name(p: PresentedAttestation) -> ByteArray {
  builtin.blake2b_256(serialise_attestation(p))
}

/// What the library reads of a Live checkpoint: its identifier, the
/// establishment event's position, the key material of that event and its
/// witness list (raw keys) with the witness threshold.
pub type Position {
  aid: ByteArray,
  sn: Int,
  k: Keys,
  n: Keys,
  witnesses: List<ByteArray>,
  toad: Int,
}

fn fields_of(d: Data, index: Int) -> Option<List<Data>> {
  if builtin.choose_data(d, True, False, False, False, False) {
    let Pair(i, fields) = builtin.un_constr_data(d)
    if i == index {
      Some(fields)
    } else {
      None
    }
  } else {
    None
  }
}

/// The checkpoint as a version 2 Live datum, total: every shape error
/// anywhere, including inside the key material, and the termination-pending
/// form give `None` (the Lean's `checkpointState = none`), never an abort.
pub fn live_position(d: Data) -> Option<Position> {
  when fields_of(d, 1) is {
    Some([form]) ->
      when fields_of(form, 0) is {
        Some([
          aid, sn, epoch, poisoned, frozen, born_at, refund_to, topped_up, keys,
        ]) ->
          when
            (
              byte_string(aid),
              nat(sn),
              nat(epoch),
              bool(poisoned),
              bool(frozen),
            )
          is {
            (Some(aid), Some(sn), Some(_), Some(_), Some(_)) ->
              when
                (
                  nat(born_at),
                  byte_string(refund_to),
                  bool(topped_up),
                  key_material(keys),
                )
              is {
                (Some(_), Some(_), Some(_), Some(_)) -> {
                  expect Some([ck, ct, nk, nt, wk, toad]) = fields_of(keys, 0)
                  Some(
                    Position {
                      aid,
                      sn,
                      k: Keys {
                        digests: list.map(
                          builtin.un_list_data(ck),
                          builtin.un_b_data,
                        ),
                        threshold: ct,
                      },
                      n: Keys {
                        digests: list.map(
                          builtin.un_list_data(nk),
                          builtin.un_b_data,
                        ),
                        threshold: nt,
                      },
                      witnesses: list.map(
                        builtin.un_list_data(wk),
                        builtin.un_b_data,
                      ),
                      toad: builtin.un_i_data(toad),
                    },
                  )
                }
                _ -> None
              }
            _ -> None
          }
        _ -> None
      }
    _ -> None
  }
}

/// An output holds a positive quantity of the asset.
fn minted(policy: PolicyId, name: ByteArray, held: List<Output>) -> Bool {
  list.any(held, fn(o) { quantity_of(o.value, policy, name) > 0 })
}

/// Lean `Attestation.namesState`, with the registry and the identifier the token name carries.
fn names_state(
  registry: ByteArray,
  p: PresentedAttestation,
  c: Position,
) -> Bool {
  p.registry == registry && p.aid == c.aid && p.attestation.ee == c.sn && p.attestation.k == c.k && p.attestation.n == c.n
}

/// Lean `Attestation.namesLatest` (the establishment comparison is true).
fn names_latest(comparison: Comparison, a: Attestation) -> Bool {
  when comparison is {
    Establishment -> True
    LatestEvent { view, said } -> a.s == view && said == Some(a.d)
  }
}

/// Lean `fresh`. `policy` is the attestation policy and `registry` the
/// registry's name, both fixed by the consuming contract; `checkpoint` is the
/// inline datum of the consumer's authenticated checkpoint output; `held` are
/// the outputs among the transaction's inputs and reference inputs. The
/// clauses are checked in the Lean's order and the first to fail is the
/// refusal.
pub fn fresh(
  policy: PolicyId,
  registry: ByteArray,
  requirement: Option<Requirement>,
  comparison: Comparison,
  upper: Int,
  presented: Option<PresentedAttestation>,
  checkpoint: Data,
  held: List<Output>,
) -> Verdict {
  when requirement is {
    None -> Accepted
    Some(r) ->
      when presented is {
        None -> Refused(NoAttestation)
        Some(p) ->
          if !minted(policy, attestation_name(p), held) {
            Refused(NotMinted)
          } else {
            when live_position(checkpoint) is {
              None -> Refused(NotCheckpointState)
              Some(c) ->
                if !names_state(registry, p, c) {
                  Refused(NotCheckpointState)
                } else if !names_latest(comparison, p.attestation) {
                  Refused(NotLatestEvent)
                } else if r.min_count > p.attestation.count {
                  Refused(TooFewWitnesses)
                } else if upper > p.attestation.attested_at + r.max_age {
                  Refused(TooOld)
                } else {
                  Accepted
                }
            }
          }
      }
  }
}

/// The requirement of a wallet whose window is `window_minutes`: no
/// minimum count, the window in milliseconds.
pub fn wallet_requirement(window_minutes: Int) -> Requirement {
  Requirement {
    min_count: 0,
    max_age: window_minutes * milliseconds_per_minute,
  }
}

/// The wallet consumer: `fresh` with the wallet's requirement and the
/// establishment comparison.
pub fn wallet_fresh(
  policy: PolicyId,
  registry: ByteArray,
  window_minutes: Int,
  upper: Int,
  presented: Option<PresentedAttestation>,
  checkpoint: Data,
  held: List<Output>,
) -> Verdict {
  fresh(
    policy,
    registry,
    Some(wallet_requirement(window_minutes)),
    Establishment,
    upper,
    presented,
    checkpoint,
    held,
  )
}
