## Legacy OCB2 (AES-128-ECB + 16-byte nonce) as used by Mumble.
##
## This cipher is isolated from the generic `Crypt` API because OCB2 is a
## retired/deprecated construction (see the 2019 counter-cryptanalysis paper,
## eprint 2019/311). It is retained only for wire compatibility with legacy
## Mumble clients.
##
## Security hardening over upstream `libmumble`:
## - Key and nonce are required explicitly; operations fail closed with
##   `Ocb2Error` instead of using zero-initialized state.
## - Truncated tags are supported for Mumble's 3-byte wire tag, but tag length
##   is validated (`1..16`); upstream compared an unchecked tag span and could
##   read out of bounds for tags longer than 16 bytes.
## - Tag verification is constant-time (`equalMemFull`).
## - Decryption requires a tag unless `allowUnauthenticated = true` is passed
##   explicitly; upstream silently skipped authentication for an empty tag.
## - The section 9 counter-cryptanalysis check (decrypted final block equal to
##   `delta`) raises `Ocb2Error`, and the upstream silence-bit-flip behavior is
##   preserved for compatibility.
## - All buffer accesses are bounds-checked by construction (Nim seqs).

import nimcrypto/rijndael
import nimcrypto/sysrand
import nimcrypto/utils as ncutil

type
  Ocb2Error* = object of CatchableError
    ## Raised for invalid state, parameters, or authentication failure.

  CryptOCB2* = object
    ## OCB2 cipher state (AES-128 key + 16-byte nonce).
    key: seq[byte]
    nonce: seq[byte]

  Block = array[16, byte]

const
  ocb2BlockSize* = 16
  ocb2KeySize* = 16
  ocb2NonceSize* = 16

func xorBlock(a, b: Block): Block {.inline.} =
  for i in 0 ..< 16:
    result[i] = a[i] xor b[i]

func s2(value: Block): Block =
  ## Multiply by x in GF(2^128) with the OCB big-endian convention.
  let carry = value[0] shr 7
  for i in 0 ..< 15:
    result[i] = (value[i] shl 1) or (value[i + 1] shr 7)
  result[15] = (value[15] shl 1) xor (if carry != 0'u8: 0x87'u8 else: 0'u8)

func s3(value: Block): Block {.inline.} =
  ## `value xor s2(value)` as used upstream for the tag delta.
  xorBlock(value, s2(value))

func loadBlock(data: openArray[byte], offset: int,
               length = ocb2BlockSize): Block =
  let count = max(0, min(length, ocb2BlockSize))
  for i in 0 ..< count:
    result[i] = data[offset + i]

proc storeBlock(data: var openArray[byte], offset: int, blk: Block,
                length = ocb2BlockSize) =
  let count = max(0, min(length, ocb2BlockSize))
  for i in 0 ..< count:
    data[offset + i] = blk[i]

func lengthBlock(numBytes: int): Block =
  ## Final-block padding block: big-endian bit length in the last byte.
  result[15] = byte((numBytes * 8) and 0xFF)

proc aesEncrypt(ctx: var rijndael128, input: Block): Block =
  ctx.encrypt(input, result)

proc aesDecrypt(ctx: var rijndael128, input: Block): Block =
  ctx.decrypt(input, result)

proc requireReady(c: CryptOCB2) =
  if c.key.len != ocb2KeySize:
    raise newException(Ocb2Error, "OCB2 key must be 16 bytes")
  if c.nonce.len != ocb2NonceSize:
    raise newException(Ocb2Error, "OCB2 nonce must be 16 bytes")

proc valid*(c: CryptOCB2): bool =
  ## True once both a 16-byte key and 16-byte nonce have been set.
  c.key.len == ocb2KeySize and c.nonce.len == ocb2NonceSize

func blockSize*(c: CryptOCB2): int = ocb2BlockSize
func keySize*(c: CryptOCB2): int = ocb2KeySize
func nonceSize*(c: CryptOCB2): int = ocb2NonceSize

proc key*(c: CryptOCB2): seq[byte] = c.key
proc nonce*(c: CryptOCB2): seq[byte] = c.nonce

proc genKey*(c: CryptOCB2): seq[byte] =
  ## Generate a random 16-byte OCB2 key.
  result = newSeq[byte](ocb2KeySize)
  if randomBytes(result) != ocb2KeySize:
    raise newException(Ocb2Error, "random OCB2 key generation failed")

proc genNonce*(c: CryptOCB2): seq[byte] =
  ## Generate a random 16-byte OCB2 nonce.
  result = newSeq[byte](ocb2NonceSize)
  if randomBytes(result) != ocb2NonceSize:
    raise newException(Ocb2Error, "random OCB2 nonce generation failed")

proc setKey*(c: var CryptOCB2, key: openArray[byte]): bool =
  if key.len != ocb2KeySize:
    return false
  c.key = @key
  true

proc setNonce*(c: var CryptOCB2, nonce: openArray[byte]): bool =
  if nonce.len != ocb2NonceSize:
    return false
  c.nonce = @nonce
  true

proc reset*(c: var CryptOCB2) =
  ## Clear key and nonce state.
  c.key = @[]
  c.nonce = @[]

proc encrypt*(c: CryptOCB2, plaintext: openArray[byte],
              tagLen = ocb2BlockSize):
    tuple[ciphertext: seq[byte], tag: seq[byte]] =
  ## Encrypt `plaintext` and return ciphertext plus the first `tagLen` bytes
  ## of the OCB2 tag (`1..16`, default full 16; Mumble wire uses 3).
  requireReady(c)
  if tagLen < 1 or tagLen > ocb2BlockSize:
    raise newException(Ocb2Error, "OCB2 tag length must be 1..16")

  var aesCtx: rijndael128
  aesCtx.init(c.key)
  defer: aesCtx.clear()

  var delta = aesEncrypt(aesCtx, loadBlock(c.nonce, 0))
  var checksum: Block

  result.ciphertext = newSeq[byte](plaintext.len)
  var pos = 0
  var remaining = plaintext.len

  while remaining > ocb2BlockSize:
    let inBlock = loadBlock(plaintext, pos)
    var flipABit = false
    if remaining - ocb2BlockSize <= ocb2BlockSize:
      var sum = 0'u8
      for i in 0 ..< ocb2BlockSize - 1:
        sum = sum or inBlock[i]
      flipABit = sum == 0'u8

    delta = s2(delta)
    var tmp = xorBlock(delta, inBlock)
    if flipABit:
      tmp[0] = tmp[0] xor 1'u8
    tmp = aesEncrypt(aesCtx, tmp)
    storeBlock(result.ciphertext, pos, xorBlock(delta, tmp))
    checksum = xorBlock(checksum, inBlock)
    if flipABit:
      checksum[0] = checksum[0] xor 1'u8
    pos += ocb2BlockSize
    remaining -= ocb2BlockSize

  delta = s2(delta)
  let pad = aesEncrypt(aesCtx, xorBlock(lengthBlock(remaining), delta))
  var tailPlain = loadBlock(plaintext, pos, remaining)

  var checksumBlock = tailPlain
  for i in remaining ..< ocb2BlockSize:
    checksumBlock[i] = pad[i]
  checksum = xorBlock(checksum, checksumBlock)

  let cipherTail = xorBlock(tailPlain, pad)
  for i in 0 ..< remaining:
    result.ciphertext[pos + i] = cipherTail[i]

  let fullTag = aesEncrypt(aesCtx, xorBlock(s3(delta), checksum))
  result.tag = newSeq[byte](tagLen)
  for i in 0 ..< tagLen:
    result.tag[i] = fullTag[i]

proc tagMatches(expected: Block, tag: openArray[byte]): bool =
  ## Constant-time comparison of the leading `tag.len` tag bytes.
  if tag.len < 1 or tag.len > ocb2BlockSize:
    return false
  ncutil.equalMemFull(expected.toOpenArray(0, tag.len - 1), tag)

proc decrypt*(c: CryptOCB2, ciphertext: openArray[byte],
              tag: openArray[byte],
              allowUnauthenticated = false): seq[byte] =
  ## Decrypt `ciphertext` and verify `tag` (`1..16` bytes, constant-time).
  ##
  ## An empty tag is rejected unless `allowUnauthenticated` is explicitly true.
  ## Raises `Ocb2Error` on invalid state/lengths, section 9 delta collisions, or
  ## tag mismatch.
  requireReady(c)
  if tag.len == 0:
    if not allowUnauthenticated:
      raise newException(Ocb2Error, "OCB2 authentication tag required")
  elif tag.len > ocb2BlockSize:
    raise newException(Ocb2Error, "OCB2 tag length must be 1..16")

  var aesCtx: rijndael128
  aesCtx.init(c.key)
  defer: aesCtx.clear()

  var delta = aesEncrypt(aesCtx, loadBlock(c.nonce, 0))
  var checksum: Block

  result = newSeq[byte](ciphertext.len)
  var pos = 0
  var remaining = ciphertext.len

  while remaining > ocb2BlockSize:
    let inBlock = loadBlock(ciphertext, pos)
    delta = s2(delta)
    let tmp = aesDecrypt(aesCtx, xorBlock(delta, inBlock))
    let outBlock = xorBlock(delta, tmp)
    storeBlock(result, pos, outBlock)
    checksum = xorBlock(checksum, outBlock)
    pos += ocb2BlockSize
    remaining -= ocb2BlockSize

  delta = s2(delta)
  let pad = aesEncrypt(aesCtx, xorBlock(lengthBlock(remaining), delta))
  let inTail = loadBlock(ciphertext, pos, remaining)
  let plainPadded = xorBlock(inTail, pad)

  # Counter-cryptanalysis check from section 9 of eprint 2019/311.
  if plainPadded == delta:
    result.setLen(0)
    raise newException(Ocb2Error, "OCB2 forged final block rejected")

  for i in 0 ..< remaining:
    result[pos + i] = plainPadded[i]
  checksum = xorBlock(checksum, plainPadded)

  if tag.len == 0:
    return result

  let expectedTag = aesEncrypt(aesCtx, xorBlock(s3(delta), checksum))
  if not tagMatches(expectedTag, tag):
    result.setLen(0)
    raise newException(Ocb2Error, "OCB2 authentication failed")
