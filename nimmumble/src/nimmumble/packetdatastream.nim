## Mumble `PacketDataStream` (port of `include/mumble/PacketDataStream.hpp`):
## a bounded cursor over a byte buffer with Mumble's variable-length integers.
##
## Wire format (unchanged from upstream):
## - integers: 1..9 byte varint; prefix `0xxxxxxx` 7 bits, `10xxxxxx` 14,
##   `110xxxxx` 21, `1110xxxx` 28, `F0` + 4 bytes, `F4` + 8 bytes (big-endian),
##   `F8` + varint = bitwise-not of that varint, `FC|n` = bitwise-not of n
##   (-1..-4). Signed values travel sign-extended as 64-bit.
## - bool: varint 0/1. float64: its bit pattern as a varint. float32: 4 raw
##   little-endian bytes. bytes/string: varint length + payload.
##
## Hardening over upstream (this type parses untrusted network input):
## - `F8` decoding is iterative and refuses a second negation prefix; upstream
##   recursed once per `F8` byte, so `F8 F8 F8 ...` overflowed the stack;
## - the byte order of multi-byte varints is explicit; upstream wrote
##   `next() << 24 | next() << 16 | ...`, whose evaluation order C++ leaves
##   unspecified;
## - length prefixes are compared as 64-bit values (upstream truncated to
##   32 bits first, so length 2^32+3 read as 3) and a bad length yields an
##   empty result instead of a truncated payload;
## - after any failure every read returns zero/empty and `ok` stays false.
##
## Failure is sticky (`ok`), as upstream's `operator bool`, so a whole
## message can be read and checked once at the end.

type
  PacketDataStream* = object
    buf: seq[byte] ## readable/writable extent (`truncate` shrinks it)
    pos: int
    failed: bool
    over: uint32 ## bytes that did not fit while writing

proc initWriter*(capacity: int): PacketDataStream =
  ## Fixed-size write buffer: writes beyond it fail instead of growing.
  PacketDataStream(buf: newSeq[byte](max(capacity, 0)))

proc initReader*(data: openArray[byte]): PacketDataStream =
  PacketDataStream(buf: @data)

func ok*(s: PacketDataStream): bool = not s.failed
func remaining*(s: PacketDataStream): int = s.buf.len - s.pos
func undersize*(s: PacketDataStream): uint32 = s.over
  ## Bytes that did not fit after the buffer filled up (0 when all fit).

func written*(s: PacketDataStream): seq[byte] =
  ## The bytes consumed or produced so far (`data()` upstream).
  s.buf[0 ..< s.pos]

proc rewind*(s: var PacketDataStream) = s.pos = 0

proc truncate*(s: var PacketDataStream) =
  ## Make the cursor the new end of the buffer.
  s.buf.setLen(s.pos)

proc skip*(s: var PacketDataStream, n: int) =
  if n < 0 or n > s.remaining: s.failed = true
  else: s.pos += n

# ---- writing ----------------------------------------------------------------

proc putByte(s: var PacketDataStream, b: byte) =
  if s.pos < s.buf.len:
    s.buf[s.pos] = b
    inc s.pos
  else:
    s.failed = true
    inc s.over

proc putBe(s: var PacketDataStream, v: uint64, bytes: int) =
  for i in countdown(bytes - 1, 0): s.putByte(byte((v shr (8 * i)) and 0xFF))

proc put*(s: var PacketDataStream, value: uint64) =
  ## A 64-bit varint. Signed values are passed sign-extended (see the typed
  ## overload below).
  var v = value
  if (v and 0x8000_0000_0000_0000'u64) != 0 and (not v) < 0x1_0000_0000'u64:
    v = not v # a small negative number
    if v <= 3:
      s.putByte(byte(0xFC'u64 or v))
      return
    s.putByte(0xF8)
  if v < 0x80: s.putByte(byte(v))
  elif v < 0x4000:
    s.putByte(byte((v shr 8) or 0x80)); s.putByte(byte(v and 0xFF))
  elif v < 0x20_0000:
    s.putByte(byte((v shr 16) or 0xC0)); s.putBe(v, 2)
  elif v < 0x1000_0000:
    s.putByte(byte((v shr 24) or 0xE0)); s.putBe(v, 3)
  elif v < 0x1_0000_0000'u64:
    s.putByte(0xF0); s.putBe(v, 4)
  else:
    s.putByte(0xF4); s.putBe(v, 8)

proc put*[T: SomeInteger](s: var PacketDataStream, value: T) =
  when T is SomeSignedInt: s.put(cast[uint64](int64(value)))
  else: s.put(uint64(value))

proc put*(s: var PacketDataStream, value: bool) = s.put(uint64(ord(value)))

proc put*(s: var PacketDataStream, value: float64) =
  s.put(cast[uint64](value))

proc put*(s: var PacketDataStream, value: float32) =
  let bits = cast[uint32](value)
  for i in 0 ..< 4: s.putByte(byte((bits shr (8 * i)) and 0xFF))

proc putPayload(s: var PacketDataStream, data: openArray[byte]) =
  if data.len <= s.remaining:
    for b in data:
      s.buf[s.pos] = b
      inc s.pos
  else:
    # Upstream behaviour: zero what is left, count what did not fit, fail.
    for i in s.pos ..< s.buf.len: s.buf[i] = 0
    s.over += uint32(data.len - s.remaining)
    s.pos = s.buf.len
    s.failed = true

proc put*(s: var PacketDataStream, data: openArray[byte]) =
  ## Length-prefixed bytes.
  s.put(uint64(data.len))
  s.putPayload(data)

proc put*(s: var PacketDataStream, str: string) =
  s.put(uint64(str.len))
  s.putPayload(str.toOpenArrayByte(0, str.high))

# ---- reading ----------------------------------------------------------------

proc nextByte(s: var PacketDataStream): uint64 =
  if s.pos < s.buf.len:
    result = uint64(s.buf[s.pos])
    inc s.pos
  else:
    s.failed = true

proc nextBe(s: var PacketDataStream, bytes: int): uint64 =
  for _ in 0 ..< bytes: result = (result shl 8) or s.nextByte()

proc get*(s: var PacketDataStream): uint64 =
  ## A varint as its 64-bit value; 0 after any failure.
  if s.failed: return 0
  var negate = false
  var prefix = s.nextByte()
  # `F8` = negate what follows; a second negation prefix is malformed.
  if (prefix and 0xFC) == 0xF8:
    negate = true
    prefix = s.nextByte()
    if (prefix and 0xFC) == 0xF8 or (prefix and 0xFC) == 0xFC:
      s.failed = true
      return 0
  var value: uint64
  if (prefix and 0x80) == 0: value = prefix and 0x7F
  elif (prefix and 0xC0) == 0x80: value = ((prefix and 0x3F) shl 8) or s.nextByte()
  elif (prefix and 0xE0) == 0xC0: value = ((prefix and 0x1F) shl 16) or s.nextBe(2)
  elif (prefix and 0xF0) == 0xE0: value = ((prefix and 0x0F) shl 24) or s.nextBe(3)
  else: # 0xF0..0xFF
    case prefix and 0xFC
    of 0xF0: value = s.nextBe(4)
    of 0xF4: value = s.nextBe(8)
    else: # 0xFC: -1..-4 in one byte
      value = not (prefix and 0x03)
  if s.failed: return 0
  if negate: not value else: value

proc get*[T: SomeInteger](s: var PacketDataStream, _: typedesc[T]): T =
  ## Reads a varint and narrows it (wrapping, as upstream's casts do; a plain
  ## conversion would raise RangeDefect on e.g. 0xFFFF..FE -> int8).
  let v = s.get()
  when sizeof(T) == 8: cast[T](v)
  else: cast[T](v and ((1'u64 shl (8 * sizeof(T))) - 1))

proc get*(s: var PacketDataStream, _: typedesc[bool]): bool = s.get() != 0

proc get*(s: var PacketDataStream, _: typedesc[float64]): float64 =
  cast[float64](s.get())

proc get*(s: var PacketDataStream, _: typedesc[float32]): float32 =
  if s.failed or s.remaining < 4:
    s.failed = true
    return 0
  var bits: uint32
  for i in 0 ..< 4: bits = bits or (uint32(s.nextByte()) shl (8 * i))
  cast[float32](bits)

proc takePayload(s: var PacketDataStream): seq[byte] =
  let n = s.get()
  if s.failed: return @[]
  if n > uint64(s.remaining):
    s.failed = true
    return @[]
  result = s.buf[s.pos ..< s.pos + int(n)]
  s.pos += int(n)

proc getBytes*(s: var PacketDataStream): seq[byte] =
  ## Length-prefixed bytes; empty (and `ok` false) if the length is bad.
  s.takePayload()

proc getString*(s: var PacketDataStream): string =
  let b = s.takePayload()
  result = newString(b.len)
  for i, c in b: result[i] = char(c)
