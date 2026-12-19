import std/strutils

import nimmumble/crypt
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

proc rangeBytes(n: int): seq[byte] =
  result = newSeq[byte](n)
  for i in 0 ..< n:
    result[i] = byte(i)

block names_and_metadata:
  doAssert not crypt.valid(Crypt())
  doAssert crypt.cipher(Crypt()) == ""
  doAssert crypt.blockSize(Crypt()) == 0
  let noCipher = newCrypt()
  doAssert not noCipher.valid()

  let gcm = newCrypt("AES-256-GCM")
  doAssert gcm.valid()
  doAssert gcm.cipher() == "AES-256-GCM"
  doAssert gcm.keySize() == 32
  doAssert gcm.nonceSize() == 12
  doAssert gcm.blockSize() == 1
  doAssert gcm.usesPadding()

  let chacha = newCrypt("chacha20-poly1305")
  doAssert chacha.cipher() == "ChaCha20-Poly1305"
  doAssert chacha.keySize() == 32
  doAssert chacha.nonceSize() == 12
  doAssert chacha.blockSize() == 1

  let ecb = newCrypt("AES-128-ECB")
  doAssert ecb.keySize() == 16
  doAssert ecb.nonceSize() == 0
  doAssert ecb.blockSize() == 16

  let cbc = newCrypt("AES-192-CBC")
  doAssert cbc.keySize() == 24
  doAssert cbc.nonceSize() == 16
  doAssert cbc.blockSize() == 16

  for mode in ["CFB", "OFB", "CTR"]:
    let c = newCrypt("AES-128-" & mode)
    doAssert c.valid()
    doAssert c.blockSize() == 1
    doAssert c.nonceSize() == 16

  var c = Crypt()
  doAssert not c.setCipher("AES-128-XYZ")
  doAssert not c.setCipher("AES-129-CBC")
  doAssert not c.setCipher("RC4")
  doAssert c.setCipher("aes-128-cbc")
  doAssert c.cipher() == "AES-128-CBC"
  doAssert c.setCipher("")
  doAssert not c.valid()
  doAssertRaises CryptError:
    discard newCrypt("bogus")

block aes_known_vectors_padded:
  # Reference ciphertexts cross-checked with OpenSSL 3 (`cryptography`).
  let key = fromHex("000102030405060708090a0b0c0d0e0f")
  let iv = fromHex("101112131415161718191a1b1c1d1e1f")
  let pt = toBytes("hello mumble")

  let expected = [
    ("AES-128-ECB", "07423651d55c432cf01c5be32dd30dd2"),
    ("AES-128-CBC", "0145e06e11009f2262498a12a75ac754"),
    ("AES-128-CFB", "6f9b83188ef56e1bfd6c8274"),
    ("AES-128-OFB", "6f9b83188ef56e1bfd6c8274"),
    ("AES-128-CTR", "6f9b83188ef56e1bfd6c8274")
  ]
  for (name, ctHex) in expected:
    var c = newCrypt(name)
    doAssert c.setKey(key)
    if c.nonceSize() > 0:
      doAssert c.setNonce(iv)
    let (ct, tag) = c.encrypt(pt)
    doAssert tag.len == 0
    doAssert toHexLower(ct) == ctHex, name
    doAssert c.decrypt(ct) == pt

block aes_all_key_sizes_roundtrip:
  let iv = rangeBytes(16)
  for bits in [128, 192, 256]:
    let keyLen = bits div 8
    for mode in ["ECB", "CBC", "CFB", "OFB", "CTR"]:
      let name = "AES-" & $bits & "-" & mode
      var c = newCrypt(name)
      doAssert c.setKey(rangeBytes(keyLen))
      if mode != "ECB":
        doAssert c.setNonce(iv)
      for length in [0, 1, 15, 16, 31, 32, 129]:
        var pt = newSeq[byte](length)
        for i in 0 ..< length:
          pt[i] = byte((i * 53 + 7) and 0xFF)
        let (ct, tag) = c.encrypt(pt)
        doAssert tag.len == 0
        if mode in ["ECB", "CBC"]:
          doAssert ct.len == ((length div 16) + 1) * 16
        else:
          doAssert ct.len == length
        doAssert c.decrypt(ct) == pt, name & " len " & $length

block no_padding:
  var c = newCrypt("AES-128-ECB")
  doAssert c.setKey(rangeBytes(16))
  doAssert c.togglePadding(false)
  doAssert not c.usesPadding()
  doAssertRaises CryptError:
    discard c.encrypt(toBytes("not a block"))
  let oneBlock = rangeBytes(16)
  let (ct, _) = c.encrypt(oneBlock)
  doAssert ct.len == 16
  doAssert c.decrypt(ct) == oneBlock
  doAssertRaises CryptError:
    discard c.decrypt(@[byte 1, 2, 3])

block gcm_known_vectors:
  let aad = fromHex("feedfacedeadbeeffeedfacedeadbeefabaddad2")
  let iv = fromHex("cafebabefacedbaddecaf888")
  let pt = fromHex(
    "d9313225f88406e5a55909c5aff5269a86a7a9531534f7da2e4c303d8a318a72" &
    "1c3c0c95956809532fcf0e2449a6b525b16aedf5aa0de657ba637b39")
  let cases = [
    ("AES-128-GCM",
     "feffe9928665731c6d6a8f9467308308",
     "42831ec2217774244b7221b784d0d49ce3aa212f2c02a4e035c17e2329aca12e21d514b25466931c7d8f6a5aac84aa051ba30b396a0aac973d58e091",
     "5bc94fbc3221a5db94fae95ae7121a47"),
    ("AES-192-GCM",
     "feffe9928665731c6d6a8f9467308308feffe9928665731c",
     "3980ca0b3c00e841eb06fac4872a2757859e1ceaa6efd984628593b40ca1e19c7d773d00c144c525ac619d18c84a3f4718e2448b2fe324d9ccda2710",
     "2519498e80f1478f37ba55bd6d27618c"),
    ("AES-256-GCM",
     "feffe9928665731c6d6a8f9467308308feffe9928665731c6d6a8f9467308308",
     "522dc1f099567d07f47f37a32a84427d643a8cdcbfe5c0c97598a2bd2555d1aa8cb08e48590dbb3da7b08b1056828838c5f61e6393ba7a0abcc9f662",
     "76fc6ece0f4e1768cddf8853bb2d551b")
  ]
  for (name, keyHex, ctHex, tagHex) in cases:
    var c = newCrypt(name)
    doAssert c.setKey(fromHex(keyHex))
    doAssert c.setNonce(iv)
    let (ct, tag) = c.encrypt(pt, aad)
    doAssert toHexLower(ct) == ctHex, name
    doAssert toHexLower(tag) == tagHex, name
    doAssert c.decrypt(ct, tag, aad) == pt

  var emptyGcm = newCrypt("AES-128-GCM")
  doAssert emptyGcm.setKey(newSeq[byte](16))
  let zeroNonce = newSeq[byte](12)
  doAssert emptyGcm.setNonce(zeroNonce)
  let (emptyCt, emptyTag) = emptyGcm.encrypt(@[], @[])
  doAssert emptyCt.len == 0
  doAssert toHexLower(emptyTag) == "58e2fccefa7e3061367f1d57a4e7455a"

block gcm_arbitrary_nonce:
  var c = newCrypt("AES-128-GCM")
  doAssert c.setKey(rangeBytes(16))
  let nonce16 = rangeBytes(16)
  doAssert c.setNonce(nonce16)
  let pt = toBytes("arbitrary nonce gcm")
  let aad = toBytes("aad")
  let (ct, tag) = c.encrypt(pt, aad)
  doAssert ct.len == pt.len
  doAssert tag.len == 16
  doAssert c.decrypt(ct, tag, aad) == pt
  doAssert not c.setNonce(@[])

block chacha_wrapper_and_truncated_tags:
  for cipherName in ["AES-128-GCM", "AES-192-GCM", "AES-256-GCM",
                     "ChaCha20-Poly1305"]:
    var c = newCrypt(cipherName)
    let keyLen = c.keySize()
    doAssert c.setKey(rangeBytes(keyLen))
    doAssert c.setNonce(rangeBytes(12))
    let pt = toBytes("mumble voice frame payload")
    let aad = toBytes("header")
    let (ct, fullTag) = c.encrypt(pt, aad)
    doAssert fullTag.len == 16
    doAssert c.decrypt(ct, fullTag, aad) == pt
    for tagLen in 1 .. 16:
      let (ct2, tag) = c.encrypt(pt, aad, tagLen)
      doAssert ct2 == ct
      doAssert tag.len == tagLen
      doAssert tag == fullTag[0 ..< tagLen]
      doAssert c.decrypt(ct2, tag, aad) == pt, cipherName & " tag len " & $tagLen
    doAssertRaises CryptError:
      discard c.encrypt(pt, aad, 0)
    doAssertRaises CryptError:
      discard c.encrypt(pt, aad, 17)
    doAssertRaises CryptError:
      discard c.encrypt(pt, aad, 100)
    doAssertRaises CryptError:
      discard c.decrypt(ct, @[], aad)

block random_key_nonce_generation:
  var c = newCrypt("ChaCha20-Poly1305")
  let key = c.genKey()
  let nonce = c.genNonce()
  doAssert key.len == 32
  doAssert nonce.len == 12
  doAssert key != newSeq[byte](32)
  doAssert c.setKey(key)
  doAssert c.setNonce(nonce)
  let pt = toBytes("generated key")
  let (ct, tag) = c.encrypt(pt)
  doAssert c.decrypt(ct, tag) == pt

  var ecb = newCrypt("AES-256-ECB")
  doAssert ecb.genKey().len == 32
  doAssert ecb.genNonce().len == 0

  let temp = Crypt()
  # Default Crypt has no cipher: key/nonce generation must fail, not return junk.
  var noCipher = temp
  doAssertRaises CryptError:
    discard noCipher.genKey()
  doAssertRaises CryptError:
    discard noCipher.genNonce()

block key_nonce_and_state_errors:
  var c = Crypt()
  doAssert not c.setKey(@[byte 1])
  doAssert not c.setNonce(@[byte 1])
  doAssertRaises CryptError:
    discard c.encrypt(toBytes("x"))
  doAssertRaises CryptError:
    discard c.decrypt(toBytes("x"))

  var ecb = newCrypt("AES-128-ECB")
  doAssert not ecb.setKey(rangeBytes(15))
  doAssert not ecb.setKey(rangeBytes(17))
  doAssert not ecb.setNonce(rangeBytes(1))
  doAssert ecb.setNonce(@[])
  doAssertRaises CryptError:
    discard ecb.encrypt(toBytes("unconfigured key"))

  var cbc = newCrypt("AES-128-CBC")
  doAssert cbc.setKey(rangeBytes(16))
  doAssert not cbc.setNonce(rangeBytes(15))
  doAssert not cbc.setNonce(rangeBytes(17))
  doAssertRaises CryptError:
    discard cbc.encrypt(toBytes("no nonce yet"))

  var cc = newCrypt("ChaCha20-Poly1305")
  doAssert not cc.setNonce(rangeBytes(16))
  doAssert cc.setNonce(rangeBytes(12))

  doAssert ecb.reset()
  doAssert not ecb.valid()
  # Reset preserves the padding toggle.
  var padded = newCrypt("AES-128-CBC")
  doAssert padded.togglePadding(false)
  doAssert padded.reset()
  doAssert not padded.usesPadding()
  doAssert padded.togglePadding(true)
  doAssert padded.usesPadding()
