## Cipher wrapper (port of `libmumble`'s `Crypt`).
##
## Backend: pure-Nim nimcrypto for AES modes (ECB/CBC/CFB/OFB/CTR/GCM) with
## manual PKCS#7 padding matching OpenSSL's toggle, and a small libsodium
## wrapper for ChaCha20-Poly1305. Each operation initializes a fresh context
## from the configured key/nonce, so switching direction/cipher can never leave
## stale openSSL state behind.
##
## Supported canonical cipher names (matched case-insensitively):
## `AES-{128,192,256}-{ECB,CBC,CFB,OFB,CTR,GCM}` and `ChaCha20-Poly1305`.
##
## Deviations from upstream:
## - Unsupported names make `setCipher` return `false`; operations raise
##   `CryptError` instead of returning `0`.
## - AEAD encryption defaults to a full 16-byte tag; callers may request a
##   truncated tag length `1..16` (e.g. Mumble's 3-byte voice tag). Upstream
##   sized the tag buffer with `blockSize()` (1 for GCM/ChaCha) and copied 3
##   bytes from it, an out-of-bounds read. Tag lengths outside `1..16` raise.
## - AEAD decryption requires a non-empty tag `1..16` bytes, verifies it in
##   constant time, and never returns unauthenticated plaintext. Non-AEAD modes
##   require an empty tag/AAD.
## - Invalid PKCS#7 padding raises `CryptError` instead of silently failing.

import std/strutils
import nimcrypto/bcmode
import nimcrypto/rijndael
import nimcrypto/sysrand
import nimcrypto/utils as ncutil

import ./chacha20poly1305

type
  CryptError* = object of CatchableError
    ## Raised for invalid cipher configuration, padding, or authentication.

  AesMode = enum
    amEcb, amCbc, amCfb, amOfb, amCtr, amGcm

  CipherKind* = enum
    ckNone
    ckAes128Ecb, ckAes192Ecb, ckAes256Ecb
    ckAes128Cbc, ckAes192Cbc, ckAes256Cbc
    ckAes128Cfb, ckAes192Cfb, ckAes256Cfb
    ckAes128Ofb, ckAes192Ofb, ckAes256Ofb
    ckAes128Ctr, ckAes192Ctr, ckAes256Ctr
    ckAes128Gcm, ckAes192Gcm, ckAes256Gcm
    ckChaCha20Poly1305

  CipherInfo = object
    name: string
    mode: AesMode
    aesBits: int
    keySize: int
    nonceSize: int
    blockSize: int
    aead: bool

  Crypt* = object
    ## Cipher configuration. Default-initialized objects have no cipher and
    ## padding enabled, matching upstream construction.
    kind: CipherKind
    key: seq[byte]
    nonce: seq[byte]
    noPadding: bool

const
  aesBlockSize = 16
  defaultTagLen = 16

  cipherInfos: array[CipherKind, CipherInfo] = [
    CipherInfo(name: "", mode: amEcb, aesBits: 0, keySize: 0, nonceSize: 0,
      blockSize: 0, aead: false),
    # AES-128
    CipherInfo(name: "AES-128-ECB", mode: amEcb, aesBits: 128,
      keySize: 16, nonceSize: 0, blockSize: 16, aead: false),
    CipherInfo(name: "AES-192-ECB", mode: amEcb, aesBits: 192,
      keySize: 24, nonceSize: 0, blockSize: 16, aead: false),
    CipherInfo(name: "AES-256-ECB", mode: amEcb, aesBits: 256,
      keySize: 32, nonceSize: 0, blockSize: 16, aead: false),
    CipherInfo(name: "AES-128-CBC", mode: amCbc, aesBits: 128,
      keySize: 16, nonceSize: 16, blockSize: 16, aead: false),
    CipherInfo(name: "AES-192-CBC", mode: amCbc, aesBits: 192,
      keySize: 24, nonceSize: 16, blockSize: 16, aead: false),
    CipherInfo(name: "AES-256-CBC", mode: amCbc, aesBits: 256,
      keySize: 32, nonceSize: 16, blockSize: 16, aead: false),
    CipherInfo(name: "AES-128-CFB", mode: amCfb, aesBits: 128,
      keySize: 16, nonceSize: 16, blockSize: 1, aead: false),
    CipherInfo(name: "AES-192-CFB", mode: amCfb, aesBits: 192,
      keySize: 24, nonceSize: 16, blockSize: 1, aead: false),
    CipherInfo(name: "AES-256-CFB", mode: amCfb, aesBits: 256,
      keySize: 32, nonceSize: 16, blockSize: 1, aead: false),
    CipherInfo(name: "AES-128-OFB", mode: amOfb, aesBits: 128,
      keySize: 16, nonceSize: 16, blockSize: 1, aead: false),
    CipherInfo(name: "AES-192-OFB", mode: amOfb, aesBits: 192,
      keySize: 24, nonceSize: 16, blockSize: 1, aead: false),
    CipherInfo(name: "AES-256-OFB", mode: amOfb, aesBits: 256,
      keySize: 32, nonceSize: 16, blockSize: 1, aead: false),
    CipherInfo(name: "AES-128-CTR", mode: amCtr, aesBits: 128,
      keySize: 16, nonceSize: 16, blockSize: 1, aead: false),
    CipherInfo(name: "AES-192-CTR", mode: amCtr, aesBits: 192,
      keySize: 24, nonceSize: 16, blockSize: 1, aead: false),
    CipherInfo(name: "AES-256-CTR", mode: amCtr, aesBits: 256,
      keySize: 32, nonceSize: 16, blockSize: 1, aead: false),
    CipherInfo(name: "AES-128-GCM", mode: amGcm, aesBits: 128,
      keySize: 16, nonceSize: 12, blockSize: 1, aead: true),
    CipherInfo(name: "AES-192-GCM", mode: amGcm, aesBits: 192,
      keySize: 24, nonceSize: 12, blockSize: 1, aead: true),
    CipherInfo(name: "AES-256-GCM", mode: amGcm, aesBits: 256,
      keySize: 32, nonceSize: 12, blockSize: 1, aead: true),
    CipherInfo(name: "ChaCha20-Poly1305", mode: amGcm, aesBits: 0,
      keySize: 32, nonceSize: 12, blockSize: 1, aead: true)
  ]

func info(kind: CipherKind): CipherInfo {.inline.} =
  cipherInfos[kind]

proc lookupCipher(name: string, kind: var CipherKind): bool =
  let norm = name.toUpperAscii()
  if norm == "CHACHA20-POLY1305":
    kind = ckChaCha20Poly1305
    return true
  let parts = norm.split('-')
  if parts.len != 3 or parts[0] != "AES":
    return false
  let bits = case parts[1]
    of "128": 128
    of "192": 192
    of "256": 256
    else: return false
  let base = case parts[2]
    of "ECB": ckAes128Ecb
    of "CBC": ckAes128Cbc
    of "CFB": ckAes128Cfb
    of "OFB": ckAes128Ofb
    of "CTR": ckAes128Ctr
    of "GCM": ckAes128Gcm
    else: return false
  let keyIndex = case bits
    of 128: 0
    of 192: 1
    else: 2
  kind = CipherKind(ord(base) + keyIndex)
  true

proc setCipher*(c: var Crypt, name: string): bool

proc newCrypt*(cipherName = ""): Crypt =
  ## Construct a cipher configuration; raises `CryptError` for an unknown name.
  result = Crypt()
  if cipherName.len > 0 and not result.setCipher(cipherName):
    raise newException(CryptError, "unsupported cipher: " & cipherName)

proc setCipher*(c: var Crypt, name: string): bool =
  ## Select a cipher by OpenSSL-style name; empty resets to no cipher.
  if name.len == 0:
    c.kind = ckNone
    c.key = @[]
    c.nonce = @[]
    return true
  var kind: CipherKind
  if not lookupCipher(name, kind):
    return false
  c.kind = kind
  # Match upstream: key and nonce start unset, so encryption/decryption fails
  # closed with `CryptError` until the caller supplies them explicitly.
  c.key = @[]
  c.nonce = @[]
  true

proc cipher*(c: Crypt): string =
  if c.kind == ckNone: "" else: info(c.kind).name

proc valid*(c: Crypt): bool =
  c.kind != ckNone

proc blockSize*(c: Crypt): int =
  if c.kind == ckNone: 0 else: info(c.kind).blockSize

proc keySize*(c: Crypt): int =
  if c.kind == ckNone: 0 else: info(c.kind).keySize

proc nonceSize*(c: Crypt): int =
  if c.kind == ckNone: 0 else: info(c.kind).nonceSize

proc key*(c: Crypt): seq[byte] =
  c.key

proc nonce*(c: Crypt): seq[byte] =
  c.nonce

proc genKey*(c: Crypt): seq[byte] =
  ## Generate a random key for the configured cipher.
  if c.kind == ckNone:
    raise newException(CryptError, "cipher not set")
  let size = keySize(c)
  result = newSeq[byte](size)
  if randomBytes(result) != size:
    raise newException(CryptError, "random key generation failed")

proc setKey*(c: var Crypt, key: openArray[byte]): bool =
  if c.kind == ckNone or key.len != keySize(c):
    return false
  c.key = @key
  true

proc setNonce*(c: var Crypt, nonce: openArray[byte]): bool =
  if c.kind == ckNone:
    return false
  let spec = info(c.kind)
  if c.kind == ckNone:
    return false
  if spec.mode == amEcb and spec.aesBits != 0:
    if nonce.len != 0:
      return false
  elif spec.mode == amGcm and spec.aesBits != 0:
    # GCM supports arbitrary non-zero IV lengths; 12 is the default.
    if nonce.len == 0:
      return false
  elif nonce.len != spec.nonceSize:
    return false
  c.nonce = @nonce
  true

proc genNonce*(c: Crypt): seq[byte] =
  ## Generate a random nonce of the default size (`@[]` for ECB).
  if c.kind == ckNone:
    raise newException(CryptError, "cipher not set")
  let size = nonceSize(c)
  if size == 0:
    return @[]
  result = newSeq[byte](size)
  if randomBytes(result) != size:
    raise newException(CryptError, "random nonce generation failed")

proc usesPadding*(c: Crypt): bool =
  not c.noPadding

proc togglePadding*(c: var Crypt, enable: bool): bool =
  c.noPadding = not enable
  true

proc reset*(c: var Crypt): bool =
  ## Clear cipher/key/nonce state; the padding setting is preserved.
  c.kind = ckNone
  c.key = @[]
  c.nonce = @[]
  true

proc requireReady(c: Crypt): CipherInfo =
  if c.kind == ckNone:
    raise newException(CryptError, "cipher not set")
  result = info(c.kind)
  if c.key.len != result.keySize:
    raise newException(CryptError, "key length mismatch")
  if result.aesBits != 0 and result.mode == amEcb:
    if c.nonce.len != 0:
      raise newException(CryptError, "ECB requires an empty nonce")
  elif result.aead and result.aesBits != 0:
    if c.nonce.len == 0:
      raise newException(CryptError, "nonce not set")
  elif c.nonce.len != result.nonceSize:
    raise newException(CryptError, "nonce length mismatch")

proc pkcs7Pad(data: openArray[byte]): seq[byte] =
  let padLen = aesBlockSize - (data.len mod aesBlockSize)
  result = newSeq[byte](data.len + padLen)
  for i in 0 ..< data.len:
    result[i] = data[i]
  for i in data.len ..< result.len:
    result[i] = byte(padLen)

proc pkcs7Unpad(data: openArray[byte]): seq[byte] =
  if data.len == 0 or (data.len mod aesBlockSize) != 0:
    raise newException(CryptError, "invalid padded ciphertext length")
  let padLen = int(data[^1])
  if padLen < 1 or padLen > aesBlockSize or padLen > data.len:
    raise newException(CryptError, "invalid padding")
  var diff = 0
  for i in 0 ..< padLen:
    diff = diff or (int(data[data.len - 1 - i]) xor padLen)
  if diff != 0:
    raise newException(CryptError, "invalid padding")
  let outLen = data.len - padLen
  result = newSeq[byte](outLen)
  for i in 0 ..< outLen:
    result[i] = data[i]

proc aesTransform[T](c: Crypt, mode: AesMode, input: openArray[byte],
                     encrypting: bool): seq[byte] =
  mixin init, encrypt, decrypt, clear
  result = newSeq[byte](input.len)
  case mode
  of amEcb:
    var ctx: ECB[T]
    ctx.init(c.key)
    if encrypting: ctx.encrypt(input, result) else: ctx.decrypt(input, result)
    ctx.clear()
  of amCbc:
    var ctx: CBC[T]
    ctx.init(c.key, c.nonce)
    if encrypting: ctx.encrypt(input, result) else: ctx.decrypt(input, result)
    ctx.clear()
  of amCfb:
    var ctx: CFB[T]
    ctx.init(c.key, c.nonce)
    if encrypting: ctx.encrypt(input, result) else: ctx.decrypt(input, result)
    ctx.clear()
  of amOfb:
    var ctx: OFB[T]
    ctx.init(c.key, c.nonce)
    if encrypting: ctx.encrypt(input, result) else: ctx.decrypt(input, result)
    ctx.clear()
  of amCtr:
    var ctx: CTR[T]
    ctx.init(c.key, c.nonce)
    if encrypting: ctx.encrypt(input, result) else: ctx.decrypt(input, result)
    ctx.clear()
  of amGcm:
    raise newException(CryptError, "GCM uses the authenticated path")

proc aesTransformByBits(c: Crypt, spec: CipherInfo, input: openArray[byte],
                        encrypting: bool): seq[byte] =
  case spec.aesBits
  of 128: aesTransform[rijndael128](c, spec.mode, input, encrypting)
  of 192: aesTransform[rijndael192](c, spec.mode, input, encrypting)
  else: aesTransform[rijndael256](c, spec.mode, input, encrypting)

proc gcmEncrypt[T](key, iv, aad, plaintext: openArray[byte]):
    tuple[ciphertext: seq[byte], tag: array[16, byte]] =
  var ctx: GCM[T]
  ctx.init(key, iv, aad)
  result.ciphertext = newSeq[byte](plaintext.len)
  if plaintext.len > 0:
    ctx.encrypt(plaintext, result.ciphertext)
  result.tag = ctx.getTag()
  ctx.clear()

proc gcmDecrypt[T](key, iv, aad, ciphertext: openArray[byte]):
    tuple[plaintext: seq[byte], tag: array[16, byte]] =
  var ctx: GCM[T]
  ctx.init(key, iv, aad)
  result.plaintext = newSeq[byte](ciphertext.len)
  if ciphertext.len > 0:
    ctx.decrypt(ciphertext, result.plaintext)
  result.tag = ctx.getTag()
  ctx.clear()

proc gcmEncryptByBits(c: Crypt, spec: CipherInfo, plaintext, aad: openArray[byte]):
    tuple[ciphertext: seq[byte], tag: array[16, byte]] =
  case spec.aesBits
  of 128: gcmEncrypt[rijndael128](c.key, c.nonce, aad, plaintext)
  of 192: gcmEncrypt[rijndael192](c.key, c.nonce, aad, plaintext)
  else: gcmEncrypt[rijndael256](c.key, c.nonce, aad, plaintext)

proc gcmDecryptByBits(c: Crypt, spec: CipherInfo, ciphertext, aad: openArray[byte]):
    tuple[plaintext: seq[byte], tag: array[16, byte]] =
  case spec.aesBits
  of 128: gcmDecrypt[rijndael128](c.key, c.nonce, aad, ciphertext)
  of 192: gcmDecrypt[rijndael192](c.key, c.nonce, aad, ciphertext)
  else: gcmDecrypt[rijndael256](c.key, c.nonce, aad, ciphertext)

const defaultTagLenSentinel = -1

proc effectiveAeadTagLen(tagLen: int): int =
  if tagLen == defaultTagLenSentinel:
    return defaultTagLen
  if tagLen < 1 or tagLen > 16:
    raise newException(CryptError, "AEAD tag length must be 1..16")
  tagLen

proc encrypt*(c: Crypt, plaintext: openArray[byte],
              aad: openArray[byte] = [],
              tagLen = defaultTagLenSentinel):
    tuple[ciphertext: seq[byte], tag: seq[byte]] =
  ## Encrypt `plaintext`, returning ciphertext and tag (empty for non-AEAD).
  ##
  ## For AEAD ciphers `tagLen` selects how many leading tag bytes (`1..16`) are
  ## returned; the default is the full 16-byte tag. Mumble voice uses `3`.
  let spec = requireReady(c)
  if spec.aead:
    let len = effectiveAeadTagLen(tagLen)
    if c.kind == ckChaCha20Poly1305:
      try:
        return aeadEncrypt(c.key, c.nonce, plaintext, aad, len)
      except AeadError as e:
        raise newException(CryptError, e.msg)
    let full = gcmEncryptByBits(c, spec, plaintext, aad)
    result.ciphertext = full.ciphertext
    result.tag = newSeq[byte](len)
    for i in 0 ..< len:
      result.tag[i] = full.tag[i]
    return

  if tagLen != defaultTagLenSentinel or aad.len != 0:
    raise newException(CryptError, "tag/AAD are only valid for AEAD ciphers")
  var data: seq[byte]
  let needsBlockPadding = spec.mode in {amEcb, amCbc}
  if needsBlockPadding:
    if c.usesPadding:
      data = pkcs7Pad(plaintext)
    else:
      if (plaintext.len mod aesBlockSize) != 0:
        raise newException(CryptError, "input length must be a multiple of 16")
      data = @plaintext
  else:
    data = @plaintext
  result.ciphertext = aesTransformByBits(c, spec, data, true)
  result.tag = @[]

proc decrypt*(c: Crypt, ciphertext: openArray[byte],
              tag: openArray[byte] = [],
              aad: openArray[byte] = []): seq[byte] =
  ## Authenticate (AEAD) and decrypt ciphertext, returning plaintext.
  let spec = requireReady(c)
  if spec.aead:
    if tag.len < 1 or tag.len > 16:
      raise newException(CryptError, "AEAD tag length must be 1..16")
    if c.kind == ckChaCha20Poly1305:
      try:
        return aeadDecrypt(c.key, c.nonce, ciphertext, tag, aad)
      except AeadError as e:
        raise newException(CryptError, e.msg)
    var full = gcmDecryptByBits(c, spec, ciphertext, aad)
    if not ncutil.equalMemFull(full.tag.toOpenArray(0, tag.len - 1), tag):
      ncutil.burnMem(full.plaintext)
      raise newException(CryptError, "AEAD authentication failed")
    return full.plaintext

  if tag.len != 0 or aad.len != 0:
    raise newException(CryptError, "tag/AAD are only valid for AEAD ciphers")
  let needsBlockPadding = spec.mode in {amEcb, amCbc}
  if needsBlockPadding:
    if (ciphertext.len mod aesBlockSize) != 0:
      raise newException(CryptError, "ciphertext length must be a multiple of 16")
    if c.usesPadding and ciphertext.len == 0:
      raise newException(CryptError, "invalid padded ciphertext length")
  let raw = aesTransformByBits(c, spec, ciphertext, false)
  if needsBlockPadding and c.usesPadding:
    result = pkcs7Unpad(raw)
  else:
    result = raw
