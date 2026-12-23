## Wire framing for Mumble's two transports (port of `mumble::Pack`).
##
## - TCP: 6-byte header, big-endian `u16 type` + `u32 payload length`, then the
##   payload. `TcpFramer` turns an arbitrary byte stream into whole frames.
## - UDP: 1-byte `type` then the payload; one datagram is one frame.
##
## The payload encoding (protobuf, `PacketDataStream`, ...) is deliberately not
## this module's business: it moves opaque bytes. That keeps framing testable
## without any message definitions and independent of how messages are typed.
##
## Hardening over upstream (which `reinterpret_cast`ed the header and read the
## payload into a buffer sized by the peer's header):
## - bytewise big-endian (no unaligned/aliasing access, host-order independent);
## - the length is checked the moment the 6 header bytes arrive, before any
##   payload is awaited or buffered, against `maxPayload` (default 65535, the
##   limit upstream's `Connection::process` enforces);
## - a violation is sticky and the buffer is released, so a hostile peer
##   cannot keep the connection holding memory;
## - a frame over `maxPayload` but within Mumble's 8 MiB is not an error: it is
##   reported at once (`oversize`) and its bytes are dropped as they arrive. One
##   user's large image message then costs a client that message, not the
##   connection (upstream disconnected).

const
  tcpHeaderLen* = 6
  maxTcpPayload* = 65535
    ## Default payload cap; matches upstream `Connection::process`. Real
    ## Mumble servers may send larger messages (up to 8 MiB); raise it with
    ## `initTcpFramer(maxPayload = ...)` to receive such messages.
  maxTcpSkip* = 8 * 1024 * 1024
    ## Larger frames end the stream; Mumble itself sends nothing bigger.

type
  PackError* = object of CatchableError

  TcpFrame* = object
    msgType*: uint16
    payload*: seq[byte]
    oversize*: int ## > 0: the payload had this many bytes and was dropped

  TcpFramer* = object
    buf: seq[byte]
    start: int ## read offset into `buf` (compacted lazily)
    maxPayload: int
    skipLeft: int ## bytes of an oversize payload still to drop
    failed: bool

func encodeTcp*(msgType: uint16, payload: openArray[byte],
                maxPayload = maxTcpPayload): seq[byte] =
  ## Header + payload. Raises `PackError` when the payload exceeds the cap
  ## (a programming error on the sending side, not peer input).
  if payload.len > maxPayload:
    raise newException(PackError, "TCP payload of " & $payload.len &
      " bytes exceeds the limit of " & $maxPayload)
  let n = uint32(payload.len)
  result = newSeqOfCap[byte](tcpHeaderLen + payload.len)
  result.add byte(msgType shr 8)
  result.add byte(msgType and 0xFF)
  for shift in [24, 16, 8, 0]: result.add byte((n shr shift) and 0xFF)
  result.add payload

func initTcpFramer*(maxPayload = maxTcpPayload): TcpFramer =
  TcpFramer(maxPayload: maxPayload)

func skipping*(f: TcpFramer): bool = f.skipLeft > 0
  ## Still dropping an oversize payload.

func ok*(f: TcpFramer): bool = not f.failed
  ## False once the peer violated the framing (oversize length).

func buffered*(f: TcpFramer): int = f.buf.len - f.start
  ## Bytes held that do not yet form a whole frame.

proc feed*(f: var TcpFramer, data: openArray[byte]) =
  ## Append received bytes. After a violation, input is discarded, and so are
  ## the bytes of an oversize payload.
  if f.failed: return
  let drop = min(f.skipLeft, data.len)
  f.skipLeft -= drop
  f.buf.add data.toOpenArray(drop, data.high)

func headerLen(f: TcpFramer): uint32 =
  for i in 2 ..< tcpHeaderLen:
    result = (result shl 8) or uint32(f.buf[f.start + i])

proc next*(f: var TcpFramer, frame: var TcpFrame): bool =
  ## Pops one whole frame into `frame`; false when more bytes are needed or
  ## the stream is invalid (check `ok`).
  if f.failed or f.buffered < tcpHeaderLen: return false
  let size = f.headerLen
  if uint64(size) > uint64(maxTcpSkip):
    f.failed = true
    f.buf = @[] # release whatever the peer made us hold
    f.start = 0
    return false
  frame.msgType = (uint16(f.buf[f.start]) shl 8) or uint16(f.buf[f.start + 1])
  if int(size) > f.maxPayload:
    frame.payload = @[]
    frame.oversize = int(size)
    let have = min(f.buffered - tcpHeaderLen, int(size))
    f.start += tcpHeaderLen + have
    f.skipLeft = int(size) - have # the rest is dropped by `feed`
  else:
    if f.buffered < tcpHeaderLen + int(size): return false
    let p = f.start + tcpHeaderLen
    frame.payload = f.buf[p ..< p + int(size)]
    frame.oversize = 0
    f.start = p + int(size)
  if f.start == f.buf.len: # drained: reset instead of growing forever
    f.buf.setLen(0)
    f.start = 0
  elif f.start > 4096 and f.start * 2 > f.buf.len: # compact amortised O(1)
    f.buf = f.buf[f.start .. ^1]
    f.start = 0
  true

func encodeUdp*(msgType: uint8, payload: openArray[byte]): seq[byte] =
  result = newSeqOfCap[byte](1 + payload.len)
  result.add msgType
  result.add payload

func decodeUdp*(datagram: openArray[byte], msgType: var uint8,
                payload: var seq[byte]): bool =
  ## False for an empty datagram (no type byte).
  if datagram.len < 1: return false
  msgType = datagram[0]
  payload = @datagram[1 .. ^1]
  true
