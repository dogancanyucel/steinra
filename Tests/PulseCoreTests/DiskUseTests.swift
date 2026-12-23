import Foundation
import Testing
@testable import PulseCore

/// T73: each disk cleanup row's use, from one fact read at the scan.
@Suite struct DiskUseTests {
    let now = Date(timeIntervalSince1970: 1_795_300_000)
    func ago(_ days: Double) -> Date { now.addingTimeInterval(-days * 86_400) }

    @Test func aDatedFactIsInUseUntilFourteenDaysAndNotUsedFromThere() {
        #expect(DiskUseRules.state(.built(ago(13.9)), now: now) == .inUse)
        #expect(DiskUseRules.state(.built(ago(14)), now: now) == .notUsed(days: 14))
        #expect(DiskUseRules.state(.started(ago(200)), now: now) == .notUsed(days: 200))
        #expect(DiskUseRules.state(.used(now.addingTimeInterval(86_400 * 3)), now: now) == .inUse, "a date ahead of the clock")
        #expect(DiskUseRules.state(nil, now: now) == .unknown, "unknown is never not used")
    }

    @Test func goneOwnersAreLeftoversAndRunningOnesAreInUseWhateverTheDate() {
        for f in [DiskUseFact.projectGone, .runtimeGone, .noDeviceRunsIt, .noModelUsesThem, .inTheTrash, .emptyFolder] {
            #expect(DiskUseRules.state(f, now: now) == .leftover, "\(f)")
        }
        for f in [DiskUseFact.running("Blender"), .simulatorRunning, .deviceRunsIt("iPhone"), .newestArchive(ago(400))] {
            #expect(DiskUseRules.state(f, now: now) == .inUse, "\(f)")
        }
    }

    @Test func theBandsAreTheOwnersFourLongestFirst() {
        #expect(DiskUseRules.bands == [120, 90, 30, 14])
        #expect([13, 14, 29, 30, 89, 90, 119, 120, 900].map(DiskUseRules.band) == [nil, 14, 14, 30, 30, 90, 90, 120, 120])
    }

    func row(_ t: String, _ fact: DiskUseFact?, _ bytes: UInt64?, _ c: DiskCategory = .derivedData) -> DiskItem {
        DiskItem(category: c, target: t, label: .plain(t), paths: [t], bytes: bytes, ticked: false, use: DiskUse(fact, now: now))
    }

    /// T136: rows in use may go, after a second question; a booted simulator (in use and permanent) gets both.
    @Test func rowsInUseAreAskedAgainBeforeThePermanentQuestion() {
        let unused = row("old", .built(ago(40)), 1), running = row("chrome", .running("Google Chrome"), 2, .libraryCaches)
        let recent = row("app", .built(ago(2)), 3), unknown = row("snap", nil, nil, .snapshots)
        let booted = row("sim", .simulatorRunning, 4, .simulators)
        #expect(DiskUseRules.asksAfterFirst([unused]) == [])
        #expect(DiskUseRules.asksAfterFirst([unused, running]) == [.inUse])
        #expect(DiskUseRules.asksAfterFirst([recent]) == [.inUse], "a recent date is in use too")
        #expect(DiskUseRules.asksAfterFirst([unknown]) == [.permanent], "unknown use is not asked as in use")
        #expect(DiskUseRules.asksAfterFirst([booted]) == [.inUse, .permanent])
        #expect(DiskUseRules.inUse([unused, running, recent, unknown, booted]).map(\.target) == ["chrome", "app", "sim"])
        #expect(DiskUseRules.ask(after: .inUse, [.inUse, .permanent]) == .permanent)
        #expect(DiskUseRules.ask(after: .inUse, [.inUse]) == nil)
        #expect(DiskUseRules.ask(after: .permanent, [.inUse, .permanent]) == nil)
    }

    @Test func rowsGoLongestUnusedFirst() {
        let rows = [row("inUse", .built(ago(1)), 900), row("unknown", nil, 50), row("d30", .built(ago(30)), 1),
                    row("d200", .built(ago(200)), 1), row("gone small", .projectGone, 10), row("gone big", .projectGone, 20)]
        #expect(DiskUseRules.ordered(rows).map(\.target) == ["gone big", "gone small", "d200", "d30", "unknown", "inUse"])
    }

    @Test func theTotalSplitsIntoNotInUseInUseAndUnknown() {
        let s = DiskUseRules.split([row("a", .projectGone, 10), row("b", .built(ago(40)), 5), row("c", .built(ago(1)), 7),
                                    row("d", nil, nil, .snapshots)])
        #expect(s[.notInUse] == [10, 5])
        #expect(s[.inUse] == [7])
        #expect(s[.unknown] == [nil])
    }

    @Test func ticksFollowNotInUseExceptWhatCannotBeMadeAgainOrIsTheOwnersOwn() {
        let gone = DiskUse(.projectGone, now: now), old = DiskUse(.used(ago(60)), now: now)
        let recent = DiskUse(.used(ago(2)), now: now), unknown = DiskUse.unknown
        for c in [DiskCategory.derivedData, .deviceSupport, .huggingFace, .pip, .npm, .homebrew, .appCaches, .crashReports] {
            #expect(DiskUseRules.ticked(c, gone) && DiskUseRules.ticked(c, old), "\(c)")
            #expect(!DiskUseRules.ticked(c, recent) && !DiskUseRules.ticked(c, unknown), "\(c)")
        }
        for c in [DiskCategory.archives, .oldFiles, .renders, .snapshots, .trash] {
            #expect(!DiskUseRules.ticked(c, gone) && !DiskUseRules.ticked(c, old), "\(c)")
        }
        #expect(DiskUseRules.ticked(.simulators, DiskUse(.runtimeGone, now: now)))
        #expect(!DiskUseRules.ticked(.simulators, DiskUse(.started(ago(300)), now: now)), "deleted for good: only a leftover")
        #expect(!DiskUseRules.ticked(.huggingFace, old, warning: .pictureTo3D))
    }

    @Test func aDerivedDataFolderWhoseProjectIsGoneIsALeftoverButAnUnmountedDiskIsUnknown() {
        let built = ago(40), changed = ago(2)
        let here: Set<String> = ["/Users/x/App/App.xcodeproj", "/Volumes/Work"]
        let has: (String) -> Bool = { here.contains($0) }
        #expect(DiskUseRules.derivedData(workspace: "/Users/x/App/App.xcodeproj", lastBuilt: built, changed: changed, exists: has) == .built(built))
        #expect(DiskUseRules.derivedData(workspace: "/Users/x/Old/Old.xcodeproj", lastBuilt: built, changed: changed, exists: has) == .projectGone)
        #expect(DiskUseRules.derivedData(workspace: "/Volumes/Work/Gone.xcodeproj", lastBuilt: built, changed: changed, exists: has) == .projectGone,
                "the disk is there, the project is not")
        #expect(DiskUseRules.derivedData(workspace: "/Volumes/Offline/A.xcodeproj", lastBuilt: built, changed: changed, exists: has) == nil)
        #expect(DiskUseRules.derivedData(workspace: nil, lastBuilt: nil, changed: changed, exists: has) == .used(changed),
                "Xcode's shared folders have no info.plist")
        #expect(DiskUseRules.derivedData(workspace: "/Users/x/App/App.xcodeproj", lastBuilt: nil, changed: nil, exists: has) == nil)
    }

    func sim(available: Bool = true, booted: Bool = false, lastBooted: String? = nil) -> DiskRules.Simulator {
        DiskRules.Simulator(udid: "u", name: "n", runtime: "iOS 26.5", available: available, dataPath: "", lastBooted: lastBooted, booted: booted)
    }

    @Test func aSimulatorIsDatedByTheNewerOfItsBootRecords() {
        let file = ago(10)
        func fact(_ s: DiskRules.Simulator, bootFile: Date?, made: Date?, runtimes: Set<String>? = ["ios"]) -> DiskUseFact? {
            DiskUseRules.simulator(s, bootFile: bootFile, made: made, runtimes: runtimes)
        }
        #expect(fact(sim(booted: true), bootFile: ago(90), made: nil) == .simulatorRunning)
        #expect(fact(sim(lastBooted: "2026-09-04T21:53:54Z"), bootFile: file, made: nil) == .started(file))
        // T206: "unavailable" is not "gone": only the list of runtimes says so, and what is gone is ticked and deleted for good.
        var off = sim(available: false)
        off.runtimeID = "ios"
        #expect(fact(off, bootFile: file, made: nil) == nil, "its runtime is there, being verified or for another Xcode")
        #expect(fact(off, bootFile: file, made: nil, runtimes: nil) == nil, "the list was not read")
        #expect(fact(off, bootFile: file, made: nil, runtimes: ["watch"]) == .runtimeGone)
        #expect(!DiskUseRules.ticked(.simulators, DiskUse(nil, now: ago(0))) && DiskUseRules.ticked(.simulators, DiskUse(.runtimeGone, now: ago(0))))
        let simctl = ISO8601DateFormatter().date(from: "2026-11-21T10:00:00Z")!
        #expect(fact(sim(lastBooted: "2026-11-21T10:00:00Z"), bootFile: ago(300), made: nil) == .started(simctl))
        #expect(fact(sim(), bootFile: nil, made: ago(50)) == .neverStarted(ago(50)))
        #expect(fact(sim(), bootFile: nil, made: nil) == nil)
    }

    /// T206: a paired device of which devicectl gives no version may be the one that runs it.
    @Test func aDeviceWithoutAVersionLeavesItsSupportFilesUnknown() throws {
        let json = #"{"result":{"devices":[{"hardwareProperties":{"platform":"iOS","productType":"iPhone18,5"},"deviceProperties":{"name":"Phone"}}]}}"#
        let devices = try #require(DiskUseRules.devices(json: Data(json.utf8)))
        #expect(DiskUseRules.deviceSupport("iPhone18,5 27.2.1 (24B156)", platform: "iOS", devices: devices) == nil)
        #expect(DiskUseRules.deviceSupport("Watch7,5 13.0 (23R1)", platform: "watchOS", devices: devices) == .noDeviceRunsIt)
        #expect(DiskUseRules.deviceSupport("iPhone17,1 27.2.1 (24B156)", platform: "iOS", devices: devices) == .noDeviceRunsIt, "another model")
    }

    /// T242: the page keeps a list for days, and a cache its own tool had emptied meanwhile was "5 GB moved to the Trash".
    @Test func aSizeStandsForTenMinutes() {
        let now = ago(0)
        #expect(DiskUseRules.sizesStand(readAt: now.addingTimeInterval(-500), now: now) && DiskUseRules.sizesStand(readAt: nil, now: now))
        #expect(!DiskUseRules.sizesStand(readAt: now.addingTimeInterval(-700), now: now) && !DiskUseRules.sizesStand(readAt: now.addingTimeInterval(9_000), now: now), "nor once the clock was set back")
    }

    @Test func theNewestArchiveOfEachAppIsInUse() {
        let f = DiskUseRules.archives([("a1", "com.a", ago(60)), ("a2", "com.a", ago(5)), ("b1", "com.b", ago(300)),
                                       ("broken", nil, ago(1))])
        #expect(f["a2"] == .newestArchive(ago(5)))
        #expect(f["a1"] == .archived(ago(60)))
        #expect(f["b1"] == .newestArchive(ago(300)), "the only archive of its app")
        #expect(f["broken"] == nil)
    }

    /// The owner's Mac on 2026-11-22: five iPhone 17e folders, the phone on 27.2.1 — none in use.
    @Test func aDeviceSupportFolderIsInUseOnlyWhileAPairedDeviceRunsThatVersion() throws {
        let json = """
        {"result": {"devices": [
          {"deviceProperties": {"name": "DY iPhone", "osVersionNumber": "27.2.1"},
           "hardwareProperties": {"platform": "iOS", "productType": "iPhone18,5"}},
          {"deviceProperties": {"name": "DY Watch", "osVersionNumber": "26.5"},
           "hardwareProperties": {"platform": "watchOS", "productType": "Watch7,13"}},
          {"deviceProperties": {}, "hardwareProperties": {"platform": "iOS"}}]}}
        """
        let devices = try #require(DiskUseRules.devices(json: Data(json.utf8)))
        #expect(devices.map(\.name) == ["DY iPhone", "DY Watch"], "a device with neither version nor model is left out")
        let f = { (folder: String, platform: String) in DiskUseRules.deviceSupport(folder, platform: platform, devices: devices) }
        #expect(f("iPhone18,5 27.0.1 (24A446)", "iOS") == .noDeviceRunsIt, "the newest folder, still an older version")
        #expect(f("iPhone18,5 27.2.1 (24B156)", "iOS") == .deviceRunsIt("DY iPhone"))
        #expect(f("iPhone15,2 27.2.1 (24B156)", "iOS") == .noDeviceRunsIt, "another model")
        #expect(f("27.2.1 (24B156)", "iOS") == .deviceRunsIt("DY iPhone"), "an old unnamed folder fits any model")
        #expect(f("Watch7,13 26.5 (23T570)", "watchOS") == .deviceRunsIt("DY Watch"))
        #expect(f("26.5 (23T570)", "iOS") == .noDeviceRunsIt, "the watch's version on the iPhone side")
        #expect(f("junk", "iOS") == nil)
        #expect(DiskUseRules.deviceSupport("27.2.1 (24B156)", platform: "iOS", devices: nil) == nil, "devicectl unread: unknown")
        #expect(DiskUseRules.devices(json: Data("{}".utf8)) == nil)
    }
}
