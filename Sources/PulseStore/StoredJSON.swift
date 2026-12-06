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

    public func load() -> Loaded {
        switch WholeFile.read(url) {
        case .missing: return .missing
        case .unreadable: return .unreadable
        case .data(let data):
            guard let v = try? JSONDecoder().decode(Value.self, from: data) else { return .unreadable }
            return .ok(v)
        }
    }

    /// The value to use. An unreadable file is moved aside to `<name>.bad` (replacing an older one) before `fresh` is
    /// used, so the next save cannot overwrite what the owner might want back.
    public func current() -> Value {
        switch load() {
        case .ok(let v): return v
        case .missing: return fresh
        case .unreadable:
            let bad = url.appendingPathExtension("bad")
            let name = url.lastPathComponent
            try? FileManager.default.removeItem(at: bad)
            do { try FileManager.default.moveItem(at: url, to: bad) } catch {
                Self.log.error("\(name) unreadable and could not be moved aside: \(error.localizedDescription)")
            }
            Self.log.error("\(name) was unreadable; moved to \(name).bad")
            return fresh
        }
    }

    /// Atomic write (a crash mid-write leaves the old file), sorted keys so the file diffs cleanly by hand.
    public func save(_ v: Value) throws {
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        let enc = JSONEncoder()
        enc.outputFormatting = [.prettyPrinted, .sortedKeys]
        try enc.encode(v).write(to: url, options: .atomic)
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
