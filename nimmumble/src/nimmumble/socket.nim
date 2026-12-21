## Non-blocking dual-stack sockets (port of `mumble::Socket{,TCP,UDP}`).
##
## Every socket is IPv6, close-on-exec and non-blocking; IPv4 works through
## mapped addresses, which `Endpoint` hides. POSIX only for now.

import std/[monotimes, oserrors, posix, times]
import ./[endpoint, types]

type Socket* = object
  ## Owns a descriptor; closed on destruction. Move-only.
  fdPlus1: cint ## so that zeroed memory is an empty socket, not stdin

func fd(s: Socket): cint = s.fdPlus1 - 1

proc `=destroy`(s: Socket) =
  if s.fdPlus1 > 0: discard posix.close(s.fdPlus1 - 1)
proc `=copy`(a: var Socket, b: Socket) {.error.}

let
  noSignal = when defined(macosx): 0.cint else: MSG_NOSIGNAL
  ipv6Only {.importc: "IPV6_V6ONLY", header: "<netinet/in.h>".}: cint

func isValid*(s: Socket): bool = s.fd >= 0
func handle*(s: Socket): cint = s.fd
proc close*(s: var Socket) =
  if s.fd >= 0: discard posix.close(s.fd)
  s.fdPlus1 = 0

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
  elif err == ECONNRESET or err == EPIPE: Code.Disconnect
  elif err == EADDRNOTAVAIL or err == EAFNOSUPPORT or err == EBADF or
       err == EDESTADDRREQ or err == EFAULT or err == EINVAL or err == EISCONN or
       err == ENOTCONN or err == ENOTSOCK or err == EOPNOTSUPP or
       err == EPROTOTYPE: Code.Invalid
  elif err == EMFILE or err == ENFILE: Code.Open # out of descriptors
  else: Code.Unknown

proc lastCode(): Code = toCode(cint(osLastError()))

proc setOpt(fd, level, opt: cint, value: cint): bool =
  var v = value
  setsockopt(SocketHandle(fd), level, opt, addr v, SockLen(sizeof(v))) == 0

proc prepare(fd: cint): bool =
  let fl = fcntl(fd, F_GETFL)
  fl != -1 and fcntl(fd, F_SETFL, fl or O_NONBLOCK) != -1 and
    fcntl(fd, F_SETFD, FD_CLOEXEC) != -1

proc open(kind, protocol: cint): tuple[code: Code, socket: Socket] =
  let fd = cint(posix.socket(posix.AF_INET6, kind, protocol))
  if fd < 0: return (Code.Open, Socket())
  result.socket = Socket(fdPlus1: fd + 1)
  result.code = if prepare(fd): Code.Success else: lastCode()

proc bindTo(s: Socket, e: Endpoint, v6Only: bool): Code =
  var sa = e.toSockAddr6
  if not setOpt(s.fd, posix.IPPROTO_IPV6, ipv6Only, cint(v6Only)) or
     bindSocket(SocketHandle(s.fd), cast[ptr SockAddr](addr sa), SockLen(sizeof(sa))) != 0:
    return lastCode()
  Code.Success

proc listenTcp*(e: Endpoint, v6Only = false): tuple[code: Code, socket: Socket] =
  ## Port 0 picks a free port; see `localEndpoint`.
  result = open(SOCK_STREAM, posix.IPPROTO_TCP)
  if result.code != Code.Success: return
  # Without this a restarted server cannot bind while old connections linger.
  discard setOpt(result.socket.fd, SOL_SOCKET, SO_REUSEADDR, 1)
  result.code = result.socket.bindTo(e, v6Only)
  if result.code == Code.Success and listen(SocketHandle(result.socket.fd), SOMAXCONN) != 0:
    result.code = lastCode()

proc bindUdp*(e: Endpoint, v6Only = false): tuple[code: Code, socket: Socket] =
  result = open(SOCK_DGRAM, posix.IPPROTO_UDP)
  if result.code == Code.Success: result.code = result.socket.bindTo(e, v6Only)

proc accept*(s: Socket, peer: var Endpoint): tuple[code: Code, socket: Socket] =
  ## `Retry` when nobody is waiting.
  var sa: Sockaddr_in6
  var len = SockLen(sizeof(sa))
  let fd = cint(posix.accept(SocketHandle(s.fd), cast[ptr SockAddr](addr sa), addr len))
  if fd < 0: return (lastCode(), Socket())
  result.socket = Socket(fdPlus1: fd + 1)
  if not prepare(fd): return (lastCode(), move result.socket)
  discard setOpt(fd, posix.IPPROTO_TCP, TCP_NODELAY, 1)
  peer = sa.toEndpoint
  result.code = Code.Success

proc connectTcp*(peer: Endpoint, timeoutMs = 10_000,
                 local = anyV6()): tuple[code: Code, socket: Socket] =
  ## Waits up to `timeoutMs` for the connection.
  result = open(SOCK_STREAM, posix.IPPROTO_TCP)
  if result.code != Code.Success: return
  let fd = result.socket.fd
  if local != anyV6():
    result.code = result.socket.bindTo(local, false)
    if result.code != Code.Success: return
  elif not setOpt(fd, posix.IPPROTO_IPV6, ipv6Only, 0): return (lastCode(), move result.socket)
  discard setOpt(fd, posix.IPPROTO_TCP, TCP_NODELAY, 1)
  var sa = peer.toSockAddr6
  if posix.connect(SocketHandle(fd), cast[ptr SockAddr](addr sa), SockLen(sizeof(sa))) == 0: return
  if errno != EINPROGRESS: return (lastCode(), move result.socket)
  let deadline = getMonoTime() + initDuration(milliseconds = timeoutMs)
  while true:
    let left = (deadline - getMonoTime()).inMilliseconds
    if left <= 0: return (Code.Timeout, move result.socket)
    var p = TPollfd(fd: fd, events: POLLOUT)
    let r = posix.poll(addr p, 1, cint(min(left, int64(cint.high))))
    if r > 0: break
    if r < 0 and errno != EINTR: return (lastCode(), move result.socket)
  var err: cint
  var len = SockLen(sizeof(err))
  if getsockopt(SocketHandle(fd), SOL_SOCKET, SO_ERROR, addr err, addr len) != 0: err = errno
  result.code = toCode(err)

proc endpointOf(s: Socket, peer: bool): Endpoint =
  var sa: Sockaddr_in6
  var len = SockLen(sizeof(sa))
  let r = if peer: getpeername(SocketHandle(s.fd), cast[ptr SockAddr](addr sa), addr len)
          else: getsockname(SocketHandle(s.fd), cast[ptr SockAddr](addr sa), addr len)
  if r == 0: sa.toEndpoint else: anyV6()

proc localEndpoint*(s: Socket): Endpoint = s.endpointOf(false)
  ## `[::]:0` when unavailable.
proc peerEndpoint*(s: Socket): Endpoint = s.endpointOf(true)

proc recv*(s: Socket, buf: var openArray[byte], count: var int): Code =
  ## `Retry` when nothing is waiting, `Disconnect` at the end of the stream.
  count = 0
  let n = posix.recv(SocketHandle(s.fd), addr buf[0], buf.len, 0)
  if n < 0: return lastCode()
  if n == 0: return Code.Disconnect
  count = n
  Code.Success

proc send*(s: Socket, data: openArray[byte], count: var int): Code =
  ## May send only part of `data`. Never raises SIGPIPE.
  count = 0
  if data.len == 0: return Code.Success
  let n = posix.send(SocketHandle(s.fd), unsafeAddr data[0], data.len, noSignal)
  if n < 0: return lastCode()
  count = n
  Code.Success

proc shutdown*(s: Socket) = discard posix.shutdown(SocketHandle(s.fd), SHUT_RDWR)

proc recvFrom*(s: Socket, buf: var openArray[byte], count: var int, peer: var Endpoint): Code =
  ## One datagram. `Memory`: it was larger than `buf` and has been discarded.
  count = 0
  var sa: Sockaddr_in6
  var iov = IOVec(iov_base: addr buf[0], iov_len: csize_t(buf.len))
  var msg = Tmsghdr(msg_name: addr sa, msg_namelen: SockLen(sizeof(sa)),
                    msg_iov: addr iov, msg_iovlen: 1)
  let n = recvmsg(SocketHandle(s.fd), addr msg, 0)
  if n < 0: return lastCode()
  if (msg.msg_flags and MSG_TRUNC) != 0: return Code.Memory
  peer = sa.toEndpoint
  count = n
  Code.Success

proc sendTo*(s: Socket, peer: Endpoint, data: openArray[byte]): Code =
  ## `Retry` when the send buffer is full: drop the packet, it is voice.
  var sa = peer.toSockAddr6
  let p = if data.len > 0: unsafeAddr data[0] else: nil
  let n = posix.sendto(SocketHandle(s.fd), p, data.len, noSignal,
                       cast[ptr SockAddr](addr sa), SockLen(sizeof(sa)))
  if n < 0: lastCode() else: Code.Success
