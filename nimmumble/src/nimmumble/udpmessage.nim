## Mumble UDP messages (proto3 `MumbleUDP.proto`) and the legacy plain ping.
##
## Written directly on `protowire`: proto3 omits zero values and `Audio` has a
## oneof, neither of which the proto2-shaped `protocodec` covers, and there are
## only two messages.

import std/options
import ./[pack, protowire, types]
export options

type
  UdpMessageType* = enum umAudio, umPing

  AudioDirection* = enum adUnknown, adClientToServer, adServerToClient

  AudioMsg* = object
    direction*: AudioDirection ## says what `target` is; set by `decode`
    target*: uint32            ## voice target (to server) or context (to client)
    senderSession*: uint32     ## 0 when unset (proto3 cannot tell)
    frameNumber*: uint64
    opusData*: seq[byte]
    positionalData*: seq[float32]
    volumeAdjustment*: float32
    isTerminator*: bool

  UdpPingMsg* = object
    timestamp*: uint64 ## opaque to the peer, which echoes it
    requestExtendedInformation*: bool
    version*: Option[Version]
    userCount*: uint32
    maxUserCount*: uint32
    maxBandwidthPerUser*: uint32

  UdpMessage* = AudioMsg | UdpPingMsg

func msgType*[T: UdpMessage](_: typedesc[T]): UdpMessageType =
  when T is AudioMsg: umAudio else: umPing

proc encode*(m: AudioMsg): seq[byte] =
  var w = initProtoWriter()
  case m.direction # a oneof member is written even when zero
  of adClientToServer: w.putVarint(1, m.target)
  of adServerToClient: w.putVarint(2, m.target)
  of adUnknown: discard
  if m.senderSession != 0: w.putVarint(3, m.senderSession)
  if m.frameNumber != 0: w.putVarint(4, m.frameNumber)
  if m.opusData.len > 0: w.putBytes(5, m.opusData)
  if m.positionalData.len > 0:
    var body: seq[byte]
    for v in m.positionalData:
      let bits = cast[uint32](v)
      for i in 0 ..< 4: body.add byte((bits shr (8 * i)) and 0xFF)
    w.putBytes(6, body)
  if cast[uint32](m.volumeAdjustment) != 0: w.putFloat(7, m.volumeAdjustment)
  if m.isTerminator: w.putBool(16, true)
  w.bytes

proc decode*(data: openArray[byte], msg: var AudioMsg): bool =
  ## False on malformed input, leaving `msg` untouched.
  var
    r = initProtoReader(data)
    m: AudioMsg
    field: uint32
    wt: WireType
  while r.next(field, wt):
    if (field == 1 or field == 2) and wt == wtVarint:
      m.direction = if field == 1: adClientToServer else: adServerToClient
      m.target = uint32(r.varint() and 0xFFFF_FFFF'u64)
    elif field == 3 and wt == wtVarint: m.senderSession = uint32(r.varint() and 0xFFFF_FFFF'u64)
    elif field == 4 and wt == wtVarint: m.frameNumber = r.varint()
    elif field == 5 and wt == wtLen: m.opusData = r.lenDelimited()
    elif field == 6 and wt == wtFixed32: m.positionalData.add r.float32Value()
    elif field == 6 and wt == wtLen:
      var p = initProtoReader(r.lenDelimited())
      while p.ok and p.remaining > 0: m.positionalData.add p.float32Value()
      if not p.ok: r.fail()
    elif field == 7 and wt == wtFixed32: m.volumeAdjustment = r.float32Value()
    elif field == 16 and wt == wtVarint: m.isTerminator = r.varint() != 0
    else: r.skip(wt)
  result = r.ok
  if result: msg = m

proc encode*(m: UdpPingMsg): seq[byte] =
  var w = initProtoWriter()
  if m.timestamp != 0: w.putVarint(1, m.timestamp)
  if m.requestExtendedInformation: w.putBool(2, true)
  if m.version.isSome and m.version.get.isValid: w.putVarint(3, m.version.get.blob64)
  if m.userCount != 0: w.putVarint(4, m.userCount)
  if m.maxUserCount != 0: w.putVarint(5, m.maxUserCount)
  if m.maxBandwidthPerUser != 0: w.putVarint(6, m.maxBandwidthPerUser)
  w.bytes

proc decode*(data: openArray[byte], msg: var UdpPingMsg): bool =
  ## False on malformed input, leaving `msg` untouched.
  var
    r = initProtoReader(data)
    m: UdpPingMsg
    field: uint32
    wt: WireType
  while r.next(field, wt):
    if field >= 1 and field <= 6 and wt == wtVarint:
      let v = r.varint()
      let low = uint32(v and 0xFFFF_FFFF'u64)
      case field
      of 1: m.timestamp = v
      of 2: m.requestExtendedInformation = v != 0
      of 3: m.version = if v == 0: none(Version) else: some(versionFromBlob64(v))
      of 4: m.userCount = low
      of 5: m.maxUserCount = low
      else: m.maxBandwidthPerUser = low
    else: r.skip(wt)
  result = r.ok
  if result: msg = m

proc toDatagram*[T: UdpMessage](m: T): seq[byte] =
  ## Type byte + payload.
  encodeUdp(uint8(ord(msgType(T))), encode(m))

# ---- legacy ping (clients before 1.5; server browser) -------------------------

type LegacyPing* = object
  ## Fixed big-endian layout. A request is 12 bytes (zero version + timestamp),
  ## a reply 24.
  version*: uint32 ## v1 blob; 0 in requests
  timestamp*: uint64
  sessions*, maxSessions*, maxBandwidth*: uint32

const
  legacyPingRequestLen* = 12
  legacyPingReplyLen* = 24

func be(data: openArray[byte], at, n: int): uint64 =
  for i in at ..< at + n: result = (result shl 8) or uint64(data[i])

func parseLegacyPing*(data: openArray[byte]): Option[LegacyPing] =
  ## A request or a reply, told apart by length.
  if data.len notin [legacyPingRequestLen, legacyPingReplyLen]: return
  var p = LegacyPing(version: uint32(data.be(0, 4)), timestamp: data.be(4, 8))
  if data.len == legacyPingReplyLen:
    p.sessions = uint32(data.be(12, 4))
    p.maxSessions = uint32(data.be(16, 4))
    p.maxBandwidth = uint32(data.be(20, 4))
  some(p)

func isLegacyPingRequest*(data: openArray[byte]): bool =
  ## Upstream `isPlainPing`: right length and a zero version.
  data.len in [legacyPingRequestLen, legacyPingReplyLen] and data.be(0, 4) == 0

func encodeReply*(p: LegacyPing): seq[byte] =
  for (v, n) in [(uint64(p.version), 4), (p.timestamp, 8), (uint64(p.sessions), 4),
                 (uint64(p.maxSessions), 4), (uint64(p.maxBandwidth), 4)]:
    for i in countdown(n - 1, 0): result.add byte((v shr (8 * i)) and 0xFF)

func encodeRequest*(p: LegacyPing): seq[byte] =
  LegacyPing(timestamp: p.timestamp).encodeReply[0 ..< legacyPingRequestLen]
