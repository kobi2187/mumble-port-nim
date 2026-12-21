## RFC 8439 ChaCha20-Poly1305 AEAD via system libsodium.
##
## Exposes explicit 12-byte nonce and detached ciphertext/tag (`1..16` bytes) so
## Mumble's 3-byte voice tag prefix works without reimplementing primitives.
## Key/nonce/tag lengths are validated; tag comparison is constant-time.
##
## Deviation from upstream: upstream used OpenSSL EVP and built a tag buffer of
## `blockSize()` bytes (1 byte for GCM/ChaCha20-Poly1305) before copying 3 bytes
## out of it, causing an out-of-bounds read. This module requires `tagLen` in
## `1..16` and returns a correctly sized tag buffer.

import nimcrypto/utils as ncutil

{.passL: "-lsodium".}

const
  chachaKeySize* = 32
  chachaNonceSize* = 12
  chachaTagSize* = 16

type
  AeadError* = object of CatchableError
    ## Raised for invalid parameters or authentication failures.

proc sodium_init(): cint {.importc, cdecl.}

proc crypto_aead_chacha20poly1305_ietf_encrypt_detached(
  c, mac: ptr uint8, maclen_p: ptr uint64,
  m: ptr uint8, mlen: uint64,
  ad: ptr uint8, adlen: uint64,
  nsec, npub, k: ptr uint8): cint {.importc, cdecl.}

proc crypto_aead_chacha20poly1305_ietf_decrypt_detached(
  m: ptr uint8, nsec, c: ptr uint8, clen: uint64,
  mac: ptr uint8, ad: ptr uint8, adlen: uint64,
  npub, k: ptr uint8): cint {.importc, cdecl.}

proc crypto_stream_chacha20_ietf(c: ptr uint8, clen: uint64,
  n, k: ptr uint8): cint {.importc, cdecl.}

proc crypto_stream_chacha20_ietf_xor_ic(
  c, m: ptr uint8, mlen: uint64,
  n: ptr uint8, ic: uint32, k: ptr uint8): cint {.importc, cdecl.}

proc crypto_onetimeauth_poly1305(
  outp: ptr uint8, ina: ptr uint8,
  inlen: uint64, k: ptr uint8): cint {.importc, cdecl.}

proc ensureSodium() =
  if sodium_init() < 0:
    raise newException(AeadError, "libsodium initialization failed")

proc mutablePtr(s: var seq[byte], dummy: var byte): ptr uint8 =
  if s.len == 0: addr dummy
  else: cast[ptr uint8](addr s[0])

proc constPtr(s: openArray[byte], dummy: var byte): ptr uint8 =
  if s.len == 0: addr dummy
  else: cast[ptr uint8](unsafeAddr s[0])

proc validateKeyNonce(key, nonce: openArray[byte]) =
  if key.len != chachaKeySize:
    raise newException(AeadError, "ChaCha20-Poly1305 key must be 32 bytes")
  if nonce.len != chachaNonceSize:
    raise newException(AeadError, "ChaCha20-Poly1305 nonce must be 12 bytes")

proc validateTagLen(tagLen: int) =
  if tagLen < 1 or tagLen > chachaTagSize:
    raise newException(AeadError, "ChaCha20-Poly1305 tag length must be 1..16")

proc checkRc(rc: cint, msg: string) {.inline.} =
  if rc != 0:
    raise newException(AeadError, msg)

proc appendPadded(msg: var seq[byte], data: openArray[byte]) =
  for b in data:
    msg.add b
  let padLen = (16 - (data.len mod 16)) mod 16
  for i in 0 ..< padLen:
    msg.add 0'u8

proc appendLe64(msg: var seq[byte], value: uint64) =
  for i in 0 ..< 8:
    msg.add byte((value shr (8 * i)) and 0xFF)

proc buildPoly1305Input(aad, ciphertext: openArray[byte]): seq[byte] =
  ## `AAD || pad16 || ciphertext || pad16 || le64(aadLen) || le64(ctLen)`.
  result = newSeqOfCap[byte](aad.len + ciphertext.len + 32)
  appendPadded(result, aad)
  appendPadded(result, ciphertext)
  appendLe64(result, uint64(aad.len))
  appendLe64(result, uint64(ciphertext.len))

proc fullTag(key, nonce, aad, ciphertext: openArray[byte]): array[16, byte] =
  ## Compute the full Poly1305 tag (used to verify truncated tag prefixes).
  var block0: array[64, byte]
  var kdummy, ndummy: byte
  checkRc(crypto_stream_chacha20_ietf(addr block0[0], 64,
      constPtr(nonce, ndummy), constPtr(key, kdummy)),
      "ChaCha20 stream generation failed")

  var msg = buildPoly1305Input(aad, ciphertext)
  var inpDummy: byte
  checkRc(crypto_onetimeauth_poly1305(addr result[0],
      constPtr(msg, inpDummy), uint64(msg.len), addr block0[0]),
      "Poly1305 authentication failed")
  ncutil.burnMem(block0)
  ncutil.burnMem(msg)

proc aeadEncrypt*(
    key, nonce, plaintext: openArray[byte],
    aad: openArray[byte] = [],
    tagLen = chachaTagSize
): tuple[ciphertext: seq[byte], tag: seq[byte]] =
  ## Encrypt and authenticate `plaintext` with optional `aad`.
  ##
  ## Returns the ciphertext and the first `tagLen` bytes of the 16-byte tag.
  validateKeyNonce(key, nonce)
  validateTagLen(tagLen)
  ensureSodium()

  result.ciphertext = newSeq[byte](plaintext.len)
  var mac: array[16, byte]
  var macLen: uint64
  var dummyOut, dummyIn, dummyAad, dummyNonce, dummyKey: byte
  checkRc(crypto_aead_chacha20poly1305_ietf_encrypt_detached(
    mutablePtr(result.ciphertext, dummyOut), addr mac[0], addr macLen,
    constPtr(plaintext, dummyIn), uint64(plaintext.len),
    constPtr(aad, dummyAad), uint64(aad.len),
    nil,
    constPtr(nonce, dummyNonce), constPtr(key, dummyKey)),
    "ChaCha20-Poly1305 encryption failed")
  if macLen != uint64(chachaTagSize):
    raise newException(AeadError, "ChaCha20-Poly1305 encryption failed")

  result.tag = newSeq[byte](tagLen)
  for i in 0 ..< tagLen:
    result.tag[i] = mac[i]

proc decryptFullTag(
    key, nonce, ciphertext, tag: openArray[byte],
    aad: openArray[byte]): seq[byte] =
  result = newSeq[byte](ciphertext.len)
  var dummyOut, dummyCt, dummyTag, dummyAad, dummyNonce, dummyKey: byte
  checkRc(crypto_aead_chacha20poly1305_ietf_decrypt_detached(
    mutablePtr(result, dummyOut), nil,
    constPtr(ciphertext, dummyCt), uint64(ciphertext.len),
    constPtr(tag, dummyTag),
    constPtr(aad, dummyAad), uint64(aad.len),
    constPtr(nonce, dummyNonce), constPtr(key, dummyKey)),
    "ChaCha20-Poly1305 authentication failed")

proc decryptTruncatedTag(
    key, nonce, ciphertext, tag: openArray[byte],
    aad: openArray[byte]): seq[byte] =
  let full = fullTag(key, nonce, aad, ciphertext)
  if not ncutil.equalMemFull(full.toOpenArray(0, tag.len - 1), tag):
    raise newException(AeadError, "ChaCha20-Poly1305 authentication failed")
  if ciphertext.len == 0:
    return @[]

  result = newSeq[byte](ciphertext.len)
  var dummyOut, dummyCt, dummyNonce, dummyKey: byte
  checkRc(crypto_stream_chacha20_ietf_xor_ic(
    mutablePtr(result, dummyOut), constPtr(ciphertext, dummyCt),
    uint64(ciphertext.len), constPtr(nonce, dummyNonce), 1'u32,
    constPtr(key, dummyKey)), "ChaCha20 decryption failed")

proc aeadDecrypt*(
    key, nonce, ciphertext, tag: openArray[byte],
    aad: openArray[byte] = []
): seq[byte] =
  ## Authenticate and decrypt `ciphertext` with `tag` (1..16 bytes) and `aad`.
  ##
  ## Raises `AeadError` when authentication fails or parameters are invalid.
  validateKeyNonce(key, nonce)
  validateTagLen(tag.len)
  ensureSodium()

  if tag.len == chachaTagSize:
    decryptFullTag(key, nonce, ciphertext, tag, aad)
  else:
    decryptTruncatedTag(key, nonce, ciphertext, tag, aad)
