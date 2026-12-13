import Foundation
import Testing
@testable import PulseCore
@testable import PulseProbes

/// T81: the folder read and Steinra's own list on disk.
@Suite struct CrashProbeTests {
    let dir = FileManager.default.temporaryDirectory.appendingPathComponent("pulse-crash-\(UUID().uuidString)")
    var reports: URL { dir.appendingPathComponent("DiagnosticReports") }
    var probe: CrashProbe {
        CrashProbe(store: StoredJSON(url: dir.appendingPathComponent("crashes.json"), fresh: Crashes.Log.empty))
    }

    /// A report cut down to what `Crashes.parse` reads (CrashesTests holds the full-shaped one; test targets share no code).
    static func report(bundleID: String = ThisApp.bundleID, incident: String) -> String {
        #"{"app_name":"Steinra","timestamp":"2026-11-22 00:25:17.00 +0100","bundleID":"\#(bundleID)","bug_type":"309","incident_id":"\#(incident)"}"#
            + "\n" + #"{"procPath":"/Applications/Steinra.app/Contents/MacOS/Steinra","exception":{"type":"EXC_CRASH"}}"#
    }

    static func record(_ id: String) -> Crashes.Record {
        Crashes.Record(id: id, date: Date(), part: .app, version: nil, kind: nil, file: id + ".ips")
    }

    func write(_ name: String, _ text: String, in folder: URL? = nil) throws {
        let f = folder ?? reports
        try FileManager.default.createDirectory(at: f, withIntermediateDirectories: true)
        try text.write(to: f.appendingPathComponent(name), atomically: true, encoding: .utf8)
    }

    @Test func ourCrashIsFoundAndOthersAreLeft() async throws {
        defer { try? FileManager.default.removeItem(at: dir) }
        try write("Steinra-2026-11-22-002517.ips", Self.report(incident: "ours"))
        try write("Steinra-2026-11-23-002517.ips", Self.report(bundleID: "com.stonefoldstudio.steinra", incident: "sim"))
        try write("Blender-2026-11-22-002517.ips", Self.report(incident: "blender"))
        let r = await probe.refresh(folders: [reports, reports.appendingPathComponent("Retired")], now: Date())
        #expect(r.readable && r.log.records.map(\.id) == ["ours"])
    }

    /// The same report in both folders, and the same read twice, is one crash; the file on disk holds it.
    @Test func aReportReadTwiceIsOneCrashAndIsSaved() async throws {
        defer { try? FileManager.default.removeItem(at: dir) }
        try write("Steinra-1.ips", Self.report(incident: "one"))
        try write("Steinra-1.ips", Self.report(incident: "one"), in: reports.appendingPathComponent("Retired"))
        let folders = [reports, reports.appendingPathComponent("Retired")]
        _ = await probe.refresh(folders: folders, now: Date())
        let again = await probe.refresh(folders: folders, now: Date())
        #expect(again.log.records.count == 1)
        let disk = StoredJSON(url: dir.appendingPathComponent("crashes.json"), fresh: Crashes.Log.empty).load()
        #expect(disk == .ok(again.log))
    }

    /// An unreadable folder is "not known", never "no crash", and keeps what Steinra saw before.
    @Test func anUnreadableFolderIsNotKnownAndKeepsTheList() async throws {
        defer { try? FileManager.default.removeItem(at: dir) }
        try write("Steinra-1.ips", Self.report(incident: "one"))
        _ = await probe.refresh(folders: [reports], now: Date())
        let gone = await probe.refresh(folders: [dir.appendingPathComponent("missing")], now: Date())
        #expect(!gone.readable && gone.log.records.map(\.id) == ["one"])
    }

    @Test func markSeenClearsTheDotAndIsSaved() async throws {
        defer { try? FileManager.default.removeItem(at: dir) }
        try write("Steinra-1.ips", Self.report(incident: "one"))
        let r = await probe.refresh(folders: [reports], now: Date())
        #expect(Crashes.unseen(r.log) == 1)
        let seen = await probe.refresh(folders: [reports], thenSeen: true, now: Date())
        #expect(Crashes.unseen(seen.log) == 0)
        let reread = await probe.refresh(folders: [reports], now: Date())
        #expect(Crashes.unseen(reread.log) == 0)
    }

    /// T124 (the laptop's 8b9140a1): the page shows the crash it just found, seen, even when crashes.json cannot be
    /// saved; the old two steps (save, then read the file again for the seen list) showed the old, empty list.
    @Test func aCrashJustFoundIsListedAndSeenWhenTheSaveFails() async throws {
        defer { try? FileManager.default.removeItem(at: dir) }
        try write("Steinra-1.ips", Self.report(incident: "one"))
        // A file where crashes.json's folder should be: nothing saved is read, every save fails.
        let blocker = dir.appendingPathComponent("blocked")
        try Data("x".utf8).write(to: blocker)
        let blocked = CrashProbe(store: StoredJSON(url: blocker.appendingPathComponent("crashes.json"),
                                                   fresh: Crashes.Log.empty))
        let r = await blocked.refresh(folders: [reports], thenSeen: true, now: Date())
        #expect(r.readable && r.log.records.map(\.id) == ["one"])
        #expect(Crashes.unseen(r.log) == 0)
    }

    @Test func theReportIsFoundWhileMacOSKeepsIt() throws {
        defer { try? FileManager.default.removeItem(at: dir) }
        try write("Steinra-1.ips", "x", in: reports.appendingPathComponent("Retired"))
        let r = Self.record("Steinra-1")
        #expect(CrashProbe.reportURL(r, folders: [reports, reports.appendingPathComponent("Retired")])?.lastPathComponent == "Steinra-1.ips")
        #expect(CrashProbe.reportURL(Self.record("gone"), folders: [reports]) == nil)
    }
}
