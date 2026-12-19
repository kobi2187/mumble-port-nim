## Core value types and helpers shared across `nimmumble`.
##
## These mirror `include/mumble/Types.hpp` from `libmumble` while using
## idiomatic Nim types (`seq[byte]`, `openArray[byte]`, value objects).

type
  Buf* = seq[byte]
    ## Owned byte buffer (upstream `Buf`).

  Code* = enum
    ## Status codes, matching the numeric values of `mumble::Code`.
    Ssl = -12
    Refuse = -11
    Reach = -10
    Listen = -9
    Open = -8
    Unsupport = -7
    Invalid = -6
    Init = -5
    Timeout = -4
    Memory = -3
    Failure = -2
    Unknown = -1
    Success = 0
    Cancel = 1
    Retry = 2
    Busy = 3
    Disconnect = 4

  Version* = object
    ## 16-bit version tuple (upstream `mumble::Version`).
    major*: uint16
    minor*: uint16
    patch*: uint16
    extra*: uint16

const
  versionMaskMajor64* = 0xFFFF'u64 shl 48
  versionMaskMinor64* = 0xFFFF'u64 shl 32
  versionMaskPatch64* = 0xFFFF'u64 shl 16
  versionMaskExtra64* = 0xFFFF'u64
  versionMaskMajor32* = 0xFFFF'u32 shl 16
  versionMaskMinor32* = 0xFF'u32 shl 8
  versionMaskPatch32* = 0xFF'u32

func initVersion*(major = 0'u16, minor = 0'u16, patch = 0'u16,
                  extra = 0'u16): Version =
  ## Construct a `Version` from its components.
  Version(major: major, minor: minor, patch: patch, extra: extra)

func text*(code: Code): string =
  ## Return the canonical name of `code` (upstream `mumble::text()`).
  $code

func versionFromBlob64*(blob: uint64): Version =
  ## Decode a 64-bit packed version blob.
  Version(
    major: uint16((blob and versionMaskMajor64) shr 48),
    minor: uint16((blob and versionMaskMinor64) shr 32),
    patch: uint16((blob and versionMaskPatch64) shr 16),
    extra: uint16(blob and versionMaskExtra64)
  )

func versionFromBlob32*(blob: uint32): Version =
  ## Decode a 32-bit packed version blob (`extra` is zero).
  Version(
    major: uint16((blob and versionMaskMajor32) shr 16),
    minor: uint16((blob and versionMaskMinor32) shr 8),
    patch: uint16(blob and versionMaskPatch32),
    extra: 0'u16
  )

func blob64*(version: Version): uint64 =
  ## Encode the version tuple into a 64-bit blob.
  (uint64(version.major) shl 48) or
    (uint64(version.minor) shl 32) or
    (uint64(version.patch) shl 16) or
    uint64(version.extra)

func blob32*(version: Version): uint32 =
  ## Encode the version tuple into a 32-bit blob.
  ##
  ## `minor` and `patch` saturate to `uint8.high`, matching upstream.
  let major = min(uint32(version.major), uint32(uint16.high))
  let minor = min(uint32(version.minor), uint32(uint8.high))
  let patch = min(uint32(version.patch), uint32(uint8.high))
  (major shl 16) or (minor shl 8) or patch

func isValid*(version: Version): bool =
  ## Return `true` when at least one component is non-zero.
  (version.major or version.minor or version.patch or version.extra) != 0

func toBytes*(s: string): seq[byte] =
  ## Copy the raw bytes of `s` into a new byte sequence.
  ##
  ## Embedded NUL bytes are preserved; no encoding conversion is performed.
  result = newSeq[byte](s.len)
  for i in 0 ..< s.len:
    result[i] = byte(ord(s[i]))

proc toBuf*(buf: var seq[byte], s: string) =
  ## Resize `buf` and copy the raw bytes of `s` into it (upstream `toBuf`).
  buf.setLen(s.len)
  for i in 0 ..< s.len:
    buf[i] = byte(ord(s[i]))

func asString*(data: openArray[byte]): string =
  ## Copy the raw bytes of `data` into a string (inverse of `toBytes`).
  result = newString(data.len)
  for i in 0 ..< data.len:
    result[i] = char(data[i])
