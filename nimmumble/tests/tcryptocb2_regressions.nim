## Regression tests for upstream `libmumble` CryptOCB2 defects and legacy guards.
##
## Upstream issues addressed:
## 1. `CryptOCB2::decrypt` compares `tag.size()` bytes without checking the
##    length: tags > 16 bytes read out of bounds from a 16-byte tag buffer,
##    and any short tag is accepted as a prefix. The Nim port validates
##    `1..16`, rejects > 16, and compares the accepted prefix in constant time.
## 2. An empty tag silently skipped authentication. The Nim port requires an
##    explicit `allowUnauthenticated = true` opt-in.
## 3. Key/nonce were zero-initialized in upstream `P`; the Nim port fails closed
##    with `Ocb2Error` until both are explicitly set.
## 4. Section 9 counter-cryptanalysis (eprint 2019/311): decrypted final block
##    equal to `delta` must be rejected. Encrypt's silence-bit-flip behavior is
##    preserved for wire compatibility and verified below.

import std/strutils

import nimmumble/cryptocb2
import nimmumble/types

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

proc rangeBytes(n: int, start = 0): seq[byte] =
  result = newSeq[byte](n)
  for i in 0 ..< n:
    result[i] = byte((start + i) and 0xFF)

proc readyCipher(start = 0): CryptOCB2 =
  doAssert result.setKey(rangeBytes(16, start))
  doAssert result.setNonce(rangeBytes(16, start + 16))

block tag_length_bounds_regression:
  let c = readyCipher()
  let pt = toBytes("ocb2 tag bounds")
  let (ct, fullTag) = c.encrypt(pt)

  # Tags longer than 16 bytes must be rejected instead of causing OOB reads.
  for badLen in [17, 32, 64]:
    doAssertRaises Ocb2Error:
      discard c.decrypt(ct, rangeBytes(badLen))

  # All wire-compatible prefix lengths 1..16 verify; a one-bit flip fails.
  for tagLen in 1 .. 16:
    doAssert c.decrypt(ct, fullTag[0 ..< tagLen]) == pt
    var bad = fullTag[0 ..< tagLen]
    bad[^1] = bad[^1] xor 1
    doAssertRaises Ocb2Error:
      discard c.decrypt(ct, bad)

block unauthenticated_empty_tag_requires_opt_in:
  let c = readyCipher()
  let pt = toBytes("must not silently skip auth")
  let (ct, _) = c.encrypt(pt)
  doAssertRaises Ocb2Error:
    discard c.decrypt(ct, @[])
  doAssert c.decrypt(ct, @[], allowUnauthenticated = true) == pt

block tampered_ciphertext_and_wrong_state:
  let c = readyCipher()
  let pt = rangeBytes(45, 1)
  let (ct, tag) = c.encrypt(pt, 3)
  for index in [0, 15, 16, 44]:
    var badCt = ct
    badCt[index] = badCt[index] xor 1
    doAssertRaises Ocb2Error:
      discard c.decrypt(badCt, tag)
  var badTag = tag
  badTag[2] = badTag[2] xor 1
  doAssertRaises Ocb2Error:
    discard c.decrypt(ct, badTag)

  var wrongKey = readyCipher(1)
  doAssertRaises Ocb2Error:
    discard wrongKey.decrypt(ct, tag)
  var wrongNonce = readyCipher()
  doAssert wrongNonce.setNonce(rangeBytes(16, 0x33))
  doAssertRaises Ocb2Error:
    discard wrongNonce.decrypt(ct, tag)

  var unconfigured: CryptOCB2
  doAssertRaises Ocb2Error:
    discard unconfigured.decrypt(ct, tag)

block section9_delta_forged_final_block_rejected:
  # key=000102...0f, nonce=101112...1f.
  # delta = s2(AES_K(nonce)) = 0ffddee9c3aa06dd201ddc231d292526.
  # This ciphertext decrypts its single final block to exactly delta, which
  # upstream detects and rejects (eprint 2019/311 section 9).
  let key = fromHex("000102030405060708090a0b0c0d0e0f")
  let nonce = fromHex("101112131415161718191a1b1c1d1e1f")
  let delta = fromHex("0ffddee9c3aa06dd201ddc231d292526")
  let forgedCt = fromHex("a7e81122fd5637773931207df7caa8b5")
  let forgedTag = fromHex("3cc018ac4c3e1cc455320f378219fa35")

  var c: CryptOCB2
  doAssert c.setKey(key)
  doAssert c.setNonce(nonce)

  # Encrypting the delta block produces the same ciphertext/tag...
  let (ct, tag) = c.encrypt(delta)
  doAssert ct == forgedCt
  doAssert tag == forgedTag
  # ...but decryption rejects it before returning plaintext.
  doAssertRaises Ocb2Error:
    discard c.decrypt(forgedCt, forgedTag)
  doAssertRaises Ocb2Error:
    discard c.decrypt(forgedCt, forgedTag[0 ..< 3])
  doAssertRaises Ocb2Error:
    discard c.decrypt(forgedCt, @[], allowUnauthenticated = true)

block silence_bit_flip_compatibility:
  # Upstream flips bit 0 of the second-to-last plaintext block when its first
  # 15 bytes are zero (digital silence), and mixes the flip into the checksum.
  # Decryption therefore returns the flipped plaintext, not the original bytes.
  let key = newSeq[byte](16)
  let nonce = newSeq[byte](16)
  var c: CryptOCB2
  doAssert c.setKey(key)
  doAssert c.setNonce(nonce)
  let silence = newSeq[byte](32)
  let (ct, tag) = c.encrypt(silence)
  doAssert toHexLower(ct) ==
    "6e8aba742515a7b3c9d2129e7f6124843f3e3715c6a9e0c64a419cd66d68e498"
  doAssert toHexLower(tag) == "d0412da55a6c241afff4b398e77f6e41"
  let decrypted = c.decrypt(ct, tag)
  doAssert decrypted.len == 32
  doAssert decrypted[0] == 1'u8
  doAssert decrypted[1 .. ^1] == silence[1 .. ^1]
