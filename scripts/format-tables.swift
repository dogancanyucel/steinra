// Writes Sources/PulseText/FormatTables.swift from macOS's own formatters (T51, B): the words Apple's Foundation puts
// around a size, a temperature and a count of months, and the regions whose English is British, in every language
// Steinra offers. Windows' Foundation has no Measurement format style, no DateComponentsFormatter and no region
// fallback in Bundle.preferredLocalizations (measured on the laptop, PLAN.md "Spike on the laptop"), so `Format` and
// `Language.match` read these tables on every platform, and the Mac's tests hold them to Apple's output.
// Run on macOS from the repository root: swift scripts/format-tables.swift — it refuses to write a table that does not
// give Apple's own output for every value it sweeps.
import Foundation

let root = URL(fileURLWithPath: FileManager.default.currentDirectoryPath)
let codes = try FileManager.default.contentsOfDirectory(atPath: root.appendingPathComponent("Resources/Strings").path)
    .filter { $0.hasSuffix(".json") && $0 != "notes.json" }.map { String($0.dropLast(5)) }.sorted()

// The counts of months Steinra writes (OldFiles.months: quick 3, deep 12); FormatTableTests checks each depth has one.
let monthCounts = [3, 12]

func number(_ v: Double, _ digits: Int, _ l: Locale) -> String {
    v.formatted(.number.precision(.fractionLength(digits)).locale(l))
}
func apple(_ unit: Int, _ v: Double, _ digits: Int, _ l: Locale) -> String {
    switch unit {
    case 3:
        return Measurement(value: v, unit: UnitTemperature.celsius)
            .formatted(.measurement(width: .abbreviated, usage: .asProvided, numberFormatStyle: .number.precision(.fractionLength(digits))).locale(l))
    default:
        let u: UnitInformationStorage = [.kilobytes, .megabytes, .gigabytes][unit]
        return Measurement(value: v, unit: u)
            .formatted(.measurement(width: .abbreviated, usage: .asProvided, numberFormatStyle: .number.precision(.fractionLength(digits))).locale(l))
    }
}
/// The written number as the exceptions are keyed: "1", "0.5", "-1" — ASCII, whatever digits the language uses.
func key(_ v: Double, _ digits: Int) -> String { String(format: "%.\(digits)f", v) }

// The values swept: what Format writes (whole kB, MB and °C; GB with none or one decimal) and the plural edges.
let wholes = (-40...1_100).map(Double.init) + [1_234, 10_000, 123_456]
let tenths = (0...1_200).map { Double($0) / 10 }
func sweep(_ unit: Int) -> [(Double, Int)] {
    unit == 3 ? wholes.map { ($0, 0) } : wholes.filter { $0 >= 0 }.map { ($0, 0) } + tenths.map { ($0, 1) }
}

var units: [String: [String]] = [:]
var exact: [String: [Int: [String: String]]] = [:]
var failures: [String] = []
for code in codes {
    let l = Locale(identifier: code)
    var row: [String] = []
    for unit in 0..<4 {
        // 23 has no plural edge in any language and no digit of its own repeated.
        let sample = apple(unit, 23, 0, l), n = number(23, 0, l)
        guard sample.contains(n) else { failures.append("\(code) unit \(unit): \(sample) does not hold \(n)"); row.append(""); continue }
        let other = sample.replacingOccurrences(of: n, with: "{value}")
        row.append(other)
        for (v, d) in sweep(unit) {
            let out = apple(unit, v, d, l), written = number(v, d, l)
            guard out.contains(written) else { failures.append("\(code) \(unit) \(v): \(out) does not hold \(written)"); continue }
            let pattern = out.replacingOccurrences(of: written, with: "{value}")
            if pattern == other { continue }
            exact[code, default: [:]][unit, default: [:]][key(v, d)] = pattern
        }
        // A form that holds for many numbers (a rule like "ends in 1") would need CLDR's plural rules, not a list.
        if let n = exact[code]?[unit]?.count, n > 30 { failures.append("\(code) unit \(unit): \(n) numbers differ") }
    }
    units[code] = row
}

var months: [String: [Int: String]] = [:]
for code in codes {
    let f = DateComponentsFormatter()
    var c = Calendar(identifier: .gregorian)
    c.locale = Locale(identifier: code)
    f.calendar = c
    f.unitsStyle = .full
    f.allowedUnits = [.month]
    for count in monthCounts {
        guard let s = f.string(from: DateComponents(month: count)) else { failures.append("\(code) months \(count)"); continue }
        months[code, default: [:]][count] = s
    }
}

var regions = Locale.Region.isoRegions.map(\.identifier) + ["001", "150", "419"]
regions = Array(Set(regions)).sorted()
let british = regions.filter {
    Bundle.preferredLocalizations(from: ["en", "en-GB"], forPreferences: ["en-" + $0]).first == "en-GB"
}

guard failures.isEmpty else {
    FileHandle.standardError.write(Data(("not written:\n" + failures.prefix(40).joined(separator: "\n") + "\n").utf8))
    exit(1)
}

/// A Swift string literal; spaces other than U+0020, marks and controls are escaped so a reader sees them.
func literal(_ s: String) -> String {
    var out = "\""
    for u in s.unicodeScalars {
        switch u {
        case "\"": out += "\\\""
        case "\\": out += "\\\\"
        default:
            let hidden = u.properties.generalCategory == .format || u.properties.generalCategory == .control
                || (u.properties.isWhitespace && u != " ")
            out += hidden ? "\\u{\(String(u.value, radix: 16, uppercase: true))}" : String(u)
        }
    }
    return out + "\""
}

var text = """
// Generated by `swift scripts/format-tables.swift` on macOS from Apple's own formatters (CLDR data, Unicode License).
// Do not edit by hand: run the script again; FormatTableTests (macOS) fails when a table and Apple's output disagree.

/// What Apple's Foundation writes around a number, in every language Steinra offers — read on every platform, since
/// Windows' Foundation has no Measurement format style, no DateComponentsFormatter and no region fallback (T51).
enum FormatTables {
    /// kB, MB, GB, °C (abbreviated), `{value}` being the number written in the language.
    static let units: [String: [String]] = [

"""
for code in codes { text += "        \(literal(code)): [\(units[code]!.map(literal).joined(separator: ", "))],\n" }
text += """
    ]

    /// Where a language writes the unit another way for some written numbers (CLDR's "one" form: Hebrew's 1 and 0.1–0.9,
    /// Turkish 1 °C): language → unit index (as in `units`) → the number in ASCII ("1", "0.5") → pattern. Only the
    /// numbers the script sweeps are listed (whole −40…1,100 and tenths 0.0…120.0); a number outside reads `units`.
    static let exactUnits: [String: [Int: [String: String]]] = [

"""
for code in codes where exact[code] != nil {
    let byUnit = exact[code]!.sorted { $0.key < $1.key }.map { unit, m in
        "\(unit): [" + m.sorted { $0.key < $1.key }.map { "\(literal($0.key)): \(literal($0.value))" }.joined(separator: ", ") + "]"
    }
    text += "        \(literal(code)): [\(byUnit.joined(separator: ", "))],\n"
}
text += """
    ]

    /// A count of months in full, as DateComponentsFormatter writes it: language → count → words.
    static let months: [String: [Int: String]] = [

"""
for code in codes {
    text += "        \(literal(code)): [" + months[code]!.sorted { $0.key < $1.key }.map { "\($0.key): \(literal($0.value))" }.joined(separator: ", ") + "],\n"
}
text += """
    ]

    /// Regions whose English macOS answers with British English when both are offered (CLDR's en-001 family).
    static let britishEnglishRegions: Set<String> = [

"""
for chunk in stride(from: 0, to: british.count, by: 12) {
    text += "        " + british[chunk..<min(chunk + 12, british.count)].map(literal).joined(separator: ", ") + ",\n"
}
text += "    ]\n}\n"

try text.write(to: root.appendingPathComponent("Sources/PulseText/FormatTables.swift"), atomically: false, encoding: .utf8)
print("FormatTables.swift: \(codes.count) languages, \(exact.count) with exact forms, \(british.count) British regions")
