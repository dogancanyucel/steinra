import Foundation

/// Text as Windows' GDI can draw it (T229). Steinra keeps the facts of a line apart in a right-to-left language with Unicode's isolates (`factLine`,
/// `Format.list`); GDI does not know them, draws each as an empty box and reads on across them: Arabic's "5.4 GB" lay on both sides of "CPU 593%". The older
/// embeddings it does know, and a mark of the page's direction on both sides keeps what lies between two of them out of both.
public enum OlderMarks {
    /// `text` itself when it holds no isolate, as nearly every text does.
    public static func forGDI(_ text: String, language: Language = .current) -> String {
        guard text.utf16.contains(where: { (0x2066...0x2069).contains($0) }) else { return text }
        let page: Unicode.Scalar = language.writesRightToLeft ? "\u{200F}" : "\u{200E}"
        let scalars = Array(text.unicodeScalars)
        var out = String.UnicodeScalarView(), open = 0
        for (i, scalar) in scalars.enumerated() {
            switch scalar {
            case "\u{2066}", "\u{2067}", "\u{2068}":
                open += 1
                let isRight = scalar == "\u{2067}" || scalar == "\u{2068}" && startsRightToLeft(scalars[(i + 1)...])
                out.append(page)
                out.append(isRight ? "\u{202B}" : "\u{202A}")
            case "\u{2069}":
                guard open > 0 else { continue }
                open -= 1
                out.append("\u{202C}")
                out.append(page)
            default: out.append(scalar)
            }
        }
        return String(out)
    }

    /// By its first letter, as the isolate `U+2068` is read; without a letter left to right.
    private static func startsRightToLeft(_ rest: ArraySlice<Unicode.Scalar>) -> Bool {
        for scalar in rest {
            if scalar == "\u{2069}" { return false }
            if scalar.properties.isAlphabetic { return isFromTheRight(scalar) }
        }
        return false
    }

    /// A letter of a script written from right to left.
    static func isFromTheRight(_ letter: Unicode.Scalar) -> Bool {
        switch letter.value {
        case 0x0590...0x08FF, 0xFB1D...0xFDFF, 0xFE70...0xFEFF, 0x1_0800...0x1_0FFF, 0x1_E800...0x1_EFFF: true
        default: false
        }
    }
}
