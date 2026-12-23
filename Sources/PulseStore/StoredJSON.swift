import Foundation
import PulseCore

/// One JSON file under `~/Library/Application Support/<ThisApp.bundleID>/` that Pulse alone writes (held.json —
/// the processes My jobs paused). The folder carries the bundle ID, so Pulse's own Uninstall finds it as an exact match.
/// Shared so the "a broken file is moved aside, never read as empty and overwritten" rule lives in one place.
public struct StoredJSON<Value: Codable & Sendable & Equatable>: Sendable {
    public enum Loaded: Equatable, Sendable {
        case missing                 // never written: `fresh` applies
        case ok(Value)
        case unreadable              // exists but does not decode — never treated as "nothing saved"
    }

    public let url: URL
    /// What a missing (or moved-aside) file means.
    public let fresh: Value

    static var log: StoreLog { StoreLog(category: "files") }

    public static func supportURL(_ file: String) -> URL {
        FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent(ThisApp.bundleID + "/" + file)
    }

    public init(url: URL, fresh: Value) { self.url = url; self.fresh = fresh }

    /// `tries` > 1 asks again, `wait` seconds apart, while the read itself fails: on Windows a backup or a virus scanner
    /// may hold the file without sharing for a moment (W9, 2026-12-20). A file that reads but does not decode is not
    /// asked again: waiting cannot mend it.
    public func load(tries: Int = 1, wait: TimeInterval = 0) -> Loaded {
        switch read(tries: tries, wait: wait) {
        case .missing: return .missing
        case .unreadable: return .unreadable
        case .data(let data):
            guard let v = decoded(data) else { return .unreadable }
            return .ok(v)
        }
    }

    /// The file's bytes, asked again `wait` seconds apart while the read itself fails; "held" and "broken" told apart
    /// by this one read, never by a second one that may find the file let go (`UnreadLists`, T202).
    func read(tries: Int = 1, wait: TimeInterval = 0) -> WholeFile {
        var read = WholeFile.read(url)
        for _ in 1..<max(tries, 1) where read == .unreadable {
            Thread.sleep(forTimeInterval: wait)
            read = WholeFile.read(url)
        }
        return read
    }

    func decoded(_ data: Data) -> Value? { try? JSONDecoder().decode(Value.self, from: data) }

    /// The value to use. An unreadable file is moved aside to `<name>.bad` (replacing an older one) before `fresh` is
    /// used, so the next save cannot overwrite what the owner might want back.
    public func current(tries: Int = 1, wait: TimeInterval = 0) -> Value {
        switch load(tries: tries, wait: wait) {
        case .ok(let v): return v
        case .missing: return fresh
        case .unreadable:
            setAside()
            return fresh
        }
    }

    /// The value to change and save back; nil while the file cannot be read nor moved aside (held without sharing on
    /// Windows), when nothing may be saved over it. A broken file is set aside first, as in `current`.
    public func forUpdate(tries: Int = 1, wait: TimeInterval = 0) -> Value? {
        switch load(tries: tries, wait: wait) {
        case .ok(let v): return v
        case .missing: return fresh
        case .unreadable: return setAside() ? fresh : nil
        }
    }

    /// Moves the file to `<name>.bad`, replacing an older one, and says whether it moved. On Windows a file held without
    /// sharing cannot be moved, and then cannot be replaced by `save` either.
    /// - readOnly: `AtomicFile.isReadOnly`: a copy of another build cannot read what his Steinra writes, and took his good list away (T223).
    @discardableResult public func setAside(readOnly: Bool = AtomicFile.isReadOnly) -> Bool {
        guard !readOnly else { return false }
        let bad = url.appendingPathExtension("bad")
        let name = url.lastPathComponent
        try? FileManager.default.removeItem(at: bad)
        do { try FileManager.default.moveItem(at: url, to: bad) } catch {
            Self.log.error("\(name) unreadable and could not be moved aside: \(error.localizedDescription)")
            return false
        }
        Self.log.error("\(name) was unreadable; moved to \(name).bad")
        return true
    }

    /// Removes the file; one already gone is removed. Asked of the removal itself, never of `fileExists`, which on
    /// Windows answers false for a file held open without sharing (`WholeFile`).
    public func remove(readOnly: Bool = AtomicFile.isReadOnly) throws {
        guard !readOnly else { throw CocoaError(.fileWriteNoPermission) }
        do { try FileManager.default.removeItem(at: url) } catch where WholeFile.isMissing(error) {}
    }

    /// Atomic write (a crash mid-write leaves the old file), tried again while Windows holds the file a moment
    /// (`AtomicFile`, T202), sorted keys so the file diffs cleanly by hand.
    /// - wait: how long a held file is tried again (a test under full load gives its own release more time).
    public func save(_ v: Value, wait: TimeInterval = AtomicFile.wait) throws {
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        let enc = JSONEncoder()
        enc.outputFormatting = [.prettyPrinted, .sortedKeys]
        try AtomicFile.replace(url, with: try enc.encode(v), wait: wait)
    }
}

/// A whole file read once, with "not there" told apart from "there but not readable" by the read's own error.
/// `fileExists` cannot tell them: on Windows it answers false for a file another program holds open without sharing (a
/// backup, a virus scanner; measured 2026-11-28, `WholeFileTests`), and here "not there" means "nothing saved", which
/// the next save overwrites. Asking first and reading after also left a gap in which the answer could change.
enum WholeFile: Sendable, Equatable {
    case missing, unreadable, data(Data)

    static func read(_ url: URL) -> WholeFile {
        do { return .data(try Data(contentsOf: url)) } catch { return isMissing(error) ? .missing : .unreadable }
    }

    /// Foundation's "no such file" codes, on both systems (a missing folder on the way is one too).
    static func isMissing(_ error: Error) -> Bool {
        guard let e = error as? CocoaError else { return false }
        return e.code == .fileReadNoSuchFile || e.code == .fileNoSuchFile
    }
}
