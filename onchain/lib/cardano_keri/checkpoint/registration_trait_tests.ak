//// An inception's configuration traits through the booking binding.
////
//// The vectors hold one real inception (the GLEIF Root's, `"c":["EO"]`) with its datum, and the same bytes with the
//// value of the `c` field replaced by each spelling the binding must admit or refuse. The Haskell binding gave each
//// recorded verdict when the vectors were generated; these tests require the validator's binding to give the same
//// verdict on the same bytes. The binding reads neither the digest nor the signatures, so the evidence carries none.
////
//// A sweep follows the chosen cases: every value of the field written from a few tokens (about sixteen hundred), compared
//// with the Haskell binding, so the two readers are held to the same inputs and not only to the shapes somebody chose.

use aiken/collection/list
use aiken/primitive/bytearray
use cardano_keri/checkpoint/registration.{
  R6EventNotCanonical, RegistrationEvidence, RegistrationInvalid,
  RegistrationValid, RegistrationVerdict, event_binding, hex6,
}
use cardano_keri/checkpoint/registration_vectors as vec
use cardano_keri/checkpoint/spelling_fixture

fn bound(event: ByteArray) -> RegistrationVerdict {
  event_binding(
    vec.trait_datum,
    spelling_fixture.of_view(vec.trait_datum),
    RegistrationEvidence { event_bytes: event, ctrl_sigs: [], wit_receipts: [] },
  )
}

fn verdict_of(label: ByteArray) -> Option<RegistrationVerdict> {
  when list.find(vec.trait_cases, fn(c) { c.label == label }) is {
    Some(c) -> Some(bound(c.event))
    None -> None
  }
}

fn admitted_count() -> Int {
  list.length(
    list.filter(vec.trait_cases, fn(c) { c.verdict == RegistrationValid }),
  )
}

fn refused_count() -> Int {
  list.length(
    list.filter(
      vec.trait_cases,
      fn(c) { c.verdict == RegistrationInvalid(R6EventNotCanonical) },
    ),
  )
}

// The Root's inception as it is signed, with the trait list it declares.
test the_root_binds_as_signed() {
  verdict_of("the list as the Root signed it") == Some(RegistrationValid)
}

// The one thing that differs from the signed bytes: the list is empty. It binds today and after.
test the_root_without_its_trait_binds() {
  verdict_of("no trait") == Some(RegistrationValid)
}

test establishment_only_and_do_not_delegate_binds() {
  verdict_of("establishment only and do not delegate") == Some(
    RegistrationValid,
  )
}

test a_string_instead_of_a_list_is_refused() {
  verdict_of("a string, not a list") == Some(
    RegistrationInvalid(R6EventNotCanonical),
  )
}

// Every spelling gets the verdict the Haskell binding gave it.
test every_spelling_gets_the_recorded_verdict() {
  list.all(vec.trait_cases, fn(c) { bound(c.event) == c.verdict })
}

// The cases are not vacuous: many lists are admitted, many refused, and every refusal is the one verdict.
test the_cases_admit_and_refuse_many() {
  admitted_count() >= 10 && refused_count() >= 20 && admitted_count() + refused_count() == list.length(
    vec.trait_cases,
  )
}

// The sweep: every short value of the field, with the verdict the Haskell binding gave the event that carries it. The
// event is the Root's with the value in place of its list and the version size restated.
fn sweep_event(value: ByteArray) -> ByteArray {
  let joined = bytearray.concat(
    bytearray.concat(vec.sweep_head, value),
    vec.sweep_tail,
  )
  bytearray.concat(
    bytearray.concat(bytearray.take(joined, 16), hex6(bytearray.length(joined))),
    bytearray.drop(joined, 22),
  )
}

test every_short_value_is_admitted_as_the_haskell_binding_admits_it() {
  list.all(
    vec.sweep_values,
    fn(entry) {
      let (value, admitted) = entry
      bound(sweep_event(value)) == RegistrationValid == admitted
    },
  )
}

// Not vacuous: over a thousand values, a few admitted and nearly all refused.
test the_sweep_admits_some_and_refuses_most() {
  let admitted = list.length(
    list.filter(vec.sweep_values, fn(entry) { entry.2nd }),
  )
  let total = list.length(vec.sweep_values)
  total > 1000 && admitted >= 3 && total - admitted >= 1000
}
