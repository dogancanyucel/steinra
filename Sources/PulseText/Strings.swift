import Foundation
import Synchronization

/// Every sentence the app shows, looked up by key in the language's catalog.
///
/// The words live in `Resources/Strings/<code>.json` — one flat `{key: sentence}` object per language, English
/// (`en.json`) the source every translation is measured against — and `scripts/bundle.sh` packs them into
/// `Contents/Resources/Strings` (`read`). Not Apple's String Catalog: compiled, it is ~240 KB of UTF-16 per language (Cairn's,
/// measured 2026-11-14), ~25 MB for 106 languages against Steinra's 10 MB bundle budget, and SwiftPM's resource bundle
/// does not sit in a signed `.app` without a copy step anyway. A sentence's arguments are named — `{size}`, `{app}` —
/// so a translation can move them, and `CatalogTests` checks each translation keeps exactly English's names.
///
/// Counts are never put in front of a noun in a sentence ("3 items"): 106 languages have their own plural forms and
/// mutations, which a flat catalog cannot carry. A count stands as a label's value ("Items: 3") or goes through a
/// Foundation formatter that knows the language (durations, sizes, percents).
/// Which system's words a sentence takes where the Mac and Windows name a thing differently (swap or the page file, the
/// startup or the system disk, Finder or File Explorer; T51): the build's own. Words that differ take it as a parameter,
/// so a test on either machine reads both.
public enum HostSystem: Sendable, Equatable {
    case mac, windows

    #if os(Windows)
    public static let current = HostSystem.windows
    #else
    public static let current = HostSystem.mac
    #endif
}

public enum Strings {
    /// Where the catalogs are read from: the app's `Contents/Resources/Strings`; a test points it at the repository's.
    public static var directory: URL {
        get { place.withLock { $0 } }
        set { place.withLock { $0 = newValue }; loaded.withLock { $0 = [:] } }
    }
    private static let place = Mutex<URL>(Bundle.main.resourceURL?.appendingPathComponent("Strings")
        ?? URL(fileURLWithPath: "/nonexistent"))

    /// One language's sentences, read the first time it is asked for and kept: a lookup is a dictionary read, and only
    /// the languages in use are held in memory (budget: < 60 MB steady).
    private static let loaded = Mutex<[Language: [String: String]]>([:])

    static func table(for language: Language) -> [String: String] { table(for: language, in: loaded, read: { prepare?($0, read($0)) ?? read($0) }) }

    /// Set once at the start, before a sentence is read, and by Windows alone: a language's sentences as its text engine needs them (`LineBreaks`).
    public nonisolated(unsafe) static var prepare: (@Sendable (Language, [String: String]) -> [String: String])?

    /// A table read empty - its file held right after an install, or not there - is not kept: kept, every screen showed
    /// raw keys, or English, for the rest of the session (T202, G8-5). The next lookup reads it again.
    static func table(for language: Language, in cache: borrowing Mutex<[Language: [String: String]]>,
                      read: (Language) -> [String: String]) -> [String: String] {
        if let table = cache.withLock({ $0[language] }) { return table }
        let table = read(language)
        if !table.isEmpty { cache.withLock { $0[language] = table } }
        return table
    }

    /// The catalog file; empty when it is missing or broken, so `text` falls back to English, never to a raw key on
    /// screen unless English itself is missing (a build without `Strings` — `bundle.sh` refuses to make one).
    ///
    /// The app holds each catalog packed, `<code>.json.xz` (`strings.py pack`: 2.5 MB for 106 languages, 0.4 MB less
    /// than T38's raw DEFLATE, which T141 replaced to keep the bundle under its 15 MB budget); the repository holds
    /// plain `<code>.json`, which translators edit and diffs show, and tests read it there. A folder has one kind or
    /// the other, never both.
    static func read(_ language: Language, in folder: URL = directory) -> [String: String] {
        let plain = folder.appendingPathComponent(language.rawValue + ".json")
        let data: Data
        #if canImport(Darwin)
        if let packed = try? Data(contentsOf: plain.appendingPathExtension("xz")) {
            guard let unpacked = try? (packed as NSData).decompressed(using: .lzma) as Data else { return [:] }
            data = unpacked
        } else {
            guard let file = try? Data(contentsOf: plain) else { return [:] }
            data = file
        }
        #else
        // Foundation on Windows has no `NSData.decompressed` (T51 spike), so the Windows app carries plain `.json`
        // (4.4 MB) until its installer is built (TASKS T51) - packing there needs an inflater of our own or the OS's.
        guard let file = try? Data(contentsOf: plain) else { return [:] }
        data = file
        #endif
        return (try? JSONSerialization.jsonObject(with: data)) as? [String: String] ?? [:]
    }

    /// The sentence in `language`, else its base's (British English reads English's where it spells nothing its way),
    /// else English's, else the key — an English sentence on a translated screen is bad, a key on any screen is worse.
    public static func text(_ key: StringKey, language: Language = .current) -> String {
        pick(key.rawValue, own: table(for: language), base: table(for: language.base), english: table(for: .en))
    }

    /// The fallback chain on its own, so a test can hand it a missing or broken catalog: since every one of the 106
    /// languages has a file (T20, 2026-11-18), no real language is left to show the English fallback.
    static func pick(_ key: String, own: [String: String], base: [String: String], english: [String: String]) -> String {
        own[key] ?? base[key] ?? english[key] ?? key
    }

    /// A sentence with its named arguments filled in: `{size}` → "18.2 GB". Each value is already written in the
    /// language (`numberText`, `Words.bytes`…); a name the sentence lacks is ignored, so a translation may drop one.
    public static func format(_ key: StringKey, _ arguments: [String: String], language: Language = .current) -> String {
        fill(text(key, language: language), arguments, fromTheRight: language.writesRightToLeft)
    }

    /// - fromTheRight: the sentence runs from right to left. A value that runs the other way than its sentence takes what stands beside it along: in Arabic "python (chat): 6.0" was read as
    ///   one, with the number's unit on the far side of the name (T309). So it stands between marks, its own direction's inside and the sentence's outside. Marks, no isolates:
    ///   GDI draws those as boxes (`OlderMarks`).
    static func fill(_ sentence: String, _ arguments: [String: String], fromTheRight: Bool = false) -> String {
        guard sentence.contains("{") else { return sentence }
        // One pass over the sentence, so a value that itself holds "{size}" (an app's name can) is never filled again.
        // A scan, not a regex literal: Swift parses a literal again on every call (127 µs a sentence against 4.9 µs,
        // measured 2026-12-05, T92), and My jobs fills dozens every 5 s.
        var out = ""
        var rest = sentence[...]
        while let p = placeholder(in: rest) {
            out += rest[..<p.range.lowerBound]
            let value = arguments[String(p.name)] ?? String(rest[p.range]), isOther = runsFromTheRight(value).map { $0 != fromTheRight } ?? false
            if isOther { out += fromTheRight ? "\u{200F}\u{200E}" : "\u{200E}\u{200F}" }
            out += value
            let endsWithStop = out.hasSuffix(".") && !out.hasSuffix("..")
            if isOther { out += fromTheRight ? "\u{200E}\u{200F}" : "\u{200F}\u{200E}" }
            rest = rest[p.range.upperBound...]
            // A value that ends with its own full stop ends the sentence: Bulgarian's date "18.12.2026 г." read "г..".
            if endsWithStop, rest.hasPrefix("."), !rest.hasPrefix("..") { rest = rest.dropFirst() }
        }
        return out + rest
    }

    /// By its first letter; nil without one: a number goes with the sentence it stands in.
    static func runsFromTheRight(_ value: String) -> Bool? {
        var isASCII = true
        for byte in value.utf8 {
            guard byte < 0x80 else { isASCII = false; break }
            if (0x61...0x7A).contains(byte | 0x20) { return false }
        }
        return isASCII ? nil : value.unicodeScalars.first { $0.properties.isAlphabetic }.map(OlderMarks.isFromTheRight)
    }

    /// The argument names a sentence uses, `{size}` → "size": what `CatalogTests` compares across languages.
    static func argumentNames(in sentence: String) -> Set<String> {
        var names: Set<String> = []
        var rest = sentence[...]
        while let p = placeholder(in: rest) {
            names.insert(String(p.name))
            rest = rest[p.range.upperBound...]
        }
        return names
    }

    /// The first `{name}` in `text` — a name is an ASCII letter, then ASCII letters and digits — with its braces' range.
    static func placeholder(in text: Substring) -> (range: Range<Substring.Index>, name: Substring)? {
        var from = text.startIndex
        while let open = text[from...].firstIndex(of: "{") {
            let start = text.index(after: open)
            if let close = text[start...].firstIndex(of: "}") {
                let name = text[start..<close]
                if let first = name.unicodeScalars.first, first.isASCII, first.properties.isAlphabetic,
                   name.unicodeScalars.allSatisfy({ $0.isASCII && ($0.properties.isAlphabetic || ("0"..."9").contains($0)) }) {
                    return (open..<text.index(after: close), name)
                }
            }
            from = start
        }
        return nil
    }
}

/// `t(.languageSystem)` — a sentence in the app's language.
public func t(_ key: StringKey) -> String { Strings.text(key) }

/// `tf(.diskMoved, ["size": Words.bytes(b)])` — a sentence with named arguments, in the app's language.
public func tf(_ key: StringKey, _ arguments: [String: String]) -> String { Strings.format(key, arguments) }

// MARK: - Numbers and typography by the language's rules (Cairn's helpers, each a slip paid for there)

/// A whole number in the language's digits and grouping: "12,345", Turkish "12.345", Persian "۱۲٬۳۴۵". `"\(n)"` is
/// always ASCII and ungrouped (Cairn 26a, F5).
public func numberText(_ whole: Int, language: Language = .current) -> String {
    whole.formatted(.number.locale(language.locale))
}

/// A whole percent standing alone, the sign placed by the language: "72%", Turkish "%72", French "72 %".
public func percentText(_ whole: Int, language: Language = .current) -> String {
    (Double(whole) / 100).formatted(.percent.precision(.fractionLength(0)).locale(language.locale))
}

/// Text in capitals by the language's rules: Turkish "Fikir" is "FİKİR", never "FIKIR".
public func capitals(_ text: String, language: Language = .current) -> String {
    text.uppercased(with: language.locale)
}

/// The space a small caption puts between its letters: `points`, none when the text holds letters without capitals. The
/// spacing is a look for capitals; Arabic's joined letters came apart under it ("مهام" read as separate pieces, seen at
/// My jobs 2026-12-19) and Hindi's and Bengali's top line broke.
public func captionTracking(_ text: String, _ points: Double) -> Double {
    text.unicodeScalars.contains { $0.properties.isAlphabetic && !$0.properties.isUppercase && !$0.properties.isLowercase
        && $0.properties.generalCategory == .otherLetter } ? 0 : points
}

/// Whether Windows' `drawTracked` draws `text` whole instead of letter by letter: GDI has no tracking, so a caption is
/// spaced by drawing each letter alone, which breaks a joined script's shaping even at zero spacing (Hindi's top line,
/// Thai's marks; T200) and on a mirrored page would set the letters in reverse. Whole when `captionTracking` gives it
/// none or the page reads right to left.
public func captionDrawnWhole(_ text: String, language: Language = .current) -> Bool {
    language.writesRightToLeft || captionTracking(text, 1) == 0
}

/// Short facts on one line, "CPU 101% · 4.4 GB · 43s"; nil and empty ones left out. In a right-to-left language each
/// fact is isolated and the line starts from the right, or a line whose first fact starts with "CPU" ran left to right
/// and read memory and age in each other's place (Arabic, seen 2026-12-19).
public func factLine(_ facts: [String?], language: Language = .current) -> String {
    let shown = facts.compactMap { $0 }.filter { !$0.isEmpty }
    guard language.writesRightToLeft, shown.count > 1 else { return shown.joined(separator: " · ") }
    return "\u{200F}" + shown.map { "\u{2068}\($0)\u{2069}" }.joined(separator: " · ")
}

/// A label and its value joined by a colon in the language's typography: French puts a no-break space before it.
public func labelledText(_ label: String, _ value: String, language: Language = .current) -> String {
    let beforeColon = language.locale.language.languageCode == .french ? "\u{00A0}" : ""
    return label + beforeColon + ": " + value
}

/// Words quoted in the language's own marks: English “…”, German „…“, French « … » (with its no-break spaces).
public func quotedText(_ words: String, language: Language = .current) -> String {
    let locale = language.locale
    let inside = locale.language.languageCode == .french ? "\u{00A0}" : ""
    return (locale.quotationBeginDelimiter ?? "“") + inside + words + inside + (locale.quotationEndDelimiter ?? "”")
}

/// Sentences one after another as the language writes them: a space after "." in most scripts, none after Chinese and
/// Japanese "。！？" — a space glued after "。" by hand showed on the Japanese disk page (2026-11-14). The rule reads
/// the mark that ends each sentence, not the language, so a translation that ends with "." still gets its space.
public func sentencesText(_ parts: [String]) -> String {
    var out = ""
    for part in parts where !part.isEmpty {
        if let last = out.last, !"。！？".contains(last) { out += " " }
        out += part
    }
    return out
}
