#!/bin/bash
# Runs the programme self-checks (the '@p1' parser, the programme as the page computes it, and the
# organizer's encoder) on a Mac, without a simulator and without Xcode's build system.
#
# The app target has no test target. The checks live in the app as DEBUG code (`ProgrammeSelfCheck`,
# `OrganizerProgrammeSelfCheck`) and the files they check are pure: Foundation and the
# announcement type of FriendFinderKit only. This script compiles exactly those files, with the
# `import FriendFinderKit` lines removed and the announcement type of the package compiled in
# the same module, plus two stubs (an empty `Strings` and `hexString`), and runs them.
#
# Usage: scripts/programme-harness.sh [scratch directory]
# Exit status 0 when every check passes. Build output goes to the scratch directory (default: a
# new one under $TMPDIR); nothing is written to the repository.
set -euo pipefail

root="$(cd "$(dirname "$0")/.." && pwd)"
app="$root/FriendFinderDemo/Sources"
work="${1:-$(mktemp -d "${TMPDIR:-/tmp}/programme-harness.XXXXXX")}"
mkdir -p "$work/src"

copy() { # copy FILE: without the package import, which the harness compiles in instead
  sed '/^import FriendFinderKit$/d' "$1" > "$work/src/$(basename "$1")"
}

copy "$root/FriendFinderKit/Sources/FriendFinderKit/API/Announcements.swift"
# `AnnouncementText.shown` reads an offer (`Offer.parse`, WIRE_FORMAT 20), so the offer type is compiled in too.
copy "$root/FriendFinderKit/Sources/FriendFinderKit/Announce/Offer.swift"
copy "$app/App/Programme.swift"
copy "$app/App/Strings+Programme.swift"
copy "$app/Debug/ProgrammeSelfCheck.swift"
for file in AnnouncementBudget OrganizerProgrammeEncoder OrganizerProgrammeSelfCheck OrganizerProgrammeStrings OrganizerPresetText; do
  if [ -f "$app/Organizer/$file.swift" ]; then copy "$app/Organizer/$file.swift"; fi
done

cat > "$work/src/Stubs.swift" <<'SWIFT'
import Foundation
enum Strings {}
extension UInt64 {
    var hexString: String { String(format: "%016llx", self) }
}
SWIFT

cat > "$work/src/main.swift" <<'SWIFT'
import Foundation
var failures = ProgrammeSelfCheck.run()
#if HAS_ORGANIZER_CHECK
failures += OrganizerProgrammeSelfCheck.runPure()
#endif
print(failures == 0 ? "HARNESS PASS" : "HARNESS FAIL: \(failures) failure(s)")
exit(failures == 0 ? 0 : 1)
SWIFT

flags=(-DDEBUG -swift-version 5)
if [ -f "$app/Organizer/OrganizerProgrammeSelfCheck.swift" ]; then flags+=(-DHAS_ORGANIZER_CHECK); fi

xcrun swiftc "${flags[@]}" "$work/src/"*.swift -o "$work/programme-harness"
"$work/programme-harness"
