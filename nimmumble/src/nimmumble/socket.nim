## Non-blocking dual-stack sockets (port of `mumble::Socket{,TCP,UDP}`).
##
## Every socket is IPv6, not inherited by child processes and non-blocking;
## IPv4 works through mapped addresses, which `Endpoint` hides. POSIX and
## Windows (Winsock 2, started by `std/nativesockets` on import).

import std/[monotimes, nativesockets, oserrors, times]
import ./[endpoint, types]

when defined(windows):
  import std/winlean as osapi
  # Winsock error numbers under their POSIX names, so `toCode` is one table.
  const
    EINTR = 10004.cint
    EBADF = 10009.cint
    EACCES = 10013.cint
    EFAULT = 10014.cint
    EINVAL = 10022.cint
    EMFILE = 10024.cint
    EWOULDBLOCK = 10035.cint
    EAGAIN = EWOULDBLOCK
    EINPROGRESS = 10036.cint
    EALREADY = 10037.cint
    ENOTSOCK = 10038.cint
    EDESTADDRREQ = 10039.cint
    EMSGSIZE = 10040.cint # also: a datagram larger than the buffer, now dropped
    EPROTOTYPE = 10041.cint
    EOPNOTSUPP = 10045.cint
    EAFNOSUPPORT = 10047.cint
    EADDRINUSE = 10048.cint
    EADDRNOTAVAIL = 10049.cint
    ENETUNREACH = 10051.cint
    ENETRESET = 10052.cint
    ECONNABORTED = 10053.cint
    ECONNRESET = 10054.cint
    ENOBUFS = 10055.cint
    EISCONN = 10056.cint
    ENOTCONN = 10057.cint
    EPIPE = 10058.cint # WSAESHUTDOWN
    ETIMEDOUT = 10060.cint
    ECONNREFUSED = 10061.cint
    EHOSTUNREACH = 10065.cint
    ENOMEM = 8.cint # WSA_NOT_ENOUGH_MEMORY
    ENFILE = EMFILE
    connectPending = EWOULDBLOCK # what a non-blocking connect reports
    noSignal = 0.cint # Winsock never raises SIGPIPE
    ipv6Only = 27.cint # IPV6_V6ONLY, from ws2ipdef.h
    shutBoth = 2.cint # SD_BOTH
    sioUdpConnReset = cast[DWORD](0x9800000C'u32) # SIO_UDP_CONNRESET
else:
  import std/posix as osapi
  let
    connectPending = EINPROGRESS
    noSignal = when defined(macosx): 0.cint else: MSG_NOSIGNAL
    ipv6Only {.importc: "IPV6_V6ONLY", header: "<netinet/in.h>".}: cint
    shutBoth = SHUT_RDWR

type Socket* = object
  ## Owns a socket; closed on destruction. Move-only.
  handlePlus1: int ## so that zeroed memory is an empty socket; the invalid handle is -1 everywhere

func fd(s: Socket): SocketHandle = SocketHandle(s.handlePlus1 - 1)

proc `=destroy`(s: Socket) =
  if s.handlePlus1 > 0: nativesockets.close(s.fd)
proc `=copy`(a: var Socket, b: Socket) {.error.}

func isValid*(s: Socket): bool = s.handlePlus1 > 0
func handle*(s: Socket): int = s.handlePlus1 - 1 ## -1 when empty
proc close*(s: var Socket) =
  if s.handlePlus1 > 0: nativesockets.close(s.fd)
  s.handlePlus1 = 0

func toCode*(err: cint): Code =
  ## Upstream `osErrorToCode`.
  if err == 0: Code.Success
  elif err == EACCES or err == ECONNREFUSED: Code.Refuse
  elif err == EHOSTUNREACH or err == ENETUNREACH: Code.Reach
  elif err == EMSGSIZE or err == ENOBUFS or err == ENOMEM: Code.Memory
  elif err == ETIMEDOUT: Code.Timeout
  elif err == ECONNABORTED: Code.Cancel
  elif err == EAGAIN or err == EWOULDBLOCK or err == EINTR: Code.Retry
  elif err == EADDRINUSE or err == EALREADY or err == EINPROGRESS: Code.Busy
  elif err == ECONNRESET or err == EPIPE or err == ENETRESET: Code.Disconnect
  elif err == EADDRNOTAVAIL or err == EAFNOSUPPORT or err == EBADF or
       err == EDESTADDRREQ or err == EFAULT or err == EINVAL or err == EISCONN or
       err == ENOTCONN or err == ENOTSOCK or err == EOPNOTSUPP or
       err == EPROTOTYPE: Code.Invalid
  elif err == EMFILE or err == ENFILE: Code.Open # out of descriptors
  else: Code.Unknown

proc lastCode(): Code = toCode(cint(osLastError()))

func ioLen(n: int): auto =
  ## Winsock takes `int` lengths; one call moves at most that much.
  when defined(windows): cint(min(n, int(cint.high))) else: n

proc setOpt(fd: SocketHandle, level, opt: cint, value: cint): bool =
  var v = value
  osapi.setsockopt(fd, level, opt, addr v, SockLen(sizeof(v))) == 0

proc prepare(fd: SocketHandle): bool =
  try: setBlocking(fd, false)
  except OSError: return false
  setInheritable(fd, false)

proc open(kind: SockType, protocol: Protocol): tuple[code: Code, socket: Socket] =
  let fd = createNativeSocket(Domain.AF_INET6, kind, protocol, inheritable = false)
  if fd == osInvalidSocket: return (Code.Open, Socket())
  result.socket = Socket(handlePlus1: int(fd) + 1)
  result.code = if prepare(fd): Code.Success else: lastCode()

let
  ipprotoIpv6 = cint(toInt(Protocol.IPPROTO_IPV6))
  ipprotoTcp = cint(toInt(Protocol.IPPROTO_TCP))

proc bindTo(s: Socket, e: Endpoint, v6Only: bool): Code =
  var sa = e.toSockAddr6
  if not setOpt(s.fd, ipprotoIpv6, ipv6Only, cint(v6Only)) or
     osapi.bindSocket(s.fd, cast[ptr SockAddr](addr sa), SockLen(sizeof(sa))) != 0:
    return lastCode()
  Code.Success

proc listenTcp*(e: Endpoint, v6Only = false): tuple[code: Code, socket: Socket] =
  ## Port 0 picks a free port; see `localEndpoint`.
  result = open(SockType.SOCK_STREAM, Protocol.IPPROTO_TCP)
  if result.code != Code.Success: return
  when defined(windows):
    # SO_REUSEADDR there would let another program take over the port.
    discard setOpt(result.socket.fd, SOL_SOCKET, SO_EXCLUSIVEADDRUSE, 1)
  else:
    # Without this a restarted server cannot bind while old connections linger.
    discard setOpt(result.socket.fd, SOL_SOCKET, SO_REUSEADDR, 1)
  result.code = result.socket.bindTo(e, v6Only)
  if result.code == Code.Success and nativesockets.listen(result.socket.fd) != 0:
    result.code = lastCode()

proc bindUdp*(e: Endpoint, v6Only = false): tuple[code: Code, socket: Socket] =
  result = open(SockType.SOCK_DGRAM, Protocol.IPPROTO_UDP)
  if result.code != Code.Success: return
  when defined(windows):
    # Otherwise one client's ICMP "port unreachable" fails the next receive.
    var off: DWORD = 0
    var unused: DWORD
    if WSAIoctl(result.socket.fd, sioUdpConnReset, addr off, DWORD(sizeof(off)), nil, 0,
                addr unused, nil, nil) != 0:
      result.code = lastCode()
      return
  result.code = result.socket.bindTo(e, v6Only)

proc accept*(s: Socket, peer: var Endpoint): tuple[code: Code, socket: Socket] =
  ## `Retry` when nobody is waiting.
  var sa: Sockaddr_in6
  var len = SockLen(sizeof(sa))
  let fd = osapi.accept(s.fd, cast[ptr SockAddr](addr sa), addr len)
  if fd == osInvalidSocket: return (lastCode(), Socket())
  result.socket = Socket(handlePlus1: int(fd) + 1)
  if not prepare(fd): return (lastCode(), move result.socket)
  discard setOpt(fd, ipprotoTcp, TCP_NODELAY, 1)
  peer = sa.toEndpoint
  result.code = Code.Success

proc waitWritable(fd: SocketHandle, ms: int64): int =
  ## > 0 ready (connected or failed), 0 timeout, < 0 error.
  when defined(windows):
    var w, e: TFdSet
    FD_ZERO(w); FD_ZERO(e); FD_SET(fd, w); FD_SET(fd, e) # a failed connect shows in `e`
    var tv = Timeval(tv_sec: int32(ms div 1000), tv_usec: int32(ms mod 1000 * 1000))
    int(osapi.select(0, nil, addr w, addr e, addr tv))
  else:
    var p = TPollfd(fd: cint(fd), events: POLLOUT)
    let r = osapi.poll(addr p, 1, cint(min(ms, int64(cint.high))))
    if r < 0 and errno == EINTR: 0 else: int(r)

proc connectTcp*(peer: Endpoint, timeoutMs = 10_000,
                 local = anyV6()): tuple[code: Code, socket: Socket] =
  ## Waits up to `timeoutMs` for the connection.
  result = open(SockType.SOCK_STREAM, Protocol.IPPROTO_TCP)
  if result.code != Code.Success: return
  let fd = result.socket.fd
  if local != anyV6():
    result.code = result.socket.bindTo(local, false)
    if result.code != Code.Success: return
  elif not setOpt(fd, ipprotoIpv6, ipv6Only, 0): return (lastCode(), move result.socket)
  discard setOpt(fd, ipprotoTcp, TCP_NODELAY, 1)
  var sa = peer.toSockAddr6
  if osapi.connect(fd, cast[ptr SockAddr](addr sa), SockLen(sizeof(sa))) == 0: return
  if cint(osLastError()) != connectPending: return (lastCode(), move result.socket)
  let deadline = getMonoTime() + initDuration(milliseconds = timeoutMs)
  while true:
    let left = (deadline - getMonoTime()).inMilliseconds
    if left <= 0: return (Code.Timeout, move result.socket)
    let r = waitWritable(fd, left)
    if r > 0: break
    if r < 0: return (lastCode(), move result.socket)
  var err: cint
  var len = SockLen(sizeof(err))
  if osapi.getsockopt(fd, SOL_SOCKET, SO_ERROR, addr err, addr len) != 0:
    err = cint(osLastError())
  result.code = toCode(err)

proc endpointOf(s: Socket, peer: bool): Endpoint =
  var sa: Sockaddr_in6
  var len = SockLen(sizeof(sa))
  let r = if peer: osapi.getpeername(s.fd, cast[ptr SockAddr](addr sa), addr len)
          else: osapi.getsockname(s.fd, cast[ptr SockAddr](addr sa), addr len)
  if r == 0: sa.toEndpoint else: anyV6()

proc localEndpoint*(s: Socket): Endpoint = s.endpointOf(false)
  ## `[::]:0` when unavailable.
proc peerEndpoint*(s: Socket): Endpoint = s.endpointOf(true)

proc recv*(s: Socket, buf: var openArray[byte], count: var int): Code =
  ## `Retry` when nothing is waiting, `Disconnect` at the end of the stream.
  count = 0
  if buf.len == 0: return Code.Memory
  let n = int(osapi.recv(s.fd, addr buf[0], ioLen(buf.len), 0))
  if n < 0: return lastCode()
  if n == 0: return Code.Disconnect
  count = n
  Code.Success

proc send*(s: Socket, data: openArray[byte], count: var int): Code =
  ## May send only part of `data`. Never raises SIGPIPE.
  count = 0
  if data.len == 0: return Code.Success
  let n = int(osapi.send(s.fd, unsafeAddr data[0], ioLen(data.len), noSignal))
  if n < 0: return lastCode()
  count = n
  Code.Success

proc shutdown*(s: Socket) = discard osapi.shutdown(s.fd, shutBoth)

proc recvFrom*(s: Socket, buf: var openArray[byte], count: var int, peer: var Endpoint): Code =
  ## One datagram. `Memory`: it was larger than `buf` and has been discarded.
  count = 0
  if buf.len == 0: return Code.Memory
  var sa: Sockaddr_in6
  when defined(windows):
    # A datagram larger than `buf` fails with WSAEMSGSIZE, which maps to Memory.
    var len = SockLen(sizeof(sa))
    let n = int(osapi.recvfrom(s.fd, cast[cstring](addr buf[0]), ioLen(buf.len), 0,
                               cast[ptr SockAddr](addr sa), addr len))
    if n < 0: return lastCode()
  else:
    var iov = IOVec(iov_base: addr buf[0], iov_len: csize_t(buf.len))
    var msg = Tmsghdr(msg_name: addr sa, msg_namelen: SockLen(sizeof(sa)),
                      msg_iov: addr iov, msg_iovlen: 1)
    let n = recvmsg(s.fd, addr msg, 0)
    if n < 0: return lastCode()
    if (msg.msg_flags and MSG_TRUNC) != 0: return Code.Memory
  peer = sa.toEndpoint
  count = n
  Code.Success

proc sendTo*(s: Socket, peer: Endpoint, data: openArray[byte]): Code =
  ## `Retry` when the send buffer is full: drop the packet, it is voice.
  var sa = peer.toSockAddr6
  let p = if data.len > 0: unsafeAddr data[0] else: nil
  let n = osapi.sendto(s.fd, p, ioLen(data.len), noSignal,
                       cast[ptr SockAddr](addr sa), SockLen(sizeof(sa)))
  if n < 0: lastCode() else: Code.Success
