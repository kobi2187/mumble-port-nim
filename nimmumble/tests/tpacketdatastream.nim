## Port of upstream TestPacketDataStream plus wire vectors and hostile input.
import std/[assertions, sequtils]

import nimmumble/packetdatastream

proc varint(v: uint64, cap = 64): seq[byte] =
  var w = initWriter(cap)
  w.put(v)
  doAssert w.ok
  w.written

block wire_vectors: # derived from the encoding rules in PacketDataStream.hpp
  doAssert varint(0) == @[0x00'u8]
  doAssert varint(0x7F) == @[0x7F'u8]
  doAssert varint(0x80) == @[0x80'u8, 0x80]
  doAssert varint(0x3FFF) == @[0xBF'u8, 0xFF]
  doAssert varint(0x4000) == @[0xC0'u8, 0x40, 0x00]
  doAssert varint(0x1FFFFF) == @[0xDF'u8, 0xFF, 0xFF]
  doAssert varint(0x200000) == @[0xE0'u8, 0x20, 0x00, 0x00]
  doAssert varint(0x0FFFFFFF) == @[0xEF'u8, 0xFF, 0xFF, 0xFF]
  doAssert varint(0x10000000) == @[0xF0'u8, 0x10, 0x00, 0x00, 0x00]
  doAssert varint(0xFFFFFFFF'u64) == @[0xF0'u8, 0xFF, 0xFF, 0xFF, 0xFF]
  doAssert varint(0x100000000'u64) == @[0xF4'u8, 0, 0, 0, 1, 0, 0, 0, 0]
  # small negatives (as int64 sign-extended): -1..-4 use one byte
  doAssert varint(cast[uint64](-1'i64)) == @[0xFC'u8]
  doAssert varint(cast[uint64](-4'i64)) == @[0xFF'u8]
  doAssert varint(cast[uint64](-5'i64)) == @[0xF8'u8, 0x04]

block integer_roundtrip: # upstream `integer`
  for i in 0 ..< 64:
    for v in [1'u64 shl i, not (1'u64 shl i)]:
      var w = initWriter(256)
      w.put(v)
      var r = initReader(w.written)
      doAssert r.get() == v
      doAssert r.ok and r.remaining == 0

block typed_integers:
  var w = initWriter(64)
  w.put(-2'i8)
  w.put(65535'u16)
  w.put(-70000'i32)
  w.put(true)
  w.put(false)
  var r = initReader(w.written)
  doAssert r.get(int8) == -2
  doAssert r.get(uint16) == 65535
  doAssert r.get(int32) == -70000
  doAssert r.get(bool)
  doAssert not r.get(bool)
  doAssert r.ok and r.remaining == 0

block floating: # upstream `floating`
  for i in 1 ..< 256:
    for v in [1.0 / float(i), 1.0 / -float(i)]:
      var w = initWriter(256)
      w.put(v)
      var r = initReader(w.written)
      doAssert r.get(float64) == v
      doAssert r.ok and r.remaining == 0
  var w = initWriter(16)
  w.put(1.5'f32)
  doAssert w.written.len == 4 # raw little-endian IEEE, no varint
  var r = initReader(w.written)
  doAssert r.get(float32) == 1.5'f32

block strings: # upstream `string`
  for s in ["", "String", "Bærtur"]:
    var w = initWriter(256)
    w.put(s)
    var r = initReader(w.written)
    doAssert r.getString() == s
    doAssert r.ok and r.remaining == 0
  var w = initWriter(256)
  w.put(@[1'u8, 2, 3])
  var r = initReader(w.written)
  doAssert r.getBytes() == @[1'u8, 2, 3]

block space: # upstream `space`
  var w = initWriter(1)
  w.put(-2'i8)
  doAssert w.ok and w.written.len == 1 and w.remaining == 0
  w.put(-2'i8)
  doAssert not w.ok
  doAssert w.written.len == 1 # nothing written past the end
  var r = initReader(w.written)
  doAssert r.get(int8) == -2
  doAssert r.ok
  discard r.get(int8)
  doAssert not r.ok

block undersize: # upstream `undersize`
  let data = newSeq[byte](32)
  for cap in 0 ..< 32:
    var w = initWriter(cap)
    w.put(data)
    doAssert w.undersize == uint32(data.len + 1 - cap)
    doAssert not w.ok
    doAssert w.remaining == 0
  var w = initWriter(data.len + 1)
  w.put(data)
  doAssert w.undersize == 0 and w.ok and w.remaining == 0

block seek_rewind_truncate_skip:
  var w = initWriter(8)
  w.put(1'u8); w.put(2'u8); w.put(3'u8)
  w.truncate() # the buffer now ends where the cursor is
  doAssert w.remaining == 0
  w.rewind()
  doAssert w.remaining == 3
  w.skip(2)
  doAssert w.ok and w.remaining == 1
  w.skip(2) # past the end
  doAssert not w.ok

block hostile_input:
  # F8 means "bitwise-not of the following varint"; nesting it must not
  # recurse (upstream recursed once per byte: stack overflow on F8 F8 F8 ...).
  var r = initReader(newSeqWith(1_000_000, 0xF8'u8))
  discard r.get()
  doAssert not r.ok
  # truncated multi-byte forms
  for bytes in [@[0x80'u8], @[0xC0'u8, 1], @[0xF0'u8, 1, 2, 3], @[0xF4'u8, 1, 2]]:
    var t = initReader(bytes)
    discard t.get()
    doAssert not t.ok
  # length prefix larger than the data: fail closed, return nothing
  var big = initWriter(16)
  big.put(1000'u32)
  big.put(@[1'u8, 2])
  var rb = initReader(big.written)
  doAssert rb.getString().len == 0
  doAssert not rb.ok
  # a length that wraps when truncated to 32 bits must not be accepted
  var wrap = initWriter(32)
  wrap.put(0x1_0000_0003'u64)
  wrap.put(@[9'u8, 9, 9])
  var rw = initReader(wrap.written)
  doAssert rw.getBytes().len == 0
  doAssert not rw.ok
  # once failed, every read stays failed and returns zero
  var f = initReader(@[])
  doAssert f.get() == 0 and not f.ok
  doAssert f.get() == 0 and not f.ok
