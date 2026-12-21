## Library module
## Core library for Mumble transport

## Re-export key types and procs

## Export key types
type
  IPv4 = nimmumble.ip.IPv4
  IPv6 = nimmumble.ip.IPv6
  Endpoint = nimmumble.ip.Endpoint

## Export key procs
## Socket procs
proc `newSocket`(af: c_int = 2): c_int = nimmumble.socket.newSocket
proc `connect`(fd: c_int, ep: nimmumble.ip.Endpoint): bool = nimmumble.socket.connect
proc `send`(fd: c_int, data: seq[byte]): c_size_t = nimmumble.socket.send
proc `recv`(fd: c_int, buf: ptr byte, len: c_size_t): c_size_t = nimmumble.socket.recv
proc `close`(fd: c_int) = nimmumble.socket.close

## TCP procs
proc `TCPConnect`(host: string, port: uint16): nimmumble.tcp.TCPConnection = nimmumble.tcp.TCPConnect
proc `TCPConnSend`(conn: var nimmumble.tcp.TCPConnection, data: seq[byte]): c_size_t = nimmumble.tcp.send
proc `TCPConnRecv`(conn: var nimmumble.tcp.TCPConnection, buf: seq[byte]): c_size_t = nimmumble.tcp.recv
proc `TCPConnClose`(conn: var nimmumble.tcp.TCPConnection) = nimmumble.tcp.close

## UDP procs
proc `UDPListen`(port: uint16): nimmumble.udp.UDPConnection = nimmumble.udp.UDPListen
proc `UDPConnect`(host: string, port: uint16): nimmumble.udp.UDPConnection = nimmumble.udp.UDPConnect
proc `UDPSendTo`(conn: var nimmumble.udp.UDPConnection, data: seq[byte], remote: nimmumble.ip.Endpoint): c_size_t = nimmumble.udp.sendTo
proc `UDPRecvFrom`(conn: var nimmumble.udp.UDPConnection, buf: seq[byte]): {remote: nimmumble.ip.Endpoint, len: c_size_t} = nimmumble.udp.recvFrom

## Peer procs
proc `newPeerManager`(myID: uint32): nimmumble.peer.PeerManager = nimmumble.peer.newPeerManager
proc `addPeer`(pm: var nimmumble.peer.PeerManager, endpoint: nimmumble.ip.Endpoint): nimmumble.peer.PeerInfo = nimmumble.peer.addPeer
proc `removePeer`(pm: var nimmumble.peer.PeerManager, peerID: uint32): bool = nimmumble.peer.removePeer
proc `getPeer`(pm: nimmumble.peer.PeerManager, peerID: uint32): nimmumble.peer.PeerInfo = nimmumble.peer.getPeer

## Connection procs
proc `connect`(cfg: nimmumble.connection.ConnectionConfig): nimmumble.connection.Connection = nimmumble.connection.connect
proc `close`(conn: var nimmuble.connection.Connection) = nimmumble.connection.close

## Time type
type
  floatTime = float

when isMainModule:
    echo "Mumble transport library loaded"
