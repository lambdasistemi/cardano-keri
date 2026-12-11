//// An honest event stretched through its anchor to a chosen size, for the tests and measurements of the size bound.
////
//// The empty anchor `[]` at the end of the event is replaced by one string of filler and the version string is respelled
//// to the new size. The result is not a signed event: it is the same event with room in its anchor, so a binder that
//// refuses it at the bound refuses it for its size alone.

use aiken/primitive/bytearray
use cardano_keri/checkpoint/registration.{hex6}

fn filler(count: Int) -> ByteArray {
  if count <= 0 {
    #""
  } else {
    bytearray.push(filler(count - 1), 120)
  }
}

/// The event stretched to exactly `size` bytes. It must end in an empty anchor and leave room for the filler.
pub fn padded(raw: ByteArray, size: Int) -> ByteArray {
  let n = bytearray.length(raw)
  expect bytearray.drop(raw, n - 3) == "[]}"
  let head = bytearray.take(raw, n - 3)
  let sized = bytearray.concat(
    bytearray.concat(bytearray.take(head, 16), hex6(size)),
    bytearray.drop(head, 22),
  )
  sized
    |> bytearray.concat("[\"")
    |> bytearray.concat(filler(size - n - 2))
    |> bytearray.concat("\"]}")
}

/// `raw` followed by filler to exactly `size` bytes: bytes that are not an event, for a size guard alone.
pub fn extended(raw: ByteArray, size: Int) -> ByteArray {
  bytearray.concat(raw, filler(size - bytearray.length(raw)))
}
