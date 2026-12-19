## Endianness helpers mirroring `include/mumble/Endian.hpp`.
##
## Upstream exposes a class of static functions; Nim cannot overload on
## module-level names, so these are plain functions with unsigned overloads.

func isBigEndian*(): bool {.inline.} =
  ## Return `true` when the host is big-endian.
  cpuEndian == bigEndian

func isLittleEndian*(): bool {.inline.} =
  ## Return `true` when the host is little-endian.
  cpuEndian == littleEndian

func swap*(value: uint16): uint16 {.inline.} =
  ## Byte-swap a 16-bit unsigned integer.
  for i in 0'u8 ..< 2'u8:
    result = (result shl 8) + ((value shr (i * 8)) and 0xFF)

func swap*(value: uint32): uint32 {.inline.} =
  ## Byte-swap a 32-bit unsigned integer.
  for i in 0'u8 ..< 4'u8:
    result = (result shl 8) + ((value shr (i * 8)) and 0xFF)

func swap*(value: uint64): uint64 {.inline.} =
  ## Byte-swap a 64-bit unsigned integer.
  for i in 0'u8 ..< 8'u8:
    result = (result shl 8) + ((value shr (i * 8)) and 0xFF)

func toNetwork*(value: uint16): uint16 {.inline.} =
  ## Convert a 16-bit integer from host to network byte order.
  if isBigEndian(): value else: swap(value)

func toNetwork*(value: uint32): uint32 {.inline.} =
  ## Convert a 32-bit integer from host to network byte order.
  if isBigEndian(): value else: swap(value)

func toNetwork*(value: uint64): uint64 {.inline.} =
  ## Convert a 64-bit integer from host to network byte order.
  if isBigEndian(): value else: swap(value)

func toHost*(value: uint16): uint16 {.inline.} =
  ## Convert a 16-bit integer from network to host byte order.
  if isBigEndian(): value else: swap(value)

func toHost*(value: uint32): uint32 {.inline.} =
  ## Convert a 32-bit integer from network to host byte order.
  if isBigEndian(): value else: swap(value)

func toHost*(value: uint64): uint64 {.inline.} =
  ## Convert a 64-bit integer from network to host byte order.
  if isBigEndian(): value else: swap(value)
