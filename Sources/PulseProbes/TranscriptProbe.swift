import Foundation
import PulseCore

/// When each Claude Code transcript of a working folder was last written (T28). Only the files' modification dates
/// are read, never their text: what a session said stays private to it.
public enum TranscriptProbe {
    /// Claude Code's own folder; `CLAUDE_CONFIG_DIR` moves it.
    public static var projectsFolder: URL {
        let base = ProcessInfo.processInfo.environment["CLAUDE_CONFIG_DIR"].map { URL(fileURLWithPath: $0) }
            ?? FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(".claude")
        return base.appendingPathComponent("projects")
    }

    /// Newest first; nil when the folder cannot be read (no transcript there yet, or Claude Code keeps them elsewhere)
    /// — unknown, not "nothing written".
    public static func writes(folder: String, in projects: URL = projectsFolder) -> [Date]? {
        let dir = projects.appendingPathComponent(SessionActivity.transcriptFolderName(folder))
        guard let names = try? FileManager.default.contentsOfDirectory(at: dir, includingPropertiesForKeys: [.contentModificationDateKey])
        else { return nil }
        return names.filter { $0.pathExtension == "jsonl" }
            .compactMap { try? $0.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate }
            .sorted(by: >)
    }
}
