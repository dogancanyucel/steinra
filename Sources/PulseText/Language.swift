import Foundation
import Synchronization

/// The 106 interface languages every one of the owner's apps offers (shared-brain PATTERNS §8), in the shared list's order
/// and with its labels: `shared-vectors/app-languages.json` is the repository's copy, `LanguageListTests` holds the two
/// together. English is the base; every other language is a translation of `Resources/Strings/en.json`.
///
/// **Only `offered` languages are spoken** (owner, 2026-11-14, DECISIONS — Cairn's way): a language joins once every
/// sentence of the catalog is translated, so a missing translation is a test failure, never an English sentence on a
/// translated screen.
public enum Language: String, CaseIterable, Sendable, Identifiable {
    case af, sq, ar, hy, az, eu, be, bn, bs, bg, ca, ceb, ny, zhHans = "zh-Hans", zhHant = "zh-Hant", co, hr, cs, da
    case nl, en, enGB = "en-GB", eo, et, fil, fi, fr, fy, gl, ka, de, el, gu, ht, ha, haw, he, hi, hmn, hu, `is`, ig
    case id, ga, it, ja, jv, kn, kk, km, rw, ko, ku, ky, lo, la, lv, lt, lb, mk, ms, ml, mt, mi, mr, mn, my, ne, nb
    case or, fa, pl, pt, pa, ro, ru, sm, gd, sr, st, sn, sd, si, sk, sl, so, es, su, sw, sv, tl, ta, tt, te, th
    case tr, uk, ur, ug, uz, vi, cy, xh, yi, yo, zu

    public var id: String { rawValue }

    /// The languages Steinra speaks, in the list's order: each has a complete `Resources/Strings/<code>.json`
    /// (`CatalogTests` fails on a missing or extra sentence). The picker, the bundle's `CFBundleLocalizations` and the
    /// choice from the Mac's own list all stay inside it.
    public static let offered: [Language] = allCases.filter(translated.contains)
    static let translated: Set<Language> = [.af, .sq, .ar, .hy, .az, .eu, .be, .bn, .bs, .bg, .ca, .ceb, .ny, .zhHans, .zhHant, .co, .hr, .cs, .da, .nl, .eo, .et, .fil, .fi, .fr, .fy, .gl, .ka, .de, .el, .gu, .ht, .ha, .haw, .he, .hi, .hmn, .hu, .is, .ig, .id, .ga, .it, .ja, .jv, .kn, .kk, .km, .rw, .ko, .ku, .ky, .lo, .la, .lv, .lt, .lb, .mk, .ms, .ml, .mt, .mi, .mr, .mn, .my, .ne, .nb, .or, .fa, .pl, .pt, .pa, .ro, .ru, .sm, .gd, .sr, .st, .sn, .sd, .si, .sk, .sl, .so, .es, .su, .sw, .sv, .tl, .ta, .tt, .te, .th, .uk, .ur, .ug, .uz, .vi, .cy, .xh, .yi, .yo, .zu, .en, .enGB, .tr]

    /// The language whose sentences this one reads where it has none of its own; its catalog holds only the sentences
    /// it writes its own way. British English is English with some words spelt its way (Cairn's rule, DECISIONS there
    /// 2026-11-13). Written Tagalog is Filipino — the standard is built on Tagalog, and an app's sentences come out the
    /// same — so Tagalog reads Filipino's and a fix lands in one file, not two that drift (DECISIONS 2026-11-17).
    public var base: Language {
        switch self {
        case .enGB: .en
        case .tl: .fil
        default: self
        }
    }

    /// "German / Deutsch": the English name for whoever helps, the language's own for whoever reads it (the shared list).
    public var label: String {
        switch self {
        case .af: "Afrikaans"
        case .sq: "Albanian / Shqip"
        case .ar: "Arabic / العربية"
        case .hy: "Armenian / Հայերեն"
        case .az: "Azerbaijani / Azərbaycan dili"
        case .eu: "Basque / Euskara"
        case .be: "Belarusian / Беларуская"
        case .bn: "Bengali / বাংলা"
        case .bs: "Bosnian / Bosanski"
        case .bg: "Bulgarian / Български"
        case .ca: "Catalan / Català"
        case .ceb: "Cebuano"
        case .ny: "Chichewa"
        case .zhHans: "Chinese (Simplified) / 简体中文"
        case .zhHant: "Chinese (Traditional) / 繁體中文"
        case .co: "Corsican / Corsu"
        case .hr: "Croatian / Hrvatski"
        case .cs: "Czech / Čeština"
        case .da: "Danish / Dansk"
        case .nl: "Dutch / Nederlands"
        case .en: "English"
        case .enGB: "English (UK)"
        case .eo: "Esperanto"
        case .et: "Estonian / Eesti"
        case .fil: "Filipino"
        case .fi: "Finnish / Suomi"
        case .fr: "French / Français"
        case .fy: "Frisian / Frysk"
        case .gl: "Galician / Galego"
        case .ka: "Georgian / ქართული"
        case .de: "German / Deutsch"
        case .el: "Greek / Ελληνικά"
        case .gu: "Gujarati / ગુજરાતી"
        case .ht: "Haitian Creole / Kreyòl ayisyen"
        case .ha: "Hausa"
        case .haw: "Hawaiian / ʻŌlelo Hawaiʻi"
        case .he: "Hebrew / עברית"
        case .hi: "Hindi / हिन्दी"
        case .hmn: "Hmong / Hmoob"
        case .hu: "Hungarian / Magyar"
        case .`is`: "Icelandic / Íslenska"
        case .ig: "Igbo"
        case .id: "Indonesian / Bahasa Indonesia"
        case .ga: "Irish / Gaeilge"
        case .it: "Italian / Italiano"
        case .ja: "Japanese / 日本語"
        case .jv: "Javanese / Basa Jawa"
        case .kn: "Kannada / ಕನ್ನಡ"
        case .kk: "Kazakh / Қазақ тілі"
        case .km: "Khmer / ខ្មែរ"
        case .rw: "Kinyarwanda"
        case .ko: "Korean / 한국어"
        case .ku: "Kurdish (Kurmanji) / Kurdî"
        case .ky: "Kyrgyz / Кыргызча"
        case .lo: "Lao / ລາວ"
        case .la: "Latin"
        case .lv: "Latvian / Latviešu"
        case .lt: "Lithuanian / Lietuvių"
        case .lb: "Luxembourgish / Lëtzebuergesch"
        case .mk: "Macedonian / Македонски"
        case .ms: "Malay / Bahasa Melayu"
        case .ml: "Malayalam / മലയാളം"
        case .mt: "Maltese / Malti"
        case .mi: "Maori / Māori"
        case .mr: "Marathi / मराठी"
        case .mn: "Mongolian / Монгол"
        case .my: "Myanmar (Burmese) / မြန်မာစာ"
        case .ne: "Nepali / नेपाली"
        case .nb: "Norwegian / Norsk"
        case .or: "Odia (Oriya) / ଓଡ଼ିଆ"
        case .fa: "Persian / فارسی"
        case .pl: "Polish / Polski"
        case .pt: "Portuguese / Português"
        case .pa: "Punjabi / ਪੰਜਾਬੀ"
        case .ro: "Romanian / Română"
        case .ru: "Russian / Русский"
        case .sm: "Samoan"
        case .gd: "Scots Gaelic / Gàidhlig"
        case .sr: "Serbian / Српски"
        case .st: "Sesotho"
        case .sn: "Shona"
        case .sd: "Sindhi / سنڌي"
        case .si: "Sinhala / සිංහල"
        case .sk: "Slovak / Slovenčina"
        case .sl: "Slovenian / Slovenščina"
        case .so: "Somali / Soomaaliga"
        case .es: "Spanish / Español"
        case .su: "Sundanese / Basa Sunda"
        case .sw: "Swahili / Kiswahili"
        case .sv: "Swedish / Svenska"
        case .tl: "Tagalog"
        case .ta: "Tamil / தமிழ்"
        case .tt: "Tatar / Татарча"
        case .te: "Telugu / తెలుగు"
        case .th: "Thai / ไทย"
        case .tr: "Turkish / Türkçe"
        case .uk: "Ukrainian / Українська"
        case .ur: "Urdu / اردو"
        case .ug: "Uyghur / ئۇيغۇرچە"
        case .uz: "Uzbek / Oʻzbekcha"
        case .vi: "Vietnamese / Tiếng Việt"
        case .cy: "Welsh / Cymraeg"
        case .xh: "Xhosa / isiXhosa"
        case .yi: "Yiddish / ייִדיש"
        case .yo: "Yoruba / Yorùbá"
        case .zu: "Zulu / isiZulu"
        }
    }
}

// MARK: - Which language is spoken

extension Language {
    /// The owner's pick in Settings; nil follows the Mac. The app sets it at launch and on every change (`LanguageChoice`
    /// in the UI). A lock, not a plain static: the menu bar label is drawn off the main actor too.
    private static let state = Mutex(Pick())

    /// The pick and the language it resolves to, kept together (one lock) so a sentence never reads a resolution of the
    /// old pick. `resolve` runs only on the first sentence after a pick: `chosen` reads the whole process environment
    /// and the global defaults domain and walks 106 languages, and `t()` asked it for every sentence — 9 % of
    /// History's busy time (T53, `sample` 2026-11-20), thousands of calls per redraw of six charts.
    struct Pick {
        private(set) var choice: Language?
        private var resolved: Language?

        mutating func pick(_ language: Language?) { choice = language; resolved = nil }

        mutating func current(resolve: (Language?) -> Language) -> Language {
            if let resolved { return resolved }
            let language = resolve(choice)
            resolved = language
            return language
        }
    }

    public static var choice: Language? {
        get { state.withLock { $0.choice } }
        set { state.withLock { $0.pick(newValue.flatMap { offered.contains($0) ? $0 : nil }) } }
    }

    /// The language every sentence is written in now: resolved once per pick (at launch `LanguageChoice` sets it, and
    /// again on each pick in Settings). With "Same as the Mac", a change of the Mac's languages while Steinra runs shows
    /// from the next launch or pick — as the windows did already, which are rebuilt only when `LanguageChoice.language`
    /// changes; resolving per sentence had mixed the two languages on one screen instead.
    public static var current: Language { state.withLock { $0.current { chosen(choice: $0) } } }

    /// What "Same as the Mac" speaks: the first of the Mac's languages Steinra speaks, else English.
    public static var mac: Language { resolve(from: systemLanguages) }

    /// The environment first (`STEINRA_LANGUAGE=tr` shows a translation without touching the stored pick — for looking,
    /// never for shipping), then the owner's pick, then the first of the Mac's languages Steinra speaks, else English.
    static func chosen(choice: Language?, environment: [String: String] = ProcessInfo.processInfo.environment,
                       system: [String] = systemLanguages) -> Language {
        if let forced = forced(by: environment) { return forced }
        if let choice { return choice }
        return resolve(from: system)
    }

    /// The language the environment forces, if Steinra speaks it ("zh-hans" is zh-Hans; an unspoken one is ignored, or
    /// it would be English sentences under a forced name).
    public static func forced(by environment: [String: String]) -> Language? {
        guard let raw = environment["STEINRA_LANGUAGE"] else { return nil }
        return offered.first { $0.rawValue.caseInsensitiveCompare(raw) == .orderedSame }
    }

    /// The Mac's own list. `Locale.preferredLanguages` comes filtered by the bundle's `.lproj` folders, which follow
    /// `offered` and can lag a catalog (Cairn 2026-09-12: it collapsed to English and hid a translation it had); the
    /// global domain's list is the Mac's — read there and not through `UserDefaults.standard`, because the app writes
    /// its own domain's `AppleLanguages` so AppKit's menus follow the pick (`Language.appKitLanguages`).
    static var systemLanguages: [String] {
        let global = UserDefaults.standard.persistentDomain(forName: UserDefaults.globalDomain)?["AppleLanguages"]
            as? [String] ?? []
        return global.isEmpty ? Locale.preferredLanguages : global
    }

    /// The pick a start begins with: the language he gave Steinra in System Settings › Language & Region › Applications. Steinra writes its
    /// own pick to that list too (`LanguageChoice.tellAppKit`), so another language there was set after it, and none there means that he
    /// took Steinra out of the list: the Mac's again. macOS changed Steinra's menus then, and its pages went on in the old one (T206).
    /// - kept: Steinra's own pick, for a list that begins with a language it does not speak. - list: the app's own `AppleLanguages`.
    public static func startingPick(kept: Language?, list: [String]?) -> Language? { list?.first.flatMap { match($0) ?? kept } }

    /// The first of `identifiers` Steinra speaks, or English.
    static func resolve(from identifiers: [String], among spoken: [Language] = offered) -> Language {
        for identifier in identifiers {
            if let language = match(identifier, among: spoken) { return language }
        }
        return .en
    }

    /// A Mac tag onto a spoken language — shared-brain §8's rule: the full tag, then language + script, then the
    /// language alone; a Chinese tag with no script is read by its region (TW, HK, MO write Traditional), `yue` reads
    /// Traditional, `no` and `nn` are Bokmål, and a regional English follows Apple's own pick between American and
    /// British (macOS's answers written down by `scripts/format-tables.swift`, not a list typed here).
    static func match(_ identifier: String, among spoken: [Language] = offered) -> Language? {
        let parts = identifier.split(whereSeparator: { $0 == "-" || $0 == "_" }).map(String.init)
        guard let base = parts.first?.lowercased(), !base.isEmpty else { return nil }
        func find(_ tag: String) -> Language? {
            spoken.first { $0.rawValue.caseInsensitiveCompare(tag) == .orderedSame }
        }
        if let whole = find(parts.joined(separator: "-")) { return whole }
        if parts.count > 1, let first = find(base + "-" + parts[1]) { return first }
        switch base {
        case "zh":
            if parts.contains(where: { $0.caseInsensitiveCompare("Hant") == .orderedSame }) { return find("zh-Hant") }
            if parts.contains(where: { $0.caseInsensitiveCompare("Hans") == .orderedSame }) { return find("zh-Hans") }
            let region = parts.dropFirst().first { $0.count == 2 } ?? ""
            let traditional = ["TW", "HK", "MO"].contains { $0.caseInsensitiveCompare(region) == .orderedSame }
            return find(traditional ? "zh-Hant" : "zh-Hans")
        case "yue": return find("zh-Hant")
        case "no", "nn": return find("nb")
        case "en":
            // macOS's own pick between English and British English (`Bundle.preferredLocalizations`), kept as a list of
            // regions: Windows' Foundation does no region fallback (T51). FormatTableTests ties the list to macOS.
            let region = parts.dropFirst().first { $0.count == 2 || ($0.count == 3 && $0.allSatisfy(\.isNumber)) }
            if let region, FormatTables.britishEnglishRegions.contains(region.uppercased()), let british = find("en-GB") {
                return british
            }
            return find("en") ?? find("en-GB")
        default: return find(base)
        }
    }
}

// MARK: - The language's own rules

extension Language {
    /// Capitals, number grouping, a language's name in a sentence.
    public var locale: Locale { Locale(identifier: rawValue) }

    /// The locale SwiftUI draws in: the app's language for words, numbers and dates, the Mac's own 12- or 24-hour clock.
    /// Without it a view's own formatting followed the Mac's region, not the app's language (Cairn 2026-11-07, F4).
    public var interfaceLocale: Locale {
        var parts = Locale.Components(identifier: rawValue)
        parts.hourCycle = Locale.autoupdatingCurrent.hourCycle
        return Locale(components: parts)
    }

    /// Arabic, Hebrew, Persian, Urdu, Uyghur, Yiddish and Sindhi run from the right; Foundation is asked, so a language
    /// added later is answered the same way. The layout turns from the root by the app's language, not the Mac's.
    public var writesRightToLeft: Bool { Self.fromTheRight.contains(self) }
    /// Asked once: every sentence with a value in it wants to know (`Strings.format`).
    private static let fromTheRight = Set(allCases.filter { Locale.Language(identifier: $0.rawValue).characterDirection == .rightToLeft })
}

extension Language {
    /// The language's own name for a picker row, the label's part after " / " ("Deutsch"); the label itself where the
    /// two are one word ("Afrikaans", "English (UK)").
    public var ownName: String {
        label.components(separatedBy: " / ").last ?? label
    }
}
