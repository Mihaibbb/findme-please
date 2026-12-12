# ffnode

A macOS command-line test node. It runs the real `FriendFinderEngine` and the real
CoreBluetooth link layer (central and peripheral roles on one Bluetooth queue, as
`FriendFinderFactory` builds them) on this Mac, so one iPhone running the demo app can be
tested end to end without a second phone. It is a test tool, not part of the product.

Stand-ins: a fixed location (a fix every second at `--lat/--lon`, current time, 5 m
accuracy, authorization always), a static host (battery 100, always active), and an
in-memory or JSON-file group store.

## Build and run

    cd Tools/ffnode
    swift build                      # debug only: the tool uses @testable import
    swift run ffnode run --name MacNode --create --duration 60
    swift run ffnode run --name MacNode --join 'ffk1:...'

    ffnode run --name <text> (--create | --join <ffk1:...>) [--lat <deg> --lon <deg>]
               [--duration <seconds>] [--state <file>] [--pause-after <seconds>] [--quiet-ms <n>]

- `--lat/--lon`: the node's fixed point. Default 44.4268, 26.1025 (a public square in Bucharest).
- `--duration`: stop after this many seconds. Default: run until Ctrl-C (SIGINT) or SIGTERM.
- `--state <file>`: keep the engine state (group key, member ID, name) as JSON in this file
  (mode 0600). With a stored group, `--create`/`--join` may be left out and the node
  resumes the same group with the same member ID. `--create` or `--join` together with a
  state file replace the stored group (new member ID); a note goes to stderr. Each run
  resets sharing to on, so a pause from an earlier run does not carry over.
- `--pause-after N`: after N seconds call `setSharing(false, until: nil)`; the phone should
  then show this node as paused.
- `--quiet-ms N`: a gap between accepted packets longer than N ms is flagged `quiet` and
  counted in the summary. Default 10000.

Exit code: 0 when at least one packet was accepted, 2 when Bluetooth never became ready,
3 when no packet was accepted, 64 on a usage error or invalid invite.

## Output

One JSON object per line on stdout, flushed per line; every line has `t` (seconds since
start) and `event`. Human-readable notes go to stderr.

| event | meaning |
|---|---|
| `started` | mesh session, whether a group exists, member ID, group tag, where the group came from |
| `invite` | the invite text (`text`), once, after `--create` |
| `bluetooth` | Bluetooth availability changed (`unknown`, `poweredOff`, `unauthorized`, `unsupported`, `ready`) |
| `link` | open link count changed; each link's role, rssi, writeLimit, and whether a neighbour said hello |
| `neighbour` | count of neighbours (links that completed hello) changed |
| `packet` | the engine's accepted-packet counter rose: new `total`, `gap` in seconds since the previous rise, `quiet` |
| `friend` | a friend's state changed: member ID, whether a name is known, whether a coordinate is present, distance in metres from this node's point, fix age, accuracy, battery, source, paused |
| `sharing` | `--pause-after` paused sharing |
| `counters` | every 10 s: mesh frame counters and the engine's group counters |
| `summary` | at exit: run time, packets accepted, max and median gap after the first packet, start of the longest gap, quiet gaps, links seen, friends seen, decrypt failures, whether Bluetooth was ever ready, exit code |

Packets are detected by polling at 5 Hz, so gaps are accurate to about 0.2 s.

## Privacy

The peer is a real phone at its owner's real location. ffnode never prints a friend's
latitude, longitude or display name, nor packet bytes; a friend's position appears only as
a distance from this node's fixed point. The `invite` line and the `--state` file contain
the group key: acceptable only because the group is a throwaway test group. Do not reuse
such a group for real use, and do not commit or share the state file.
