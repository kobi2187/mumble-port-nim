## Event loop over TCP connections and a UDP socket (port of `mumble::Peer`).
##
## Upstream runs its own threads and calls back from them. Here nothing runs
## until `poll`, and every callback happens inside it, on the calling thread:
## no locks, and no reference-counted objects shared between threads. Run the
## loop in a thread of your own if needed; only `wakeup` may be called from
## another one.

import std/[monotimes, selectors, tables, times]
from std/nativesockets import SocketHandle
import ./[connection, endpoint, socket, tls, types, udpmessage]

type
  PeerFeedback* = object
    ## Any of these may be nil.
    accepted*: proc (c: Connection, peer: Endpoint): bool
      ## A client connected: set `c.feedback` and return true, or refuse it.
    ping*: proc (peer: Endpoint, ping: UdpPingMsg) ## unencrypted UDP ping
    legacyPing*: proc (peer: Endpoint, ping: LegacyPing) ## a 12-byte request
    encrypted*: proc (peer: Endpoint, packet: seq[byte])
      ## Any other datagram. `peer` can be forged until it decrypts.
    failed*: proc (code: Code) ## listener or UDP trouble; the loop goes on

  SourceKind = enum skWake, skListener, skUdp, skConnection

  Peer* = ref object
    feedback*: PeerFeedback
    limits*: ConnectionLimits ## for accepted connections
    maxConnections*: int = 1000
    maxPingsPerSecond*: int = 100
      ## Unauthenticated pings passed to `ping`/`legacyPing`, in total; the rest
      ## are dropped. Their replies are larger and their sources can be forged,
      ## so without a cap the server amplifies floods aimed at others. 0: none.
    selector: Selector[SourceKind]
    wake: SelectEvent
    listener, udp: Socket
    serverCtx: TlsContext
    connections: Table[int, Connection]
    writing: Table[int, bool] ## write interest currently registered
    listenerPausedUntil: MonoTime
    listenerPaused: bool
    pingTokens: float
    pingRefilled: MonoTime

const
  maxDatagram = 2048     ## Mumble packets stay below 1024
  datagramsPerPoll = 256 ## then give TCP a turn
  acceptsPerPoll = 64
  timeoutCheckMs = 250
  acceptPauseMs = 1000

proc newPeer*(feedback = PeerFeedback()): Peer =
  ## Raises `IOSelectorsException`/`OSError` if the system refuses.
  result = Peer(feedback: feedback, selector: newSelector[SourceKind](), wake: newSelectEvent())
  result.selector.registerEvent(result.wake, skWake)

proc report(p: Peer, code: Code) =
  if p.feedback.failed != nil: p.feedback.failed(code)

func connectionCount*(p: Peer): int = p.connections.len
proc tcpEndpoint*(p: Peer): Endpoint = p.listener.localEndpoint
proc udpEndpoint*(p: Peer): Endpoint = p.udp.localEndpoint

proc closeTcp*(p: Peer) =
  ## Stop listening; established connections stay.
  if not p.listener.isValid: return
  if not p.listenerPaused: p.selector.unregister(SocketHandle(p.listener.handle))
  p.listenerPaused = false
  p.listener.close()

proc listenTcp*(p: Peer, e: Endpoint, ctx: sink TlsContext, v6Only = false): Code =
  ## Accept clients with `ctx`, a valid `trServer` context.
  if not ctx.isValid or ctx.role != trServer: return Code.Init
  if p.listener.isValid: return Code.Busy
  var (code, s) = listenTcp(e, v6Only)
  if code != Code.Success: return code
  p.listener = s
  p.serverCtx = ctx
  p.selector.registerHandle(SocketHandle(p.listener.handle), {Event.Read}, skListener)
  Code.Success

proc closeUdp*(p: Peer) =
  if not p.udp.isValid: return
  p.selector.unregister(SocketHandle(p.udp.handle))
  p.udp.close()

proc bindUdp*(p: Peer, e: Endpoint, v6Only = false): Code =
  if p.udp.isValid: return Code.Busy
  var (code, s) = bindUdp(e, v6Only)
  if code != Code.Success: return code
  p.udp = s
  p.selector.registerHandle(SocketHandle(p.udp.handle), {Event.Read}, skUdp)
  Code.Success

proc sendUdp*(p: Peer, peer: Endpoint, packet: openArray[byte]): Code =
  if p.udp.isValid: p.udp.sendTo(peer, packet) else: Code.Init

proc add*(p: Peer, c: Connection): Code =
  ## Watch `c` and start its handshake. It is removed by itself when it ends.
  if c.state == csEnded or c.watched: return Code.Invalid
  try: p.selector.registerHandle(SocketHandle(c.handle), {Event.Read}, skConnection)
  except IOSelectorsException: return Code.Open # full: Windows select() holds 64 sockets
  c.watched = true
  p.connections[c.handle] = c
  p.writing[c.handle] = false
  c.start()
  if c.state == csEnded: Code.Failure else: Code.Success

proc wakeup*(p: Peer) =
  ## Make a running `poll` return. Callable from any thread.
  p.wake.trigger()

proc drop(p: Peer, c: Connection) =
  p.selector.unregister(SocketHandle(c.handle))
  p.connections.del c.handle
  p.writing.del c.handle
  c.watched = false
  c.release()

proc maintain(p: Peer) =
  ## Expire, unregister and re-arm connections.
  # ponytail: scans every connection per poll; keep a dirty list if thousands
  # of idle clients ever make this visible.
  let now = getMonoTime()
  var all: seq[Connection] # callbacks may add connections meanwhile
  for c in p.connections.values: all.add c
  for c in all:
    c.checkTimeout(now)
    if c.state == csEnded: p.drop(c)
    elif p.writing[c.handle] != c.wantsWrite:
      p.writing[c.handle] = c.wantsWrite
      p.selector.updateHandle(SocketHandle(c.handle),
        if c.wantsWrite: {Event.Read, Event.Write} else: {Event.Read})
  if p.listenerPaused and now >= p.listenerPausedUntil:
    p.listenerPaused = false
    p.selector.registerHandle(SocketHandle(p.listener.handle), {Event.Read}, skListener)

proc acceptAll(p: Peer) =
  for _ in 0 ..< acceptsPerPoll:
    if not p.listener.isValid: return # closed by a callback
    var peer: Endpoint
    var (code, s) = p.listener.accept(peer)
    case code
    of Code.Success: discard
    of Code.Retry: return
    of Code.Cancel, Code.Disconnect: continue # the client left already
    of Code.Open, Code.Memory:
      # Out of descriptors: the client stays queued, so the listener would be
      # reported ready forever. Look away for a moment instead of spinning.
      p.selector.unregister(SocketHandle(p.listener.handle))
      p.listenerPaused = true
      p.listenerPausedUntil = getMonoTime() + initDuration(milliseconds = acceptPauseMs)
      p.report(code)
      return
    else:
      p.report(code)
      return
    if p.connections.len >= p.maxConnections or p.feedback.accepted == nil: continue
    let c = newConnection(s, p.serverCtx, limits = p.limits)
    if not p.feedback.accepted(c, peer) or p.add(c) == Code.Open: c.release()

proc allowPing(p: Peer): bool =
  ## Token bucket: one second's worth may come at once, then the steady rate.
  if p.maxPingsPerSecond <= 0: return true
  let now = getMonoTime()
  let rate = float(p.maxPingsPerSecond)
  let earned = float((now - p.pingRefilled).inMicroseconds) * rate / 1e6
  p.pingTokens = min(rate, p.pingTokens + earned)
  p.pingRefilled = now
  if p.pingTokens < 1: return false
  p.pingTokens -= 1
  true

proc dispatch(p: Peer, peer: Endpoint, packet: openArray[byte]) =
  if isLegacyPingRequest(packet) and packet.len == legacyPingRequestLen:
    if p.feedback.legacyPing != nil and p.allowPing():
      p.feedback.legacyPing(peer, parseLegacyPing(packet).get)
    return
  if packet.len > 1 and packet[0] == uint8(ord(umPing)):
    # The first byte of an encrypted packet is a counter and can be 1 too, so
    # only the exact bytes a protobuf encoder writes are taken for a ping.
    var ping: UdpPingMsg
    if decode(packet.toOpenArray(1, packet.high), ping) and toDatagram(ping) == packet:
      if p.feedback.ping != nil and p.allowPing(): p.feedback.ping(peer, ping)
      return
  if packet.len > 0 and p.feedback.encrypted != nil: p.feedback.encrypted(peer, @packet)

proc receiveUdp(p: Peer) =
  var buf {.noinit.}: array[maxDatagram, byte]
  for _ in 0 ..< datagramsPerPoll:
    if not p.udp.isValid: return
    var n: int
    var peer: Endpoint
    let code = p.udp.recvFrom(buf, n, peer)
    case code
    of Code.Success: p.dispatch(peer, buf.toOpenArray(0, n - 1))
    of Code.Retry: return
    of Code.Memory, Code.Refuse: continue # oversized, or an ICMP error for a past send
    else:
      p.report(code)
      return

proc poll*(p: Peer, timeoutMs = -1) =
  ## Wait for activity, at most `timeoutMs` (-1: no limit), and handle it. May
  ## return earlier; call it in a loop. Not to be called from a callback.
  p.maintain()
  var wait = timeoutMs
  if (p.connections.len > 0 or p.listenerPaused) and (wait < 0 or wait > timeoutCheckMs):
    wait = timeoutCheckMs
  for ev in p.selector.select(wait):
    let fd = ev.fd
    if p.connections.hasKey(fd):
      let c = p.connections[fd]
      if Event.Write in ev.events: c.flush()
      if ev.events * {Event.Read, Event.Error} != {}: c.process()
    elif p.listener.isValid and fd == p.listener.handle: p.acceptAll()
    elif p.udp.isValid and fd == p.udp.handle: p.receiveUdp()
  p.maintain()

proc close*(p: Peer) =
  ## Close everything. The peer cannot be used afterwards.
  p.closeTcp()
  p.closeUdp()
  var all: seq[Connection]
  for c in p.connections.values: all.add c
  for c in all: p.drop(c)
  p.selector.close()
  p.wake.close()
