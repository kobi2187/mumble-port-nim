## Security/robustness regression tests for `nimmumble/base64`.
##
## Upstream `Base64::decode` returned 0 for malformed input and trusted the
## caller's output buffer size. The port rejects malformed encodings with
## `Base64Error` and validates output buffer bounds.

import std/assertions

import nimmumble/base64
import nimmumble/types

block rejects_invalid_lengths_and_padding:
  for bad in ["A", "AA", "AAA", "AA=", "AA===", "A===", "====", "AA=A",
              "A=AA", "AAAA=", "AA==AA==", "!!!!", "SGVsbG8"]:
    doAssertRaises Base64Error:
      discard decode(bad)
    doAssertRaises Base64Error:
      discard decode(toBytes(bad))

block rejects_noncanonical_trailing_bits:
  # "AB==" has low 4 bits of the second symbol non-zero.
  doAssertRaises Base64Error:
    discard decode("AB==")
  # "AAB=" has low 2 bits of the third symbol non-zero.
  doAssertRaises Base64Error:
    discard decode("AAB=")
  # Canonical zero encodings still decode.
  doAssert decode("AA==") == @[0'u8]
  doAssert decode("AAA=") == @[0'u8, 0'u8]
  doAssert decode("AAAA") == @[0'u8, 0'u8, 0'u8]

block rejects_invalid_bytes:
  doAssertRaises Base64Error:
    discard decode(@[0x80'u8, 0x81'u8, 0x82'u8, 0x83'u8])

block ignores_ascii_whitespace:
  doAssert asString(decode(" SGVs\nbG8g\r\tV29ybGQ= ")) == "Hello World"

block buffer_bounds:
  var small = newSeq[byte](4)
  doAssertRaises Base64Error:
    discard encodeInto(small, toBytes("a"))
  var tiny = newSeq[byte](0)
  doAssertRaises Base64Error:
    discard decodeInto(tiny, toBytes("AA=="))
  var outBuf = newSeq[byte](3)
  doAssert decodeInto(outBuf, toBytes("AAAA")) == 3

block sized_decode_rejects_bad_input_too:
  doAssertRaises Base64Error:
    discard decode("@AAA")
