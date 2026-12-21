## IP addresses (upstream `mumble::IP`, an alias of `ipxx::Address`).
##
## Uses the stdlib `IpAddress`; this module adds only what the protocol needs:
## the 16-byte form, in which IPv4 travels as `::ffff:a.b.c.d`.

import std/[net, options]
export net.IpAddress, net.IpAddressFamily, net.parseIpAddress, net.isIpAddress,
  net.`==`, net.`$`

type IP* = IpAddress

const mappedPrefix = [0'u8, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0xFF, 0xFF]

func toV6Bytes*(ip: IP): array[16, byte] =
  ## IPv6 bytes in network order; IPv4 becomes a mapped address.
  case ip.family
  of IpAddressFamily.IPv6: result = ip.address_v6
  of IpAddressFamily.IPv4:
    for i, b in mappedPrefix: result[i] = b
    for i, b in ip.address_v4: result[12 + i] = b

func ipFromBytes*(data: openArray[byte]): Option[IP] =
  ## From 4 or 16 network-order bytes; `none` for any other length. Mapped
  ## addresses come back as plain IPv4, so both spellings compare equal.
  if data.len == 4 or (data.len == 16 and data[0 ..< 12] == mappedPrefix):
    var ip = IP(family: IpAddressFamily.IPv4)
    for i in 0 ..< 4: ip.address_v4[i] = data[data.len - 4 + i]
    return some(ip)
  if data.len == 16:
    var ip = IP(family: IpAddressFamily.IPv6)
    for i in 0 ..< 16: ip.address_v6[i] = data[i]
    return some(ip)
