# ffnode

A macOS command-line test node. It runs the real `FriendFinderEngine` and the real
CoreBluetooth link layer (central and peripheral roles on one Bluetooth queue, as
`FriendFinderFactory` builds them) on this Mac, so one iPhone running the demo app can be
tested end to end without a second phone. It is a test tool, not part of the product.

Stand-ins: a fixed location (a fix every second at `--lat/--lon`, current time, 5 m
accuracy, authorization always), a static host (battery 100, always active), and an
in-memory or JSON-file group store. With `--internet nostr` the engine also gets the demo's
`NostrInternetTransport` (public Nostr relays), so it publishes, bridges and fetches like the
app; with `--backend <base URL>` it gets our own backend instead (`HTTPInternetTransport`
for packets, `HTTPCrowdService` for crowd density and `HTTPVenueService` for places and
announcements, see backend/README.md); with
`--no-bluetooth` it gets a link layer that reports ready and never has a link, so the node is
internet-only.

## Build and run

    cd Tools/ffnode
    swift build                      # debug only: the tool uses @testable import
    swift run ffnode run --name MacNode --create --duration 60
    swift run ffnode run --name MacNode --join 'ffk1:...'
    swift run ffnode run --name NetNode --join 'ffk1:...' --internet nostr --no-bluetooth
    swift run ffnode run --name NetNode --create --no-bluetooth --backend http://127.0.0.1:8787 --crowd-share
    swift run ffnode run --name Org --create --organizer-code '<code>' --announce 'Scena se deschide la 20:00'

    ffnode run --name <text> (--create | --join <ffk1:...>) [--lat <deg> --lon <deg>]
               [--duration <seconds>] [--state <file>] [--pause-after <seconds>] [--quiet-ms <n>]
               [--internet nostr|none] [--no-bluetooth] [--ping-every <seconds>]
               [--backend <base URL> [--backend-key <text>]] [--crowd-share]
               [--organizer-pubkey <hex>] [--organizer-code <text>]
               [--announce <text> [--announce-after <seconds>] [--announce-kind 0-3]
                [--announce-valid <minutes>]] [--show-text]

- `--lat/--lon`: the node's fixed point. Default 44.4268, 26.1025 (a public square in Bucharest).
- `--duration`: stop after this many seconds. Default: run until Ctrl-C (SIGINT) or SIGTERM.
- `--state <file>`: keep the engine state (group key, member ID, name and, with
  `--organizer-code`, the organizer code) as JSON in this file. The file is created with
  mode 0600 (readable only by you), but the group key and the organizer code are in it in
  plain text: use a throwaway group and a throwaway test code. With a stored group, `--create`/`--join` may be left out and the node
  resumes the same group with the same member ID. `--create` or `--join` together with a
  state file replace the stored group (new member ID); a note goes to stderr. Each run
  resets sharing to on, so a pause from an earlier run does not carry over.
- `--pause-after N`: after N seconds call `setSharing(false, until: nil)`; the phone should
  then show this node as paused.
- `--quiet-ms N`: a gap between accepted packets longer than N ms is flagged `quiet` and
  counted in the summary. Default 10000.
- `--internet nostr|none`: `nostr` carries packets over the public Nostr relays too (real
  network traffic; the relays see this Mac's IP address and the group tag). Default `none`.
- `--ping-every N`: every N seconds (at least 1), ping every known friend ("come to me";
  the engine sends three copies 1.5 s apart). The phone should show one notification per ping.
- `--backend <base URL>`: carry packets over our own backend and fetch crowd counts from it
  (an `http` or `https` URL with a host, for example `http://127.0.0.1:8787`). Cannot be
  combined with `--internet`. The backend sees this Mac's IP address and the group tag.
- `--backend-key <text>`: sent as `X-FF-Key` on every request, for a backend started with
  `FF_API_KEY`. Needs `--backend`. Never printed.
- `--crowd-share`: turn crowd sharing on, so the node reports its grid cell (under a
  random token) to the backend once a minute. Without it, crowd sharing is turned off at
  start, whatever the state file says. Counts are fetched either way with `--backend`.
- `--no-bluetooth`: no Bluetooth at all. The link layer counts as ready, so the exit code
  is never 2.
- `--organizer-pubkey <hex>`: the organizer public key (64 hex characters) the node is
  configured with, as an app build is. Announcements are shown only when signed with it.
  Without it (and without `--organizer-code`) the node shows no announcement but still
  relays the frames over Bluetooth.
- `--organizer-code <text>`: unlock organizer mode with this code. Without
  `--organizer-pubkey`, the node is configured with the code's own public key. A code that
  does not match the key is a usage error (exit 64). The code is never printed, but it is
  visible in the process list: use a throwaway test code, never the real one. Organizer mode
  is locked at start otherwise, whatever the state file says.
- `--announce <text>`: as organizer, send this announcement (1 to 304 UTF-8 bytes) once,
  `--announce-after` seconds after start (default 10), of kind `--announce-kind` (0
  information, 1 schedule change, 2 weather, 3 urgent; default 0), valid for
  `--announce-valid` minutes (default 30). It goes over Bluetooth and, with `--backend`, to
  the backend. Needs `--organizer-code`.
- `--show-text`: print the text of each received announcement. Off by default: the event
  carries only its length.

Exit code: 0 when at least one packet was accepted, 2 when Bluetooth never became ready,
3 when no packet was accepted, 64 on a usage error or invalid invite.

## Backend end-to-end check

`scripts/backend-smoke.sh` (from the repository root) starts `backend/server.js` on a free
port of 127.0.0.1 with `FF_MIN_COUNT=1`, then two nodes with `--no-bluetooth --backend
... --crowd-share` in one group (one creates it, the other joins with the printed invite).
It passes when each node sees the other as a friend with source `internet` and reports a
`crowd` event with `total` 2. Nothing leaves the machine and Bluetooth is never used. It
takes about 50 seconds; `FF_SMOKE_KEEP=1` keeps both nodes' output.

`scripts/venue-smoke.sh` does the same for announcements and places: it derives a public key
and token from a throwaway code (`backend/tools/organizer-keys.js`), starts the backend with
them, saves one place with curl, then runs node O with `--organizer-code ... --announce ...`
and node A with only `--organizer-pubkey`, each in a group of its own. It passes when A
prints an `announcement` event with the ID O printed in `announcementSent`, a `places` event
with the place, and the code appears in no output. About 50 seconds.

## Output

One JSON object per line on stdout, flushed per line; every line has `t` (seconds since
start) and `event`. Human-readable notes go to stderr.

| event | meaning |
|---|---|
| `started` | mesh session, whether a group exists, member ID, group tag, where the group came from, whether Bluetooth is enabled, the internet transport (`none`, `nostr`, `backend`), whether a crowd service exists (`crowdAvailable`), whether crowd sharing is on, whether an organizer key is configured (`announcementsAvailable`), whether a venue service exists (`venueAvailable`), whether organizer mode is unlocked (`organizer`) |
| `invite` | the invite text (`text`), once, after `--create` |
| `bluetooth` | Bluetooth availability changed (`unknown`, `poweredOff`, `unauthorized`, `unsupported`, `ready`) |
| `internet` | with `--internet nostr` or `--backend`: the engine's `internetReachable` changed |
| `link` | open link count changed; each link's role, rssi, writeLimit, and whether a neighbour said hello |
| `neighbour` | count of neighbours (links that completed hello) changed |
| `packet` | the engine's accepted-packet counter rose: new `total`, `gap` in seconds since the previous rise, `quiet` |
| `friend` | a friend's state changed: member ID, whether a name is known, whether a coordinate is present, distance in metres from this node's point, fix age, accuracy, battery, source (`bluetooth`, `bridge`, `internet`), paused |
| `sharing` | `--pause-after` paused sharing |
| `pingSent` | `--ping-every` pinged the known friends (`friends`: how many) |
| `ping` | a friend pinged this node: the sender's member ID (`from`) and how old the ping was (`ageS`); never the name |
| `counters` | every 10 s: mesh frame counters, the engine's group counters, the announcement counters (parts `completed`, `stored`, `duplicates`, `invalid`, `ignoredWithoutKey`, `rejected`, re-send `rounds`, `framesSent`), with `--backend` the venue sync's counters (`null` without), with an internet transport the courier's counters (`reachability`, `published`, `bridged`, `fetched`, `duplicates`, `dropped`, `failures`; `null` without one), `nearbyPhoneCount` (distinct mesh sessions heard in the last 60 s) and, with `--backend`, the crowd reporter's counters (`reportsSent`, `reportFailures`, `fetchesDone`, `fetchFailures`; `null` without) |
| `crowd` | the crowd snapshot changed: `total` phones counted around this node, the number of `cells` listed, and the `top` five cells as cell ID (`row:col`), count and level (`quiet`, `moderate`, `busy`, `packed`) |
| `announcementSent` | `--announce` sent: its `id` (16 hex), `kind` (0–3), `validMinutes`, `textLength` in UTF-8 bytes |
| `announcementFailed` | `--announce` was refused: the `error` case |
| `announcement` | an organizer announcement became complete and verified on this node: `id`, `kind`, `ageS` since it was issued, `textLength`; `text` only with `--show-text`. Not printed for the node's own announcement |
| `places` | the places changed: `count`, `total` phones counted in the venue, and the `top` five as `nameLength`, `category`, `count`, `level`; never a name |
| `summary` | at exit: run time, packets accepted, max and median gap after the first packet, start of the longest gap, quiet gaps, links seen, friends seen, decrypt failures, pings received, announcements received, whether Bluetooth was ever ready, exit code |

Packets are detected by polling at 5 Hz, so gaps are accurate to about 0.2 s.

## Privacy

The peer is a real phone at its owner's real location. ffnode never prints a friend's
latitude, longitude or display name, nor packet bytes; a friend's position appears only as
a distance from this node's fixed point. The `crowd` event prints grid cell IDs: they are the
cells around this node's own fixed, public test point, never a phone's position. The crowd
token and the backend key are never printed, nor is the organizer code or its token. An
announcement's text is printed only with `--show-text`; a place's name never. The `invite` line and the `--state` file contain
the group key: acceptable only because the group is a throwaway test group. With
`--organizer-code`, the `--state` file also holds the organizer code in plain text (it stays
there until a later run without `--organizer-code`): use a throwaway test code, never the real one. Do not
reuse such a group for real use, and do not commit or share the state file.
