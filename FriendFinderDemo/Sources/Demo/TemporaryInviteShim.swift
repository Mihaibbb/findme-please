import FriendFinderKit
import Foundation

// TEMPORARY: delete when FriendFinderKit provides these.
// Delete this whole file. `DemoFriendFinder` then needs a real way to build an invite
// (`makeDemoInvite`), e.g. the package's own initializer.

/// Same stored properties, in the same order, as `GroupInvite`. Lets the demo build an invite
/// although `GroupInvite.init` is internal to the package.
private struct InviteLayout {
    var groupKey: Data
    var inviterName: String
}

private let demoPrefix = "findme-demo:"

extension GroupInvite {
    /// Placeholder QR text; the real encoding lives in the package.
    public var qrPayload: String { demoPrefix + inviterName }

    /// Accepts only the placeholder text produced by `qrPayload`.
    public init(qrPayload: String) throws {
        guard qrPayload.hasPrefix(demoPrefix) else { throw FriendFinderError.invalidInvite }
        self = makeDemoInvite(inviterName: String(qrPayload.dropFirst(demoPrefix.count)))
    }
}

/// Builds an invite with a dummy key. Demo only.
func makeDemoInvite(inviterName: String) -> GroupInvite {
    unsafeBitCast(InviteLayout(groupKey: Data(count: 32), inviterName: inviterName), to: GroupInvite.self)
}
