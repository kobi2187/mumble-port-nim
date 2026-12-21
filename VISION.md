# VISION

## What this project is

A pure-Nim port of the two foundation libraries used by the Mumble ecosystem:

- **libmumble** (`mumble-voip/libmumble`): Mumble protocol/client-server library —
  messages, wire packing, UDP audio framing, tunneling, OCB2/AES crypto, TLS,
  connection handling, peer/threading model, Opus wrapper.
- **libxound** (`mumble-voip/libxound`, public prefix `CrossAudio_`): cross-platform
  audio backend library — backend abstraction, engines, flux streams, node
  enumeration, and the ALSA/OSS/PulseAudio/Sndio/PipeWire/WASAPI backends.

The port must be usable from Nim without requiring the C++ originals, while
remaining wire-compatible with Mumble clients and servers.

## User direction (non-negotiable)

- **Main library and audio side are pure Nim.** Protocol structs, protobuf wire
  encoding/decoding, packet framing, PacketDataStream, crypto composition (OCB2),
  backend/engine/flux logic, and all control flow live in Nim code in this repo.
- **Other dependencies may be FFI.** Native dependencies sit behind Nim module
  boundaries: OpenSSL (EVP/X509/TLS), libopus, ALSA/PulseAudio/Sndio/PipeWire/OSS
  system APIs.
- **Leverage mature libraries where they fit.** Adopt/wrap mature native libraries
  instead of reimplementing crypto primitives, codecs, or audio transports. Name
  rejected alternatives when building something ourselves.

## Ranked goals

1. **Wire and behavioral correctness** — match upstream wire formats, crypto
   outputs, Base64/Hash/PacketDataStream edge cases, and observable API semantics.
2. **Verifiable port** — port upstream test vectors and add Nim-native tests and
   integration checks; never declare a module done without running it.
3. **Clean module boundaries** — each module fits in context, has a narrow API,
   and hides native FFI details.
4. **Idiomatic Nim API** — Nim types/procs that mirror upstream concepts without
   forcing C++ ownership patterns; usable from examples.
5. **Linux-first completeness, cross-platform structure** — fully implement and
   test Linux backends/features; keep Windows backends (WASAPI) structured so they
   can be completed/tested on Windows.

## Non-goals

- Providing a drop-in C ABI for `libxound` or a C++ ABI for `libmumble`.
- Reimplementing OpenSSL primitives, libopus codec internals, or kernel audio
  drivers in Nim.
- Shipping the C++ sources as part of the build.
- Supporting CoreAudio (no implementation exists upstream either).

## Open questions

- **WASAPI on non-Windows CI**: upstream WASAPI logic can be ported, but cannot be
  executed on this Linux host. Resolving signal: a Windows host/CI run.
- **Exact public API shape**: draft APIs are defined in ARCHITECTURE.md and module
  code; rename/reshape freely if downstream ergonomics demand it (local, reversible
  until examples/external users depend on it).

## Open question (2026-12-21): message typing for nimmumble
Hand-port upstream's ~35 `Message` wrapper structs + conversion, or expose types generated from the
  RESOLVED 2026-12-21: option (b) own wire codec + hand-written types (human choice).
`.proto` files directly? Resolving signal: a spike encoding/decoding one real `Version`, `Authenticate`
and `UserState` message with `protobuf_serialization` against upstream test bytes. Until then
`message.nim` stays DRAFT and framing (`pack.nim`) proceeds independently.

  Signal received 2026-12-21: spike done, see DECISIONS.md. Generated types work but need `-d:ConformanceTest`, a patched .proto and 4 heavy deps. Awaiting human call: (a) adopt protobuf_serialization with patched vendored .proto, (b) own minimal wire codec + hand-written types.
