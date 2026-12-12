import Foundation

/// Strings of the QR screen: the scan / my code switch, the empty states and the question asked
/// before the group is replaced. The camera and invite wording that already existed is in
/// `Strings.swift` and is reused as it is.
extension Strings {
    /// The two pills at the bottom of the QR screen.
    static let qrSwitchLabel = "Scanare sau codul meu"
    static let qrPillScan = "Scanează"
    static let qrPillMyCode = "Codul meu"

    /// The map's QR button, read aloud: it opens a screen that does both.
    static let qrButtonLabel = "Scanează sau arată codul grupului"

    // My code
    static let qrMyCodeHint = "Arată codul prietenilor. Ei îl scanează din «Scanează»."
    static let qrNoGroupTitle = "Nu ești într-un grup"
    static let qrNoGroupExplanation = "Fă un grup și arată-le prietenilor codul lui, sau scanează codul unui prieten ca să intri în grupul lui."
    static let qrMakeGroup = "Fă un grup"

    // Scan
    static let qrCameraStarting = "Pornesc camera"
    static let qrAlreadyInGroup = "Ești deja în acest grup."

    // Replacing the group
    static let qrReplaceTitle = "Intri în alt grup?"
    static func qrReplaceMessage(inviter: String) -> String {
        let name = inviter.trimmingCharacters(in: .whitespacesAndNewlines)
        let target = name.isEmpty ? "un alt grup" : "grupul lui \(name)"
        return "Ieși din grupul de acum și intri în \(target). Nu vei mai vedea prietenii din grupul de acum până te întorci."
    }
    static let qrReplaceConfirm = "Intră în grupul nou"
    static let qrReplaceKeep = "Rămân în grupul meu"
}
