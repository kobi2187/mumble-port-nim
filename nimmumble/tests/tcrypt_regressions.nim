## Regression tests for upstream `libmumble` Crypt defects and hardening rules.
##
## Upstream issues addressed:
## 1. `ExampleServer/User.cpp` allocated a tag of `blockSize()` bytes (1 byte
##    for GCM/ChaCha20-Poly1305) and copied 3 bytes from it (out-of-bounds read).
##    The Nim API validates tag lengths and returns correctly sized tags.
## 2. OpenSSL EVP cipher contexts could retain stale state when switching
##    direction or cipher; the Nim object initializes a fresh context per call.
## 3. Invalid PKCS#7 padding must fail loudly instead of returning unauthenticated
##    or partially decrypted data.
## 4. AEAD authentication must be constant-time and must not release plaintext
##    on failure. Non-AEAD modes must reject tag/AAD parameters.

import std/strutils

import nimmumble/crypt
import nimmumble/types

proc rangeBytes(n: int): seq[byte] =
  result = newSeq[byte](n)
  for i in 0 ..< n:
    result[i] = byte(i)

proc toHexLower(data: openArray[byte]): string =
  for b in data:
    result.add(toHex(b, 2).toLowerAscii())

block upstream_truncated_tag_regression:
  # Simulates the ExampleServer pattern: AEAD cipher with 3-byte tag.
  for cipherName in ["AES-128-GCM", "AES-256-GCM", "ChaCha20-Poly1305"]:
    var c = newCrypt(cipherName)
    doAssert c.setKey(rangeBytes(c.keySize()))
    doAssert c.setNonce(rangeBytes(12))
    let pt = toBytes("voice packet with 3-byte tag")
    let (ct, tag) = c.encrypt(pt, @[], 3)
    doAssert ct.len == pt.len
    doAssert tag.len == 3
    doAssert c.decrypt(ct, tag) == pt

    # A short tag must still authenticate: flipping any bit fails.
    for i in 0 ..< tag.len:
      var bad = tag
      bad[i] = bad[i] xor 1
      doAssertRaises CryptError:
        discard c.decrypt(ct, bad)
    doAssertRaises CryptError:
      discard c.decrypt(ct, @[])
    doAssertRaises CryptError:
      discard c.decrypt(ct, rangeBytes(17))

block default_tag_is_full_16:
  # No implicit truncation to blockSize() (which is 1 for AEAD).
  for cipherName in ["AES-128-GCM", "AES-256-GCM", "ChaCha20-Poly1305"]:
    var c = newCrypt(cipherName)
    doAssert c.setKey(rangeBytes(c.keySize()))
    doAssert c.setNonce(rangeBytes(12))
    let (ct, tag) = c.encrypt(toBytes("payload"))
    doAssert c.blockSize() == 1
    doAssert tag.len == 16
    doAssert c.decrypt(ct, tag) == toBytes("payload")

block authentication_failure_never_releases_plaintext:
  var c = newCrypt("AES-256-GCM")
  doAssert c.setKey(rangeBytes(32))
  doAssert c.setNonce(rangeBytes(12))
  let pt = toBytes("sensitive voice frame")
  let aad = toBytes("aad")
  let (ct, tag) = c.encrypt(pt, aad)

  var badTag = tag
  badTag[^1] = badTag[^1] xor 0x80
  doAssertRaises CryptError:
    discard c.decrypt(ct, badTag, aad)

  var badCt = ct
  badCt[0] = badCt[0] xor 1
  doAssertRaises CryptError:
    discard c.decrypt(badCt, tag, aad)

  doAssertRaises CryptError:
    discard c.decrypt(ct, tag, toBytes("wrong aad"))

  # Original still authenticates.
  doAssert c.decrypt(ct, tag, aad) == pt

block mode_switch_and_reuse_after_direction_change:
  # AES-ECB encrypt then decrypt with the same object must agree.
  var ecb = newCrypt("AES-256-ECB")
  doAssert ecb.setKey(rangeBytes(32))
  doAssert ecb.togglePadding(false)
  let oneBlock = rangeBytes(16)
  let (ct, _) = ecb.encrypt(oneBlock)
  doAssert ecb.decrypt(ct) == oneBlock
  let (ctAgain, _) = ecb.encrypt(oneBlock)
  doAssert ctAgain == ct
  doAssert ecb.decrypt(ct) == oneBlock

  # Switching key/nonce must invalidate old output and decrypt new output.
  var chacha = newCrypt("ChaCha20-Poly1305")
  doAssert chacha.setKey(rangeBytes(32))
  doAssert chacha.setNonce(rangeBytes(12))
  let pt = toBytes("fresh context per call")
  let (ct1, tag1) = chacha.encrypt(pt)
  var key2 = rangeBytes(32)
  key2[0] = key2[0] xor 0xFF
  var nonce2 = rangeBytes(12)
  nonce2[0] = nonce2[0] xor 0xFF
  doAssert chacha.setKey(key2)
  doAssert chacha.setNonce(nonce2)
  doAssertRaises CryptError:
    discard chacha.decrypt(ct1, tag1)
  let (ct2, tag2) = chacha.encrypt(pt)
  doAssert ct2 != ct1
  doAssert chacha.decrypt(ct2, tag2) == pt

  # Switching cipher on the same object resets key/nonce and works.
  var multi = newCrypt("AES-128-GCM")
  doAssert multi.setKey(rangeBytes(16))
  doAssert multi.setNonce(rangeBytes(12))
  let (gct, gtag) = multi.encrypt(pt)
  doAssert multi.setCipher("ChaCha20-Poly1305")
  doAssert multi.keySize() == 32
  doAssertRaises CryptError:
    discard multi.encrypt(pt) # no key configured after switch
  doAssert multi.setKey(rangeBytes(32))
  doAssert multi.setNonce(rangeBytes(12))
  let (cct, ctag) = multi.encrypt(pt)
  doAssert multi.decrypt(cct, ctag) == pt
  doAssert gct.len == pt.len and gtag.len == 16

block non_aead_rejects_aead_parameters:
  var ecb = newCrypt("AES-128-ECB")
  doAssert ecb.setKey(rangeBytes(16))
  let pt = rangeBytes(16)
  doAssertRaises CryptError:
    discard ecb.encrypt(pt, toBytes("aad"))
  doAssertRaises CryptError:
    discard ecb.encrypt(pt, @[], 3)
  let (ct, _) = ecb.encrypt(pt)
  doAssertRaises CryptError:
    discard ecb.decrypt(ct, rangeBytes(16))
  doAssertRaises CryptError:
    discard ecb.decrypt(ct, @[], toBytes("aad"))

block invalid_pkcs7_padding_rejected:
  var cbc = newCrypt("AES-128-CBC")
  doAssert cbc.setKey(rangeBytes(16))
  doAssert cbc.setNonce(rangeBytes(16))

  # Build ciphertext from plaintext then corrupt padding bytes.
  let pt = rangeBytes(16) # padding block is entirely 0x10
  let (ct, _) = cbc.encrypt(pt)
  doAssert ct.len == 32
  # Flipping a byte in the previous ciphertext block corrupts the last
  # plaintext block's padding deterministically.
  var corrupted = ct
  corrupted[15] = corrupted[15] xor 1
  doAssertRaises CryptError:
    discard cbc.decrypt(corrupted)

  # Truncated/non-block ciphertext already fails.
  doAssertRaises CryptError:
    discard cbc.decrypt(ct[0 ..< 31])

  # Padding byte 0 or > 16 fails.
  doAssert cbc.togglePadding(false)
  block:
    var manual = newSeq[byte](16)
    var ctx = newCrypt("AES-128-CBC")
    doAssert ctx.setKey(rangeBytes(16))
    doAssert ctx.setNonce(rangeBytes(16))
    doAssert ctx.togglePadding(false)
    # Encrypt a block whose last plaintext byte is 0x00 (invalid pad when
    # decrypted with padding enabled).
    let zeroBlock = newSeq[byte](16)
    let (raw, _) = ctx.encrypt(zeroBlock)
    doAssert raw.len == 16
    manual = raw
    var withPadding = newCrypt("AES-128-CBC")
    doAssert withPadding.setKey(rangeBytes(16))
    doAssert withPadding.setNonce(rangeBytes(16))
    doAssertRaises CryptError:
      discard withPadding.decrypt(manual)
