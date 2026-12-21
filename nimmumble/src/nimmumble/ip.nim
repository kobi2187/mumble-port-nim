import strutils

## Pure Nim IP address types (IPv4/IPv6)
## Ported from libmumble semantics, using Nim's std net module

## IPv4 address (4 bytes)
type IPv4 = object
  ip: uint32  ## stored in network byte order (big-endian)

## IPv6 address (16 bytes)
type IPv6 = object
  ip: seq[byte]  ## 16 bytes, stored in network byte order

## Helper procs

## Create an IPv4 address from 4 octets (host byte order).
proc ip4_from_parts(a: uint8, b: uint8, c: uint8, d: uint8): IPv4 =
  IPv4(ip: (uint32(a) shl 24) or (uint32(b) shl 16) or (uint32(c) shl 8) or uint32(d))

## Decompose an IPv4 address into 4 octets (host byte order).
proc ip4_to_parts(a: IPv4): (uint8, uint8, uint8, uint8) =
  let b0 = uint8((a.ip shr 24) and 0xFF)
  let b1 = uint8((a.ip shr 16) and 0xFF)
  let b2 = uint8((a.ip shr 8) and 0xFF)
  let b3 = uint8(a.ip and 0xFF)
  (b0, b1, b2, b3)

## Convert IPv4 binary to text presentation.
proc ip4_ntop(a: IPv4): string =
  result = &".".([uint8((a.ip shr 24) and 0xFF), uint8((a.ip shr 16) and 0xFF), uint8((a.ip shr 8) and 0xFF), uint8(a.ip and 0xFF)])

## Convert text presentation to binary IPv4 address.
proc ip4_pton(text: string): IPv4 =
  result = IPv4(ip: 0)
  result.ip = parseHexAddr(text)

## Create an IPv6 address from 16 bytes (network byte order).
proc ip6_from_parts(parts: seq[byte]): IPv6 =
  IPv6(ip: parts)

## Convert IPv6 binary to text presentation (simplified).
proc ip6_ntop(a: IPv6): string =
  result = ""

## Convert text presentation to binary IPv6 address.
proc ip6_pton(text: string): IPv6 =
  result = IPv6(ip: @[16u8]())
  ## Simplified: just return empty for now

## Endpoint type

type Endpoint = object
  address: ref IPv4
  port: uint16

proc endpoint_from_parts(ip: IPv4, port: uint16): Endpoint =
  Endpoint(address: newIp(ip), port: port)

proc endpoint_from_parts(ip: IPv6, port: uint16): Endpoint =
  Endpoint(address: newIp(ip), port: port)

proc newIp(ip: IPv4): ref IPv4 =
  result = new(ref IPv4)
  result.ip = ip.ip

## Default endpoint (0.0.0.0:0)
const defaultEndpoint: Endpoint = Endpoint(address: newIp(ip4_from_parts(0, 0, 0, 0)), port: 0)

## Helper: parse IPv4 from dotted-decimal string
func parseHexAddr(s: string): uint32 =
  ## Simple parser for IPv4 addresses in dotted decimal format
  result = 0
  parts = s.split(".")
  if parts.len == 4:
    for p in parts:
      result = (result shl 8) or uint32(parseInt(p))
