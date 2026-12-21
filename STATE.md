# STATE (2026-12-21)

## nimmumble — complete for POSIX

Every upstream module is ported or deliberately replaced (ARCHITECTURE.md has the list). The example
server and client talk over TLS and encrypted UDP; `tests/tintegration.nim` runs them against each
other, including TCP fallback, forged senders and random garbage.

Tests: `cd nimmumble && nimble test` (debug, release, danger; test files run in parallel).

## nimxound — core and four backends

Done: core, Dummy, ALSA, PulseAudio. OSS and Sndio are written, but their device paths have never run
here (no hardware, no sndiod). Not started: PipeWire, WASAPI.

Tests never open a microphone. PulseAudio is only tested with silence.

## Not verified

- Interoperability with a real Mumble client or server. Checked instead: Google protobuf byte vectors,
  and a Python `ssl` + protobuf client.
- Refusal of TLS 1.1 by our own setting: this system's OpenSSL already refuses it.
- Windows and macOS: never built.
