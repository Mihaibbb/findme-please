import Foundation

// DEMO DATA, invented. Everything the shell shows about the person's ticket, cashless card and
// the news is made up for the demo: the real Nibiru app has its own accounts and its own feed.
// The content is the Costinești festival's (the demo takes place at HALO Events Center, but the
// shell around FindMe is the festival app). Nothing here is read from or sent to any server.

struct ShellTicket: Equatable {
    let holder: String
    let type: String
    let zone: String
    let days: [Int]
    let wristband: String
    /// What the QR code carries: a throwaway string, not a real pass.
    let passPayload: String
}

struct ShellTransaction: Identifiable, Equatable {
    enum Kind { case bar, food, merch, topUp }
    let id: Int
    let kind: Kind
    let place: String
    let when: String
    /// Negative for a payment, positive for a top-up, in lei.
    let amount: Double
}

struct ShellNewsItem: Identifiable, Equatable {
    let id: Int
    let title: String
    let summary: String
    let when: String
    let symbol: String
}

enum ShellMock {
    static let ticket = ShellTicket(
        holder: "Mihai Ionescu",
        type: "Abonament 3 zile",
        zone: "Fan Pit",
        days: [1, 2, 3],
        wristband: "NBR-26-004281",
        passPayload: "NIBIRU-DEMO-PASS-NBR-26-004281"
    )

    static let openingBalance = 126.50

    static let transactions: [ShellTransaction] = [
        ShellTransaction(id: 1, kind: .bar, place: "Bar Aura Lounge", when: "Azi, 21:42", amount: -18.00),
        ShellTransaction(id: 2, kind: .food, place: "Food court", when: "Azi, 20:15", amount: -42.50),
        ShellTransaction(id: 3, kind: .bar, place: "Bar Nexus Hall", when: "Azi, 19:03", amount: -24.00),
        ShellTransaction(id: 4, kind: .topUp, place: "Încărcare în aplicație", when: "Azi, 17:30", amount: 150.00),
        ShellTransaction(id: 5, kind: .merch, place: "Magazin \(FestivalBrand.active.displayName)", when: "Ieri, 23:10", amount: -89.00),
        ShellTransaction(id: 6, kind: .food, place: "Food court", when: "Ieri, 21:48", amount: -36.00),
    ]

    static let news: [ShellNewsItem] = [
        ShellNewsItem(
            id: 1, title: "Porțile se deschid la 16:00",
            summary: "Controlul biletelor începe cu două ore înainte de primul concert. Ține brățara la vedere și codul QR pregătit.",
            when: "Azi, 12:00", symbol: "door.left.hand.open"
        ),
        ShellNewsItem(
            id: 2, title: "Apă gratuită la punctele marcate",
            summary: "Fântânile sunt lângă intrare și lângă punctul medical. Poți umple sticle goale; sticlele pline nu intră.",
            when: "Azi, 10:30", symbol: "drop.fill"
        ),
        ShellNewsItem(
            id: 3, title: "Navete spre gară după miezul nopții",
            summary: "Ultimele autobuze pleacă la 03:30 de la poarta principală. Cardul cashless se poate folosi și la parcare.",
            when: "Ieri, 18:00", symbol: "bus.fill"
        ),
        ShellNewsItem(
            id: 4, title: "Programul se schimbă în timp real",
            summary: "Orice mutare de scenă sau de oră o vezi în Line-up, și fără internet: organizatorii o trimit semnat, prin telefoanele din jur.",
            when: "Ieri, 09:15", symbol: "antenna.radiowaves.left.and.right"
        ),
    ]
}
