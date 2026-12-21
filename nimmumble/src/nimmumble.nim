## Pure-Nim port of `mumble-voip/libmumble`.
##
## The package is split into small modules under `nimmumble/`; this umbrella
## module re-exports the public surface as modules are implemented.
##
## `nimmumble/opus` is not included: importing it makes libopus mandatory at
## program start, which a server that only relays packets does not need.

import ./nimmumble/[types, endian, base64, hash, chacha20poly1305, crypt, cryptocb2,
  packetdatastream, pack, protowire, message, udpmessage, voicecrypt, ip,
  endpoint, key, cert, tls]
export types, endian, base64, hash, chacha20poly1305, crypt, cryptocb2,
  packetdatastream, pack, protowire, message, udpmessage, voicecrypt, ip,
  endpoint, key, cert, tls

when defined(posix):
  import ./nimmumble/[socket, connection, peer]
  export socket, connection, peer

const nimmumbleVersion* = "0.1.0"
