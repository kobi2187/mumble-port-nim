## Pure Nim Endpoint type with sockaddr conversion
## Ported from libmumble semantics

import dynlib

## C sockaddr structures

sockaddrIn = object
    family: c_int = 2       ## AF_INET
    addr: c_int = 0       ## IP address (network byte order)
    port: c_int = 0       ## Port (network byte order)

sockaddrIn6 = object
    family: c_int = 10      ## AF_INET6
    flowinfo: c_uint = 0
    addr: seq[c_int] = newSeq[byte](16)  ## 16 bytes, network byte order
    scope_id: c_uint = 0

## C function declarations

foreign proc socket(af: c_int, type: c_int, protocol: c_int): c_int = "socket"
foreign proc connect(fd: c_int, addr: ptr sockaddr, addrlen: c_int): c_int = "connect"
foreign proc send(fd: c_int, buf: ptr c_char, len: c_size_t, flags: c_int): c_size_t = "send"
foreign proc recv(fd: c_int, buf: ptr c_char, len: c_size_t, flags: c_int): c_size_t = "recv"
foreign proc close(fd: c_int) = "close"
foreign proc htons(netshort: c_short): c_short = "htons"
foreign proc htonl(netlong: c_long): c_long = "htonl"
foreign proc ntohs(hostshort: c_short): c_short = "ntohs"
foreign proc ntohl(hostlong: c_long): c_long = "ntohl"

## Endpoint type

type Endpoint = object
    addr: IPv4 or IPv6
    port: uint16  ## port in network byte order

## Create endpoint from IPv4 + port
proc makeEndpointV4(addr: IPv4, port: uint16): Endpoint =
    Endpoint(addr: addr, port: port)

## Create endpoint from IPv6 + port
proc makeEndpointV6(addr: IPv6, port: uint16): Endpoint =
    Endpoint(addr: addr, port: port)

## sockaddr conversion procs

proc endpointToSockaddr(ep: Endpoint): ptr sockaddr =
    switch ep.addr:
    |IPv4 ip:
        result = sockaddr_in(ip.ip, ep.port)
    |IPv6 ip:
        result = sockaddr_in6(ip.ip, ep.port)

proc sockaddrToEndpoint(sa: ptr sockaddr, addrlen: c_int): Endpoint =
    result = Endpoint(addr: IPv4(ip.addr), port: 0)  ## simplified
    case sa.family:
    |2:  ## AF_INET
        result.port = uint16(sa.port)
    |10:  ## AF_INET6
        result.port = uint16(sa.port)
    else:
        result.port = 0

## Default endpoint (0.0.0.0:0)
const defaultEndpoint: Endpoint = makeEndpointV4(ip4_from_parts(0, 0, 0, 0), 0)
