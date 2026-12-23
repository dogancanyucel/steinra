// `--fit-check <file>` (with `--show-main`): every main-window page, scrolled top to bottom, and the preview, in every
// language Steinra speaks, at the window's 820 pt minimum; each text drawn wider than its room is written to the file. T185: at 820 px
// Russian's battery card title ran into its link and four My jobs tiles cut their labels, seen only in pictures; a
// picture per page and language is 1,500 of them, this is one run.
import Foundation
import PulseCore
import PulseText
import WinSDK

/// The texts one paint drew wider than their room; nil outside `--fit-check`, so a normal paint measures nothing more.
nonisolated(unsafe) var fitCuts: FitCuts?

struct FitCuts {
    /// How the text went past its room: its end cut with an ellipsis, drawn on past it on one line, a word too long
    /// to wrap, or a tracked caption.
    enum Kind: String { case cut, spill, word, caption }
    struct Cut: Hashable { let text: String; let width: Double; let room: Double; let kind: Kind }
    private(set) var cuts: [Cut] = []
    /// Widths and room in pixels; half a pixel is GDI's rounding, never a cut.
    mutating func check(_ text: String, width: Double, room: Double, _ kind: Kind) {
        if width > room + 0.5 { cuts.append(Cut(text: text, width: width, room: room, kind: kind)) }
    }
}

/// Every cause the Overview card names on Windows (heat is never a reason here, `warnings`), the reporter with the
/// longest name Steinra watches, stuck for a day and a half so its time reads long.
let sampleCauses: [(String, WinSlowCause)] = [
    ("pressure", .warning(.pressure)), ("disk", .warning(.disk)), ("job", .warning(.job)),  // not words: a check's places
    ("stuck", .stuck(StuckFinding(key: "stuck:0:0", process: JobKey(pid: 0, started: nil),  // not words: a sample's key
                                  name: StuckWatch.reporters.max { $0.count < $1.count } ?? "",
                                  percent: 98, since: Date().addingTimeInterval(-36 * 3600)))),
]

/// Writes one line per cut, "<language> <page> <over pt> <room pt> <kind> <text>" (scripts/windows/fit-report.py
/// sums them), and a last line with the counts; returns 0
/// when nothing was cut, 1 when something was, 2 without a shown main window.
/// A made-up whole-drive measurement for the fit check (F5): every group and every system part, small rows that fold,
/// and floors, so every sentence the Disk pane's sections can draw is drawn.
func fitDriveSample() -> (measure: WinDriveMeasure, sections: [WinDriveSection]) {
    let gb: UInt64 = 1_000_000_000
    let m = WinDriveMeasure(bytes: [
        .windows: 37 * gb, .programFiles: 52 * gb, .programFilesX86: 20 * gb, .programData: 15 * gb,
        .home("Desktop"): 12 * gb, .home("Documents"): gb / 4, .appData("Local\\Docker"): 19 * gb, .appData("Local\\x"): gb / 5,
        .root("Projects"): 3 * gb, .root("tmp"): gb / 10, .otherAccounts: gb / 50,
        .system(.pagefile): 14 * gb, .system(.hiberfil): 7 * gb, .system(.swapfile): gb / 4, .system(.recycleBin): gb,
        .system(.otherFiles): 1_000,
    ], partly: [.windows, .programData, .otherAccounts, .system(.recycleBin)], files: 1_232_231, seconds: 47)
    let sections = WinDriveRules.sections(capacity: 511 * gb, free: 186 * gb, measure: m, drive: "C:", profile: "C:\\Users\\me")  // not words: a sample's paths
    return (m, sections)
}

/// Made-up Clean up disk groups for the fit check (F6): a scan never runs there, so a row's state chip, its use fact and
/// a category's note were measured only on a machine that had scanned. Every category with rows in every use state,
/// every note kind, an own folder and large files in all three sections.
func fitDiskSample(now: Date) -> [WinDiskGroup] {
    let gb: UInt64 = 1_000_000_000
    let day: TimeInterval = 86_400
    let facts: [DiskUseFact?] = [.used(now - 40 * day), .running("Visual Studio Code"), nil, .projectsUseIt(["Sinew", "Gnomando"]),  // not words: a sample's names
                                 .emulatorsUseIt(["Pixel 9 Pro XL"]), .neverStarted(now - 90 * day), .started(now - 2 * day),  // not words: a sample's names
                                 .opened(now - 5 * day), .noEmulatorUsesIt, .used(now - 200 * day), .loaded(now - 20 * day),
                                 .running("Epic Games Launcher")]  // not words: a sample's names
    // Only facts Windows' rules make (WinDisk*, DiskFolders*): the Mac's own (a project gone from this Mac) never show here.
    let notes: [WinDiskCategory: WinDiskNote] = [.temp: .nothingOldEnough, .npm: .programOpen("Visual Studio Code"), .uv: .folderUnread,  // not words: a sample's names
                                                 .pip: .nothingCached, .crashReports: .noCrashReports,
                                                 .androidEmulators: .noEmulators, .recycleBin: .recycleBinEmpty]
    var groups: [WinDiskGroup] = []
    for (n, c) in WinDiskCategory.allCases.enumerated() where c != .largeFiles {
        let items: [WinDiskItem] = c == .recycleBin
            ? [WinDiskItem(category: c, label: .trashEntries(1_234), paths: [], bytes: 3 * gb, ticked: true)]
            : (0..<3).map { i in
                WinDiskItem(category: c, label: .plain("Sample folder \(n)-\(i)"), paths: ["C:\\Sample\\\(n)\\\(i)"],  // not words: a sample's name
                            bytes: UInt64(i + 1) * gb, ticked: i == 0, use: DiskUse(facts[(n + i) % facts.count], now: now),
                            folder: c == .ownFolders ? "C:\\Sample\\\(n)\\\(i)" : nil)  // not words: a sample's path
            }
        groups.append(WinDiskGroup(category: c, items: items, note: notes[c]))
    }
    let large: [WinLargeFile] = [
        WinLargeFile(path: "C:\\Users\\me\\Downloads\\old-installer.iso", bytes: 6 * gb, touched: now - 400 * day),  // not words: a sample's path
        WinLargeFile(path: "C:\\Program Files\\Sample\\data.pak", bytes: 3 * gb, touched: now - 60 * day,  // not words: a sample's path
                     owner: .init(app: "Sample Game", sure: false)),  // not words: a sample's names
        WinLargeFile(path: "C:\\Users\\me\\Videos\\capture.mp4", bytes: 2 * gb, touched: now - day, openIn: ["Visual Studio Code"]),  // not words: a sample's path
    ]
    groups.append(WinLargeFiles.group(large, depth: .quick, unread: false, now: now))
    return groups
}

/// Projects as long as real ones are, enough of them for two lines of buttons.
let fitProjects = ["C:\\Sample\\Macos-Optimization", "C:\\Sample\\gnomando-windows", "C:\\Sample\\gatherfall-website", "C:\\Sample\\turquoise", "C:\\Sample\\cairn-w11"]  // not words: a sample's paths

func fitGateSample(now: Date) -> GateState {
    let gb: UInt64 = 1 << 30
    let waits: [GateWait] = [.nearLine(first: "blender-shot-12", gap: 0), .nearLine(first: "blender-shot-12", gap: 3 * gb), .heat(celsius: 101),  // not words: a sample's name
                             .memory(need: 12 * gb, available: 6 * gb, startsAt: 14 * gb),
                             .memory(need: 12 * gb, available: 6 * gb, startsAt: 14 * gb, promised: true), .gpuBusy(percent: 88), .gpuJobStarting, .pressure(.critical),
                             .timed(at: now + 86_400), .unread, .gamerMode]
    return GateState(time: now, availableRAM: 6 * gb, pressure: .normal, gpuBusy: 5,
                     waiting: waits.enumerated().map { n, wait in
                         GateState.Waiting(id: "fit-\(n)", name: "gnomando-suite", place: n + 1, wait: wait, need: 4 * gb, startsAt: 6 * gb)  // not words: a sample's name
                     }, running: [])
}

/// A run order of two made-up jobs, the second waiting for memory: the order's card shows only while he has one.
func fitOrderSample(now: Date) -> WinJobs {
    var jobs = WinJobs(ownPID: 0, hands: .none)
    let gb: UInt64 = 1 << 30
    let work = DemoJobs.work(now: now).prefix(1).flatMap { one in
        [Int32(1), 3].map { n in
            var job = one
            (job.pid, job.viaGate) = (one.pid + n * 100, false)
            return job
        }
    }
    let tight = GateReading(availableRAM: gb, pressure: .normal, gpuBusy: 5, totalRAM: 16 * gb)
    let running = work.map { WinProcess(pid: $0.pid, ppid: 0, path: "python.exe", started: $0.started) }  // not words: a sample's program
    jobs.observe(processes: running, work: work, readAt: now, reading: tight)
    for item in work { jobs.add(item.key, now: now, reading: tight) }
    return jobs
}

func fitCheck(_ file: String) -> Int32 {
    guard let window = mainWindow, IsWindowVisible(window) else { return 2 }
    var frame = RECT()
    GetWindowRect(window, &frame)
    var client = RECT()
    GetClientRect(window, &client)
    // The client area 820 pt wide: the frame's own width added back, as WM_GETMINMAXINFO's minimum is the window's.
    let frameWidth = (frame.right - frame.left) - client.right
    SetWindowPos(window, nil, 0, 0, scaled(820, for: window) + frameWidth, frame.bottom - frame.top,
                 UINT(SWP_NOMOVE | SWP_NOZORDER | SWP_NOACTIVATE))
    let k = windowScale(window)
    GetClientRect(window, &client)
    let view = Double(client.bottom) / k - titleBand
    func paintNow() { RedrawWindow(window, nil, nil, UINT(RDW_INVALIDATE | RDW_UPDATENOW)) }
    // Each page once with its messages served, so what it reads at its first showing (battery, jobs, history) is in
    // before the counting paints: a page drawn before its read showed no battery link, and no cut beside it.
    func serve(_ seconds: Double) {
        let end = Date().addingTimeInterval(seconds)
        var message = MSG()
        while Date() < end {
            while PeekMessageW(&message, nil, 0, 0, UINT(PM_REMOVE)) { TranslateMessage(&message); DispatchMessageW(&message) }
            Sleep(20)
        }
    }
    for page in RailPage.allCases {
        showPage(page)
        serve(1.5)
    }
    var lines: [String] = []
    var seen = Set<String>()
    var languages = Set<String>()
    func note(_ language: Language, _ place: String, _ k: Double) {
        for cut in fitCuts?.cuts ?? [] {
            let line = "\(language.rawValue)\t\(place)\t\(Int(((cut.width - cut.room) / k).rounded(.up)))\t\(Int((cut.room / k).rounded()))\t\(cut.kind.rawValue)\t\(cut.text)"  // not words: a check's line
            if seen.insert(line).inserted { lines.append(line); languages.insert(language.rawValue) }
        }
    }
    /// The page shown now, scrolled top to bottom; a next screen overlaps the last by 40 pt, so a text cut at the fold
    /// is seen whole once.
    /// `regions`: the self-scrolling parts to scroll through, nil for all; a pane switch changes only the right column.
    func measureShownPage(_ language: Language, _ place: String, regions: Set<Int>? = nil) {
        var top = 0.0
        while true {
            scrollY = top
            fitCuts = FitCuts()
            paintNow()
            note(language, place, k)
            guard top + view < contentHeight else { break }
            top += view - 40
        }
        // A part scrolling on its own (Clean up disk's columns, T180) holds rows the page's scroll never brings into
        // view: each region is scrolled through the same way, from its top.
        for region in scrollRegions where regions?.contains(region.id) ?? true {
            let saved = regionScroll[region.id]
            let shown = region.box.h / k
            var at = 0.0
            while true {
                regionScroll[region.id] = at
                fitCuts = FitCuts()
                paintNow()
                note(language, place, k)
                guard at + shown < region.content else { break }
                at += shown - 40
            }
            regionScroll[region.id] = saved
        }
    }
    // Weekly report as made-up weeks hold it (F2, `ReportSamples`): this machine's week drew only its own categories
    // and notes, and Khmer's developer caches title and Malayalam's "Saved to" line ran cut unseen. The saved line's
    // path comes as a real save brings it (`reportInbox`, then the page's message); the refusal line has Windows' own
    // words for a folder that is not there.
    let now = Date()
    let reportSamples = ReportSamples.reports(now: now, groups: WinGroups.recorded,
                                              categories: WinDiskCategory.allCases.map(\.rawValue))
    let longestName = StuckWatch.reporters.max { $0.count < $1.count } ?? ""
    let sampleAlerts = ReportSamples.alerts(now: now, name: longestName)
    if let store = activityStore {
        let week = WeeklyReport.weekID(now)
        Task {
            reportInbox.save(windowsPath(await store.reportURL(week)), nil, week: week)
            postReport(0)
        }
        serve(0.5)
    }
    let sampleSaved = reportSavedPath
    let sampleRefusal: String? = {
        let nowhere = URL(fileURLWithPath: NSTemporaryDirectory()).appendingPathComponent(UUID().uuidString)
        do { try Data().write(to: nowhere.appendingPathComponent(UUID().uuidString)); return nil } catch { return PlainError.text(error) }
    }()
    let reportBefore = (weeklyReport, reportAlerts, reportSavedPath, reportSaveError, reportNotifySetting), earlierBefore = reportEarlier
    let driveBefore = (driveMeasured, driveSections, diskPane)
    let driveSample = fitDriveSample()
    let diskBefore = (diskGroups, diskScanned, diskTicked, diskInUseShown, diskPane)
    let diskSample = fitDiskSample(now: now)
    // The preview too, open under the strip's label as a click opens it, with its detailed reading.
    // Game mode's frame in it shows only while game mode is on, which no check turns on (it lowers the owner's programs
    // and switches the laptop's GPU and screen), so its words were never measured (W4): drawn by `forceGamerFrame`, with
    // the jobs and programs read once.
    let gamerBefore = forceGamerFrame
    if let preview, let strip {
        if let meter { readings = meter.read(detailed: true) }
        readGamer(force: true)
        placePreview(preview, under: labelScreenRect(), on: strip)
        ShowWindow(preview, SW_SHOWNOACTIVATE)
        serve(0.5)
    }
    // `--fit-part 2/6`: every sixth language from the second, so fit-check.ps1 runs six copies side by side; one copy
    // through all 106 passed its 900 s on 2026-12-22.
    let part = argument("--fit-part")?.split(separator: "/").compactMap { Int($0) } ?? [1, 1]
    guard part.count == 2, part[1] > 0, (1...part[1]).contains(part[0]) else { return 2 }
    let mine = Language.offered.enumerated().filter { $0.offset % part[1] == part[0] - 1 }.map(\.element)
    for language in mine {
        Language.choice = language
        applyLayoutDirection()
        if let preview, let strip {
            // The frame's "no heavy jobs" line shows only while no job runs, so a run beside an agent's jobs never
            // measured it and Galician, Malayalam and Tamil spilled unseen (after T178): drawn with the jobs as read and
            // with none.
            for (gamer, place, noJobs) in [(false, "preview", false), (true, "preview+gamer", false),
                                           (true, "preview+gamer+nojobs", true)] {  // not words: a check's places
                forceGamerFrame = gamer || gamerBefore
                let jobsBefore = gamerJobs, itemsBefore = jobItems
                if noJobs { gamerJobs = []; jobItems = jobItems ?? [] }
                placePreview(preview, under: labelScreenRect(), on: strip)
                fitCuts = FitCuts()
                RedrawWindow(preview, nil, nil, UINT(RDW_INVALIDATE | RDW_UPDATENOW))
                note(language, place, previewScale(preview))
                gamerJobs = jobsBefore; jobItems = itemsBefore
            }
            forceGamerFrame = gamerBefore
        }
        for page in RailPage.allCases {
            showPage(page)
            measureShownPage(language, "\(page)")
        }
        // My jobs with a project first and with projects to choose, and a row of the gate in each of the two holds (T218): drawn only while
        // agents work, so a run on a quiet machine measured none of it.
        let gateBefore = gateState, controlBefore = jobControl, askersBefore = gateAskers
        // The page first: it reads this PC's own jobs, and they took the made-up ones' place before the first look (T223, D3).
        showPage(.jobs)
        gateAskers = Dictionary(uniqueKeysWithValues: (0..<20).map { ("fit-\($0)", $0 % 2 == 0 ? "dogancanyucelhistory video agent" : "steinra") })  // not words: a sample's ids and chats
        jobControl = fitOrderSample(now: now)
        gateState = fitGateSample(now: now)
        for first in [FirstProject(folder: fitProjects[0], now: now), nil] {
            firstSample = (first, fitProjects)
            measureShownPage(language, first == nil ? "jobs+choices" : "jobs+first")  // not words: a check's places
        }
        if jobControl.order.entries.count != 2 || gateAskers.count != 20 { lines.append("\(language) jobs: the made-up jobs were gone before they were measured") }  // not words: a check's line
        (firstSample, gateState, jobControl, gateAskers) = (nil, gateBefore, controlBefore, askersBefore)
        showPage(.report)
        for (n, sample) in reportSamples.enumerated() {
            weeklyReport = sample
            reportAlerts = sampleAlerts
            reportSavedPath = sampleSaved
            // A week either has its own saved report or offers the last one's; both lines are measured.
            reportEarlier = ReportEarlier(week: "2026-W52", path: sampleSaved ?? "")
            reportSaveError = sampleRefusal
            reportNotifySetting = 1  // not 0: notifications off, so the card that says so is drawn too
            measureShownPage(language, "report+sample\(n)")  // not words: a check's place
        }
        (weeklyReport, reportAlerts, reportSavedPath, reportSaveError, reportNotifySetting) = reportBefore
        reportEarlier = earlierBefore
        // The Disk pane's measured sections show only after Measure whole drive, a minute's walk no check runs per
        // language (F5): drawn from a made-up measurement holding every row kind, floors included.
        showPage(.disk)
        diskPane = .wholeSSD
        driveMeasured = driveSample.measure
        driveSections = driveSample.sections
        measureShownPage(language, "disk+drive")  // not words: a check's place
        (driveMeasured, driveSections, diskPane) = driveBefore
        // Clean up disk after a scan (F6): each category's pane, Selected with every first row ticked, and the large
        // files with their In use part folded and shown.
        diskGroups = diskSample
        diskScanned = true
        diskTicked = Set(diskSample.flatMap(\.items).filter(\.ticked).map(diskKey))
        let panes: [WinDiskPane] = [.selected] + diskSample.map { .category($0.category) }
        for pane in panes {
            diskPane = pane
            for shown in pane == .category(.largeFiles) ? [false, true] : [diskInUseShown] {
                diskInUseShown = shown
                measureShownPage(language, "disk+\(pane)", regions: [diskDetailRegion])  // not words: a check's place
            }
        }
        (diskGroups, diskScanned, diskTicked, diskInUseShown, diskPane) = diskBefore
        // Overview's "Why is it slow?" card shows only while a cause holds, so a healthy machine never drew it here and
        // its stuck reporter's sentence ran cut for days (T152): each cause Windows can name, drawn at the top.
        showPage(.overview)
        scrollY = 0
        for (name, cause) in sampleCauses {
            forcedSlowCause = cause
            fitCuts = FitCuts()
            paintNow()
            note(language, "overview+\(name)", k)
        }
        forcedSlowCause = nil
    }
    fitCuts = nil
    if let preview { hidePreview(preview) }
    lines.append("\(lines.count) cuts in \(languages.count) of \(mine.count) languages")  // not words: a check's line
    try? (lines.joined(separator: "\n") + "\n").write(toFile: file, atomically: true, encoding: .utf8)
    return lines.count == 1 ? 0 : 1
}
