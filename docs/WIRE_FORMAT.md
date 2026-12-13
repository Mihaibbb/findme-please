# Wire format v1

Status: sections 1 to 9 are frozen for M1–M3 and implemented. Sections 10 to 12 were added on 12 Dec 2026 for the crowd, places and announcement features (DECISIONS 37 to 42); section 13 describes the meeting point (DECISIONS 52 and 57), section 14 the seek notice (DECISIONS 58) and section 15 the precision finding packet (DECISIONS 59), section 16 joining a group by bringing two phones together (DECISIONS 62), section 17 the Bluetooth distance bands and the borrowed position (DECISIONS 65 and 66), section 18 the programme change line (DECISIONS 69 and 70), section 19 Drop Sync (DECISIONS 74 to 82) and section 20 the offer line (DECISIONS 112 and 113). The announcement frame (`0x30`, section 2) is implemented; section 12 names what is not implemented yet. Any change needs a new entry in [DECISIONS.md](DECISIONS.md).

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
| `0x13` | `precision` | `GroupTag` + sealed box (section 15) | 47–179 | Once: sent with `ttl` 2, so a relay sends it on with `ttl` 1 and nobody after that. Never on the internet. |
| `0x14` | `meetingPoint` | `GroupTag` + sealed box (section 13) | 85–117 | Yes |
| `0x15` | `seek` | `GroupTag` + sealed box (section 14) | 80 | Yes |
| `0x20` | `pairing` | one pairing packet (section 16), no `GroupTag`, not sealed with a group key | 58–157 | Never. Link-local. Sent with `ttl = 0`. |
| `0x30` | `announcement` | one signed announcement part (section 11), no `GroupTag` | 104–180 | Yes, unless the same part was already seen (rule 4a) |
| `0x31` | `drop` | one signed drop (section 19), no `GroupTag` | 127–167 | Yes, unless the same drop was already seen (section 19) |
| `0x32` | `dropPass` | one DJ pass signed by the organizer (section 19), no `GroupTag` | 128–152 | Yes, unless the same pass was already seen (section 19) |
| `0x33` | `timeSync` | one clock exchange with a neighbour (section 19), no `GroupTag` | 56 | Never. Link-local. Sent with `ttl = 0`. |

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
| Pairing in the engine and the app | The packet codec and the state machine exist (section 16), but the engine does not send, receive or route `0x20` frames yet and the app has no screens for it. |
| Meeting point between phones | The engine sends, receives, relays and stores it (section 13) and the app has its screens; it was tried only with the demo data and a simulated mesh, not between two real phones. |
| Precision finding on phones | The engine runs the exchange (section 15) and the app starts it by itself toward a friend within reach; tried only with a simulated radio. Nothing was tried with two UWB phones: the direction convention, the camera assistance and the range in real conditions are open. |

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

### Engine behaviour (frame type `0x14`)

- **Group acceptance.** A `0x14` frame that opens with the group key passes rule 5 of section 6 (`sentAt` at most 120 s ahead) and, from the internet, rule 7. **Rule 6 does not apply to it.** Rule 6 compares `sentAt` with the last frame of the same `(memberID, type)`, but the frame's sender is not `setBy` (any member sends the record again), and a resend of an old point carries a newer `sentAt` than a newer point sent by another member earlier: rule 6 would drop a record that the board must take. Nothing replaces it but the board's own ordering by `(setAt, setBy)` and its duplicate handling, which are idempotent, so a frame replayed within the 120 s window or the 600 s internet window changes nothing. A `0x14` frame does not count as "heard from" a member and does not touch the friend table.
- **Carriage.** Like a position: relayed by the mesh with `ttl` 7, published to the internet by the sender, uploaded by a bridge. A point set while the phone is stopped is held and shown, and is sent when neighbours are there.
- **Sending.** The burst of a local set or clear is as above. The periodic resend and the resend for a new member or link are driven by the engine tick (every Bluetooth send interval, 3 s by default) and, after a new member or link, by a wake-up 3.05 s later, so the 1 to 3 s delay of the board is at most about 3 s. A resend goes to Bluetooth always, and to the internet unless a `0x14` frame came from the internet less than 90 s ago (another member is refreshing it there, and the backend keeps few packets per group).
- **Hearing over the internet.** A copy that came from the internet or a bridge does not count as "sent" for the board's timer (the phones in Bluetooth range may not have heard it), and a record that is new to this phone from there schedules a resend over Bluetooth after 1 to 3 s. A frame fetched from the internet is never handed to Bluetooth as such: this phone sends its own fresh frame (decision 15).
- **Storage.** The held record (`MeetingPointBoard.persisted`, a point or a tombstone) is stored with the group state and dropped with the group. State written before this field existed loads with no point.
- **Logging.** The log says "meeting point set", "received" or "cleared", never a coordinate, a label or a member ID.

## 14. Seek notice ("te caută", "a văzut")

One member tells another that they are looking for them, and the other can answer that the notice was seen. It travels as a sealed group payload (frame type `0x15`, layout of section 2), like a ping, over Bluetooth and the internet, relayed and bridged like any group frame.

### Seek (`0x15`), 22 bytes

| Offset | Size | Field | Notes |
| --- | --- | --- | --- |
| 0 | 1 | `version` | `1` |
| 1 | 8 | `from` | Member ID of the member who built the packet: the seeker for kinds 1 and 3, the sought member for kind 2. |
| 9 | 8 | `to` | The other member. |
| 17 | 1 | `kind` | `1` seeking, `2` seen, `3` stopped. Any other value: reject. |
| 18 | 4 | `nonce` | Random per search, chosen by the seeker. Kinds 2 and 3 carry the nonce of the search they answer or end. |

The frame is 80 bytes. A member who is not `to` ignores the packet after decrypting it (the mesh still relays it). Test vector, member `0102030405060708` looking for `1112131415161718`, nonce `a1b2c3d4`:

```
01 0102030405060708 1112131415161718 01 a1b2c3d4
```

### Rules

- **One search per phone.** A phone looks for one member at a time. Starting another search sends the old friend kind 3 (a burst) and then kind 1 to the new one. Starting again for the friend already sought changes nothing, unless that friend has reported "seen": then it is a new search with a new nonce.
- **Sending.** Kind 1 is sent at once and twice more, 1.5 s apart, each copy a fresh frame (a burst of 3, like a ping), and then one copy every 15 s, as a fresh frame with the same nonce, so that a friend who was out of range still learns. The refresh stops when the friend reports "seen". The search ends by itself 10 minutes after it started (kind 3, a burst), or when the user stops it (kind 3, a burst), or when the engine stops (one copy of kind 3, while the mesh is still up). A search is not stored: a relaunch ends it without a notice.
- **Receiving kind 1** (addressed to this phone). A frame sent more than 30 s before it arrives is ignored (the same rule as a ping: a copy held by a server or a relay is no longer a search). Otherwise the search is recorded. The first copy of a `(from, nonce)` pair raises one notification event ("seek received"); every later copy only keeps the entry alive. The entry is dropped when kind 3 with its nonce arrives, or 120 s after the last copy. A copy that arrives after that, with the same nonce, shows the entry again without a second event; a new nonce is a new search with its own event. The phone remembers up to 32 pairs for up to an hour, to count each once; a kind 3 that arrives before its kind 1 is remembered, so the late kind 1 does not bring the search back. An event is not stored: a phone that restarts during a search reports it once more.
- **Acknowledging.** When the user has seen the notice, the phone marks the entry acknowledged and sends kind 2 with the seeker's nonce (a burst of 3). A second acknowledgement of the same search sends nothing. When the seeker's refresh of an acknowledged search arrives (our kind 2 was lost, or the seeker was out of range), the phone answers with one copy of kind 2, at most every 10 s.
- **Receiving kind 2.** For the active search of this phone, from the sought member, with this phone's nonce: the search shows "seen" (with the time), and one "seen" event is raised. Anything else is ignored. A kind 2 does not end the search; it only stops the refresh.
- **Group acceptance.** The seek frame is an ordinary group frame: rule 6 of section 6 applies to it per sending member, as for a ping. Neither sharing nor a pause is checked: a paused user receives, may acknowledge and may start a search.
- **Trust.** The group key is shared, so any member can build a packet in another's name (DECISIONS, known limits); the packet only requests a notification and carries no coordinate.
- **Logging.** The log says "seeking started", "seek received", "seek acknowledged", "seek seen", "seeking stopped"; never a member ID or a nonce. Counters are numbers only.

## 15. Precision finding (UWB)

Two friends close to each other range one another with Nearby Interaction (UWB) to get a distance to the centimetre and, where the hardware gives one, a direction. To start, the phones swap their archived discovery tokens (up to 768 bytes) in parts, sealed under the group key. The packet is frame type `0x13`.

### Precision (`0x13`), 25 to 121 bytes

| Offset | Size | Field | Notes |
| --- | --- | --- | --- |
| 0 | 1 | `version` | `1` |
| 1 | 8 | `from` | Member ID of the sender. |
| 9 | 8 | `to` | Member ID of the other friend. |
| 17 | 1 | `kind` | `1` offer, `2` answer, `3` stop, `4` decline. |
| 18 | 1 | `reason` | `0` none, `1` busy, `2` in background, `3` unsupported, `4` failed. `0` for an offer and an answer. |
| 19 | 4 | `sessionNonce` | Random per attempt, chosen by the offerer; copied into the answer, stop and decline. |
| 23 | 1 | `part` | High nibble: index; low nibble: count (1 to 8); index below count. |
| 24 | 1 | `tokenLength` | 0 to 96, equal to the bytes that follow. |
| 25 | n | token slice | An offer and an answer carry a slice (at least 1 byte); a stop and a decline carry none, part 0 of 1. |

The largest frame is 179 bytes (22 header, 8 tag, 12 nonce, 121 plaintext, 16 tag), inside the limit of 180. The code is `PrecisionPacket`.

### Rules

- **Bluetooth only, short reach.** A precision frame is sent with `ttl` **2**: direct neighbours get it with `ttl` 2 and may relay it once, so the phone one hop further gets it with `ttl` 1, which nobody relays again (the relay rule drops a frame whose `ttl` is 1 or less). A token is useful only inside radio range (UWB reaches a few metres, Bluetooth tens), so one relay covers a friend a little out of direct reach, and no frame floods the mesh. It is never published to the internet, never uploaded by a bridge, and a precision frame that arrives from the internet is dropped (`InternetPacket.decode` rejects the type); section 7 does not apply to it.
- **Group acceptance.** The frame must open with the group key, and rule 5 of section 6 applies (`sentAt` at most 120 s ahead). Rule 6 does not: a packet is told from its copies by `sessionNonce` and part index, in the session. In addition, the engine takes a packet only when: it comes over Bluetooth; its `sentAt` is at most 30 s before it arrives; it is addressed to this phone and built by another member; the sender is a member this phone has heard (a friend, not any holder of the key who sent nothing else); and the sender has sent at most 60 precision packets in the last 10 s and, for an offer, no other offer in the last 3 s (a new offer is one with a nonce other than the sender's last; the repeats of one offer share a nonce).
- **Answering.** An offer is answered only while the app is in the foreground (else a decline with reason `2`), and not while this user has paused sharing (a decline with reason `1`, busy): ranging would tell the friend how far this phone is, which the pause forbids. A phone without UWB declines with reason `3`. A user who starts the attempt while paused may do so: the user asked for it.
- **Session.** The exchange, the tie-break when both offer at once, the retries (an unanswered offer is sent again every 3 s for 15 s), the restarts after the radio invalidates a session, the 60 s without a measurement and the late-copy rules are those of `PrecisionSession` (its documentation is the specification). A stop or a decline is sent once; a lost one leaves the friend's attempt to end by itself after 60 s without a measurement.
- **Lifecycle.** The app going to the background ends the attempt with a stop (reason `2`); returning starts it again only when this phone's user started it. The engine stopping, or leaving the group, ends it (a stop is handed to Bluetooth once while the mesh is still up).
- **Logging.** The engine log says "precision finding started" or "stopped" and never a member ID, a token or a distance. The counters are numbers only.

## 16. Pairing: joining by bringing two phones together

Until now the group key travelled only inside a QR code (section 8). This adds a second, explicit path for it: two phones with the app open, held together, find each other over Bluetooth; both people are asked and compare four digits; on two confirmations the inviter's invite text travels, encrypted, to the other phone. NFC is not used: NameDrop is not open to apps, and Core NFC cannot talk phone to phone.

### Frame

Frame type `0x20`, `pairing`. The payload is exactly one pairing packet (below), at most 158 bytes (the largest packet any phone sends is 135, so a frame is 58 to 157 bytes). The frame is link-local: it is sent with `ttl = 0`, a receiver never relays it, and it is never published or bridged as an internet packet (section 7). It is not sealed with a group key, because the joiner has none; everything secret in it is protected by the keys derived below. The frame's `senderID` is not an identity and is not used; the engine ties packets and proximity readings to the radio link they came from.

### Roles and modes

- **Inviter**: this phone is in a group and the person opened "Adaugă prin apropiere".
- **Joiner**: the person opened "Intră prin apropiere". The phone may or may not be in a group; if it is, the engine leaves it before joining the new one, and the screen has said so.

Both are explicit, foreground-only modes that end by themselves 60 s after they were opened. A phone that is not in its mode sends nothing and ignores every `0x20` frame.

### Packet

| Offset | Size | Field | Notes |
| --- | --- | --- | --- |
| 0 | 1 | `version` | `1` |
| 1 | 1 | `kind` | 1 `hello`, 2 `reveal`, 3 `confirm`, 4 `invite`, 5 `cancel`, 6 `ack` |
| 2 | 1 | `role` | Of the sender: 1 inviter, 2 joiner. An `invite` is only from the inviter and an `ack` only from the joiner. |

Then, by kind:

| Kind | Body | Size of packet |
| --- | --- | --- |
| `hello` | `commitment` (32) ‖ `nameLength` (1, 0–24) ‖ `name` (UTF-8) | 36–60 |
| `reveal` | `session` (8) ‖ `publicKey` (32, X25519) ‖ `nonce` (16) | 59 |
| `confirm` | `session` (8) ‖ `mac` (32) | 43 |
| `invite` | `session` (8) ‖ ChaChaPoly combined box: nonce (12) ‖ ciphertext (1–96) ‖ tag (16) | 40–135 |
| `cancel` | `session` (8) ‖ `reason` (1) ‖ `mac` (32, all zero while the keys do not exist yet) | 44 |
| `ack` | `session` (8) ‖ `mac` (32) | 43 |

`reason`: 0 cancelled, 1 code mismatch, 2 timed out, 3 busy (several candidates), 4 failed, 5 moved away.

The name is a label for the screen: UTF-8, at most 24 bytes, no control characters, line or paragraph separators, format or private-use characters or bidirectional marks, no white space at either end, cut at a character boundary (the same rule as the label of section 13, with 24 bytes). A receiver rejects a packet whose name breaks any of this, whose length byte does not match, or whose kind, role, reason or size is not exactly as above. A packet that does not decode is dropped without a reply.

Test vector, joiner hello with commitment `000102…1f` and name `Ana`:

```
01 01 02 000102030405060708090a0b0c0d0e0f101112131415161718191a1b1c1d1e1f 03 416e61
```

### Cryptography

CryptoKit only. Every label below starts with `friendfinder/v1/pairing`; `‖` is concatenation; `role` is the byte 1 or 2. Each phone makes a fresh ephemeral X25519 key and a fresh random 16-byte `nonce` for every attempt and never reuses them after a `reveal` went out. A `side` is `publicKey ‖ nonce ‖ nameLength ‖ name`.

| Value | Derivation |
| --- | --- |
| `commitment` | `SHA256("…/commit" ‖ role ‖ side)` |
| `session` | first 8 bytes of `SHA256("…/session" ‖ inviterCommitment ‖ joinerCommitment)` |
| `transcript` | `SHA256("…/transcript" ‖ 0x01 ‖ inviter side ‖ joiner side)`: both keys, both nonces, both names, in role order, so both phones compute the same bytes |
| code | first 4 bytes of `SHA256("…/code" ‖ transcript)` as a big-endian integer, modulo 10 000, written with four digits |
| secret | X25519 of this phone's private key and the other's public key. An all-zero result (a low-order key) is refused. |
| `confirmKey`, `inviteKey` | `HKDF<SHA256>(secret, salt: inviterNonce ‖ joinerNonce, info: "…/confirm-key" ‖ transcript, 32)` and the same with `"…/invite-key"` |
| `mac` | `HMAC-SHA256(confirmKey, "…/<confirm|ack|cancel>" ‖ role ‖ extra ‖ transcript)`; `extra` is the `reason` byte for a cancel and empty otherwise. The role is the sender's, so a phone cannot play the other's packet back at it. |
| invite box | ChaChaPoly under `inviteKey`, a random 12-byte nonce, plaintext the invite text of section 8 (`ffk1:…`, at most 96 bytes), authenticated data `0x01 0x04 0x01 ‖ session ‖ transcript` |

The info strings carry the purpose and the transcript on top of the plain `friendfinder/v1/pairing` prefix: a key made for one purpose or one exchange cannot be valid for another.

### Procedure

1. **hello (beacon).** Each phone in its mode sends a `hello` with its role, its name and its commitment, to every link, every second. The key and the nonce are not in it.
2. **Candidates and proximity.** A candidate is a peer whose `hello` of the opposite role was heard in the last 5 s. The engine feeds the state machine a proximity reading per link. **Near** means: a fresh (at most 3 s old) UWB distance of at most 0.3 m; and only when there is no fresh UWB reading, a signal strength of at least −45 dBm that has held, without a weaker reading or a gap, for 1 s. A candidate that has been the only near candidate for a further 0.5 s is answered. If a second candidate is near, even for an instant, before that, the attempt ends as `severalNearby`, nothing is revealed, and the people are asked to step away from others. Readings of 127 dBm (unavailable), non-finite or negative distances count for nothing.
3. **reveal.** The phone locks on that candidate and sends it `reveal` (key and nonce), under the `session` of the two commitments. It sends it again every second until the other's `confirm` arrives. The receiver accepts a `reveal` only if its commitment, recomputed from the `hello` it heard, matches. Other candidates are ignored from then on. If the other's reveal does not arrive within 6 s, or an unauthenticated `cancel` arrives, the phone forgets the candidate, ignores it for 10 s and starts over **with a new key and nonce**.
4. **code.** With both reveals each phone knows the `transcript`, the code and the keys. It shows the code, with the other phone's name, only while the other phone is near; it hides it when the phone is not near, and the attempt ends as `movedAway` after 3 s without being near. After the person confirmed, nearness no longer matters.
5. **confirm.** Each person looks at the OTHER phone, in the other person's hand, and taps "E același cod" only if it shows the same four digits. The phone then sends `confirm` (a `mac`) every second. A person who sees different digits taps "Nu e același cod": the phone sends `cancel` with reason 1 and ends. Nothing else is sent without a valid `confirm`.
6. **invite.** The inviter sends `invite` only when its own person confirmed AND it holds the joiner's valid `confirm`. The joiner opens it only when its own person confirmed AND it holds the inviter's valid `confirm`; the box must open under `inviteKey` with this header and transcript, and the text must be a valid invite (section 8), else the attempt ends as a protocol error. The joiner answers `ack`, a `mac` over the transcript, and repeats it for 3 s; the inviter repeats the `invite` every second until the `ack` arrives and then ends as done. The inviter learns the name the joiner gave and nothing else.
7. **cancel.** A `cancel` is sent when a person cancels, on a timeout, on `severalNearby`, on `movedAway`, on a rejected code. Once the keys exist it carries a `mac` and is believed only if the `mac` is valid; before they exist it cannot be authenticated, so it only makes the receiver start over (step 3).

Everything that does not belong is ignored, not fatal: a packet that does not decode, one with another `session`, one that does not fit the state, one with a bad `mac` or a box that does not open. A nearby phone can still end an attempt: one more phone held close ends it as `severalNearby`, jamming stops it, and a cancel before the keys exist makes the phone start over (limited, see "Restarts"). It can never make an attempt succeed: no invite is sent or opened without both people confirming the same four digits. An attempt ends by its own 60 s at the latest.

### Why 4 digits are enough, and what an attacker can do

The code is a short authentication string. Its job is not to hide anything: it lets two people check, by eye, that both phones used the same keys, so that no one in between swapped them.

- **Few guesses.** A man in the middle must give each phone his own key. For the two codes to agree he needs luck: 1 in 10 000 per attempt, and a mode allows `maxRestarts + 1` attempts (see "Restarts"), that is 2 by default. The commitment is what makes it only luck. Without it (keys and nonces sent in the clear in the first message) an attacker who sees both hellos could try about a hundred keys offline until the codes agree and then always succeed, however many digits there were. With it, each phone fixes its key and nonce before it sees the other's, so the code each side shows depends on a value the attacker did not know when he had to fix his own.
- **Restarts.** A phone sends its `reveal` as soon as it locks on a candidate, before it knows the other's. A man in the middle that has already committed can therefore compute the code in private, and if it does not fit the code he shows on the other leg, withdraw (an unauthenticated `cancel`, or silence until the 6 s run out) and try again with a new key, without either person ever seeing a code. So a phone starts over after a revealed key only `maxRestarts` times per mode (1 by default); the next time the mode ends as `failed(interrupted)`, which the screen shows. Honest phones need a restart only when the other phone sees them as near more than 6 s later than they see it. To keep that case working, a phone that has locked goes on sending its `hello` until the keys exist, and a candidate that is being ignored after a restart but sends a `reveal` for the phone's current key is let in at once.
- **Online, and watched.** Each attempt is one online guess at a phone-to-phone exchange that both people are looking at. A failed guess that reaches the screens shows two different codes to people who are asked to compare them and who then cancel; one that is broken off before the code is shown counts as a restart. An attempt that succeeded by luck is not repeatable: the code, the keys and the nonces are new for every attempt, and an attacker cannot re-roll inside one attempt without spending a restart (the code is fixed once both reveals are in; a forged cancel before that only makes the phone start over with a new key, and shows no code).
- **Replay.** Every attempt uses fresh keys and nonces, the `session` and the transcript are in every `mac` and in the invite's authenticated data, so a captured exchange, or any packet of it, is useless in another attempt.
- **What an attacker within Bluetooth range can do.** Read the hellos (names, commitments), the reveals (public keys, nonces) and every other packet: none gives the key, and the invite is sealed. Relay packets unchanged between the phones: harmless, the codes agree and the exchange is the honest one. Jam, or inject packets: this only ends the attempt, never makes it succeed. Fake nearness: the signal strength can be faked, which is why it is only a weak filter and the code is the real check. Send hellos under any name: the name is a label, not proof of who holds the phone. Hold a phone next to a person and be added, if that person confirms without comparing: the check protects the channel, not the choice of whom to add.
- **What it cannot do.** Obtain the group key without the inviter's person confirming a code that the attacker's phone displayed, which is the same person who was asked to check the phone in the other hand; read an invite sent to someone else; make a joiner open an invite that the inviter's phone did not seal for this attempt.

Known limits of this path (DECISIONS 56): the people confirm, not the group; any member can add by this path as by QR; the inviter cannot be sure the key arrived (an `ack` can be lost); nearness by signal strength is weak and UWB nearness has no token exchange defined here yet; CryptoKit keys cannot be erased from memory, only dropped.

## 17. Bluetooth proximity and borrowed position

Nothing new is added to the wire for the Bluetooth distance bands (DECISIONS 65). A phone reads the signal strength of its own links and works out the bands locally; the band is not sent to the friend. Sections 1 to 9 are unchanged.

### What is read

- **Which link belongs to a friend.** A group frame (types `0x10` position, `0x11` profile, `0x12` ping, `0x15` seek) that arrives with `ttl` equal to the origin ttl (7, so zero hops) on link L and opens with this group's key was sent by the member named inside it; L is mapped to that member. The same frame arriving again on a second link with the same ttl maps the second link, too. A frame with a smaller ttl (a relayed one), a meeting point (anyone may send one again) and a precision frame (it starts with a smaller ttl) never create or refresh a mapping. A mapping is forgotten when the link closes or 30 s after the last such frame.
- **Trust.** The ttl is not authenticated and all members share one key, so a member (or anybody replaying a captured frame) can make a phone map a link to the wrong member. The result is a wrong distance band for that friend for at most 30 s; nothing is exposed and nothing is accepted that was not already.
- **The signal.** `CBPeripheral.readRSSI` on links where this phone is the central: every 2 s while a friend is mapped to the link, every 10 s otherwise. The peripheral role has no reading. Readings are never sent, logged or written to disk.

### Borrowed position

A phone that borrows (DECISIONS 66) sends its position as an ordinary position packet (section 5): the donor's coordinate, the donor's fix time (never later than the sender's own clock), and `accuracy` set to the donor's accuracy plus the upper bound of the Bluetooth band, rounded up, at least 31 and at most 254. Flags are as for any fix (`paused` and `no fix` clear). There is no "borrowed" flag: bit 2 stays 0, as section 5 requires. Receivers cannot tell a borrowed position from a poor one, which is what it is. An accuracy of 31 m or more makes the position unfit to lend (a donor needs 30 m or better), so there are no chains.

## 18. Programme change line (`@p1`)

A programme change is not a new frame. It is an ordinary signed announcement (section 11) of kind `1` (schedule change) whose text starts with one machine line. The signature, the relaying over Bluetooth, the 24-hour limit and the rejection of forged announcements are the ones of section 11; nothing in the frame or in the part changes.

### Format

The text is the machine line, then `\n`, then the human text:

```
@p1;<act>;<time>;<stage>\n<human text>
```

| Field | Value |
| --- | --- |
| `@p1` | The literal marker and version. Any other marker (`@p2`, `@P1`, no marker) is not a machine line. |
| `<act>` | The id of an act of the programme built into the app (the demo build: `a01` to `a10`). Unknown: not a machine line. |
| `<time>` | `HHmm`: exactly four ASCII digits, `0000` to `2359`, the new start. Or `x`: cancelled. Or `-`: as in the built-in programme. A time before `0600` belongs to the night of the same festival day (`0100` is after `2330`). The end moves with the start: the act keeps its length. |
| `<stage>` | The id of a stage of the built-in programme (the demo build: `s1` Nexus Hall, `s2` Glow LED 360, `s3` Aura Lounge), or `-`: as in the built-in programme. Unknown: not a machine line. |

At least one of `<time>` and `<stage>` is not `-`. The line has exactly four fields, ASCII only. The first line ends at the first `\n`; a text whose first line ends with `\r\n` is therefore not a machine line. A text that is not a machine line, for any reason, is an ordinary announcement and is shown whole, machine line included. A phone never rejects the announcement because of it.

The human text is everything after the first `\n`, trimmed. It is what the banner, the notification and the list show. If it is empty, the phone shows a sentence made from the line ("DJ Faleză: anulat").

Test vectors (accepted):

| Line | Meaning |
| --- | --- |
| `@p1;a03;2330;-` | Act `a03` starts at 23:30, same stage. |
| `@p1;a05;x;-` | Act `a05` is cancelled. |
| `@p1;a02;2100;s2` | Act `a02` starts at 21:00 on stage `s2`. |
| `@p1;a04;-;s1` | Act `a04` is on stage `s1` (its time is the built-in one). |

Rejected, each shown as plain text: `@p1;a03;2530;-` (no such time), `@p1;a03;-;-` (nothing changes), `@p2;a03;2330;-` (other version), `@p1;a03;2330` (three fields), `@p1;zz9;2330;-` (unknown act), `@p1;a03;2330;-;` (five fields), `@p1;a03;930;-` (three digits), `@p1;a03;2330;s9` (unknown stage), `@p1;a03;２３３０;-` (non-ASCII digits), an empty line, a first line ending in `\r\n`, and the same line in an announcement of any kind other than 1.

### What a phone shows

The programme shown is derived, never stored: the built-in programme, plus the programme changes of the announcements valid now (section 11), recomputed when the list changes and at least every 30 s. When an announcement expires or leaves the list, its change goes with it.

- **Newest decides alone.** For each act only the change of the newest announcement counts (the later `issuedAt`; at the same second, the larger announcement ID). Older changes of the same act are ignored whole. A `-` in the newest one means "as in the built-in programme", not "as in the older change". This is why a writer must always put the whole state of the act in the line (see "Writing a change" below).
- **Marks.** A changed act shows the new start with the old one struck through, "Anulat", "mutat de pe `<stage>`" and "Actualizat la HH:mm" (the `issuedAt` of the deciding announcement).
- **Limits.** An announcement is valid for at most 24 hours, so a change lasts at most that long; a phone keeps at most 32 announcements; a phone that joins late gets only the 8 newest announcements over Bluetooth (section 2); a phone that was off while the change was valid never sees it.

### Writing a change

A writer (the organizer's composer) follows these rules; a phone does not check them, it only applies the newest line.

- **Start from the programme as it stands, and write the whole result.** Because the newest announcement for an act decides alone, the line carries the whole state of the act, not the difference from the last change. The composer takes the programme the phones show now (the built-in one plus the changes in force), lets the organizer edit it, and writes: `x` for time and `-` for stage if the act is cancelled; otherwise the time as `HHmm` if it differs from the built-in start and `-` if it does not, and the stage id if it differs from the built-in stage and `-` if it does not. Example: `a03` was moved to 23:30 earlier; moving it to `s2` now is `@p1;a03;2330;s2`, not `@p1;a03;-;s2` (which would put it back at its built-in time).
- **Back to the built-in programme** has no `-;-` line (the parser refuses it, "nothing changes"): the built-in start is written out, for example `@p1;a03;2115;-`.
- **A cancelled act carries no stage.** To bring a cancelled act back, write a normal line for it.
- **Say what is replaced.** If the act already has a change in force, the composer says so before the new line is written.
- **The budget counts the whole text,** machine line and `\n` included (76-byte slices, 4 slices, section 11). A line is at most 15 bytes.
- **The human text** says what changes from what people see now ("începe la 23:45, nu la 23:30"), not from the built-in programme.


## 19. Drop Sync

At a moment chosen by the organizer or by a DJ the organizer allowed, every phone lights up together: full-screen colour, torch, a vibration (DECISIONS 74 to 82). Three frame types, none with a `GroupTag`, none encrypted, none ever published or bridged to the internet: anyone may read a drop, and only the organizer or a DJ holding a pass can sign one. A phone of an older build drops these types as unknown and does not relay them. The type numbers collide with nothing: `0x13` is precision finding (section 15), `0x14` the meeting point (section 13), `0x15` the seek notice (section 14), `0x20` pairing (section 16), `0x30` the announcement (section 11).

| Type | Name | Payload | Frame size | Relayed |
| --- | --- | --- | --- | --- |
| `0x31` | `drop` | one signed drop | 127–167 | Yes, unless the same drop was already seen (content key, as rule 4a) |
| `0x32` | `dropPass` | one DJ pass, signed by the organizer | 128–152 | Yes, unless the same pass was already seen (content key, as rule 4a) |
| `0x33` | `timeSync` | one clock request or reply | 56 | Never: sent with `ttl = 0`; a copy with another `ttl` is neither relayed nor used |

`0x31` and `0x32` are relayed like any accepted frame (rules 1 to 4), whether or not the relaying phone can verify them, with the TTL headroom Bitchat gives urgent posts. Both have a content key as in rule 4a (DECISIONS 76): the frame kind (drop or pass) and the first 12 bytes of SHA-256(payload), whoever sent the frame and whenever. A drop or pass not seen before counts as seen for 300 s; once its signature has verified, the phone holds the key until the drop **ends** (`fireAt` + duration), or until the pass's `validUntil`. A copy sent again in a fresh frame inside that time is neither delivered nor relayed, so the copies every 0.5 s and the re-sends to each new neighbour never flood the mesh again. A forged variant of a real drop has another payload, so another key, and cannot shadow it. The key is held even when the drop is refused later (too close to another, no room): the bytes are genuine.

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

The organizer's phone makes the DJ key pair and the pass, and gives the DJ the **DJ code**: `ffdj1:` followed by unpadded base64url of the 32-byte DJ private key seed and the signed pass. It is shown as a QR code. Whoever holds it can send drops until the pass expires, so it is kept in the Keychain, shown with its expiry and not copied to the clipboard. There is no revocation list: to withdraw access the organizer issues no new pass and the old one dies at `validUntil` (DECISIONS 78).

### Rules

- **Accepting a pass.** It verifies against the configured organizer key and `validUntil` has not passed. A phone keeps at most 32 passes.
- **Accepting a drop.** In this order: not already held; not late (received more than **1 s** after `fireAt`: skipped, so no phone lights up after the moment); `fireAt` at most 3600 s + 120 s ahead (a drop signed with a pass: 600 s + 120 s) and `sentAt` at most 120 s ahead; the signature verifies (signer 0 with the organizer key; signer 1 with the key of a held pass whose `keyID` matches and whose validity, from `validFrom` − 120 s to `validUntil`, covers `fireAt`); at least **3 s** between its interval `[fireAt, fireAt + duration]` and that of every drop held; at most 16 drops held, where an organizer drop is never refused as too close or full because of pass-signed drops (it replaces the ones it is too close to and, when full, evicts the pass-signed drop farthest in the future), and pass-signed drops are at most 4 per pass and 12 in all (DECISIONS 81). A signer-1 drop whose pass is not held yet waits for it (at most 16 waiting) until it would be late.
- **Sending.** The sender requires `fireAt` 2 s to 3600 s ahead (600 s when signing with a pass) and applies the same rules to itself. It sends the drop at once and again after 0.5 s and 1.5 s, each copy a fresh frame; a DJ sends its pass before each copy of the drop. Every phone that holds a drop whose `fireAt` has not passed sends it, after its pass, to each new neighbour right after `hello`, on that link only, so phones that arrive later still get scheduled drops; it also sends every verified pass still valid, drop or no drop, since the mesh relays a pass only once (DECISIONS 80). Each drop or pass goes to a link at most once, never to the link that delivered it, at most 24 per link.
- **Lighting up.** At `fireAt` by its own clock, a phone with the app in the foreground shows the colour full screen at full brightness for `durationMillis`, with a small "×" to dismiss it, and vibrates once; a phone that accepted the drop after `fireAt` (within the 1 s grace) lights up for what is left. A slow fade goes in and out over at most 1.5 s each (a third of a shorter drop), computed from the wall clock. The torch comes on only if the person switched on "Și lanterna" (off by default). With the app in the background nothing happens. Afterwards brightness, idle timer and torch are as they were. A phone takes part when the build has an organizer public key and the person has not switched "Particip la Drop Sync" off (DECISIONS 79).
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

- **When rounds run** (DECISIONS 77). A phone asks its neighbours for the time only while it takes part and the engine runs, and only while **a drop is held that has not ended**, or within **10 minutes** (`DropRules.clockSyncWindow`) of the last *organizer activity*: a drop or a pass that verified, sent or received, or a DJ code entered or a pass made on this phone. Outside that, a phone sends no request and starts no timer; it still answers requests of others (at most 30 replies a second). A phone that never hears of Drop Sync never runs a round.
- **Rounds.** The first round starts 0.3 to 1 s after a drop arrives, or 1 to 3 s after other activity; the next ones every 4 s plus 0 to 2 s while a drop is pending, every 20 s plus 0 to 5 s otherwise. A round sends a request to all links, another 0.4 s later, and ends 1.5 s after it started. Replies to a request of an earlier round are ignored. From 1 s before the `fireAt` of a held drop until it ends, a phone sends no request and applies no correction (the round in progress is discarded): sync never competes with a drop on the radio and never moves a drop that is about to fire.
- **Answering.** A phone answers every request (ttl 0) on the link it came over, with `t2` = when it heard the request and `t3` = now, both in its mesh time; at most 30 replies a second.
- **Measuring.** With `t4` = when the reply arrived: round-trip delay `(t4 − t1) − (t3 − t2)`, neighbour offset `((t2 − t1) + (t3 − t4)) / 2`. A sample with a delay over 250 ms is dropped; per neighbour, the one with the smallest delay in the round is kept.
- **Correcting.** One sample per link per round (the smallest delay), so a neighbour cannot vote twice. With three or more samples, those farther than 0.4 s from the median of the samples are ignored as outliers. Nothing is applied from fewer than two samples, unless the phone has only one neighbour in all (the mesh's neighbour count, not only those that answered). The phone then adds the median of {0, the remaining offsets} to its own offset, at most **0.5 s per round**, and keeps the offset within **±2 s**. Every phone moves towards its neighbours, so the mesh converges to one time. One lying neighbour cannot move a phone that has others; liars that are as many as the honest neighbours (two against one) win the median. A phone whose clock is set wrong by hand by more than 2 s is not fully corrected (DECISIONS 82).
- **Precision.** Without correction two phones disagree by their clock error, 1 to 2 s in the worst case. With rounds running for a few rounds the expectation is **tens of milliseconds** between phones one or two hops apart, plus the jitter of the Bluetooth connection interval (15 to 30 ms per direction, which the symmetric formula cannot see) and per-hop relay delays that the drop does not depend on: the drop carries an absolute `fireAt`, so relaying only has to arrive before it. The first drop of a night, with no rounds before it, is corrected by at most the rounds that fit in its lead (a 4 s lead fits about two). Not measured on devices (docs/DROP_SYNC.md).
- **What an attacker in range can do** (DECISIONS 82). The frames are unsigned. An attacker in Bluetooth range who controls at least as many of a phone's direct links as there are honest ones can shift that phone's drop moment by at most 2 s (0.5 s per round, 2 s in all). It cannot light the phone, since every drop is signed, and it cannot suppress a drop, since the drop travels in other frames that do not depend on the clock rounds and the app's lead for a live drop is 4 s, more than the shift. This is a show effect, not a security boundary. An attacker can answer or ask without end: replies are limited to 30 a second and a phone ignores replies to requests it did not make.

## 20. Offer line (`@o1`)

An offer ("2 la 1 la standul X în următoarele 15 minute") is not a new frame. It is an ordinary signed announcement (section 11) of kind `0` (information) whose text starts with one machine line, the same way a programme change does (section 18). The signature, the relaying over Bluetooth, the 24-hour limit and the rejection of forged announcements are the ones of section 11; nothing in the frame or in the part changes, and sections 1 to 9 are untouched. Because the announcement is signed, nobody but the organizer can make an offer.

### Format

The text is the machine line, then `\n`, then the human text:

```
@o1;<place>;<minutes>;<group>\n<human text>
```

| Field | Value |
| --- | --- |
| `@o1` | The literal marker and version. Any other marker (`@o2`, `@O1`, no marker) is not a machine line. |
| `<place>` | `-`: no place, the text says where. `p:` followed by the id of a place of the venue data (a place the organizer defined, 16 lowercase hex characters). `t:` followed by free text: 1 to 24 UTF-8 bytes, no `;`, no control character, no space at either end. Anything else: not a machine line. |
| `<minutes>` | Minutes the offer lasts, counted from the announcement's `issuedAt` (the signed time, not the moment of arrival): ASCII digits, 1 to 120, no sign and no leading zero. |
| `<group>` | `-`: for anyone. `g` followed by a minimum group size, ASCII digits, 2 to 20, no leading zero: a group offer, for a group of at least that many people. Anything else: not a machine line. |

The line has exactly four fields and is at most 64 bytes. Digits and the fixed words are ASCII; only the free-text place may hold other UTF-8. The first line ends at the first `\n`; a text whose first line ends with `\r\n` has no first line in this sense and is not an offer. The human text is everything after the first `\n`, trimmed. It must not be empty.

An announcement is an offer only when its kind is `0`, its first line is a valid machine line and its human text is not empty. For any other reason it is an ordinary announcement and is shown whole, machine line included (this is also what a build that does not know `@o1` does). A phone never rejects the announcement because of the line.

Test vectors (accepted):

| Line | Meaning |
| --- | --- |
| `@o1;p:a000000000000002;15;-` | At place `a000000000000002`, for anyone, 15 minutes. |
| `@o1;p:a000000000000002;30;g4` | The same place, for groups of at least 4, 30 minutes. |
| `@o1;t:Standul de la intrare;60;-` | At a place the organizer named, 60 minutes. |
| `@o1;-;120;g20` | No place, groups of at least 20, 120 minutes. |

Rejected, each shown as plain text: `@o2;-;15;-` (other version), `@o1;-;15` (three fields), `@o1;-;15;-;` (five fields), `@o1;;15;-` (empty place), `@o1;x;15;-` (place without `p:` or `t:`), `@o1;p:A000000000000002;15;-` (upper-case hex), `@o1;p:a00000000000000;15;-` (15 characters), `@o1;t:;15;-` (empty label), `@o1;t: Bar;15;-` (space at the start), `@o1;-;0;-` and `@o1;-;121;-` (minutes out of range), `@o1;-;015;-` (leading zero), `@o1;-;١٥;-` (non-ASCII digits), `@o1;-;15;g1` and `@o1;-;15;g21` (group size out of range), `@o1;-;15;4` (no `g`), a line longer than 64 bytes, a first line ending in `\r\n`, and the same line in an announcement of any kind other than `0`.

### When an offer is valid

An offer is valid from 120 s before `issuedAt` (the clock tolerance of section 11) until, and not including, the earlier of `issuedAt + <minutes> × 60` and the end of the announcement itself (`issuedAt + validMinutes × 60`, section 11). The announcement leaves the list of every phone at its own end, so an offer can be shorter than its announcement but never longer. The composer writes the same number of minutes in both. A phone shows the time left as the end minus its own clock, never more than `<minutes>`; the offer is gone at the second it ends.

### What a phone does with it

- **Shows it** in an "Oferte" section above the announcements, only while valid. The human text is shown, never the machine line. The offer is not also shown in the announcements list, and it never causes a banner, a sound or a notification by being an announcement.
- **Group offers** compare `g<N>` with the number of people in the phone's own group (the members it knows, itself included). The group size never leaves the phone.
- **The place**: `p:<id>` names a place of the venue data the phone holds; if it does not hold that place the offer is still shown, without the place name and without a notification. `t:` is shown as typed and never measured.
- **A notification** is the app's own decision (DECISIONS 113): only when the offer's place is a venue place and the phone is near it, never more than three an hour. The wire carries nothing for it.

### Writing an offer

The composer writes the machine line with the package (`Offer.machineLine`), never by hand, and follows these rules; a phone does not check them.

- The announcement kind is `0`; its `validMinutes` equals the line's `<minutes>`; the composer offers 15, 30 and 60.
- At most 4 offers an hour leave one organizer phone. This is a rule of the composer, not of the wire: a phone that receives offers does not count them.
- The budget of section 11 counts the whole text, machine line and `\n` included (76-byte slices, 4 slices). A line is at most 64 bytes.
