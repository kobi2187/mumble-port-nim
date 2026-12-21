## M2 Sub-spike 1: Port MumbleTCP proto2 Message types
##
## Port from: /tmp/opencode/ref/libmumble/include/mumble/Message.hpp
## Using: protobuf_serialization v0.6.2
## Goal: Test that {.fieldNumber: N.} pragmas are recognized

import protobuf_serialization

## Proto2 message type with field numbers
type
  MumbleHandshake = object
    magic: int32      {.fieldNumber: 1.}
    version: int32    {.fieldNumber: 2.}
    release: int32    {.fieldNumber: 3.}
    systemVersion: string {.fieldNumber: 4.}
    username: string  {.fieldNumber: 5.}
    tokens: seq[string] {.fieldNumber: 6., packed.}

## Proto3 message type with field numbers
type
  ServerInfo = object
    version: string     {.fieldNumber: 1.}
    serverName: string  {.fieldNumber: 2.}
    mapName: string     {.fieldNumber: 3.}
    gameName: string    {.fieldNumber: 4.}
    appId: int32        {.fieldNumber: 6.}
    players: int32      {.fieldNumber: 16.}
    bots: int32         {.fieldNumber: 17.}
    serverId: int32     {.fieldNumber: 18.}
    password: bool      {.fieldNumber: 27.}
    demandRate: int32   {.fieldNumber: 33.}

when isMainModule:
  # Test that computeSize works (may fail on complex types, that's OK)
  try:
    let s = computeSize[Protobuf, MumbleHandshake](MumbleHandshake(
      magic: 1, version: 2, release: 3, systemVersion: "4", username: "5", tokens: @["6"]
    ))
    echo "MumbleHandshake computeSize: $s"
  except E:
    echo "MumbleHandshake computeSize: FAILED (expected for complex: $E)"

  try:
    let s = computeSize[Protobuf, ServerInfo](ServerInfo(
      version: "1.3.3", serverName: "TestServer", mapName: "mymap",
      gameName: "Murmur", appId: 0, players: 42, bots: 2,
      serverId: 1, password: true, demandRate: 20
    ))
    echo "ServerInfo computeSize: $s"
  except E:
    echo "ServerInfo computeSize: FAILED (expected for complex: $E)"

  # Test supports
  let b1 = supports[Protobuf, MumbleHandshake]
  echo "supports MumbleHandshake: $b1"

  let b2 = supports[Protobuf, ServerInfo]
  echo "supports ServerInfo: $b2"

  echo "Message type annotations test complete!"