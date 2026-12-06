import Foundation

/// The user's real Run key is shared by every suite running at once. A test that writes a value there (T83's
/// UninstallDeepTests) holds this lock while the value is there; a test that compares two reads of the startup list holds
/// it across both (2026-12-05: Health's count and StartupItems' list each read the fixture's value once and missed it once).
enum RunKeyLock {
    static let lock = NSLock()
    static func held<T>(_ body: () throws -> T) rethrows -> T {
        lock.lock()
        defer { lock.unlock() }
        return try body()
    }
}
