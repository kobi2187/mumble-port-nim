## Key and Cert, compared with what the `openssl` command reports.
import std/[assertions, os, times]
import nimmumble/[cert, key, types]
import ./certutil

requireOpenssl()
selfSigned("alice", "/CN=Bærtur/O=Mumble/OU=one/OU=two")
selfSigned("bob")
selfSigned("ca", "/CN=Test CA")
signedBy("leaf", "ca", "DNS:localhost")

let alice = parsePem(load"alice.crt")
let aliceKey = parsePrivateKey(load"alice.key")
let bob = parsePem(load"bob.crt")

block parsing:
  doAssert alice.isValid and aliceKey.isValid and aliceKey.isPrivate
  doAssert parsePem(alice.pem) == alice and parseDer(alice.der) == alice
  doAssert alice != bob and alice != Cert() and Cert() == Cert()
  discard sh("openssl x509 -in alice.crt -outform DER -out alice.der")
  doAssert asString(alice.der) == load"alice.der"
  doAssert parsePemChain(load"alice.crt" & load"bob.crt") == @[alice, bob]

block fingerprints:
  proc cli(alg: string): string =
    sh("openssl x509 -in alice.crt -noout -fingerprint -" & alg).split('=')[1].strip.replace(":", "")
  doAssert asString(alice.fingerprint).toHex == cli("sha256")
  doAssert asString(alice.userHash).toHex == cli("sha1")

block attributes:
  doAssert alice.subjectAttributes == @[("CN", "Bærtur"), ("O", "Mumble"),
                                        ("OU", "one"), ("OU", "two")]
  doAssert parsePem(load"leaf.crt").issuerAttributes == @[("CN", "Test CA")]

block validity: # in a zone far from UTC, where upstream would be off
  putEnv("TZ", "Asia/Tokyo")
  let text = sh("openssl x509 -in alice.crt -noout -enddate").split('=')[1].strip
  let want = parse(text.replace("  ", " ").replace(" GMT", ""), "MMM d HH:mm:ss yyyy", utc())
  doAssert alice.until == want.toTime
  doAssert alice.until - alice.since == initDuration(days = 30)

block issuing:
  let ca = parsePem(load"ca.crt")
  let leaf = parsePem(load"leaf.crt")
  doAssert ca.isAuthority and ca.isSelfIssued and not leaf.isSelfIssued
  doAssert ca.isIssuerOf(leaf) and not leaf.isIssuerOf(ca) and not leaf.isAuthority

block keys:
  doAssert parsePrivateKey(aliceKey.pem) == aliceKey
  let pub = alice.publicKey
  doAssert pub.isValid and not pub.isPrivate and pub == aliceKey
  doAssert parsePublicKey(pub.pem) == pub
  doAssert alice.matches(aliceKey) and not bob.matches(aliceKey)
  doAssert not alice.matches(pub) # public half is not enough
  doAssert "PRIVATE" notin $aliceKey

block encrypted_key: # must never prompt on the terminal
  discard sh("openssl pkcs8 -topk8 -in alice.key -out enc.key -passout pass:secret")
  doAssert parsePrivateKey(load"enc.key", "secret") == aliceKey
  doAssert not parsePrivateKey(load"enc.key", "wrong").isValid
  doAssert not parsePrivateKey(load"enc.key").isValid
  doAssert not parsePrivateKey(load"enc.key", 'x'.repeat(100_000)).isValid

block bad_input:
  for s in ["", "garbage", load"alice.crt"[0 .. 200]]:
    doAssert not parsePem(s).isValid and not parsePrivateKey(s).isValid
  let der = alice.der
  doAssert not parseDer(der & @[0'u8]).isValid # trailing data
  for n in countup(0, der.len - 1, 7): doAssert not parseDer(der[0 ..< n]).isValid
  let none = Cert()
  doAssert none.der.len == 0 and none.pem == "" and none.fingerprint.len == 0
  doAssert not none.publicKey.isValid and none.subjectAttributes.len == 0
  doAssert Key().pem == "" and not none.isSelfIssued

block copies_share_safely:
  var a = alice
  var list = @[a, a, bob]
  a = bob
  list[1] = list[2]
  a = a
  doAssert list[0] == alice and list[1] == bob and a == bob
  var k = aliceKey
  let k2 = k
  k = Key()
  doAssert k2 == aliceKey and not k.isValid
