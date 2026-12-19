import Foundation

/// A path as people read it, with the home folder as `~` ("~/Documents", "~\Documents"). Shared code cannot use
/// NSString's tilde abbreviation: Foundation on Windows does not have it, and the Your folders sentence that used it
/// stopped the laptop's build (2026-12-15; HomePathTests refuses it in shared modules). Plain text rule, so every
/// platform's tests run it.
public enum HomePath {
    public static func tilde(_ path: String, home: String = NSHomeDirectory()) -> String {
        guard !home.isEmpty else { return path }
        if path == home { return "~" }
        for separator in ["/", "\\"] where path.hasPrefix(home + separator) {
            return "~" + path.dropFirst(home.count)
        }
        return path
    }
}
