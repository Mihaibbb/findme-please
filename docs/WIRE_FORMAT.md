# Wire format v1

Status: sections 1 to 9 are frozen for M1–M3 and implemented. Sections 10 to 12 were added on 12 Dec 2026 for the crowd, places and announcement features (DECISIONS 37 to 42); section 13 describes the meeting point (DECISIONS 47); section 14 describes Drop Sync (DECISIONS 70 to 78). The announcement frame (`0x30`, section 2) is implemented; section 12 names what is not implemented yet. Any change needs a new entry in [DECISIONS.md](DECISIONS.md).

All integers are big-endian. Sizes are in bytes.

## 1. Mesh frame (Bluetooth)

The frame header keeps the Bitchat v1 `BinaryProtocol` layout so the lifted framing code works unchanged. No signature, recipient, route, compression or padding is ever used.

| Offset | Size | Field | Notes |
| --- | --- | --- | --- |
| 0 | 1 | `version` | Always `1`. Any other value: drop. |
| 1 | 1 | `type` | See section 2. Unknown type: drop, do not relay. |
| 2 | 1 | `ttl` | Set to `7` by the originator. Changed by relays. Not authenticated. |
| 3 | 8 | `sentAt` | Milliseconds since Unix epoch, taken when the frame is built. |
| 11 | 1 | `flags` | Always `0`. Non-zero: drop. |
| 12 | 2 | `payloadLength` | Length of `payload`. |
| 14 | 8 | `senderID` | Random session ID, regenerated on every process start. Not an identity. |
| 22 | n | `payload` | See section 2. |

Header size: 22. Maximum frame size for any type: **180** (enforced by a unit test). A frame larger than the link's write limit is dropped and logged; there is no fragmentation.

## 2. Frame types

| Type | Name | Payload | Frame size | Relayed |
| --- | --- | --- | --- | --- |
| `0x01` | `hello` | empty | 22 | Never. Link-local. Sent with `ttl = 0`. |
| `0x10` | `position` | `GroupTag` + sealed box | 82 | Yes |
| `0x11` | `profile` | `GroupTag` + sealed box | 78–102 | Yes |
| `0x12` | `ping` | `GroupTag` + sealed box | 75 | Yes |
| `0x14` | `meetingPoint` | `GroupTag` + sealed box (section 13) | 85–117 | Yes |
| `0x30` | `announcement` | one signed announcement part (section 11), no `GroupTag` | 104–180 | Yes, unless the same part was already seen (rule 4a) |
| `0x31` | `drop` | one signed drop (section 14), no `GroupTag` | 127–167 | Yes, unless the same drop was already seen (section 14) |
| `0x32` | `dropPass` | one DJ pass signed by the organizer (section 14), no `GroupTag` | 128–152 | Yes, unless the same pass was already seen (section 14) |
| `0x33` | `timeSync` | one clock exchange with a neighbour (section 14), no `GroupTag` | 56 | Never. Link-local. Sent with `ttl = 0`. |

Group payload layout (`0x10`–`0x12`, `0x14`):

| Offset | Size | Field |
| --- | --- | --- |
| 0 | 8 | `GroupTag` |
| 8 | 12 | ChaChaPoly nonce (random) |
| 20 | m | ciphertext, same length as the plaintext |
| 20 + m | 16 | Poly1305 tag |

The sealed box is exactly `ChaChaPoly.SealedBox.combined` from CryptoKit.

`hello` is sent once on every new link, in each direction, as soon as the link can carry data. It tells the neighbour this phone's session `senderID`. The number of distinct neighbour session IDs is the "degree" used by the relay rule. Right after `hello`, the phone sends a fresh `position` and a `profile` on that link. A phone in no group sends nothing else, so it repeats `hello` on every open link every 30 s; a repeated `hello` with an unchanged session only tells the neighbour the phone is still there (it counts in the "phones around" estimate, which forgets a session after 60 s).

### Announcement frames (`0x30`)

The payload is exactly one signed part as laid out in section 11 (82 to 158 bytes), so the frame is 104 to 180 bytes. There is no `GroupTag` and nothing is encrypted: anyone may read an announcement, and only the organizer can sign one.

- **Relay.** Every phone relays an announcement frame like any other accepted frame (rules 1 to 4, then the relay rule), whether or not it can verify it: a phone configured without the organizer key, or with another one, still carries it.
- **Rule 4a, content duplicates.** Besides the frame key of rule 4, an announcement frame has a content key: the first 12 bytes of `SHA-256(payload)`, whatever the sender and `sentAt`. A frame whose content key is still held as seen, from a frame received or sent by this phone, is a duplicate: it is neither delivered nor relayed. A content key is held:
  - from the moment a new part is heard, for 300 s;
  - once the part verifies against the organizer key (section 11), until the part expires (`issuedAt + validMinutes × 60`), so a part that is still valid is never taken in again, however often neighbours send it;
  - each time this phone sends the part, until the part expires (at least 300 s from the send).

  A held entry is never shortened. A part that does not verify (forged bytes, or a phone without the organizer key) is held only 300 s, so forged bytes cannot pin memory; on such a phone a neighbour's copy heard more than 300 s later is taken in and relayed again. At most 512 content keys are held; past that the one that expires first is dropped. An expiry more than 1440 minutes plus 120 s ahead of the clock (the clock went back) counts as expired. So a part sent again in a fresh frame never floods the mesh a second time. The key covers the whole signed part, so a forged frame that copies a real announcement ID cannot shadow the real part.
- **Accepting.** A phone configured with the organizer public key verifies the part (section 11) and keeps it; when the last part of an announcement arrives the announcement is shown, once. A part that does not verify is dropped (but was relayed). A part already held changes nothing and is not sent on.
- **Spreading.** Every phone that holds valid, complete announcements sends every part of each of them to a neighbour right after its `hello`, on that link only, and to all links every 120 s plus a random 0 to 20 s. Only the 8 newest announcements (by `issuedAt`) are sent again, and a round less than 60 s after the previous one is skipped. Each copy is a fresh frame (new `sentAt`, this phone's `senderID`, `ttl` 7) around the same signed bytes. An expired announcement is never sent again.
- **Sending.** The organizer's phone sends every part at once and again after 2 s and 6 s, each time in a fresh frame. A phone that fetches announcements from the backend (section 11) verifies them and sends each part it did not hold yet over Bluetooth at once, for the 8 newest announcements, so a phone with signal carries them to phones without.
- **Never a group packet.** An announcement frame is never published or bridged as an internet packet (section 7); it reaches the backend only through the backend's announcement route, uploaded by the organizer's phone. An internet packet that holds an announcement frame is rejected.

## 3. Keys

| Value | Derivation |
| --- | --- |
| Group key | 32 random bytes from `SymmetricKey(size: .bits256)`. Exists only in the QR invite and the Keychain. |
| Encryption key | `HKDF<SHA256>(inputKeyMaterial: groupKey, salt: empty, info: "friendfinder/v1/enc", outputByteCount: 32)` |
| `GroupTag` | `HKDF<SHA256>(inputKeyMaterial: groupKey, salt: empty, info: "friendfinder/v1/tag", outputByteCount: 8)` |

`info` strings are ASCII, without a terminator.

## 4. Authenticated data

The AEAD additional data is 30 bytes: the 22-byte frame header **with the `ttl` byte set to 0**, followed by the 8-byte `GroupTag`.

So `version`, `type`, `sentAt`, `flags`, `payloadLength`, `senderID` and the tag are all authenticated. Only `ttl` can change in transit.

## 5. Plaintexts

### Position (`0x10`), 24 bytes

| Offset | Size | Field | Notes |
| --- | --- | --- | --- |
| 0 | 1 | `version` | `1` |
| 1 | 8 | `memberID` | Random, generated when the member creates or joins the group. |
| 9 | 4 | `fixTime` | Seconds since Unix epoch of the GPS fix. `0` when there is no fix. |
| 13 | 4 | `latitude` | Signed. `round(degrees × 10^7)`. |
| 17 | 4 | `longitude` | Signed. `round(degrees × 10^7)`. |
| 21 | 1 | `accuracy` | Horizontal accuracy in metres, clamped to 0–254. `255` = unknown. |
| 22 | 1 | `battery` | Percent, 0–100. `255` = unknown. |
| 23 | 1 | `flags` | bit 0: sharing paused. bit 1: no fix yet. Other bits `0`. |

When bit 0 or bit 1 is set, `fixTime`, `latitude`, `longitude` are `0` and `accuracy` is `255`; the receiver shows no coordinate.

### Profile (`0x11`), 10–34 bytes

| Offset | Size | Field | Notes |
| --- | --- | --- | --- |
| 0 | 1 | `version` | `1` |
| 1 | 8 | `memberID` | |
| 9 | 1 | `nameLength` | 0–24 |
| 10 | n | `name` | UTF-8, truncated at a character boundary to at most 24 bytes. |

Sent on every new link and with every 20th position frame.

### Ping (`0x12`), 17 bytes

| Offset | Size | Field |
| --- | --- | --- |
| 0 | 1 | `version` = `1` |
| 1 | 8 | `from` member ID |
| 9 | 8 | `to` member ID |

A member who is not `to` ignores the ping after decrypting it. `to` also ignores a ping whose `sentAt` is more than 30 s before it arrives: a ping held by a server or a relay and delivered late is no longer a call.

## 6. Acceptance rules

Mesh level, for every frame heard over Bluetooth (group member or not):

1. Decodes, `version == 1`, `flags == 0`, known type, size ≤ 180.
2. `senderID` is not this phone's own session ID.
3. `|sentAt − now| ≤ 120 s`.
4. Not a duplicate. The dedup key is the Bitchat one: `senderID`, `sentAt`, `type` and the first 4 bytes of `SHA-256(payload)`.
4a. For `announcement` frames only: the signed part is not held as seen from another frame (section 2, content key; held until the part expires once it verified, 300 s otherwise).

Group level, after the frame decrypts with this phone's group key (Bluetooth or internet):

5. `sentAt ≤ now + 120 s`.
6. `sentAt` is strictly greater than the last accepted `sentAt` for the same `(memberID, type)`.
7. From the internet only: `sentAt ≥ now − 600 s`.

A frame that fails to decrypt belongs to another group or is forged. It is still relayed and bridged (rules 1–4), never shown. An `announcement` frame has no group: it passes rules 1 to 4a, is relayed, and is shown only when its part verifies against the organizer key (section 11).

## 7. Internet packet

The opaque `packet` given to `InternetTransport.publish(_:group:)`:

| Offset | Size | Field | Notes |
| --- | --- | --- | --- |
| 0 | 1 | `flags` | bit 0: uploaded by a bridge (not by the originator). Informative, not authenticated. |
| 1 | n | frame | The mesh frame from section 1, with the `ttl` byte set to `0`. |

`group` is the `GroupTag` found in the frame payload. `hello` and `announcement` frames are never published.

## 8. Invite (QR text)

`ffk1:` followed by unpadded base64url of:

| Offset | Size | Field |
| --- | --- | --- |
| 0 | 1 | `version` = `1` |
| 1 | 32 | group key |
| 33 | 1 | `nameLength`, 0–24 |
| 34 | n | inviter name, UTF-8 |

## 9. Test vectors (encoding only)

Position, member `0102030405060708`, fix `2026-12-12T12:00:00Z` (`1797076800`), 44.4267674° N, 26.1025384° E, accuracy 12 m, battery 87 %, flags 0:

```
0101020304050607086b1d37401a7afc9a0f8eee680c5700
```

Position, same member and time, −33.8567844°, −151.2152967°, accuracy unknown, battery unknown:

```
0101020304050607086b1d3740ebd1dd5ca5de6079ffff00
```

Profile, same member, name `Ioana`:

```
01010203040506070805496f616e61
```

Ping from `0102030405060708` to `1112131415161718`:

```
0101020304050607081112131415161718
```

Frame header, type `position`, `ttl` 7, `sentAt` `1797076800123`, payload length 60, sender `a1a2a3a4a5a6a7a8`:

```
011007000001a26a1fd27b00003ca1a2a3a4a5a6a7a8
```

The AAD for that frame with tag `T` (8 bytes) is the same header with byte 2 set to `00`, followed by `T`.

Key derivation (section 3) for group key `000102…1f` (the bytes 0 to 31):

```
group key       000102030405060708090a0b0c0d0e0f101112131415161718191a1b1c1d1e1f
GroupTag        607bc2a093c83ad6
encryption key  8c84e8a805268c9df2ea8e49bb2f1b3e2e5f542a1498009d29b5363ccce340b9
```

Sealed box for the first position vector above, with that encryption key, the fixed nonce `000000000000000000000000` (real frames always use a random nonce) and the 30-byte AAD of the frame header above with that tag:

```
AAD     011000000001a26a1fd27b00003ca1a2a3a4a5a6a7a8607bc2a093c83ad6
sealed  000000000000000000000000
        62d197aa2cd4331c6d6013f775ec1e1a32fa00ef0ff88b15
        adca72b3a1388608d1c8f538593d03dd
```

`sealed` is nonce ‖ ciphertext ‖ Poly1305 tag, 52 bytes; the full payload is the `GroupTag` followed by it (60 bytes).

## 10. Crowd grid and reports

The grid is defined on the phone. To the backend a cell is an opaque string.

| Value | Definition |
| --- | --- |
| Cell size | 50 m |
| `dLat` | `50 / 111320` degrees |
| `row` | `floor(latitude / dLat)` |
| Row centre latitude | `(row + 0.5) × dLat` |
| `dLon` | `dLat / cos(row centre latitude)`, with the cosine clamped to at least 0.01 |
| `col` | `floor(longitude / dLon)` |
| Cell ID | `"<row>:<col>"`, decimal, either may be negative |

A crowd report is `{cell ID, token}`. The token is 16 random bytes as 32 lowercase hex characters, replaced every 10 minutes (plus or minus up to 60 s) and whenever crowd sharing is turned on. A phone reports once every 60 s, and at once when its cell changes but not more often than every 15 s. It reports only while crowd sharing is on, location is permitted, and the fix is at most 60 s old with an accuracy of 100 m or better.

A cell's level comes from its share of all phones counted in the fetched area: 25 % or more is `packed`, 12 % is `busy`, 5 % is `moderate`, below that `quiet`; a cell with fewer than 2 phones is never above `quiet`.

The backend routes are in `backend/README.md`.

## 11. Organizer credentials and announcements

### Credentials

The organizer holds a secret text, the organizer code. Two values are derived from it with HKDF-SHA256 (input key material: the UTF-8 bytes of the code; empty salt; 32 output bytes):

| Value | `info` | Use |
| --- | --- | --- |
| Signing seed | `friendfinder/v1/organizer/sign` | The Ed25519 private key seed. Its 32-byte public key, as 64 hex characters, is configuration in every app build and in the backend. |
| Backend token | `friendfinder/v1/organizer/backend` | 64 hex characters, sent in the `X-FF-Organizer` header of organizer-only backend requests. |

### Signed announcement part

An announcement is 1 to 4 parts. One part:

| Offset | Size | Field | Notes |
| --- | --- | --- | --- |
| 0 | 1 | `version` | `1` |
| 1 | 8 | `announcementID` | Random. The same in every part. |
| 9 | 4 | `issuedAt` | Seconds since the Unix epoch. |
| 13 | 2 | `validMinutes` | 1 to 1440. |
| 15 | 1 | `kind` | 0 information, 1 schedule change, 2 weather, 3 urgent. |
| 16 | 1 | `parts` | High nibble: part index, from 0. Low nibble: part count, 1 to 4. |
| 17 | 1 | `textLength` | 0 to 76. |
| 18 | n | `text` | This part's slice of the UTF-8 text. |
| 18 + n | 64 | `signature` | Ed25519 over the ASCII bytes of `friendfinder/v1/announcement` followed by bytes 0 to 18 + n − 1 of this part. |

A part is 82 to 158 bytes. The full text is the slices joined in index order: valid UTF-8, at most 304 bytes. The sender cuts between characters, so each slice is valid UTF-8 by itself. An announcement is valid from `issuedAt` (accepted up to 120 s in the future) until `issuedAt + validMinutes × 60`. All parts of one announcement carry the same ID, `issuedAt`, `validMinutes`, `kind` and part count; a part that disagrees with an accepted part of the same ID is rejected. A phone shows an announcement only when every part verifies against the organizer public key in its configuration.

The signature covers the part, not the mesh frame around it. Any phone that holds a valid announcement can therefore send it again in a fresh frame, which is how an announcement reaches phones that arrive later.

## 12. Not implemented yet

The announcement frame and announcements over the internet are implemented (section 2). Instead of deduplicating by announcement ID and part index, as first planned, the mesh deduplicates by a hash of the whole signed part (rule 4a): an ID and index are not signed by themselves at mesh level, so a forged part carrying a real ID could otherwise block the real one.

| Item | Intended design |
| --- | --- |
| Crowd reports over Bluetooth | Not designed. Without it, a place with no signal is not counted. See LATER.md. |
| Meeting point in the engine and the app | The packet, its codec and the state machine exist (section 13), but the engine does not send, receive or store it yet, and the app does not show it. The frame type `0x14` is not yet accepted by the mesh. |

## 13. Meeting point

One point per group, set by any member, seen by all, over Bluetooth and the internet. There is no server-side concept: the point travels only as a sealed group payload (frame type `0x14`, layout of section 2), exactly like a position, and no coordinate of it is ever sent in the clear. `0x13` is reserved for the precision finding packet.

### Meeting point (`0x14`), 27–59 bytes

| Offset | Size | Field | Notes |
| --- | --- | --- | --- |
| 0 | 1 | `version` | `1` |
| 1 | 8 | `setBy` | Member ID of the member who set the point. The frame's `senderID` is a random session ID, not a member ID, so it cannot be compared with this field. A member who sends the record again keeps the original setter here. |
| 9 | 8 | `setAt` | Milliseconds since Unix epoch, by the clock of the phone that set the point. |
| 17 | 1 | `flags` | bit 0: cleared (tombstone). Other bits `0`; a packet with another bit set is rejected. |
| 18 | 4 | `latitude` | Signed. `round(degrees × 10^7)`. |
| 22 | 4 | `longitude` | Signed. `round(degrees × 10^7)`. |
| 26 | 1 | `labelLength` | 0–32, equal to the number of bytes that follow. |
| 27 | n | `label` | UTF-8, truncated at a character (grapheme) boundary to at most 32 bytes. |

The fixed part is 27 bytes, so the largest plaintext is 59 bytes, inside the 122 bytes that a 180-byte frame leaves (180 − 22 header − 8 `GroupTag` − 12 nonce − 16 tag). A cleared packet has latitude, longitude and `labelLength` all `0`.

The label has control characters, line and paragraph separators and bidirectional overrides removed and white space trimmed at both ends, before truncation on the sender and after decoding on the receiver. An empty label means "no label".

A receiver rejects a packet with a wrong version, a length outside 27–59, a `labelLength` above 32 or different from the bytes that follow, a label that is not valid UTF-8, a latitude outside ±90° or a longitude outside ±180°, an unknown flag bit, or a cleared packet with a non-zero coordinate or label.

### Rules

- **Ordering, last writer wins.** The record held by a phone is the greatest by `(setAt, setBy)`, `setAt` first, then `setBy` compared byte by byte from the first. Equal `(setBy, setAt)` is the same record: nothing changes. A phone that sets or clears the point uses `setAt = max(now, held setAt + 1 ms)`, so its action beats everything it has seen, even when its clock is slow.
- **Lifetime.** A record expires 6 hours after `setAt` and is dropped; an expired record is never accepted. A record whose `setAt` is more than 120 s ahead of the receiver's clock (the same limit as rule 5 of section 6) is rejected. A phone that holds a record that has since become more than 120 s ahead of its clock (restored from storage, or the clock was set back) drops it, so that it cannot make newer records look stale.
- **Tombstone.** Clearing is a record with the cleared flag and a newer `setAt`. A phone keeps the tombstone, and sends it again like a point, until it expires, so a late copy of the point cannot come back. It outlives every copy it covers, which have an older `setAt`. The phone shows no point while the held record is a tombstone.
- **Any member may send a record again.** The group key is symmetric, so all members are trusted equally (DECISIONS, known limits). The receiver does not require the frame's sender to be `setBy`. A phone sends the held record again so that members who joined or were out of range get it.
- **Sending.** A local set or clear is sent at once and twice more, 1.5 s apart, each copy a fresh frame, over Bluetooth and the internet, like a ping; the receivers see the copies as duplicates. The held record is sent again 60 s, give or take 20 % (random, per phone), after this phone last sent **or received** that same record, so a group in range sends about one copy a minute, not one per phone. When a new member or a new link appears, the held record is sent once more after 1 to 3 s, at most once every 10 s. Receiving the held record (the same one again, or a newer one) before that send happens cancels it: the phone that sent already covered the newcomer, so a crowd in range sends one copy for a new link, not one per phone.
- **Storage.** A phone may keep the held record (a point or a tombstone) with the rest of its group state, and must drop it with the group.

### Test vectors

Point set by `0102030405060708` at `1797076800123` ms (`2026-12-12T12:00:00.123Z`), 44.4267674° N, 26.1025384° E, label `Aici`:

```
010102030405060708000001a26a1fd27b001a7afc9a0f8eee680441696369
```

The same member clearing it one millisecond later:

```
01 0102030405060708 000001a26a1fd27c 01 00000000 00000000 00
```

## 14. Drop Sync

At a moment chosen by the organizer or by a DJ the organizer allowed, every phone lights up together: full-screen colour, torch, a vibration (DECISIONS 70 to 78). Three frame types, none with a `GroupTag`, none encrypted, none ever published or bridged to the internet: anyone may read a drop, and only the organizer or a DJ holding a pass can sign one. A phone of an older build drops these types as unknown and does not relay them. The type numbers collide with nothing: `0x13` is reserved for precision finding, `0x14` is the meeting point (section 13), `0x15` and `0x20` are taken on other branches, `0x30` is the announcement.

| Type | Name | Payload | Frame size | Relayed |
| --- | --- | --- | --- | --- |
| `0x31` | `drop` | one signed drop | 127–167 | Yes, unless the same drop was already seen (content key, as rule 4a) |
| `0x32` | `dropPass` | one DJ pass, signed by the organizer | 128–152 | Yes, unless the same pass was already seen (content key, as rule 4a) |
| `0x33` | `timeSync` | one clock request or reply | 56 | Never: sent with `ttl = 0`; a copy with another `ttl` is neither relayed nor used |

`0x31` and `0x32` are relayed like any accepted frame (rules 1 to 4), whether or not the relaying phone can verify them, with the TTL headroom Bitchat gives urgent posts. Both have a content key as in rule 4a (DECISIONS 72): the frame kind (drop or pass) and the first 12 bytes of SHA-256(payload), whoever sent the frame and whenever. A drop or pass not seen before counts as seen for 300 s; once its signature has verified, the phone holds the key until the drop **ends** (`fireAt` + duration), or until the pass's `validUntil`. A copy sent again in a fresh frame inside that time is neither delivered nor relayed, so the copies every 0.5 s and the re-sends to each new neighbour never flood the mesh again. A forged variant of a real drop has another payload, so another key, and cannot shadow it. The key is held even when the drop is refused later (too close to another, no room): the bytes are genuine.

### Drop (`0x31`), 105–145 bytes

| Offset | Size | Field | Notes |
| --- | --- | --- | --- |
| 0 | 1 | `version` | `1` |
| 1 | 8 | `dropID` | Random. |
| 9 | 8 | `sentAt` | Milliseconds since Unix epoch, in mesh time (the signing phone's wall clock plus its clock offset). |
| 17 | 8 | `fireAt` | Milliseconds since Unix epoch, in mesh time: when to light up. |
| 25 | 2 | `durationMillis` | 1000–30000. |
| 27 | 3 | `red`, `green`, `blue` | sRGB. |
| 30 | 1 | `effect` | 0 solid colour, 1 slow fade. Nothing else: there is no blink. |
| 31 | 1 | `signer` | 0 organizer key, 1 DJ key from a pass. |
| 32 | 8 | `keyID` | Signer 1: the first 8 bytes of the DJ public key. Signer 0: zero. |
| 40 | 1 | `messageLength` | 0–40. |
| 41 | n | `message` | UTF-8. Control characters, separators and bidirectional marks are removed and white space trimmed on both sides. |
| 41 + n | 64 | `signature` | Ed25519 over the ASCII bytes of `friendfinder/v1/drop` followed by bytes 0 to 41 + n − 1. |

### DJ pass (`0x32`), 106–130 bytes

| Offset | Size | Field | Notes |
| --- | --- | --- | --- |
| 0 | 1 | `version` | `1` |
| 1 | 32 | `djPublicKey` | Ed25519. |
| 33 | 4 | `validFrom` | Seconds since Unix epoch. |
| 37 | 4 | `validUntil` | Seconds since Unix epoch; more than `validFrom`, at most 6 h after it (the app offers 1, 2, 4 and 6 h; default 2 h, one set). |
| 41 | 1 | `nameLength` | 0–24. |
| 42 | n | `artistName` | UTF-8, cleaned like the drop message. |
| 42 + n | 64 | `signature` | Ed25519 with the organizer key over the ASCII bytes of `friendfinder/v1/drop-pass` followed by bytes 0 to 42 + n − 1. |

The organizer's phone makes the DJ key pair and the pass, and gives the DJ the **DJ code**: `ffdj1:` followed by unpadded base64url of the 32-byte DJ private key seed and the signed pass. It is shown as a QR code. Whoever holds it can send drops until the pass expires, so it is kept in the Keychain, shown with its expiry and not copied to the clipboard. There is no revocation list: to withdraw access the organizer issues no new pass and the old one dies at `validUntil` (DECISIONS 74).

### Rules

- **Accepting a pass.** It verifies against the configured organizer key and `validUntil` has not passed. A phone keeps at most 32 passes.
- **Accepting a drop.** In this order: not already held; not late (received more than **1 s** after `fireAt`: skipped, so no phone lights up after the moment); `fireAt` at most 3600 s + 120 s ahead (a drop signed with a pass: 600 s + 120 s) and `sentAt` at most 120 s ahead; the signature verifies (signer 0 with the organizer key; signer 1 with the key of a held pass whose `keyID` matches and whose validity, from `validFrom` − 120 s to `validUntil`, covers `fireAt`); at least **3 s** between its interval `[fireAt, fireAt + duration]` and that of every drop held; at most 16 drops held, where an organizer drop is never refused as too close or full because of pass-signed drops (it replaces the ones it is too close to and, when full, evicts the pass-signed drop farthest in the future), and pass-signed drops are at most 4 per pass and 12 in all (DECISIONS 77). A signer-1 drop whose pass is not held yet waits for it (at most 16 waiting) until it would be late.
- **Sending.** The sender requires `fireAt` 2 s to 3600 s ahead (600 s when signing with a pass) and applies the same rules to itself. It sends the drop at once and again after 0.5 s and 1.5 s, each copy a fresh frame; a DJ sends its pass before each copy of the drop. Every phone that holds a drop whose `fireAt` has not passed sends it, after its pass, to each new neighbour right after `hello`, on that link only, so phones that arrive later still get scheduled drops; it also sends every verified pass still valid, drop or no drop, since the mesh relays a pass only once (DECISIONS 76). Each drop or pass goes to a link at most once, never to the link that delivered it, at most 24 per link.
- **Lighting up.** At `fireAt` by its own clock, a phone with the app in the foreground shows the colour full screen at full brightness for `durationMillis`, with a small "×" to dismiss it, and vibrates once; a phone that accepted the drop after `fireAt` (within the 1 s grace) lights up for what is left. A slow fade goes in and out over at most 1.5 s each (a third of a shorter drop), computed from the wall clock. The torch comes on only if the person switched on "Și lanterna" (off by default). With the app in the background nothing happens. Afterwards brightness, idle timer and torch are as they were. A phone takes part when the build has an organizer public key and the person has not switched "Particip la Drop Sync" off (DECISIONS 75).
- **No strobe.** The light changes at most twice per drop (on, off), a drop lasts at least 1 s and two drops are at least 3 s apart, so it changes at most once per second, whatever is signed (`DropRules.maximumChangesPerSecond`, tested). The `effect` byte has two values; any other is refused.
- **Clock.** Every time on the wire (`sentAt`, `fireAt`, pass validity) is **mesh time**: the phone's wall clock plus its clock offset (below). A phone converts to its own clock only to arm its timers.

### Clock correction (`0x33`), 34 bytes

A simplified NTP with no server and no leader. Times are microseconds of mesh time since the Unix epoch, signed.

| Offset | Size | Field | Notes |
| --- | --- | --- | --- |
| 0 | 1 | `version` | `1` |
| 1 | 1 | `kind` | 0 request, 1 reply. |
| 2 | 8 | `requestID` | Random, chosen by the asking phone; copied into the reply. |
| 10 | 8 | `t1` | When the request was sent (asking phone); copied into the reply. |
| 18 | 8 | `t2` | When the request arrived (answering phone). `0` in a request. |
| 26 | 8 | `t3` | When the reply was sent (answering phone). `0` in a request. |

- **When rounds run** (DECISIONS 73). A phone asks its neighbours for the time only while it takes part and the engine runs, and only while **a drop is held that has not ended**, or within **10 minutes** (`DropRules.clockSyncWindow`) of the last *organizer activity*: a drop or a pass that verified, sent or received, or a DJ code entered or a pass made on this phone. Outside that, a phone sends no request and starts no timer; it still answers requests of others (at most 30 replies a second). A phone that never hears of Drop Sync never runs a round.
- **Rounds.** The first round starts 0.3 to 1 s after a drop arrives, or 1 to 3 s after other activity; the next ones every 4 s plus 0 to 2 s while a drop is pending, every 20 s plus 0 to 5 s otherwise. A round sends a request to all links, another 0.4 s later, and ends 1.5 s after it started. Replies to a request of an earlier round are ignored. From 1 s before the `fireAt` of a held drop until it ends, a phone sends no request and applies no correction (the round in progress is discarded): sync never competes with a drop on the radio and never moves a drop that is about to fire.
- **Answering.** A phone answers every request (ttl 0) on the link it came over, with `t2` = when it heard the request and `t3` = now, both in its mesh time; at most 30 replies a second.
- **Measuring.** With `t4` = when the reply arrived: round-trip delay `(t4 − t1) − (t3 − t2)`, neighbour offset `((t2 − t1) + (t3 − t4)) / 2`. A sample with a delay over 250 ms is dropped; per neighbour, the one with the smallest delay in the round is kept.
- **Correcting.** One sample per link per round (the smallest delay), so a neighbour cannot vote twice. With three or more samples, those farther than 0.4 s from the median of the samples are ignored as outliers. Nothing is applied from fewer than two samples, unless the phone has only one neighbour in all (the mesh's neighbour count, not only those that answered). The phone then adds the median of {0, the remaining offsets} to its own offset, at most **0.5 s per round**, and keeps the offset within **±2 s**. Every phone moves towards its neighbours, so the mesh converges to one time. One lying neighbour cannot move a phone that has others; liars that are as many as the honest neighbours (two against one) win the median. A phone whose clock is set wrong by hand by more than 2 s is not fully corrected (DECISIONS 78).
- **Precision.** Without correction two phones disagree by their clock error, 1 to 2 s in the worst case. With rounds running for a few rounds the expectation is **tens of milliseconds** between phones one or two hops apart, plus the jitter of the Bluetooth connection interval (15 to 30 ms per direction, which the symmetric formula cannot see) and per-hop relay delays that the drop does not depend on: the drop carries an absolute `fireAt`, so relaying only has to arrive before it. The first drop of a night, with no rounds before it, is corrected by at most the rounds that fit in its lead (a 4 s lead fits about two). Not measured on devices (docs/DROP_SYNC.md).
- **What an attacker in range can do** (DECISIONS 78). The frames are unsigned. An attacker in Bluetooth range who controls at least as many of a phone's direct links as there are honest ones can shift that phone's drop moment by at most 2 s (0.5 s per round, 2 s in all). It cannot light the phone, since every drop is signed, and it cannot suppress a drop, since the drop travels in other frames that do not depend on the clock rounds and the app's lead for a live drop is 4 s, more than the shift. This is a show effect, not a security boundary. An attacker can answer or ask without end: replies are limited to 30 a second and a phone ignores replies to requests it did not make.
