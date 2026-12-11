//// The UTF-8 sequence reader of the event decoder, against the table of
//// RFC 3629 written out one lead byte class at a time.
////
//// `utf8_end` reads the first and the further continuation bytes from the lead
//// byte alone. The reference below spells every class: no overlong form, no
//// surrogate, nothing above U+10FFFF. Every one-byte and two-byte array, every
//// lead byte followed by the boundary values of the continuation ranges, at
//// the start of an array, after a prefix and before trailing bytes, gives the
//// same position (or -1) in both.

use aiken/builtin
use aiken/collection/list
use aiken/primitive/bytearray
use cardano_keri/checkpoint/event_decoder.{utf8_end}

fn byte_at(raw: ByteArray, pos: Int) -> Int {
  if pos >= 0 && pos < bytearray.length(raw) {
    builtin.index_bytearray(raw, pos)
  } else {
    -1
  }
}

fn continuation(raw: ByteArray, pos: Int, low: Int, high: Int) -> Bool {
  let b = byte_at(raw, pos)
  b >= low && b <= high
}

fn reference_utf8_end(raw: ByteArray, pos: Int) -> Int {
  let b0 = byte_at(raw, pos)
  if b0 >= 0 && b0 < 128 {
    pos + 1
  } else if b0 >= 194 && b0 <= 223 {
    if continuation(raw, pos + 1, 128, 191) {
      pos + 2
    } else {
      -1
    }
  } else if b0 == 224 {
    if continuation(raw, pos + 1, 160, 191) && continuation(
      raw,
      pos + 2,
      128,
      191,
    ) {
      pos + 3
    } else {
      -1
    }
  } else if b0 == 237 {
    if continuation(raw, pos + 1, 128, 159) && continuation(
      raw,
      pos + 2,
      128,
      191,
    ) {
      pos + 3
    } else {
      -1
    }
  } else if b0 >= 225 && b0 <= 239 {
    if continuation(raw, pos + 1, 128, 191) && continuation(
      raw,
      pos + 2,
      128,
      191,
    ) {
      pos + 3
    } else {
      -1
    }
  } else if b0 == 240 {
    if continuation(raw, pos + 1, 144, 191) && continuation(
      raw,
      pos + 2,
      128,
      191,
    ) && continuation(raw, pos + 3, 128, 191) {
      pos + 4
    } else {
      -1
    }
  } else if b0 >= 241 && b0 <= 243 {
    if continuation(raw, pos + 1, 128, 191) && continuation(
      raw,
      pos + 2,
      128,
      191,
    ) && continuation(raw, pos + 3, 128, 191) {
      pos + 4
    } else {
      -1
    }
  } else if b0 == 244 {
    if continuation(raw, pos + 1, 128, 143) && continuation(
      raw,
      pos + 2,
      128,
      191,
    ) && continuation(raw, pos + 3, 128, 191) {
      pos + 4
    } else {
      -1
    }
  } else {
    -1
  }
}

const boundary: List<Int> =
  [
    0, 1, 127, 128, 129, 143, 144, 145, 159, 160, 161, 191, 192, 193, 194, 195,
    223, 224, 225, 226, 236, 237, 238, 239, 240, 241, 242, 243, 244, 245, 255,
  ]

fn agree(raw: ByteArray, pos: Int) -> Bool {
  reference_utf8_end(raw, pos) == utf8_end(raw, pos)
}

// every lead byte 0..255 alone, truncated (one byte), at positions inside and outside the array
test utf8_end_lead_bytes_alone() {
  list.all(
    list.range(0, 255),
    fn(b) {
      agree(bytearray.from_int_big_endian(b, 1), 0) && agree(
        bytearray.from_int_big_endian(b, 1),
        1,
      ) && agree(bytearray.from_int_big_endian(b, 1), -1)
    },
  )
}

test utf8_end_two_bytes() {
  list.all(
    list.range(0, 255),
    fn(b0) {
      list.all(
        list.range(0, 255),
        fn(b1) { agree(bytearray.from_int_big_endian(b0 * 256 + b1, 2), 0) },
      )
    },
  )
}

const reduced: List<Int> =
  [0, 127, 128, 143, 144, 159, 160, 191, 192, 244, 245, 255]

fn four(b0: Int) -> Bool {
  list.all(
    boundary,
    fn(b1) {
      list.all(
        boundary,
        fn(b2) {
          list.all(
            boundary,
            fn(b3) {
              agree(
                bytearray.from_int_big_endian(
                  b0 * 16777216 + b1 * 65536 + b2 * 256 + b3,
                  4,
                ),
                0,
              )
            },
          )
        },
      )
    },
  )
}

test utf8_end_three_bytes() {
  list.all(
    list.range(128, 255),
    fn(b0) {
      list.all(
        boundary,
        fn(b1) {
          list.all(
            boundary,
            fn(b2) {
              agree(
                bytearray.from_int_big_endian(b0 * 65536 + b1 * 256 + b2, 3),
                0,
              )
            },
          )
        },
      )
    },
  )
}

test utf8_end_four_239() {
  four(239)
}

test utf8_end_four_240() {
  four(240)
}

test utf8_end_four_241() {
  four(241)
}

test utf8_end_four_243() {
  four(243)
}

test utf8_end_four_244() {
  four(244)
}

test utf8_end_four_245() {
  four(245)
}

test utf8_end_four_224() {
  four(224)
}

test utf8_end_four_237() {
  four(237)
}

test utf8_end_four_194() {
  four(194)
}

test utf8_end_offset_and_trailing() {
  list.all(
    list.range(224, 245),
    fn(b0) {
      list.all(
        reduced,
        fn(b1) {
          list.all(
            reduced,
            fn(b2) {
              list.all(
                reduced,
                fn(b3) {
                  let raw = bytearray.concat(
                    "ab",
                    bytearray.from_int_big_endian(
                      b0 * 16777216 + b1 * 65536 + b2 * 256 + b3,
                      4,
                    ),
                  )
                  agree(raw, 2) && agree(bytearray.concat(raw, "z"), 2)
                },
              )
            },
          )
        },
      )
    },
  )
}
