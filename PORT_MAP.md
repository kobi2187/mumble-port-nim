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
| `include/mumble/Types.hpp` | `nimmumble/types.nim` | `tests/ttypes.nim` | DONE |
| `include/mumble/Endian.hpp` | `nimmumble/endian.nim` | `tests/tendian.nim` | DONE |
| `include/mumble/Base64.hpp`, `src/Base64.{hpp,cpp}` | `nimmumble/base64.nim` | `tests/tbase64.nim` (upstream Data.hpp vectors), `tests/tbase64_regressions.nim` | DONE |
| `include/mumble/Hash.hpp`, `src/Hash.{hpp,cpp}` | `nimmumble/hash.nim` | `tests/thash.nim` (upstream Data.hpp vectors + NIST) | DONE |
| `include/mumble/Crypt.hpp`, `src/Crypt.{hpp,cpp}` | `nimmumble/crypt.nim` | `tests/tcrypt.nim` (NIST/RFC vectors, roundtrips), `tests/tcrypt_regressions.nim` | DONE |
| `include/mumble/CryptOCB2.hpp`, `src/CryptOCB2.{hpp,cpp}` | `nimmumble/cryptocb2.nim` (isolated legacy cipher) | `tests/tcryptocb2.nim` (oracle vectors + roundtrips), `tests/tcryptocb2_regressions.nim` | DONE |
| (RFC 8439, no upstream file) | `nimmumble/chacha20poly1305.nim` | `tests/tchacha20poly1305.nim` | DONE |
| `include/mumble/Key.hpp`, `src/Key.{hpp,cpp}` | `nimmumble/key.nim` | `tests/tidentity.nim` | DONE |
| `include/mumble/Cert.hpp`, `src/Cert.{hpp,cpp}` | `nimmumble/cert.nim` | `tests/tidentity.nim` | DONE |
| `include/mumble/Opus.hpp`, `src/Opus.{hpp,cpp}` | `nimmumble/opus.nim` | `tests/topus.nim` (upstream TestOpus) | DONE |
| `include/mumble/PacketDataStream.hpp` | `nimmumble/packetdatastream.nim` | `tests/tpacketdatastream.nim` (upstream TestPacketDataStream + wire vectors + hostile input) | DONE |
| `src/proto/MumbleTCP.proto`, `src/proto/MumbleUDP.proto`, `include/mumble/Message.hpp` | `nimmumble/{protowire,protocodec,message,udpmessage}.nim` | `tests/tprotowire.nim`, `tests/tmessage.nim`, `tests/tmessage_vectors.nim` | DONE |
| `include/mumble/Pack.hpp`, `src/Pack.cpp` | `nimmumble/pack.nim` | `tests/tpack.nim` (all split points, byte-at-a-time, oversize, compaction) | DONE (framing; message<->protobuf conversion is `message.nim`) |
| `include/mumble/IP.hpp`, `ipxx/include/ipxx/Address.hpp` | `nimmumble/ip.nim` | `tests/tendpoint.nim` | DONE |
| `include/mumble/Endpoint.hpp`, `ipxx/include/ipxx/Endpoint.hpp` | `nimmumble/endpoint.nim` | `tests/tendpoint.nim` | DONE |
| `ipxx/include/ipxx/Subnet.hpp` | not used by libmumble; optional `nimmumble/subnet.nim` | optional port of ipxx `tests/Subnet.cpp` | N/A (unused) |
| `include/mumble/Lib.hpp`, `src/Lib.cpp` | none | N/A | N/A (OpenSSL 3 initializes itself) |
| `src/Socket.{hpp,cpp}` | `nimmumble/socket.nim` | via `tests/ttransport.nim` | DONE |
| `src/Monitor.{hpp,cpp}` | `nimmumble/peer.nim` (`std/selectors`) | `tests/ttransport.nim` | DONE |
| `src/TCP.{hpp,cpp}` | `nimmumble/socket.nim` | `tests/ttransport.nim` | DONE |
| `src/UDP.{hpp,cpp}` | `nimmumble/socket.nim` | `tests/ttransport.nim` | DONE |
| `src/TLS.{hpp,cpp}` | `nimmumble/tls.nim` | `tests/ttls.nim` | DONE |
| `include/mumble/Connection.hpp`, `src/Connection.{hpp,cpp}` | `nimmumble/connection.nim` | `tests/ttransport.nim` | DONE |
| `include/mumble/Peer.hpp`, `src/Peer.{hpp,cpp}` | `nimmumble/peer.nim` | `tests/ttransport.nim`, `tests/tintegration.nim` | DONE |
| `examples/{MumbleInit.*,ExampleClient/*,ExampleServer/*}` | `examples/{server,client}.nim`, `nimmumble/voicecrypt.nim` | `tests/tintegration.nim`, `tests/tvoicecrypt.nim` | DONE |
| `tests/TestBase64/*` | vectors into `tests/data/base64_vectors.nim` | `tests/tbase64.nim` | DONE |
| `tests/TestHash/*` | vectors into `tests/data/hash_vectors.nim` | `tests/thash.nim` | DONE |
| `tests/TestCrypt/*` | `tests/tcrypt.nim`, `tests/tcryptocb2.nim` | same | DONE |
| `tests/TestOpus/*` | `tests/topus.nim` | same | DONE |
| `tests/TestPacketDataStream/*` | `tests/tpacketdatastream.nim` | same | DONE |
| `tests/ThreadManager.*` | not ported (C++ test runner infra) | N/A | N/A |

## 2. nimxound (port of mumble-voip/libxound / CrossAudio)

| Upstream file(s) | Nim target | Tests | Status |
|---|---|---|---|
| `include/crossaudio/ErrorCode.h`, `Direction.h`, `BitFormat.h`, `Channel.h`, `Node.h` | `nimxound/types.nim` | `tests/ttypes.nim` | DONE |
| `include/crossaudio/Backend.h`, `src/Backend.{c,h}` | `nimxound/backend.nim` | `tests/tbackend.nim` (fake second backend) | DONE |
| `include/crossaudio/Engine.h`, `src/Engine.{c,h}` | `nimxound/engine.nim` | `tests/tdummy.nim`, `tests/tbackend.nim` | DONE |
| `include/crossaudio/Flux.h`, `src/Flux.{c,h}` | `nimxound/flux.nim` | `tests/tdummy.nim`, `tests/tbackend.nim` | DONE |
| `src/Node.{c,h}` | `nimxound/node.nim` | N/A | N/A (folded into `types.nim`: `Node` is a value type, no manual free) |
| `src/backends/ALSA/{ALSA,Engine,Flux}.*` | `nimxound/backends/alsa.nim` | `tests/tbackend_alsa.nim` (null PCM; skips without libasound) | DONE |
| `src/backends/OSS/{OSS,FileDescriptor,Mixer,Engine,Flux}.*` | `nimxound/backends/oss.nim` | `tests/tbackend_oss.nim` (helpers + failure paths; skips without OSS4 headers) | PARTIAL (device path unverified) |
| `src/backends/PulseAudio/*` | `nimxound/backends/pulse.nim` | `tests/tbackend_pulse.nim` (real server, silence only; skips without one) | DONE |
| `src/backends/Sndio/*` | `nimxound/backends/sndio.nim` | `tests/tbackend_sndio.nim` (helpers + failure paths; needs `-d:withSndio`) | PARTIAL (device path unverified) |
| `src/backends/PipeWire/*` | `nimxound/backends/pipewire.nim` | `tests/tbackend_pipewire.nim` (needs `-d:withPipeWire`; skips without a server) | DONE |
| `src/backends/WASAPI/*` | `nimxound/backends/wasapi.nim` | `tests/tbackend_wasapi.nim` (Windows or Wine) | DONE (never run on Windows) |
| (extension) | `nimxound/dummy.nim` | `tests/tdummy.nim` | DONE |
| `src/tests/TestEnum/*` | `tests/tenum.nim` | same | DONE |
| `src/tests/TestLoopback/*` | `tests/tloopback.nim` | same (Dummy backend only: never opens a real microphone) | DONE |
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
