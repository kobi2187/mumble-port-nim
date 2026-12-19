import std/strutils

import nimmumble/chacha20poly1305
import nimmumble/types

proc rangeBytes(n: int): seq[byte] =
  result = newSeq[byte](n)
  for i in 0 ..< n:
    result[i] = byte(i)

proc fromHex(s: string): seq[byte] =
  var digits = newStringOfCap(s.len)
  for ch in s:
    if ch notin Whitespace:
      digits.add(ch)
  doAssert (digits.len and 1) == 0
  for i in countup(0, digits.len - 1, 2):
    result.add(byte(parseHexInt(digits[i .. i + 1])))

proc toHexLower(data: openArray[byte]): string =
  for b in data:
    result.add(toHex(b, 2).toLowerAscii())

block rfc8439_2_8_2:
  let key = fromHex("808182838485868788898a8b8c8d8e8f" &
    "909192939495969798999a9b9c9d9e9f")
  let nonce = fromHex("070000004041424344454647")
  let aad = fromHex("50515253c0c1c2c3c4c5c6c7")
  let plaintext = toBytes(
    "Ladies and Gentlemen of the class of '99: If I could offer you only " &
    "one tip for the future, sunscreen would be it.")

  let (ciphertext, tag) = aeadEncrypt(key, nonce, plaintext, aad)
  doAssert toHexLower(ciphertext) ==
    "d31a8d34648e60db7b86afbc53ef7ec2a4aded51296e08fea9e2b5a736ee62d6" &
    "3dbea45e8ca9671282fafb69da92728b1a71de0a9e060b2905d6a5b67ecd3b36" &
    "92ddbd7f2d778b8c9803aee328091b58fab324e4fad675945585808b4831d7bc" &
    "3ff4def08e4b7a9de576d26586cec64b6116"
  doAssert toHexLower(tag) == "1ae10b594f09e26a7e902ecbd0600691"

  doAssert aeadDecrypt(key, nonce, ciphertext, tag, aad) == plaintext

  for tagLen in 1 .. 16:
    let (ct2, shortTag) = aeadEncrypt(key, nonce, plaintext, aad, tagLen)
    doAssert ct2 == ciphertext
    doAssert shortTag.len == tagLen
    doAssert shortTag == tag[0 ..< tagLen]
    doAssert aeadDecrypt(key, nonce, ct2, shortTag, aad) == plaintext

block empty_inputs:
  let key = rangeBytes(32)
  let nonce = rangeBytes(12)
  let (ctEmpty, tagEmpty) = aeadEncrypt(key, nonce, @[], @[])
  doAssert ctEmpty.len == 0
  doAssert tagEmpty.len == 16
  doAssert aeadDecrypt(key, nonce, ctEmpty, tagEmpty, @[]).len == 0

  let aad = toBytes("metadata")
  let (ctEmpty2, tagEmpty2) = aeadEncrypt(key, nonce, @[], aad, 3)
  let pt = aeadDecrypt(key, nonce, ctEmpty2, tagEmpty2, aad)
  doAssert pt.len == 0

block roundtrip_lengths:
  let key = rangeBytes(32)
  let nonce = rangeBytes(12)
  let aad = toBytes("aad")
  for length in [1, 7, 15, 16, 17, 63, 64, 255, 1024]:
    var pt = newSeq[byte](length)
    for i in 0 ..< length:
      pt[i] = byte((i * 37 + 11) and 0xFF)
    let (ct, tag) = aeadEncrypt(key, nonce, pt, aad, 4)
    doAssert aeadDecrypt(key, nonce, ct, tag, aad) == pt

block tamper_and_parameter_validation:
  let key = rangeBytes(32)
  let nonce = rangeBytes(12)
  let aad = toBytes("aad")
  let pt = toBytes("secret voice frame")
  let (ct, tag) = aeadEncrypt(key, nonce, pt, aad, 3)

  var badTag = tag
  badTag[0] = badTag[0] xor 1
  doAssertRaises AeadError:
    discard aeadDecrypt(key, nonce, ct, badTag, aad)
  doAssertRaises AeadError:
    discard aeadDecrypt(key, nonce, ct, tag, toBytes("other"))

  var badCt = ct
  badCt[0] = badCt[0] xor 1
  doAssertRaises AeadError:
    discard aeadDecrypt(key, nonce, badCt, tag, aad)

  var badKey = key
  badKey[0] = badKey[0] xor 1
  doAssertRaises AeadError:
    discard aeadDecrypt(badKey, nonce, ct, tag, aad)

  doAssertRaises AeadError:
    discard aeadEncrypt(key, nonce, pt, aad, 0)
  doAssertRaises AeadError:
    discard aeadEncrypt(key, nonce, pt, aad, 17)
  doAssertRaises AeadError:
    discard aeadEncrypt(key[0 ..< 31], nonce, pt, aad)
  doAssertRaises AeadError:
    discard aeadEncrypt(key, nonce[0 ..< 11], pt, aad)
  doAssertRaises AeadError:
    discard aeadDecrypt(key, nonce, ct, @[], aad)
  doAssertRaises AeadError:
    discard aeadDecrypt(key, nonce, ct, newSeq[byte](17), aad)

  # Sanity: original still decrypts.
  doAssert aeadDecrypt(key, nonce, ct, tag, aad) == pt
