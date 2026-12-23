import Foundation
import PulseCore

/// Sizes, percents, temperatures and durations in the app's language (T20). The rules of what is shown stay the ones
/// the owner saw in English — one decimal below 100 GB, MB below 1 GB, decimal units for the disk — and Foundation
/// writes them by the language: "18,2 GB" in Turkish, "18,2 Go" in French, "%72", "1 sa. 5 dk." (measured 2026-11-14).
/// The words around a size, a temperature and a count of months come from `FormatTables`, Apple's own output written
/// down by `scripts/format-tables.swift`: Windows' Foundation has no Measurement format style and no
/// DateComponentsFormatter (T51), and one table on both platforms means the Mac's tests check what Windows shows.
public enum Format {
    /// "18.2 GB" — memory, in binary units as Activity Monitor counts them; one decimal below 100 GB, MB below 1 GB, each
    /// picked by the value as it will be written, as `diskBytes` picks its own: 1,023.6 MB is "1.0 GB", never "1,024 MB".
    public static func bytes(_ b: UInt64, language: Language = .current) -> String {
        let gb = Double(b) / 1_073_741_824, mb = Double(b) / 1_048_576
        if (gb * 10).rounded() >= 1_000 { return size(gb, .gigabytes, digits: 0, language) }
        if mb.rounded() >= 1_024 { return size(gb, .gigabytes, digits: 1, language) }
        return size(mb, .megabytes, digits: 0, language)
    }

    /// Disk sizes in decimal units, the way Finder and `df -H` show them, so the owner can compare the numbers. Below
    /// 1 GB in MB: a 40 MB cache and an empty folder both read "0.0 GB" otherwise. Below 1 MB in kilobytes, rounded up
    /// to 1 kB as Finder does, so Foundation writes it in every language — "< 1 MB" glued by hand read "< MB1" in
    /// Hebrew, whose "1 MB" carries a right-to-left mark (2026-11-14).
    /// Each unit is chosen by the value as it will be written, rounded: 999.6 MB read "1,000 MB" beside a 1.0 GB row
    /// (Qwen's weights, T45, 2026-11-21), and 99.96 GB read "100.0 GB".
    public static func diskBytes(_ b: UInt64, language: Language = .current) -> String {
        let gb = Double(b) / 1_000_000_000
        if (gb * 10).rounded() >= 1_000 { return size(gb, .gigabytes, digits: 0, language) }
        let mb = Double(b) / 1_000_000
        if mb.rounded() >= 1_000 { return size(gb, .gigabytes, digits: 1, language) }
        if (Double(b) / 1_000).rounded() >= 1_000 { return size(max(1, mb), .megabytes, digits: 0, language) }
        return b == 0 ? size(0, .megabytes, digits: 0, language)
                      : size(max(1, (Double(b) / 1_000).rounded()), .kilobytes, digits: 0, language)
    }

    /// A size already in GB ("12.3 GB"), for values the records keep as GB.
    public static func gigabytes(_ gb: Double, digits: Int = 1, language: Language = .current) -> String {
        size(gb, .gigabytes, digits: digits, language)
    }

    /// The GPU card's memory line. On Apple silicon the GPU has no memory of its own: what it uses is a part of the RAM
    /// figure, never extra on top of it (owner, 2026-11-14, T23). `nil` is "not read" — a dash, never 0.
    public static func gpuMemory(_ bytes: UInt64?, language: Language = .current) -> String {
        bytes.map { Strings.format(.formatGPUMemory, ["size": Format.bytes($0, language: language)], language: language) } ?? "—"
    }

    /// A whole percent, "—" when not read.
    public static func percent(_ p: Double?, language: Language = .current) -> String {
        p.flatMap(wholeNumber).map { percentText($0, language: language) } ?? "—"
    }

    /// A day in a sentence: "Nov 18, 2026", Turkish "18 Kas 2026" (the health check's backup and update dates, T33).
    public static func day(_ date: Date, language: Language = .current) -> String {
        date.formatted(.dateTime.day().month(.abbreviated).year().locale(language.locale))
    }

    /// A chart's time label: "14:30" or "2:30 PM", or the hour alone — the app's language, the Mac's 12- or 24-hour clock
    /// (the labels Swift Charts drew before T55).
    public static func clock(_ date: Date, minutes: Bool = true, language: Language = .current) -> String {
        let style: Date.FormatStyle = minutes ? .dateTime.hour().minute() : .dateTime.hour()
        return date.formatted(style.locale(language.interfaceLocale))
    }

    /// A moment ahead in a sentence (T44's timed jobs): the clock alone on the same day as `from`, else the day too —
    /// "03:00", "Nov 21, 03:00" — in the app's language and the Mac's 12- or 24-hour clock.
    public static func moment(_ date: Date, from: Date = Date(), language: Language = .current) -> String {
        if Calendar.current.isDate(date, inSameDayAs: from) { return clock(date, language: language) }
        return date.formatted(.dateTime.day().month(.abbreviated).hour().minute().locale(language.interfaceLocale))
    }

    /// Names in the language's own list form ("A, B, and C"; Turkish "A, B ve C") — the health check's updates, the
    /// disk page's folders. Where CLDR's list is broken (`CLDRFixes.lists`), Steinra's joints; a right-to-left language
    /// isolates each name, as Foundation does, so a Latin name keeps its place in the sentence.
    public static func list(_ names: [String], language: Language = .current) -> String {
        guard let words = CLDRFixes.lists[language.rawValue] else {
            return names.formatted(.list(type: .and).locale(language.locale))
        }
        return CLDRFixes.join(language.writesRightToLeft ? names.map { "\u{2068}\($0)\u{2069}" } : names, words)
    }

    /// A month in a sentence: "Mar 2025", Turkish "Mar 2025" (T45: when an old file was last touched).
    public static func monthYear(_ date: Date, language: Language = .current) -> String {
        date.formatted(.dateTime.month(.abbreviated).year().locale(language.locale))
    }

    /// A count of months in a sentence: "3 months", Turkish "3 ay" (T45's scans) — DateComponentsFormatter's words,
    /// kept in `FormatTables.months` for the counts the scans use (`OldFiles.months`; a test ties each depth to one).
    /// Another count reads as the number alone, never as a wrong unit. `CLDRFixes` stands in for a language with none.
    public static func months(_ count: Int, language: Language = .current) -> String {
        CLDRFixes.months[language.rawValue]?[count] ?? FormatTables.months[language.rawValue]?[count]
            ?? FormatTables.months[Language.en.rawValue]?[count]
            ?? count.formatted(.number.locale(language.locale))
    }

    /// A chart's day label: "Nov 18", Turkish "18 Kas".
    public static func dayMonth(_ date: Date, language: Language = .current) -> String {
        date.formatted(.dateTime.day().month(.abbreviated).locale(language.locale))
    }

    /// A value axis label without a unit: "40", "2.5", Turkish "2,5".
    public static func axisNumber(_ v: Double, digits: Int, language: Language = .current) -> String {
        v.formatted(.number.precision(.fractionLength(digits)).locale(language.locale))
    }

    /// "72°C", German "72 °C"; "—" when not read.
    public static func celsius(_ c: Double?, language: Language = .current) -> String {
        c.map { unit(3, $0.rounded(), digits: 0, language) } ?? "—"
    }

    /// A span in a sentence: "1 hr, 5 min", "12 min", "40 sec" — Turkish "1 sa. 5 dk.".
    public static func duration(_ seconds: Double, language: Language = .current) -> String {
        span(seconds, width: .abbreviated, language)
    }

    /// A count of recorded minutes ("40 min", "2 hr, 5 min"; none is "0 min"): a minute-resolution record never reads
    /// in seconds — "0 sec" for no red minute claimed a precision the minute log does not have.
    public static func minutes(_ count: Int, language: Language = .current) -> String {
        let t = max(0, count) * 60
        return units(t, t >= 3600 ? [.hours, .minutes] : [.minutes], width: .abbreviated, language)
    }

    /// A count of whole days: "7 days" in a sentence, "7d" where room is short (History's range picker, T41).
    public static func days(_ count: Int, short: Bool = false, language: Language = .current) -> String {
        let (locale, width) = unitLocale(short ? .narrow : .wide, language)
        return Duration.seconds(max(0, count) * 86_400).formatted(.units(allowed: [.days], width: width, maximumUnitCount: 1,
                                                                         zeroValueUnits: .show(length: 1),
                                                                         valueLength: nil).locale(locale))
    }

    /// A span where room is short (the menu bar, a row's tail): "1h 5m", "12m", "45s" — Turkish "1sa 5d".
    public static func shortDuration(_ seconds: Double, language: Language = .current) -> String {
        span(seconds, width: .narrow, language)
    }

    private static func span(_ seconds: Double, width: Duration.UnitsFormatStyle.UnitWidth, _ language: Language) -> String {
        // No time at all (a job's file said so): a dash, where `Int` would end the app (T150).
        guard seconds.isFinite, seconds < 1e12 else { return "—" }
        let t = Int(max(0, seconds).rounded())
        // Hours and minutes above an hour, minutes above a minute, seconds below — the two-unit rule of the old English.
        return units(t, t >= 3600 ? [.hours, .minutes] : t >= 60 ? [.minutes] : [.seconds], width: width, language)
    }

    /// Whole seconds in the allowed units, at most two. Where CLDR's own words for the language are broken
    /// (`CLDRFixes.unitPairs`), hours and minutes are written one by one and joined by Steinra's joint, the seconds
    /// rounded to the nearest minute, a half to the even one, as Foundation rounds its last unit (4,230 s reads 1 h 10
    /// min there; a test holds the two to one count).
    private static func units(_ t: Int, _ allowed: Set<Duration.UnitsFormatStyle.Unit>,
                              width: Duration.UnitsFormatStyle.UnitWidth, _ language: Language) -> String {
        let (locale, width) = unitLocale(width, language)
        func written(_ seconds: Int, _ allowed: Set<Duration.UnitsFormatStyle.Unit>) -> String {
            Duration.seconds(seconds).formatted(.units(allowed: allowed, width: width, maximumUnitCount: 2,
                                                       zeroValueUnits: .hide, valueLength: nil).locale(locale))
        }
        guard let pair = CLDRFixes.unitPairs[language.rawValue], allowed == [.hours, .minutes] else {
            return written(t, allowed)
        }
        let minutes = Int((Double(t) / 60).rounded(.toNearestOrEven))
        guard minutes % 60 != 0 else { return written(minutes * 60, [.hours]) }
        return CLDRFixes.fill(pair, written(minutes / 60 * 3600, [.hours]), written(minutes % 60 * 60, [.minutes]))
    }

    /// The locale and width whose unit words are the language's own (`CLDRFixes`): the root's symbols for a language
    /// without unit words, the abbreviated units where the narrow ones are placeholders.
    private static func unitLocale(_ width: Duration.UnitsFormatStyle.UnitWidth,
                                   _ language: Language) -> (Locale, Duration.UnitsFormatStyle.UnitWidth) {
        let code = language.rawValue
        let locale = CLDRFixes.rootUnits.contains(code) ? Locale(identifier: "") : language.locale
        return (locale, width == .narrow && CLDRFixes.narrowAsAbbreviated.contains(code) ? .abbreviated : width)
    }

    enum SizeUnit: Int { case kilobytes, megabytes, gigabytes }

    private static func size(_ value: Double, _ unit: SizeUnit, digits: Int, _ language: Language) -> String {
        Format.unit(unit.rawValue, value, digits: digits, language)
    }

    /// The number in the language, inside its unit's words (`FormatTables.units` index: kB, MB, GB, °C). A few
    /// languages word the unit another way for some numbers (Hebrew's 1 and 0.1–0.9): those are looked up by the
    /// number as written, in ASCII digits.
    static func unit(_ index: Int, _ value: Double, digits: Int, _ language: Language) -> String {
        let written = value.formatted(.number.precision(.fractionLength(digits)).locale(language.locale))
        let pattern = FormatTables.exactUnits[language.rawValue]?[index]?[asciiNumber(written, digits: digits)]
            ?? FormatTables.units[language.rawValue]?[index] ?? FormatTables.units[Language.en.rawValue]![index]
        return pattern.replacingOccurrences(of: "{value}", with: written)
    }

    /// "١٫٥" → "1.5", "-1" → "-1", "1 100" → "1100": the digits in ASCII, a point before the last `digits` of them;
    /// grouping and direction marks dropped.
    static func asciiNumber(_ written: String, digits: Int) -> String {
        let figures = written.compactMap { $0.isNumber ? $0.wholeNumberValue.map(String.init) : nil }.joined()
        let sign = written.contains { $0 == "-" || $0 == "\u{2212}" } ? "-" : ""
        guard digits > 0, figures.count > digits else { return sign + figures }
        return sign + figures.dropLast(digits) + "." + figures.suffix(digits)
    }
}
