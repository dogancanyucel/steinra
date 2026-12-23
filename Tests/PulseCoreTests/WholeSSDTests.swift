import Foundation
import Testing
@testable import PulseCore

/// T138: which folder counts toward which row of the whole-SSD view, and how the rows add up to the SSD.
@Suite struct WholeSSDTests {
    let home = "/Users/me"

    private func row(_ path: String, parent: SSDRow = .system(.otherSystem)) -> SSDRow {
        SSDRules.row(of: path, parent: parent, home: home)
    }

    @Test func eachFolderStartsItsRow() {
        let cases: [(String, SSDRow)] = [
            ("/Applications", .applications),
            ("/Users/me/Desktop", .home("Desktop")), ("/Users/me/.gradle", .home(".gradle")),
            ("/Users/me/.zsh_history", .home(".zsh_history")),
            ("/Users/me/Library", .home("Library")), ("/Users/me/Library/Caches", .library("Caches")),
            ("/Users/me", .otherHome), ("/Users/Shared", .shared), ("/Users/you", .shared),
            ("/System", .system(.appleDownloads)),
            ("/System/Library/AssetsV2/com_apple_MobileAsset_iOSSimulatorRuntime", .system(.simulatorRuntimes)),
            ("/System/Library/AssetsV2/com_apple_MobileAsset_watchOSSimulatorRuntime", .system(.simulatorRuntimes)),
            ("/Library/Developer/CoreSimulator", .system(.simulatorRuntimes)),
            ("/Library", .system(.sharedLibrary)),
            ("/private/var/vm", .system(.sleepImage)),
            ("/private/var/folders", .system(.tempFiles)), ("/private/tmp", .system(.tempFiles)), ("/private/var/tmp", .system(.tempFiles)),
            ("/private/var/db", .system(.systemRecords)), ("/private/var/log", .system(.systemRecords)),
            ("/opt", .system(.devTools)), ("/usr", .system(.devTools)),
        ]
        for (path, expected) in cases { #expect(row(path) == expected, "\(path)") }
    }

    @Test func aFolderNoRuleNamesKeepsItsParentsRow() {
        #expect(row("/private/etc") == .system(.otherSystem))
        #expect(row("/System/Library/AssetsV2/com_apple_MobileAsset_Siri", parent: .system(.appleDownloads)) == .system(.appleDownloads))
        #expect(row("/Users/me/Desktop/Projects", parent: .home("Desktop")) == .home("Desktop"))
        #expect(row("/Users/me/Library/Caches/pip", parent: .library("Caches")) == .library("Caches"))
        // A folder named like a home entry deeper down never starts a row.
        #expect(row("/Users/me/Desktop/Library", parent: .home("Desktop")) == .home("Desktop"))
    }

    @Test func everyRowStartsInAFolderTheWalkAsksAbout() {
        let asked = SSDRules.decisionFolders(home: home)
        for path in ["/Applications", "/Users/me/Desktop", "/Users/me/Library/Caches", "/Users/Shared", "/System",
                     "/System/Library/AssetsV2/com_apple_MobileAsset_iOSSimulatorRuntime", "/Library/Developer/CoreSimulator",
                     "/Library", "/private/var/vm", "/private/var/folders", "/private/tmp", "/private/var/log", "/opt", "/usr"] {
            let parent = String(path[..<path.lastIndex(of: "/")!])
            #expect(asked.contains(parent.isEmpty ? "/" : parent), "\(path)")
        }
        // A folder below every rule is not asked, so the walk leaves almost every folder alone.
        #expect(!asked.contains("/Users/me/Desktop"))
        #expect(!asked.contains("/private/var/folders"))
    }

    @Test func withoutFullDiskAccessTheFoldersMacOSAsksAboutStayClosed() {
        let closed = SSDRules.closed(home: home, fullDiskAccess: false)
        for p in ["/Users/me/Library", "/Users/me/Desktop", "/Users/me/Documents", "/Users/me/Downloads", "/Users/me/Pictures",
                  "/Users/me/Movies", "/Users/me/Music", "/private/var/folders"] { #expect(closed.contains(p), "\(p)") }
        #expect(SSDRules.closed(home: home, fullDiskAccess: true).isEmpty)
        // What he already said yes to is no unknown (T206); his Library stays closed whatever he answered.
        let some = SSDRules.closed(home: home, fullDiskAccess: false, granted: ["Desktop", "Documents", "Downloads"])
        #expect(some == ["/Users/me/Library", "/Users/me/Pictures", "/Users/me/Movies", "/Users/me/Music", "/private/var/folders"])
        #expect(SSDRules.closedFolders(granted: ["Desktop"]) == ["Library", "Documents", "Downloads", "Pictures", "Movies", "Music"])
        // Cloud folders are never opened, access or not.
        #expect(SSDRules.cloud(home: home) == ["/Users/me/Library/CloudStorage", "/Users/me/Library/Mobile Documents"])
    }

    @Test func volumeSplitsMacOSFromDataAndSwap() {
        let v = SSDVolume(capacity: 995, free: 131, dataUsed: 823, swapUsed: 2, purgeable: nil)
        #expect(v.used == 864)
        #expect(v.macOS == 39)
        // Readings that do not add up never go below zero.
        #expect(SSDVolume(capacity: 100, free: 10, dataUsed: 95, swapUsed: 2, purgeable: nil).macOS == 0)
        #expect(SSDVolume(capacity: 100, free: 120, dataUsed: 0, swapUsed: 0, purgeable: nil).used == 0)
    }

    private let gb: UInt64 = 1_000_000_000

    @Test func rowsAndFreeSpaceMakeTheWholeSSD() {
        let v = SSDVolume(capacity: 100 * gb, free: 20 * gb, dataUsed: 70 * gb, swapUsed: 2 * gb, purgeable: nil)
        let m = SSDMeasure(bytes: [.applications: 10 * gb, .home("Desktop"): 30 * gb, .library("Caches"): 5 * gb,
                                   .shared: 4 * gb, .system(.sleepImage): 8 * gb, .system(.tempFiles): 3 * gb])
        let s = SSDRules.sections(volume: v, measure: m, home: home)
        #expect(s.map(\.group) == [.macOS, .applications, .home, .library, .shared, .systemData])
        let rows = s.flatMap(\.lines).compactMap(\.bytes).reduce(0, +)
        #expect(rows + v.free == v.capacity)
        let system = s.first { $0.group == .systemData }!
        #expect(system.lines.first { $0.row == .system(.unattributed) }?.bytes == 10 * gb)
        #expect(system.lines.first { $0.row == .system(.swap) }?.bytes == 2 * gb)
        #expect(s.first?.lines.first?.bytes == 8 * gb)
        // System Data's rows biggest first.
        let sizes = system.lines.compactMap(\.bytes)
        #expect(sizes == sizes.sorted(by: >))
    }

    @Test func smallEntriesFoldIntoOneOtherRowAndClosedOnesAlwaysShow() {
        let v = SSDVolume(capacity: 100 * gb, free: 10 * gb, dataUsed: 90 * gb, swapUsed: 0, purgeable: nil)
        let m = SSDMeasure(bytes: [.home("Desktop"): 5 * gb, .home(".zshrc"): 4_000, .home("Notes"): 300_000_000,
                                   .otherHome: 1_000, .home("Library"): 4_096, .library("Caches"): 2 * gb, .library("Logs"): 50_000_000],
                           needsAccess: [.home("Documents")], partly: [.home("Notes")])
        let s = SSDRules.sections(volume: v, measure: m, home: home)
        let homeLines = s.first { $0.group == .home }!.lines
        #expect(homeLines.map(\.row) == [.home("Documents"), .home("Desktop"), .otherHome])
        #expect(homeLines[0].bytes == nil && homeLines[0].state == .needsAccess)
        // The Other row sums every small entry and the home folder's own; an open Library's own folder entry is no
        // home row, its few KB count only toward the SSD's total.
        // A typed sum: `bytes == 4_000 + 300_000_000 + 1_000` inside #expect crashed Swift 6.4.3's compiler on Windows
        // (0xC000001D in a UInt64? reabstraction thunk, 2026-12-15); the Mac's compiler took it.
        let otherSum: UInt64 = 4_000 + 300_000_000 + 1_000
        #expect(homeLines[2].bytes == otherSum)
        #expect(homeLines[2].state == .partly)
        #expect(homeLines[1].path == "/Users/me/Desktop")
        #expect(s.first { $0.group == .home }!.bytes == nil)
        let lib = s.first { $0.group == .library }!.lines
        #expect(lib.map(\.row) == [.library("Caches"), .otherLibrary])
    }

    /// T206: /private/tmp was measured and /private/var/folders closed. The row read "Needs Full Disk Access" with no size while the
    /// remainder left its 75 GB out as measured, and the parts came to 920 of 995 GB.
    @Test func aRowMeasuredInPartIsAFloorAndTheSumStillHolds() throws {
        let v = SSDVolume(capacity: 100 * gb, free: 20 * gb, dataUsed: 70 * gb, swapUsed: 2 * gb, purgeable: nil)
        let m = SSDMeasure(bytes: [.applications: 10 * gb, .system(.tempFiles): 7 * gb], needsAccess: [.home("Desktop"), .system(.tempFiles)])
        let s = SSDRules.sections(volume: v, measure: m, home: home)
        let temp = try #require(s.flatMap(\.lines).first { $0.row == .system(.tempFiles) })
        #expect(temp.bytes == 7 * gb && temp.state == .partly)
        let rows = s.flatMap(\.lines).compactMap(\.bytes).reduce(0, +)
        #expect(rows + SSDRules.remainder(volume: v, measure: m) + v.free == v.capacity)
        // Nothing of it measured: no size, never "0 bytes".
        let none = SSDRules.sections(volume: v, measure: SSDMeasure(bytes: [.system(.tempFiles): 0], needsAccess: [.system(.tempFiles)]), home: home)
        let shut = try #require(none.flatMap(\.lines).first { $0.row == .system(.tempFiles) })
        #expect(shut.bytes == nil && shut.state == .needsAccess)
    }

    @Test func aClosedLibraryShowsAsOneHomeRowAndNoLibrarySection() {
        let v = SSDVolume(capacity: 100 * gb, free: 10 * gb, dataUsed: 90 * gb, swapUsed: 0, purgeable: nil)
        let m = SSDMeasure(bytes: [.home("Desktop"): 5 * gb], needsAccess: [.home("Library")])
        let s = SSDRules.sections(volume: v, measure: m, home: home)
        #expect(!s.contains { $0.group == .library })
        #expect(s.first { $0.group == .home }!.lines.contains { $0.row == .home("Library") && $0.state == .needsAccess })
        // The remainder holds the closed folders too, so it is no System Data size: unknown there, known as a whole.
        let rest = s.first { $0.group == .systemData }!.lines.first { $0.row == .system(.unattributed) }!
        #expect(rest.bytes == nil && rest.state == .needsAccess)
        #expect(s.first { $0.group == .systemData }!.bytes == nil)
        #expect(SSDRules.remainder(volume: v, measure: m) == 85 * gb)
    }
}
