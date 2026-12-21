## Every message type against payloads written by Google's protobuf from the
## upstream .proto files (tests/data/gen_messages.py). All fields are populated
## with distinct values, so a wrong number, type or swapped field shows up.
import std/[algorithm, assertions, options, strutils, tables]

import nimmumble/[ip, message, types, udpmessage]

func hexOf(b: openArray[byte]): string = asString(b).toHex.toLowerAscii

proc show[T](v: T): string
proc dump[T: object](m: T, rename: openArray[(string, string)] = {"kind": "type"}): string =
  var parts: seq[string]
  for name, v in fieldPairs(m):
    var n = name
    for (a, b) in rename:
      if n == a: n = b
    parts.add n.toLowerAscii & "=" & show(v)
  parts.sorted.join(";")

proc show[T](v: T): string =
  when T is Option: (if v.isSome: show(v.get) else: "<unset>")
  elif T is seq[byte]: hexOf(v)
  elif T is IP: hexOf(v.toV6Bytes)
  elif T is Version: $v.blob64
  elif T is seq:
    var items: seq[string]
    for x in v: items.add show(x)
    "[" & items.join(",") & "]"
  elif T is object: "{" & dump(v) & "}"
  elif T is bool or T is enum: $ord(v)
  else: $v

var vectors: Table[string, tuple[payload: seq[byte], fields: string]]
const vectorFile = staticRead("data/messages.txt")
for line in vectorFile.strip.splitLines:
  let p = line.split(' ', 2)
  vectors[p[0]] = (toBytes(parseHexStr(p[1])), p[2])

proc truncations[T](payload: seq[byte], reference: T) =
  ## No prefix may crash; a rejected one must leave the output untouched.
  for n in 0 ..< payload.len:
    var m = reference
    if not decode(payload.toOpenArray(0, n - 1), m): doAssert m == reference

proc bitflips[T](payload: seq[byte], reference: T) =
  ## Corrupted input must never crash, and whatever is accepted must re-encode
  ## to something that decodes to the same message.
  for i in 0 ..< payload.len:
    for bit in 0 .. 7:
      var bad = payload
      bad[i] = bad[i] xor (1'u8 shl bit)
      var m = reference
      if decode(bad, m):
        var again: T
        doAssert decode(encode(m), again)
        doAssert encode(again) == encode(m)

proc check(T: typedesc, name: string) =
  let v = vectors[name]
  vectors.del name
  var m: T
  doAssert decode(v.payload, m), name
  when T is UdpPingMsg:
    doAssert dump(m, {"version": "serverversionv2"}) == v.fields, name & "\n" & dump(m)
  elif T is AudioMsg:
    doAssert m.direction == adServerToClient
    let d = dump(m, {"target": "context"}).replace("direction=2;", "")
    doAssert d == v.fields, name & "\n" & d & "\n" & v.fields
  else:
    doAssert dump(m) == v.fields, name & "\n" & dump(m) & "\n" & v.fields
  doAssert encode(m) == v.payload, name
  truncations(v.payload, m)
  bitflips(v.payload, m)

check(VersionMsg, "MumbleTCP.Version")
check(AuthenticateMsg, "MumbleTCP.Authenticate")
check(PingMsg, "MumbleTCP.Ping")
check(RejectMsg, "MumbleTCP.Reject")
check(ServerSyncMsg, "MumbleTCP.ServerSync")
check(ChannelRemoveMsg, "MumbleTCP.ChannelRemove")
check(ChannelStateMsg, "MumbleTCP.ChannelState")
check(UserRemoveMsg, "MumbleTCP.UserRemove")
check(UserStateMsg, "MumbleTCP.UserState")
check(BanListMsg, "MumbleTCP.BanList")
check(TextMessageMsg, "MumbleTCP.TextMessage")
check(PermissionDeniedMsg, "MumbleTCP.PermissionDenied")
check(AclMsg, "MumbleTCP.ACL")
check(QueryUsersMsg, "MumbleTCP.QueryUsers")
check(CryptSetupMsg, "MumbleTCP.CryptSetup")
check(ContextActionModifyMsg, "MumbleTCP.ContextActionModify")
check(ContextActionMsg, "MumbleTCP.ContextAction")
check(UserListMsg, "MumbleTCP.UserList")
check(VoiceTargetMsg, "MumbleTCP.VoiceTarget")
check(PermissionQueryMsg, "MumbleTCP.PermissionQuery")
check(CodecVersionMsg, "MumbleTCP.CodecVersion")
check(UserStatsMsg, "MumbleTCP.UserStats")
check(RequestBlobMsg, "MumbleTCP.RequestBlob")
check(ServerConfigMsg, "MumbleTCP.ServerConfig")
check(SuggestConfigMsg, "MumbleTCP.SuggestConfig")
check(PluginDataTransmissionMsg, "MumbleTCP.PluginDataTransmission")
check(AudioMsg, "MumbleUDP.Audio")
check(UdpPingMsg, "MumbleUDP.Ping")
vectors.del "MumbleTCP.UDPTunnel" # raw bytes on the wire, never protobuf
doAssert vectors.len == 0 # no message of the .proto files is missing

block wire_ids: # MumbleTCP.proto declaration order
  doAssert VersionMsg.msgType == tmVersion and ord(tmUdpTunnel) == 1
  doAssert UserStateMsg.msgType == tmUserState and ord(tmUserState) == 9
  doAssert PluginDataTransmissionMsg.msgType == tmPluginDataTransmission
  doAssert ord(tmPluginDataTransmission) == 26

block partial_update_stays_partial:
  let bytes = encode(UserStateMsg(session: some(7'u32), selfMute: some(true)))
  doAssert bytes == @[0x08'u8, 7, 0x48, 1]
  var m: UserStateMsg
  doAssert decode(bytes, m)
  doAssert m.channelId.isNone and m.name.isNone and m.mute.isNone

block required_and_defaults:
  var r: ChannelRemoveMsg
  doAssert not decode(@[], r) # required field missing
  var a: AclMsg
  doAssert decode(@[0x08'u8, 0], a) and a.inheritAcls # proto default is true
  doAssert decode(@[0x08'u8, 0, 0x22, 0], a) and a.acls[0].applyHere
  doAssert not decode(@[0x08'u8, 0, 0x1A, 0], a) # nested: group without name

block unknown_enum_and_bad_address:
  var p: RejectMsg
  doAssert decode(@[0x08'u8, 99], p) and p.kind == rtNone
  var b: BanListMsg
  doAssert not decode(@[0x0A'u8, 5, 0x0A, 1, 9, 0x10, 128], b) # 1-byte address

block tunnel:
  var t: UdpTunnelMsg
  doAssert decode(@[1'u8, 2, 3], t) and t.packet == @[1'u8, 2, 3]
  doAssert not decode(@[], t)
  doAssert toFrame(t) == @[0'u8, 1, 0, 0, 0, 3, 1, 2, 3]

block permissions:
  doAssert toMask({permWrite, permListen, permKick}) == 0x10801
  doAssert toPermissions(0xFFFF_FFFF'u32).toMask == 0x1F0FFF # upstream Perm::All

block key_material_is_not_printed:
  doAssert "99" notin $CryptSetupMsg(key: some(@[99'u8]))

block udp:
  doAssert toDatagram(UdpPingMsg(timestamp: 5)) == @[1'u8, 0x08, 5]
  doAssert encode(AudioMsg(direction: adClientToServer)) == @[0x08'u8, 0] # oneof zero
  doAssert encode(AudioMsg()).len == 0
  var a: AudioMsg
  # field 65537 (0x10001) must be skipped, not mistaken for field 1
  doAssert decode(@[0x88'u8, 0x80, 0x20, 7], a) and a.direction == adUnknown

block legacy_ping:
  let req = encodeRequest(LegacyPing(timestamp: 0x0102030405060708'u64))
  doAssert req == @[0'u8, 0, 0, 0, 1, 2, 3, 4, 5, 6, 7, 8]
  doAssert isLegacyPingRequest(req)
  let rep = LegacyPing(version: 0x010500, timestamp: 9, sessions: 1,
                       maxSessions: 100, maxBandwidth: 72000)
  doAssert parseLegacyPing(encodeReply(rep)).get == rep
  doAssert not isLegacyPingRequest(encodeReply(rep))
  for n in [0, 11, 13, 23, 25]: doAssert parseLegacyPing(newSeq[byte](n)).isNone
