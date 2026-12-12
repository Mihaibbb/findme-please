# Friend Finder backend

A small HTTP service with two jobs:

1. It relays encrypted packets between the phones of a group. Phones post opaque bytes under an 8-byte group tag and fetch the group's recent packets. The server has no key and cannot read them.
2. It counts anonymous phones per map grid cell so the app can show where it is crowded. Phones that opted in report their coarse cell (about 50 m) every minute under a random token that changes every 10 minutes.

Node 20 or later, plain JavaScript, no npm dependencies, no database.

## What it stores

Everything is kept in memory only. Nothing is written to disk, and a restart loses at most ten minutes of data.

- Packets: the bytes, the group tag and the server's receive time. Each packet is deleted after 600 s. At most 2000 packets per tag (the oldest go first) and 5000 tags (the tag that has gone longest without a post goes first).
- Crowd: for each token, only its latest cell and the time of that report, deleted after 180 s. At most 200000 tokens (the oldest go first).
- Rate limiting: a counter per client address, forgotten once it has refilled.

There is no access log. Request lines, tags, cells, tokens and addresses are never logged. Startup prints one line (port, whether a key is set, the proxy setting). Errors print only the error class.

Worst-case memory is bounded by the caps above. With every cap full of 256-byte packets that would be about 2.5 GB, so rate limits and an API key matter on a public host.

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

Behind a reverse proxy or a tunnel (nginx, Caddy, Cloudflare Tunnel and so on), set `FF_TRUST_PROXY=1` so that rate limiting uses the real client address instead of the proxy's. With it on, the address is taken from `CF-Connecting-IP`, or else the first entry of `X-Forwarded-For`. Only turn it on when the server can be reached through the proxy alone; otherwise a client can choose its own address by sending those headers. Terminate TLS at the proxy.

## Environment variables

| Variable | Default | Meaning |
|---|---|---|
| `PORT` | `8787` | Port to listen on. |
| `HOST` | `0.0.0.0` | Address to bind. |
| `FF_API_KEY` | unset | If set, every request except `/healthz` must send it in the `X-FF-Key` header. |
| `FF_MIN_COUNT` | `3` | Cells with fewer phones are left out of `/v1/crowd/cells`. A demo with three phones sets `1`. |
| `FF_TRUST_PROXY` | `0` | `1`: take the client address from `CF-Connecting-IP`, else the first `X-Forwarded-For` entry. |
| `FF_RATE_PER_SEC` | `20` | Requests per second per client address (refill rate). `0` turns limiting off. |
| `FF_RATE_BURST` | `60` | Requests a client can make in a burst. |

Invalid values fall back to the defaults.

## API, version 1

All paths are under a base URL. JSON is UTF-8. No cookies, no accounts.

- `GET /healthz` -> 200 `{"ok":true}`
- `POST /v1/groups/{tag}/packets`: body is the raw packet bytes (`Content-Type: application/octet-stream`), 1 to 256 bytes; `{tag}` is exactly 16 lowercase hex characters. -> 204. The server stores the bytes with its own receive time.
- `GET /v1/groups/{tag}/packets?since=<unix milliseconds>` -> 200 `{"now":<server unix ms>,"packets":["<standard base64>", ...]}`: packets of that tag received at or after `since`, oldest first, at most 500. A missing or bad `since` means now minus 600 s.
- `POST /v1/crowd/reports`: JSON `{"v":1,"reports":[{"cell":"<row>:<col>","token":"<32 lowercase hex>"}, ...]}` with 1 to 50 reports -> 204. `cell` matches `^-?[0-9]{1,7}:-?[0-9]{1,8}$`. A report means: the anonymous phone that currently calls itself `token` is in grid cell `cell` now.
- `GET /v1/crowd/cells?row=<int>&col=<int>&radius=<int 1..40>` -> 200 `{"now":<ms>,"windowSeconds":180,"total":<int>,"cells":[{"cell":"<row>:<col>","count":<int>}, ...]}`: for the square of cells from row-radius..row+radius and col-radius..col+radius: `total` is the number of distinct tokens whose latest report is inside the square and is at most 180 s old; `cells` lists each cell in the square whose count of such tokens is at least `FF_MIN_COUNT`, count descending.
- Errors: 400 malformed, 401 missing or wrong key, 404 unknown path, 413 body too large, 429 rate limited (with `Retry-After` seconds); body `{"error":"<short word>"}`.
- If the server was started with an API key, every request except `/healthz` must carry the header `X-FF-Key` with that value.

Details this server settles where the text above leaves room:

- If more than 500 packets match, the 500 most recent are returned (still oldest first).
- A packet received in the same millisecond as `now` can come back again when the next request uses `since=now`; clients should drop duplicates.
- Cells are returned in canonical form (`"-0:007"` is stored and returned as `"0:7"`). Equal counts are ordered by row, then column.
- A wrong method on a known path gives 405 `{"error":"method"}` with an `Allow` header. A body that is not complete within 10 s gives 408 `{"error":"timeout"}` and the connection is closed. An unexpected server fault gives 500 `{"error":"internal"}`.
- The API key is checked before routing, so without the key an unknown path gives 401, not 404.
- A batch of reports is checked as a whole: if any report is malformed, none is stored.

## What an operator can and cannot learn

An operator (or anyone with access to the running process or the network in front of it) can learn:

- the addresses of the phones and the timing of their requests (from the proxy or network, since this server logs nothing);
- the group tags, and so which addresses post to or poll the same tag;
- for each crowd token, its cells for as long as the token lives (ten minutes), which is a coarse 50 m track of an anonymous phone over that time.

They cannot learn names, positions inside packets (those are encrypted end to end), or group membership beyond what the tags and addresses reveal.

## Checking it is alive

```sh
curl -s http://<host>:8787/healthz
```

It answers `{"ok":true}` with status 200, needs no key and is not rate limited. The Docker image runs the same check as its health check.
