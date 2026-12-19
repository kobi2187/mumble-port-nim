import std/assertions

import nimmumble/base64
import nimmumble/types
import ./data/base64_vectors

block vectors:
  for table in [asciiVectors, unicodeVectors]:
    for (plain, encoded) in table:
      let raw = toBytes(plain)
      doAssert encode(raw) == encoded
      doAssert encode(plain) == encoded
      doAssert decode(encoded) == raw
      doAssert asString(decode(encoded)) == plain

block empty:
  doAssert encode("") == ""
  doAssert encode(newSeq[byte]()) == ""
  doAssert decode("").len == 0
  doAssert decode(newSeq[byte]()).len == 0

block sizes:
  doAssert encodedSize(0) == 1
  doAssert encodedSize(1) == 5
  doAssert encodedSize(2) == 5
  doAssert encodedSize(3) == 5
  doAssert encodedSize(4) == 9
  doAssert decodedSize(0) == 0
  doAssert decodedSize(3) == 0
  doAssert decodedSize(4) == 3
  doAssert decodedSize(8) == 6

block encode_into:
  let plain = toBytes("Hello World")
  let expected = "SGVsbG8gV29ybGQ="
  var outBuf = newSeq[byte](encodedSize(plain.len))
  let written = encodeInto(outBuf, plain)
  doAssert written == expected.len + 1
  doAssert outBuf[^1] == 0'u8
  doAssert asString(outBuf.toOpenArray(0, written - 2)) == expected

block decode_into:
  let encoded = toBytes("SGVsbG8gV29ybGQ=")
  var outBuf = newSeq[byte](decodedSize(encoded.len))
  let written = decodeInto(outBuf, encoded)
  doAssert written == 11
  doAssert asString(outBuf.toOpenArray(0, written - 1)) == "Hello World"

block decode_into_empty:
  var outBuf = newSeq[byte](0)
  let encoded = newSeq[byte]()
  doAssert decodeInto(outBuf, encoded) == 0
