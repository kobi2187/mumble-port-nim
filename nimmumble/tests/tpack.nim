## Framing: TCP (u16 type + u32 length, big-endian) and UDP (u8 type).
import std/[assertions, sequtils]

import nimmumble/pack

proc payload(n: int, fill: byte = 7): seq[byte] = newSeqWith(n, fill)

block tcp_encoding_wire_format:
  doAssert encodeTcp(1, @[0xAA'u8, 0xBB]) == @[0x00'u8, 0x01, 0, 0, 0, 2, 0xAA, 0xBB]
  doAssert encodeTcp(0x1234, @[]) == @[0x12'u8, 0x34, 0, 0, 0, 0]
  doAssert encodeTcp(0xFFFF, payload(300))[0 ..< 6] == @[0xFF'u8, 0xFF, 0, 0, 0x01, 0x2C]

block tcp_rejects_oversize_on_encode:
  doAssertRaises(PackError): discard encodeTcp(1, payload(maxTcpPayload + 1))
  doAssert encodeTcp(1, payload(maxTcpPayload)).len == tcpHeaderLen + maxTcpPayload

block framer_whole_frames:
  var f = initTcpFramer()
  f.feed(encodeTcp(5, @[1'u8, 2, 3]) & encodeTcp(6, @[]) & encodeTcp(7, @[9'u8]))
  var fr: TcpFrame
  doAssert f.next(fr) and fr.msgType == 5 and fr.payload == @[1'u8, 2, 3]
  doAssert f.next(fr) and fr.msgType == 6 and fr.payload.len == 0 # empty is valid
  doAssert f.next(fr) and fr.msgType == 7 and fr.payload == @[9'u8]
  doAssert not f.next(fr)
  doAssert f.ok and f.buffered == 0

block framer_arbitrary_chunking: # every split point, and byte-at-a-time
  let a = encodeTcp(1, payload(40, 1))
  let b = encodeTcp(2, payload(0))
  let c = encodeTcp(3, payload(5, 3))
  let stream = a & b & c
  for cut in 0 .. stream.len:
    var f = initTcpFramer()
    var got: seq[uint16]
    var fr: TcpFrame
    f.feed(stream[0 ..< cut])
    while f.next(fr): got.add fr.msgType
    f.feed(stream[cut .. ^1])
    while f.next(fr): got.add fr.msgType
    doAssert got == @[1'u16, 2, 3], "cut " & $cut
    doAssert f.ok and f.buffered == 0
  var f = initTcpFramer()
  var got: seq[uint16]
  var fr: TcpFrame
  for byt in stream:
    f.feed([byt])
    while f.next(fr): got.add fr.msgType
  doAssert got == @[1'u16, 2, 3]

block framer_rejects_oversize_before_buffering_payload:
  # A header claiming 4 GiB must fail as soon as the 6 header bytes arrive;
  # waiting for (or allocating) the payload would be a trivial DoS.
  var f = initTcpFramer()
  f.feed(@[0x00'u8, 0x01, 0xFF, 0xFF, 0xFF, 0xFF])
  var fr: TcpFrame
  doAssert not f.next(fr)
  doAssert not f.ok
  f.feed(encodeTcp(1, @[1'u8])) # sticky: nothing resumes after a violation
  doAssert not f.next(fr)
  doAssert f.buffered == 0 # and it stops retaining data

block framer_limit_is_configurable:
  var f = initTcpFramer(maxPayload = 10)
  f.feed(encodeTcp(1, payload(10)))
  var fr: TcpFrame
  doAssert f.next(fr) and fr.payload.len == 10
  f.feed(encodeTcp(2, payload(11), maxPayload = 11))
  doAssert f.next(fr) and fr.oversize == 11 and fr.msgType == 2 and fr.payload.len == 0
  doAssert f.ok

block framer_streams_past_oversize_frames:
  # Larger than the limit but within Mumble's 8 MiB: the bytes are dropped as
  # they arrive, never held, and the stream goes on.
  const big = 200_000
  var f = initTcpFramer() # 65535
  var stream = encodeTcp(7, payload(big), maxPayload = big)
  stream.add encodeTcp(3, @[9'u8])
  var fr: TcpFrame
  var seen: seq[(uint16, int, int)]
  var most = 0
  var i = 0
  while i < stream.len: # 1000-byte chunks
    f.feed(stream.toOpenArray(i, min(i + 999, stream.high)))
    i += 1000
    most = max(most, f.buffered)
    while f.next(fr): seen.add (fr.msgType, fr.oversize, fr.payload.len)
  doAssert seen == @[(7'u16, big, 0), (3'u16, 0, 1)], $seen
  doAssert most <= 1006 and f.ok and f.buffered == 0 # never held the big payload

block framer_fails_beyond_protocol_maximum:
  var f = initTcpFramer()
  f.feed(@[0x00'u8, 0x01, 0x00, 0x80, 0x00, 0x01]) # 8 MiB + 1
  var fr: TcpFrame
  doAssert not f.next(fr) and not f.ok
  f.feed(@[0x00'u8, 0x01, 0x00, 0x80, 0x00, 0x00]) # exactly 8 MiB would be skipped
  var g = initTcpFramer()
  g.feed(@[0x00'u8, 0x01, 0x00, 0x80, 0x00, 0x00])
  doAssert g.next(fr) and fr.oversize == maxTcpSkip and g.ok

block framer_default_matches_upstream_limit:
  doAssert maxTcpPayload == 65535 # upstream Connection::process rejects larger

block udp_framing:
  doAssert encodeUdp(1, @[5'u8, 6]) == @[1'u8, 5, 6]
  var t: uint8
  var p: seq[byte]
  doAssert decodeUdp(@[2'u8, 9, 9, 9], t, p)
  doAssert t == 2 and p == @[9'u8, 9, 9]
  doAssert decodeUdp(@[3'u8], t, p) and t == 3 and p.len == 0
  doAssert not decodeUdp(@[], t, p) # a datagram needs at least its type byte

block framer_long_stream_exercises_compaction:
  var f = initTcpFramer()
  var fr: TcpFrame
  var total = 0
  for round in 0 ..< 50:
    var chunk: seq[byte]
    for i in 0 ..< 200:
      chunk.add encodeTcp(uint16(i), payload(25, byte(i)))
    f.feed(chunk[0 ..< chunk.len div 2]) # frames straddle chunk boundaries
    var n = 0
    while f.next(fr):
      doAssert fr.payload.len == 25 and fr.payload[0] == byte(fr.msgType)
      inc n
    f.feed(chunk[chunk.len div 2 .. ^1])
    while f.next(fr):
      doAssert fr.payload.len == 25 and fr.payload[0] == byte(fr.msgType)
      inc n
    doAssert n == 200
    total += n
  doAssert total == 10_000 and f.ok and f.buffered == 0
