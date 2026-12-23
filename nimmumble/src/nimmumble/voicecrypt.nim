## Encryption of UDP packets for one client-server pair (upstream keeps this in
## its example server, `User::encrypt`/`User::decrypt`).
##
## A packet is: low byte of the sender's counter, 3 tag bytes, OCB2 ciphertext.
## The receiver rebuilds the full counter from that byte, which tolerates loss
## and reordering, and refuses every counter it has already accepted.
##
## The protocol's 3-byte tag means a forged packet passes once in about 16
## million tries. That is acceptable for voice only: do not act on UDP content
## beyond playing audio and answering pings.

import std/[monotimes, options, times]
import ./[cryptocb2, message]

const
  maxVoicePacket* = 1024 ## encrypted
  overhead = 4
  window = 30 ## how many packets late one may arrive
  resyncAfter = initDuration(seconds = 5) ## of silence, and between requests

type
  Nonce = array[16, byte] # little-endian counter

  VoiceCrypt* = object
    cipher: CryptOCB2
    sendNonce, recvNonce: Nonce
    seen: uint32 ## bit i: counter `recvNonce - i` was accepted
    good*, late*, lost*: uint32 ## received packets, as reported in `PingMsg`
    lastGood, lastAsked: MonoTime

func `$`*(v: VoiceCrypt): string =
  ## Never the key.
  "VoiceCrypt(good: " & $v.good & ", late: " & $v.late & ", lost: " & $v.lost & ")"

func isReady*(v: VoiceCrypt): bool = v.cipher.valid

func add(n: var Nonce, delta: int) =
  var carry = delta
  for b in n.mitems:
    if carry == 0: return
    let sum = int(b) + carry
    b = uint8(sum and 0xFF)
    carry = sum shr 8 # arithmetic shift: borrows are -1

proc setRecvNonce(v: var VoiceCrypt, nonce: openArray[byte]) =
  copyMem(addr v.recvNonce[0], unsafeAddr nonce[0], 16)
  v.seen = uint32.high # nothing from before this point, so no replays
  v.lastGood = getMonoTime() # give voice time to arrive before asking again

proc initVoiceCrypt*(): VoiceCrypt =
  ## Server side: fresh random key and nonces. Send `setupMsg` to the client.
  ## Raises if the system has no randomness.
  let key = result.cipher.genKey()
  if not result.cipher.setKey(key): raise newException(Ocb2Error, "bad key")
  let send = result.cipher.genNonce()
  copyMem(addr result.sendNonce[0], unsafeAddr send[0], 16)
  result.setRecvNonce(result.cipher.genNonce())
  discard result.cipher.setNonce(result.sendNonce) # makes `valid` true

func setupMsg*(v: VoiceCrypt): CryptSetupMsg =
  ## Server side.
  CryptSetupMsg(key: some(v.cipher.key), clientNonce: some(@(v.recvNonce)),
                serverNonce: some(@(v.sendNonce)))

func resyncMsg*(v: VoiceCrypt): CryptSetupMsg =
  ## Server side: the answer to an empty CryptSetup, sent by a client that can
  ## no longer decrypt.
  CryptSetupMsg(serverNonce: some(@(v.sendNonce)))

proc apply*(v: var VoiceCrypt, m: CryptSetupMsg): bool =
  ## Client side: take over the server's key and nonces, or after a resync
  ## request just its nonce. False, changing nothing, if they are malformed.
  if m.serverNonce.isNone or m.serverNonce.get.len != 16: return false
  if m.key.isNone and m.clientNonce.isNone:
    if not v.isReady: return false
    v.setRecvNonce(m.serverNonce.get)
    return true
  if m.key.isNone or m.clientNonce.isNone or m.clientNonce.get.len != 16: return false
  var fresh: VoiceCrypt
  if not fresh.cipher.setKey(m.key.get) or not fresh.cipher.setNonce(m.clientNonce.get):
    return false
  copyMem(addr fresh.sendNonce[0], unsafeAddr m.clientNonce.get[0], 16)
  fresh.setRecvNonce(m.serverNonce.get)
  v = fresh
  true

proc applyClientNonce*(v: var VoiceCrypt, m: CryptSetupMsg): bool =
  ## Server side: a client reports its own send nonce.
  if not v.isReady or m.clientNonce.isNone or m.clientNonce.get.len != 16: return false
  v.setRecvNonce(m.clientNonce.get)
  true

proc encrypt*(v: var VoiceCrypt, packet: openArray[byte]): seq[byte] =
  ## Empty when there is no key yet or `packet` is too long.
  if not v.isReady or packet.len > maxVoicePacket - overhead: return
  v.sendNonce.add 1 # never reuse a nonce
  discard v.cipher.setNonce(v.sendNonce)
  let (ciphertext, tag) = v.cipher.encrypt(packet, tagLen = 3)
  result = newSeqOfCap[byte](ciphertext.len + overhead)
  result.add v.sendNonce[0]
  result.add tag
  result.add ciphertext

proc decrypt*(v: var VoiceCrypt, packet: openArray[byte], plain: var seq[byte]): bool =
  ## False for forged, repeated or far too late packets; `v` and `plain` are
  ## then unchanged.
  if not v.isReady or packet.len < overhead or packet.len > maxVoicePacket: return false
  let ahead = int(cast[int8](packet[0] - v.recvNonce[0]))
  if ahead == 0 or ahead <= -window: return false
  if ahead < 0 and (v.seen and (1'u32 shl -ahead)) != 0: return false
  var nonce = v.recvNonce
  nonce.add ahead
  discard v.cipher.setNonce(nonce)
  try:
    plain = v.cipher.decrypt(packet.toOpenArray(overhead, packet.high),
                             packet.toOpenArray(1, 3))
  except Ocb2Error: return false
  if ahead > 0:
    v.recvNonce = nonce
    v.seen = (if ahead < 32: v.seen shl ahead else: 0'u32) or 1
    v.lost += uint32(ahead - 1)
  else:
    v.seen = v.seen or (1'u32 shl -ahead)
    inc v.late
    if v.lost > 0: dec v.lost # it was counted when the later one arrived
  inc v.good
  v.lastGood = getMonoTime()
  true

proc resyncDue*(v: var VoiceCrypt, now = getMonoTime()): bool =
  ## Client side: true when nothing has decrypted for 5 s, at most once per
  ## 5 s; then send an empty `CryptSetupMsg` and `apply` the answer. Packets
  ## that fail to decrypt are what usually precede this, but they never cause
  ## more than one small request per 5 s, whoever sends them.
  if not v.isReady or now - v.lastGood < resyncAfter or now - v.lastAsked < resyncAfter:
    return false
  v.lastAsked = now
  true
