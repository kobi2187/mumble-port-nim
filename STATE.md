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

- A real Mumble client against our example server. The other direction is checked: the example
  client against Mumble's own server 1.5.517 (Ubuntu package, run on 127.0.0.1) joins, gets UDP
  working, and hears its 440 Hz tone back through server loopback, 50 of 50 packets at the exact level.
- Servers before 1.5. They speak the older voice format, which nimmumble does not implement (nor does
  upstream libmumble). A public 1.3.0 server let the example client join, but dropped its UDP pings
  and its tunnelled voice.
- A Windows build of the examples: `chacha20poly1305.nim` links libsodium at build time, and there
  is no mingw libsodium here. OpenSSL 3 (already required) has the same cipher.
- Refusal of TLS 1.1 by our own setting: this system's OpenSSL already refuses it.
- WASAPI on real Windows, including its low-latency mode, which Wine lacks. The
  platform-independent nimxound tests and the WASAPI test pass with Wine.
- nimmumble on real Windows. The socket layer (`tests/tsocket.nim`) passes under Wine; the other
  tests need OpenSSL and Opus DLLs, not available here. Wine does not reproduce the UDP reset that
  `SIO_UDP_CONNRESET` turns off, so that part is only covered on real Windows. Nothing on macOS.
