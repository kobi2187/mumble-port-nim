import std/assertions
import std/strutils

import nimmumble/hash
import nimmumble/types
import ./data/hash_vectors

proc toHexLower(data: openArray[byte]): string =
  result = newString(data.len * 2)
  for i, b in data:
    result[i * 2] = toHex(b shr 4, 1)[0].toLowerAscii()
    result[i * 2 + 1] = toHex(b and 0x0F, 1)[0].toLowerAscii()

block upstream_vectors:
  for (name, vectors) in [("SHA512", sha2Vectors),
                          ("SHA3-512", sha3Vectors),
                          ("BLAKE2b512", blake2bVectors)]:
    var h = newHash(name)
    doAssert hashType(h) == name
    doAssert valid(h)
    for i in 0 ..< hashInputs.len:
      let digest = h.digest(toBytes(hashInputs[i]))
      doAssert digest.len == digestSize(h)
      doAssert toHexLower(digest) == vectors[i],
        name & " vector " & $i & " mismatch"

block known_vectors:
  # NIST / RFC 6234 "abc" and empty-input vectors.
  doAssert toHexLower(digest("SHA1", "abc")) ==
    "a9993e364706816aba3e25717850c26c9cd0d89d"
  doAssert toHexLower(digest("SHA256", "abc")) ==
    "ba7816bf8f01cfea414140de5dae2223b00361a396177a9cb410ff61f20015ad"
  doAssert toHexLower(digest("SHA256", "")) ==
    "e3b0c44298fc1c149afbf4c8996fb92427ae41e4649b934ca495991b7852b855"
  doAssert toHexLower(digest("SHA384", "abc")) ==
    "cb00753f45a35e8bb5a03d699ac65007272c32ab0eded1631a8b605a43ff5bed" &
    "8086072ba1e7cc2358baeca134c825a7"
  doAssert toHexLower(digest("SHA512", "abc")) ==
    "ddaf35a193617abacc417349ae20413112e6fa4e89a97ea20a9eeee64b55d39a" &
    "2192992a274fc1a836ba3c23a3feebbd454d4423643ce80e2a9ac94fa54ca49f"
  doAssert toHexLower(digest("SHA512-224", "abc")) ==
    "4634270f707b6a54daae7530460842e20e37ed265ceee9a43e8924aa"
  doAssert toHexLower(digest("SHA512-256", "abc")) ==
    "53048e2681941ef99b2e29b76b4c7dabe4c2d0c634fc6d46e0e2f13107e7af23"
  doAssert toHexLower(digest("SHA3-256", "abc")) ==
    "3a985da74fe225b2045c172d6bd390bd855f086e3e9d525b46bfe24511431532"
  doAssert toHexLower(digest("SHA3-512", "abc")) ==
    "b751850b1a57168a5693cd924b6b096e08f621827444f70d884f5d0240d2712e" &
    "10e116e9192af3c91a7ec57647e3934057340b4cf408d5a56592f8274eec53f0"
  doAssert toHexLower(digest("MD5", "abc")) ==
    "900150983cd24fb0d6963f7d28e17f72"
  doAssert toHexLower(digest("MD5", "")) == "d41d8cd98f00b204e9800998ecf8427e"
  doAssert toHexLower(digest("RIPEMD160", "abc")) ==
    "8eb208f7e05d987a9b044a8e98c6b087f15a0bfc"
  doAssert toHexLower(digest("BLAKE2s256", "abc")) ==
    "508c5e8c327c14e2e1a72ba34eeb452f37458b209ed63a294d999b4c86675982"
  doAssert toHexLower(digest("BLAKE2b384", "abc")) ==
    "6f56a82c8e7ef526dfe182eb5212f7db9df1317e57815dbda46083fc30f54ee6" &
    "c66ba83be64b302d7cba6ce15bb556f4"
  doAssert toHexLower(digest("BLAKE2s224", "abc")) ==
    "0b033fc226df7abde29f67a05d3dc62cf271ef3dfea4d387407fbd55"

block streaming_matches_oneshot:
  var h = newHash("SHA256")
  h.update("hello ")
  h.update(toBytes("world"))
  let streamed = h.finish()
  doAssert toHexLower(streamed) ==
    "b94d27b9934d3e08a52e52d7da7dabfac484efe37a5380ee9088f7ace2efcde9"
  # Context is reusable after finish.
  h.update("hello world")
  doAssert h.finish() == streamed
  let oneShot = h.digest("hello world")
  doAssert oneShot == streamed

block type_metadata_and_aliases:
  var h: Hash
  doAssert not valid(h)
  doAssert hashType(h) == ""
  doAssert digestSize(h) == 0
  doAssert not h.reset()
  doAssertRaises HashError:
    discard h.finish()
  doAssertRaises HashError:
    discard h.digest("abc")
  doAssert h.setType("sha-256")
  doAssert hashType(h) == "SHA256"
  doAssert digestSize(h) == 32
  doAssert blockSize(h) == 64
  doAssert h.reset()
  doAssert h.setType("blake2b-512")
  doAssert hashType(h) == "BLAKE2b512"
  doAssert blockSize(h) == 128
  doAssert h.setType("rmd160")
  doAssert hashType(h) == "RIPEMD160"
  doAssert blockSize(h) == 64
  doAssert blockSize(newHash("SHA3-224")) == 144
  doAssert blockSize(newHash("SHA3-256")) == 136
  doAssert blockSize(newHash("SHA3-384")) == 104
  doAssert blockSize(newHash("SHA3-512")) == 72
  doAssert not h.setType("NOT-A-DIGEST")
  doAssert hashType(h) == "RIPEMD160", "failed setType must not change state"
  doAssert h.setType("")
  doAssert not valid(h)
  doAssertRaises HashError:
    discard newHash("NOT-A-DIGEST")
  doAssertRaises HashError:
    discard digest("NOT-A-DIGEST", "abc")
