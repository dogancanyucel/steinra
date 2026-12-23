import Foundation
import Testing
@testable import PulseCore
@testable import PulseText

/// T51 (B): `FormatTables` holds Apple's own words around sizes, temperatures and months, and macOS's pick of British
/// English, so Windows (whose Foundation lacks those formatters) writes what the Mac writes. On the Mac these tests hold
/// every table to Apple's formatter in every language; if one fails, run `swift scripts/format-tables.swift`.
@Suite struct FormatTableTests {
    /// Runs on Windows too: the few numbers a language words another way are looked up as written.
    @Test func theOneFormsAreFoundByTheNumberAsWritten() {
        #expect(Format.asciiNumber("١٫٥", digits: 1) == "1.5")
        #expect(Format.asciiNumber("-1", digits: 0) == "-1")
        #expect(Format.asciiNumber("1\u{202F}100", digits: 0) == "1100")
        #expect(Format.asciiNumber("0,5", digits: 1) == "0.5")
        #expect(Format.gigabytes(0.5, language: .he) == "GB\u{200F}0.5", "Hebrew's 0.1–0.9 take the unit first")
        #expect(Format.gigabytes(2.5, language: .he) == "2.5 GB")
        #expect(Format.celsius(1, language: .tr) == "1 °C" && Format.celsius(72, language: .tr) == "72°C")
        #expect(Format.months(7) == "7", "a count the table lacks is the number alone, never a wrong unit")
    }

    @Test func everyLanguageHasEveryTable() {
        for language in Language.offered {
            #expect(FormatTables.units[language.rawValue]?.count == 4, "\(language)")
            for depth in [OldFiles.Depth.quick, .deep] {
                #expect(FormatTables.months[language.rawValue]?[OldFiles.months(depth)] != nil, "\(language) \(depth)")
            }
        }
    }

    #if canImport(Darwin)
    @Test func theUnitWordsAreApplesInEveryLanguage() {
        let wholes = (0...150).map(Double.init) + (995...1_005).map(Double.init)
        let tenths = (0...200).map { Double($0) / 10 } + [99.9, 100.0, 120.0]
        let sizes: [(UnitInformationStorage, Int)] = [(.kilobytes, 0), (.megabytes, 1), (.gigabytes, 2)]
        var wrong: [String] = []
        for language in Language.offered {
            for (unit, index) in sizes {
                for (v, d) in wholes.map({ ($0, 0) }) + tenths.map({ ($0, 1) }) {
                    let apple = Measurement(value: v, unit: unit).formatted(.measurement(width: .abbreviated, usage: .asProvided,
                        numberFormatStyle: .number.precision(.fractionLength(d))).locale(language.locale))
                    if Format.unit(index, v, digits: d, language) != apple { wrong.append("\(language) \(unit.symbol) \(v): \(apple)") }
                }
            }
            for v in (-40...150).map(Double.init) {
                let apple = Measurement(value: v, unit: UnitTemperature.celsius).formatted(.measurement(width: .abbreviated,
                    usage: .asProvided, numberFormatStyle: .number.precision(.fractionLength(0))).locale(language.locale))
                if Format.celsius(v, language: language) != apple { wrong.append("\(language) \(v) °C: \(apple)") }
            }
        }
        #expect(wrong.isEmpty, "\(wrong.count) differ, first: \(wrong.prefix(5))")
    }

    @Test func theMonthWordsAreDateComponentsFormattersInEveryLanguage() {
        // Where Apple's own are English (Latin), `CLDRFixTests` holds Steinra's.
        for language in Language.offered where CLDRFixes.months[language.rawValue] == nil {
            let f = DateComponentsFormatter()
            var c = Calendar(identifier: .gregorian)
            c.locale = language.locale
            f.calendar = c
            f.unitsStyle = .full
            f.allowedUnits = [.month]
            for depth in [OldFiles.Depth.quick, .deep] {
                let count = OldFiles.months(depth)
                #expect(Format.months(count, language: language) == f.string(from: DateComponents(month: count)), "\(language)")
            }
        }
    }

    @Test func britishEnglishIsMacOSsPickInEveryRegion() {
        let regions = Set(Locale.Region.isoRegions.map(\.identifier) + ["001", "150", "419"])
        for region in regions {
            let apple = Bundle.preferredLocalizations(from: ["en", "en-GB"], forPreferences: ["en-" + region]).first
            #expect(Language.match("en-" + region, among: Language.allCases)?.rawValue == apple, "en-\(region)")
            #expect(Language.match("en-Latn-" + region, among: Language.allCases)?.rawValue == apple, "en-Latn-\(region)")
        }
        #expect(Language.match("en-AU", among: [.en]) == .en, "without British English offered, English")
    }
    #endif
}
