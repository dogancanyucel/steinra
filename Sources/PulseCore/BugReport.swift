import Foundation

/// "Report a bug" (T47; owner, 2026-11-20: bugs go to GitHub only, Steinra connects to nothing). The address opens
/// GitHub's issue form `.github/ISSUE_TEMPLATE/bug_report.yml` with the facts a maintainer asks first already typed in:
/// GitHub fills a form field from the query parameter named like the field's `id`. The person sees every value in the
/// form and can change or delete it before sending; nothing leaves the Mac until they press GitHub's own button.
/// Only three facts, the minimum CONTRIBUTING.md asks for: the version, macOS, and the chip with its memory (the
/// sensors and the gate's thresholds differ by chip and memory); from the Crashes page also one crash line (T81: date,
/// version, part, exception, incident — `Crashes.reportLine`). No process names, paths or logs — those are personal,
/// and the person adds what they choose.
public enum BugReport {
    /// The form's file name under `.github/ISSUE_TEMPLATE/`; GitHub picks the form by it (`template=`).
    public static let template = "bug_report.yml"

    /// The form fields Steinra fills, by their `id` in the template (BugReportTests ties the two).
    public enum Field: String, CaseIterable, Sendable {
        case version, macos, mac, crash
    }

    /// nil only if the base address were broken. A value that is unknown (`swift run` has no bundle version) is left
    /// out, so its field stays empty for the person to fill, rather than holding a made-up "unknown".
    public static func url(version: String?, macOS: String?, mac: String?, crash: String? = nil) -> URL? {
        let values: [(String, String?)] = [("template", template), (Field.version.rawValue, version),
                                           (Field.macos.rawValue, macOS), (Field.mac.rawValue, mac),
                                           (Field.crash.rawValue, crash)]
        let query = values.compactMap { name, value -> String? in
            guard let value = value?.trimmingCharacters(in: .whitespacesAndNewlines), !value.isEmpty else { return nil }
            return name + "=" + encode(value)
        }.joined(separator: "&")
        return URL(string: ThisApp.newIssue + "?" + query)
    }

    /// Only the characters that mean the same everywhere stay as they are. URLComponents leaves "+" (read as a space
    /// by form decoding) and "&" "=" inside a value would split it, so the value is encoded by hand.
    static func encode(_ value: String) -> String {
        let plain = CharacterSet(charactersIn: "abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789-._~")
        return value.addingPercentEncoding(withAllowedCharacters: plain) ?? ""
    }

    /// "Apple M5 · 32 GB", or only the part that is known.
    public static func macLine(chip: String?, memoryBytes: UInt64) -> String? {
        let gb = memoryBytes > 0 ? "\(memoryBytes / 1_073_741_824) GB" : nil
        let parts = [chip?.trimmingCharacters(in: .whitespaces), gb].compactMap { $0 }.filter { !$0.isEmpty }
        return parts.isEmpty ? nil : parts.joined(separator: " · ")
    }

    /// Windows' line for the form's system field: "Windows 11 (26200.7171)". Windows 11 still calls itself 10.0 and its
    /// registry's ProductName still says "Windows 10", so the build tells them apart: 22000 was Windows 11's first.
    public static func windowsLine(build: Int?, revision: Int?) -> String? {
        guard let build, build > 0 else { return nil }
        let number = revision.map { "\(build).\($0)" } ?? "\(build)"
        return "Windows \(build >= 22000 ? 11 : 10) (\(number))"
    }

    /// "26.6.2 (25G83)" from Foundation's "Version 26.6.2 (Build 25G83)"; a string in another shape is kept as it is.
    public static func macOSLine(_ processInfoString: String) -> String? {
        var s = processInfoString.trimmingCharacters(in: .whitespaces)
        if s.hasPrefix("Version ") { s.removeFirst("Version ".count) }
        s = s.replacingOccurrences(of: "(Build ", with: "(")
        return s.isEmpty ? nil : s
    }
}
