import Foundation
import PulseCore
import Testing
import WinSDK
@testable import PulseWinProbes

/// T202 (G1-6, G1-9): the user's own removal of leftovers judges each folder again right before it goes.
@Suite(.serialized) struct OwnPassTests {
    /// A program installed again between the scan and the press owns its folder: it stays. Nobody's folder still goes.
    @Test func aFolderWhoseProgramIsBackStays() throws {
        let id = "ZzOwnPass" + String(UUID().uuidString.prefix(8))
        let real = try #require(InstalledApps.places())
        // A made-up AppData in ProgramData: a folder made under the real one lands in Claude's package (LESSONS 2026-12-05).
        let base = real.programData + "\\" + id
        var places = real
        places.home = base
        places.roaming = base + "\\Roaming"
        let folder = places.roaming + "\\" + id + "App"
        defer { try? FileManager.default.removeItem(atPath: base); TestRecycleBin.purge(containing: id) }
        try FileManager.default.createDirectory(atPath: folder, withIntermediateDirectories: true)
        try Data("x".utf8).write(to: URL(fileURLWithPath: folder + "\\settings.json"))
        let piece = WinGonePiece(kind: .folder, path: folder)
        try #require(!WinGoneRules.needsAdmin(piece, places: places) && WinGoneRules.mayOffer(folder, places: places))
        let entry = WinInstalled(source: .user, key: id, name: id + "App")
        let back = GoneLeftovers.removeOwn([piece], places: places, owners: { WinGoneRules.owners([entry], packages: []) }, starts: { GoneLeftovers.Registrations() })
        #expect(back.failures.map(\.why) == [.stillInstalled(id + "App")])
        #expect(FileManager.default.fileExists(atPath: folder), "a folder of an installed program was moved")
        // T223: a portable program unzipped into it since, with a startup entry of its own.
        let used = GoneLeftovers.removeOwn([piece], places: places, owners: { WinGoneRules.owners([], packages: []) }, starts: { GoneLeftovers.Registrations(uses: [("Tool", folder + "\\bin\\tool.exe")]) })
        #expect(used.failures.map(\.why) == [.stillInstalled("Tool")] && FileManager.default.fileExists(atPath: folder))
        let nobodys = GoneLeftovers.removeOwn([piece], places: places, owners: { WinGoneRules.owners([], packages: []) }, starts: { GoneLeftovers.Registrations() })
        #expect(nobodys.failures.isEmpty && !FileManager.default.fileExists(atPath: folder))
    }

    /// T223: what the scan had ticked goes only while it would tick it still: a maker's program installed since, a portable one unzipped into it, a write. What he
    /// ticked himself on a row that said so goes, and an uninstaller's leftovers are not asked when they were written.
    @Test func whatTheScanTickedIsAskedAgain() throws {
        let id = "ZzAsked" + String(UUID().uuidString.prefix(8)), real = try #require(InstalledApps.places()), base = real.programData + "\\" + id
        var places = real
        places.home = base
        places.roaming = base + "\\Roaming"
        let folder = places.roaming + "\\" + id + "Maker", fm = FileManager.default, piece = WinGonePiece(kind: .folder, path: folder)
        defer { try? fm.removeItem(atPath: base); TestRecycleBin.purge(containing: id) }
        let maker = WinInstalled(source: .user, key: "ZzReader", name: "ZzReader", publisher: id + "Maker")
        func make(_ files: [String], daysOld: Double = 60) throws {
            try? fm.removeItem(atPath: folder)
            for file in files {
                try fm.createDirectory(atPath: ((folder + "\\" + file) as NSString).deletingLastPathComponent, withIntermediateDirectories: true)
                try Data("x".utf8).write(to: URL(fileURLWithPath: folder + "\\" + file))
            }
            for path in [folder] + files.map({ folder + "\\" + $0 }) + files.map({ ((folder + "\\" + $0) as NSString).deletingLastPathComponent }) {
                try fm.setAttributes([.modificationDate: Date().addingTimeInterval(-daysOld * 86_400)], ofItemAtPath: path)
            }
        }
        func why(_ piece: WinGonePiece = piece, entries: [WinInstalled] = [], mentions: [(name: String, program: String)] = [], asScanned: Bool = true) -> [Refusal] {
            GoneLeftovers.removeOwn([piece], places: places, asScanned: asScanned, owners: { WinGoneRules.owners(entries, packages: []) }, starts: {
                var starts = GoneLeftovers.Registrations()
                starts.mentions = mentions
                return starts
            }).failures.map(\.why)
        }
        try make(["settings.json"])
        #expect(why(entries: [maker]) == [.stillInstalled("ZzReader")] && fm.fileExists(atPath: folder))
        #expect(why(mentions: [("Tool", folder + "\\gone.exe")]) == [.stillInstalled("Tool")])
        for (files, days) in [(["tool.exe"], 60), (["saves\\a"], 60), (["settings.json"], 2)] as [([String], Double)] {
            try make(files, daysOld: days)
            #expect(why() == [.unsafeLabel] && fm.fileExists(atPath: folder), "\(files), \(days) days old")
        }
        #expect(why(asScanned: false).isEmpty && !fm.fileExists(atPath: folder), "a program just uninstalled: written a moment ago")
        try make(["tool.exe"])
        var his = piece
        his.byHand = true
        #expect(why(his, entries: [maker]).isEmpty && !fm.fileExists(atPath: folder), "ticked by him, on a row that said why it was not")
        try make(["settings.json"])
        #expect(why().isEmpty && !fm.fileExists(atPath: folder), "as the scan found it")
        // The elevated copy asks the same of programs, on either page's request.
        try make(["bin\\tool.exe"])
        #expect(GoneLeftovers.holdsPrograms(piece) == .unsafeLabel && GoneLeftovers.holdsPrograms(his) == nil)
    }

    /// Only a path Windows says is not there is gone; one it will not open is still on the disk.
    @Test func aPathThatCannotBeOpenedIsNotGone() {
        let temp = NSTemporaryDirectory().replacingOccurrences(of: "/", with: "\\")
        #expect(DiskFolders.unreached(temp + "steinra-none-" + UUID().uuidString) == .gone)
        #expect(DiskFolders.unreached(temp + "bad<name>") == .notPermitted, "an error that is not not-found")
    }
}
