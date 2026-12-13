#!/bin/bash
# Tests the pure part of the map camera (MapFlight: flights, the 3D toggle, telling a pan from
# the app's own moves) with swiftc on the Mac. No simulator, no network.
#
# Usage: scripts/mapflight-harness.sh
set -euo pipefail
root="$(cd "$(dirname "$0")/.." && pwd)"
work="$(mktemp -d "${TMPDIR:-/tmp}/ff-mapflight.XXXXXX")"
trap 'rm -rf "$work"' EXIT
swiftc -o "$work/mapflight" "$root/scripts/mapflight/main.swift" "$root/FriendFinderDemo/Sources/Components/MapFlight.swift"
"$work/mapflight"
