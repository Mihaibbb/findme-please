import Foundation

/// The tables a sponsor can take away: numbers only, under the same "sub 10" rule as the
/// screen, with the word "date demo" on every row while the source is a demo.
public enum CSVTable: String, CaseIterable, Sendable, Identifiable {
    case curve, heat, places, flows, groups, campaigns

    public var id: String { rawValue }

    public var title: String {
        switch self {
        case .curve: return "Curba zilei"
        case .heat: return "Harta de căldură"
        case .places: return "Locuri"
        case .flows: return "Fluxuri între locuri"
        case .groups: return "Grupuri"
        case .campaigns: return "Campanii"
        }
    }
}

public enum CSVExport {
    /// The text of a table, UTF-8, with a byte-order mark added by `data(...)`. Quoted when needed.
    public static func text(_ table: CSVTable, dataset: AnalyticsDataset, day: DayData, isDemo: Bool) -> String {
        let source = isDemo ? "date demo" : "date reale"
        var lines: [[String]] = []
        switch table {
        case .curve:
            lines.append(["sursa", "zi", "ora", "persoane_in_festival"])
            for k in 0..<day.bucketCount {
                lines.append([source, day.label, Format.clock(day.minute(ofBucket: k)), Privacy.text(day.present[k])])
            }
        case .heat:
            lines.append(["sursa", "zi", "ora", "celula", "rand", "coloana", "persoane"])
            let used = day.cellsEverUsed
            for k in 0..<day.bucketCount {
                for (index, cell) in dataset.grid.cells.enumerated() where used[index] {
                    lines.append([source, day.label, Format.clock(day.minute(ofBucket: k)), cell.id,
                                  String(cell.row), String(cell.column), Privacy.text(day.heat[k][index])])
                }
            }
        case .places:
            lines.append(["sursa", "zi", "loc", "tip", "vizite", "timp_mediu_minute", "ora_de_varf"])
            for (index, place) in dataset.places.enumerated() {
                guard let stats = day.stats(for: place.id) else { continue }
                let peak = day.peakHour(placeIndex: index).map(Format.hour) ?? Privacy.belowText
                let dwell = Privacy.isShown(stats.visits) ? Format.decimal(stats.dwellMeanMinutes) : Privacy.belowText
                lines.append([source, day.label, place.name, place.kind.rawValue, Privacy.text(stats.visits), dwell, peak])
            }
        case .flows:
            lines.append(["sursa", "zi", "din", "spre", "persoane"])
            for flow in day.flows.sorted(by: { $0.count > $1.count }) {
                let from = dataset.place(flow.from)?.name ?? flow.from
                let to = dataset.place(flow.to)?.name ?? flow.to
                lines.append([source, day.label, from, to, Privacy.text(flow.count)])
            }
        case .groups:
            lines.append(["sursa", "zi", "marime_grup", "persoane", "grupuri", "procent_din_persoane"])
            for band in day.groups {
                let share = day.attendance == 0 ? 0 : Double(band.persons) / Double(day.attendance)
                lines.append([source, day.label, band.label, Privacy.text(band.persons), Privacy.text(band.groups), Format.percent(share)])
            }
            lines.append([source, day.label, "singuri", Privacy.text(day.alonePersons), "", ""])
            lines.append([source, day.label, "cu_prieteni", Privacy.text(day.withFriendsPersons), "", ""])
        case .campaigns:
            lines.append(["sursa", "zi", "campanie", "trimisa_la", "livrate", "afisate", "deschise", "conversii",
                          "rata_afisare", "rata_deschidere", "rata_conversie"])
            for c in day.campaigns {
                lines.append([source, day.label, c.title, Format.clock(c.sentMinute), Privacy.text(c.delivered),
                              Privacy.text(c.shown), Privacy.text(c.opened), Privacy.text(c.conversions),
                              Format.percent(c.shownRate), Format.percent(c.openedRate), Format.percent(c.conversionRate)])
            }
        }
        return lines.map { $0.map(escape).joined(separator: ",") }.joined(separator: "\r\n") + "\r\n"
    }

    /// With a byte-order mark, so a spreadsheet reads the diacritics as UTF-8.
    public static func data(_ table: CSVTable, dataset: AnalyticsDataset, day: DayData, isDemo: Bool) -> Data {
        Data([0xEF, 0xBB, 0xBF]) + Data(text(table, dataset: dataset, day: day, isDemo: isDemo).utf8)
    }

    public static func fileName(_ table: CSVTable, dataset: AnalyticsDataset, day: DayData) -> String {
        "regie-\(dataset.id)-\(day.id)-\(table.rawValue).csv"
    }

    /// Splits one line written by `text(...)` back into its fields (used by the tests).
    static func parse(_ line: String) -> [String] {
        var fields: [String] = []
        var current = ""
        var inQuotes = false
        var iterator = line.makeIterator()
        var pending = iterator.next()
        while let character = pending {
            pending = iterator.next()
            if inQuotes {
                if character == "\"" {
                    if pending == "\"" { current.append("\""); pending = iterator.next() } else { inQuotes = false }
                } else { current.append(character) }
            } else if character == "\"" {
                inQuotes = true
            } else if character == "," {
                fields.append(current)
                current = ""
            } else { current.append(character) }
        }
        fields.append(current)
        return fields
    }

    static func escape(_ field: String) -> String {
        guard field.contains(where: { $0 == "," || $0 == "\"" || $0 == "\n" || $0 == "\r" }) else { return field }
        return "\"" + field.replacingOccurrences(of: "\"", with: "\"\"") + "\""
    }
}
