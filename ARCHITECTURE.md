# ARCHITECTURE (living map)

## 1. Module tree

### Package `nimmumble` (port of libmumble)

| Module | Responsibility | Status |
|---|---|---|
| `types.nim` | `Code`, `Version`, byte/string helpers | BUILT |
| `endian.nim` | network/host byte swaps | BUILT |
| `base64.nim` | upstream-compatible Base64 encode/decode | BUILT |
| `hash.nim` | digest wrapper over nimcrypto (SHA2/SHA3/BLAKE2/etc.) | BUILT |
| `crypt.nim` | cipher wrapper: nimcrypto AES modes/GCM + pure-Nim ChaCha20-Poly1305 | BUILT |
| `chacha20poly1305.nim` | RFC 8439 AEAD in pure Nim | BUILT |
| `cryptocb2.nim` | pure-Nim OCB2 on AES-128-ECB (nimcrypto), hardened | BUILT |
| `packetdatastream.nim` | Bounded cursor + Mumble varint codec over `seq[byte]` | BUILT |
| `pack.nim` | Wire framing only: TCP `encodeTcp` + incremental `TcpFramer` (length cap checked at header time; frames over the cap and within 8 MiB are dropped as they stream in), UDP `encodeUdp`/`decodeUdp` | BUILT |
| `protowire.nim` | Protobuf wire codec: `ProtoWriter`/`ProtoReader`, bounds-checked, sticky `ok` | BUILT |
| `protocodec.nim` | Generic message codec driven by field-number pragmas | BUILT |
| `message.nim` | All TCP message types, `encode`/`decode`/`toFrame` | BUILT |
| `udpmessage.nim` | UDP audio and ping messages, legacy 12-byte ping | BUILT |
| `voicecrypt.nim` | Per-user UDP encryption: nonce tracking, replay window, resync | BUILT (upstream has this only in its example server) |
| `key.nim`, `cert.nim` | OpenSSL 3 private keys and X.509 certificates | BUILT |
| `openssl3.nim` | the OpenSSL 3 functions the three TLS/identity modules use | BUILT |
| `tls.nim` | TLS as a state machine over memory buffers; explicit `VerifyPolicy` (`vpCa` default, `vpPinned`, `vpAcceptAny`) | BUILT |
| `ip.nim`, `endpoint.nim` | `IP` is the stdlib `IpAddress`; `Endpoint` adds the port and `sockaddr` conversion | BUILT |
| `socket.nim` | non-blocking TCP and UDP sockets (replaces upstream `Socket`, `TCP`, `UDP`) | BUILT (POSIX, Windows) |
| `connection.nim` | one TLS connection carrying TCP messages, with limits and timeouts | BUILT (POSIX, Windows) |
| `peer.nim` | event loop over a listener, connections and a UDP socket (replaces upstream `Monitor` and its threads); caps unauthenticated pings | BUILT (POSIX, Windows) |
| `opus.nim` | libopus wrapper; not in the umbrella, because importing it makes libopus mandatory | BUILT |

### Package `nimxound` (port of libxound)

| Module | Responsibility | Status |
|---|---|---|
| `types.nim` | Backend/ErrorCode/Direction/BitFormat/Channel/Node/FluxConfig/feedback types, `validate`, `frameSize` | BUILT (tested) |
| `backend.nim` | `BackendImpl` vtable + registry (`registerBackend`, `backendExists`/name/version/init/deinit) | BUILT (tested) |
| `engine.nim` | `Engine` handle; nil/freed handles fail closed with `ecNull` | BUILT (tested) |
| `flux.nim` | `Flux` handle; same fail-closed rule | BUILT (tested) |
| `dummy.nim` | deterministic no-thread test backend, driven by `pump` (extension) | BUILT (tested) |
| `backends/alsa.nim` | ALSA via fixed-soname dynlib, threaded audio loop | BUILT (tested on `null` PCM, valgrind clean) |
| `backends/oss.nim` | OSS4 via POSIX fd/ioctl (constants from `<sys/soundcard.h>`); opt-in on Linux (`-d:withOss`), auto on FreeBSD | PARTIAL (helpers/failure paths tested; device path UNVERIFIED, no OSS hardware) |
| `backends/pulse.nim` | PulseAudio via fixed-soname dynlib + header-imported structs; opt-in `-d:withPulse` | BUILT (tested vs real server: playback of silence only; valgrind clean) |
| `backends/sndio.nim` | Sndio via fixed-soname dynlib + header-imported `sio_par`; opt-in `-d:withSndio`; no node enumeration (as upstream) | PARTIAL (helpers/failure paths tested; device path UNVERIFIED, no sndiod) |
| `backends/pipewire.nim` | PipeWire via optional binding + header inlines; opt-in `-d:withPipeWire`; needs headers and `pkg-config` | BUILT (tested on a real server; capture tested on a private server with virtual sinks) |
| `backends/optlib.nim` | `optionalLib` macro: binds a system library on first use, so a missing one is an error code | BUILT (tested) |
| `backends/wasapi.nim` | WASAPI through the C interface of the COM headers; imported on Windows | BUILT (tested with Wine only) |

`node.nim` was dropped: `Node`/`Nodes` are value types, upstream's manual free is moot.

### Tools

| Module | Responsibility | Status |
|---|---|---|
| `tools/mumblecli.nim` | walking-skeleton CLI: package version, flag utilities, deterministic spike runner | BUILT |

## 2. Assembly plan

- `tools/mumblecli.nim` imports the umbrella `nimmumble` and `nimxound` modules
  via `tools/config.nims`; new spikes are added to its `spikeNames`/`runSpike`
  dispatch as modules land.
- `nimmumble` imports only its own modules + stdlib + nimcrypto. Native dependencies are
  isolated to `openssl3` (used by `key`, `cert`, `tls`), `opus` (libopus) and `socket` (POSIX).
- `nimxound` core has no backend dependency: `backend.nim` holds `BackendImpl`
  vtable and asks backend modules for implementations; missing/unavailable backends
  return nil so `backendExists` is false. `engine`/`flux` operate purely on vtables.
- `examples/{server,client}.nim` use only the public API of `nimmumble`; `tintegration.nim` runs them against each other.

## 3. Seams under tension

- Buffer/view types: Nim `seq[byte]`/`openArray[byte]` vs upstream `std::span`.
  APIs accept `openArray` where possible; ownership returns `seq[byte]`.
- Threading: everything in `nimmumble` runs inside `Peer.poll` on the caller's thread. A real
  client also has audio callbacks on another thread, so it needs a queue plus `Peer.wakeup`.
- Windows: `Peer` waits with `select()` (std/selectors), capped at FD_SETSIZE = 64 sockets by
  default, so about 60 clients. Raise with `--passC:-DFD_SETSIZE=1024`, or move to IOCP if needed.
- Audio backends may need per-backend internal state opaque outside module.

## 4. Drift log

- 2026-12-23: `ConnectionFeedback.skipped`, `Peer.maxPingsPerSecond` and `VoiceCrypt.resyncDue` added (security review).

- 2026-12-23: `socket.nim` runs on Windows too (std/nativesockets + winlean); handles are `int`.

- 2026-12-21: nimxound backends bind their libraries through `optlib.nim` instead of the `dynlib`
  pragma; PipeWire and WASAPI backends built.

- 2026-12-21: nimmumble complete for POSIX. `lib`, `monitor`, `tcp` and `udp` dropped (nothing left
  for them to do); `protocodec`, `udpmessage`, `voicecrypt` and `openssl3` added; upstream's threads
  replaced by one event loop; `protobuf_serialization` no longer a dependency. See DECISIONS.md.

- 2026-12-21: nimxound core/Dummy/ALSA built; `node.nim` folded into `types.nim`; backend
  selection is import-time registration instead of compile-time `HAS_*`. Fabricated
  stubs in `nimmumble/src/backends/` removed. nimmumble statuses corrected (key/cert
  never existed; opus draft broken; 13 committed nimmumble drafts verified non-compiling).
  See DECISIONS.md.

- 2026-12-19: Initial map created from SURVEY of upstream repos; Dummy backend
  added as port extension (see DECISIONS.md).
- 2026-12-19: Library survey closed. `protobuf_serialization` adopted behind `proto.nim`;
  `hash`/`crypt`/`cryptocb2` moved to pure Nim (nimcrypto + own ChaCha20-Poly1305);
  OpenSSL retained for TLS/X.509/keys; audio backends via direct FFI; security
  hardening policy recorded (see superseding DECISIONS.md entries). Packages scaffolded.
- 2026-12-19: Base64 now delegates codec to `std/base64`; added walking-skeleton
  CLI `tools/mumblecli.nim` and umbrella re-exports. ChaCha20-Poly1305 backend
  re-surveyed toward libsodium (nimsodium public API doesn't fit explicit nonces).
  See DECISIONS.md.
