# PORT_MAP — upstream source → Nim target verification map

Every upstream source file is mapped to a Nim module and a verification
mechanism. A module is only marked **DONE** after its target tests pass in
debug, release and danger mode. Security fixes get isolated regression tests
under `tests/t*regressions*.nim` (or documented in the module's security block
and in `DECISIONS.md`).

Status legend: `TODO` (not started), `WIP` (implementation started / tests
pending), `DONE` (tests pass), `SPIKE` (PoC only), `N/A` (documented reason).

## 1. nimmumble (port of mumble-voip/libmumble)

| Upstream file(s) | Nim target | Tests | Status |
|---|---|---|---|
| `include/mumble/Types.hpp` | `nimmumble/types.nim` | `tests/ttypes.nim` | WIP |
| `include/mumble/Endian.hpp` | `nimmumble/endian.nim` | `tests/tendian.nim` | WIP |
| `include/mumble/Base64.hpp`, `src/Base64.{hpp,cpp}` | `nimmumble/base64.nim` | `tests/tbase64.nim` (upstream Data.hpp vectors), `tests/tbase64_regressions.nim` | WIP |
| `include/mumble/Hash.hpp`, `src/Hash.{hpp,cpp}` | `nimmumble/hash.nim` | `tests/thash.nim` (upstream Data.hpp vectors + NIST) | TODO |
| `include/mumble/Crypt.hpp`, `src/Crypt.{hpp,cpp}` | `nimmumble/crypt.nim` | `tests/tcrypt.nim` (NIST/RFC vectors, roundtrips), `tests/tcrypt_regressions.nim` | TODO |
| `include/mumble/CryptOCB2.hpp`, `src/CryptOCB2.{hpp,cpp}` | `nimmumble/cryptocb2.nim` (isolated legacy cipher) | `tests/tcryptocb2.nim` (oracle vectors + roundtrips), `tests/tcryptocb2_regressions.nim` | TODO |
| (RFC 8439, no upstream file) | `nimmumble/chacha20poly1305.nim` | `tests/tchacha20poly1305.nim` | TODO |
| `include/mumble/Key.hpp`, `src/Key.{hpp,cpp}` | `nimmumble/key.nim` | `tests/tkey.nim` | TODO |
| `include/mumble/Cert.hpp`, `src/Cert.{hpp,cpp}` | `nimmumble/cert.nim` | `tests/tcert.nim` | TODO |
| `include/mumble/Opus.hpp`, `src/Opus.{hpp,cpp}` | `nimmumble/opus.nim` | `tests/topus.nim` (upstream TestOpus) | TODO |
| `include/mumble/PacketDataStream.hpp` | `nimmumble/packetdatastream.nim` | `tests/tpacketdatastream.nim` (upstream TestPacketDataStream) | TODO |
| `src/proto/MumbleTCP.proto`, `src/proto/MumbleUDP.proto`, `include/mumble/Message.hpp` | `nimmumble/proto.nim`, `nimmumble/message.nim` | `tests/tmessage.nim`, `tests/tproto_regressions.nim` | TODO |
| `include/mumble/Pack.hpp`, `src/Pack.cpp` | `nimmumble/pack.nim` | `tests/tpack.nim`, `tests/tpack_regressions.nim` | TODO |
| `include/mumble/IP.hpp`, `ipxx/include/ipxx/Address.hpp` | `nimmumble/ip.nim` | `tests/tip.nim` (port of ipxx `tests/Address.cpp`) | TODO |
| `include/mumble/Endpoint.hpp`, `ipxx/include/ipxx/Endpoint.hpp` | `nimmumble/endpoint.nim` | `tests/tendpoint.nim` (port of ipxx `tests/Endpoint.cpp`) | TODO |
| `ipxx/include/ipxx/Subnet.hpp` | not used by libmumble; optional `nimmumble/subnet.nim` | optional port of ipxx `tests/Subnet.cpp` | N/A (unused) |
| `include/mumble/Lib.hpp`, `src/Lib.cpp` | `nimmumble/lib.nim` | `tests/tlib.nim` | TODO |
| `src/Socket.{hpp,cpp}` | `nimmumble/socket.nim` | via `tests/ttransport.nim` | TODO |
| `src/Monitor.{hpp,cpp}` | `nimmumble/monitor.nim` | `tests/tmonitor.nim` | TODO |
| `src/TCP.{hpp,cpp}` | `nimmumble/tcp.nim` | `tests/ttransport.nim` | TODO |
| `src/UDP.{hpp,cpp}` | `nimmumble/udp.nim` | `tests/ttransport.nim` | TODO |
| `src/TLS.{hpp,cpp}` | `nimmumble/tls.nim` | `tests/ttls.nim`, `tests/ttls_regressions.nim` | TODO |
| `include/mumble/Connection.hpp`, `src/Connection.{hpp,cpp}` | `nimmumble/connection.nim` | `tests/tconnection.nim` | TODO |
| `include/mumble/Peer.hpp`, `src/Peer.{hpp,cpp}` | `nimmumble/peer.nim` | `tests/tpeer.nim` + `tests/tintegration.nim` | TODO |
| `examples/{MumbleInit.*,ExampleClient/*,ExampleServer/*}` | `examples/` | compile + loopback run | TODO |
| `tests/TestBase64/*` | vectors into `tests/data/base64_vectors.nim` | `tests/tbase64.nim` | WIP |
| `tests/TestHash/*` | vectors into `tests/data/hash_vectors.nim` | `tests/thash.nim` | TODO |
| `tests/TestCrypt/*` | `tests/tcrypt.nim`, `tests/tcryptocb2.nim` | same | TODO |
| `tests/TestOpus/*` | `tests/topus.nim` | same | TODO |
| `tests/TestPacketDataStream/*` | `tests/tpacketdatastream.nim` | same | TODO |
| `tests/ThreadManager.*` | not ported (C++ test runner infra) | N/A | N/A |

## 2. nimxound (port of mumble-voip/libxound / CrossAudio)

| Upstream file(s) | Nim target | Tests | Status |
|---|---|---|---|
| `include/crossaudio/ErrorCode.h`, `Direction.h`, `BitFormat.h`, `Channel.h`, `Node.h` | `nimxound/types.nim` | `tests/ttypes.nim` | TODO |
| `include/crossaudio/Backend.h`, `src/Backend.{c,h}` | `nimxound/backend.nim` | `tests/tbackend.nim` | TODO |
| `include/crossaudio/Engine.h`, `src/Engine.{c,h}` | `nimxound/engine.nim` | `tests/tengine.nim` | TODO |
| `include/crossaudio/Flux.h`, `src/Flux.{c,h}` | `nimxound/flux.nim` | `tests/tflux.nim` | TODO |
| `src/Node.{c,h}` | `nimxound/node.nim` | `tests/tnode.nim` | TODO |
| `src/backends/ALSA/{ALSA,Engine,Flux}.*` | `nimxound/backends/alsa.nim` | `tests/tbackend_alsa.nim` (graceful skip) | TODO |
| `src/backends/OSS/{OSS,FileDescriptor,Mixer,Engine,Flux}.*` | `nimxound/backends/oss.nim` | `tests/tbackend_oss.nim` (graceful skip) | TODO |
| `src/backends/PulseAudio/*` | `nimxound/backends/pulse.nim` | `tests/tbackend_pulse.nim` (graceful skip) | TODO |
| `src/backends/Sndio/*` | `nimxound/backends/sndio.nim` | `tests/tbackend_sndio.nim` (graceful skip) | TODO |
| `src/backends/PipeWire/*` | `nimxound/backends/pipewire.nim` | `tests/tbackend_pipewire.nim` (graceful skip) | TODO |
| `src/backends/WASAPI/*` | `nimxound/backends/wasapi.nim` | compile-only on Linux; runtime parked | TODO |
| (extension) | `nimxound/dummy.nim` | `tests/tdummy.nim` | TODO |
| `src/tests/TestEnum/*` | `tests/tenum.nim` | same | TODO |
| `src/tests/TestLoopback/*` | `tests/tloopback.nim` | same (Dummy backend deterministic, system backends if usable) | TODO |
| `src/tests/{Common.h,Key.h,RingBuffer.h}` | test helpers in `tests/helpers/` | N/A | N/A |

## 3. Verification protocol per module

1. Spike/PoC a risky dependency or upstream behavior first.
2. Port implementation + upstream/standard vectors into `tests/t<module>.nim`.
3. Add security/bug regression tests in `tests/t<module>_regressions.nim` for
   every identified upstream defect (listed in DECISIONS.md).
4. Run `tests/tester.nim` in debug, `-d:release`, `-d:danger`; run ASan for
   modules using FFI/manual memory.
5. Update this map, `STATE.md`, `BACKLOG.md`, `ARCHITECTURE.md` (and
   `DECISIONS.md` for decisions/deviations).
