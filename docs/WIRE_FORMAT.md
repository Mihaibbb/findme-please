# Wire format v1

Status: sections 1 to 9 are frozen for M1–M3 and implemented. Sections 10 to 12 were added on 12 Dec 2026 for the crowd, places and announcement features (DECISIONS 37 to 42). The announcement frame (`0x30`, section 2) is implemented; section 12 names what is not implemented yet. Any change needs a new entry in [DECISIONS.md](DECISIONS.md).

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
| `0x30` | `announcement` | one signed announcement part (section 11), no `GroupTag` | 104–180 | Yes, unless the same part was already seen (rule 4a) |

Group payload layout (`0x10`–`0x12`):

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
- **Rule 4a, content duplicates.** Besides the frame key of rule 4, an announcement frame has a content key: the first 12 bytes of `SHA-256(payload)`, whatever the sender and `sentAt`. A frame whose content key was seen within the dedup lifetime (300 s), in a frame received or sent by this phone, is a duplicate: it is neither delivered nor relayed. So a part sent again in a fresh frame never floods the mesh a second time. The key covers the whole signed part, so a forged frame that copies a real announcement ID cannot shadow the real part.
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
4a. For `announcement` frames only: the signed part was not already seen in another frame (section 2, content key).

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

