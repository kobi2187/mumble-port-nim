## Cryptographic hash wrapper (port of `libmumble`'s `Hash`).
##
## Backend: pure-Nim `nimcrypto` (SHA-1, SHA-2, SHA-3, BLAKE2,
## RIPEMD-160) plus Nim's official `checksums/md5` package. No OpenSSL dependency.
##
## Supported algorithm names are matched case-insensitively and ignore `-` and
## `_`, e.g. `"SHA512"`, `"sha-512"`, `"SHA3-512"`, `"BLAKE2b512"`,
## `"RIPEMD160"`, `"MD5"`. Unsupported names make `setType` return `false` and
## raise `HashError` from `newHash`/`digest`; upstream accepted any OpenSSL
## digest name (deviation).
##
## Unlike upstream, raw `EVP_MD_CTX*` handles are not exposed. Digest
## computations are one-shot or streaming through owned value objects.

import checksums/md5 as stdmd5
import std/strutils
import nimcrypto/hash as nchash
import nimcrypto/sha as ncsha
import nimcrypto/sha2 as ncsha2
import nimcrypto/keccak as nckeccak
import nimcrypto/blake2 as ncblake2
import nimcrypto/ripemd as ncripemd

import ./types

type
  HashError* = object of CatchableError
    ## Raised for unsupported digest names or invalid hash operations.

  HashKind* = enum
    ## Supported digest algorithms.
    hkNone
    hkMd5
    hkSha1
    hkSha224
    hkSha256
    hkSha384
    hkSha512
    hkSha512_224
    hkSha512_256
    hkSha3_224
    hkSha3_256
    hkSha3_384
    hkSha3_512
    hkBlake2b512
    hkBlake2b384
    hkBlake2s256
    hkBlake2s224
    hkRipemd160

  Hash* = object
    ## Owned hash context (upstream `mumble::Hash`).
    ##
    ## Default-initialized objects are unconfigured (`kind == hkNone`); call
    ## `setType` before `update`/`finish`.
    case kind: HashKind
    of hkNone:
      discard
    of hkMd5:
      md5ctx: stdmd5.MD5Context
    of hkSha1:
      sha1ctx: ncsha.sha1
    of hkSha224:
      sha224ctx: ncsha2.sha224
    of hkSha256:
      sha256ctx: ncsha2.sha256
    of hkSha384:
      sha384ctx: ncsha2.sha384
    of hkSha512:
      sha512ctx: ncsha2.sha512
    of hkSha512_224:
      sha512224ctx: ncsha2.sha512_224
    of hkSha512_256:
      sha512256ctx: ncsha2.sha512_256
    of hkSha3_224:
      sha3224ctx: nckeccak.sha3_224
    of hkSha3_256:
      sha3256ctx: nckeccak.sha3_256
    of hkSha3_384:
      sha3384ctx: nckeccak.sha3_384
    of hkSha3_512:
      sha3512ctx: nckeccak.sha3_512
    of hkBlake2b512:
      blake2b512ctx: ncblake2.blake2_512
    of hkBlake2b384:
      blake2b384ctx: ncblake2.blake2_384
    of hkBlake2s256:
      blake2s256ctx: ncblake2.blake2_256
    of hkBlake2s224:
      blake2s224ctx: ncblake2.blake2_224
    of hkRipemd160:
      ripemd160ctx: ncripemd.ripemd160

func normalizeName(name: string): string =
  ## Upper-case `name` and drop separators `-`, `_` and spaces.
  result = newStringOfCap(name.len)
  for ch in name:
    if ch in {'-', '_', ' '}:
      continue
    result.add(toUpperAscii(ch))

proc lookupKind(name: string, kind: var HashKind,
                canonical: var string): bool =
  ## Resolve an algorithm name to a `HashKind` and canonical output name.
  let norm = normalizeName(name)
  case norm
  of "MD5":
    kind = hkMd5
    canonical = "MD5"
  of "SHA1":
    kind = hkSha1
    canonical = "SHA1"
  of "SHA224":
    kind = hkSha224
    canonical = "SHA224"
  of "SHA256":
    kind = hkSha256
    canonical = "SHA256"
  of "SHA384":
    kind = hkSha384
    canonical = "SHA384"
  of "SHA512":
    kind = hkSha512
    canonical = "SHA512"
  of "SHA512224":
    kind = hkSha512_224
    canonical = "SHA512-224"
  of "SHA512256":
    kind = hkSha512_256
    canonical = "SHA512-256"
  of "SHA3224":
    kind = hkSha3_224
    canonical = "SHA3-224"
  of "SHA3256":
    kind = hkSha3_256
    canonical = "SHA3-256"
  of "SHA3384":
    kind = hkSha3_384
    canonical = "SHA3-384"
  of "SHA3512":
    kind = hkSha3_512
    canonical = "SHA3-512"
  of "BLAKE2B512":
    kind = hkBlake2b512
    canonical = "BLAKE2b512"
  of "BLAKE2B384":
    kind = hkBlake2b384
    canonical = "BLAKE2b384"
  of "BLAKE2S256":
    kind = hkBlake2s256
    canonical = "BLAKE2s256"
  of "BLAKE2S224":
    kind = hkBlake2s224
    canonical = "BLAKE2s224"
  of "RIPEMD160", "RMD160":
    kind = hkRipemd160
    canonical = "RIPEMD160"
  else:
    return false
  true

proc initContext(h: var Hash) =
  ## Initialize the context branch selected by `h.kind`.
  case h.kind
  of hkNone:
    discard
  of hkMd5:
    stdmd5.md5Init(h.md5ctx)
  of hkSha1:
    h.sha1ctx.init()
  of hkSha224:
    h.sha224ctx.init()
  of hkSha256:
    h.sha256ctx.init()
  of hkSha384:
    h.sha384ctx.init()
  of hkSha512:
    h.sha512ctx.init()
  of hkSha512_224:
    h.sha512224ctx.init()
  of hkSha512_256:
    h.sha512256ctx.init()
  of hkSha3_224:
    h.sha3224ctx.init()
  of hkSha3_256:
    h.sha3256ctx.init()
  of hkSha3_384:
    h.sha3384ctx.init()
  of hkSha3_512:
    h.sha3512ctx.init()
  of hkBlake2b512:
    h.blake2b512ctx.init()
  of hkBlake2b384:
    h.blake2b384ctx.init()
  of hkBlake2s256:
    h.blake2s256ctx.init()
  of hkBlake2s224:
    h.blake2s224ctx.init()
  of hkRipemd160:
    h.ripemd160ctx.init()

proc setType*(h: var Hash, name: string): bool =
  ## Select the digest algorithm by `name`.
  ##
  ## An empty name resets `h` to the unconfigured (null) state and returns
  ## `true`, matching upstream. Unknown names return `false` and leave `h`
  ## unchanged.
  if name.len == 0:
    h = Hash(kind: hkNone)
    return true
  var kind: HashKind
  var canonical: string
  if not lookupKind(name, kind, canonical):
    return false
  var fresh = Hash(kind: kind)
  fresh.initContext()
  h = fresh
  true

proc newHash*(name: string): Hash =
  ## Create a hash configured for `name`.
  ##
  ## Raises `HashError` when `name` is not a supported algorithm.
  if not result.setType(name):
    raise newException(HashError, "unsupported hash algorithm: " & name)

proc valid*(h: Hash): bool =
  ## Return `true` when a digest algorithm is configured.
  h.kind != hkNone

func hashType*(h: Hash): string =
  ## Return the canonical algorithm name, or `""` when unconfigured.
  case h.kind
  of hkNone: ""
  of hkMd5: "MD5"
  of hkSha1: "SHA1"
  of hkSha224: "SHA224"
  of hkSha256: "SHA256"
  of hkSha384: "SHA384"
  of hkSha512: "SHA512"
  of hkSha512_224: "SHA512-224"
  of hkSha512_256: "SHA512-256"
  of hkSha3_224: "SHA3-224"
  of hkSha3_256: "SHA3-256"
  of hkSha3_384: "SHA3-384"
  of hkSha3_512: "SHA3-512"
  of hkBlake2b512: "BLAKE2b512"
  of hkBlake2b384: "BLAKE2b384"
  of hkBlake2s256: "BLAKE2s256"
  of hkBlake2s224: "BLAKE2s224"
  of hkRipemd160: "RIPEMD160"

func digestSize*(h: Hash): int =
  ## Digest size in bytes (`0` when unconfigured).
  case h.kind
  of hkNone: 0
  of hkMd5: 16
  of hkSha1: 20
  of hkSha224, hkSha512_224, hkSha3_224, hkBlake2s224: 28
  of hkSha256, hkSha512_256, hkSha3_256, hkBlake2s256: 32
  of hkSha384, hkSha3_384, hkBlake2b384: 48
  of hkSha512, hkSha3_512, hkBlake2b512: 64
  of hkRipemd160: 20

func blockSize*(h: Hash): int =
  ## Internal block size in bytes (`0` when unconfigured), matching OpenSSL's
  ## `EVP_MD_block_size` values for the supported digests.
  case h.kind
  of hkNone: 0
  of hkMd5, hkSha1, hkSha224, hkSha256, hkBlake2s224, hkBlake2s256,
     hkRipemd160: 64
  of hkSha384, hkSha512, hkSha512_224, hkSha512_256, hkBlake2b384,
     hkBlake2b512: 128
  of hkSha3_224: 144
  of hkSha3_256: 136
  of hkSha3_384: 104
  of hkSha3_512: 72

proc reset*(h: var Hash): bool =
  ## Reinitialize the digest state, keeping the selected algorithm.
  ##
  ## Returns `false` when no algorithm is configured.
  if h.kind == hkNone:
    return false
  h.initContext()
  true

proc update*(h: var Hash, data: openArray[byte]) =
  ## Feed `data` into the streaming digest.
  ##
  ## Raises `HashError` when no algorithm is configured.
  case h.kind
  of hkNone:
    raise newException(HashError, "hash algorithm not configured")
  of hkMd5:
    stdmd5.md5Update(h.md5ctx, data)
  of hkSha1:
    h.sha1ctx.update(data)
  of hkSha224:
    h.sha224ctx.update(data)
  of hkSha256:
    h.sha256ctx.update(data)
  of hkSha384:
    h.sha384ctx.update(data)
  of hkSha512:
    h.sha512ctx.update(data)
  of hkSha512_224:
    h.sha512224ctx.update(data)
  of hkSha512_256:
    h.sha512256ctx.update(data)
  of hkSha3_224:
    h.sha3224ctx.update(data)
  of hkSha3_256:
    h.sha3256ctx.update(data)
  of hkSha3_384:
    h.sha3384ctx.update(data)
  of hkSha3_512:
    h.sha3512ctx.update(data)
  of hkBlake2b512:
    h.blake2b512ctx.update(data)
  of hkBlake2b384:
    h.blake2b384ctx.update(data)
  of hkBlake2s256:
    h.blake2s256ctx.update(data)
  of hkBlake2s224:
    h.blake2s224ctx.update(data)
  of hkRipemd160:
    h.ripemd160ctx.update(data)

proc update*(h: var Hash, data: string) =
  ## Feed the raw bytes of `data` into the streaming digest.
  update(h, toBytes(data))

template finishWith(ctx: untyped): seq[byte] =
  block:
    let digest = ctx.finish()
    var bytes = newSeq[byte](digest.data.len)
    for i in 0 ..< digest.data.len:
      bytes[i] = digest.data[i]
    bytes

proc finish*(h: var Hash): seq[byte] =
  ## Finish the current digest and return its bytes.
  ##
  ## The context is reinitialized afterwards so it can be reused. Raises
  ## `HashError` when no algorithm is configured.
  case h.kind
  of hkNone:
    raise newException(HashError, "hash algorithm not configured")
  of hkMd5:
    var digest: stdmd5.MD5Digest
    stdmd5.md5Final(h.md5ctx, digest)
    result = newSeq[byte](digest.len)
    for i in 0 ..< digest.len:
      result[i] = digest[i]
  of hkSha1:
    result = finishWith(h.sha1ctx)
  of hkSha224:
    result = finishWith(h.sha224ctx)
  of hkSha256:
    result = finishWith(h.sha256ctx)
  of hkSha384:
    result = finishWith(h.sha384ctx)
  of hkSha512:
    result = finishWith(h.sha512ctx)
  of hkSha512_224:
    result = finishWith(h.sha512224ctx)
  of hkSha512_256:
    result = finishWith(h.sha512256ctx)
  of hkSha3_224:
    result = finishWith(h.sha3224ctx)
  of hkSha3_256:
    result = finishWith(h.sha3256ctx)
  of hkSha3_384:
    result = finishWith(h.sha3384ctx)
  of hkSha3_512:
    result = finishWith(h.sha3512ctx)
  of hkBlake2b512:
    result = finishWith(h.blake2b512ctx)
  of hkBlake2b384:
    result = finishWith(h.blake2b384ctx)
  of hkBlake2s256:
    result = finishWith(h.blake2s256ctx)
  of hkBlake2s224:
    result = finishWith(h.blake2s224ctx)
  of hkRipemd160:
    result = finishWith(h.ripemd160ctx)
  h.initContext()

proc digest*(h: var Hash, data: openArray[byte]): seq[byte] =
  ## Compute the digest of `data` in one shot and reset `h`.
  ##
  ## Raises `HashError` when no algorithm is configured.
  if h.kind == hkNone:
    raise newException(HashError, "hash algorithm not configured")
  h.initContext()
  h.update(data)
  result = h.finish()

proc digest*(h: var Hash, data: string): seq[byte] =
  ## Compute the digest of the raw bytes of `data`.
  digest(h, toBytes(data))

proc digest*(name: string, data: openArray[byte]): seq[byte] =
  ## Compute a one-shot digest using algorithm `name`.
  ##
  ## Raises `HashError` for unsupported names.
  var h = newHash(name)
  h.digest(data)

proc digest*(name: string, data: string): seq[byte] =
  ## Compute a one-shot digest of the raw bytes of `data`.
  digest(name, toBytes(data))
