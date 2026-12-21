## Protobuf wire codec: known vectors (protobuf.dev encoding guide) + hostile input.
import std/[assertions, sequtils]
import nimmumble/protowire

block vectors:
  var w = initProtoWriter()
  w.putVarint(1, 150)                       # guide example: 08 96 01
  doAssert w.bytes == @[0x08'u8, 0x96, 0x01]
  var s = initProtoWriter()
  s.putString(2, "testing")                 # guide example: 12 07 "testing"
  doAssert s.bytes == @[0x12'u8, 7] & "testing".mapIt(byte(it))
  var n = initProtoWriter()
  n.putVarint(1, cast[uint64](-1'i64))      # negative int: 10-byte varint
  doAssert n.bytes.len == 11
  var f = initProtoWriter()
  f.putFixed32(1, 1); f.putFixed64(2, 1)
  doAssert f.bytes == @[0x0D'u8, 1, 0, 0, 0, 0x11, 1, 0, 0, 0, 0, 0, 0, 0]
  doAssert zigzag(-1) == 1 and zigzag(1) == 2 and unzigzag(zigzag(int64.low)) == int64.low

block roundtrip:
  var w = initProtoWriter()
  w.putVarint(1, 300); w.putString(2, "hi"); w.putBytes(3, @[1'u8, 2]); w.putFixed32(4, 7)
  var r = initProtoReader(w.bytes)
  var fld: uint32; var wt: WireType
  doAssert r.next(fld, wt) and fld == 1 and wt == wtVarint and r.varint() == 300
  doAssert r.next(fld, wt) and fld == 2 and wt == wtLen and r.lenDelimited() == @[byte('h'), byte('i')]
  doAssert r.next(fld, wt) and fld == 3 and r.lenDelimited() == @[1'u8, 2]
  doAssert r.next(fld, wt) and fld == 4 and wt == wtFixed32 and r.fixed32() == 7
  doAssert not r.next(fld, wt) and r.ok  # clean end

block skip_unknown:
  var w = initProtoWriter()
  w.putVarint(9, 1); w.putString(10, "x"); w.putFixed64(11, 5); w.putVarint(1, 42)
  var r = initProtoReader(w.bytes)
  var fld: uint32; var wt: WireType
  while r.next(fld, wt):
    if fld == 1: doAssert r.varint() == 42
    else: r.skip(wt)
  doAssert r.ok

block hostile:
  proc bad(data: seq[byte]): bool =
    var r = initProtoReader(data)
    var fld: uint32; var wt: WireType
    while r.next(fld, wt):
      case wt
      of wtVarint: discard r.varint()
      of wtLen: discard r.lenDelimited()
      else: r.skip(wt)
    not r.ok
  doAssert bad(@[0x08'u8])                                   # tag, no value
  doAssert bad(@[0x08'u8] & repeat(0xFF'u8, 11))             # varint > 10 bytes
  doAssert bad(@[0x08'u8, 0x80])                             # truncated varint
  doAssert bad(@[0x12'u8, 0x05, 1, 2])                       # length past end
  doAssert bad(@[0x12'u8, 0xFF, 0xFF, 0xFF, 0xFF, 0x0F, 1]) # 4 GiB length
  doAssert bad(@[0x0B'u8])                                   # start-group (wire 3)
  doAssert bad(@[0x0C'u8])                                   # end-group
  doAssert bad(@[0x06'u8, 0])                                # wire type 6
  doAssert bad(@[0x00'u8, 0])                                # field number 0
  doAssert bad(@[0x0D'u8, 1, 2])                             # short fixed32
  # sticky: after failure, reads return 0/empty
  var r = initProtoReader(@[0x08'u8])
  var fld: uint32; var wt: WireType
  doAssert r.next(fld, wt)
  doAssert r.varint() == 0 and not r.ok
  doAssert not r.next(fld, wt)
