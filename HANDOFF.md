# HANDOFF

nimmumble is complete for POSIX, with a working example server and client (`examples/`). Remaining:
the PipeWire and WASAPI backends of nimxound. PipeWire's runtime library is installed here but its
headers are not; WASAPI needs Windows to run. After that, the most useful check is the example client
against a real Mumble server. Read STATE.md for what is unverified and DECISIONS.md for why.
