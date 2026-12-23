/// A job's name as an agent or a script gave it, made safe to show: one line in My jobs and in `steinra status`, which
/// other agents read. Unbounded, one name with line breaks filled the page and could pass for more lines of status (T150).
public enum JobName {
    public static let limit = 120

    /// Line breaks, control characters and marks that turn the writing direction become a space, runs of spaces one;
    /// cut at `limit`. nil when nothing is left.
    public static func tidy(_ name: String) -> String? {
        let plain = String(String.UnicodeScalarView(name.unicodeScalars.prefix(limit * 8).map { turns($0) ? " " : $0 }))
        let line = plain.split(whereSeparator: \.isWhitespace).joined(separator: " ")
        return line.isEmpty ? nil : String(line.prefix(limit))
    }

    /// The same marks out of a folder's path, never cut: a path is read to its end, and one with a line break in it printed
    /// lines of its own in `steinra status`, which scripts read (T196).
    public static func oneLine(_ path: String) -> String {
        String(String.UnicodeScalarView(path.unicodeScalars.map { turns($0) ? " " : $0 }))
    }

    private static func turns(_ s: Unicode.Scalar) -> Bool {
        s.properties.generalCategory == .control || (0x202A...0x202E).contains(s.value) || (0x2066...0x2069).contains(s.value)
    }
}
