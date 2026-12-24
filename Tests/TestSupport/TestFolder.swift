import Foundation

/// A folder of a test's own under the temporary folder, not made yet, and gone with the suite that holds it: keep it in a
/// property of the suite. A suite that kept only the path left its folder behind on every run (3,800 of them in the owner's
/// temporary folder by 2026-12-22, T196). A local one is let go after its last use: there, `defer` a removal instead.
public final class TestFolder: Sendable {
    public let url: URL
    public var path: String { url.path }

    public init(_ name: String) {
        url = FileManager.default.temporaryDirectory.appendingPathComponent("\(name)-\(UUID().uuidString)")
    }

    deinit { try? FileManager.default.removeItem(at: url) }
}

#if canImport(Darwin)
/// Asks every 50 ms until it holds, a minute at most. A test that starts a real program waits for the Mac to get to it: at a load of 320, and slowed for the project the owner had put
/// first, one had not begun in eighteen seconds, and a red round read as if its own rule had broken (T284, 2026-12-24). Where it holds at once it costs nothing.
@discardableResult public func soon(_ holds: () -> Bool) -> Bool {
    for _ in 0..<1200 {
        if holds() { return true }
        usleep(50_000)
    }
    return holds()
}

/// Settings a test may write, kept in memory. A named suite left an empty file in the owner's Library/Preferences on every
/// run: macOS writes one even for a suite emptied again (75 by 2026-12-22, T196).
public final class MemoryDefaults: UserDefaults, @unchecked Sendable {
    private var values: [String: Any] = [:]

    public init() { super.init(suiteName: nil)! }

    public override func object(forKey key: String) -> Any? { values[key] }
    public override func string(forKey key: String) -> String? { values[key] as? String }
    public override func stringArray(forKey key: String) -> [String]? { values[key] as? [String] }
    public override func set(_ value: Any?, forKey key: String) { values[key] = value }
    public override func removeObject(forKey key: String) { values[key] = nil }
}
#endif
