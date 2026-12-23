import Foundation
import PulseCore
import Testing
import WinSDK
@testable import PulseWinProbes

/// T202: the files between a page and its elevated copy sit in the owner's `%LOCALAPPDATA%\Steinra`, which any program
/// running as the owner can write while Windows' permission prompt is open. Each attack is played on a throwaway folder:
/// a request rewritten after the owner confirmed, a report file made again, a folder turned into a junction.
@Suite(.serialized) struct ElevatedHandoffTests {
    let root = NSTemporaryDirectory().replacingOccurrences(of: "/", with: "\\") + "handoff-\(UUID().uuidString)"
    var fm: FileManager { .default }

    func folder(_ name: String) throws -> String {
        let path = root + "\\" + name
        try fm.createDirectory(atPath: path, withIntermediateDirectories: true)
        return path
    }

    func junction(_ link: String, to target: String) throws {
        let mklink = Process()
        mklink.executableURL = URL(fileURLWithPath: "C:\\Windows\\System32\\cmd.exe")
        mklink.arguments = ["/c", "mklink", "/J", link, target]
        mklink.standardOutput = FileHandle.nullDevice
        try mklink.run(); mklink.waitUntilExit()
        try #require(mklink.terminationStatus == 0, "mklink /J made no junction")
    }

    /// Junctions are removed as links first (`rmdir` never follows one), then the folder.
    func clean() {
        if let all = fm.enumerator(atPath: root)?.allObjects as? [String] {
            for rel in all.sorted(by: >) {
                let path = root + "\\" + rel
                let attributes = withWide(path) { GetFileAttributesW($0) }
                if attributes != INVALID_FILE_ATTRIBUTES, attributes & DWORD(FILE_ATTRIBUTE_REPARSE_POINT) != 0 {
                    _ = withWide(path) { RemoveDirectoryW($0) }
                }
            }
        }
        try? fm.removeItem(atPath: root)
    }

    @Test func aRequestRewrittenAfterItsDigestIsNotRead() throws {
        defer { clean() }
        let request = try folder("Steinra") + "\\leftovers-request.txt"
        let sha = try ElevatedHandoff.writeRequest("folder\tC:\\Program Files\\Gone\n", to: request)
        #expect(ElevatedHandoff.readRequest(request, sha: sha) == "folder\tC:\\Program Files\\Gone\n")
        // Another program adds a line while the prompt is open.
        let handle = try FileHandle(forWritingTo: URL(fileURLWithPath: request))
        try handle.seekToEnd(); try handle.write(contentsOf: Data("machineKey\tSOFTWARE\\Security Tool\n".utf8)); try handle.close()
        #expect(ElevatedHandoff.readRequest(request, sha: sha) == nil, "a rewritten request is never read")
    }

    @Test func theReportGoesOnlyIntoTheFileThePageMade() throws {
        defer { clean() }
        let report = try folder("Steinra") + "\\leftovers-report.txt"
        let id = try #require(ElevatedHandoff.newReport(report))
        #expect(ElevatedFiles.isFileID(id))
        #expect(ElevatedHandoff.writeReport("ok\tfolder\n", to: report, id: id))
        #expect(ElevatedHandoff.readReport(report, id: id) == "ok\tfolder\n")
        // Made again by someone else: another file under the same name is neither written nor read as the answer.
        try fm.removeItem(atPath: report)
        try Data("someone else's".utf8).write(to: URL(fileURLWithPath: report))
        #expect(!ElevatedHandoff.writeReport("ok\tfolder\n", to: report, id: id))
        #expect(try String(contentsOfFile: report, encoding: .utf8) == "someone else's")
        #expect(ElevatedHandoff.readReport(report, id: id) == nil)
        // A new run's report is not written by the copy of a run that timed out.
        let next = try #require(ElevatedHandoff.newReport(report))
        #expect(next != id && !ElevatedHandoff.writeReport("late", to: report, id: id))
    }

    /// The folder became a junction to a system folder after the page made the report: the copy writes nothing there.
    @Test func aReportFolderTurnedIntoAJunctionIsNotWritten() throws {
        defer { clean() }
        let system = try folder("System32")
        try Data("a system file".utf8).write(to: URL(fileURLWithPath: system + "\\leftovers-report.txt"))
        let own = try folder("Steinra")
        let id = try #require(ElevatedHandoff.newReport(own + "\\leftovers-report.txt"))
        try fm.moveItem(atPath: own, toPath: root + "\\Steinra-moved")
        try junction(own, to: system)
        #expect(!ElevatedHandoff.writeReport("ok", to: own + "\\leftovers-report.txt", id: id))
        #expect(try String(contentsOfFile: system + "\\leftovers-report.txt", encoding: .utf8) == "a system file")
    }

    /// The elevated copy's `.reg` copies: written where asked, never through a junction, never over a file.
    @Test func aCopyIsWrittenOnlyAtItsOwnPath() throws {
        defer { clean() }
        let own = try folder("Steinra")
        #expect(InstalledApps.writeNew(Array("REGEDIT4".utf8), at: own + "\\Key 1.reg") == nil)
        #expect(try String(contentsOfFile: own + "\\Key 1.reg", encoding: .utf8) == "REGEDIT4")
        #expect(InstalledApps.writeNew(Array("other".utf8), at: own + "\\Key 1.reg") != nil, "never over a file")
        #expect(try String(contentsOfFile: own + "\\Key 1.reg", encoding: .utf8) == "REGEDIT4")
        let system = try folder("System32")
        try junction(root + "\\Linked", to: system)
        #expect(InstalledApps.writeNew(Array("REGEDIT4".utf8), at: root + "\\Linked\\Key 2.reg") == .notPermitted)
        #expect(!fm.fileExists(atPath: system + "\\Key 2.reg"), "the file made through the junction is removed again")
        // T223: the profile itself lies elsewhere behind a junction: every copy was refused there, so nothing could be removed at all.
        let moved = try folder("Moved\\Local\\Steinra")
        try junction(root + "\\Profile", to: root + "\\Moved")
        try junction(root + "\\Moved\\Local\\Other", to: system)
        let local = root + "\\Profile\\Local"
        #expect(InstalledApps.writeNew(Array("REGEDIT4".utf8), at: local + "\\Steinra\\Key 3.reg", base: local) == nil)
        #expect(fm.fileExists(atPath: moved + "\\Key 3.reg"))
        #expect(InstalledApps.writeNew(Array("REGEDIT4".utf8), at: local + "\\Other\\Key 4.reg", base: local) == .notPermitted)
        #expect(!fm.fileExists(atPath: system + "\\Key 4.reg"))
    }
}
