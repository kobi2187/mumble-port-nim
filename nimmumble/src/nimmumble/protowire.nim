## Minimal protobuf wire-format codec (proto2/proto3 compatible), the base for
## hand-written Mumble message types. Chosen over `protobuf_serialization`
## (see DECISIONS.md 2026-12-21): no dependencies, and every read of untrusted
## peer data is bounds-checked here in one place.
##
## Reader contract: failure is sticky (`ok` false, later reads return 0/empty);
## varints are at most 10 bytes; lengths are validated against the remaining
## bytes before slicing; groups, wire types 6/7 and field number 0 are rejected.

type
  WireType* = enum wtVarint = 0, wtFixed64 = 1, wtLen = 2, wtFixed32 = 5

  ProtoWriter* = object
    bytes*: seq[byte]

  ProtoReader* = object
    buf: seq[byte]
    pos: int
    failed: bool

func zigzag*(v: int64): uint64 = uint64((v shl 1) xor (v shr 63))
func unzigzag*(v: uint64): int64 = int64(v shr 1) xor -int64(v and 1)

# ---- writer -----------------------------------------------------------------

func initProtoWriter*(): ProtoWriter = ProtoWriter()

proc putRawVarint*(w: var ProtoWriter, v: uint64) =
  ## A bare varint without a tag (for packed lists).
  var x = v
  while x >= 0x80:
    w.bytes.add byte(x and 0x7F) or 0x80
    x = x shr 7
  w.bytes.add byte(x)

proc tag(w: var ProtoWriter, field: uint32, wt: WireType) =
  w.putRawVarint((uint64(field) shl 3) or uint64(ord(wt)))

proc putVarint*(w: var ProtoWriter, field: uint32, v: uint64) =
  w.tag(field, wtVarint); w.putRawVarint(v)

proc putBool*(w: var ProtoWriter, field: uint32, v: bool) =
  w.putVarint(field, uint64(ord(v)))

proc putFixed32*(w: var ProtoWriter, field: uint32, v: uint32) =
  w.tag(field, wtFixed32)
  for i in 0 ..< 4: w.bytes.add byte((v shr (8 * i)) and 0xFF)

proc putFixed64*(w: var ProtoWriter, field: uint32, v: uint64) =
  w.tag(field, wtFixed64)
  for i in 0 ..< 8: w.bytes.add byte((v shr (8 * i)) and 0xFF)

proc putBytes*(w: var ProtoWriter, field: uint32, data: openArray[byte]) =
  w.tag(field, wtLen); w.putRawVarint(uint64(data.len)); w.bytes.add data

proc putString*(w: var ProtoWriter, field: uint32, s: string) =
  w.putBytes(field, s.toOpenArrayByte(0, s.high))

# ---- reader -----------------------------------------------------------------

func initProtoReader*(data: openArray[byte]): ProtoReader = ProtoReader(buf: @data)
func ok*(r: ProtoReader): bool = not r.failed
func remaining*(r: ProtoReader): int = r.buf.len - r.pos

proc rawVarint(r: var ProtoReader): uint64 =
  if r.failed: return 0
  var shift = 0
  while shift < 70:
    if r.pos >= r.buf.len:
      r.failed = true; return 0
    let b = r.buf[r.pos]; inc r.pos
    if shift == 63 and b > 1: # would overflow 64 bits
      r.failed = true; return 0
    result = result or (uint64(b and 0x7F) shl shift)
    if (b and 0x80) == 0: return
    shift += 7
  r.failed = true; result = 0

proc next*(r: var ProtoReader, field: var uint32, wt: var WireType): bool =
  ## Advance to the next field; false at a clean end or on error (check `ok`).
  if r.failed or r.pos >= r.buf.len: return false
  let t = r.rawVarint()
  if r.failed: return false
  let w = t and 7
  let f = t shr 3
  if f == 0 or f > 0x1FFF_FFFF'u64 or w notin [0'u64, 1, 2, 5]:
    r.failed = true; return false
  field = uint32(f); wt = WireType(w)
  true

proc varint*(r: var ProtoReader): uint64 = r.rawVarint()

proc fixedN(r: var ProtoReader, n: int): uint64 =
  if r.failed or r.remaining < n:
    r.failed = true; return 0
  for i in 0 ..< n: result = result or (uint64(r.buf[r.pos + i]) shl (8 * i))
  r.pos += n

proc fixed32*(r: var ProtoReader): uint32 = uint32(r.fixedN(4))
proc fixed64*(r: var ProtoReader): uint64 = r.fixedN(8)

proc lenDelimited*(r: var ProtoReader): seq[byte] =
  let n = r.rawVarint()
  if r.failed: return @[]
  if n > uint64(r.remaining):
    r.failed = true; return @[]
  result = r.buf[r.pos ..< r.pos + int(n)]
  r.pos += int(n)

proc skip*(r: var ProtoReader, wt: WireType) =
  case wt
  of wtVarint: discard r.rawVarint()
  of wtFixed64: discard r.fixedN(8)
  of wtFixed32: discard r.fixedN(4)
  of wtLen: discard r.lenDelimited()

proc putFloat*(w: var ProtoWriter, field: uint32, v: float32) =
  w.putFixed32(field, cast[uint32](v))

proc float32Value*(r: var ProtoReader): float32 = cast[float32](r.fixed32())

proc fail*(r: var ProtoReader) = r.failed = true
  ## For callers that find a well-formed field with an invalid value.
