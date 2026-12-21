## The example server and client together, over loopback TLS and UDP.
import std/dynlib
if loadLib("libopus.so.0") == nil: # the client example uses it
  echo "SKIP: libopus unavailable"
  quit 0

import std/[assertions, monotimes, options, random, times]
import nimmumble
import ../../examples/[client, server]
import ./certutil except load

requireOpenssl()
selfSigned("server")
selfSigned("alice")
let serverChain = parsePemChain(certutil.load"server.crt")
let aliceChain = parsePemChain(certutil.load"alice.crt")
let loop4 = parseIpAddress("127.0.0.1")

proc main() =
  ## A proc, because closures capture its variables. Those of a module-level
  ## block are globals, gone when the block ends while callbacks still use them.
  let srv = newServer()
  doAssert srv.start(initEndpoint(loop4, Port(0)), serverChain,
                     parsePrivateKey(certutil.load"server.key")) == Success
  let address = srv.peer.tcpEndpoint
  doAssert srv.peer.udpEndpoint == address

  var clients: seq[Client]
  template until(cond: untyped) =
    let deadline = getMonoTime() + initDuration(seconds = 10)
    while not cond:
      doAssert getMonoTime() < deadline, "timed out: " & astToStr(cond)
      srv.peer.poll(2)
      for c in clients: c.poll(2)

  proc settle() = # one thread and loopback: what is in flight is already queued
    for _ in 0 ..< 20:
      srv.peer.poll(1)
      for c in clients: c.poll(0)

  proc join(name: string, chain: CertChain = @[], key = Key()): Client =
    result = connect(address, name, TlsConfig(role: trClient, chain: chain, key: key,
      policy: vpPinned, pinned: @[serverChain[0].fingerprint]))
    doAssert result.ended.isNone, result.ended.get
    clients.add result

  let alice = join("alice", aliceChain, parsePrivateKey(certutil.load"alice.key"))
  until alice.session.isSome and alice.udpWorks
  let bob = join("bob")
  until bob.session.isSome and bob.udpWorks
  let carol = join("carol")
  carol.peer.closeUdp() # as behind a firewall
  until carol.session.isSome

  block everyone_is_announced:
    settle()
    doAssert srv.userCount == 3
    doAssert alice.users == @["alice", "bob", "carol"]
    doAssert carol.users.len == 3 and "alice" in carol.users and "bob" in carol.users

  block voice_reaches_the_others_by_udp_and_tcp:
    var heard: array[3, seq[AudioMsg]]
    alice.voice = proc (a: AudioMsg) = heard[0].add a
    bob.voice = proc (a: AudioMsg) = heard[1].add a
    carol.voice = proc (a: AudioMsg) = heard[2].add a
    alice.sendVoice(toBytes("opus1"))
    carol.sendVoice(toBytes("opus2"), last = true) # through TCP
    until heard[0].len == 1 and heard[1].len == 2 and heard[2].len == 1
    settle()
    doAssert heard[0].len == 1 and heard[1].len == 2 and heard[2].len == 1 # no echo
    doAssert heard[2][0].opusData == toBytes("opus1")
    doAssert heard[2][0].senderSession == alice.session.get
    doAssert heard[2][0].direction == adServerToClient
    doAssert heard[0][0].opusData == toBytes("opus2") and heard[0][0].isTerminator
    doAssert heard[0][0].senderSession == carol.session.get

  block text_carries_the_true_sender:
    var got: seq[TextMessageMsg]
    bob.text = proc (m: TextMessageMsg) = got.add m
    doAssert alice.conn.send(TextMessageMsg(actor: some(bob.session.get), channelId: @[0'u32],
                                            message: "hi")) == Success
    doAssert carol.conn.send(TextMessageMsg(session: @[bob.session.get], message: "you")) == Success
    doAssert carol.conn.send(TextMessageMsg(session: @[alice.session.get], message: "not you")) == Success
    settle()
    until got.len == 2
    for m in got:
      doAssert m.actor == some(if m.message == "hi": alice.session.get else: carol.session.get)

  block duplicate_and_bad_names:
    for name in ["ALICE", "", " x", "a\nb", 'x'.repeat(65)]:
      let c = join(name)
      until c.ended.isSome
      doAssert c.ended.get.startsWith("rejected"), c.ended.get
      discard clients.pop
    settle()
    doAssert srv.userCount == 3

  block pings_from_strangers:
    var replies: seq[UdpPingMsg]
    var legacy: seq[seq[byte]]
    let p = newPeer()
    p.feedback.ping = proc (peer: Endpoint, m: UdpPingMsg) = replies.add m
    p.feedback.encrypted = proc (peer: Endpoint, d: seq[byte]) = legacy.add d
    doAssert p.bindUdp(initEndpoint(loop4, Port(0))) == Success
    discard p.sendUdp(address, toDatagram(UdpPingMsg(timestamp: 9, requestExtendedInformation: true)))
    discard p.sendUdp(address, encodeRequest(LegacyPing(timestamp: 8)))
    until (p.poll(2); replies.len == 1 and legacy.len == 1)
    doAssert replies[0].timestamp == 9 and replies[0].userCount == 3
    let l = parseLegacyPing(legacy[0]).get
    doAssert l.timestamp == 8 and l.sessions == 3
    p.close()

  block unauthenticated_users_can_do_nothing:
    var got = 0
    bob.text = proc (m: TextMessageMsg) = inc got
    var (code, s) = connectTcp(address)
    doAssert code == Success
    let peer = newPeer()
    let c = newConnection(move s, initTlsContext(TlsConfig(role: trClient, policy: vpAcceptAny)))
    discard peer.add(c)
    until (peer.poll(2); c.state == csOpen)
    doAssert c.send(TextMessageMsg(channelId: @[0'u32], message: "spam")) == Success
    for _ in 0 ..< 5: (peer.poll(2); settle())
    doAssert got == 0 and srv.userCount == 3
    peer.close()

  block garbage_does_not_hurt_the_server:
    var rng = initRand(42)
    proc junk(n: int): seq[byte] =
      for _ in 0 ..< n: result.add byte(rng.rand(255))
    let mallory = join("mallory")
    until mallory.session.isSome
    for i in 0 ..< 2000:
      let kind = uint16(rng.rand(30))
      if kind == uint16(ord(tmCryptSetup)): continue # would only cut off mallory's UDP
      if mallory.conn.sendFrame(encodeTcp(kind, junk(rng.rand(60)))) != Success: break
      discard mallory.peer.sendUdp(address, junk(rng.rand(80)))
      mallory.sendVoice(junk(rng.rand(900)))
      if i mod 50 == 0: settle()
    settle()
    mallory.conn.close()
    discard clients.pop
    until srv.userCount == 3
    var heard = 0
    bob.voice = proc (a: AudioMsg) = inc heard
    alice.sendVoice(toBytes("still here"))
    until heard >= 1

  block leaving:
    carol.conn.close()
    until srv.userCount == 2
    bob.conn.close()
    until srv.userCount == 1

main()
