import Foundation

/// One rule for every file Steinra replaces whole (LESSONS 2026-12-05: one shared retry helper for every writer):
/// atomic, so a reader never sees half a file, and tried again for `wait` while Windows refuses the replacement because
/// a virus scanner or a backup holds the file for a moment. The gate's files went through it; Steinra's own lists
/// (held.json, slowed.json, kept, game mode's) wrote once and lost the write - a pause then crash left a process paused
/// for good, a game mode then crash its lowered priorities (T202, G3-4).
public enum AtomicFile {
    public static let wait: TimeInterval = 0.25

    /// A copy of Steinra that only looks reads his files and writes none (Windows' `measuringCopy`, set once as it starts): his crash dot went out, and a
    /// folder stood in Your folders, for one that was to touch nothing (T223, B7 and E5).
    nonisolated(unsafe) public static var isReadOnly = false

    public static func replace(_ url: URL, with data: Data, wait: TimeInterval = wait, readOnly: Bool = isReadOnly) throws {
        guard !readOnly else { throw CocoaError(.fileWriteNoPermission) }
        let started = Date()
        while true {
            do { return try data.write(to: url, options: .atomic) } catch {
                if Date().timeIntervalSince(started) >= wait { throw error }
                Thread.sleep(forTimeInterval: 0.02)
            }
        }
    }
}
