## Asymmetric keys (port of `mumble::Key`) over OpenSSL 3.
##
## `Key` is a reference-counted handle: copies share the key, which is never
## modified. An empty `Key` (default, or failed parse) has `isValid` false.

import ./openssl3

type Key* = object
  p: ptr EVP_PKEY
  private: bool

proc `=destroy`(k: Key) =
  if k.p != nil: EVP_PKEY_free(k.p)
proc `=copy`(a: var Key, b: Key) =
  if a.p == b.p: return
  `=destroy`(a)
  a.p = b.p
  a.private = b.private
  if b.p != nil: discard EVP_PKEY_up_ref(b.p)
proc `=dup`(k: Key): Key {.nodestroy.} =
  if k.p != nil: discard EVP_PKEY_up_ref(k.p)
  Key(p: k.p, private: k.private)

func isValid*(k: Key): bool = k.p != nil
func isPrivate*(k: Key): bool = k.private
func handle*(k: Key): ptr EVP_PKEY = k.p
  ## Borrowed OpenSSL handle; valid while `k` lives.

func fromHandle*(p: ptr EVP_PKEY, private: bool): Key = Key(p: p, private: private)
  ## Takes ownership of one reference.

proc parse(pem, password: string, private: bool): Key =
  if pem.len == 0 or pem.len > int(cint.high): return
  let bio = BIO_new_mem_buf(unsafeAddr pem[0], cint(pem.len))
  if bio == nil: return
  let pw = unsafeAddr password
  result.p =
    if private: PEM_read_bio_PrivateKey(bio, nil, passwordCallback, pw)
    else: PEM_read_bio_PUBKEY(bio, nil, passwordCallback, pw)
  result.private = private and result.p != nil
  discard BIO_free(bio)
  ERR_clear_error()

proc parsePrivateKey*(pem: string, password = ""): Key = parse(pem, password, true)
proc parsePublicKey*(pem: string): Key = parse(pem, "", false)

proc pem*(k: Key): string =
  ## PEM text. A private key is written UNENCRYPTED: protect the result.
  if not k.isValid: return
  let bio = BIO_new(if k.private: BIO_s_secmem() else: BIO_s_mem())
  if bio == nil: return
  let ok =
    if k.private: PEM_write_bio_PrivateKey(bio, k.p, nil, nil, 0, nil, nil)
    else: PEM_write_bio_PUBKEY(bio, k.p)
  if ok > 0: result = readAll(bio)
  discard BIO_free(bio)

proc `==`*(a, b: Key): bool =
  ## Same public key (as upstream, a private key equals its public half).
  if a.p == nil or b.p == nil: return a.p == b.p
  result = EVP_PKEY_eq(a.p, b.p) == 1
  ERR_clear_error()

func `$`*(k: Key): string =
  ## Never the key itself.
  if not k.isValid: "Key(empty)" elif k.private: "Key(private)" else: "Key(public)"
