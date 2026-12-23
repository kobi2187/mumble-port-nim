## The socket layer alone, so it runs where OpenSSL and Opus are missing (Wine).
import std/[assertions, monotimes, selectors, times]
from std/net import parseIpAddress, Port
from std/nativesockets import SocketHandle
import nimmumble/[endpoint, socket, types]

let loop4 = initEndpoint(parseIpAddress("127.0.0.1"), Port(0))

proc waitReadable(s: Socket, ms = 2000): bool =
  ## Through std/selectors, as Peer does.
  let sel = newSelector[int]()
  defer: sel.close()
  sel.registerHandle(SocketHandle(s.handle), {Event.Read}, 0)
  sel.select(ms).len > 0

block empty_socket:
  var s: Socket
  doAssert not s.isValid and s.handle == -1
  s.close() # harmless

block tcp_roundtrip_ipv4_through_dual_stack:
  var (code, listener) = listenTcp(anyV6())
  doAssert code == Success, $code
  let port = listener.localEndpoint.port
  var (c2, client) = connectTcp(initEndpoint(loop4.ip, port))
  doAssert c2 == Success, $c2
  doAssert listener.waitReadable
  var peer: Endpoint
  var (c3, server) = listener.accept(peer)
  doAssert c3 == Success, $c3
  doAssert $peer.ip == "127.0.0.1", $peer # mapped address shown as IPv4
  var n: int
  doAssert client.send([1'u8, 2, 3], n) == Success and n == 3
  doAssert server.waitReadable
  var buf: array[16, byte]
  doAssert server.recv(buf, n) == Success and n == 3 and buf[2] == 3
  doAssert server.recv(buf, n) == Retry # nothing more waiting, does not block
  client.shutdown()
  doAssert server.waitReadable
  doAssert server.recv(buf, n) == Disconnect

block connect_refused:
  var (code, probe) = listenTcp(loop4)
  let port = probe.localEndpoint.port
  probe.close() # nobody listens there now
  let (c2, _) = connectTcp(initEndpoint(loop4.ip, port), timeoutMs = 3000)
  doAssert c2 == Refuse, $c2

block udp_roundtrip_and_oversize:
  var (code, a) = bindUdp(anyV6())
  doAssert code == Success, $code
  var (c2, b) = bindUdp(loop4)
  doAssert c2 == Success, $c2
  let aAt = initEndpoint(loop4.ip, a.localEndpoint.port)
  doAssert b.sendTo(aAt, [7'u8, 8, 9]) == Success
  doAssert a.waitReadable
  var buf: array[2, byte]
  var big: array[16, byte]
  var n: int
  var peer: Endpoint
  doAssert a.recvFrom(big, n, peer) == Success and n == 3 and big[0] == 7
  doAssert peer.port == b.localEndpoint.port
  doAssert a.recvFrom(big, n, peer) == Retry
  doAssert b.sendTo(aAt, [1'u8, 2, 3, 4]) == Success
  doAssert a.waitReadable
  doAssert a.recvFrom(buf, n, peer) == Memory and n == 0 # larger than buf: dropped
  doAssert b.sendTo(aAt, [5'u8]) == Success # and the socket still works
  doAssert a.waitReadable
  doAssert a.recvFrom(big, n, peer) == Success and n == 1 and big[0] == 5

block udp_survives_unreachable_peer:
  # Windows reports an ICMP port-unreachable as a reset on the next receive
  # unless told not to; a server must keep serving the other clients.
  var (code, a) = bindUdp(loop4)
  var (c2, gone) = bindUdp(loop4)
  let goneAt = initEndpoint(loop4.ip, gone.localEndpoint.port)
  gone.close()
  discard a.sendTo(goneAt, [1'u8])
  var (c3, b) = bindUdp(loop4)
  doAssert b.sendTo(initEndpoint(loop4.ip, a.localEndpoint.port), [42'u8]) == Success
  var buf: array[8, byte]
  var n: int
  var peer: Endpoint
  var got = Retry
  let deadline = getMonoTime() + initDuration(seconds = 2)
  while got != Success and getMonoTime() < deadline:
    discard a.waitReadable(200)
    got = a.recvFrom(buf, n, peer)
    doAssert got in {Success, Retry}, $got
  doAssert got == Success and buf[0] == 42

echo "tsocket ok"
