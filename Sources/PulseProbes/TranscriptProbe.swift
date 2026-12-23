import Foundation
import PulseCore

/// When each Claude Code transcript of a working folder was last written (T28). Only the files' modification dates
/// are read, never their text: what a session said stays private to it.
public enum TranscriptProbe {
    /// Claude Code's own folder; `CLAUDE_CONFIG_DIR` moves it.
    public static var claudeFolder: URL {
        ProcessInfo.processInfo.environment["CLAUDE_CONFIG_DIR"].map { URL(fileURLWithPath: $0) }
            ?? FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(".claude")
    }
    public static var projectsFolder: URL { claudeFolder.appendingPathComponent("projects") }
}

/// The transcripts' write times for My jobs' five-second reads, without listing each folder every time (T145, 2026-12-18:
/// a 30 s sample of Steinra with My jobs open spent 92 of its busy samples listing transcript folders - Cairn's held 455
/// files, 217 transcripts, each dated by a stat - against 49 reading the process list; the page cost 1.26-1.52 % CPU
/// over a 1 % budget). A folder is listed again only when its own date changes (a transcript added or removed) or
/// `fullEvery` has passed; in between only the `head` newest transcripts are dated again, which holds every live
/// session's own file (`SessionActivity.states` reads one per session). An older transcript written again (a resumed
/// session) is seen at the next full listing, well inside `SessionActivity.activeWindow`.
public final class TranscriptWatch: @unchecked Sendable {
    public static let shared = TranscriptWatch()
    public static let fullEvery: TimeInterval = 60
    public static let head = 8

    private struct Folder {
        var files: [(url: URL, date: Date)]
        var listedAt: Date
        var folderDate: Date
    }
    private let projects: URL
    private let lock = NSLock()
    private var folders: [String: Folder] = [:]

    public init(projects: URL = TranscriptProbe.projectsFolder) { self.projects = projects }

    /// Newest first; nil when the folder cannot be read (no transcript there yet, or Claude Code keeps them elsewhere)
    /// - unknown, not "nothing written".
    public func writes(folder: String, now: Date = Date()) -> [Date]? {
        let dir = projects.appendingPathComponent(SessionActivity.transcriptFolderName(folder))
        guard let folderDate = Self.modified(dir) else {
            lock.withLock { folders[folder] = nil }
            return nil
        }
        if let known = lock.withLock({ folders[folder] }), known.folderDate == folderDate,
           known.listedAt.isWithin(Self.fullEvery, of: now) {
            let n = min(Self.head, known.files.count)
            let fresh = known.files.prefix(n).map { ($0.url, Self.written($0.url) ?? $0.date) }
            let files = (fresh + known.files.dropFirst(n)).sorted { $0.1 > $1.1 }
            // Another reader may have listed the folder anew meanwhile: its list holds a transcript this one lacks.
            lock.withLock { if folders[folder]?.folderDate == folderDate { folders[folder]?.files = files } }
            return files.map(\.1)
        }
        guard let names = try? FileManager.default.contentsOfDirectory(atPath: dir.path) else { return nil }
        let files = names.filter { $0.hasSuffix(".jsonl") }.compactMap { name -> (url: URL, date: Date)? in
            let url = dir.appendingPathComponent(name)
            return Self.modified(url).map { (url, $0) }
        }.sorted { $0.date > $1.date }.enumerated().map { place, file in
            // Every transcript ever written is in the folder: the newest few alone can still be at work.
            place < 20 ? (url: file.url, date: Self.written(file.url) ?? file.date) : file
        }.sorted { $0.date > $1.date }
        lock.withLock { folders[folder] = Folder(files: files, listedAt: now, folderDate: folderDate) }
        return files.map(\.date)
    }

    /// When a session last wrote: its transcript or one of its subagents', which write `<id>/subagents/*.jsonl` while the session
    /// itself waits: it left the page as idle in the middle of their work (T205). A workflow's agents write one folder deeper,
    /// `subagents/workflows/<id>/*.jsonl` (T206): of those the newest few folders are looked into.
    static func written(_ transcript: URL) -> Date? {
        func names(_ folder: URL) -> [String] { (try? FileManager.default.contentsOfDirectory(atPath: folder.path)) ?? [] }
        func newest(in folder: URL) -> Date? { names(folder).filter { $0.hasSuffix(".jsonl") }.compactMap { modified(folder.appendingPathComponent($0)) }.max() }
        let agents = transcript.deletingPathExtension().appendingPathComponent("subagents"), flows = agents.appendingPathComponent("workflows")
        let recent = names(flows).map { flows.appendingPathComponent($0) }.compactMap { f in modified(f).map { (f, $0) } }.sorted { $0.1 > $1.1 }.prefix(3)
        return ([modified(transcript), newest(in: agents)] + recent.map { newest(in: $0.0) }).compactMap { $0 }.max()
    }

    /// One `stat`: a URL's resource values are cached on the URL object and would hand back an old date.
    static func modified(_ url: URL) -> Date? {
        var st = stat()
        guard stat(url.path, &st) == 0 else { return nil }
        return Date(timeIntervalSince1970: Double(st.st_mtimespec.tv_sec) + Double(st.st_mtimespec.tv_nsec) / 1e9)
    }
}
