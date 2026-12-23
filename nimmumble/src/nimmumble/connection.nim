## One TLS connection carrying TCP messages (port of `mumble::Connection`).
##
## Event-driven and non-blocking: something watches the socket (normally
## `Peer`) and calls `process`/`flush`. All calls on a connection must come
## from one thread. `send` queues what the socket does not take at once, so a
## slow peer never blocks the caller; upstream waited, holding a lock.
##
## Exactly one of `closed` or `failed` is called, last. The socket stays
## allocated until `release`, so that a watcher can unregister it first.

import std/[monotimes, times]
import ./[cert, endpoint, message, pack, socket, tls, types]

type
  ConnectionFeedback* = object
    ## Any of these may be nil. Closing the connection inside one is fine.
    opened*: proc ()                 ## handshake done; check `peerChain` here
    frame*: proc (frame: TcpFrame)   ## a message; see `message.decode`
    skipped*: proc (msgType: uint16, size: int)
      ## a message over `maxPayload`, dropped; the connection goes on
    closed*: proc ()                 ## ended by either side
    failed*: proc (code: Code)

  ConnectionLimits* = object
    maxPayload*: int = maxTcpPayload ## largest accepted message
    maxQueued*: int = 4 * 1024 * 1024 ## unsent bytes before a slow peer is dropped
    handshakeMs*: int = 10_000
    idleMs*: int = 30_000 ## without a complete message; 0 disables

  ConnectionState* = enum csHandshake, csOpen, csEnded

  Connection* = ref object
    feedback*: ConnectionFeedback
    socket: Socket
    tls: TlsSession
    framer: TcpFramer
    limits: ConnectionLimits
    state: ConnectionState
    queue: seq[byte]
    sent: int ## prefix of `queue` already sent
    lastActivity: MonoTime
    watched*: bool ## set by `Peer`, which then releases the descriptor itself

const
  chunkLen = 16 * 1024
  chunksPerCall = 16 ## then let other connections have a turn

func state*(c: Connection): ConnectionState = c.state
func handle*(c: Connection): int = c.socket.handle
func wantsWrite*(c: Connection): bool = c.state != csEnded and c.sent < c.queue.len
proc endpoint*(c: Connection): Endpoint = c.socket.localEndpoint
proc peerEndpoint*(c: Connection): Endpoint = c.socket.peerEndpoint
proc peerChain*(c: Connection): CertChain = c.tls.peerChain
  ## Unauthenticated unless the `TlsContext` policy says otherwise.

proc newConnection*(socket: sink Socket, ctx: TlsContext, host = "",
                    feedback = ConnectionFeedback(),
                    limits = ConnectionLimits()): Connection =
  ## `host` as in `initTlsSession`. Call `start` once the feedback is set.
  Connection(socket: socket, tls: ctx.initTlsSession(host), feedback: feedback,
             framer: initTcpFramer(limits.maxPayload), limits: limits,
             lastActivity: getMonoTime())

proc finish(c: Connection, code: Code) =
  if c.state == csEnded: return
  c.state = csEnded
  c.queue = @[]
  c.sent = 0
  c.socket.shutdown()
  if code == Code.Disconnect:
    if c.feedback.closed != nil: c.feedback.closed()
  elif c.feedback.failed != nil: c.feedback.failed(code)

proc push(c: Connection): Code =
  ## Send queued bytes; `Success` also when some remain.
  while c.sent < c.queue.len:
    var n: int
    let code = c.socket.send(c.queue.toOpenArray(c.sent, c.queue.high), n)
    if code == Code.Retry: break
    if code != Code.Success: return code
    c.sent += n
  if c.sent == c.queue.len:
    c.queue.setLen(0)
    c.sent = 0
  elif c.sent > 64 * 1024 and c.sent * 2 > c.queue.len:
    c.queue = c.queue[c.sent .. ^1]
    c.sent = 0
  Code.Success

proc flush*(c: Connection) =
  ## Call when the socket is writable and `wantsWrite`.
  if c.state == csEnded: return
  c.queue.add c.tls.takeOutput
  let code = c.push()
  if code != Code.Success: c.finish(code)
  elif c.queue.len - c.sent > c.limits.maxQueued: c.finish(Code.Memory)

proc start*(c: Connection) =
  ## Begin the handshake.
  if c.state != csHandshake: return
  c.tls.handshake()
  if c.tls.state != tsHandshake: c.finish(Code.Init) # invalid TlsContext
  else: c.flush()

proc close*(c: Connection) =
  ## Says goodbye if the socket allows it, then ends the connection.
  if c.state == csEnded: return
  c.tls.close()
  c.queue.add c.tls.takeOutput
  discard c.push()
  c.finish(Code.Disconnect)

proc release*(c: Connection) =
  ## Ends the connection if needed and frees the descriptor. While a `Peer`
  ## watches the connection, it does the latter at the next `poll`.
  c.close()
  if not c.watched: c.socket.close()

proc sendFrame*(c: Connection, frame: openArray[byte]): Code =
  ## `frame` comes from `toFrame`/`encodeTcp`. `Init` before `opened`.
  if c.state == csEnded: return Code.Disconnect
  if c.state != csOpen: return Code.Init
  if not c.tls.write(frame):
    c.finish(Code.Ssl)
    return Code.Ssl
  c.flush()
  if c.state == csEnded: Code.Disconnect else: Code.Success

proc send*[T: TcpMessage](c: Connection, msg: T): Code =
  c.sendFrame(toFrame(msg))

proc deliver(c: Connection) =
  ## Hand complete messages to the feedback.
  var buf {.noinit.}: array[chunkLen, byte]
  while c.state == csOpen:
    let n = c.tls.read(buf)
    if n == 0: break
    c.framer.feed(buf.toOpenArray(0, n - 1))
    if c.framer.skipping: c.lastActivity = getMonoTime() # a big message still arriving
    var frame: TcpFrame
    while c.state == csOpen and c.framer.next(frame):
      c.lastActivity = getMonoTime()
      if frame.oversize > 0:
        if c.feedback.skipped != nil: c.feedback.skipped(frame.msgType, frame.oversize)
      elif c.feedback.frame != nil: c.feedback.frame(frame)
    if not c.framer.ok: c.finish(Code.Invalid)

proc process*(c: Connection) =
  ## Call when the socket is readable or has an error.
  var buf {.noinit.}: array[chunkLen, byte]
  for _ in 0 ..< chunksPerCall:
    if c.state == csEnded: return
    var n: int
    let code = c.socket.recv(buf, n)
    if code == Code.Retry: return
    if code != Code.Success:
      # An end without a TLS goodbye is common and, with length-prefixed
      # messages, harmless; during the handshake it is a failure.
      if code == Code.Disconnect and c.state == csHandshake: c.finish(Code.Failure)
      else: c.finish(code)
      return
    c.tls.feed(buf.toOpenArray(0, n - 1))
    c.flush() # handshake replies and alerts, also after a TLS failure
    if c.state == csHandshake and c.tls.state == tsOpen:
      c.state = csOpen
      c.lastActivity = getMonoTime()
      if c.feedback.opened != nil: c.feedback.opened()
    c.deliver()
    case c.tls.state
    of tsFailed: c.finish(Code.Ssl)
    of tsClosed: c.finish(Code.Disconnect)
    else: discard

proc checkTimeout*(c: Connection, now = getMonoTime()) =
  ## Fail with `Timeout` when the peer has been silent for too long.
  let limit = case c.state
    of csHandshake: c.limits.handshakeMs
    of csOpen: c.limits.idleMs
    of csEnded: 0
  if limit > 0 and now - c.lastActivity > initDuration(milliseconds = limit):
    c.finish(Code.Timeout)
