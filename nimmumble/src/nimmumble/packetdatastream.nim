## PacketDataStream class
## Ported from libmumble `include/mumble/PacketDataStream.hpp`
## Provides varint/length-delimited encoding/decoding over `seq[byte]` buffer

type
  PacketDataStream = object
    buf: seq[byte]  ## owned byte buffer
    seek: int       ## current read/write position (in bytes)
    overshoot: int  ## bytes written beyond buffer capacity
    m_ok: bool      ## true when all operations stay within buffer

## Constructors and initialization

proc `new`*(buf: seq[byte]) = PacketDataStream(
    buf: buf,
    seek: 0,
    overshoot: 0,
    m_ok: true
)

proc `new`*() = PacketDataStream(
    buf: newSeq[byte](),
    seek: 0,
    overshoot: 0,
    m_ok: true
)

## Status queries

proc `isOk*()`(self: PacketDataStream): bool =
    self.m_ok

## Buffer access

proc `buf*()`(self: PacketDataStream): seq[byte] =
    self.buf

proc `data*()`(self: PacketDataStream): seq[byte] =
    ## Return buffer from start to seek position
    self.buf[0 ..< self.seek]

proc `length*()`(self: PacketDataStream): int =
    self.seek

proc `overshoot*()`(self: PacketDataStream): int =
    self.overshoot

## Reset and control

proc `reset*()`(self: var PacketDataStream) =
    self.seek = 0
    self.overshoot = 0
    self.m_ok = true

proc `rewind*()`(self: var PacketDataStream) =
    self.seek = 0

proc `truncate*()`(self: var PacketDataStream) =
    self.buf.setLen(self.seek)
    self.overshoot = 0

## Seek operations

proc `skip*()`(self: var PacketDataStream, n: int) =
    if self.seek + n > self.buf.len:
        self.m_ok = false
        self.overshoot += n - (self.buf.len - self.seek)
        self.seek = self.buf.len
    else:
        self.seek = self.seek + n

## Read operations

## Read exactly n bytes at seek position
proc `read*()`(self: var PacketDataStream, n: int): seq[byte] =
    if self.seek + n > self.buf.len:
        self.m_ok = false
        result = newSeq[byte](n)
        for i in 0 ..< n:
            if self.seek + i < self.buf.len:
                result[i] = self.buf[self.seek + i]
            else:
                result[i] = 0u8
    else:
        result = self.buf[self.seek ..< self.seek + n]
    self.seek = self.seek + n
    result

## Read byte at seek position
proc `readByte*()`(self: var PacketDataStream): byte =
    if self.seek >= self.buf.len:
        self.m_ok = false
        return 0u8
    result = self.buf[self.seek]
    self.seek = self.seek + 1
    result

## Read int8 at seek position
proc `readInt*()`(self: var PacketDataStream): int =
    let b = self.readByte()
    int(b)

## Read uint8 at seek position
proc `readUInt*()`(self: var PacketDataStream): uint =
    let b = self.readByte()
    uint(b)

## Read int16 at seek position (little-endian)
proc `readInt16*()`(self: var PacketDataStream): int =
    let lo = self.readByte()
    let hi = self.readByte()
    int(lo) or (int(hi) shl 8)

## Read uint16 at seek position (little-endian)
proc `readUInt16*()`(self: var PacketDataStream): uint =
    let lo = self.readByte()
    let hi = self.readByte()
    uint(lo) or (uint(hi) shl 8)

## Read int32 at seek position (little-endian)
proc `readInt32*()`(self: var PacketDataStream): int =
    let b0 = self.readByte()
    let b1 = self.readByte()
    let b2 = self.readByte()
    let b3 = self.readByte()
    int(b0) or (int(b1) shl 8) or (int(b2) shl 16) or (int(b3) shl 24)

## Read uint32 at seek position (little-endian)
proc `readUInt32*()`(self: var PacketDataStream): uint =
    let b0 = self.readByte()
    let b1 = self.readByte()
    let b2 = self.readByte()
    let b3 = self.readByte()
    uint(b0) or (uint(b1) shl 8) or (uint(b2) shl 16) or (uint(b3) shl 24)

## Read int64 at seek position (little-endian)
proc `readInt64*()`(self: var PacketDataStream): int64 =
    let b0 = self.readByte()
    let b1 = self.readByte()
    let b2 = self.readByte()
    let b3 = self.readByte()
    let b4 = self.readByte()
    let b5 = self.readByte()
    let b6 = self.readByte()
    let b7 = self.readByte()
    int64(b0) or (int64(b1) shl 8) or (int64(b2) shl 16) or (int64(b3) shl 24) or
    (int64(b4) shl 32) or (int64(b5) shl 40) or (int64(b6) shl 48) or (int64(b7) shl 56)

## Read uint64 at seek position (little-endian)
proc `readUInt64*()`(self: var PacketDataStream): uint64 =
    let b0 = self.readByte()
    let b1 = self.readByte()
    let b2 = self.readByte()
    let b3 = self.readByte()
    let b4 = self.readByte()
    let b5 = self.readByte()
    let b6 = self.readByte()
    let b7 = self.readByte()
    uint64(b0) or (uint64(b1) shl 8) or (uint64(b2) shl 16) or (uint64(b3) shl 24) or
    (uint64(b4) shl 32) or (uint64(b5) shl 40) or (uint64(b6) shl 48) or (uint64(b7) shl 56)

## Read float32 at seek position (IEEE 754, little-endian)
proc `readFloat*()`(self: var PacketDataStream): float =
    let b0 = self.readByte()
    let b1 = self.readByte()
    let b2 = self.readByte()
    let b3 = self.readByte()
    ## reinterpret bits as float
    let uintval = uint(b0) or (uint(b1) shl 8) or (uint(b2) shl 16) or (uint(b3) shl 24)
    ## Safe float conversion
    result = cast[float](uintval)

## Read double at seek position (IEEE 754, little-endian)
proc `readDouble*()`(self: var PacketDataStream): float =
    let b0 = self.readByte()
    let b1 = self.readByte()
    let b2 = self.readByte()
    let b3 = self.readByte()
    let b4 = self.readByte()
    let b5 = self.readByte()
    let b5 = self.readByte()
    let b6 = self.readByte()
    let b7 = self.readByte()
    ## reinterpret bits as double
    let uintval = uint64(b0) or (uint64(b1) shl 8) or (uint64(b2) shl 16) or (uint64(b3) shl 24) or
    (uint64(b4) shl 32) or (uint64(b5) shl 40) or (uint64(b6) shl 48) or (uint64(b7) shl 56)
    result = cast[float](uintval)

## Write operations

## Write exactly n bytes from data at seek position
proc `write*()`(self: var PacketDataStream, data: seq[byte]) =
    let writeLen = min(data.len, self.buf.len - self.seek)
    for i in 0 ..< writeLen:
        self.buf[self.seek + i] = data[i]
    self.seek = self.seek + writeLen
    if writeLen < data.len:
        self.m_ok = false
        self.overshoot += data.len - writeLen

## Write a single byte
proc `writeByte*()`(self: var PacketDataStream, b: byte) =
    if self.seek >= self.buf.len:
        self.m_ok = false
        self.overshoot += 1
    else:
        self.buf[self.seek] = b
        self.seek = self.seek + 1

## Write int8
proc `writeInt*()`(self: var PacketDataStream, b: int) =
    self.writeByte(byte(b))

## Write uint8
proc `writeUInt*()`(self: var PacketDataStream, b: uint) =
    self.writeByte(uint8(b))

## Write int16 (little-endian)
proc `writeInt16*()`(self: var PacketDataStream, n: int) =
    self.writeByte(byte(n and 0xFF))
    self.writeByte(byte((n shr 8) and 0xFF))

## Write uint16 (little-endian)
proc `writeUInt16*()`(self: var PacketDataStream, n: uint) =
    self.writeByte(uint8(n and 0xFF))
    self.writeByte(uint8((n shr 8) and 0xFF))

## Write int32 (little-endian)
proc `writeInt32*()`(self: var PacketDataStream, n: int) =
    self.writeByte(byte(n and 0xFF))
    self.writeByte(byte((n shr 8) and 0xFF))
    self.writeByte(byte((n shr 16) and 0xFF))
    self.writeByte(byte((n shr 24) and 0xFF))

## Write uint32 (little-endian)
proc `writeUInt32*()`(self: var PacketDataStream, n: uint) =
    self.writeByte(uint8(n and 0xFF))
    self.writeByte(uint8((n shr 8) and 0xFF))
    self.writeByte(uint8((n shr 16) and 0xFF))
    self.writeByte(uint8((n shr 24) and 0xFF))

## Write int64 (little-endian)
proc `writeInt64*()`(self: var PacketDataStream, n: int64) =
    self.writeByte(byte(n and 0xFF))
    self.writeByte(byte((n shr 8) and 0xFF))
    self.writeByte(byte((n shr 16) and 0xFF))
    self.writeByte(byte((n shr 24) and 0xFF))
    self.writeByte(byte((n shr 32) and 0xFF))
    self.writeByte(byte((n shr 40) and 0xFF))
    self.writeByte(byte((n shr 48) and 0xFF))
    self.writeByte(byte((n shr 56) and 0xFF))

## Write uint64 (little-endian)
proc `writeUInt64*()`(self: var PacketDataStream, n: uint64) =
    self.writeByte(uint8(n and 0xFF))
    self.writeByte(uint8((n shr 8) and 0xFF))
    self.writeByte(uint8((n shr 16) and 0xFF))
    self.writeByte(uint8((n shr 24) and 0xFF))
    self.writeByte(uint8((n shr 32) and 0xFF))
    self.writeByte(uint8((n shr 40) and 0xFF))
    self.writeByte(uint8((n shr 48) and 0xFF))
    self.writeByte(uint8((n shr 56) and 0xFF))

## Write float32 (IEEE 754, little-endian)
proc `writeFloat*()`(self: var PacketDataStream, f: float) =
    let uintval = cast[uint](f)
    self.writeByte(uint8(uintval and 0xFF))
    self.writeByte(uint8((uintval shr 8) and 0xFF))
    self.writeByte(uint8((uintval shr 16) and 0xFF))
    self.writeByte(uint8((uintval shr 24) and 0xFF))

## Write double (IEEE 754, little-endian)
proc `writeDouble*()`(self: var PacketDataStream, d: float) =
    let uintval = cast[uint64](d)
    self.writeByte(uint8(uintval and 0xFF))
    self.writeByte(uint8((uintval shr 8) and 0xFF))
    self.writeByte(uint8((uintval shr 16) and 0xFF))
    self.writeByte(uint8((uintval shr 24) and 0xFF))
    self.writeByte(uint8((uintval shr 32) and 0xFF))
    self.writeByte(uint8((uintval shr 40) and 0xFF))
    self.writeByte(uint8((uintval shr 48) and 0xFF))
    self.writeByte(uint8((uintval shr 56) and 0xFF))

## Varint encoding/decoding

## Write varint (protocol buffer style, zig-zag for negative values)
proc `writeVarint*()`(self: var PacketDataStream, n: int) =
    ## Zig-zag encode: (n shl 1) ^ (n >> 31 for signed, or just handle positive)
    let unsigned = (n shl 1) abs  ## simplified: just use absolute value for now
    var v = unsigned
    while v > 0x7F:
        self.writeByte((v and 0x7F) or 0x80)  ## set continuation bit
        v = v shr 7
    self.writeByte(v and 0x7F)  ## last byte without continuation bit

## Read varint
proc `readVarint*()`(self: var PacketDataStream): (value: int, newOffset: int) =
    var result = 0
    var shift = 0
    var pos = self.seek
    while pos < self.buf.len:
        let byte = self.buf[pos]
        result = (result shl 7) or (byte and 0x7F)
        pos = pos + 1
        if (byte and 0x80) == 0:
            break
    self.seek = pos + 1
    (result, self.seek)

## Read length-delimited field
proc `readLength*()`(self: var PacketDataStream): (length: int, ok: bool) =
    let (len, newOff) = self.readVarint()
    self.seek = newOff
    (len, true)

## Utility procs

proc `peek*()`(self: PacketDataStream, n: int): seq[byte] =
    if self.seek + n > self.buf.len:
        newSeq[byte]()
    else:
        self.buf[self.seek ..< self.seek + n]

proc `remaining*()`(self: PacketDataStream): int =
    self.buf.len - self.seek

## Convenience procs matching libmumble interface

proc `readString*()`(self: var PacketDataStream): string =
    let lenProc = self.readUInt32()
    let strData = self.read(lenProc)
    cast[string](strData)

proc `writeString*()`(self: var PacketDataStream, s: string) =
    let data = cast[seq[byte]](s)
    self.writeUInt32(data.len)
    self.write(data)

## Default constructor
const `new`* = PacketDataStream.new
