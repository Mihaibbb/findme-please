import Security
import Testing
@testable import FriendFinderKit

@Suite struct FirstRunPolicyTests {
    @Test func flagPresentKeepsTheStateWhateverProtectedDataSays() {
        #expect(FirstRunAction.decide(flagPresent: true, protectedDataAvailable: true) == .keepStoredState)
        #expect(FirstRunAction.decide(flagPresent: true, protectedDataAvailable: false) == .keepStoredState)
    }

    @Test func absentFlagWithReadableStoreErasesAsOnAFreshInstall() {
        #expect(FirstRunAction.decide(flagPresent: false, protectedDataAvailable: true) == .eraseStoredState)
    }

    @Test func absentFlagWhileProtectedDataIsUnavailableWaits() {
        #expect(FirstRunAction.decide(flagPresent: false, protectedDataAvailable: false) == .waitForUnlock)
    }

    @Test func eraseCountsAsDoneOnlyWhenItemsWereDeletedOrNoneExisted() {
        #expect(FirstRunAction.eraseSucceeded(errSecSuccess))
        #expect(FirstRunAction.eraseSucceeded(errSecItemNotFound))
        #expect(!FirstRunAction.eraseSucceeded(errSecInteractionNotAllowed))
        #expect(!FirstRunAction.eraseSucceeded(errSecMissingEntitlement))
    }
}
