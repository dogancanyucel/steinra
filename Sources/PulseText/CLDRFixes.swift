/// Where CLDR's own data for a language is a placeholder or broken, Steinra's words stand in (T186). Measured
/// 2026-12-19: CLDR's ug.xml (main, "contributed") holds the English "{0} and {1}" as Uyghur's list and "{0}h" / "{0}m" as
/// its narrow units, Yoruba's list glues "àti" to the next item ("àti6"), and Latin has no unit words, so ICU falls to
/// English with English plurals ("1 hours"). The data is CLDR's, not one platform's, so `Format` reads this on both;
/// `CLDRFixTests` sweeps every language for English words and a number glued to a word, so a language a later CLDR
/// breaks fails there, and a language CLDR mends can leave this file.
enum CLDRFixes {
    /// A list: two items alone, the joint between earlier items, the last joint.
    struct ListWords: Sendable {
        let two: String
        let comma: String
        let end: String
    }

    /// Uyghur "ۋە" (and) and the Arabic comma; Latin "et"; Yoruba's own "àti" with its space.
    static let lists: [String: ListWords] = [
        "ug": ListWords(two: "{0} ۋە {1}", comma: "{0}، {1}", end: "{0} ۋە {1}"),
        "la": ListWords(two: "{0} et {1}", comma: "{0}, {1}", end: "{0} et {1}"),
        "yo": ListWords(two: "{0} àti {1}", comma: "{0}, {1}", end: "{0}, {1}"),
    ]

    /// Hours and minutes of one span. Uyghur joins its units by a space, as Turkish does ("1 sa. 5 dk."): a span is a
    /// measure, not a list of things.
    static let unitPairs: [String: String] = ["ug": "{0} {1}", "yo": "{0} àti {1}"]

    /// Narrow units that are placeholders ("1h", Yoruba "6/ìṣ", "ọj 7"): the abbreviated ones are written, as CLDR's
    /// root does for every language without narrow units of its own.
    static let narrowAsAbbreviated: Set<String> = ["ug", "yo"]

    /// No unit words of its own: the root's symbols ("1 h, 6 min", "7 d"), what Corsican and Esperanto already get.
    static let rootUnits: Set<String> = ["la"]

    /// The counts of months Steinra writes (`OldFiles.months`), for a language DateComponentsFormatter writes in English: Latin
    /// read "documenta non aperta per 3 months".
    static let months: [String: [Int: String]] = ["la": [3: "3 menses", 12: "12 menses"]]

    static func join(_ items: [String], _ words: ListWords) -> String {
        switch items.count {
        case 0: return ""
        case 1: return items[0]
        case 2: return fill(words.two, items[0], items[1])
        default:
            let head = items.dropLast().dropFirst().reduce(items[0]) { fill(words.comma, $0, $1) }
            return fill(words.end, head, items[items.count - 1])
        }
    }

    static func fill(_ pattern: String, _ first: String, _ second: String) -> String {
        pattern.replacingOccurrences(of: "{0}", with: first).replacingOccurrences(of: "{1}", with: second)
    }
}
