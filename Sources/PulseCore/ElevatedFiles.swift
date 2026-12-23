/// The request and report files an elevated copy of Steinra is started with (T96 leftovers, T103 background items):
/// read back from its own command line, never trusted beyond their shape.
///
/// Both files sit in the owner's `%LOCALAPPDATA%\Steinra`, which any program running as the owner can write. The command
/// line cannot change once Windows' permission prompt shows, so it carries what ties the files to the confirmed act
/// (T202): the request's SHA-256, so a request rewritten while the prompt was open is refused and nothing is done; and the
/// id of the empty report file the page made, so the copy writes only into that file - never into a file a junction or
/// link put in its place, and never into the next run's report after its own timed out.
public enum ElevatedFiles {
    public struct Handoff: Equatable, Sendable {
        public let request: String, report: String, sha: String, reportID: String
    }

    public static let shaFlag = "--request-sha256"  // not words: a flag
    public static let reportIDFlag = "--report-id"  // not words: a flag

    /// The two paths after their flags, the request's digest and the report's id; nil unless both paths are absolute
    /// paths ending in their fixed names in the same folder and the digest and id have their shapes - such a run changes
    /// nothing.
    public static func read(_ arguments: [String], request: (flag: String, name: String),
                            report: (flag: String, name: String)) -> Handoff? {
        guard let requestPath = value(arguments, request.flag), let reportPath = value(arguments, report.flag),
              let sha = value(arguments, shaFlag), isSha(sha),
              let id = value(arguments, reportIDFlag), isFileID(id) else { return nil }
        guard let a = folder(requestPath, request.name), let b = folder(reportPath, report.name), a == b else { return nil }
        return Handoff(request: requestPath, report: reportPath, sha: sha, reportID: id)
    }

    /// The flags that carry the digest and the report's id, for the page to add to its command line.
    public static func tie(sha: String, reportID: String) -> [String] { [shaFlag, sha, reportIDFlag, reportID] }

    /// The request's text when its bytes still give the digest on the command line; nil for anything else.
    public static func verified(_ bytes: [UInt8], sha: String) -> String? {
        guard isSha(sha), Sha256.hex(bytes) == sha else { return nil }
        return String(validating: bytes, as: UTF8.self)
    }

    /// 64 lowercase hex digits.
    public static func isSha(_ text: String) -> Bool {
        text.utf8.count == 64 && text.utf8.allSatisfy { ($0 >= 48 && $0 <= 57) || ($0 >= 97 && $0 <= 102) }
    }

    /// A file's identity as Windows gives it: the volume's serial (8 hex digits), a dash, the file's index (16).
    public static func isFileID(_ text: String) -> Bool {
        let parts = text.split(separator: "-", omittingEmptySubsequences: false)
        return parts.map(\.utf8.count) == [8, 16]
            && parts.allSatisfy { $0.utf8.allSatisfy { ($0 >= 48 && $0 <= 57) || ($0 >= 97 && $0 <= 102) } }
    }

    public static func value(_ arguments: [String], _ flag: String) -> String? {
        guard let index = arguments.firstIndex(of: flag), index + 1 < arguments.count else { return nil }
        return arguments[index + 1]
    }

    /// The folder of an absolute path ending in `\name`, lowercased; nil for anything else.
    public static func folder(_ path: String, _ name: String) -> String? {
        guard path.count > 3, path.first?.isLetter == true, path.dropFirst().hasPrefix(":\\"), !path.contains(".."),
              path.lowercased().hasSuffix("\\" + name) else { return nil }
        return String(path.dropLast(name.count + 1)).lowercased()
    }
}
