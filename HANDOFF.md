# HANDOFF

The port is feature complete: nimmumble for POSIX, with a working example server and client
(`examples/`), and nimxound with every upstream backend. What remains is checking against the real
world: a real Mumble client against our server (the example client works with Mumble's server
1.5.517; servers before 1.5 need the older voice format, not implemented), real Windows for WASAPI, and OSS and sndio devices. nimmumble now builds
for Windows; its full suite has only run on Linux. Read STATE.md for what is unverified and DECISIONS.md for why things are
as they are.
