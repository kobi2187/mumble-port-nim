## IP address + port (upstream `mumble::Endpoint`).
##
## All sockets are dual-stack IPv6, so conversion always goes through
## `sockaddr_in6`; IPv4 peers appear as mapped addresses there and as plain
## IPv4 here. IPv6 scope ids are not represented (nor by `IpAddress`).

import std/[nativesockets, net, options]
import ./ip
export net.Port, net.`==`, net.`$`

type Endpoint* = object
  ip*: IP
  port*: Port

func initEndpoint*(ip: IP, port: Port): Endpoint = Endpoint(ip: ip, port: port)

func anyV6*(port = Port(0)): Endpoint =
  ## `[::]:port`: every interface, IPv4 included on dual-stack sockets.
  Endpoint(ip: IPv6_any(), port: port)

func `$`*(e: Endpoint): string =
  case e.ip.family
  of IpAddressFamily.IPv4: $e.ip & ":" & $e.port
  of IpAddressFamily.IPv6: "[" & $e.ip & "]:" & $e.port

proc toSockAddr6*(e: Endpoint): Sockaddr_in6 =
  result.sin6_family = typeof(result.sin6_family)(toInt(Domain.AF_INET6))
  result.sin6_port = nativesockets.htons(uint16(e.port))
  let bytes = e.ip.toV6Bytes
  copyMem(addr result.sin6_addr, unsafeAddr bytes[0], 16)

proc toEndpoint*(sa: Sockaddr_in6): Endpoint =
  var bytes: array[16, byte]
  copyMem(addr bytes[0], unsafeAddr sa.sin6_addr, 16)
  Endpoint(ip: ipFromBytes(bytes).get, port: Port(nativesockets.ntohs(sa.sin6_port)))
