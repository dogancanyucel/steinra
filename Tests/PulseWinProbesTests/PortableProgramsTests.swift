import Foundation
import PulseCore
import Testing
import WinSDK
@testable import PulseWinProbes

/// Portable programs (T85), run against this machine: a made-up program unzipped into Downloads - a folder with a
/// program file at its top and a scheduled task of the owner's that starts it - is listed with no Uninstall entry, and
/// its folder and task are its pieces. The task never runs (its one start is a year away); everything goes after.
@Suite(.serialized) struct PortableProgramsTests {
    struct Fixture {
        let id = "ZzT85Probe" + String(UUID().uuidString.prefix(8))
        let places: WinPlaces
        let downloads: String
        var folder: String { downloads + "\\" + id }
        var program: String { folder + "\\" + id + ".exe" }

        init() throws {
            places = try #require(InstalledApps.places())
            downloads = try #require(PortablePrograms.knownFolders().first { $0.lowercased().hasSuffix("\\downloads") })
            try FileManager.default.createDirectory(atPath: folder, withIntermediateDirectories: true)
            try Data([1, 2, 3, 4]).write(to: URL(fileURLWithPath: program))
            #expect(TaskFixture.schtasks(["/Create", "/TN", id, "/TR", program, "/SC", "ONCE", "/ST", "23:59",
                                          "/SD", TaskFixture.yearAway(), "/F"]) == 0)
        }

        func cleanUp() {
            _ = TaskFixture.schtasks(["/Delete", "/TN", id, "/F"])
            try? FileManager.default.removeItem(atPath: folder)
            // The folder and the task's .xml copy went to the owner's Recycle Bin: taken out again.
            TestRecycleBin.purge(containing: id)
        }
    }

    @Test func aProgramUnzippedIntoDownloadsIsListedWithItsFolderAndTask() throws {
        let f = try Fixture()
        defer { f.cleanUp() }
        let started = ThreadClock.seconds()
        let found = PortablePrograms.find(places: f.places, installed: InstalledApps.registered())
        let cpu = ThreadClock.seconds() - started
        let entry = try #require(found.first { $0.installLocation?.lowercased() == f.folder.lowercased() })
        #expect(entry.isPortable && entry.name == f.id && entry.estimatedBytes == 4)
        #expect(!found.contains { $0.installLocation?.lowercased() == f.downloads.lowercased() }, "Downloads itself is never one")
        // The list's own CPU time, not wall time (T125): 0.67 s CPU in 1.2 s wall on a quiet laptop (2026-12-12), while a
        // full one stretched the wall time to 103 s. 10 s still catches a walk gone too deep.
        #expect(cpu < 10, "the list waits for it: \(cpu) s of CPU")
        let pieces = InstalledApps.pieces(entry, all: InstalledApps.desktop(), places: f.places)
        let folder = try #require(pieces.first { $0.piece.kind == .installFolder })
        #expect(folder.piece.match == .exact && folder.holdsPrograms && !folder.tickedByDefault && !folder.needsAdmin)
        let task = try #require(pieces.first { $0.piece.kind == .task })
        #expect(task.piece.path == "\\" + f.id && task.piece.match == .exact && !task.tickedByDefault)
    }

    /// The move takes the folder first, so the task's program is gone when T96's pass removes the task.
    @Test func theFolderGoesFirstAndThenItsTask() throws {
        let f = try Fixture()
        defer { f.cleanUp() }
        let entry = WinPortableRules.entry(folder: f.folder, name: f.id, publisher: nil, version: nil, bytes: 4)
        let pieces = InstalledApps.pieces(entry, all: InstalledApps.desktop(), places: f.places)
        let folder = try #require(pieces.first { $0.piece.kind == .installFolder })
        let task = try #require(pieces.first { $0.piece.kind == .task }.flatMap(WinUninstallRules.gonePiece))
        let early = GoneLeftovers.removeOwn([task], places: f.places)
        #expect(early.failures.map(\.why) == [.stillInstalled(f.id + ".exe")], "its program is still there")
        let failures = withCOMApartment { InstalledApps.remove([folder.piece], entry: entry, all: InstalledApps.desktop(), places: f.places, owner: 0) }
        #expect(failures.isEmpty, "\(failures)")
        #expect(!FileManager.default.fileExists(atPath: f.folder))
        let own = GoneLeftovers.removeOwn([task], places: f.places)
        #expect(own.failures.isEmpty && own.elevate.isEmpty, "\(own.failures)")
        #expect(!BackgroundItems.read(windowsFolder: f.places.windows).items.contains { $0.key == "\\" + f.id })
    }

    func withCOMApartment<T>(_ body: () -> T) -> T {
        let started = CoInitializeEx(nil, DWORD(COINIT_APARTMENTTHREADED.rawValue))
        defer { if started >= 0 { CoUninitialize() } }
        return body()
    }
}
