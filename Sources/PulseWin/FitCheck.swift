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
    /// to wrap, or a tracked caption; wrapped lines higher than their place, which lie over what stands under it; a machine's name, which may be cut,
    /// left with less than a few letters' room; a part past the page's edge; a button over part of another (T264).
    enum Kind: String { case cut, spill, word, caption, tall, squeezed, outside, over }
    struct Cut: Hashable { let text: String; let width: Double; let room: Double; let kind: Kind }
    private(set) var cuts: [Cut] = []
    /// Every text the paint measured, for `--fit-texts`: a sentence that stands in none was never judged, whatever the count of cuts says.
    private(set) var measured: Set<Cut> = []
    let keepsAll: Bool
    init(keepsAll: Bool = false) { self.keepsAll = keepsAll }
    /// Widths and room in pixels; half a pixel is GDI's rounding, never a cut.
    mutating func check(_ text: String, width: Double, room: Double, _ kind: Kind) {
        let one = Cut(text: text, width: width, room: room, kind: kind)
        if keepsAll { measured.insert(one) }
        if width > room + 0.5 { cuts.append(one) }
    }
}

/// Every cause the Overview card names on Windows (heat is never a reason here, `warnings`), the reporter with the
/// longest name Steinra watches, stuck for a day and a half so its time reads long.
let sampleCauses: [(String, WinSlowCause)] = [
    ("pressure", .warning(.pressure)), ("disk", .warning(.disk)), ("job", .warning(.job)),  // not words: a check's places
    ("stuck", .stuck(StuckFinding(key: "stuck:0:0", process: JobKey(pid: 0, started: nil),  // not words: a sample's key
                                  name: StuckWatch.reporters.max { $0.count < $1.count } ?? "",
                                  percent: 98, since: Date().addingTimeInterval(-36 * 3600)))),
    ("ended", .stuck(StuckFinding(key: "stuck:0:1", process: JobKey(pid: 0, started: nil), name: "UnrealEditor-Win64-DebugGame-Cmd",  // not words: a sample's key, a program's name
                                  percent: 98, since: Date().addingTimeInterval(-36 * 3600), hasEnded: true))),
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
        .home("Desktop"): 12 * gb, .home("Documents"): gb / 40, .home("Music"): gb / 40, .appData("Local\\Docker"): 19 * gb, .appData("Local\\x"): gb / 50, .appData("Local\\y"): gb / 50,
        .root("Projects"): 3 * gb, .root("tmp"): gb / 100, .root("logs"): gb / 100, .otherAccounts: gb / 50,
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
                                 .running("Epic Games Launcher"), .chatsOpen(["Gnomado", "Steinra on Windows"], now - day), .chatsClosed(now - 9 * day)]  // not words: a sample's names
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
        WinLargeFile(path: "C:\\Program Files\\Sample\\sure.pak", bytes: 3 * gb, touched: nil, owner: .init(app: "Sample Game", sure: true)),  // not words: a sample's path
        WinLargeFile(path: "C:\\Users\\me\\Videos\\held.mp4", bytes: 2 * gb, touched: now - 60 * day, openUnread: true),  // not words: a sample's path
        WinLargeFile(path: "C:\\Users\\me\\Videos\\capture.mp4", bytes: 2 * gb, touched: now - day, openIn: ["Visual Studio Code"]),  // not words: a sample's path
    ]
    groups.append(WinLargeFiles.group(large, depth: .deep, unread: false, now: now))
    return groups
}

/// Health check with every sentence a row can say (T260): the page forgets its answers each time it is opened, so it stood with a dash in every row here,
/// in every language, and no sentence of it was ever measured.
func fitHealthSamples(now: Date) -> [HealthFacts] {
    let gb: UInt64 = 1_000_000_000, all = Set(HealthRow.allCases)
    let update = "2026-12 Cumulative Update for Windows 11, version 26H2 for x64-based Systems (KB5072033)", driver = "Intel Corporation - Bluetooth - 23.160.0.4"  // not words: samples' names
    return [
        HealthFacts(read: all, space: (free: 20 * gb, total: 511 * gb), compression: .off, disk: .init(smart: .failing, lifeLeft: 3), battery: .read(percent: 69.7, cycles: 1_204),
                    backup: .notSetUp, updates: .init(waiting: [update, update], optional: [driver], checked: now, restart: true), login: (on: 14, off: 23)),
        HealthFacts(read: all, space: (free: 186 * gb, total: 511 * gb), compression: .on, disk: .init(smart: .verified, lifeLeft: 92), battery: .read(percent: 96, cycles: nil),
                    backup: .oneDrive(folders: WinHealth.backupFolders), updates: .init(waiting: [], optional: [], checked: now, restart: false), login: (on: 3, off: 0)),
        HealthFacts(read: all, disk: .init(smart: .notReported, lifeLeft: nil), backup: .oneDrive(folders: 1)),
        HealthFacts(read: all, backup: .fileHistory),
    ]
}

/// Projects as long as real ones are, enough of them for two lines of buttons.
let fitProjects = ["C:\\Sample\\Macos-Optimization", "C:\\Sample\\gnomando-windows", "C:\\Sample\\gatherfall-website", "C:\\Sample\\turquoise", "C:\\Sample\\cairn-w11",  // not words: a sample's paths
                   "C:\\Sample\\Steam-Games-dogancanyucel", "C:\\Sample\\Turquoise-clips-ASUS-2026-11-11", "C:\\Sample\\stonefold-website"]  // not words: a sample's paths

/// The gate's line with every reason to wait it can give; its rows stand on four cards by who asked (`fitJobsSample`).
private func fitGateSample(now: Date, asker: (Int) -> Int32) -> [GateState.Waiting] {
    let gb: UInt64 = 1 << 30
    let waits: [GateWait?] = [nil, .nearLine(first: "blender-shot-12", gap: 0), .nearLine(first: "blender-shot-12", gap: 3 * gb), .heat(celsius: 101),  // not words: a sample's name
                             .memory(need: 12 * gb, available: 6 * gb, startsAt: 14 * gb),
                             .memory(need: 12 * gb, available: 6 * gb, startsAt: 14 * gb, promised: true), .gpuBusy(percent: 88), .gpuJobStarting, .pressure(.critical), .card(need: 7 * gb / 2, free: 19 * gb / 10),
                             .timed(at: now + 86_400), .unread, .gamerMode, .cpuBusy(percent: 97, behind: "blender-shot-12")]  // not words: a sample's name
    return waits.enumerated().map { n, wait in
        var w = GateState.Waiting(id: "fit-\(n)", name: "gnomando-suite", place: n + 1, wait: wait, need: 4 * gb, startsAt: 6 * gb, client: asker(n))  // not words: a sample's name
        // As wide as it is said: hours and minutes.
        if wait != nil { w.expectedAt = now + 6_480 }
        return w
    }
}

/// A run order of three made-up jobs - the second stands behind the first, the third joined by itself and waits for memory - and a fourth that has just begun
/// and joins in ten seconds: the order's card and those buttons show only while he has one.
private func fitOrderSample(_ work: [WorkItem], now: Date) -> WinJobs {
    var jobs = WinJobs(ownPID: 0, hands: .none)
    let tight = GateReading(availableRAM: 1 << 30, pressure: .normal, gpuBusy: 5, totalRAM: 16 << 30), entries = work.map { RunOrder.Entry(key: $0.key, name: $0.called, gpu: false) }
    func look(_ count: Int, at: Date) {
        let work = Array(work.prefix(count))
        jobs.observe(processes: work.map { WinProcess(pid: $0.pid, ppid: 0, path: "python.exe", started: $0.started) }, work: work, readAt: at, reading: tight)  // not words: a sample's program
    }
    look(2, at: now - 60)
    jobs.place(entries[1], at: 1, before: [entries[0]], now: now - 60, reading: tight)
    for ago in [30.0, 30 - RunOrder.joinDelay] { look(3, at: now - ago) }
    look(4, at: now)
    return jobs
}

/// My jobs as it stands while agents work, all at once (T229): a chat with a long name and the run order, one with a job for each thing a row can say of its
/// end and each chip, a paused one, one that waits only, a project whose chat is closed, what no chat started, idle chats, and projects no card offers.
/// - first: the first chat's project is put first.
func fitJobsSample(now: Date, first isFirst: Bool) -> (page: JobsSample, order: WinJobs) {
    func ago(_ s: Double) -> Date { now.addingTimeInterval(-s) }
    let long = "dogancanyucelhistory video agent, the second half of the winter and what came after it"  // not words: a chat's name
    /// Made from the demo's own row: nothing but the process list makes one from nothing.
    func item(_ n: Int32, _ kind: WorkItem.Kind, _ name: String, _ detail: String, ran: Double) -> WorkItem {
        var one = DemoJobs.work(now: now)[0]
        (one.kind, one.name, one.detail, one.pid, one.started) = (kind, name, detail, DemoJobs.pid(n), ago(ran))
        (one.cpuPercent, one.bytes, one.session, one.owner, one.viaGate) = (1_108, 15_070_000_000, nil, nil, false)
        return one
    }
    func chat(_ n: Int32, _ name: String, _ folder: String) -> WorkItem {
        var one = item(n, .claudeSession, "Claude Code", name, ran: 90_000)  // not words: a product name
        one.folder = folder
        return one
    }
    func job(_ n: Int32, _ name: String, _ owner: JobOwner?, from: String = "", kind: WorkItem.Kind = .command, ran: Double = 5_000, viaGate: Bool = false) -> WorkItem {
        var one = item(n, kind, name, from, ran: ran)
        (one.owner, one.viaGate) = (owner, viaGate)
        return one
    }
    let a = JobOwner(name: long, chat: DemoJobs.pid(1)), b = JobOwner(name: "gnomando-windows", chat: DemoJobs.pid(2)), closed = JobOwner(name: "gatherfall-website")  // not words: chats' names
    let ordered = [job(20, "generate-crowd-animations.py", a), job(21, "test-all", a), job(32, "npm", a, ran: 50), job(22, "rsync", a, ran: 0)]  // not words: samples' names
    var behind = job(30, "node", nil, from: "Terminal")  // not words: a sample's names
    behind.isLeftBehind = true
    let slowed = job(26, "bake", b), paused = job(27, "encode", b), asked = job(28, "Unreal Editor", b)  // not words: samples' names
    let work = [chat(1, long, fitProjects[0]), chat(2, b.name, fitProjects[1]), chat(3, "cairn-w11", fitProjects[4]), chat(4, "turquoise", "C:\\Sample\\t"), chat(5, long, "C:\\Sample\\u"),  // not words: chats' names
                chat(6, "notes", "C:\\Sample\\v")] + ordered + [  // not words: a chat's name
        job(23, "shot-12", b, viaGate: true), job(24, "shot-13", b, viaGate: true), job(25, "Blender", b, kind: .render), slowed, paused, asked,  // not words: samples' names
        job(29, "package", closed, viaGate: true), behind, job(31, "Claude", nil, kind: .claudeApp),  // not words: samples' names
    ]
    let gate = [("shot-12", 23, 400.0), ("shot-13", 24, 40_000), ("package", 29, 60)].map { name, n, ran in  // not words: samples' names
        GateState.Job(id: name, name: name, pid: DemoJobs.pid(Int32(n)), gpu: true, needRAM: 6 << 30, grantedAt: ago(ran), paused: false)
    } + [GateState.Job(id: "new", name: "shot-14", pid: nil, gpu: true, needRAM: 6 << 30, grantedAt: ago(1), paused: false)]  // not words: a sample's name
    let past = PastRuns(["shot-12", "shot-13", "package", "gnomando-suite"].flatMap { name in  // not words: samples' names
        (0..<PastRuns.fewest).map { _ in JobRun(name: name, folder: "", seconds: 5_400, exit: 0, ended: now) }
    })
    let askers: [JobOwner?] = [a, b, closed, nil]
    var owners = JobOwners()
    owners.take(askers.enumerated().map { n, owner in .init(key: JobKey(pid: DemoJobs.pid(Int32(40 + n)), started: now), name: owner?.name ?? "Terminal", isAbove: true, owner: owner) })  // not words: a program's name
    let states: [Int32: SessionActivity.State] = [DemoJobs.pid(1): .working, DemoJobs.pid(2): .idle(since: ago(200_000)), DemoJobs.pid(3): .working,
                                                  DemoJobs.pid(4): .idle(since: ago(60)), DemoJobs.pid(5): .idle(since: ago(60)), DemoJobs.pid(6): .idle(since: ago(60))]
    let still: Set<JobKey> = [work[2].key, paused.key], first = isFirst ? FirstProject(folder: fitProjects[0], now: now) : nil, order = fitOrderSample(ordered, now: now)
    let cards = JobCards(work: work, states: states, waiting: fitGateSample(now: now) { DemoJobs.pid(Int32(40 + $0 % askers.count)) }, granted: gate, owners: owners,
                         projects: fitProjects, first: first, now: now, isPaused: { still.contains($0) }, isQueued: { order.isQueued($0) }, waitsFor: { order.waitsFor($0) },
                         stoodLong: { order.isQueued($0) }, inOrder: order.order.entries.count)
    return (JobsSample(cards: cards, times: JobTimes(past: past, granted: gate, now: now), first: first, paused: still, slowed: [slowed.key], asked: asked.key,
                       open: isFirst ? nil : ordered[1].id), order)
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
    // Messages served, so that what a page reads as it is shown (battery, jobs, history) comes in before the counting paints: a page drawn before its read
    // showed no battery link, and no cut beside it.
    func serve(_ seconds: Double) {
        let end = Date().addingTimeInterval(seconds)
        var message = MSG()
        while Date() < end {
            while PeekMessageW(&message, nil, 0, 0, UINT(PM_REMOVE)) { TranslateMessage(&message); DispatchMessageW(&message) }
            Sleep(20)
        }
    }
    // `--fit-draw`: with the pixels, for a picture of what is measured, or to see that the texts are the same with them.
    drawsNothing = !arguments.contains("--fit-draw")
    defer { drawsNothing = false }
    for page in RailPage.allCases {
        showPage(page)
        serve(0.2)
    }
    // Until the last answer is in, however busy the PC is, and two seconds for what no flag tells of: 1.5 s a page was 24 s on a quiet PC, and on a busy one
    // a page was measured without its rows and nothing said so (T260). Not Health check's: Windows Update's service had not answered it in two minutes
    // (T261), and `fitHealthSamples` holds all its rows can say.
    func missing() -> [String] {
        [(loginReading, RailPage.login), (uninstallReading, .uninstall), (bgReading, .background), (crashReading, .crashes), (reportLoading, .report)].filter { $0.0 }.map { "\($0.1)" }
    }
    let readBy = Date().addingTimeInterval(120)
    serve(2)
    while !missing().isEmpty, Date() < readBy { serve(0.1) }
    /// A page as the rail shows it, but not read again (T260): each of 106 languages began every page's reads anew - programs, services, Windows Update's search -
    /// and no answer was ever taken in, for no message is served from here on. It was most of the check's time.
    func turnTo(_ page: RailPage) {
        currentPage = page
        scrollY = 0
    }
    var lines = missing().map { "\($0): not read within two minutes, so not measured" }  // not words: a check's line
    var seen = Set<String>()
    var languages = Set<String>()
    // `--fit-texts <file>`: every text measured, "<language> <page> <kind> <width px> <room px> <text>": English's, to tell what never was (`fit-unseen.py`),
    // or with `--fit-texts-all` every language's, to hold two builds beside each other.
    let textsFile = argument("--fit-texts"), textsOfAll = arguments.contains("--fit-texts-all")
    func keeps(_ language: Language) -> Bool { textsFile != nil && (textsOfAll || language.rawValue == "en") }
    var texts = Set<String>()
    func note(_ language: Language, _ place: String, _ k: Double) {
        for one in fitCuts?.measured ?? [] { texts.insert("\(language.rawValue)\t\(place)\t\(one.kind.rawValue)\t\(Int(one.width))\t\(Int(one.room))\t\(one.text.replacingOccurrences(of: "\n", with: " "))") }  // not words: a check's line
        for cut in fitCuts?.cuts ?? [] {
            let line = "\(language.rawValue)\t\(place)\t\(Int(((cut.width - cut.room) / k).rounded(.up)))\t\(Int((cut.room / k).rounded()))\t\(cut.kind.rawValue)\t\(cut.text)"  // not words: a check's line
            if seen.insert(line).inserted { lines.append(line); languages.insert(language.rawValue) }
        }
    }
    /// What no text tells: a part past the page's edge, or its column's, and a button over part of another. A row may hold its own buttons whole; the open rail lies over the
    /// page by design, and a part that scrolls by itself lies only over what scrolls with it.
    func checkParts() {
        for part in mainDrawn {
            // By the window's edge alone a button could stand 24 pt past its own column and nobody was told (T333).
            let column = part.region.flatMap { id in scrollRegions.first { $0.id == id } }?.box
            let left = column?.x ?? 0, right = column?.right ?? Double(client.right)
            guard part.box.x < left - 0.5 || part.box.right > right + 0.5 else { continue }
            fitCuts?.check(part.name(), width: max(part.box.right - left, right - part.box.x), room: right - left, .outside)
        }
        guard !rail.isActive else { return }
        let pressed = mainDrawn.filter { !$0.target.isOnlyRead && $0.box.w > 0 }
        for (n, a) in pressed.enumerated() {
            for b in pressed[(n + 1)...] where a.region == b.region {
                let w = min(a.box.right, b.box.right) - max(a.box.x, b.box.x), h = min(a.box.bottom, b.box.bottom) - max(a.box.y, b.box.y)
                guard w > 1, h > 1, w < min(a.box.w, b.box.w) - 1 || h < min(a.box.h, b.box.h) - 1 else { continue }
                fitCuts?.check(a.name() + " | " + b.name(), width: min(w, h), room: 0, .over)
            }
        }
    }
    /// The page shown now, scrolled top to bottom; a next screen overlaps the last by 40 pt, so a text cut at the fold
    /// is seen whole once.
    /// `regions`: the self-scrolling parts to scroll through, nil for all; a pane switch changes only the right column.
    func measureShownPage(_ language: Language, _ place: String, regions: Set<Int>? = nil) {
        hold(place, window)
        var top = 0.0
        while true {
            scrollY = top
            fitCuts = FitCuts(keepsAll: keeps(language))
            paintNow()
            checkParts()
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
                fitCuts = FitCuts(keepsAll: keeps(language))
                paintNow()
                note(language, place, k)
                guard at + shown < region.content else { break }
                at += shown - 40
            }
            regionScroll[region.id] = saved
        }
    }
    /// `--fit-hold <place>`: the state of that name painted with its pixels and left standing for a picture (`scripts/windows/fit-shot.ps1`), then the check ends.
    func hold(_ place: String, _ window: HWND) {
        guard argument("--fit-hold") == place else { return }
        drawsNothing = false
        scrollY = argument("--fit-scroll").flatMap(Double.init) ?? 0
        RedrawWindow(window, nil, nil, UINT(RDW_INVALIDATE | RDW_UPDATENOW))
        try? place.write(toFile: file, atomically: true, encoding: .utf8)
        serve(12)
        exit(0)
    }
    /// What stands in view of the page shown now.
    func measureScreen(_ language: Language, _ place: String) {
        fitCuts = FitCuts(keepsAll: keeps(language))
        paintNow()
        checkParts()
        note(language, place, k)
    }
    func measurePreview(_ language: Language, _ place: String) {
        guard let preview, let strip else { return }
        placePreview(preview, under: labelScreenRect(), on: strip)
        fitCuts = FitCuts(keepsAll: keeps(language))
        hold(place, preview)
        RedrawWindow(preview, nil, nil, UINT(RDW_INVALIDATE | RDW_UPDATENOW))
        note(language, place, previewScale(preview))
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
    let diskBefore = (diskGroups, diskScanned, diskTicked, diskLargeDepth, diskInUseShown, diskPane)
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
    // `--fit-language ta,ml`: these alone, for a change of their words.
    let named = argument("--fit-language").map { Set($0.split(separator: ",").map(String.init)) }
    let mine = Language.offered.filter { named?.contains($0.rawValue) ?? true }.enumerated().filter { $0.offset % part[1] == part[0] - 1 }.map(\.element)
    let healthSamples = fitHealthSamples(now: now), healthBefore = healthFacts
    let states = fitStates(now: now), putBack = keepPages()
    for language in mine {
        measuredOnce = [:]
        Language.choice = language
        applyLayoutDirection()
        // The frame's "no heavy jobs" line shows only while no job runs, so a run beside an agent's jobs never
        // measured it and Galician, Malayalam and Tamil spilled unseen (after T178): drawn with the jobs as read and
        // with none.
        for (gamer, place, noJobs) in [(false, "preview", false), (true, "preview+gamer", false),
                                       (true, "preview+gamer+nojobs", true)] {  // not words: a check's places
            forceGamerFrame = gamer || gamerBefore
            let jobsBefore = gamerJobs, itemsBefore = jobItems
            if noJobs { gamerJobs = []; jobItems = jobItems ?? [] }
            measurePreview(language, place)
            gamerJobs = jobsBefore; jobItems = itemsBefore
        }
        forceGamerFrame = gamerBefore
        for page in RailPage.allCases {
            turnTo(page)
            measureShownPage(language, "\(page)")
        }
        turnTo(.health)
        for (n, sample) in healthSamples.enumerated() {
            healthFacts = sample
            measureShownPage(language, "health+sample\(n)")  // not words: a check's place
        }
        healthFacts = healthBefore
        turnTo(.crashes)
        crashReading = true
        measureShownPage(language, "crashes+reading")  // not words: a check's place
        crashReading = false
        // The states this PC is not in, then every sentence there is, word by word (T261, FitStates.swift).
        for state in states {
            state.set()
            if let page = state.page {
                turnTo(page)
                hold("\(page)+\(state.name)", window)
                if state.isFirstScreen { measureScreen(language, "\(page)+\(state.name)") } else { measureShownPage(language, "\(page)+\(state.name)") }  // not words: a check's place
            } else { measurePreview(language, "preview+\(state.name)") }  // not words: a check's place
            putBack()
        }
        fitCuts = FitCuts(keepsAll: keeps(language))
        fitWords(window, k)
        note(language, "words", k)  // not words: a check's place
        // My jobs with a project first and with none, and all its cards can hold (T218, T229): drawn only while agents work, so a run on a quiet machine
        // measured none of it. Nothing reads this PC's own jobs here: they took the made-up ones' place before the first look (T223, D3).
        let controlBefore = jobControl
        turnTo(.jobs)
        for isFirst in [true, false] {
            let sample = fitJobsSample(now: now, first: isFirst)
            (jobsSample, jobControl, placesOpen) = (sample.page, sample.order, sample.page.open)
            measureShownPage(language, isFirst ? "jobs+first" : "jobs+choices")  // not words: a check's places
            if jobControl.order.entries.count != 3 || jobControl.order.arriving.count != 1 || drawnJobs.isEmpty || drawnPlaces.isEmpty != isFirst { lines.append("\(language) jobs: the made-up jobs were gone before they were measured") }  // not words: a check's line
        }
        // With no run order a row's button says "Order": measured before only while this PC had a job of its own to show (T274).
        (jobsSample, jobControl, placesOpen) = (fitJobsSample(now: now, first: false).page, WinJobs(ownPID: Int32(bitPattern: GetCurrentProcessId()), hands: .none), nil)
        measureShownPage(language, "jobs+no order")  // not words: a check's place
        (jobsSample, jobControl) = (nil, controlBefore)
        turnTo(.report)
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
        turnTo(.disk)
        diskPane = .wholeSSD
        driveMeasured = driveSample.measure
        driveSections = driveSample.sections
        measureShownPage(language, "disk+drive")  // not words: a check's place
        (driveMeasured, driveSections, diskPane) = driveBefore
        // Clean up disk after a scan (F6): each category's pane, Selected with every first row ticked, and the large
        // files with their In use part folded and shown.
        diskGroups = diskSample
        (diskScanned, diskLargeDepth) = (true, .deep)
        diskTicked = Set(diskSample.flatMap(\.items).filter(\.ticked).map(diskKey))
        let panes: [WinDiskPane] = [.selected] + diskSample.map { .category($0.category) }
        for pane in panes {
            diskPane = pane
            for shown in pane == .category(.largeFiles) ? [false, true] : [diskInUseShown] {
                diskInUseShown = shown
                measureShownPage(language, "disk+\(pane)", regions: [diskDetailRegion])  // not words: a check's place
            }
        }
        (diskGroups, diskScanned, diskTicked, diskLargeDepth, diskInUseShown, diskPane) = diskBefore
        // Overview's "Why is it slow?" card shows only while a cause holds, so a healthy machine never drew it here and
        // its stuck reporter's sentence ran cut for days (T152): each cause Windows can name, drawn at the top.
        turnTo(.overview)
        for (name, cause) in sampleCauses {
            forcedSlowCause = cause
            measureScreen(language, "overview+\(name)")
        }
        forcedSlowCause = nil
    }
    (fitCuts, measuredOnce) = (nil, nil)
    if let preview { hidePreview(preview) }
    lines.append("\(lines.count) cuts in \(languages.count) of \(mine.count) languages")  // not words: a check's line
    if let textsFile { try? (texts.sorted().joined(separator: "\n") + "\n").write(toFile: textsFile, atomically: true, encoding: .utf8) }
    try? (lines.joined(separator: "\n") + "\n").write(toFile: file, atomically: true, encoding: .utf8)
    return lines.count == 1 ? 0 : 1
}
