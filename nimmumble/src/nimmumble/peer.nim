## Peer module
## Ported from libmumble peer implementation

## Peer management for Mumble transport

## Peer types
type
  PeerState = enum
    psNew
    psHandshaking
    psEstablished
    psClosing
    psClosed

  PeerInfo = object
    id: uint32
    endpoint: Endpoint
    lastSeen: floatTime
    connection: Connection

## Peer manager
type
  PeerManager = object
    peers: seq[PeerInfo]
    myID: uint32

## Create peer manager
proc `newPeerManager`(myID: uint32): PeerManager =
    result.peers = @[]
    result.myID = myID

## Add peer
proc `addPeer`(pm: var PeerManager, endpoint: Endpoint): PeerInfo =
    var p: PeerInfo
    p.id = pm.peers.len + 1
    p.endpoint = endpoint
    p.lastSeen = floatTime.now()
    p.connection = Connection(status: ConnectionStatus.csNew)
    pm.peers.add(p)
    result = p

## Remove peer
proc `removePeer`(pm: var PeerManager, peerID: uint32): bool =
    var i = 0
    while i < pm.peers.len:
        if pm.peers[i].id == peerID:
            pm.peers[i] = pm.peers[pm.peers.len - 1]
            pm.peers.setLen(pm.peers.len - 1)
            result = true
            break
        i = i + 1
    result = false

## Get peer
proc `getPeer`(pm: PeerManager, peerID: uint32): PeerInfo =
    var i = 0
    while i < pm.peers.len:
        if pm.peers[i].id == peerID:
            result = pm.peers[i]
            break
        i = i + 1
    result = PeerInfo(id: 0, endpoint: defaultEndpoint, lastSeen: floatTime(0), connection: Connection(status: ConnectionStatus.csNew))
