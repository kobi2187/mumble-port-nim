## A small Mumble server: one channel, text and voice relay, no database.
##
##   server CERT.pem KEY.pem [PORT]
##
## Create a certificate for testing:
##   openssl req -x509 -newkey ec -pkeyopt ec_paramgen_curve:prime256v1 -nodes \
##     -days 365 -subj /CN=localhost -keyout key.pem -out cert.pem
##
## Port of upstream's ExampleServer, which only answers pings; this one relays.
## It is an example: there are no passwords or bans. Rate limits: unauthenticated
## pings (in `Peer`) and voice resync answers.

import std/[monotimes, options, os, strutils, tables, times]
import nimmumble

type
  User = ref object
    id: uint32
    name: string ## empty until authenticated
    hash: string
    conn: Connection
    ip: IP
    udp: Option[Endpoint] ## known once a packet from there decrypts
    crypt: VoiceCrypt
    lastResync: MonoTime

  Server* = ref object
    peer*: Peer
    log*: proc (line: string)
    users: OrderedTable[uint32, User] ## authenticated only
    lastId: uint32

const
  maxUsers = 100
  maxBandwidth = 128_000
  maxNameLen = 64
  maxTextLen = 5000
  root = 0'u32
  loopbackTarget = 31'u32 ## voice target meaning "send it back to me"
  welcome = "Welcome to the best server in the world!"
  serverVersion = initVersion(1, 5, 0)
  permissions = {permTraverse, permEnter, permSpeak, permTextMessage}

proc userCount*(s: Server): int = s.users.len

proc say(s: Server, u: User, text: string) =
  if s.log != nil: s.log("[#" & $u.id & "] " & text)

proc everyone(s: Server): seq[User] =
  ## A copy: sending can end a connection, which changes `users`.
  for u in s.users.values: result.add u

proc broadcast[T](s: Server, msg: T, exceptId = 0'u32) =
  for u in s.everyone:
    if u.id != exceptId: discard u.conn.send(msg)

func isValidName(name: string): bool =
  if name.len notin 1 .. maxNameLen or name != name.strip: return false
  for c in name:
    if c < ' ' or c == '\x7F': return false
  true

func stateOf(u: User): UserStateMsg =
  UserStateMsg(session: some(u.id), name: some(u.name), channelId: some(root),
               hash: if u.hash.len > 0: some(u.hash) else: none(string))

proc reject(u: User, kind: RejectType, reason: string) =
  discard u.conn.send(RejectMsg(kind: kind, reason: reason))
  u.conn.close()

proc authenticate(s: Server, u: User, m: AuthenticateMsg) =
  if u.name.len > 0: return # already in; a client may resend its tokens
  if not isValidName(m.username):
    u.reject(rtInvalidUsername, "Invalid user name")
    return
  for other in s.users.values:
    if cmpIgnoreCase(other.name, m.username) == 0:
      u.reject(rtUsernameInUse, "User name in use")
      return
  if s.users.len >= maxUsers:
    u.reject(rtServerFull, "Server is full")
    return
  u.name = m.username
  u.crypt = initVoiceCrypt()
  s.say(u, "is now " & escape(u.name))
  discard u.conn.send(u.crypt.setupMsg)
  discard u.conn.send(CodecVersionMsg(alpha: -2147483637, beta: 0, opus: true))
  discard u.conn.send(ChannelStateMsg(channelId: some(root), name: some("Root"),
    position: some(0'i32), isEnterRestricted: some(false), canEnter: some(true)))
  s.users[u.id] = u
  for other in s.everyone:
    if other.id != u.id: discard u.conn.send(stateOf(other))
  s.broadcast(stateOf(u))
  discard u.conn.send(ServerSyncMsg(session: some(u.id), maxBandwidth: maxBandwidth,
    welcomeText: welcome, permissions: permissions.toMask))
  discard u.conn.send(ServerConfigMsg(allowHtml: some(false),
    messageLength: some(uint32(maxTextLen)), maxUsers: some(uint32(maxUsers))))

proc sendVoice(s: Server, u: User, datagram: seq[byte]) =
  if u.udp.isSome:
    let packet = u.crypt.encrypt(datagram)
    if packet.len > 0: discard s.peer.sendUdp(u.udp.get, packet)
  else: discard u.conn.send(UdpTunnelMsg(packet: datagram))

proc fill(s: Server, ping: var UdpPingMsg) =
  if not ping.requestExtendedInformation: return
  ping.requestExtendedInformation = false
  ping.version = some(serverVersion)
  ping.userCount = uint32(s.users.len)
  ping.maxUserCount = maxUsers
  ping.maxBandwidthPerUser = maxBandwidth

proc handleVoice(s: Server, u: User, datagram: openArray[byte], tunneled: bool) =
  ## A decrypted UDP packet, or one that came through TCP.
  if datagram.len < 1: return
  case datagram[0]
  of uint8(ord(umAudio)):
    var audio: AudioMsg
    if not decode(datagram.toOpenArray(1, datagram.high), audio): return
    let relayed = toDatagram(AudioMsg(direction: adServerToClient, target: 0,
      senderSession: u.id, # never what the client claims
      frameNumber: audio.frameNumber, opusData: audio.opusData,
      isTerminator: audio.isTerminator))
    if audio.target == loopbackTarget: s.sendVoice(u, relayed)
    elif audio.target == 0:
      for other in s.everyone:
        if other.id != u.id: s.sendVoice(other, relayed)
  of uint8(ord(umPing)):
    var ping: UdpPingMsg
    if tunneled or not decode(datagram.toOpenArray(1, datagram.high), ping): return
    s.fill(ping)
    s.sendVoice(u, toDatagram(ping))
  else: discard

proc handleText(s: Server, u: User, m: sink TextMessageMsg) =
  if m.message.len notin 1 .. maxTextLen:
    discard u.conn.send(PermissionDeniedMsg(kind: dtTextTooLong))
    return
  let toRoot = root in m.channelId or root in m.treeId
  let targets = m.session
  m.actor = some(u.id) # never what the client claims
  for other in s.everyone:
    if other.id != u.id and (toRoot or other.id in targets): discard other.conn.send(m)

proc handleFrame(s: Server, u: User, f: TcpFrame) =
  template with(T: typedesc, body: untyped) =
    var m {.inject.}: T
    if decode(f.payload, m): body
    else: s.say(u, "sent a malformed " & $T)
  if f.msgType > uint16(high(TcpMessageType).ord): return # from a newer client
  let kind = TcpMessageType(f.msgType)
  case kind
  of tmVersion:
    with VersionMsg: s.say(u, "version " & $m.version & " " & escape(m.release))
  of tmAuthenticate:
    with AuthenticateMsg: s.authenticate(u, m)
  of tmPing:
    with PingMsg:
      discard u.conn.send(PingMsg(timestamp: m.timestamp, good: u.crypt.good,
                                  late: u.crypt.late, lost: u.crypt.lost))
  else:
    if u.name.len == 0: return # everything else is for authenticated users
    case kind
    of tmUdpTunnel: s.handleVoice(u, f.payload, tunneled = true)
    of tmTextMessage:
      with TextMessageMsg: s.handleText(u, m)
    of tmCryptSetup:
      with CryptSetupMsg:
        if m.clientNonce.isNone:
          # At most once a second: requests are cheap to send in bulk.
          if getMonoTime() - u.lastResync >= initDuration(seconds = 1):
            u.lastResync = getMonoTime()
            discard u.conn.send(u.crypt.resyncMsg)
        else: discard u.crypt.applyClientNonce(m)
    of tmPermissionQuery:
      with PermissionQueryMsg:
        discard u.conn.send(PermissionQueryMsg(channelId: m.channelId,
                                               permissions: permissions.toMask))
    else: discard

proc drop(s: Server, u: User, why: string) =
  s.say(u, why)
  if u.name.len > 0 and s.users.hasKey(u.id):
    s.users.del u.id
    s.broadcast(UserRemoveMsg(session: u.id))

proc accept(s: Server, c: Connection, from1: Endpoint): bool =
  inc s.lastId
  while s.lastId == 0 or s.users.hasKey(s.lastId): inc s.lastId
  let u = User(id: s.lastId, conn: c, ip: from1.ip)
  s.say(u, "connected from " & $from1)
  c.feedback.opened = proc () =
    let chain = c.peerChain
    if chain.len > 0: u.hash = chain[0].userHash.asString.toHex.toLowerAscii
    discard c.send(VersionMsg(version: serverVersion, release: "nimmumble example"))
  c.feedback.frame = proc (f: TcpFrame) = s.handleFrame(u, f)
  c.feedback.closed = proc () = s.drop(u, "closed")
  c.feedback.failed = proc (code: Code) = s.drop(u, "failed: " & $code)
  true

proc handleEncrypted(s: Server, peer: Endpoint, packet: seq[byte]) =
  ## Whose key opens it? Only users connected from that address are tried, so
  ## that a stranger's packets cost next to nothing.
  var plain: seq[byte]
  template tryUser(u: User) =
    if u.crypt.decrypt(packet, plain):
      u.udp = some(peer)
      s.handleVoice(u, plain, tunneled = false)
      return
  for u in s.everyone:
    if u.udp == some(peer): tryUser(u)
  for u in s.everyone:
    if u.udp != some(peer) and u.ip == peer.ip: tryUser(u)

proc newServer*(log: proc (line: string) = nil): Server =
  let s = Server(peer: newPeer(), log: log)
  s.peer.maxConnections = 2 * maxUsers
  s.peer.feedback.accepted = proc (c: Connection, peer: Endpoint): bool = s.accept(c, peer)
  s.peer.feedback.encrypted = proc (peer: Endpoint, packet: seq[byte]) =
    s.handleEncrypted(peer, packet)
  s.peer.maxPingsPerSecond = 100 # unauthenticated replies, in total (Peer's default)
  s.peer.feedback.ping = proc (peer: Endpoint, ping: UdpPingMsg) =
    var reply = ping
    s.fill(reply)
    discard s.peer.sendUdp(peer, toDatagram(reply))
  s.peer.feedback.legacyPing = proc (peer: Endpoint, ping: LegacyPing) =
    discard s.peer.sendUdp(peer, encodeReply(LegacyPing(version: serverVersion.blob32,
      timestamp: ping.timestamp, sessions: uint32(s.users.len), maxSessions: maxUsers,
      maxBandwidth: maxBandwidth)))
  s.peer.feedback.failed = proc (code: Code) =
    if s.log != nil: s.log("network error: " & $code)
  s

proc start*(s: Server, at: Endpoint, chain: CertChain, key: Key): Code =
  ## TCP and UDP on the same port, as the protocol requires.
  let ctx = initTlsContext(TlsConfig(role: trServer, chain: chain, key: key,
    policy: vpAcceptAny)) # clients have self-signed certificates or none
  result = s.peer.listenTcp(at, ctx)
  if result == Success:
    result = s.peer.bindUdp(initEndpoint(at.ip, s.peer.tcpEndpoint.port))

when isMainModule:
  if paramCount() notin 2 .. 3: quit "Usage: server CERT.pem KEY.pem [PORT]"
  let port = if paramCount() == 3: parseInt(paramStr(3)) else: 64738
  if port notin 0 .. 65535: quit "Invalid port"
  let s = newServer(proc (line: string) = echo line)
  let code = s.start(anyV6(Port(port)), parsePemChain(readFile(paramStr(1))),
                     parsePrivateKey(readFile(paramStr(2))))
  if code != Success: quit "Cannot start: " & $code
  echo "Listening on ", s.peer.tcpEndpoint
  while true: s.peer.poll()
