## Connection module
## Ported from libmumble connection implementation

## High-level connection management

## Connection types
type
  ConnectionDirection = enum
    cdClient
    cdServer

  ConnectionStatus = enum
    csNew
    csHandshaking
    csEstablished
    csClosing
    csClosed

## Connection configuration
type
  ConnectionConfig = object
    localEndpoint: Endpoint
    remoteEndpoint: Endpoint
    verifyPolicy: CertVerifyPolicy
    timeoutMs: int

## Connection status
type
  Connection = object
    status: ConnectionStatus
    localEndpoint: Endpoint
    remoteEndpoint: Endpoint
    created: floatTime
    lastActivity: floatTime

## Establish connection
proc `connect`(cfg: ConnectionConfig): Connection =
    result.status = ConnectionStatus.csHandshaking
    result.localEndpoint = cfg.localEndpoint
    result.remoteEndpoint = cfg.remoteEndpoint
    result.created = floatTime.now()
    result.lastActivity = floatTime.now()
    
    ## Attempt connection
    if tcpConnect(cfg.remoteEndpoint.addr.ip, cfg.remoteEndpoint.port) >= 0:
        result.status = ConnectionStatus.csEstablished
    else:
        result.status = ConnectionStatus.csClosed

## Close connection
proc `close`(conn: var Connection): void =
    socketClose(conn.fd)
    conn.status = ConnectionStatus.csClosed
    conn.lastActivity = floatTime.now()
