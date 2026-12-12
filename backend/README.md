# Friend Finder backend

A small HTTP service with these jobs:

1. It relays encrypted packets between the phones of a group. Phones post opaque bytes under an 8-byte group tag and fetch the group's recent packets. The server has no key and cannot read them.
2. It counts anonymous phones per map grid cell so the app can show where it is crowded. Phones that opted in report their coarse cell (about 50 m) every minute under a random token that changes every 10 minutes.
3. It stores and serves organizer announcements (schedule changes, weather warnings). Each one is signed by the organizer; the server checks the signature and every phone checks it again, so neither the server nor a phone that relays it over Bluetooth can forge or change one.
4. It keeps the organizer's named places (restaurants, bars, stages, entrances, toilets, medical points) with a live crowd count for each, and gives the organizer anonymous totals for the whole venue.

Node 20 or later, plain JavaScript, no npm dependencies, no database.

## What it stores

Packets, crowd reports and the stats history are kept in memory only, and a restart loses at most ten minutes of them. Places and unexpired announcements are in memory too, and are also written to `FF_DATA_FILE` when that is set.

- Packets: the bytes, the group tag and the server's receive time. Each packet is deleted after 600 s. At most 500 packets per tag (the oldest go first; 500 is also the most one response returns) and 5000 tags (the tag that has gone longest without a post goes first). Each packet is stored once per tag: see "Packets are stored once" below.
- Crowd: for each token, only its latest cell and the time of that report, deleted after 180 s. At most 200000 tokens (the oldest go first).
- Announcements: the signed parts exactly as posted, deleted when they expire. At most 50 (when full, the one issued longest ago goes first).
- Places: at most 200, as the organizer defined them.
- Stats history: one number per minute (active crowd tokens) for the last 60 minutes.
- Rate limiting: a counter per client address, forgotten once it has refilled.

With `FF_DATA_FILE`, every change to places or announcements rewrites that file: the JSON is written to a temporary file in the same directory, flushed and renamed over the old one, so a crash leaves the old or the new version, never half of one. At start the file is read back; every announcement in it is verified again (expired ones and ones the configured key does not verify are dropped) and every place is validated again. A missing file starts empty and prints one line. A file that exists but cannot be parsed is first renamed to `<name>.corrupt-<unix ms>` (next to it, so it is kept for the operator and never overwritten), then the server starts empty and prints one line that names the new file but none of its contents. If a save fails (disk full, directory not writable), the request that caused it answers 500 `{"error":"storage"}` and the change is undone in memory, so memory and the file agree and the organizer sees the failure. The directory must be writable by the server.

There is no access log. Request lines, tags, cells, tokens, addresses and announcement text are never logged. Startup prints one line (port, whether a key is set, the proxy setting, whether organizer routes and the data file are on). Errors print only the error class.

Worst-case memory is bounded by the caps above. The packet caps give 5000 tags × 500 packets = 2,500,000 packets. Each is stored in its own exactly-sized buffer, and has a 16-byte lookup key (see below). Measured with Node 20.13 on arm64, with a script that fills the store to the caps (5000 tags × 500 packets) and counts after a full garbage collection, `heapUsed` for the V8 heap and `arrayBuffers` for packet bytes over 64 (packets of up to 64 bytes live in the heap):

| Packets | Heap per packet, before | Heap per packet, now | At the caps, now |
|---|---|---|---|
| 64 bytes (the dearest in heap) | 329 B | 398 B | heap 995 MB |
| 256 bytes | 249 B | 319 B (350 B when every packet first arrived bridged) | heap 875 MB (measured with every packet bridged first) + 640 MB of packet bytes outside the heap = 1.5 GB; process memory grew by 1.94 GB |

The container (`deploy/docker-compose.yml`) has `mem_limit: 3g`, and Node's heap limit is a quarter of the memory it is given (on a 16 GB machine `heap_size_limit` is 4144 MB), so the default under that limit is about 0.8 GB (computed from that rule; Docker was not available here to read it from a container): 2.5M small packets at 398 B do not fit (a run with `--max-old-space-size=816` dies with "JavaScript heap out of memory"; the store before the change needed 823 MB there and just fit). So the compose file sets `NODE_OPTIONS=--max-old-space-size=1536`: the worst case of 995 MB of heap is 65 % of that, the crowd table (200,000 tokens, 62 MB of heap, measured) adds to it, and the whole process stays near 2.1 GB (1.94 GB for packets, measured on macOS, plus the crowd table and Node itself), 70 % of the 3 GB limit. These are Node's own counts and the macOS process size; Alpine's allocator costs somewhat more or less per buffer, so check `docker stats` on the host after an update. Anyone who runs the image with less memory has to lower the caps or the limit themselves. Rate limits and an API key matter on a public host.

The key is what makes the store safe against a packet flood. A key as long as the packet (as in the first version of PR #12) costs 16 to 272 bytes of heap per packet: with the caps full the heap alone is then 1.3 to 1.5 GB, and anyone who fills the caps kills the server with its own heap limit. A hash costs 32 bytes whatever the packet length. `test/packet-memory.test.js` fails if a packet costs more than 515 bytes of heap (80 % of the heap limit divided by the 2,500,000 packets), or if a 256-byte packet costs much more than a 65-byte one.

### Packets are stored once

When several friends with signal stand together, each phone also uploads the positions it hears over Bluetooth from the others (the "bridge", bit 0 of the flags byte in `docs/WIRE_FORMAT.md` section 7), so the same packet arrives several times. The store keeps one copy per tag (docs/DECISIONS.md 57; phones do not change):

- Two packets are the same when their bytes differ at most in bit 0 of the first byte. The key of a packet is the first 16 bytes of the SHA-256 of its bytes with that bit cleared (`node:crypto`, kept as a 16-character string).
- A copy that arrives after a stored one is dropped, unless it is the sender's own copy (bit 0 clear) and the stored one is bridged: then the own copy replaces it, at the end of the list with its own receive time, so phones that already fetched the bridged copy get it once more and drop it by message ID. Every copy still gets 204.
- Only packets that have not expired count as stored: a packet whose stored copy is older than 600 s is stored again.
- If two different packets ever had the same key (a chance of 2^-128 per pair; nobody can build one on purpose with SHA-256), the later one would be dropped as if it were a copy. The bytes are compared before anything is merged or replaced, so no packet is ever replaced by a different one. For the phones that is one lost position, replaced by the next one (7 s later); the tests do this with a store whose hash is constant (`test/packet-memory.test.js`).
- A server that keeps every copy would still be correct, and a client must not rely on one copy being kept: it only stores and sends more.

## Running it

Locally (no install step):

```sh
cd backend
npm test           # runs the test suite
npm start          # or: node server.js
curl -s localhost:8787/healthz   # {"ok":true}
```

With Docker:

```sh
docker build -t friendfinder-backend backend
docker run --rm -p 8787:8787 -e FF_API_KEY=change-me friendfinder-backend
```

The image runs as the unprivileged `node` user, exposes port 8787 and has a health check on `/healthz`. `docker stop` sends SIGTERM, which closes the server cleanly.

Behind a reverse proxy or a tunnel (nginx, Caddy, Cloudflare Tunnel and so on), set `FF_TRUST_PROXY=1` so that rate limiting uses the real client address instead of the proxy's. With it on, the address is taken from `CF-Connecting-IP`, or else the first entry of `X-Forwarded-For`. Rate limiting counts an IPv6 client by its /64 prefix (one subscriber normally controls a whole /64), and an IPv4-mapped address (`::ffff:a.b.c.d`) as the IPv4 address; an address that cannot be parsed is limited as the raw text. Only turn it on when the server can be reached through the proxy alone; otherwise a client can choose its own address by sending those headers. Terminate TLS at the proxy.

## Environment variables

| Variable | Default | Meaning |
|---|---|---|
| `PORT` | `8787` | Port to listen on. |
| `HOST` | `0.0.0.0` | Address to bind. |
| `FF_API_KEY` | unset | If set, every request except `/healthz` must send it in the `X-FF-Key` header. |
| `FF_MIN_COUNT` | `3` | Cells with fewer phones are left out of `/v1/crowd/cells`. A demo with three phones sets `1`. |
| `FF_TRUST_PROXY` | `0` | `1`: take the client address from `CF-Connecting-IP`, else the first `X-Forwarded-For` entry. |
| `FF_RATE_PER_SEC` | `130` | Requests per second per client address (refill rate). `0` turns limiting off. See "Rate limiting". |
| `FF_RATE_BURST` | `400` | Requests a client can make in a burst. |
| `FF_TAG_RATE_PER_SEC` | `10` | New packets per second one client address may add to one group tag (refill rate). `0` turns it off. See "Rate limiting". |
| `FF_TAG_RATE_BURST` | `40` | New packets one client address can add to one tag in a burst. |
| `FF_ORGANIZER_PUBKEY` | unset | The organizer's Ed25519 public key, 64 hex characters. Without it (or if it is not a valid key) the announcement and organizer routes answer 503 `{"error":"disabled"}`. |
| `FF_ORGANIZER_TOKEN` | unset | The organizer's backend token, 64 hex characters: the expected `X-FF-Organizer` header. Without it the organizer-only routes answer 503; announcements still work. |
| `FF_DATA_FILE` | unset | Path of a JSON file where places and unexpired announcements are kept across restarts. Unset: memory only. |

Invalid values fall back to the defaults.

## Rate limiting

Every route except `/healthz` takes one token from a bucket per client address (an IPv6 client counts as its /64 prefix). The bucket refills at `FF_RATE_PER_SEC` tokens per second (default 130) up to `FF_RATE_BURST` (default 400); an empty bucket gives 429 with `Retry-After`.

Why these numbers. At a venue, hundreds of phones come out of the Wi-Fi or a carrier's NAT through one address. One phone makes about 0.43 requests per second (docs/DECISIONS.md 54: about 26 per minute, counting fetches every 5 s, publishes every 9 s, crowd cells, crowd report, places and announcements). So 300 phones make 300 × 0.43 = 130 requests per second. The burst of 400 is 3 seconds of that: it holds all 300 phones fetching at the same instant when the network comes back, plus the rest of their first minute. The old limit (20 per second, burst 60) let about 46 phones through. A bridging phone sends more than 0.43 per second while it hears many friends; the number is an estimate, and `FF_RATE_PER_SEC` is the knob when a venue turns out different (set it in `deploy/.env`).

What one address can do now, at the limit (130 per second, burst 400), against 20 per second before. This is the price of the higher limit; the figures are measured or computed here, and an attacker needs the API key (which is in every app build):

| Budget | Before (20/s) | Now (130/s) | Arithmetic |
|---|---|---|---|
| Stored packets (memory) | 12,000 | 78,000 (plus the 400 of the burst) | one 256-byte packet per `POST`, kept 600 s: 130 × 600. That is 3.1 % of the 2,500,000 packet cap (0.5 % before), so it takes 32 addresses to fill the cap (209 before), each using at least 157 tags (the cap per tag is 500). Memory per packet is in "What it stores": 78,000 packets of 256 bytes are about 45 MB counted by Node (319 bytes of heap and 256 of bytes each) and about 60 MB of process memory. |
| Crowd reports | 1,000 tokens/s, so 180,000 live (the 180 s lifetime) | 6,500 tokens/s: the 200,000 token cap is full after 31 s, then every token is replaced every 31 s | 50 reports per request. Memory does not grow with the rate (the cap bounds it: about 62 MB of heap, measured 308 bytes per token), but one address can now evict every honest token, so counts at the venue read low or are replaced by invented ones. `FF_MIN_COUNT` hides small counts from honest queries, not from an attacker (see below). |
| Egress | 3.5 MB/s (28 Mbit/s) | 22.6 MB/s (180 Mbit/s) | a `GET` on a tag with 500 packets of 256 bytes is 173.5 kB (measured); 130 × 173.5 kB. The attacker has to fill one tag first, which costs 500 `POST`s. |
| CPU | about 1 to 2 % of a core | about 8 to 10 % of a core | measured with the limit off, 16 keep-alive connections, one Mac core shared with other work: a full tag `GET` 1,790 requests per second, a crowd report of 50 cells 1,630, a cells query of radius 40 1,350. 130 / 1,350 = 9.6 %. A smaller host core can be 2 to 3 times slower. |
| Tag flush | 20 packets/s into one tag: a real packet survives 500 / 20 = 25 s; it took about 6 addresses to get it under 5 s | 130 packets/s into one tag: survival 500 / 130 = 3.85 s, shorter than the 5 s fetch interval, so a targeted group loses about 20 % of its internet positions and the longest gap grows to 15 to 17.5 s (decision 54 wants 15 s). One address was enough | the store keeps 500 packets per tag and drops the oldest, and `POST` needs only the API key and the tag. Fixed by the per-(address, tag) bucket below: 10/s, so 500 / 10 = 50 s survival from one address. |

Not changed: every other cap (packets, tags, tokens, places, announcements), the body limits and the 600 s and 180 s lifetimes. There is no bucket per group tag alone: it would refuse a group's own fetches and publishes in a dense crowd (phones publish every 7 s, decision 54) and would let one address keep a group off the relay. The bucket below is per address and tag, so it does neither.

### Tag flush: the bucket per (client address, tag)

`POST /v1/groups/{tag}/packets` also takes a token from a bucket per (client address, tag), after the per-address bucket, the API key and the tag format checks. `GET` and every other route do not use it. It refills at `FF_TAG_RATE_PER_SEC` (default 10) up to `FF_TAG_RATE_BURST` (default 40); an empty bucket gives 429 with `Retry-After`. It is spent only by a packet that adds an entry to the group. A copy of a stored packet (same bytes, bridged or not) and the sender's own copy replacing a bridged one (decision 57) cost nothing, because they do not push any other packet out of the 500.

Sizing, from the app constants (`FriendFinderConfiguration.internetSendInterval` = 7 s, `InternetCourierConfig.bridgePositionMinInterval` = 10 s per sender, `bridgeRatePerGroupPerSecond` = 2):

- A group of 20 phones behind one address, all with internet and all hearing each other. Each phone publishes its own position every 7 s: 1/7 = 0.14 posts/s. Each phone also bridges each of the 19 others at most once per 10 s: 1.9 posts/s, under the 2/s group cap of the bridge. Posts per second reaching the server: 20 × (0.14 + 1.9) = 41. That is what the per-address bucket (130/s) must carry, and does.
- What the new bucket counts is smaller: each position is new to the group once, however many phones post a copy of it. 20 phones / 7 s = 2.86 new packets per second.
- The default has 3 times that and more: 3 × 2.86 = 8.6, so 10 per second (3.5 times). The burst of 40 is 20 phones posting at the same instant plus as many again, 4 s of the rate.
- Charging every post instead would need 3 × 41 = 123 per second, and then a flood would survive only 500 / 123 = 4.1 s, no better than the 3.85 s above. Not charging copies is what makes a limit of 10 possible.

What one address can do now: at most 10 new packets per second into one tag (40 at the start), so a real packet survives 500 / 10 = 50 s, ten times the 5 s fetch interval and more than three times the 15 s of decision 54. It takes 11 addresses to bring the survival under 5 s (500 / (11 × 10) = 4.5 s), against 1 address at 130/s and about 6 at the old 20/s. The cost of a flood across tags is unchanged: 130 per second per address, so 13 tags at 10/s each.

Memory: the buckets are a second `RateLimiter` (the class of the per-address buckets), keyed `<address or IPv6 /64>|<tag>`. Like the per-address map it holds at most 100,000 entries (the least recently used goes first, which can only give someone a full bucket) and `sweep()` forgets buckets that have refilled. At about 200 bytes an entry that is at most 20 MB.

Not covered: an attacker behind the SAME address as the group (same Wi-Fi, same NAT) shares the group's bucket there and can use up its 10 per second, so that group's own new packets from that address are refused (they still reach friends over Bluetooth; other addresses and the stored packets are not affected). The `FF_RATE_*` and `FF_TAG_RATE_*` limits are per address, so a flood from many addresses is not stopped by either; the 500 packets per tag remains the cap. A venue where more than 20 phones of one group share an address and all hear each other still needs 3 new packets per second per 20 phones; scale `FF_TAG_RATE_PER_SEC` with the group size (3 × size / 7).

If a venue has no shared address worth serving, lower `FF_RATE_PER_SEC` (for example back to 20): the table above scales linearly.

## API, version 1

All paths are under a base URL. JSON is UTF-8. No cookies, no accounts.

- `GET /healthz` -> 200 `{"ok":true}`
- `POST /v1/groups/{tag}/packets`: body is the raw packet bytes (`Content-Type: application/octet-stream`), 1 to 256 bytes; `{tag}` is exactly 16 lowercase hex characters. -> 204. The server stores the bytes with its own receive time.
- `GET /v1/groups/{tag}/packets?since=<unix milliseconds>` -> 200 `{"now":<server unix ms>,"packets":["<standard base64>", ...]}`: packets of that tag received at or after `since`, oldest first, at most 500. A missing or bad `since` means now minus 600 s.
- `POST /v1/crowd/reports`: JSON `{"v":1,"reports":[{"cell":"<row>:<col>","token":"<32 lowercase hex>"}, ...]}` with 1 to 50 reports -> 204. `cell` matches `^-?[0-9]{1,7}:-?[0-9]{1,8}$`. A report means: the anonymous phone that currently calls itself `token` is in grid cell `cell` now.
- `GET /v1/crowd/cells?row=<int>&col=<int>&radius=<int 1..40>` -> 200 `{"now":<ms>,"windowSeconds":180,"total":<int>,"cells":[{"cell":"<row>:<col>","count":<int>}, ...]}`: for the square of cells from row-radius..row+radius and col-radius..col+radius: `cells` lists each cell in the square whose count of distinct tokens (latest report at most 180 s old) is at least `FF_MIN_COUNT`, count descending, and `total` is the sum of the counts of the cells listed, so it never includes a cell below the minimum.
- Errors: 400 malformed, 401 missing or wrong key, 403 bad signature or organizer token, 404 unknown path, 405 wrong method, 409 limit reached, 413 body too large, 429 rate limited (with `Retry-After` seconds), 500 `storage` (a place or announcement change could not be saved to the data file and was not applied); body `{"error":"<short word>"}`.
- If the server was started with an API key, every request except `/healthz` must carry the header `X-FF-Key` with that value.

Details this server settles where the text above leaves room:

- A tag holds at most 500 packets and a response returns at most 500, oldest first. A packet that was stored before in the last 600 s under the same tag (ignoring the bridged flag) is not stored again.
- A packet received in the same millisecond as `now` can come back again when the next request uses `since=now`; clients should drop duplicates.
- Cells are returned in canonical form (`"-0:007"` is stored and returned as `"0:7"`). Equal counts are ordered by row, then column.
- A wrong method on a known path gives 405 `{"error":"method"}` with an `Allow` header. A body that is not complete within 10 s gives 408 `{"error":"timeout"}` and the connection is closed. An unexpected server fault gives 500 `{"error":"internal"}`. A change to places or announcements that cannot be written to `FF_DATA_FILE` gives 500 `{"error":"storage"}` and is not applied (`PUT`/`DELETE /v1/places/{id}`, `POST /v1/announcements`).
- The API key is checked before routing, so without the key an unknown path gives 401, not 404.
- A batch of reports is checked as a whole: if any report is malformed, none is stored.

## Organizer credentials

The organizer holds a secret text, the organizer code. HKDF-SHA256 over the UTF-8 bytes of the code, with an empty salt and 32 output bytes, gives:

- with info `friendfinder/v1/organizer/sign`: the 32-byte Ed25519 private key seed. Its 32-byte public key, as 64 lowercase hex characters, goes into every app build and into `FF_ORGANIZER_PUBKEY`.
- with info `friendfinder/v1/organizer/backend`: 32 bytes, as 64 lowercase hex characters, sent in the `X-FF-Organizer` header of organizer-only requests and set as `FF_ORGANIZER_TOKEN`.

`tools/organizer-keys.js` does the derivation:

```sh
node tools/organizer-keys.js --new          # new random code, with its public key and token
node tools/organizer-keys.js <code>         # public key and token of an existing code
node tools/organizer-keys.js --sign <code> <kind 0-3> <validMinutes> <text>
                                            # JSON array of the base64 parts of a signed announcement
```

A new code is 32 characters from `23456789ABCDEFGHJKLMNPQRSTUVWXYZ` (no 0, 1, I, O) in groups of 4 separated by dashes, 160 random bits. The code is case-sensitive and is used exactly as printed, dashes included. Whoever has it can sign announcements and manage places, so it stays with the organizer; the server and the apps only ever get the public key, and the server the token.

### Test vectors

Computed independently with Python's `hashlib` and `hmac` and a reference Ed25519 (RFC 8032), and checked by `test/announcements.test.js`:

| | |
|---|---|
| code | `test-organizer-code-0001` |
| signing seed | `14862c0395a2900ce04237f77d5672a2eb605e1c01eebc83241c918cc3b635da` |
| public key | `bf54d351f14f3a90bf7f1337de50454ccf7fa297583f3caf199d2ea1a3a96408` |
| backend token | `81c51c83fce580c2e839ef6b15213c4f3efb8082806ab71c1e6cc5108613a9eb` |

A signed one-part announcement with that code: ID `0102030405060708`, issuedAt `1765540800`, validMinutes `90`, kind `1`, text `Headliner moved to 23:30`. The part, in hex (Ed25519 signatures are deterministic, so any correct implementation produces exactly these bytes):

```
010102030405060708693c03c0005a010118486561646c696e6572206d6f76656420746f2032333a3330
918a4c3caae3045ec2bd96c32ca1d83f07169b3b47b9c75bfde1057a969be5b566db6623b7dee6a0
03fecf646d652751923314b9753e2b2b7937622d7236b20a
```

## Announcements

An announcement is 1 to 4 parts. Each part is signed on its own so that a phone can check and relay a part without the others. All integers are big-endian.

| Offset | Bytes | Field |
|---|---|---|
| 0 | 1 | version = 1 |
| 1 | 8 | announcement ID (random, the same in every part) |
| 9 | 4 | issuedAt, seconds since the Unix epoch |
| 13 | 2 | validMinutes, 1...1440 |
| 15 | 1 | kind: 0 information, 1 schedule change, 2 weather, 3 urgent |
| 16 | 1 | high nibble: part index (0-based); low nibble: part count (1...4) |
| 17 | 1 | textLength, 0...76 |
| 18 | textLength | this part's slice of the UTF-8 text |
| 18+textLength | 64 | Ed25519 signature over the ASCII bytes of `friendfinder/v1/announcement` followed by bytes 0 ..< 18+textLength of this part |

A part is 82 to 158 bytes. The full text is the slices joined in index order and must be valid UTF-8 of at most 304 bytes; the sender cuts between characters. An announcement is valid from issuedAt (up to 120 s in the future is accepted) until issuedAt + validMinutes × 60 (at that instant it has expired). All parts of one announcement carry the same ID, issuedAt, validMinutes, kind and part count.

- `GET /v1/announcements` -> 200 `{"now":<ms>,"announcements":[{"id":"<16 hex>","parts":["<base64 of one signed part>", ...]}]}`: every stored announcement that is valid now, newest issuedAt first, parts in index order.
- `POST /v1/announcements`: JSON `{"parts":["<base64>", ...]}` with the complete set of 1 to 4 parts of one announcement, in any order -> 204. No organizer header is needed: the signatures are the proof. Posting an ID that is already stored is a no-op 204.

The server checks, in this order, and answers with the first failure:

1. the body (400 `json`, `parts`, `too_many_parts`; 413 over 4 KiB);
2. each part's encoding and layout (400 `part_encoding`, `part_size`, `part_version`, `part_validity`, `part_kind`, `part_index`);
3. each part's signature with `FF_ORGANIZER_PUBKEY` (403 `signature`);
4. the set: one ID (400 `mixed_ids`), identical headers (400 `inconsistent`), each index once (400 `duplicate_part`), every part present (400 `incomplete`);
5. the joined text (400 `text`: not UTF-8);
6. the time (400 `future`: issued more than 120 s ahead; 400 `expired`).

Only the joined text has to be valid UTF-8; the server does not reject a set whose slices are cut inside a character if they join correctly.

## Places and the organizer dashboard

- `GET /v1/places` -> 200 `{"now":<ms>,"total":<int>,"places":[{"id":"<16 hex>","name":"...","category":"...","lat":<number>,"lon":<number>,"radiusM":<int>,"cells":["<row>:<col>", ...],"count":<int>}]}`. `total` is the number of distinct crowd tokens active anywhere (latest report at most 180 s old). A place's `count` is the number of active tokens whose latest cell is one of the place's cells, and is reported as 0 when it is below `FF_MIN_COUNT`. Places are ordered by name, then ID. Public: no organizer header, and it works without the organizer configuration.
- `PUT /v1/places/{id}` (organizer): JSON `{"name":"...","category":"...","lat":<number>,"lon":<number>,"radiusM":<int>,"cells":["<row>:<col>", ...]}` -> 204, creating or replacing. `{id}` is 16 lowercase hex chosen by the client. `name` is 1 to 60 characters (Unicode code points), not only spaces, no control characters; `category` is one of `restaurant`, `bar`, `stage`, `entrance`, `toilets`, `medical`, `other`; `lat` -90...90 and `lon` -180...180 are JSON numbers; `radiusM` is an integer 10...500; `cells` has 1 to 400 cell IDs in the crowd format (stored canonical, duplicates dropped). Other fields are ignored. A bad field gives 400 with the field's name as the error word (`name`, `category`, `lat`, `lon`, `radius`, `cells`, `cell`, `id`). A 201st place gives 409 `too_many_places`.
- `DELETE /v1/places/{id}` (organizer) -> 204, also when there was no such place.
- `GET /v1/stats` (organizer) -> 200 `{"now":<ms>,"activeTokens":<int>,"occupiedCells":<int>,"activeGroups":<int>,"storedPackets":<int>,"places":<int>,"announcements":<int>,"history":[{"t":<ms>,"activeTokens":<int>}, ...]}`. `activeTokens` is the same number as `total` in `GET /v1/places`; `occupiedCells` is the number of cells with at least one active token; `activeGroups` the number of group tags with a packet in the last 600 s; `storedPackets` the packets held; `announcements` the ones valid now. `history` has one sample per minute for the last 60 minutes, oldest first; `t` is the start of the minute and the value is the active-token count when the minute was first sampled (the periodic sweep samples every 5 s, a stats request also samples). A minute in which the server was not running has no sample.

Organizer-only requests carry `X-FF-Organizer: <backend token>`. The header is compared with `FF_ORGANIZER_TOKEN` in constant time (both are hashed with SHA-256 first, so the length does not leak either). A missing or wrong header gives 403 `forbidden`; without `FF_ORGANIZER_PUBKEY` or `FF_ORGANIZER_TOKEN` these routes give 503 `disabled`. The method is checked first (405), then 503, then 403, then the ID and the body. If `FF_API_KEY` is set, these requests need `X-FF-Key` as well.

## What the organizer can and cannot learn

The organizer, through the dashboard routes, learns:

- the total number of phones sharing crowd data at the venue right now, and the same total per minute over the last hour;
- how many cells are occupied, and the count in each place (and, through `/v1/crowd/cells`, in each cell) when it is at or above `FF_MIN_COUNT`;
- how many groups have been active in the last 10 minutes and how many packets are stored.

`total` in `/v1/crowd/cells` only adds up cells at or above `FF_MIN_COUNT`, so overlapping queries cannot be subtracted to reveal a smaller cell. A client that posts fake reports into a cell can still raise it above the minimum, so `FF_MIN_COUNT` hides small counts from honest queries but is not a guarantee against an active attacker.

The organizer never learns who anyone is, which phones belong to a group or how many members a group has, or any individual position: positions travel only inside packets encrypted for the group, and crowd data is a count of anonymous tokens per 50 m cell. The organizer token gives no access to packets beyond what any client already has (opaque bytes under a tag).

## What an operator can and cannot learn

An operator (or anyone with access to the running process or the network in front of it) can learn:

- the addresses of the phones and the timing of their requests (from the proxy or network, since this server logs nothing);
- the group tags, and so which addresses post to or poll the same tag;
- for each crowd token, its cells for as long as the token lives (ten minutes), which is a coarse 50 m track of an anonymous phone over that time.

They cannot learn names, positions inside packets (those are encrypted end to end), or group membership beyond what the tags and addresses reveal.

The operator also sees everything the organizer sees, plus the places and announcements themselves (those are public to every phone anyway). Without the organizer code the operator cannot sign an announcement.

## Checking it is alive

```sh
curl -s http://<host>:8787/healthz
```

It answers `{"ok":true}` with status 200, needs no key and is not rate limited. The Docker image runs the same check as its health check.

## Run it for a demo

On a laptop, exposed to the phones through a tunnel. The organizer code below is printed once; keep it, it is the only way to sign announcements for this public key.

```sh
cd backend
node tools/organizer-keys.js --new
# code:        XXXX-XXXX-XXXX-XXXX-XXXX-XXXX-XXXX-XXXX
# public key:  <64 hex>
# token:       <64 hex>

FF_ORGANIZER_PUBKEY=<public key> \
FF_ORGANIZER_TOKEN=<token> \
FF_DATA_FILE="$PWD/demo-data.json" \
FF_MIN_COUNT=1 \
FF_TRUST_PROXY=1 \
PORT=8788 HOST=127.0.0.1 \
node server.js
```

`FF_MIN_COUNT=1` shows places and cells with a single phone, which a demo with a few phones needs. In another terminal, expose it (a Cloudflare quick tunnel needs no account):

```sh
cloudflared tunnel --url http://127.0.0.1:8788
```

It prints an `https://<random>.trycloudflare.com` address; that is the base URL for the app. Binding to `127.0.0.1` with `FF_TRUST_PROXY=1` means every request comes through the tunnel, so the `CF-Connecting-IP` header can be trusted for rate limiting. The app builds need the same public key.

Trying it with curl (`B` is the base URL, `TOKEN` the token):

```sh
PARTS=$(node tools/organizer-keys.js --sign '<code>' 1 90 'Headliner moved to 23:30')
curl -s -X POST -H 'Content-Type: application/json' --data "{\"parts\":$PARTS}" "$B/v1/announcements" -w '%{http_code}\n'
curl -s "$B/v1/announcements"
curl -s -X PUT -H "X-FF-Organizer: $TOKEN" -H 'Content-Type: application/json' \
  --data '{"name":"Food Court","category":"restaurant","lat":44.43,"lon":26.1,"radiusM":40,"cells":["100:200","100:201"]}' \
  "$B/v1/places/0123456789abcdef" -w '%{http_code}\n'
curl -s "$B/v1/places"
curl -s -H "X-FF-Organizer: $TOKEN" "$B/v1/stats"
```

A quick tunnel's address changes every time it starts, and anyone who learns it can reach the server; for more than a test, host it at a stable address as below.

## Hosting it

`deploy/` holds a Docker Compose project: the backend, and Caddy in front of it for TLS. iOS refuses plain HTTP to a public address, so the apps need an `https://` base URL, and a certificate needs a DNS name; Caddy requests and renews the certificate by itself.

What the host needs: Docker with the Compose plugin, a DNS name pointing at it, and ports 80 and 443 reachable from the internet (on Oracle Cloud that is both the subnet's security list and the instance's own iptables rules).

```sh
# on your machine: copy this folder to the host
COPYFILE_DISABLE=1 tar -C backend --exclude node_modules --exclude 'deploy/.env' -cf - . \
  | ssh <user>@<host> 'mkdir -p /opt/findme/backend && tar -C /opt/findme/backend -xf -'

# on the host
cd /opt/findme/backend/deploy
cp .env.example .env && chmod 600 .env     # then fill it in, see the comments inside
docker compose up -d --build
curl -s https://<name>/healthz             # {"ok":true}
```

To update, copy the folder again (the host's `deploy/.env` is not overwritten) and run `docker compose up -d --build` again. Places and unexpired announcements live in the `backend-data` volume and survive it; packets, crowd reports and the stats history are in memory and start empty. `docker compose down` stops everything and keeps the volumes; `docker compose down -v` also deletes the places, the announcements and the certificate.

How the pieces fit:

- The backend's port is not published on the host, so every request comes through Caddy, and `FF_TRUST_PROXY=1` is safe. Caddy sets `X-Forwarded-For` to the real peer and the Caddyfile drops `CF-Connecting-IP`, which the backend would otherwise prefer and a client could forge to dodge rate limiting.
- `FF_API_KEY` is in every app build, so it keeps out scanners, not a determined client. The organizer token and the signatures are what protect places and announcements.
- The apps need three values from this host: the base URL, the API key and the organizer public key (`FF_BACKEND_URL`, `FF_BACKEND_KEY`, `FF_ORGANIZER_PUBKEY` in `FriendFinderDemo/Config/Local.xcconfig`).
- `FF_MIN_COUNT=1` suits a test with a few phones. For an event use 3 or more, so that a count never describes one phone.

The demo instance runs this way at `https://findme-nibiru.duckdns.org` (see `docs/NEXT_STEPS.md`).
