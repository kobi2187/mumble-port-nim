## TLS 1.2/1.3 as a state machine without I/O (port of `mumble::SocketTLS`).
##
## `TlsContext` holds the configuration and is shared by many `TlsSession`s.
## A session turns received bytes (`feed`) into plaintext (`read`), and
## plaintext (`write`) into bytes to send (`takeOutput`). The caller moves the
## bytes, so writes never block and a dead socket cannot raise SIGPIPE.
##
## Whom to trust is an explicit choice. Upstream always accepts any peer:
## - `vpCa` (default): valid CA chain, and for clients a matching host name.
## - `vpPinned`: the peer's certificate must match a SHA-256 fingerprint.
## - `vpAcceptAny`: no authentication. The usual Mumble model, where servers and
##   users have self-signed certificates: the application MUST check
##   `peerChain[0]` itself (known fingerprint, or ask the user). Without that,
##   anybody on the network path can impersonate the server.
##
## Also over upstream: TLS 1.2 minimum, no compression, renegotiation, session
## cache or tickets.

import ./[cert, key, openssl3]

type
  TlsRole* = enum trClient, trServer

  VerifyPolicy* = enum vpCa, vpPinned, vpAcceptAny ## default is the strictest

  TlsConfig* = object
    role*: TlsRole
    chain*: CertChain ## own certificate, leaf first; required for servers
    key*: Key
    case policy*: VerifyPolicy
    of vpAcceptAny: discard
    of vpPinned: pinned*: seq[seq[byte]] ## accepted `cert.fingerprint`s
    of vpCa: caFile*: string             ## PEM bundle; "" uses the system's

  TlsContext* = object
    ctx: ptr SSL_CTX
    role: TlsRole
    policy: VerifyPolicy
    pinned: seq[seq[byte]]

  TlsState* = enum
    tsInvalid,  ## default value, or the context was invalid
    tsHandshake, tsOpen,
    tsClosed,   ## the peer ended the session cleanly
    tsFailed    ## protocol error or rejected certificate

  TlsSession* = object
    ssl: ptr SSL
    input, output: ptr BIO ## owned by `ssl`
    state: TlsState
    policy: VerifyPolicy
    pinned: seq[seq[byte]]

proc `=destroy`(c: TlsContext) =
  if c.ctx != nil: SSL_CTX_free(c.ctx)
  `=destroy`(c.pinned)
proc `=copy`(a: var TlsContext, b: TlsContext) {.error.}
proc `=destroy`(s: TlsSession) =
  if s.ssl != nil: SSL_free(s.ssl)
  `=destroy`(s.pinned)
proc `=copy`(a: var TlsSession, b: TlsSession) {.error.}

proc acceptAll(ok: cint, ctx: ptr X509_STORE_CTX): cint {.cdecl.} = 1

proc configure(ctx: ptr SSL_CTX, cfg: TlsConfig): bool =
  if SSL_CTX_ctrl(ctx, SSL_CTRL_SET_MIN_PROTO_VERSION, TLS1_2_VERSION, nil) != 1: return false
  discard SSL_CTX_set_options(ctx, SSL_OP_NO_TICKET or SSL_OP_NO_COMPRESSION or
                                   SSL_OP_NO_RENEGOTIATION)
  discard SSL_CTX_ctrl(ctx, SSL_CTRL_SET_SESS_CACHE_MODE, 0, nil)
  if SSL_CTX_set_num_tickets(ctx, 0) != 1: return false

  if cfg.chain.len > 0:
    if SSL_CTX_use_certificate(ctx, cfg.chain[0].handle) != 1 or
       not cfg.key.isValid or SSL_CTX_use_PrivateKey(ctx, cfg.key.handle) != 1 or
       SSL_CTX_check_private_key(ctx) != 1: return false
    for i in 1 ..< cfg.chain.len: # larg 1: take an own reference
      if SSL_CTX_ctrl(ctx, SSL_CTRL_CHAIN_CERT, 1, cfg.chain[i].handle) != 1: return false
  elif cfg.role == trServer: return false

  case cfg.policy
  of vpAcceptAny:
    SSL_CTX_set_verify(ctx, SSL_VERIFY_PEER or SSL_VERIFY_CLIENT_ONCE, acceptAll)
  of vpPinned:
    if cfg.pinned.len == 0: return false
    SSL_CTX_set_verify(ctx, SSL_VERIFY_PEER or SSL_VERIFY_CLIENT_ONCE or
                            SSL_VERIFY_FAIL_IF_NO_PEER_CERT, acceptAll)
  of vpCa:
    SSL_CTX_set_verify(ctx, SSL_VERIFY_PEER or SSL_VERIFY_CLIENT_ONCE or
                            SSL_VERIFY_FAIL_IF_NO_PEER_CERT, nil)
    let loaded =
      if cfg.caFile.len > 0: SSL_CTX_load_verify_file(ctx, cstring(cfg.caFile))
      else: SSL_CTX_set_default_verify_paths(ctx)
    if loaded != 1: return false
  true

proc initTlsContext*(cfg: TlsConfig): TlsContext =
  ## Check `isValid`: false for a missing/mismatched key, a server without a
  ## certificate, no pins, or an unreadable CA file.
  let ctx = SSL_CTX_new(if cfg.role == trServer: TLS_server_method() else: TLS_client_method())
  if ctx == nil: return
  if configure(ctx, cfg):
    result = TlsContext(ctx: ctx, role: cfg.role, policy: cfg.policy)
    if cfg.policy == vpPinned: result.pinned = cfg.pinned
  else: SSL_CTX_free(ctx)
  ERR_clear_error()

func isValid*(c: TlsContext): bool = c.ctx != nil
func role*(c: TlsContext): TlsRole = c.role

proc initTlsSession*(c: TlsContext, host = ""): TlsSession =
  ## `host`: server name, for clients. Sent as SNI, and what `vpCa` checks the
  ## certificate against; a `vpCa` client without one is refused (`tsInvalid`).
  if c.ctx == nil or '\0' in host or (c.policy == vpCa and c.role == trClient and host.len == 0):
    return
  let ssl = SSL_new(c.ctx)
  if ssl == nil: return
  if host.len > 0 and c.role == trClient:
    if SSL_ctrl(ssl, SSL_CTRL_SET_TLSEXT_HOSTNAME, 0, cstring(host)) != 1 or
       SSL_set1_host(ssl, cstring(host)) != 1:
      SSL_free(ssl)
      return
  let input = BIO_new(BIO_s_mem())
  let output = BIO_new(BIO_s_mem())
  if input == nil or output == nil:
    if input != nil: discard BIO_free(input)
    if output != nil: discard BIO_free(output)
    SSL_free(ssl)
    return
  SSL_set_bio(ssl, input, output)
  if c.role == trServer: SSL_set_accept_state(ssl) else: SSL_set_connect_state(ssl)
  TlsSession(ssl: ssl, input: input, output: output, state: tsHandshake,
             policy: c.policy, pinned: c.pinned)

func state*(s: TlsSession): TlsState = s.state

proc fail(s: var TlsSession) =
  s.state = tsFailed
  ERR_clear_error()

proc peerChain*(s: TlsSession): CertChain =
  ## The certificates the peer sent, leaf first; empty if none. The peer has
  ## proven to own only the leaf's key: the rest are claims unless `vpCa`.
  if s.ssl == nil: return
  let leaf = cert.fromHandle(SSL_get1_peer_certificate(s.ssl))
  if not leaf.isValid: return
  result.add leaf
  let stack = SSL_get_peer_cert_chain(s.ssl)
  if stack == nil: return
  for i in 0 ..< OPENSSL_sk_num(stack):
    let x = OPENSSL_sk_value(stack, i)
    if X509_up_ref(x) == 1:
      let c = cert.fromHandle(x)
      if i > 0 or c != leaf: result.add c # clients see the leaf here too

proc protocol*(s: TlsSession): string =
  ## e.g. "TLSv1.3"
  if s.ssl != nil: $SSL_get_version(s.ssl) else: ""

proc handshake*(s: var TlsSession) =
  ## Advance as far as the fed input allows. Clients call it once to start.
  if s.state != tsHandshake: return
  ERR_clear_error()
  let ret = SSL_do_handshake(s.ssl)
  if ret == 1:
    if s.policy == vpPinned:
      let chain = s.peerChain
      if chain.len == 0 or chain[0].fingerprint notin s.pinned:
        s.fail()
        return
    s.state = tsOpen
  elif SSL_get_error(s.ssl, ret) != SSL_ERROR_WANT_READ: s.fail()

proc feed*(s: var TlsSession, data: openArray[byte]) =
  ## Hand over bytes received from the peer.
  if s.state notin {tsHandshake, tsOpen} or data.len == 0: return
  if BIO_write(s.input, unsafeAddr data[0], cint(data.len)) != cint(data.len): s.fail()
  s.handshake()

proc read*(s: var TlsSession, buf: var openArray[byte]): int =
  ## Next decrypted bytes; 0 when more input is needed or the session ended
  ## (see `state`). Call until it returns 0.
  if s.state != tsOpen or buf.len == 0: return 0
  ERR_clear_error()
  let ret = SSL_read(s.ssl, addr buf[0], cint(buf.len))
  if ret > 0: return int(ret)
  case SSL_get_error(s.ssl, ret)
  of SSL_ERROR_WANT_READ: discard
  of SSL_ERROR_ZERO_RETURN: s.state = tsClosed
  else: s.fail()

proc write*(s: var TlsSession, data: openArray[byte]): bool =
  ## Encrypt all of `data`; false unless the session is open.
  if s.state != tsOpen: return false
  if data.len == 0: return true
  if data.len > int(cint.high): return false
  ERR_clear_error()
  result = SSL_write(s.ssl, unsafeAddr data[0], cint(data.len)) == cint(data.len)
  if not result: s.fail()

proc close*(s: var TlsSession) =
  ## Queue the closing alert; send what `takeOutput` returns.
  if s.state == tsOpen:
    ERR_clear_error()
    discard SSL_shutdown(s.ssl)
    ERR_clear_error()
    s.state = tsClosed

proc takeOutput*(s: var TlsSession): seq[byte] =
  ## Bytes to send to the peer; alerts are included even after a failure.
  if s.output == nil: return
  result = newSeq[byte](int(BIO_ctrl_pending(s.output)))
  if result.len > 0:
    let n = BIO_read(s.output, addr result[0], cint(result.len))
    result.setLen(max(n, 0))
