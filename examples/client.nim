## Connects to a Mumble server and plays a one-second tone to itself, over
## encrypted UDP or, when that is blocked, through TCP.
##
##   client IP PORT NAME [SERVER-FINGERPRINT]
##
## Without the server's SHA-256 fingerprint it only prints the one it was shown
## and stops. Compare that with what the server's owner tells you: accepting it
## unseen would let anybody on the network path pose as the server.

import std/[math, monotimes, options, os, strutils, times]
import nimmumble, nimmumble/opus

type
  Client* = ref object
    peer*: Peer
    conn*: Connection
    session*: Option[uint32] ## set once the server has let us in
    users*: seq[string]
    udpWorks*: bool
    voice*: proc (audio: AudioMsg)
    text*: proc (msg: TextMessageMsg)
    ended*: Option[string] ## why the connection is over
    crypt: VoiceCrypt
    server: Endpoint
    lastPing: MonoTime
    frame: uint64

const pingEvery = initDuration(seconds = 5)

proc handleVoice(c: Client, datagram: openArray[byte]) =
  if datagram.len == 0: return
  if datagram[0] == uint8(ord(umAudio)):
    var audio: AudioMsg
    if decode(datagram.toOpenArray(1, datagram.high), audio) and c.voice != nil:
      c.voice(audio)

proc sendPings(c: Client) =
  c.lastPing = getMonoTime()
  discard c.conn.send(PingMsg(timestamp: uint64(c.lastPing.ticks), good: c.crypt.good,
                              late: c.crypt.late, lost: c.crypt.lost))
  let packet = c.crypt.encrypt(toDatagram(UdpPingMsg(timestamp: uint64(c.lastPing.ticks))))
  if packet.len > 0: discard c.peer.sendUdp(c.server, packet)

proc handleFrame(c: Client, f: TcpFrame) =
  template with(T: typedesc, body: untyped) =
    var m {.inject.}: T
    if decode(f.payload, m): body
  if f.msgType > uint16(high(TcpMessageType).ord): return
  case TcpMessageType(f.msgType)
  of tmReject:
    with RejectMsg: c.ended = some("rejected: " & m.reason)
  of tmCryptSetup:
    with CryptSetupMsg:
      if c.crypt.apply(m): c.sendPings() # tells the server our UDP address
  of tmUserState:
    with UserStateMsg:
      if m.name.isSome: c.users.add m.name.get
  of tmServerSync:
    with ServerSyncMsg: c.session = m.session
  of tmTextMessage:
    with TextMessageMsg:
      if c.text != nil: c.text(m)
  of tmUdpTunnel: c.handleVoice(f.payload)
  else: discard

proc connect*(server: Endpoint, name: string, tls: sink TlsConfig): Client =
  ## Check `ended`, then call `poll` in a loop.
  let c = Client(peer: newPeer(), server: server, lastPing: getMonoTime())
  var (code, socket) = connectTcp(server)
  if code != Success:
    c.ended = some("cannot connect: " & $code)
    return c
  c.conn = newConnection(move socket, initTlsContext(tls))
  c.conn.feedback.opened = proc () =
    discard c.conn.send(VersionMsg(version: initVersion(1, 5, 0), release: "nimmumble example",
                                   os: hostOS))
    discard c.conn.send(AuthenticateMsg(username: name, opus: true))
  c.conn.feedback.frame = proc (f: TcpFrame) = c.handleFrame(f)
  c.conn.feedback.closed = proc () =
    if c.ended.isNone: c.ended = some("closed")
  c.conn.feedback.failed = proc (code: Code) = c.ended = some("failed: " & $code)
  c.peer.feedback.encrypted = proc (peer: Endpoint, packet: seq[byte]) =
    var plain: seq[byte]
    if peer == c.server and c.crypt.decrypt(packet, plain):
      c.udpWorks = true
      c.handleVoice(plain)
  code = c.peer.bindUdp(anyV6())
  if code == Success: code = c.peer.add(c.conn)
  if code != Success and c.ended.isNone: c.ended = some("cannot start: " & $code)
  c

proc poll*(c: Client, timeoutMs: int) =
  c.peer.poll(timeoutMs)
  if c.session.isSome and getMonoTime() - c.lastPing > pingEvery: c.sendPings()
  # Voice stopped decrypting (e.g. after a long loss): ask for the server's nonce.
  if c.udpWorks and c.crypt.resyncDue(): discard c.conn.send(CryptSetupMsg())

proc sendVoice*(c: Client, opusData: seq[byte], target = 0'u32, last = false) =
  ## One 10 ms unit per frame number; packets here hold 20 ms.
  let datagram = toDatagram(AudioMsg(direction: adClientToServer, target: target,
    frameNumber: c.frame, opusData: opusData, isTerminator: last))
  c.frame += 2
  if c.udpWorks:
    let packet = c.crypt.encrypt(datagram)
    if packet.len > 0: discard c.peer.sendUdp(c.server, packet)
  else: discard c.conn.send(UdpTunnelMsg(packet: datagram))

proc showFingerprint(server: Endpoint) =
  var (code, socket) = connectTcp(server)
  if code != Success: quit "Cannot connect: " & $code
  let peer = newPeer()
  let conn = newConnection(move socket, initTlsContext(
    TlsConfig(role: trClient, policy: vpAcceptAny))) # nothing is sent to it
  conn.feedback.opened = proc () =
    echo "Server fingerprint: ", conn.peerChain[0].fingerprint.asString.toHex
    echo "If it is the right one, pass it as the last argument."
    conn.close()
  discard peer.add(conn)
  while conn.state != csEnded: peer.poll()

proc playTone(c: Client) =
  const
    frameLen = 960 # 20 ms at 48 kHz
    frames = 50
  var encoder: OpusEncoder
  var decoder: OpusDecoder
  if encoder.init(1, 48000, opVoip) != Success or decoder.init(1) != Success:
    quit "Opus is unavailable"
  var heard = 0
  var energy = 0.0
  c.voice = proc (audio: AudioMsg) =
    var pcm: array[5760, float32]
    let n = decoder.decode(audio.opusData, pcm)
    if n > 0:
      inc heard
      for i in 0 ..< n: energy += pcm[i] * pcm[i] / float(n)
  var next = getMonoTime()
  for f in 0 ..< frames:
    var pcm: array[frameLen, float32]
    for i, s in pcm.mpairs: s = 0.3 * sin(2 * PI * 440 * float(f * frameLen + i) / 48000)
    var packet: array[1000, byte]
    let n = encoder.encode(pcm, packet)
    if n > 0: c.sendVoice(@(packet.toOpenArray(0, n - 1)), target = 31, last = f == frames - 1)
    next = next + initDuration(milliseconds = 20)
    while getMonoTime() < next:
      c.poll(int(max(0, (next - getMonoTime()).inMilliseconds)))
  for _ in 0 ..< 10: c.poll(50)
  echo "Heard ", heard, " of ", frames, " packets back over ",
    (if c.udpWorks: "UDP" else: "TCP"), ", level ",
    formatFloat(sqrt(energy / float(max(heard, 1))), ffDecimal, 3)

when isMainModule:
  if paramCount() notin 3 .. 4: quit "Usage: client IP PORT NAME [SERVER-FINGERPRINT]"
  let port = parseInt(paramStr(2))
  if port notin 1 .. 65535: quit "Invalid port"
  let server = initEndpoint(parseIpAddress(paramStr(1)), Port(port))
  if paramCount() == 3: showFingerprint(server)
  else:
    let pin = toBytes(parseHexStr(paramStr(4)))
    let c = connect(server, paramStr(3), TlsConfig(role: trClient, policy: vpPinned, pinned: @[pin]))
    let deadline = getMonoTime() + initDuration(seconds = 15)
    while c.ended.isNone and (c.session.isNone or not c.udpWorks) and getMonoTime() < deadline:
      c.poll(50)
    if c.ended.isSome: quit c.ended.get
    if c.session.isNone: quit "No answer from the server"
    echo "Joined as #", c.session.get, " with ", c.users.join(", ")
    c.playTone()
    c.conn.close()
