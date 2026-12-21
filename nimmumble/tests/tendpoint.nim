import std/[assertions, options]
import nimmumble/[ip, endpoint]

block v6_bytes:
  let v4 = parseIpAddress("192.0.2.1")
  doAssert v4.toV6Bytes == [0'u8, 0, 0, 0, 0, 0, 0, 0, 0, 0, 255, 255, 192, 0, 2, 1]
  doAssert ipFromBytes(v4.toV6Bytes).get == v4 # mapped is normalized to IPv4
  doAssert ipFromBytes([192'u8, 0, 2, 1]).get == v4
  let v6 = parseIpAddress("2001:db8::1")
  doAssert ipFromBytes(v6.toV6Bytes).get == v6

block bad_lengths:
  for n in [0, 3, 5, 15, 17]: doAssert ipFromBytes(newSeq[byte](n)).isNone

block sockaddr_roundtrip:
  for s in ["127.0.0.1", "::1", "::", "2001:db8::ff"]:
    let e = initEndpoint(parseIpAddress(s), Port(64738))
    doAssert e.toSockAddr6.toEndpoint == e

block text:
  doAssert $initEndpoint(parseIpAddress("10.0.0.1"), Port(1)) == "10.0.0.1:1"
  doAssert $anyV6(Port(64738)) == "[::]:64738"
