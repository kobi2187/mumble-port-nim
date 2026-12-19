import std/assertions

import nimmumble/types

block code_values:
  doAssert ord(Code.Ssl) == -12
  doAssert ord(Code.Refuse) == -11
  doAssert ord(Code.Unsupport) == -7
  doAssert ord(Code.Unknown) == -1
  doAssert ord(Code.Success) == 0
  doAssert ord(Code.Disconnect) == 4
  doAssert text(Code.Ssl) == "Ssl"
  doAssert text(Code.Unsupport) == "Unsupport"
  doAssert text(Code.Success) == "Success"
  doAssert text(Code.Disconnect) == "Disconnect"

block version_defaults:
  let v = initVersion()
  doAssert v.major == 0 and v.minor == 0 and v.patch == 0 and v.extra == 0
  doAssert versionFromBlob64(0) == v
  doAssert versionFromBlob32(0) == v
  doAssert not isValid(v)

block version_roundtrip:
  let v = initVersion(1'u16, 2'u16, 3'u16, 4'u16)
  doAssert blob64(v) == 0x0001_0002_0003_0004'u64
  doAssert versionFromBlob64(blob64(v)) == v
  doAssert blob32(v) == 0x0001_0203'u32
  doAssert versionFromBlob32(blob32(v)) == initVersion(1'u16, 2'u16, 3'u16, 0'u16)
  doAssert isValid(v)
  doAssert isValid(initVersion(0'u16, 0'u16, 0'u16, 1'u16))

block version_blob32_saturates:
  let v = initVersion(5'u16, 300'u16, 300'u16, 9'u16)
  doAssert blob32(v) == 0x0005_FFFF'u32
  doAssert versionFromBlob32(0xAABB_CCDD'u32) ==
    initVersion(0xAABB'u16, 0xCC'u16, 0xDD'u16, 0'u16)

block byte_helpers:
  let raw = toBytes("ab\0\xFFc")
  doAssert raw.len == 5
  doAssert raw[0] == byte('a')
  doAssert raw[2] == 0'u8
  doAssert raw[3] == 0xFF'u8
  doAssert asString(raw) == "ab\0\xFFc"
  var buf: seq[byte] = @[1'u8, 2'u8, 3'u8, 4'u8]
  toBuf(buf, "xy")
  doAssert buf == @[byte('x'), byte('y')]
  toBuf(buf, "")
  doAssert buf.len == 0
  doAssert asString(toBytes("")) == ""
