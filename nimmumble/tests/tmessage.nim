## TCP message types. Every hex vector and decode outcome here was produced by
## Google's protobuf (Python 6.33.5, upb) from the MumbleTCP.proto definitions.
import std/[assertions, strutils]

import nimmumble/[message, pack, types]

proc hex(s: string): seq[byte] = toBytes(parseHexStr(s))

const
  versionHex = "08ff8b041207312e352e3733351a054c696e75782204362e3137288080fc96d08040"
  authHex = "0a0742c3a672747572120270771a01611a001a026263208b808080f8ffffffff01200020072801"

let ver = VersionMsg(version: initVersion(1, 5, 735), release: "1.5.735",
                     os: "Linux", osVersion: "6.17")
let auth = AuthenticateMsg(username: "Bærtur", password: "pw",
                           tokens: @["a", "", "bc"],
                           celtVersions: @[-2147483637'i32, 0, 7], opus: true)

proc version(s: string): VersionMsg = doAssert decode(hex(s), result), s
proc authenticate(s: string): AuthenticateMsg = doAssert decode(hex(s), result), s

block encode_matches_protobuf:
  doAssert encode(ver) == hex(versionHex) # patch 735 saturates to 255 in v1
  doAssert encode(auth) == hex(authHex)
  # like upstream, optional fields are always written, even when empty
  doAssert encode(VersionMsg()) == hex("080012001a0022002800")
  doAssert encode(AuthenticateMsg()) == hex("0a0012002800")

block decode_matches_protobuf:
  doAssert version(versionHex) == ver # v2 preferred: patch is 735, not 255
  doAssert authenticate(authHex) == auth
  doAssert version("") == VersionMsg()
  doAssert authenticate("") == AuthenticateMsg()

block version_fallback:
  doAssert version("08858604").version == initVersion(1, 3, 5)
  doAssert not version("088586042800").version.isValid # v2 present but 0 wins
  doAssert version("08ffffffff1f").version == initVersion(0xFFFF, 0xFF, 0xFF)

block lenient_decoding: # accepted by protobuf, so accepted here
  doAssert authenticate("220401070203").celtVersions == @[1'i32, 7, 2, 3] # packed
  doAssert authenticate("0a01610a0162").username == "b" # last one wins
  doAssert authenticate("0801") == AuthenticateMsg() # wrong wire type: unknown
  doAssert version("0a00") == VersionMsg()
  doAssert authenticate("3001") == AuthenticateMsg() # unknown field number
  doAssert authenticate("280a").opus # any non-zero varint is true
  doAssert authenticate("20ffffffff1f").celtVersions == @[-1'i32] # low 32 bits
  doAssert authenticate("0a01ff").username == "\xFF" # UTF-8 is not enforced

block malformed_leaves_output_untouched:
  for bad in ["0a05", "22030107ff", authHex[0 .. ^3]]:
    var m = auth
    doAssert not decode(hex(bad), m), bad
    doAssert m == auth
  var v = ver
  doAssert not decode(hex(versionHex[0 .. ^3]), v)
  doAssert v == ver

block decode_replaces_previous_contents:
  var m = auth
  doAssert decode(hex(authHex), m)
  doAssert m == auth # lists are not appended to

block framed_roundtrip:
  var f = initTcpFramer()
  f.feed(encodeTcp(uint16(ver.msgType), encode(ver)))
  f.feed(encodeTcp(uint16(auth.msgType), encode(auth)))
  var fr: TcpFrame
  var v: VersionMsg
  var a: AuthenticateMsg
  doAssert f.next(fr) and fr.msgType == 0 and decode(fr.payload, v) and v == ver
  doAssert f.next(fr) and fr.msgType == 2 and decode(fr.payload, a) and a == auth

block credentials_are_not_printed:
  let s = $AuthenticateMsg(username: "bob", password: "hunter2", tokens: @["s3cret"])
  doAssert "bob" in s
  doAssert "hunter2" notin s and "s3cret" notin s
