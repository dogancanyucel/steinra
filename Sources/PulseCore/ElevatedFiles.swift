/// The request and report files an elevated copy of Steinra is started with (T96 leftovers, T103 background items):
/// read back from its own command line, never trusted beyond their shape.
public enum ElevatedFiles {
    /// The two paths after their flags; nil unless both are absolute paths ending in their fixed names in the same
    /// folder - such a run changes nothing.
    public static func read(_ arguments: [String], request: (flag: String, name: String),
                            report: (flag: String, name: String)) -> (request: String, report: String)? {
        func value(_ flag: String) -> String? {
            guard let index = arguments.firstIndex(of: flag), index + 1 < arguments.count else { return nil }
            return arguments[index + 1]
        }
        guard let requestPath = value(request.flag), let reportPath = value(report.flag) else { return nil }
        func folder(_ path: String, _ name: String) -> String? {
            guard path.count > 3, path.first?.isLetter == true, path.dropFirst().hasPrefix(":\\"), !path.contains(".."),
                  path.lowercased().hasSuffix("\\" + name) else { return nil }
            return String(path.dropLast(name.count + 1)).lowercased()
        }
        guard let a = folder(requestPath, request.name), let b = folder(reportPath, report.name), a == b else { return nil }
        return (requestPath, reportPath)
    }
}
