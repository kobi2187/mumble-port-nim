## X.509 certificates (port of `mumble::Cert`) over OpenSSL 3.
##
## `Cert` is a reference-counted handle to an immutable certificate. An empty
## `Cert` (default, or failed parse) has `isValid` false.
##
## Fixed over upstream: validity times are UTC (upstream runs them through
## `mktime`, shifting by the local zone), DER with trailing bytes is rejected,
## and repeated name attributes (e.g. several OU) are all returned.

import std/times
import ./[hash, key, openssl3]

type
  Cert* = object
    p: ptr X509
  CertChain* = seq[Cert] ## leaf first
  Attribute* = tuple[name, value: string] ## e.g. ("CN", "Alice")

proc `=destroy`(c: Cert) =
  if c.p != nil: X509_free(c.p)
proc `=copy`(a: var Cert, b: Cert) =
  if a.p == b.p: return
  `=destroy`(a)
  a.p = b.p
  if b.p != nil: discard X509_up_ref(b.p)
proc `=dup`(c: Cert): Cert {.nodestroy.} =
  if c.p != nil: discard X509_up_ref(c.p)
  Cert(p: c.p)

func isValid*(c: Cert): bool = c.p != nil
  ## Whether a certificate is held; says nothing about trust or expiry.
func handle*(c: Cert): ptr X509 = c.p
  ## Borrowed OpenSSL handle; valid while `c` lives.
func fromHandle*(p: ptr X509): Cert = Cert(p: p)
  ## Takes ownership of one reference.

proc parseDer*(der: openArray[byte]): Cert =
  if der.len == 0: return
  var at = unsafeAddr der[0]
  result.p = d2i_X509(nil, addr at, clong(der.len))
  ERR_clear_error()
  if result.p != nil and cast[int](at) - cast[int](unsafeAddr der[0]) != der.len:
    result = Cert()

proc parsePemChain*(pem: string): CertChain =
  ## Every certificate in `pem`, in order; empty when there is none.
  if pem.len == 0 or pem.len > int(cint.high): return
  let bio = BIO_new_mem_buf(unsafeAddr pem[0], cint(pem.len))
  if bio == nil: return
  while true:
    let x = PEM_read_bio_X509(bio, nil, passwordCallback, nil)
    if x == nil: break
    result.add Cert(p: x)
  discard BIO_free(bio)
  ERR_clear_error() # reaching the end reports "no start line"

proc parsePem*(pem: string): Cert =
  ## The first certificate in `pem`.
  let chain = parsePemChain(pem)
  if chain.len > 0: result = chain[0]

proc der*(c: Cert): seq[byte] =
  if c.p == nil: return
  let n = i2d_X509(c.p, nil)
  if n <= 0: return
  result = newSeq[byte](n)
  var at = addr result[0]
  discard i2d_X509(c.p, addr at)

proc pem*(c: Cert): string =
  if c.p == nil: return
  let bio = BIO_new(BIO_s_mem())
  if bio == nil: return
  if PEM_write_bio_X509(bio, c.p) > 0: result = readAll(bio)
  discard BIO_free(bio)

proc `==`*(a, b: Cert): bool =
  if a.p == nil or b.p == nil: a.p == b.p else: X509_cmp(a.p, b.p) == 0

proc publicKey*(c: Cert): Key =
  if c.p != nil: result = key.fromHandle(X509_get_pubkey(c.p), private = false)

proc fingerprint*(c: Cert): seq[byte] =
  ## SHA-256 of the DER form; what `TlsConfig.pinned` expects.
  if c.p != nil: result = digest("SHA256", c.der)

proc userHash*(c: Cert): seq[byte] =
  ## SHA-1 of the DER form: Mumble's user identity (`UserStateMsg.hash`, in
  ## hex). Fixed by the protocol; do not use it for pinning.
  if c.p != nil: result = digest("SHA1", c.der)

proc toTime(t: ptr ASN1_STRING): Time =
  let epoch = ASN1_TIME_set(nil, 0)
  var days, secs: cint
  if t != nil and epoch != nil and ASN1_TIME_diff(addr days, addr secs, epoch, t) == 1:
    result = fromUnix(int64(days) * 86400 + int64(secs))
  if epoch != nil: ASN1_STRING_free(epoch)

proc since*(c: Cert): Time =
  if c.p != nil: result = toTime(X509_get0_notBefore(c.p))
proc until*(c: Cert): Time =
  if c.p != nil: result = toTime(X509_get0_notAfter(c.p))

proc isAuthority*(c: Cert): bool = c.p != nil and X509_check_ca(c.p) != 0
proc isIssuerOf*(c, subject: Cert): bool =
  ## Names and key usage only; this does not verify the signature.
  c.p != nil and subject.p != nil and X509_check_issued(c.p, subject.p) == 0
proc isSelfIssued*(c: Cert): bool = c.isIssuerOf(c)
proc matches*(c: Cert, k: Key): bool =
  ## Whether `k` is the private key of this certificate.
  result = c.p != nil and k.isPrivate and X509_check_private_key(c.p, k.handle) == 1
  ERR_clear_error()

proc attributes(name: ptr X509_NAME): seq[Attribute] =
  if name == nil: return
  for i in 0 ..< X509_NAME_entry_count(name):
    let e = X509_NAME_get_entry(name, i)
    let nid = OBJ_obj2nid(X509_NAME_ENTRY_get_object(e))
    if nid == 0: continue # unknown attribute type
    var buf: ptr byte
    let n = ASN1_STRING_to_UTF8(addr buf, X509_NAME_ENTRY_get_data(e))
    if n < 0: continue
    var value = newString(n)
    if n > 0: copyMem(addr value[0], buf, n)
    CRYPTO_free(buf, nil, 0)
    result.add (name: $OBJ_nid2sn(nid), value: value)
  ERR_clear_error()

proc subjectAttributes*(c: Cert): seq[Attribute] =
  ## Peer-controlled text: values may hold any character, NUL included.
  if c.p != nil: result = attributes(X509_get_subject_name(c.p))
proc issuerAttributes*(c: Cert): seq[Attribute] =
  if c.p != nil: result = attributes(X509_get_issuer_name(c.p))
