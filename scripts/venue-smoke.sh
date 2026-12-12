#!/bin/bash
# End-to-end check of announcements and places through the self-hosted backend, on this
# machine only (127.0.0.1).
#
# Derives the organizer public key and backend token from a throwaway test code
# (backend/tools/organizer-keys.js), starts backend/server.js on a free port with them and
# FF_MIN_COUNT=1, adds one place with curl and the token, then runs two ffnode processes
# without Bluetooth (--no-bluetooth) on that backend, each in a group of its own:
# - O unlocks organizer mode with the code and, after a few seconds, sends an announcement;
# - A only knows the organizer public key.
# Passes when A prints an `announcement` event with the ID O printed in `announcementSent`,
# and a `places` event with one place. Nothing leaves the machine; Bluetooth is never used.
#
# Needs node (20 or later), python3, curl and swift.
#
# Usage: scripts/venue-smoke.sh [duration seconds, default 45]
# Set FF_SMOKE_KEEP=1 to keep the JSON output of both nodes (the path is printed).
# Set SWIFTPM_CACHE_PATH to pass --cache-path to swift build.
set -euo pipefail

root="$(cd "$(dirname "$0")/.." && pwd)"
duration="${1:-45}"
work="$(mktemp -d "${TMPDIR:-/tmp}/ff-venue-smoke.XXXXXX")"
backend_pid=""
node_a_pid=""
node_o_pid=""
# A throwaway code for this run only; the real organizer code is never used here.
code="SMOKE-TEST-$(python3 -I -c 'import secrets; print(secrets.token_hex(8))')"

cleanup() {
  for pid in "$node_a_pid" "$node_o_pid" "$backend_pid"; do
    if [[ -n "$pid" ]] && kill -0 "$pid" 2>/dev/null; then
      kill "$pid" 2>/dev/null || true
      wait "$pid" 2>/dev/null || true
    fi
  done
  if [[ "${FF_SMOKE_KEEP:-0}" == 1 ]]; then
    echo "output kept in $work"
  else
    rm -rf "$work"
  fi
}
trap cleanup EXIT

cache_args=()
if [[ -n "${SWIFTPM_CACHE_PATH:-}" ]]; then cache_args=(--cache-path "$SWIFTPM_CACHE_PATH"); fi
echo "building ffnode..."
(cd "$root/Tools/ffnode" && swift build ${cache_args[@]+"${cache_args[@]}"} >/dev/null)
ffnode="$(cd "$root/Tools/ffnode" && swift build ${cache_args[@]+"${cache_args[@]}"} --show-bin-path)/ffnode"

keys="$(node "$root/backend/tools/organizer-keys.js" "$code")"
pubkey="$(printf '%s\n' "$keys" | awk '/^public key:/ { print $3 }')"
token="$(printf '%s\n' "$keys" | awk '/^token:/ { print $2 }')"
[[ ${#pubkey} -eq 64 && ${#token} -eq 64 ]] || { echo "could not derive the organizer keys"; exit 1; }

port="$(python3 -I -c 'import socket; s = socket.socket(); s.bind(("127.0.0.1", 0)); print(s.getsockname()[1]); s.close()')"
[[ "$port" != 8787 ]] || { echo "got port 8787, which is in use by someone else; run again"; exit 1; }
base="http://127.0.0.1:$port"

PORT="$port" HOST=127.0.0.1 FF_MIN_COUNT=1 FF_ORGANIZER_PUBKEY="$pubkey" FF_ORGANIZER_TOKEN="$token" \
  node "$root/backend/server.js" >"$work/backend.log" 2>&1 &
backend_pid=$!
for _ in $(seq 1 50); do
  if curl -fsS "$base/healthz" >/dev/null 2>&1; then break; fi
  sleep 0.1
done
curl -fsS "$base/healthz" >/dev/null || { echo "backend did not start"; cat "$work/backend.log"; exit 1; }
echo "backend up on port $port"

place_status="$(curl -s -o /dev/null -w '%{http_code}' -X PUT -H "X-FF-Organizer: $token" \
  -H 'Content-Type: application/json' \
  --data '{"name":"Scena de test","category":"stage","lat":44.4268,"lon":26.1025,"radiusM":40,"cells":["0:0"]}' \
  "$base/v1/places/5e5e5e5e5e5e5e5e")"
[[ "$place_status" == 204 ]] || { echo "saving the test place answered $place_status"; exit 1; }

"$ffnode" run --name SmokeA --create --no-bluetooth --backend "$base" --organizer-pubkey "$pubkey" \
  --duration "$duration" >"$work/a.jsonl" 2>"$work/a.err" &
node_a_pid=$!
"$ffnode" run --name SmokeO --create --no-bluetooth --backend "$base" --organizer-pubkey "$pubkey" \
  --organizer-code "$code" --announce "Anunt de test: scena se deschide la 20:00" --announce-after 5 \
  --announce-kind 1 --duration "$duration" >"$work/o.jsonl" 2>"$work/o.err" &
node_o_pid=$!

# Exit codes are not checked: nodes in groups of one accept no packet and exit with 3.
wait "$node_a_pid" || true
node_a_pid=""
wait "$node_o_pid" || true
node_o_pid=""

if grep -qF "$code" "$work/a.jsonl" "$work/o.jsonl" "$work/a.err" "$work/o.err" "$work/backend.log"; then
  echo "FAIL: the organizer code appears in the output"
  exit 1
fi

python3 -I - "$work/a.jsonl" "$work/o.jsonl" <<'PY'
import json, sys

def events(path):
    out = []
    for line in open(path):
        try:
            out.append(json.loads(line))
        except ValueError:
            pass
    return out

def show(label, event):
    print(f"{label}: " + json.dumps(event, separators=(",", ":"), ensure_ascii=False))

a, o = events(sys.argv[1]), events(sys.argv[2])
ok = True
started_a = next((e for e in a if e["event"] == "started"), None)
started_o = next((e for e in o if e["event"] == "started"), None)
if started_o:
    show("O started", started_o)
if started_a:
    show("A started", started_a)
sent = next((e for e in o if e["event"] == "announcementSent"), None)
received = [e for e in a if e["event"] == "announcement"]
places = [e for e in a if e["event"] == "places"]
if sent:
    show("O sent", sent)
else:
    print("FAIL: O sent no announcement " + json.dumps([e for e in o if e["event"] == "announcementFailed"]))
    ok = False
if not (started_o and started_o.get("organizer")):
    print("FAIL: O is not in organizer mode")
    ok = False
if started_a and started_a.get("organizer"):
    print("FAIL: A is in organizer mode")
    ok = False
match = [e for e in received if sent and e["id"] == sent["id"]]
if match:
    show("A received", match[0])
    if "text" in match[0]:
        print("FAIL: the text was printed without --show-text")
        ok = False
    if len(received) != 1:
        print(f"FAIL: A printed {len(received)} announcement events")
        ok = False
else:
    print("FAIL: A printed no announcement event with O's ID")
    ok = False
one_place = [e for e in places if e["count"] == 1]
if one_place:
    show("A places", one_place[0])
else:
    print("FAIL: A printed no places event with one place")
    ok = False
print("PASS" if ok else "FAIL")
sys.exit(0 if ok else 1)
PY
