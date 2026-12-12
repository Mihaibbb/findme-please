import Foundation

/// A JSON value written with keys in the order given, so `t` and `event` come first.
enum JSON: Sendable {
    case string(String)
    case int(Int)
    /// A number written with a fixed count of decimals.
    case number(Double, decimals: Int)
    case bool(Bool)
    case null
    case array([JSON])
    case object([(String, JSON)])

    static func optional(_ value: Double?, decimals: Int) -> JSON {
        value.map { .number($0, decimals: decimals) } ?? .null
    }

    static func optional(_ value: Int?) -> JSON {
        value.map { .int($0) } ?? .null
    }

    var text: String {
        switch self {
        case .string(let value): return Self.quoted(value)
        case .int(let value): return String(value)
        case .number(let value, let decimals):
            return value.isFinite ? String(format: "%.\(decimals)f", value) : "null"
        case .bool(let value): return value ? "true" : "false"
        case .null: return "null"
        case .array(let items): return "[" + items.map { $0.text }.joined(separator: ",") + "]"
        case .object(let fields):
            return "{" + fields.map { Self.quoted($0.0) + ":" + $0.1.text }.joined(separator: ",") + "}"
        }
    }

    private static func quoted(_ value: String) -> String {
        var out = "\""
        for scalar in value.unicodeScalars {
            switch scalar {
            case "\"": out += "\\\""
            case "\\": out += "\\\\"
            case "\n": out += "\\n"
            case "\r": out += "\\r"
            case "\t": out += "\\t"
            default:
                if scalar.value < 0x20 {
                    out += String(format: "\\u%04x", scalar.value)
                } else {
                    out.unicodeScalars.append(scalar)
                }
            }
        }
        return out + "\""
    }
}

/// One JSON object per line on stdout. `FileHandle` writes are unbuffered, so every
/// line is flushed as soon as it is written.
enum EventOutput {
    static func write(t: Double, event: String, _ fields: [(String, JSON)] = []) {
        let line = JSON.object([("t", .number(t, decimals: 3)), ("event", .string(event))] + fields).text + "\n"
        FileHandle.standardOutput.write(Data(line.utf8))
    }
}

/// Human-readable diagnostics on stderr. Never pass a coordinate, key, name or packet bytes.
enum Diagnostic {
    static func print(_ text: String) {
        FileHandle.standardError.write(Data("ffnode: \(text)\n".utf8))
    }
}
