import Foundation

/// One report of a kernel panic, as macOS writes it into /Library/Logs/DiagnosticReports when it is up again (T352): a line of JSON about the report, then one with the panic itself.
public struct MacPanic: Sendable, Equatable {
    /// When the report was written: the Mac was up again.
    public var time: Date
    /// The first kernel extension of another maker's that the panic's own trace names; nil where it names none. Apple's stand in the trace of nearly every panic and say nothing of the cause.
    public var driver: String?
    public init(time: Date, driver: String? = nil) { self.time = time; self.driver = driver }

    /// "panic-full-2026-12-28-051426.0002.panic", "panic-base-…", and "Kernel_2026-…panic" of older ones; ".ips" is the ending of macOS's newer reports.
    public static func isReport(_ name: String) -> Bool {
        ["panic-full-", "panic-base-", "Kernel_", "Kernel-"].contains(where: name.hasPrefix) && [".panic", ".ips"].contains(where: name.hasSuffix)  // not words: files' names
    }

    /// - text: the report, or its beginning: the trace stands in the first lines.
    public init?(report text: String) {
        guard let end = text.firstIndex(where: \.isNewline), let head = try? JSONSerialization.jsonObject(with: Data(text[..<end].utf8)) as? [String: Any],
              head["bug_type"] as? String == Self.kind, let time = (head["timestamp"] as? String).flatMap(Self.date) else { return nil }
        self.init(time: time, driver: Self.driver(in: text[end...]))
    }
    /// macOS's number for a panic among its reports.
    static let kind = "210"

    /// "2026-12-28 05:14:26.00 +0100", as every report of macOS's has it.
    static func date(_ text: String) -> Date? {
        let format = DateFormatter()
        format.locale = Locale(identifier: "en_US_POSIX")
        format.calendar = Calendar(identifier: .gregorian)
        format.dateFormat = "yyyy-MM-dd HH:mm:ss.SS Z"
        return format.date(from: text)
    }

    /// `Kernel Extensions in backtrace:\n   com.maker.driver(1.2)[UUID]@0x…`: the line breaks stand in the JSON as a backslash and an n.
    static func driver(in body: Substring) -> String? {
        guard let from = body.range(of: "Kernel Extensions in backtrace:") else { return nil }  // not words: the report's own
        for line in body[from.upperBound...].replacingOccurrences(of: "\\n", with: "\n").split(separator: "\n").prefix(40) {
            guard let open = line.firstIndex(of: "(") else { break }
            let name = line[..<open].trimmingCharacters(in: .whitespaces)
            if name.hasPrefix("dependency:") { continue }
            guard name.contains("."), let plain = SystemCrash.fileName(name) else { break }
            if !plain.hasPrefix("com.apple.") { return plain }
        }
        return nil
    }
}
