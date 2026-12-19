import std/assertions

import nimmumble/endian

static:
  doAssert swap(0x1234'u16) == 0x3412'u16
  doAssert swap(0x12345678'u32) == 0x78563412'u32
  doAssert swap(0x0102030405060708'u64) == 0x0807060504030201'u64

block endian_detection:
  doAssert isBigEndian() != isLittleEndian()

block swap_involution:
  doAssert swap(swap(0'u16)) == 0'u16
  doAssert swap(swap(0xABCD'u16)) == 0xABCD'u16
  doAssert swap(swap(0xDEADBEEF'u32)) == 0xDEADBEEF'u32
  doAssert swap(swap(0x0123456789ABCDEF'u64)) == 0x0123456789ABCDEF'u64
  doAssert swap(0'u16) == 0'u16
  doAssert swap(0xFFFF'u16) == 0xFFFF'u16
  doAssert swap(0xFF00'u16) == 0x00FF'u16
  doAssert swap(0xFF000000'u32) == 0x000000FF'u32
  doAssert swap(0xFF00000000000000'u64) == 0x00000000000000FF'u64

block network_host:
  doAssert toNetwork(0x1234'u16) == toHost(0x1234'u16)
  doAssert toHost(toNetwork(0x1234'u16)) == 0x1234'u16
  doAssert toHost(toNetwork(0x89ABCDEF'u32)) == 0x89ABCDEF'u32
  doAssert toHost(toNetwork(0x0123456789ABCDEF'u64)) == 0x0123456789ABCDEF'u64
  when cpuEndian == littleEndian:
    doAssert toNetwork(0x1234'u16) == 0x3412'u16
    doAssert toNetwork(0x12345678'u32) == 0x78563412'u32
    doAssert toNetwork(0x0102030405060708'u64) == 0x0807060504030201'u64
  else:
    doAssert toNetwork(0x1234'u16) == 0x1234'u16
    doAssert toNetwork(0x12345678'u32) == 0x12345678'u32
    doAssert toNetwork(0x0102030405060708'u64) == 0x0102030405060708'u64
