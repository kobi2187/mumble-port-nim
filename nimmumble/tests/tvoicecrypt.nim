import std/[assertions, monotimes, options, strutils, times]
import nimmumble/[message, types, voicecrypt]

proc pair(): (VoiceCrypt, VoiceCrypt) =
  result[0] = initVoiceCrypt()
  doAssert result[1].apply(result[0].setupMsg)

proc open(v: var VoiceCrypt, packet: seq[byte]): string =
  var plain: seq[byte]
  if v.decrypt(packet, plain): asString(plain) else: "REJECTED"

block both_directions_across_counter_wraps:
  var (server, client) = pair()
  for i in 0 ..< 1000: # carries into the second nonce byte several times
    doAssert server.open(client.encrypt(toBytes("up" & $i))) == "up" & $i
    doAssert client.open(server.encrypt(toBytes("down" & $i))) == "down" & $i
  doAssert (server.good, server.late, server.lost) == (1000'u32, 0'u32, 0'u32)

block carry_through_every_byte: # both nonces about to overflow completely
  var server = initVoiceCrypt()
  var m = server.setupMsg
  let full = some(newSeq[byte](16))
  var ff = newSeq[byte](16)
  for b in ff.mitems: b = 0xFF
  m.clientNonce = some(ff)
  var client: VoiceCrypt
  doAssert client.apply(m) and server.applyClientNonce(CryptSetupMsg(clientNonce: some(ff)))
  let a = client.encrypt(toBytes("a")) # nonce 0
  let b = client.encrypt(toBytes("b"))
  doAssert client.setupMsg.serverNonce == some(@[1'u8] & full.get[1 .. ^1])
  doAssert server.open(b) == "b" and server.open(a) == "a" # borrow back past zero

block loss_and_reordering:
  for start in 0 ..< 256: # every position relative to the wrap
    var (server, client) = pair()
    for _ in 0 ..< start: discard server.open(client.encrypt([]))
    var packets: seq[seq[byte]]
    for i in 0 .. 40: packets.add client.encrypt(toBytes($i))
    doAssert server.open(packets[0]) == "0"
    doAssert server.open(packets[35]) == "35"
    doAssert server.lost == 34
    doAssert server.open(packets[5]) == "REJECTED"  # 30 late: too old
    doAssert server.open(packets[6]) == "6"         # 29 late
    doAssert server.open(packets[34]) == "34"
    doAssert (server.late, server.lost) == (2'u32, 32'u32)
    for i in [0, 6, 34, 35]: doAssert server.open(packets[i]) == "REJECTED" # replays
    doAssert server.open(packets[36]) == "36"
    for i in [6, 34, 35, 36]: doAssert server.open(packets[i]) == "REJECTED"

block forgeries_change_nothing:
  var (server, client) = pair()
  let good = client.encrypt(toBytes("hello"))
  for i in 0 ..< good.len:
    var bad = good
    bad[i] = bad[i] xor 0x10
    doAssert server.open(bad) == "REJECTED"
  for n in 0 ..< good.len: doAssert server.open(good[0 ..< n]) == "REJECTED"
  doAssert server.good == 0 and server.open(good) == "hello"
  var (stranger, _) = pair()
  doAssert stranger.open(client.encrypt(toBytes("x"))) == "REJECTED"

block resync:
  var (server, client) = pair()
  var old: seq[seq[byte]]
  for _ in 0 ..< 200: old.add server.encrypt(toBytes("lost"))
  doAssert client.open(server.encrypt(toBytes("x"))) == "REJECTED" # hopeless
  doAssert client.apply(server.resyncMsg)
  doAssert client.open(old[^1]) == "REJECTED" # nothing from before the resync
  doAssert client.open(server.encrypt(toBytes("y"))) == "y"

block bad_input:
  var v: VoiceCrypt
  doAssert not v.isReady and v.encrypt([1'u8]).len == 0 and v.open(@[1'u8, 2, 3, 4, 5]) == "REJECTED"
  doAssert not v.apply(CryptSetupMsg())
  doAssert not v.apply(CryptSetupMsg(serverNonce: some(newSeq[byte](16)))) # resync before setup
  doAssert not v.applyClientNonce(CryptSetupMsg(clientNonce: some(newSeq[byte](16))))
  let ok = initVoiceCrypt().setupMsg
  for i in 0 .. 2:
    for n in [0, 15, 17]:
      var m = ok
      case i
      of 0: m.key = some(newSeq[byte](n))
      of 1: m.clientNonce = some(newSeq[byte](n))
      else: m.serverNonce = some(newSeq[byte](n))
      doAssert not v.apply(m) and not v.isReady
  var (_, client) = pair()
  doAssert client.encrypt(newSeq[byte](1020)).len == maxVoicePacket
  doAssert client.encrypt(newSeq[byte](1021)).len == 0
  doAssert "key" notin toLowerAscii($client)

block resync_requests_after_a_long_loss:
  # Past 127 lost packets the one-byte counter cannot be rebuilt; the client
  # then asks the server for its nonce, rarely enough not to be a lever.
  var (server, client) = pair()
  let t0 = getMonoTime()
  doAssert not client.resyncDue(t0) # just set up
  for _ in 0 ..< 200: discard server.encrypt(toBytes("lost"))
  let late = server.encrypt(toBytes("x"))
  doAssert client.open(late) == "REJECTED"
  let s = initDuration(seconds = 1)
  doAssert not client.resyncDue(t0 + 4 * s) # not yet 5 s without voice
  doAssert client.resyncDue(t0 + 6 * s)
  doAssert not client.resyncDue(t0 + 7 * s) # asked already
  doAssert not client.resyncDue(t0 + 10 * s)
  doAssert client.resyncDue(t0 + 12 * s) # once per 5 s at most
  doAssert client.apply(server.resyncMsg)
  doAssert client.open(server.encrypt(toBytes("back"))) == "back"
  doAssert not client.resyncDue(getMonoTime() + 4 * s) # voice flows again

block resync_never_due_without_a_key:
  var v: VoiceCrypt
  doAssert not v.resyncDue(getMonoTime() + initDuration(hours = 1))
