# STATE (2026-12-21)

## nimmumble — complete for POSIX

Every upstream module is ported or deliberately replaced (ARCHITECTURE.md has the list). The example
server and client talk over TLS and encrypted UDP; `tests/tintegration.nim` runs them against each
other, including TCP fallback, forged senders and random garbage.

Tests: `cd nimmumble && nimble test` (debug, release, danger; test files run in parallel).

## nimxound — all upstream backends

Done: core, Dummy, ALSA, PulseAudio, PipeWire, WASAPI. OSS and Sndio are written, but their device paths have never run
here (no hardware, no sndiod).

Tests never open a microphone. PulseAudio and PipeWire are only tested with silence. The
opt-in backends are not in `nimble test`; run each as, for example,
`nim c -d:withPipeWire -r tests/tbackend_pipewire.nim`.

## Not verified

- Interoperability with a real Mumble client or server. Checked instead: Google protobuf byte vectors,
  and a Python `ssl` + protobuf client.
- Refusal of TLS 1.1 by our own setting: this system's OpenSSL already refuses it.
- WASAPI on real Windows, including its low-latency mode, which Wine lacks. The
  platform-independent nimxound tests and the WASAPI test pass with Wine.
- nimmumble on Windows (sockets are POSIX only) and anything on macOS.
