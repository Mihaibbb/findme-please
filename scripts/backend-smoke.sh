#!/bin/bash
# End-to-end check of the self-hosted backend, on this machine only (127.0.0.1).
#
# Starts backend/server.js on a free port with FF_MIN_COUNT=1, then two ffnode processes
# without Bluetooth (--no-bluetooth) on that backend, in one group (A creates it, B joins
# with A's invite), both sharing crowd density. Passes when each node sees the other as a
# friend with source "internet" and each reports a crowd event with total 2.
#
# Needs node (20 or later), python3 and swift. Never touches Bluetooth or any device.
#
# Usage: scripts/backend-smoke.sh [duration seconds, default 45]
# Set FF_SMOKE_KEEP=1 to keep the JSON output of both nodes (the path is printed).
set -euo pipefail

root="$(cd "$(dirname "$0")/.." && pwd)"
duration="${1:-45}"
work="$(mktemp -d "${TMPDIR:-/tmp}/ff-backend-smoke.XXXXXX")"
backend_pid=""
node_a_pid=""
node_b_pid=""

cleanup() {
  for pid in "$node_a_pid" "$node_b_pid" "$backend_pid"; do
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

echo "building ffnode..."
(cd "$root/Tools/ffnode" && swift build >/dev/null)
ffnode="$(cd "$root/Tools/ffnode" && swift build --show-bin-path)/ffnode"

port="$(python3 -I -c 'import socket; s = socket.socket(); s.bind(("127.0.0.1", 0)); print(s.getsockname()[1]); s.close()')"
base="http://127.0.0.1:$port"

PORT="$port" HOST=127.0.0.1 FF_MIN_COUNT=1 node "$root/backend/server.js" >"$work/backend.log" 2>&1 &
backend_pid=$!
for _ in $(seq 1 50); do
  if curl -fsS "$base/healthz" >/dev/null 2>&1; then break; fi
  sleep 0.1
done
curl -fsS "$base/healthz" >/dev/null || { echo "backend did not start"; cat "$work/backend.log"; exit 1; }
echo "backend up on port $port"

"$ffnode" run --name SmokeA --create --no-bluetooth --backend "$base" --crowd-share \
  --duration "$((duration + 3))" >"$work/a.jsonl" 2>"$work/a.err" &
node_a_pid=$!

invite=""
for _ in $(seq 1 100); do
  invite="$(python3 -I -c '
import json, sys
for line in open(sys.argv[1]):
    try:
        event = json.loads(line)
    except ValueError:
        continue
    if event.get("event") == "invite":
        print(event["text"])
        break
' "$work/a.jsonl")"
  if [[ -n "$invite" ]]; then break; fi
  sleep 0.1
done
[[ -n "$invite" ]] || { echo "node A printed no invite"; cat "$work/a.err"; exit 1; }

"$ffnode" run --name SmokeB --join "$invite" --no-bluetooth --backend "$base" --crowd-share \
  --duration "$duration" >"$work/b.jsonl" 2>"$work/b.err" &
node_b_pid=$!

status=0
wait "$node_a_pid" || status=$?
node_a_pid=""
wait "$node_b_pid" || status=$?
node_b_pid=""
if [[ "$status" -ne 0 ]]; then
  echo "an ffnode exited with status $status"
fi

python3 -I - "$work/a.jsonl" "$work/b.jsonl" <<'PY'
import json, sys

def events(path):
    out = []
    for line in open(path):
        try:
            out.append(json.loads(line))
        except ValueError:
            pass
    return out

ok = True
nodes = {"A": events(sys.argv[1]), "B": events(sys.argv[2])}
member = {name: next(e["memberId"] for e in evs if e["event"] == "started") for name, evs in nodes.items()}
for name, evs in nodes.items():
    other = member["B" if name == "A" else "A"]
    friends = [e for e in evs if e["event"] == "friend" and e["memberId"] == other]
    internet = [e for e in friends if e["source"] == "internet"]
    crowd = [e for e in evs if e["event"] == "crowd"]
    total2 = [e for e in crowd if e["total"] == 2]
    summary = next((e for e in evs if e["event"] == "summary"), None)
    if internet:
        print(f"{name} friend: " + json.dumps(internet[0], separators=(",", ":")))
    if total2:
        print(f"{name} crowd: " + json.dumps(total2[0], separators=(",", ":")))
    if summary:
        print(f"{name} summary: packetsAccepted={summary['packetsAccepted']} exitCode={summary['exitCode']}")
    if not internet:
        print(f"FAIL: {name} never saw the other node as a friend over the internet")
        ok = False
    if not total2:
        print(f"FAIL: {name} reported no crowd event with total 2 (saw totals {[e['total'] for e in crowd]})")
        ok = False
print("PASS" if ok else "FAIL")
sys.exit(0 if ok else 1)
PY

[[ "$status" -eq 0 ]]
