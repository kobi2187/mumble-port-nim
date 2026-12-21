pack(payload: seq[byte]): seq[byte] =
    result = newSeq[byte](6 + payload.len)
    result[0] = byte(0xFF)
    result[1] = byte(0xFF)
    result[2] = byte(payload.len shr 24)
    result[3] = byte(payload.len shr 16)
    result[4] = byte(payload.len shr 8)
    result[5] = byte(payload.len)
    for i in 0 ..< payload.len:
        result[6 + i] = payload[i]

when isMainModule:
    var b = pack(@[byte 0x01, 0x02, 0x03, 0x04])
    echo "b: $b"
    echo "b.toHexLower(): $b.toHexLower()"