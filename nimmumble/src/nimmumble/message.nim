## Mumble TCP message types (port of `include/mumble/Message.hpp` and the
## conversions in `src/Pack.cpp`), hand-written on top of `protowire`.
## Field numbers come from `MumbleTCP.proto`.
##
## Each message has `msgType`, `encode` and `decode`; `pack.encodeTcp` adds the
## frame header. `decode` returns false on malformed input and then leaves its
## output untouched. As in protobuf, unknown fields (including known numbers
## with an unexpected wire type) are skipped and the last duplicate wins.
##
## Strings are raw peer bytes: UTF-8 is not enforced, as upstream.
##
## Ported so far: Version, Authenticate.

import ./[protowire, types]

type
  TcpMessageType* = enum
    ## Wire ids (upstream `tcp::Message::Type`).
    tmVersion, tmUdpTunnel, tmAuthenticate, tmPing, tmReject, tmServerSync,
    tmChannelRemove, tmChannelState, tmUserRemove, tmUserState, tmBanList,
    tmTextMessage, tmPermissionDenied, tmAcl, tmQueryUsers, tmCryptSetup,
    tmContextActionModify, tmContextAction, tmUserList, tmVoiceTarget,
    tmPermissionQuery, tmCodecVersion, tmUserStats, tmRequestBlob,
    tmServerConfig, tmSuggestConfig, tmPluginDataTransmission

  VersionMsg* = object
    version*: Version
    release*, os*, osVersion*: string

  AuthenticateMsg* = object
    username*, password*: string
    tokens*: seq[string]
    celtVersions*: seq[int32]
    opus*: bool

proc str(r: var ProtoReader): string = asString(r.lenDelimited())

func toInt32(v: uint64): int32 = cast[int32](uint32(v and 0xFFFF_FFFF'u64))
  ## protobuf keeps the low 32 bits of an oversized varint.

# ---- Version ----------------------------------------------------------------

func msgType*(_: VersionMsg): TcpMessageType = tmVersion

proc encode*(m: VersionMsg): seq[byte] =
  ## Writes both version formats: legacy v1 (minor/patch saturate at 255) and v2.
  var w = initProtoWriter()
  w.putVarint(1, m.version.blob32)
  w.putString(2, m.release)
  w.putString(3, m.os)
  w.putString(4, m.osVersion)
  w.putVarint(5, m.version.blob64)
  w.bytes

proc decode*(data: openArray[byte], msg: var VersionMsg): bool =
  ## `version_v2` is preferred over `version_v1` whenever it is present.
  var
    r = initProtoReader(data)
    m: VersionMsg
    hasV2 = false
    field: uint32
    wt: WireType
  while r.next(field, wt):
    if field == 1 and wt == wtVarint:
      let v1 = uint32(r.varint() and 0xFFFF_FFFF'u64)
      if not hasV2: m.version = versionFromBlob32(v1)
    elif field == 2 and wt == wtLen: m.release = r.str()
    elif field == 3 and wt == wtLen: m.os = r.str()
    elif field == 4 and wt == wtLen: m.osVersion = r.str()
    elif field == 5 and wt == wtVarint:
      m.version = versionFromBlob64(r.varint())
      hasV2 = true
    else: r.skip(wt)
  result = r.ok
  if result: msg = m

# ---- Authenticate -----------------------------------------------------------

func msgType*(_: AuthenticateMsg): TcpMessageType = tmAuthenticate

func `$`*(m: AuthenticateMsg): string =
  ## Omits the password and tokens so that logging a message cannot leak them.
  "AuthenticateMsg(username: " & m.username.repr & ", tokens: " & $m.tokens.len &
    ", celtVersions: " & $m.celtVersions & ", opus: " & $m.opus & ")"

proc encode*(m: AuthenticateMsg): seq[byte] =
  var w = initProtoWriter()
  w.putString(1, m.username)
  w.putString(2, m.password)
  for t in m.tokens: w.putString(3, t)
  for v in m.celtVersions: w.putVarint(4, cast[uint64](int64(v)))
  w.putBool(5, m.opus)
  w.bytes

proc decode*(data: openArray[byte], msg: var AuthenticateMsg): bool =
  var
    r = initProtoReader(data)
    m: AuthenticateMsg
    field: uint32
    wt: WireType
  while r.next(field, wt):
    if field == 1 and wt == wtLen: m.username = r.str()
    elif field == 2 and wt == wtLen: m.password = r.str()
    elif field == 3 and wt == wtLen: m.tokens.add r.str()
    elif field == 4 and wt == wtVarint: m.celtVersions.add toInt32(r.varint())
    elif field == 4 and wt == wtLen: # packed encoding, also valid for parsers
      var p = initProtoReader(r.lenDelimited())
      while p.ok and p.remaining > 0: m.celtVersions.add toInt32(p.varint())
      if not p.ok: return false
    elif field == 5 and wt == wtVarint: m.opus = r.varint() != 0
    else: r.skip(wt)
  result = r.ok
  if result: msg = m
