# Wire format v1

Status: sections 1 to 9 are frozen for M1–M3 and implemented. Sections 10 to 12 were added on 12 Dec 2026 for the crowd, places and announcement features (DECISIONS 37 to 42); section 13 describes the meeting point (DECISIONS 52 and 56) section 14 the seek notice (DECISIONS 57) and section 15 the programme change line (DECISIONS 80 and 81). The announcement frame (`0x30`, section 2) is implemented; section 12 names what is not implemented yet. Any change needs a new entry in [DECISIONS.md](DECISIONS.md).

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
| `0x15` | `seek` | `GroupTag` + sealed box (section 14) | 80 | Yes |
| `0x30` | `announcement` | one signed announcement part (section 11), no `GroupTag` | 104–180 | Yes, unless the same part was already seen (rule 4a) |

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
| Meeting point in the app | The engine sends, receives, relays and stores it (section 13); the screens are the app's part. |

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

## 15. Programme change line (`@p1`)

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

