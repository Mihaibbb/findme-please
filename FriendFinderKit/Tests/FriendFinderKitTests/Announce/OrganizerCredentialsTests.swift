import Foundation
import Testing
@testable import FriendFinderKit

@Suite struct OrganizerCredentialsTests {
    typealias F = AnnouncementFixtures

    @Test func derivesThePublicKeyAndTokenNodeComputed() {
        let credentials = OrganizerCredentials(code: F.code)
        #expect(credentials.publicKeyHex == F.publicKeyHex)
        #expect(credentials.publicKey == Data(hex: F.publicKeyHex))
        #expect(credentials.publicKey.count == 32)
        #expect(credentials.backendToken == F.backendTokenHex)
    }

    @Test func trimsOnlySurroundingWhitespace() {
        let padded = OrganizerCredentials(code: "  \(F.code)\n\t")
        #expect(padded.publicKeyHex == F.publicKeyHex)
        #expect(padded.backendToken == F.backendTokenHex)

        let upper = OrganizerCredentials(code: F.code.uppercased())
        #expect(upper.publicKeyHex != F.publicKeyHex)
        let inner = OrganizerCredentials(code: "test-organizer code-0001")
        #expect(inner.publicKeyHex != F.publicKeyHex)
    }

    @Test func nodeSignatureVerifiesInSwift() {
        let part = F.nodeSignedPart
        let bodyEnd = 18 + Int(part[17])
        let message = AnnouncementCodec.signatureDomain + part[0..<bodyEnd]
        #expect(F.key.verifies(Data(part[bodyEnd...]), for: message))
    }

    @Test func swiftSignatureVerifiesWithTheDerivedKey() throws {
        let message = Data("friendfinder/v1/announcement and anything".utf8)
        let signature = try F.credentials.sign(message)
        #expect(signature.count == 64)
        #expect(F.key.verifies(signature, for: message))
        #expect(F.credentials.verifyingKey.verifies(signature, for: message))
        #expect(!F.key.verifies(signature, for: message + Data([0])))
        #expect(!F.key.verifies(signature.prefix(63), for: message))
        #expect(!F.key.verifies(signature + Data([0]), for: message))
    }

    @Test func publicKeyHexParsing() {
        #expect(OrganizerPublicKey(hex: F.publicKeyHex)?.rawValue == Data(hex: F.publicKeyHex))
        #expect(OrganizerPublicKey(hex: F.publicKeyHex.uppercased())?.rawValue == Data(hex: F.publicKeyHex))
        #expect(OrganizerPublicKey(hex: String(F.publicKeyHex.dropLast(2))) == nil)
        #expect(OrganizerPublicKey(hex: F.publicKeyHex + "00") == nil)
        #expect(OrganizerPublicKey(hex: String(F.publicKeyHex.dropLast()) + "g") == nil)
        #expect(OrganizerPublicKey(hex: "") == nil)
        #expect(OrganizerPublicKey(hex: String(F.publicKeyHex.dropLast())) == nil)
    }

    @Test func descriptionIsRedacted() {
        let credentials = F.credentials
        for text in [String(describing: credentials), String(reflecting: credentials), "\(credentials)"] {
            #expect(!text.contains(F.backendTokenHex))
            #expect(!text.contains(F.publicKeyHex))
            #expect(text.contains("redacted"))
        }
        #expect(Mirror(reflecting: credentials).children.isEmpty)
    }
}
