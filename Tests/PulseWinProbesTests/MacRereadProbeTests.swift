import Foundation
import PulseCore
import Testing
import WinSDK
@testable import PulseWinProbes

/// T213: what the Mac's readers found in their own fixes (its T206), as Windows had it too: on made-up folders, on this machine's
/// services, and in the app target's sources, which have no test module.
@Suite struct MacRereadProbeTests {
    let base: String
    let places: DiskFolders.Places
    let fm = FileManager.default
    let now = Date()

    init() {
        let tmp = NSTemporaryDirectory().replacingOccurrences(of: "/", with: "\\")
        base = (tmp.hasSuffix("\\") ? tmp : tmp + "\\") + "steinra-reread-" + UUID().uuidString
        places = DiskFolders.Places(local: base + "\\Local", home: base + "\\Home", programData: base + "\\ProgramData")
    }

    func file(_ path: String, bytes: Int = 10, daysOld: Double? = nil, text: String? = nil) throws {
        try fm.createDirectory(atPath: (path as NSString).deletingLastPathComponent, withIntermediateDirectories: true)
        try (text.map { Data($0.utf8) } ?? Data(count: bytes)).write(to: URL(fileURLWithPath: path))
        if let daysOld { try fm.setAttributes([.modificationDate: now.addingTimeInterval(-daysOld * 86_400)], ofItemAtPath: path) }
    }

    /// The bin too: with its rule broken (a red check) a test here moves its file to the owner's real one.
    func clean() {
        try? fm.removeItem(atPath: base)
        TestRecycleBin.purge(containing: (base as NSString).lastPathComponent)
    }

    func rows(_ c: WinDiskCategory) throws -> WinDiskGroup {
        try #require(DiskFolders.scan(places, running: [], programPaths: [], now: now, categories: [c]).first)
    }

    func program(_ name: String) -> WinProgram { WinProgram(name: name, path: "C:\\x\\" + name, pids: [1], bytes: 0, hasWindow: false, isForeground: false) }

    /// "Last used today" is a yes to a cache used today, not to one whose program runs by now.
    @Test func aCacheUsedLatelyWhoseProgramRunsByNowStays() throws {
        defer { clean() }
        let entry = places.local + "\\Steam\\htmlcache\\a"
        try file(entry)
        var row = try #require(try rows(.steamWebCache).items.first)
        #expect(row.use.state == .inUse && row.use.fact?.saysItRuns == false)
        #expect(DiskFolders.moveToRecycleBin([row], places, now: now, programs: { [program("Steam.exe")] }).first?.problems == [.refused(.appRunning("Steam"))])
        #expect(fm.fileExists(atPath: entry))
        // One the row said was running: he answered for that.
        row.use = DiskUse(.running("steam"), now: now)
        #expect(DiskFolders.moveToRecycleBin([row], places, now: now, programs: { [program("Steam.exe")] }).isEmpty)
        #expect(!fm.fileExists(atPath: entry))
    }

    /// Two models of one weights file, both ticked: the first leaves the file to the second, which was then refused.
    @Test func twoTickedModelsThatShareAFileBothGo() throws {
        defer { clean() }
        let store = WinAIModels.ollama(home: places.home), library = store + "\\manifests\\registry.ollama.ai\\library"
        let digests = ["a", "b", "c"].map { String(repeating: $0, count: 64) }
        func manifest(_ layers: [String]) -> String {
            "{\"schemaVersion\": 2, \"layers\": [" + layers.map { "{\"digest\": \"sha256:\($0)\", \"mediaType\": \"application/vnd.ollama.image.model\"}" }.joined(separator: ", ") + "]}"
        }
        try file(library + "\\one\\latest", text: manifest([digests[0], digests[2]]))
        try file(library + "\\two\\latest", text: manifest([digests[1], digests[2]]))
        for d in digests { try file(store + "\\blobs\\sha256-" + d, bytes: 500) }
        let both = try rows(.aiModels).items
        try #require(both.count == 2)
        // The shared file goes with the second, and is told with it: without it he read 500 bytes too few (T254, the Mac's 4ef39077).
        let second = both[1], manifestBytes = UInt64(try #require(fm.contents(atPath: second.paths[0])).count)
        try #require(second.bytes == manifestBytes + 500, "the row holds what is its own alone")
        #expect(DiskFolders.moveToRecycleBin(both, places, now: now) == [DiskFailure(label: second.label, problems: [], key: second.tickKey, freed: manifestBytes + 1000)])
        #expect(!fm.fileExists(atPath: library + "\\one\\latest") && !fm.fileExists(atPath: library + "\\two\\latest"))
        for d in digests { #expect(!fm.fileExists(atPath: store + "\\blobs\\sha256-" + d), "\(d.prefix(1)): the file both used stayed, on no page (T214)") }
    }

    func engine(project: String?) throws -> String {
        let engine = base + "\\PF\\Epic Games\\UE_5.8"
        try file(engine + "\\" + WinDiskRules.engineMarker, bytes: 0)
        try file(places.programData! + "\\Epic\\UnrealEngineLauncher\\LauncherInstalled.dat",
                 text: "{\"InstallationList\": [{\"InstallLocation\": \"\(engine.replacingOccurrences(of: "\\", with: "\\\\"))\", \"AppName\": \"UE_5.8\"}]}")
        let settings = places.local + "\\UnrealEngine\\5.8\\Saved\\Config\\WindowsEditor\\EditorSettings.ini"
        try file(settings, daysOld: 60, text: project.map { "RecentlyOpenedProjectFiles=(ProjectName=\"" + $0 + "\",LastOpenTime=x)\r\n" } ?? "\r\n")
        for folder in ["", "\\Saved", "\\Saved\\Config", "\\Saved\\Config\\WindowsEditor"] {
            try fm.setAttributes([.modificationDate: now.addingTimeInterval(-60 * 86_400)], ofItemAtPath: places.local + "\\UnrealEngine\\5.8" + folder)
        }
        return engine
    }

    /// The project's drive is not plugged in, or on another computer: whether it still needs the engine nobody can say.
    @Test func anEngineWhoseProjectLiesOutOfReachIsUnknown() throws {
        defer { clean() }
        _ = try engine(project: nil)
        #expect(try rows(.unrealEngines).items.first?.ticked == true, "no project at all: ticked, or this test shows nothing")
        let free = try #require("QRSTUVWXYZ".map { "\($0):" }.first { !DiskFolders.exists($0 + "\\") })
        for project in [free + "/Games/Sinew.uproject", "//server/games/Sinew.uproject"] {
            _ = try engine(project: project)
            let row = try #require(try rows(.unrealEngines).items.first)
            #expect(row.use.fact == nil && row.use.state == .unknown && !row.ticked, "\(project)")
        }
        // Deleted from a drive that is there: gone.
        _ = try engine(project: base.replacingOccurrences(of: "\\", with: "/") + "/Gone/Sinew.uproject")
        #expect(try rows(.unrealEngines).items.first?.ticked == true)
    }

    @Test func aProjectMadeSinceTheScanHoldsItsEngine() throws {
        defer { clean() }
        let folder = try engine(project: nil)
        let row = try #require(try rows(.unrealEngines).items.first)
        try file(places.home + "\\Documents\\Unreal Projects\\New\\New.uproject", text: "{\"EngineAssociation\": \"5.8\"}")
        #expect(DiskFolders.removeEngine(row, places, programs: { [] }).problem == .touchedSinceTheScan(folder))
        #expect(fm.fileExists(atPath: folder))
        // A row that named the project: he answered for that.
        let told = try #require(try rows(.unrealEngines).items.first)
        #expect(told.use.fact == .projectsUseIt(["New"]))
        #expect(DiskFolders.removeEngine(told, places, programs: { [] }).problem == nil)
    }

    /// Its folder is gone for good and the `.ini` stayed: not "not removed".
    @Test func anEmulatorThatWentInPartIsSaidSo() throws {
        defer { clean() }
        let avd = places.home + "\\.android\\avd", pixel = avd + "\\Pixel_9.avd", ini = avd + "\\Pixel_9.ini"
        try file(ini, text: "path=" + pixel + "\n")
        try file(pixel + "\\userdata-qemu.img", bytes: 700)
        try file(pixel + "\\config.ini", bytes: 30)
        let row = try #require(DiskFolders.androidEmulators(places, processes: [], now: now).items.first)
        #expect(DiskFolders.removeEmulator(row, places, processes: { [] }, delete: { _ in .notPermitted }).went == 0)
        // Torn: one file of the folder went, then Windows refused.
        let torn = DiskFolders.removeEmulator(row, places, processes: { [] }, delete: { try? FileManager.default.removeItem(atPath: $0 + "\\config.ini"); return .notPermitted })
        #expect(torn.went == 1 && torn.problem == .refused(.notPermitted))
        let half = DiskFolders.removeEmulator(row, places, processes: { [] }, delete: { $0 == ini ? .notPermitted : DiskFolders.deleteForGood($0) })
        #expect(half.went == 1 && half.problem == .refused(.notPermitted))
        #expect(!fm.fileExists(atPath: pixel) && fm.fileExists(atPath: ini))
        #expect(DiskFolders.removeEmulator(row, places, processes: { [] }).problem == nil)
    }

    /// What an untouchable service cannot run without is untouchable too: Wi-Fi's needed Windows Connection Manager, which had a Disable.
    @Test func whatAProtectedServiceNeedsIsProtected() throws {
        let read = BackgroundItems.read(windowsFolder: RunningPrograms.windowsFolder())
        let services = Dictionary(read.items.filter { $0.kind == .service }.map { ($0.key.lowercased(), $0) }, uniquingKeysWith: { a, _ in a })
        let kept = services.values.filter { WinBackground.untouchable.contains($0.key.lowercased()) }
        #expect(kept.count >= 40, "\(kept.count)")
        var open: [String] = [], named = 0
        for item in kept {
            let value = Registry.values(HKEY_LOCAL_MACHINE, "SYSTEM\\CurrentControlSet\\Services\\" + item.key)?.first { $0.name == "DependOnService" }
            let units = (value?.bytes ?? []).withUnsafeBytes { Array($0.bindMemory(to: WCHAR.self)) }
            for needed in HeldFiles.multiString(units).filter({ !$0.isEmpty }) {
                named += 1
                if let service = services[needed.lowercased()], !WinBackground.isProtected(service) { open.append(needed + " <- " + item.key) }
            }
        }
        #expect(named >= 20, "the dependencies were not read: \(named)")
        #expect(open.isEmpty, "\(open)")
    }

    /// T217: a job whose `steinra run` was killed is ended whole, and one step that had just ended by itself is no failure.
    @Test func aJobIsEndedWithEverythingUnderIt() throws {
        let job = Process()
        job.executableURL = URL(fileURLWithPath: "C:\\Windows\\System32\\cmd.exe")
        job.arguments = ["/c", "ping -n 60 127.0.0.1 >nul & ping -n 60 127.0.0.1 >nul"]
        try job.run()
        defer { if job.isRunning { job.terminate() } }
        let pid = job.processIdentifier
        var tree: [WinProcess] = []
        for _ in 0..<100 where tree.count < 2 {
            Sleep(50)
            let list = WorkProbe.read() ?? [], inside = Set(WinWork.tree(of: pid, in: list))
            tree = list.filter { inside.contains($0.pid) }
        }
        try #require(tree.count >= 2, "cmd and its ping")
        let root = try #require(tree.first { $0.pid == pid }), key = JobKey(pid: pid, started: root.started)
        #expect(WorkProbe.endTree(JobKey(pid: pid, started: Date(timeIntervalSince1970: 1))) == nil, "another process of that id")
        #expect(tree.allSatisfy(WorkProbe.isRunning))
        #expect(WorkProbe.endTree(key)?.isEmpty == true)
        #expect(!tree.contains(where: WorkProbe.isRunning))
        #expect(WorkProbe.endTree(key)?.isEmpty ?? true, "gone, though Windows may list it while somebody holds it")
    }

    /// T223: Steinra, opened again by a job's own `steinra run`, stands in the job's tree: ended with it, what it held paused stood still.
    /// And one that left by itself is no refusal.
    @Test func aJobsEndLeavesSteinraAloneAndCountsWhatLeft() throws {
        let child = Process()
        child.executableURL = URL(fileURLWithPath: "C:\\Windows\\System32\\cmd.exe")
        child.arguments = ["/c", "ping -n 60 127.0.0.1"]
        child.standardOutput = FileHandle.nullDevice
        try child.run()
        defer { if child.isRunning { child.terminate() } }
        let pid = child.processIdentifier
        var tree: [WinProcess] = []
        for _ in 0..<100 where !tree.contains(where: { $0.path.lowercased().hasSuffix("ping.exe") }) {
            Sleep(50)
            let list = WorkProbe.read() ?? [], inside = Set(WinWork.tree(of: pid, in: list))
            tree = list.filter { inside.contains($0.pid) }
        }
        let ping = try #require(tree.first { $0.path.lowercased().hasSuffix("ping.exe") }), root = try #require(tree.first { $0.pid == pid })
        defer { WorkProbe.end([ping]) }
        #expect(WorkProbe.endTree(JobKey(pid: pid, started: root.started), never: [ping.pid])?.isEmpty == true)
        #expect(WorkProbe.isRunning(ping) && !WorkProbe.isRunning(root))
        #expect(WorkProbe.endAll([ping, root]).isEmpty, "the root had left")
        #expect(OneSteinra.running(stripClass: "SteinraNoSuchClass").isEmpty)
        let end = try MeasuringCopyTests.window(try MeasuringCopyTests.source("JobsControl.swift"), from: "func endJob(", to: "\n}\n")
        #expect(end.contains("WorkProbe.endAll(live.reversed()).isEmpty"))
    }

    @Test func theGateNamesTheHeatAndKnowsWhatItHasSeen() throws {
        let look = try MeasuringCopyTests.window(try MeasuringCopyTests.source("GateKeeper.swift"), from: "func lookAtGate(", to: "\n}\n")
        #expect(look.contains("listedRequests().subtracting(gateLooked)") && look.contains("gateLooked = look.asked") && look.contains("heatMakers: { makers }"))
        #expect(MeasuringCopyTests.before("readJobs()", "let makers =", in: look), "the makers of the read before")
        #expect(try MeasuringCopyTests.window(try MeasuringCopyTests.source("JobsControl.swift"), from: "func readJobs()", to: "\n}\n").contains("Heat.isHot(readings.celsius)"))
    }

    // MARK: the pages

    @Test func thePagesSayWhatIsReadNow() throws {
        let card = try MeasuringCopyTests.window(try MeasuringCopyTests.source("HistoryPage.swift"), from: "let ring = historyRecorder.rings[metric]", to: "guard p.isVisible(b)")
        #expect(card.contains("let value = number(metric)") && !card.contains(".last)"), "History's big number is an old point")
        #expect(try MeasuringCopyTests.source("HistoryPage.swift").contains("func number(_ metric: WinHistoryMetric) -> String { metric.value(in: readings)"), "the same")
        let update = try MeasuringCopyTests.source("SelfUpdate.swift")
        #expect(update.contains("notInstalled: updateNotInstalled, diskFull: updateNoRoom)"), "an install that came to nothing is not said")
        #expect(try MeasuringCopyTests.window(update, from: "private func later(", to: "\n}\n").contains("updateNotInstalled = true"))
        #expect(try MeasuringCopyTests.window(update, from: "private func changedHere()", to: "\n}\n").contains("updateRecord.news = .out(ready.version)"),
                "with his switch off nothing fetches a file that changed here")
    }

    @Test func theReportPageReachesLastWeeksReportAndEveryAlert() throws {
        let page = try MeasuringCopyTests.source("ReportPage.swift")
        #expect(try MeasuringCopyTests.window(page, from: "func startReportRead()", to: "\n}\n").contains("store.lastReport(before: week)"))
        let sunday = try MeasuringCopyTests.window(page, from: "func saveSundayReportIfDue(", to: "\n}\n")
        #expect(sunday.contains("made: autoSavedWeek)") && sunday.contains("Settings.write(autoSavedKey, week)"), "a second Sunday 18:00 makes a second report")
        #expect(page.contains("var autoSavedWeek: String? = Settings.read(autoSavedKey)"))
        let drawn = try MeasuringCopyTests.window(page, from: "func drawReport(", to: "\n}\n")
        #expect(drawn.contains("target: .reportShowEarlier") && drawn.contains("target: .reportAllAlerts"))
        let window = try MeasuringCopyTests.source("MainWindow.swift")
        #expect(window.contains("case .reportShowEarlier: showEarlierReport()") && window.contains("case .reportAllAlerts: showAllAlerts()"))
    }

    /// T215: Memory by kind's axis named tomorrow, and Uninstall's leftovers read "0 of 0" while they were still looked for.
    @Test func theAxisEndsTodayAndNoCountStandsBeforeTheLook() throws {
        let bars = try MeasuringCopyTests.window(try MeasuringCopyTests.source("HistoryPage.swift"), from: "private func drawGroupBarsKept(", to: "\n}\n")
        #expect(bars.contains("times: s.ticks(),"))
        let page = try PressOnDrawnRowTests.body("UninstallPage.swift", "func drawChosenProgram(")
        #expect(page.contains("let pieces = uninstallPieces ?? []\n") && page.contains("let counts = !after || pieces.isEmpty ? nil : tf(.unParts, "))
    }

    @Test func aFolderJustAddedTakesItsLargeFilesOutOfTheOtherList() throws {
        let add = try MeasuringCopyTests.window(try MeasuringCopyTests.source("OwnFoldersPage.swift"), from: "func addPicked(", to: "\n}\n")
        #expect(MeasuringCopyTests.before("addOwnFolders(picked, rules: rules)", "WinDiskRules.outside(mine + mine.compactMap(DiskFolders.finalPath), listed)", in: add))
    }
}
