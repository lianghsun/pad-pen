# SlidePen wire protocol

The tablet is the TCP client; the Mac app listens on two ports.

| Transport | Mac endpoint | How the tablet gets there | Encryption |
|---|---|---|---|
| USB   | `127.0.0.1:7788` | `adb reverse tcp:7788 tcp:7788` (the Mac app runs it every 3 s) | none (never leaves the cable) |
| Wi‑Fi | `*:7789`, Bonjour `_slidepen._tcp` | NSD discovery, falling back to the IPs in the pairing info | AES‑256‑GCM, per-session keys |

The tablet tries USB first, then Wi‑Fi if it is paired. Both sides ping every second; a link that is
silent for 4–5 s is dropped and the tablet reconnects.

## Frames

Every message is a frame: `type:u8 | length:u32 | payload`. All integers and floats are big-endian.
Coordinates are normalized to the Mac screen image: `x, y` in 0..1; `width` is a fraction of the image width.

### Tablet → Mac
| type | name  | payload |
|------|-------|---------|
| 1 | BEGIN | id:i32, color:i32 (ARGB), width:f32, x:f32, y:f32, p:f32 |
| 2 | POINT | id:i32, x:f32, y:f32, p:f32 |
| 3 | END   | id:i32 |
| 4 | ERASE | id:i32 (remove one stroke; also used for undo) |
| 5 | CLEAR | — |
| 6 | HOVER | x:f32, y:f32 (x < 0 → hide) |
| 7 | KEY   | code:i32 (0 = previous slide, 1 = next slide) |
| 8 | PING  | — (sent when idle for 1 s) |

### Mac → Tablet
| type | name  | payload |
|------|-------|---------|
| 21 | HELLO | — (first frame of every session) |
| 22 | PAIR  | pairing JSON (USB only, see below) |
| 23 | PING  | — (every second) |
| 5  | CLEAR | — |
| 24 | MODE  | u8: 0 = presenter (overlay), 1 = drawing tablet. Sent after HELLO and whenever it changes |
| 20 | FRAME | JPEG of the current screen, overlay excluded; at most one in flight |

## Drawing-tablet mode

In MODE 1 the Mac does not draw strokes itself. It turns BEGIN / POINT / END / HOVER into macOS tablet
events (tablet proximity plus mouse events with the tablet-point subtype and pressure), so the app under the
pen draws and keeps the ink. A BEGIN whose color is fully transparent (alpha 0) is the eraser end of the pen.
ERASE (the undo button) becomes ⌘Z, and CLEAR is ignored. The tablet keeps its own ink only until a screenshot
taken after the stroke arrives.

## Pairing

The Mac keeps a random 32-byte pairing key. The tablet receives it as JSON, either in a PAIR frame over
USB (automatic) or from the QR code in the Mac menu (`slidepen:` + JSON):

```json
{"v":1, "name":"My MacBook", "key":"<base64, 32 bytes>", "hosts":["192.168.1.20"], "port":7789}
```

"Reset pairing" in the Mac menu generates a new key; every tablet then has to pair again.

## Wi‑Fi handshake and records

1. Tablet → Mac: `"SPW1"` (4 bytes) | pairId (8 bytes, the first 8 bytes of SHA‑256(key)) | tabletSalt (16 bytes)
2. The Mac closes the connection if the pairId does not match its key. Otherwise Mac → Tablet: macSalt (16 bytes)
3. Both sides derive keys with HKDF‑SHA256(ikm = key, salt = tabletSalt ‖ macSalt):
   - info `"slidepen t2m"` for tablet → Mac
   - info `"slidepen m2t"` for Mac → tablet
4. Each frame is sent as a record: `len:u32 | nonce(12) | ciphertext | tag(16)`, using AES‑256‑GCM.
   The nonce is 4 zero bytes followed by a u64 counter. The counter starts at 0 in each direction, and the
   receiver rejects any other value, so records cannot be replayed or reordered.
