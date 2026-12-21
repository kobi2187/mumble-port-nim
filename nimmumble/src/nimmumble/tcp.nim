## TCP module
## Ported from libmumble TCP implementation

## TCP connection management

## TCP connection state
type
  TCPConnectionState = enum
    csDisconnected
    csConnecting
    csConnected
    csClosing

## TCP connection
type
  TCPConnection = object
    fd: c_int
    state: TCPConnectionState
    remoteEndpoint: Endpoint
    localEndpoint: Endpoint

## Create TCP connection
proc `TCPConnect`(host: string, port: uint16): TCPConnection =
    result.fd = tcpConnect(host, port)
    result.state = if result.fd >= 0 then csConnecting else csDisconnected
    result.remoteEndpoint = Endpoint(address: newIp(ip4_from_parts(0, 0, 0, 0)), port: port)
    result.localEndpoint = defaultEndpoint

## Send data
proc `send`(conn: var TCPConnection, data: seq[byte]): c_size_t =
    if conn.state == csConnected:
        result = socketSend(conn.fd, data)
    else:
        result = 0

## Receive data
proc `recv`(conn: var TCPConnection, buf: seq[byte]): c_size_t =
    if conn.state == csConnected:
        result = socketRecv(conn.fd, buf)
    else:
        result = 0

## Close connection
proc `close`(conn: var TCPConnection): void =
    if conn.fd >= 0:
        socketClose(conn.fd)
        conn.fd = -1
        conn.state = csDisconnected
