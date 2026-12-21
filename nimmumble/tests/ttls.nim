## TLS sessions talking through memory; no sockets.
import std/assertions
import nimmumble/[cert, key, tls, types]
import ./certutil

requireOpenssl()
selfSigned("server")
selfSigned("client")
selfSigned("ca", "/CN=Test CA")
signedBy("good", "ca", "DNS:good.test")

proc identity(name: string): (CertChain, Key) =
  (parsePemChain(load(name & ".crt")), parsePrivateKey(load(name & ".key")))
let (serverChain, serverKey) = identity("server")
let (clientChain, clientKey) = identity("client")
let (goodChain, goodKey) = identity("good")

proc serverCtx(chain = serverChain, key = serverKey): TlsContext =
  initTlsContext(TlsConfig(role: trServer, chain: chain, key: key, policy: vpAcceptAny))

proc shuttle(a, b: var TlsSession) =
  ## Exchange bytes until both sides are quiet.
  a.handshake()
  for _ in 0 ..< 20:
    let x = a.takeOutput
    b.feed(x)
    let y = b.takeOutput
    a.feed(y)
    if x.len + y.len == 0: return

proc readAll(s: var TlsSession): seq[byte] =
  var buf: array[1000, byte]
  while (let n = s.read(buf); n > 0): result.add buf[0 ..< n]

proc connect(clientCfg: TlsConfig, server: TlsContext, host = ""): (TlsState, TlsState) =
  let ctx = initTlsContext(clientCfg)
  doAssert ctx.isValid
  var c = ctx.initTlsSession(host)
  var s = server.initTlsSession()
  shuttle(c, s)
  (c.state, s.state)

block mutual_certs_and_data:
  let sctx = serverCtx()
  let cctx = initTlsContext(TlsConfig(role: trClient, chain: clientChain, key: clientKey,
                                      policy: vpAcceptAny))
  doAssert sctx.isValid and cctx.isValid
  var c = cctx.initTlsSession("server")
  var s = sctx.initTlsSession()
  doAssert not c.write(toBytes("early")) # nothing leaves before the handshake
  shuttle(c, s)
  doAssert c.state == tsOpen and s.state == tsOpen
  doAssert c.protocol == "TLSv1.3"
  doAssert c.peerChain == serverChain and s.peerChain == clientChain
  # both directions at once, larger than a record, delivered bytewise
  let big = newSeq[byte](100_000)
  doAssert c.write(toBytes("hello")) and s.write(big)
  for b in c.takeOutput: s.feed([b])
  c.feed(s.takeOutput)
  doAssert asString(s.readAll) == "hello" and c.readAll == big
  c.close()
  s.feed(c.takeOutput)
  doAssert s.readAll.len == 0 and s.state == tsClosed
  doAssert not s.write(big) and not c.write(big)

block client_without_cert: # allowed: guests exist; the chain is just empty
  let sctx = serverCtx()
  let cctx = initTlsContext(TlsConfig(role: trClient, policy: vpAcceptAny))
  var c = cctx.initTlsSession()
  var s = sctx.initTlsSession()
  shuttle(c, s)
  doAssert s.state == tsOpen and s.peerChain.len == 0

block pinning:
  let pin = serverChain[0].fingerprint
  doAssert connect(TlsConfig(role: trClient, policy: vpPinned, pinned: @[pin]),
                   serverCtx())[0] == tsOpen
  doAssert connect(TlsConfig(role: trClient, policy: vpPinned,
                             pinned: @[clientChain[0].fingerprint]), serverCtx())[0] == tsFailed

block ca_verification:
  let cfg = TlsConfig(role: trClient, policy: vpCa, caFile: dir & "/ca.crt")
  doAssert connect(cfg, serverCtx(goodChain, goodKey), "good.test") == (tsOpen, tsOpen)
  doAssert connect(cfg, serverCtx(goodChain, goodKey), "evil.test")[0] == tsFailed # name
  doAssert connect(cfg, serverCtx(), "server")[0] == tsFailed # self-signed
  let ctx = initTlsContext(cfg)
  doAssert ctx.initTlsSession("").state == tsInvalid # name check cannot be forgotten

block server_requires_pinned_client:
  let sctx = initTlsContext(TlsConfig(role: trServer, chain: serverChain, key: serverKey,
      policy: vpPinned, pinned: @[clientChain[0].fingerprint]))
  doAssert connect(TlsConfig(role: trClient, chain: clientChain, key: clientKey,
                             policy: vpAcceptAny), sctx)[1] == tsOpen
  doAssert connect(TlsConfig(role: trClient, chain: goodChain, key: goodKey,
                             policy: vpAcceptAny), sctx)[1] == tsFailed
  doAssert connect(TlsConfig(role: trClient, policy: vpAcceptAny), sctx)[1] == tsFailed

block bad_configuration:
  doAssert not initTlsContext(TlsConfig(role: trServer, policy: vpAcceptAny)).isValid
  doAssert not serverCtx(serverChain, clientKey).isValid # mismatched
  doAssert not serverCtx(serverChain, Key()).isValid
  doAssert not serverCtx(@[Cert()], serverKey).isValid
  doAssert not initTlsContext(TlsConfig(role: trClient, policy: vpPinned)).isValid
  doAssert not initTlsContext(TlsConfig(role: trClient, policy: vpCa, caFile: "/nonexistent")).isValid
  let none = TlsContext()
  var s = none.initTlsSession()
  var buf: array[8, byte]
  s.handshake(); s.feed(buf); s.close()
  doAssert s.state == tsInvalid and s.read(buf) == 0 and s.takeOutput.len == 0
  doAssert s.peerChain.len == 0 and s.protocol == ""

block garbage_and_tampering:
  let sctx = serverCtx()
  var s = sctx.initTlsSession()
  s.feed(toBytes("GET / HTTP/1.1\r\n\r\n"))
  doAssert s.state == tsFailed
  let cctx = initTlsContext(TlsConfig(role: trClient, policy: vpAcceptAny))
  var c = cctx.initTlsSession()
  var s2 = sctx.initTlsSession()
  shuttle(c, s2)
  doAssert c.write(toBytes("secret"))
  var wire = c.takeOutput
  wire[^1] = wire[^1] xor 1
  s2.feed(wire)
  doAssert s2.readAll.len == 0 and s2.state == tsFailed

block old_protocols_refused:
  # Distributions often refuse these already through OpenSSL's security level,
  # so this checks the outcome, not that our own minimum caused it.
  let sctx = serverCtx()
  var s = sctx.initTlsSession()
  # a TLS 1.1 ClientHello: version 3.2, no supported_versions extension
  var hello = @[0x16'u8, 3, 1, 0, 45, 1, 0, 0, 41, 3, 2]
  hello.add newSeq[byte](32)
  hello.add [0'u8, 0, 2, 0x00, 0x2F, 1, 0]
  s.feed(hello)
  doAssert s.state == tsFailed
