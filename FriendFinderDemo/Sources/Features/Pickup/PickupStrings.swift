import Foundation

/// Romanian text for ordering ahead and picking up at a food stand. No prices anywhere.
extension Strings {
    static let pickupStand = "Cartofiserie"
    static let pickupPartner = "Exemplu de partener"
    static let pickupDemo = "DEMO"
    static let pickupOrderHere = "Comandă"
    static let pickupOrderAndPickUp = "Comandă și ridică"
    static let pickupMenuTitle = "Alege ce vrei"
    static let pickupOrderButton = "Comandă și ridică fără coadă"
    static let pickupItemsEmpty = "Alege cel puțin un produs."
    static let pickupCodeTitle = "Codul tău de ridicare"
    static let pickupQRLabel = "Cod QR de ridicare"
    static let pickupStepReceived = "Primită"
    static let pickupStepPreparing = "Se pregătește"
    static let pickupStepReady = "Gata de ridicat"
    static let pickupReadyNow = "Comanda ta e gata"
    static let pickupShowWay = "Arată drumul"
    static let pickupNewOrder = "Comandă nouă"
    static let pickupClose = "Închide"
    static let pickupDemoNote = "Simulat pe acest telefon: nu se trimite nimic la stand."
    static let pickupShowCode = "Arată codul la stand."

    static func pickupReadyIn(minutes: Int) -> String { "Gata în cam \(minutes) \(minutes == 1 ? "minut" : "minute")" }
    static func pickupNotificationTitle(stand: String) -> String { "Comanda ta e gata la \(stand)" }
    static let pickupNotificationBody = "Arată codul și ridic-o fără coadă."
    static func pickupStepper(_ name: String) -> String { "Cantitate: \(name)" }
}
