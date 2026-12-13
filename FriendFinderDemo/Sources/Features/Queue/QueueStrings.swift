import Foundation

/// Romanian texts of the virtual queue (demo).
enum QueueStrings {
    static let demo = "DEMO"
    static let join = "Ține-mi locul la coadă"
    static let leave = "Ieși din coadă"
    static let leaveHint = "Poți pleca de aici: te anunțăm când e rândul tău."
    static let showRoute = "Arată drumul"
    static let yourTurn = "E rândul tău"
    static let notificationTitle = "Coada ta"

    static func wait(minutes: Int) -> String { "Așteptare: cam \(minutes) min" }
    static func position(_ n: Int) -> String { "Ești al \(n)-lea" }
    static func approx(minutes: Int) -> String { minutes == 1 ? "Cam un minut" : "Cam \(minutes) minute" }
    static func pill(position n: Int) -> String { "Coadă · \(n)" }
    static func pillElsewhere(name: String, position n: Int) -> String { "Coadă la \(name) · locul \(n)" }
    static func turnAt(_ name: String) -> String { "E rândul tău la \(name)" }
    static func ticketLabel(name: String, position n: Int, minutes: Int) -> String {
        "Bilet de coadă la \(name): ești al \(n)-lea, cam \(minutes) minute."
    }
}
