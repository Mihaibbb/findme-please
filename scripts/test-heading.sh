#!/bin/bash
# Runs the angle-series checks of `HeadingFilter` (FriendFinderDemo/Sources/Components/HeadingFilter.swift)
# on a Mac, with plain swiftc: the filter is Foundation only.
#
# Usage: scripts/test-heading.sh [scratch directory]
# Exit status 0 when every check passes. Prints one line per check, with the numbers measured.
# Build output goes to the scratch directory (default: a new one under $TMPDIR).
set -euo pipefail

root="$(cd "$(dirname "$0")/.." && pwd)"
work="${1:-$(mktemp -d "${TMPDIR:-/tmp}/heading-harness.XXXXXX")}"
mkdir -p "$work"
swiftc -O -module-name HeadingHarness \
  "$root/FriendFinderDemo/Sources/Components/HeadingFilter.swift" \
  "$root/scripts/heading-harness/main.swift" \
  -o "$work/heading-harness"
"$work/heading-harness"
