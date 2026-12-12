#!/bin/bash
# Runs the FriendFinderKit unit tests on macOS.
#
# With full Xcode selected, `swift test` works as is. With only the Command Line
# Tools, Swift Testing needs explicit framework paths, and its Foundation
# cross-import overlay ships without a module, so overlays are disabled.
#
# Usage: scripts/test.sh [extra `swift test` arguments]
set -euo pipefail

cd "$(dirname "$0")/../FriendFinderKit"

developer_dir="${DEVELOPER_DIR:-$(xcode-select -p)}"

if [[ "$developer_dir" == *CommandLineTools* ]]; then
  frameworks="$developer_dir/Library/Developer/Frameworks"
  exec swift test \
    -Xswiftc -F -Xswiftc "$frameworks" \
    -Xswiftc -Xfrontend -Xswiftc -disable-cross-import-overlays \
    -Xlinker -F -Xlinker "$frameworks" \
    -Xlinker -rpath -Xlinker "$frameworks" \
    "$@"
else
  exec swift test "$@"
fi
