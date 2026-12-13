#!/bin/bash
# Fails when a copy of the Regie's analytics code in the app differs from its original.
# The copies live in FriendFinderDemo/Sources/Organizer/Regie/Data and carry one extra first
# line (a comment naming the original), which is ignored here. The demo data file is copied
# byte for byte.
#
# Usage: scripts/check-regie-copy.sh
set -euo pipefail

root="$(cd "$(dirname "$0")/.." && pwd)"
original="$root/Tools/regie/Sources/RegieCore"
copy="$root/FriendFinderDemo/Sources/Organizer/Regie/Data"
status=0

for name in AnalyticsDataset AnalyticsStrings CampaignCounts Coherence DayDerived Privacy; do
  if ! tail -n +2 "$copy/$name.swift" | cmp -s - "$original/Analytics/$name.swift"; then
    echo "DIFFERS: $name.swift"
    status=1
  fi
done
if ! cmp -s "$copy/demo-nibiru-3-zile.json" "$original/Resources/demo-nibiru-3-zile.json"; then
  echo "DIFFERS: demo-nibiru-3-zile.json"
  status=1
fi
[ "$status" -eq 0 ] && echo "The copies match their originals."
exit "$status"
