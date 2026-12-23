import Foundation
import PulseCore
import PulseProbes

/// The Steinra this helper stands in. It is opened by its path: by the identifier macOS picks one of the copies it knows, and a build in
/// `dist/` or on a mounted image is one (T206).
enum OwnApp {
    /// By its real path: the process list names programs that way. nil for a helper outside an app (a build's).
    static let url: URL? = {
        guard let me = Bundle.main.executablePath, let real = realpath(me, nil) else { return nil }
        defer { free(real) }
        let app = URL(fileURLWithPath: String(cString: real)).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        return app.pathExtension == "app" ? app : nil
    }()

    /// Behind what he works in.
    static func open() { _ = Subprocess.run("/usr/bin/open", ["-g"] + (url.map { [$0.path] } ?? ["-b", ThisApp.bundleID]), timeout: 10) }
}
