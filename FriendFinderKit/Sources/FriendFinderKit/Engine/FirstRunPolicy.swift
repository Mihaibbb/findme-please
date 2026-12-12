import Foundation
import Security

/// What to do with the stored group state at the first load of a launch.
///
/// Keychain items outlive the app, `UserDefaults` do not, so a "first run" flag kept in
/// `UserDefaults` tells a fresh install (flag absent) from an update (flag present). A fresh
/// install starts with no group; an update keeps it.
enum FirstRunAction: Equatable, Sendable {
    /// The flag is set: an update or an ordinary launch. Keep everything.
    case keepStoredState
    /// The flag looks absent, but protected data is unavailable (before the first unlock after
    /// a boot `UserDefaults` can read as empty): do nothing, leave the flag unset, and decide
    /// again at the next launch.
    case waitForUnlock
    /// Fresh install: erase what the Keychain kept from an earlier install, then set the flag.
    case eraseStoredState

    /// The whole decision, with no side effects.
    static func decide(flagPresent: Bool, protectedDataAvailable: Bool) -> FirstRunAction {
        if flagPresent { return .keepStoredState }
        return protectedDataAvailable ? .eraseStoredState : .waitForUnlock
    }

    /// Whether the erase is done: it deleted the items or there were none. Any other status
    /// means the old state may still be there, so the flag must stay unset.
    static func eraseSucceeded(_ status: OSStatus) -> Bool {
        status == errSecSuccess || status == errSecItemNotFound
    }
}
