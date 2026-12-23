## Sockets, Connection and Peer over loopback.
import std/[assertions, monotimes, options, os, posix, times]
import nimmumble/[cert, connection, endpoint, ip, key, message, pack, peer, socket, tls,
  types, udpmessage]
import ./certutil

requireOpenssl()
selfSigned("server")
selfSigned("client")
let serverChain = parsePemChain(load"server.crt")
let clientChain = parsePemChain(load"client.crt")
let serverKey = parsePrivateKey(load"server.key")
let clientKey = parsePrivateKey(load"client.key")

let loop4 = initEndpoint(parseIpAddress("127.0.0.1"), Port(0))
let loop6 = initEndpoint(parseIpAddress("::1"), Port(0))

proc serverCtx(): TlsContext = initTlsContext(TlsConfig(role: trServer, chain: serverChain,
  key: serverKey, policy: vpAcceptAny))
proc clientCtx(): TlsContext = initTlsContext(TlsConfig(role: trClient, chain: clientChain,
  key: clientKey, policy: vpPinned, pinned: @[serverChain[0].fingerprint]))

template until(peers: openArray[Peer], cond: untyped) =
  let deadline = getMonoTime() + initDuration(seconds = 10)
  while not cond:
    doAssert getMonoTime() < deadline, "timed out: " & astToStr(cond)
    for p in peers: p.poll(5)

proc openFds(): int =
  for _ in walkDir("/proc/self/fd"): inc result

proc dial(p: Peer, feedback: ConnectionFeedback): Connection =
  var (code, s) = connectTcp(initEndpoint(loop4.ip, p.tcpEndpoint.port))
  doAssert code == Success
  newConnection(s, clientCtx(), feedback = feedback)

block empty_socket_is_not_stdin:
  block:
    var s: Socket
    doAssert not s.isValid and s.handle == -1
  doAssert fcntl(0, F_GETFD) != -1

let fdsBefore = openFds()

block endpoints_and_errors:
  let (code, l) = listenTcp(loop6)
  doAssert code == Success and l.localEndpoint.ip == loop6.ip
  doAssert l.localEndpoint.port != Port(0)
  doAssert listenTcp(l.localEndpoint).code == Busy # address in use
  doAssert connectTcp(l.localEndpoint).code == Success
  let port = l.localEndpoint.port
  block: # nobody listens on a just-closed port
    var (_, tmp) = listenTcp(loop4)
    let e = tmp.localEndpoint
    tmp.close()
    doAssert connectTcp(e).code == Refuse
  doAssert port != Port(0)

block echo_over_tls:
  var served, got: seq[TextMessageMsg]
  var serverSide: Connection
  var opened, closed: int
  let server = newPeer()
  server.feedback.accepted = proc (c: Connection, peer: Endpoint): bool =
    doAssert peer.ip == loop4.ip # plain IPv4, not ::ffff:127.0.0.1
    serverSide = c
    c.feedback.opened = proc () =
      inc opened
      doAssert c.peerChain == clientChain
    c.feedback.frame = proc (f: TcpFrame) =
      var m: TextMessageMsg
      doAssert f.msgType == uint16(ord(tmTextMessage)) and decode(f.payload, m)
      served.add m
      doAssert c.send(m) == Success
    c.feedback.closed = proc () = inc closed
    true
  doAssert server.listenTcp(loop4, serverCtx()) == Success
  let client = newPeer()
  let c = dial(server, ConnectionFeedback())
  c.feedback.opened = proc () =
    doAssert c.peerChain == serverChain
    for i in 0'u32 ..< 200: # far more than one read's worth in total
      doAssert c.send(TextMessageMsg(session: @[i], message: 'x'.repeat(5000))) == Success
  c.feedback.frame = proc (f: TcpFrame) =
    var m: TextMessageMsg
    doAssert decode(f.payload, m)
    got.add m
  c.feedback.failed = proc (code: Code) = doAssert false, $code
  doAssert c.send(TextMessageMsg()) == Init # too early
  doAssert client.add(c) == Success
  doAssert client.add(c) == Invalid # twice
  until([server, client], got.len == 200)
  doAssert got == served
  for i, m in got: doAssert m.session == @[uint32(i)] # in order
  c.close()
  doAssert c.send(TextMessageMsg()) == Disconnect
  until([server, client], closed == 1 and server.connectionCount == 0 and
                          client.connectionCount == 0)
  doAssert opened == 1 and serverSide.state == csEnded
  serverSide.release() # harmless after the peer did it
  server.close()
  client.close()

block refused_and_wrong_pin:
  let server = newPeer()
  var accept = false
  var failures: seq[Code]
  server.feedback.accepted = proc (c: Connection, peer: Endpoint): bool = accept
  doAssert server.listenTcp(loop4, serverCtx()) == Success
  let client = newPeer()
  let c = dial(server, ConnectionFeedback(failed: proc (code: Code) = failures.add code))
  doAssert client.add(c) == Success
  until([server, client], failures.len == 1)
  accept = true
  var (_, s) = connectTcp(initEndpoint(loop4.ip, server.tcpEndpoint.port))
  let wrong = initTlsContext(TlsConfig(role: trClient, policy: vpPinned,
                                       pinned: @[clientChain[0].fingerprint]))
  let c2 = newConnection(move s, wrong, feedback = ConnectionFeedback(
    opened: (proc () = doAssert false), failed: (proc (code: Code) = failures.add code)))
  doAssert client.add(c2) == Success
  until([server, client], failures.len == 2 and server.connectionCount == 0)
  doAssert failures[1] == Ssl
  server.close()
  client.close()

proc rawClient(p: Peer): Socket =
  var (code, s) = connectTcp(initEndpoint(loop4.ip, p.tcpEndpoint.port))
  doAssert code == Success
  s

block hostile_clients:
  var ended: seq[Code]
  let server = newPeer()
  server.limits.handshakeMs = 300
  server.maxConnections = 3
  server.feedback.accepted = proc (c: Connection, peer: Endpoint): bool =
    c.feedback.failed = proc (code: Code) = ended.add code
    true
  doAssert server.listenTcp(loop4, serverCtx()) == Success
  block silent: # never sends anything
    let s = rawClient(server)
    until([server], ended == @[Timeout])
  block garbage:
    let s = rawClient(server)
    var n: int
    discard s.send(toBytes("GET / HTTP/1.1\r\n\r\n"), n)
    until([server], ended.len == 2)
    doAssert ended[1] == Ssl
  block vanishes: # disconnects during the handshake
    block:
      let s = rawClient(server)
    until([server], ended.len == 3)
  block flood:
    var socks: array[8, Socket]
    for s in socks.mitems: s = rawClient(server)
    until([server], server.connectionCount == 3)
    for _ in 0 ..< 5: server.poll(5)
    doAssert server.connectionCount == 3 # the rest is turned away
  server.close()

proc openPair(limits = ConnectionLimits(), onServer: ConnectionFeedback):
    tuple[server, client: Peer, s, c: Connection] =
  let server = newPeer()
  server.limits = limits
  var s: Connection
  server.feedback.accepted = proc (c: Connection, peer: Endpoint): bool =
    c.feedback = onServer
    s = c
    true
  doAssert server.listenTcp(loop4, serverCtx()) == Success
  let client = newPeer()
  let c = dial(server, ConnectionFeedback())
  doAssert client.add(c) == Success
  until([server, client], s != nil and s.state == csOpen and c.state == csOpen)
  (server, client, s, c)

block oversized_message_ends_connection:
  var codes: seq[Code]
  let (server, client, s, c) = openPair(onServer = ConnectionFeedback(
    failed: proc (code: Code) = codes.add code))
  doAssert c.sendFrame(@[0'u8, 1, 0xFF, 0xFF, 0xFF, 0xFF]) == Success
  until([server, client], codes.len == 1)
  doAssert codes == @[Invalid] and s.state == csEnded
  server.close(); client.close()

block large_message_is_skipped_not_fatal:
  # Over maxPayload but within Mumble's 8 MiB (e.g. a big image message relayed
  # by a real server): dropped, and the next message still arrives.
  var skipped: seq[(uint16, int)]
  var got: seq[uint16]
  var codes: seq[Code]
  let (server, client, s, c) = openPair(onServer = ConnectionFeedback(
    skipped: (proc (t: uint16, size: int) = skipped.add (t, size)),
    frame: (proc (f: TcpFrame) = got.add f.msgType),
    failed: (proc (code: Code) = codes.add code)))
  doAssert c.sendFrame(encodeTcp(11, newSeq[byte](200_000), maxPayload = 200_000)) == Success
  doAssert c.send(TextMessageMsg(message: "after")) == Success
  until([server, client], got.len == 1)
  doAssert skipped == @[(11'u16, 200_000)] and got == @[uint16(ord(tmTextMessage))]
  doAssert codes.len == 0 and s.state == csOpen
  server.close(); client.close()

block slow_reader_is_dropped: # and never blocks the sender
  var codes: seq[Code]
  var limits = ConnectionLimits()
  limits.maxQueued = 1_000_000
  let (server, client, s, c) = openPair(limits, ConnectionFeedback(
    failed: proc (code: Code) = codes.add code))
  let start = getMonoTime()
  let blob = UdpTunnelMsg(packet: newSeq[byte](60_000))
  var sent = 0
  while s.send(blob) == Success: # the client is not polled, so nobody reads
    inc sent
    doAssert sent < 1000
  doAssert codes == @[Memory] and getMonoTime() - start < initDuration(seconds = 5)
  server.close(); client.close()

block backlog_drains_through_poll:
  var bytes = 0
  let (server, client, s, c) = openPair(onServer = ConnectionFeedback())
  c.feedback.frame = proc (f: TcpFrame) = bytes += f.payload.len
  var queued = 0
  while not s.wantsWrite: # fill the socket until something must wait
    doAssert s.send(UdpTunnelMsg(packet: newSeq[byte](60_000))) == Success
    queued += 60_000
  until([server, client], bytes == queued and not s.wantsWrite)
  server.close(); client.close()

block idle_timeout:
  var codes: seq[Code]
  var limits = ConnectionLimits()
  limits.idleMs = 300
  let (server, client, s, c) = openPair(limits, ConnectionFeedback(
    failed: proc (code: Code) = codes.add code))
  for _ in 0 ..< 5: # activity keeps it open
    discard c.send(PingMsg(timestamp: 1))
    sleep 100
    client.poll(0); server.poll(5)
  doAssert codes.len == 0
  until([server, client], codes == @[Timeout])
  server.close(); client.close()

block close_inside_callback:
  var s: Connection
  var frames, closed = 0
  var feedback: ConnectionFeedback
  feedback.frame = proc (f: TcpFrame) =
    inc frames
    s.release()
  feedback.closed = proc () = inc closed
  let (server, client, s2, c) = openPair(onServer = feedback)
  s = s2
  doAssert c.send(PingMsg()) == Success and c.send(PingMsg()) == Success
  until([server, client], server.connectionCount == 0 and client.connectionCount == 0)
  doAssert frames == 1 and closed == 1 # nothing is delivered after the end
  server.close(); client.close()

block udp:
  var pings: seq[UdpPingMsg]
  var legacy: seq[LegacyPing]
  var packets: seq[seq[byte]]
  let a = newPeer()
  let b = newPeer()
  b.feedback.ping = proc (peer: Endpoint, m: UdpPingMsg) = pings.add m
  b.feedback.legacyPing = proc (peer: Endpoint, m: LegacyPing) = legacy.add m
  b.feedback.encrypted = proc (peer: Endpoint, p: seq[byte]) = packets.add p
  b.feedback.failed = proc (code: Code) = doAssert false, $code
  doAssert a.sendUdp(loop4, @[1'u8]) == Init
  doAssert a.bindUdp(loop4) == Success and b.bindUdp(loop4) == Success
  doAssert b.bindUdp(loop4) == Busy
  let dst = initEndpoint(loop4.ip, b.udpEndpoint.port)
  let ping = UdpPingMsg(timestamp: 77, requestExtendedInformation: true)
  doAssert a.sendUdp(dst, toDatagram(ping)) == Success
  doAssert a.sendUdp(dst, encodeRequest(LegacyPing(timestamp: 5))) == Success
  doAssert a.sendUdp(dst, newSeq[byte](0)) == Success      # empty: ignored
  doAssert a.sendUdp(dst, newSeq[byte](5000)) == Success   # oversized: dropped
  doAssert a.sendUdp(dst, @[1'u8, 0x78, 1, 9]) == Success  # ping byte, not a ping
  doAssert a.sendUdp(dst, @[200'u8, 1, 2]) == Success
  until([b], packets.len == 2)
  doAssert pings == @[ping] and legacy == @[LegacyPing(timestamp: 5)]
  doAssert packets == @[@[1'u8, 0x78, 1, 9], @[200'u8, 1, 2]]
  a.close(); b.close()

block unauthenticated_pings_are_rate_limited:
  # Replies are larger than requests and sources can be forged, so the total
  # is capped: a flood cannot turn the server into an amplifier.
  var pings = 0
  var packets = 0
  let a = newPeer()
  let b = newPeer()
  b.maxPingsPerSecond = 20
  b.feedback.ping = proc (peer: Endpoint, m: UdpPingMsg) = inc pings
  b.feedback.legacyPing = proc (peer: Endpoint, m: LegacyPing) = inc pings
  b.feedback.encrypted = proc (peer: Endpoint, p: seq[byte]) = inc packets
  doAssert a.bindUdp(loop4) == Success and b.bindUdp(loop4) == Success
  let dst = initEndpoint(loop4.ip, b.udpEndpoint.port)
  for i in 0 ..< 100:
    discard a.sendUdp(dst, toDatagram(UdpPingMsg(timestamp: uint64(i + 1))))
    discard a.sendUdp(dst, encodeRequest(LegacyPing(timestamp: uint64(i))))
  discard a.sendUdp(dst, @[200'u8, 1, 2]) # other traffic is not counted
  until([b], packets == 1)
  for _ in 0 ..< 5: b.poll(5)
  doAssert pings in 20 .. 22, $pings # a burst of one second's worth, then dropped
  sleep(500)
  discard a.sendUdp(dst, toDatagram(UdpPingMsg(timestamp: 1)))
  let before = pings
  until([b], pings > before) # refilled over time
  a.close(); b.close()

block wakeup_from_another_thread:
  let p = newPeer()
  var t: Thread[ptr Peer]
  var handle = p
  createThread(t, proc (p: ptr Peer) {.thread.} =
    sleep 100
    {.cast(gcsafe).}: p[].wakeup(), addr handle)
  let start = getMonoTime()
  p.poll(5000)
  doAssert getMonoTime() - start < initDuration(seconds = 3)
  joinThread(t)
  p.close()

block bad_server_context:
  let p = newPeer()
  doAssert p.listenTcp(loop4, TlsContext()) == Init
  doAssert p.listenTcp(loop4, clientCtx()) == Init
  p.close()

GC_fullCollect()
doAssert openFds() == fdsBefore, $openFds() & " vs " & $fdsBefore # nothing leaked
