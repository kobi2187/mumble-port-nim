## UDP module
## Ported from libmumble UDP implementation

## UDP connection management

## UDP connection state
type
  UDPConnectionState = enum
    udsDisconnected
    udsConnected
    udsListening

## UDP connection
type
  UDPConnection = object
    fd: c_int
    state: UDPConnectionState
    localEndpoint: Endpoint
    remoteEndpoint: Endpoint

## Create UDP connection (server listening)
proc `UDPListen`(port: uint16): UDPConnection =
    result.fd = newSocket()
    result.state = udsListening
    result.localEndpoint = Endpoint(address: newIp(ip4_from_parts(0, 0, 0, 0)), port: port)
    result.remoteEndpoint = Endpoint(address: newIp(ip4_from_parts(0, 0, 0, 0)), port: 0)

## Create UDP connection (client)
proc `UDPConnect`(host: string, port: uint16): UDPConnection =
    result.fd = tcpConnect(host, port)
    result.state = udsConnected
    result.localEndpoint = defaultEndpoint
    result.remoteEndpoint = Endpoint(address: newIp(ip4_from_parts(0, 0, 0, 0)), port: port)

## Send data to remote endpoint
proc `sendTo`(conn: var UDPConnection, data: seq[byte], remote: Endpoint): c_size_t =
    let sa = endpointToSockaddr(remote)
    result = sendto(conn.fd, data.data, data.len, 0, sa, sizeof sockaddr)

## Receive data from sender
proc `recvFrom`(conn: var UDPConnection, buf: seq[byte]): {remote: Endpoint, len: c_size_t} =
    ## Simplified: just receive data
    result.remote = defaultEndpoint
    result.len = socketRecv(conn.fd, buf.data, buf.len)
    result
