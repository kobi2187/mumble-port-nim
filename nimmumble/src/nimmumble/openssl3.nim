## Internal: the OpenSSL 3 functions used by `key`, `cert` and `tls`.
##
## Hand-declared instead of `std/openssl`, which lacks most of the X.509 calls,
## declares some C `int`/`long` parameters with the wrong width and searches
## several library versions. Library names are fixed.

const
  libCrypto* =
    when defined(windows): "libcrypto-3-x64.dll"
    elif defined(macosx): "libcrypto.3.dylib"
    else: "libcrypto.so.3"
  libSsl* =
    when defined(windows): "libssl-3-x64.dll"
    elif defined(macosx): "libssl.3.dylib"
    else: "libssl.so.3"

type
  EVP_PKEY* {.incompleteStruct.} = object
  X509* {.incompleteStruct.} = object
  X509_NAME* {.incompleteStruct.} = object
  X509_NAME_ENTRY* {.incompleteStruct.} = object
  ASN1_OBJECT* {.incompleteStruct.} = object
  ASN1_STRING* {.incompleteStruct.} = object
  BIO* {.incompleteStruct.} = object
  BIO_METHOD* {.incompleteStruct.} = object
  SSL* {.incompleteStruct.} = object
  SSL_CTX* {.incompleteStruct.} = object
  SSL_METHOD* {.incompleteStruct.} = object
  X509_STORE_CTX* {.incompleteStruct.} = object
  StackX509* {.incompleteStruct.} = object
  PasswordCb* = proc (buf: ptr char, size, rw: cint, u: pointer): cint {.cdecl.}
  VerifyCb* = proc (ok: cint, ctx: ptr X509_STORE_CTX): cint {.cdecl.}

const
  SSL_ERROR_NONE* = 0
  SSL_ERROR_WANT_READ* = 2
  SSL_ERROR_ZERO_RETURN* = 6
  SSL_VERIFY_PEER* = 1.cint
  SSL_VERIFY_FAIL_IF_NO_PEER_CERT* = 2.cint
  SSL_VERIFY_CLIENT_ONCE* = 4.cint
  SSL_CTRL_SET_SESS_CACHE_MODE* = 44.cint
  SSL_CTRL_SET_TLSEXT_HOSTNAME* = 55.cint
  SSL_CTRL_CHAIN_CERT* = 89.cint
  SSL_CTRL_SET_MIN_PROTO_VERSION* = 123.cint
  TLS1_2_VERSION* = 0x0303.clong
  SSL_OP_NO_TICKET* = 1'u64 shl 14
  SSL_OP_NO_COMPRESSION* = 1'u64 shl 17
  SSL_OP_NO_RENEGOTIATION* = 1'u64 shl 30

{.push cdecl, importc, dynlib: libCrypto.}
proc ERR_clear_error*()
proc CRYPTO_free*(p: pointer, file: cstring, line: cint)
proc BIO_new*(m: ptr BIO_METHOD): ptr BIO
proc BIO_s_mem*(): ptr BIO_METHOD
proc BIO_s_secmem*(): ptr BIO_METHOD
proc BIO_new_mem_buf*(data: pointer, len: cint): ptr BIO
proc BIO_free*(b: ptr BIO): cint
proc BIO_read*(b: ptr BIO, data: pointer, len: cint): cint
proc BIO_write*(b: ptr BIO, data: pointer, len: cint): cint
proc BIO_ctrl_pending*(b: ptr BIO): csize_t

proc EVP_PKEY_free*(k: ptr EVP_PKEY)
proc EVP_PKEY_up_ref*(k: ptr EVP_PKEY): cint
proc EVP_PKEY_eq*(a, b: ptr EVP_PKEY): cint
proc PEM_read_bio_PrivateKey*(b: ptr BIO, x: ptr ptr EVP_PKEY, cb: PasswordCb, u: pointer): ptr EVP_PKEY
proc PEM_read_bio_PUBKEY*(b: ptr BIO, x: ptr ptr EVP_PKEY, cb: PasswordCb, u: pointer): ptr EVP_PKEY
proc PEM_write_bio_PrivateKey*(b: ptr BIO, k: ptr EVP_PKEY, enc, kstr: pointer, klen: cint, cb: PasswordCb, u: pointer): cint
proc PEM_write_bio_PUBKEY*(b: ptr BIO, k: ptr EVP_PKEY): cint

proc X509_free*(x: ptr X509)
proc X509_up_ref*(x: ptr X509): cint
proc X509_cmp*(a, b: ptr X509): cint
proc d2i_X509*(x: ptr ptr X509, data: ptr ptr byte, len: clong): ptr X509
proc i2d_X509*(x: ptr X509, data: ptr ptr byte): cint
proc PEM_read_bio_X509*(b: ptr BIO, x: ptr ptr X509, cb: PasswordCb, u: pointer): ptr X509
proc PEM_write_bio_X509*(b: ptr BIO, x: ptr X509): cint
proc X509_get_pubkey*(x: ptr X509): ptr EVP_PKEY
proc X509_get0_notBefore*(x: ptr X509): ptr ASN1_STRING
proc X509_get0_notAfter*(x: ptr X509): ptr ASN1_STRING
proc X509_check_ca*(x: ptr X509): cint
proc X509_check_issued*(issuer, subject: ptr X509): cint
proc X509_check_private_key*(x: ptr X509, k: ptr EVP_PKEY): cint
proc X509_get_subject_name*(x: ptr X509): ptr X509_NAME
proc X509_get_issuer_name*(x: ptr X509): ptr X509_NAME
proc X509_NAME_entry_count*(n: ptr X509_NAME): cint
proc X509_NAME_get_entry*(n: ptr X509_NAME, i: cint): ptr X509_NAME_ENTRY
proc X509_NAME_ENTRY_get_object*(e: ptr X509_NAME_ENTRY): ptr ASN1_OBJECT
proc X509_NAME_ENTRY_get_data*(e: ptr X509_NAME_ENTRY): ptr ASN1_STRING
proc OBJ_obj2nid*(o: ptr ASN1_OBJECT): cint
proc OBJ_nid2sn*(nid: cint): cstring
proc ASN1_STRING_to_UTF8*(buf: ptr ptr byte, s: ptr ASN1_STRING): cint
proc ASN1_TIME_set*(s: ptr ASN1_STRING, t: clong): ptr ASN1_STRING
proc ASN1_TIME_diff*(days, secs: ptr cint, a, b: ptr ASN1_STRING): cint
proc ASN1_STRING_free*(s: ptr ASN1_STRING)
proc OPENSSL_sk_num*(s: ptr StackX509): cint
proc OPENSSL_sk_value*(s: ptr StackX509, i: cint): ptr X509
{.pop.}

{.push cdecl, importc, dynlib: libSsl.}
proc TLS_server_method*(): ptr SSL_METHOD
proc TLS_client_method*(): ptr SSL_METHOD
proc SSL_CTX_new*(m: ptr SSL_METHOD): ptr SSL_CTX
proc SSL_CTX_free*(c: ptr SSL_CTX)
proc SSL_CTX_ctrl*(c: ptr SSL_CTX, cmd: cint, larg: clong, parg: pointer): clong
proc SSL_CTX_set_options*(c: ptr SSL_CTX, o: uint64): uint64
proc SSL_CTX_set_num_tickets*(c: ptr SSL_CTX, n: csize_t): cint
proc SSL_CTX_set_verify*(c: ptr SSL_CTX, mode: cint, cb: VerifyCb)
proc SSL_CTX_set_default_verify_paths*(c: ptr SSL_CTX): cint
proc SSL_CTX_load_verify_file*(c: ptr SSL_CTX, file: cstring): cint
proc SSL_CTX_use_certificate*(c: ptr SSL_CTX, x: ptr X509): cint
proc SSL_CTX_use_PrivateKey*(c: ptr SSL_CTX, k: ptr EVP_PKEY): cint
proc SSL_CTX_check_private_key*(c: ptr SSL_CTX): cint
proc SSL_new*(c: ptr SSL_CTX): ptr SSL
proc SSL_free*(s: ptr SSL)
proc SSL_ctrl*(s: ptr SSL, cmd: cint, larg: clong, parg: pointer): clong
proc SSL_set1_host*(s: ptr SSL, name: cstring): cint
proc SSL_set_bio*(s: ptr SSL, r, w: ptr BIO)
proc SSL_set_accept_state*(s: ptr SSL)
proc SSL_set_connect_state*(s: ptr SSL)
proc SSL_do_handshake*(s: ptr SSL): cint
proc SSL_read*(s: ptr SSL, buf: pointer, n: cint): cint
proc SSL_write*(s: ptr SSL, buf: pointer, n: cint): cint
proc SSL_shutdown*(s: ptr SSL): cint
proc SSL_get_error*(s: ptr SSL, ret: cint): cint
proc SSL_get1_peer_certificate*(s: ptr SSL): ptr X509
proc SSL_get_peer_cert_chain*(s: ptr SSL): ptr StackX509
proc SSL_get_version*(s: ptr SSL): cstring
{.pop.}

proc passwordCallback*(buf: ptr char, size, rw: cint, u: pointer): cint {.cdecl.} =
  ## `u` is a `ptr string`. Always installed: OpenSSL's default prompts on the
  ## terminal. A password that does not fit fails; upstream truncated it.
  let pw = cast[ptr string](u)
  if pw == nil or pw[].len == 0 or pw[].len > size: return -1
  copyMem(buf, addr pw[][0], pw[].len)
  cint(pw[].len)

proc readAll*(b: ptr BIO): string =
  ## Everything buffered in a memory BIO.
  result = newString(int(BIO_ctrl_pending(b)))
  if result.len > 0:
    let n = BIO_read(b, addr result[0], cint(result.len))
    result.setLen(max(n, 0))
