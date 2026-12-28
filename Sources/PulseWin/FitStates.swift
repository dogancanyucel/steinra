// The states of the pages that this PC is not in, made up for the text check (T261): an uninstaller that runs, a search that failed, a leftover somebody still writes to, a laptop with
// every part ASUS builds in. The check measured what the PC it ran on happened to show, and half of the sentences Windows can say stood in no paint of it (`fit-unseen.py`). A state sets a
// page's own values, as a read or a press would; `keepPages` puts them all back after each one.
import Foundation
import PulseCore
import PulseText
import PulseWinProbes
import WinSDK

struct FitState {
    /// nil: the preview.
    let page: RailPage?, name: String
    /// Only what stands in view without scrolling: the rest of the page is as it was.
    let isFirstScreen: Bool
    let set: () -> Void
    init(_ page: RailPage?, _ name: String, isFirstScreen: Bool = false, _ set: @escaping () -> Void) {
        self.page = page; self.name = name; self.isFirstScreen = isFirstScreen; self.set = set
    }
}

/// Everything a state may change, as it is now; what comes back puts it there again.
func keepPages() -> () -> Void {
    let updates = (updSearch, updSearching, updInstalling, updNews, appsList, appsSearching, appInstalling, appStillOpen, makerUpdaters, makerInstalling)
    let uninstall = (uninstallPrograms, uninstallStore, uninstallPortable, uninstallSearch, uninstallStoreRefusal, uninstallReading)
    let chosen = (uninstallChosen, uninstallPieces, uninstallStage, uninstallTicked, uninstallMessage)
    let gone = (goneOpen, goneGroups, goneUnread, goneScanning, goneMoving, goneTicked, goneMessage)
    let background = (bgRead, bgNews, bgStillOpen, bgFilter, bgTicked, bgBefore)
    let login = (loginItems, loginUnread, loginNews)
    let free = (rows, showSmall, pageMessage, pageMessagePage, forceOffer), held = pagedHeld, squeezed = (compression, compressionWord, compressionOutcome)
    let overview = (readings, gameMode, gamePowerSaving, gameNews, forcedWarnings, rail)
    let past = (historyRecorder, historyRange, groupSpan, groupSummary, crashLog, crashReadable, crashesWithReport, weeklyReport, reportAlerts)
    let settings = (languageListOpen, forcedLanguageTitle, updateRecord, updateDoing, forcedJobMessage, reportNotifySetting)
    let disk = (diskGroups, diskScanned, diskScanning, diskTicked, diskLargeDepth, diskInUseShown, diskPane, driveMeasured, driveMeasuring)
    let laptop = (laptopModel, laptopScreen, laptopChoices, laptopPluggedIn, laptopGauges, laptopRefusals, splendidFacts, visualSkipped)
    let laptopNow = (gHelperRunning, gpuEcoNow, gpuSwitching, gpuWaitingSince, keyboardNow)
    let gamer = (forceGamerFrame, gamerJobs, gamerLists, gamerTicked, gamerPauseTicked, gamerNews, gamerScroll, jobItems), filling = fillingWords
    return {
        (updSearch, updSearching, updInstalling, updNews, appsList, appsSearching, appInstalling, appStillOpen, makerUpdaters, makerInstalling) = updates
        (uninstallPrograms, uninstallStore, uninstallPortable, uninstallSearch, uninstallStoreRefusal, uninstallReading) = uninstall
        (uninstallChosen, uninstallPieces, uninstallStage, uninstallTicked, uninstallMessage) = chosen
        (goneOpen, goneGroups, goneUnread, goneScanning, goneMoving, goneTicked, goneMessage) = gone
        (bgRead, bgNews, bgStillOpen, bgFilter, bgTicked, bgBefore) = background
        (loginItems, loginUnread, loginNews) = login
        (rows, showSmall, pageMessage, pageMessagePage, forceOffer) = free
        pagedHeld = held
        (compression, compressionWord, compressionOutcome) = squeezed
        (readings, gameMode, gamePowerSaving, gameNews, forcedWarnings, rail) = overview
        (historyRecorder, historyRange, groupSpan, groupSummary, crashLog, crashReadable, crashesWithReport, weeklyReport, reportAlerts) = past
        (languageListOpen, forcedLanguageTitle, updateRecord, updateDoing, forcedJobMessage, reportNotifySetting) = settings
        (diskGroups, diskScanned, diskScanning, diskTicked, diskLargeDepth, diskInUseShown, diskPane, driveMeasured, driveMeasuring) = disk
        (laptopModel, laptopScreen, laptopChoices, laptopPluggedIn, laptopGauges, laptopRefusals, splendidFacts, visualSkipped) = laptop
        (gHelperRunning, gpuEcoNow, gpuSwitching, gpuWaitingSince, keyboardNow) = laptopNow
        (forceGamerFrame, gamerJobs, gamerLists, gamerTicked, gamerPauseTicked, gamerNews, gamerScroll, jobItems) = gamer
        fillingWords = filling
    }
}

private let gb: UInt64 = 1_000_000_000, day: TimeInterval = 86_400
private let code = WinProgram(name: "Microsoft Visual Studio Code", path: "C:\\Sample\\Code\\Code.exe", pids: [7], bytes: gb, hasWindow: true, isForeground: false)  // not words: a sample's names

/// Free up memory's card while Windows' memory compression is off (T287): offered, refused, waiting for a restart, and on.
private func compressionStates() -> [FitState] {
    let outcomes: [(String, WinCompression, MemoryCompression.Outcome?)] = [
        ("compression off", .off, nil), ("compression refused", .off, .refused(.timedOut(tool: WinCompression.turnOn.tool, seconds: 30))),  // not words: the states' names
        ("compression after a restart", .off, .afterRestart), ("compression on", .on, .on),  // not words: the states' names
    ]
    return outcomes.map { name, state, outcome in
        FitState(.freeUp, name, isFirstScreen: true) { (compression, compressionWord, compressionOutcome) = (state, nil, outcome) }
    }
}

/// Free up memory while some of it is compressed or in the page file (T301): a program with a Quit, one with a note beside it, and one of Windows' own. Their sizes are the widest there
/// are: Georgian's "1000 მეგაბაიტი" was cut, and the check saw it only on the day a program of this PC held that much (2026-12-25).
private func pagedStates() -> [FitState] {
    let shell = WinProgram(name: "Windows Explorer", path: windowsFolder + "\\explorer.exe", pids: [8], bytes: 1000 << 20, hasWindow: true, isForeground: false)  // not words: a sample's names
    let terminal = WinProgram(name: "WindowsTerminal", path: "C:\\Sample\\WindowsTerminal.exe", pids: [9], bytes: 107_266_808_217, hasWindow: true, isForeground: false)  // not words: a sample's names
    return [FitState(.freeUp, "page file") {  // not words: a state's name
        rows = WinFreeUp.rows([code, shell, terminal], windowsFolder: windowsFolder, ownName: ownName, hosts: [9])
        pagedHeld = [7: .init(bytes: 5 * gb), 8: .init(bytes: 2 * gb), 9: .init(bytes: gb)]
    }]
}

/// The disk while it fills up (T308): as long as it is ever said to take, with who writes and with nobody who can be seen, and beside the disk's own warning.
private func fillingStates() -> [FitState] {
    let fall = DiskFall.Filling(free: 120 * gb, lost: 6 * gb, seconds: 60)
    let writers: [(String, DiskWriter)] = [("writer", .program(name: "UnrealEditor-Cmd", of: "dogancanyucelhistory video agent", bytes: 6 * gb)), ("nobody", .nobodySeen), ("page file", .memory(bytes: 107 * gb))]  // not words: samples' names
    return writers.flatMap { name, writer in
        [RailPage.jobs, nil].map { page in
            FitState(page, "filling, " + name, isFirstScreen: true) { (fillingWords, forcedWarnings) = (FillingWords(fall, total: 511 * gb, writer: writer), [.disk]) }  // not words: a state's name
        }
    }
}

func fitStates(now: Date) -> [FitState] {
    let open = WinFreeUp.rows([code], windowsFolder: windowsFolder, ownName: ownName).first
    return updateStates(now: now, open: open) + uninstallStates() + goneStates(now: now) + backgroundStates(open: open) + loginStates(open: open) + overviewStates(now: now) + compressionStates() + pagedStates() + fillingStates()
        + pastStates(now: now) + diskStates(now: now) + laptopStates() + previewStates(now: now) + railStates()
}

/// A Quit's answer with the way to force it, as each page that has a Quit draws it.
private func forced(_ page: RailPage, _ more: @escaping () -> Void = {}) -> FitState {
    FitState(page, "force") { (pageMessage, pageMessagePage, forceOffer) = (tf(.quitStillOpen, ["app": code.name]), page, code); more() }
}

// MARK: - Update drivers & apps

private func updateStates(now: Date, open: WinFreeUp.Row?) -> [FitState] {
    let refused = Int32(bitPattern: 0x8024_402C)
    let driver = WinDriverUpdate(id: "a", title: "Intel Corporation - Bluetooth - 23.160.0.4", driverClass: "Bluetooth", device: "Intel(R) Wireless Bluetooth(R)", date: now, bytes: 48_000_000)  // not words: samples' names
    let firmware = WinDriverUpdate(id: "b", title: "ASUSTeK COMPUTER INC. - Firmware - 3.10.0.0", driverClass: "Firmware", device: "System Firmware", date: now, bytes: 22_000_000)  // not words: samples' names
    let app = WinAppUpdate(name: code.name, id: "Microsoft.VisualStudioCode", version: "1.107.0", available: "1.108.1", source: "winget")  // not words: samples' names
    func updates(_ name: String, _ search: DriverUpdates.Search?, _ apps: WingetApps.List?, reading: Bool = false) -> FitState {
        FitState(.updates, name) { (updSearch, appsList, updSearching, appsSearching) = (search, apps, reading, reading) }
    }
    return [updates("reading", nil, nil, reading: true), updates("not asked", nil, nil), updates("failed", .failed(hresult: refused), .unread(code: refused)),  // not words: a state's name
            updates("failed unsaid", .failed(hresult: nil), .unread(code: nil)), updates("none", .found([], partly: false), .apps([])), updates("partly", .found([], partly: true), .missing),  // not words: a state's name
            updates("rows", .found([driver, firmware], partly: false), .apps([app])),
            FitState(.updates, "still open") { appStillOpen = open; (updNews, updSearch) = ((t(.updCancelledWindows), true), nil) },  // not words: a state's name
            FitState(.updates, "makers, there") { makerUpdaters = WinMakers.updaters.map { MakerUpdaters.Found(updater: $0, target: "C:\\Sample\\Updater.lnk") } },
            FitState(.updates, "makers, missing") { makerUpdaters = WinMakers.updaters.map { MakerUpdaters.Found(updater: $0, target: nil) } },
            forced(.updates)]
}

// MARK: - Uninstall apps and its leftovers

private func uninstallStates() -> [FitState] {
    let desktop = WinInstalled(source: .machine, key: "x", name: code.name, publisher: "Microsoft Corporation", version: "1.108.1", uninstallCommand: "C:\\Sample\\Code\\unins000.exe", estimatedBytes: gb)  // not words: samples' names
    let store = WinInstalled(source: .store, key: "s", name: "Xbox", publisher: "Microsoft Corporation", packageFamily: "Microsoft.Xbox_8wekyb3d8bbwe")  // not words: samples' names
    let portable = WinInstalled(source: .portable, key: "p", name: "GHelper", installLocation: "C:\\Sample\\GHelper")  // not words: samples' names
    let locked = WinInstalled(source: .machine, key: "l", name: "Microsoft Edge", noRemove: true)  // not words: a sample's name
    let pieces = WinPiece.Kind.allCases.enumerated().map { n, kind in
        WinFoundPiece(piece: WinPiece(kind: kind, path: "C:\\Sample\\Code \(n)", match: n % 2 == 0 ? .exact : .name), bytes: UInt64(n + 1) * gb / 4, holdsPrograms: n == 1, needsAdmin: n % 2 == 1,  // not words: a sample's path
                      hold: n == 2 ? WinPieceHold(restartDeletes: 3, openIn: []) : n == 3 ? WinPieceHold(restartDeletes: 0, openIn: [code.name]) : nil,
                      stillInstalled: n == 4 ? "Microsoft Visual Studio 2026" : nil, unread: n == 5, startedBy: n == 6 ? "Microsoft Office Click-to-Run Service" : nil)  // not words: samples' names
    }
    func page(_ name: String, _ chosen: WinInstalled, _ stage: UninstallStage, _ found: [WinFoundPiece]?, ticked: Bool = true) -> FitState {
        FitState(.uninstall, name) { (uninstallChosen, uninstallStage, uninstallPieces, uninstallTicked) = (chosen, stage, found, ticked ? Set(pieces.map(\.id)) : []) }
    }
    func list(_ name: String, _ search: String) -> FitState {
        FitState(.uninstall, name) { (uninstallChosen, uninstallPrograms, uninstallStore, uninstallPortable, uninstallSearch) = (nil, [desktop, locked], [store], [portable], search) }
    }
    return [page("before", desktop, .before, pieces), page("before, reading", store, .before, nil), page("before, none", portable, .before, []), page("locked", locked, .before, []),
            page("running", desktop, .running, pieces), page("running, store", store, .running, pieces), page("after", desktop, .after, pieces),
            page("after, unticked", desktop, .after, pieces, ticked: false), page("after, none", desktop, .after, []), page("moving", desktop, .moving, pieces),
            list("list", ""), list("list, none found", "?"),  // not words: a state's name
            FitState(.uninstall, "list reading") { (uninstallPrograms, uninstallReading) = (nil, true) }, FitState(.uninstall, "store refused") { uninstallStoreRefusal = .notPermitted }]  // not words: a state's name
}

private func goneStates(now: Date) -> [FitState] {
    let reasons: [WinGoneGroup.Reason] = [.running([code.name]), .started(by: "Microsoft Office Click-to-Run Service"), .openUnread, .driveMissing("D:"), .vendorInstalled(app: "Microsoft Visual Studio 2026"),  // not words: samples' names
                                          .recentlyWritten(days: 12), .holdsPrograms, .holdsSaves, .holdsHistory, .unread, .programGone, .nothingOwns]
    let groups = reasons.enumerated().map { n, reason in
        WinGoneGroup(name: "Sample Program \(n)", pieces: [WinGoneFound(piece: WinGonePiece(kind: .folder, path: "C:\\Sample\\Program \(n)"), bytes: UInt64(n + 1) * gb, lastWritten: now - 40 * day)], reason: reason)  // not words: samples' names
    }
    func gone(_ name: String, _ found: [WinGoneGroup]?, unread: Bool = false, scanning: Bool = false, moving: Bool = false) -> FitState {
        FitState(.uninstall, "leftovers, " + name) { (goneOpen, uninstallChosen, goneGroups, goneUnread, goneScanning, goneMoving, goneTicked) = (true, nil, found, unread, scanning, moving, Set((found ?? []).map(\.id))) }
    }
    return [gone("reading", nil, scanning: true), gone("none", []), gone("unread", [], unread: true), gone("rows", groups), gone("moving", groups, moving: true)]
}

// MARK: - Background items and Open at login

private func backgroundStates(open: WinFreeUp.Row?) -> [FitState] {
    let kinds: [(WinBackgroundKind, Bool, WinServiceStart?, Bool, Bool, Bool)] = [  // kind, Microsoft's, start, running, enabled, stopping
        (.service, false, .automatic, true, true, false), (.service, false, .manual, false, true, false), (.service, false, .disabled, false, false, false), (.service, false, .automatic, true, true, true),
        (.service, false, .disabled, true, false, true), (.service, false, .disabled, true, false, false), (.service, true, .boot, true, true, false), (.service, true, .delayed, true, true, false),
        (.task, false, nil, true, true, false), (.task, false, nil, false, false, false), (.task, true, nil, false, true, false)]
    let items = kinds.enumerated().map { n, k in
        WinBackgroundItem(kind: k.0, key: "\\Sample\\Updater \(n)", name: "Microsoft Office Click-to-Run Service", program: "C:\\Sample\\Updater\\updater.exe", isMicrosoft: k.1, running: k.3, start: k.2,  // not words: samples' names
                          enabled: k.4, canStop: true, stopping: k.5)
    }
    func background(_ name: String, _ items: [WinBackgroundItem], filter: Int, ticked: Bool = false, unread: Bool = false) -> FitState {
        FitState(.background, name) {
            guard var read = bgRead else { return }
            (read.items, read.servicesUnread, read.tasksUnread) = (items, unread ? .notPermitted : nil, unread ? .timedOut(tool: "schtasks", seconds: 60) : nil)  // not words: a tool's name
            (bgRead, bgFilter, bgTicked) = (read, filter, ticked ? Set(items.filter(WinBackgroundBulk.isTickable).map(WinBackgroundBulk.id)) : [])
        }
    }
    return [background("rows", items, filter: 2), background("rows ticked", items, filter: 0, ticked: true), background("none", [], filter: 1), background("unread", [], filter: 0, unread: true),  // not words: a state's name
            FitState(.background, "reading") { bgRead = nil }, forced(.background) { bgStillOpen = open }]
}

private func loginStates(open: WinFreeUp.Row?) -> [FitState] {
    let sources: [WinStartupSource] = [.userRun, .machineRun, .machineRun32, .userFolder, .commonFolder, .storeApp, .steinraTask]
    let entries = sources.enumerated().flatMap { n, source in
        [WinStartupState.on, .off].map { state in
            WinStartupItem(source: source, key: "\(n)\(state)", name: code.name, command: "\"\(code.path)\" --background", program: code.path, state: state, fileFound: n % 3 != 1)  // not words: a sample's command
        }
    }
    return [FitState(.login, "rows") { (loginItems, loginUnread, rows) = (entries, [], [open].compactMap { $0 }) }, FitState(.login, "reading") { loginItems = nil },
            FitState(.login, "none") { (loginItems, loginUnread) = ([], []) }, FitState(.login, "unread") { loginUnread = [(source: .machineRun, why: .notPermitted)] },
            forced(.login) { (loginItems, rows) = (entries, [open].compactMap { $0 }) }, forced(.freeUp) { showSmall = true }]
}

// MARK: - Overview, Settings, and what the past holds

/// A battery in each state Windows tells, and nothing read yet: Overview and the preview both say it.
private func batteryStates(_ page: RailPage?) -> [FitState] {
    func state(_ name: String, has: Bool?, charging: Bool = false, pluggedIn: Bool = false) -> FitState {
        FitState(page, "battery " + name, isFirstScreen: true) {
            var r = readings
            (r.hasBattery, r.batteryPercent, r.charging, r.pluggedIn) = (has, has == true ? 100 : nil, charging, pluggedIn)
            readings = r
        }
    }
    return [state("none", has: false), state("not read", has: nil), state("charging", has: true, charging: true, pluggedIn: true), state("plugged in", has: true, pluggedIn: true), state("in use", has: true)]  // not words: a state's name
}

private func overviewStates(now: Date) -> [FitState] {
    let longest = StuckWatch.reporters.max { $0.count < $1.count } ?? ""
    let lowered = (0..<1_234).map { SlowedProcess(key: JobKey(pid: Int32($0), started: now), priority: 0x20) }
    let games = ["C:\\Sample\\Metro\\MetroExodus.exe", "C:\\Sample\\Cyberpunk\\Cyberpunk2077.exe"]  // not words: samples' names
    func said(_ name: String, _ words: @escaping () -> String) -> FitState {
        FitState(.overview, name, isFirstScreen: true) { (pageMessage, pageMessagePage) = (words(), .overview) }
    }
    func game(_ name: String, _ slow: [String], _ news: @escaping () -> String?) -> FitState {
        FitState(.overview, "game, " + name, isFirstScreen: true) { (gameMode, gamePowerSaving, gameNews) = (GameModeState(since: now, lowered: lowered), slow, news()) }
    }
    return batteryStates(.overview) + [
        said("quit, still open") { tf(.quitStillOpen, ["app": longest]) }, said("quit, gone") { tf(.quitDone, ["app": longest]) },  // not words: a state's name
        game("one", [games[0]]) { nil }, game("two", games) { nil }, game("fixed", []) { tf(.gameGPUFixed, ["game": games.map(gameName).joined(separator: ", ")]) },
        game("refused", games) { tf(.refusalSystemCodeWindows, ["code": "5"]) },
        FitState(.settings, "languages") { languageListOpen = true },
        // Its button while Steinra speaks as Windows does: "Same as Windows - " and the language's own name, which this PC shows in one language alone.
        FitState(.settings, "as Windows", isFirstScreen: true) { forcedLanguageTitle = tf(.languageWindows, ["language": Language.current.ownName]) },  // not words: a state's name
        FitState(.settings, "notifications off") { forcedJobMessage = .every; reportNotifySetting = 1 },  // not words: a state's name
        FitState(.settings, "update, by hand") { updateRecord.ready = nil; updateRecord.news = .cannotReplace("0.1.10") },  // not words: a state's name
        FitState(.settings, "update, none") { updateRecord.ready = nil; updateRecord.news = .newest },
        FitState(.settings, "update, looking") { updateDoing = .looking }]
}

private func pastStates(now: Date) -> [FitState] {
    let hours = (1..<20).map { n in
        GroupHour(start: now.timeIntervalSince1970 - Double(n) * 3_600, minutes: 60, sum: Dictionary(uniqueKeysWithValues: WinGroups.recorded.map { ($0, 60 * 11.1) }),
                  peak: Dictionary(uniqueKeysWithValues: WinGroups.recorded.map { ($0, 24.8) }))
    }
    var reading = WinReadings(), recorder = WinHistoryRecorder()
    (reading.used, reading.total, reading.free, reading.cpu, reading.gpu, reading.celsius) = (15 * gb, 16 * gb, gb, 100, 100, 101)
    for n in 1..<30 { _ = recorder.add(reading, groups: nil, battery: nil, at: now - Double(30 - n) * WinHistoryRecorder.step) }
    let made = recorder
    let crashes = [Crashes.Part.app, .helper].enumerated().map { n, part in
        Crashes.Record(id: "fit-\(n)", date: now - Double(n + 1) * day, part: part, version: "0.1.10 (1879)", kind: "0xC0000409 (ucrtbase.dll)", file: "")  // not words: a crash's code
    }
    let log = Crashes.Log(records: crashes, watchingSince: now - 40 * day)
    return GroupSpan.allCases.enumerated().map { n, span in
        FitState(.history, "span \(span.days)") { (historyRecorder, historyRange, groupSpan, groupSummary) = (made, n, span, GroupHistory.summary(hours, span: span, now: now)) }
    } + [FitState(.history, "reading") { groupSummary = nil }, FitState(.history, "none") { groupSummary = GroupHistory.summary([], span: groupSpan, now: now) },
         FitState(.crashes, "rows") { (crashLog, crashReadable, crashesWithReport) = (log, true, [crashes[0].id]) },
         FitState(.crashes, "none") { (crashLog, crashReadable) = (Crashes.Log(records: [], watchingSince: now - 40 * day), true) },
         FitState(.crashes, "unreadable") { (crashLog, crashReadable) = (log, false) },
         FitState(.report, "no alert") { (weeklyReport, reportAlerts) = (nil, []) }]  // not words: a state's name
}

// MARK: - Clean up disk

/// Beside `fitDiskSample`'s sections: what runs now, the quick scan's short list, and a Recycle Bin Windows says nothing of.
private func diskStates(now: Date) -> [FitState] {
    let old = WinLargeFile(path: "C:\\Users\\me\\Downloads\\old-installer.iso", bytes: 6 * gb, touched: now - 400 * day)  // not words: a sample's path
    func pane(_ name: String, _ group: WinDiskGroup) -> FitState {
        FitState(.disk, name) { (diskGroups, diskScanned, diskLargeDepth, diskPane) = ([group], true, .quick, .category(group.category)) }
    }
    return [pane("large, quick", WinLargeFiles.group([old], depth: .quick, unread: false, now: now)), pane("large, unread", WinLargeFiles.group([], depth: .deep, unread: true, now: now)),
            pane("bin, unread", WinDiskGroup(category: .recycleBin, items: [], note: .recycleBinUnread)),
            FitState(.disk, "scanning") { diskScanning = WinDiskCategory.allCases.max { $0.title.count < $1.title.count } },
            FitState(.disk, "measuring") { (diskPane, driveMeasured, driveMeasuring) = (.wholeSSD, nil, true) }]
}

// MARK: - Laptop

/// Every part one of ASUS's laptops may have, whichever this PC is: the page, its preview rows and its notices.
private func laptopStates() -> [FitState] {
    func laptop(_ page: RailPage?, _ name: String, usb: [AuraBacklight] = [], vivo: Bool = false, hdr: Bool = false, _ power: Bool = false) -> FitState {
        FitState(page, "laptop, " + name) {
            laptopModel = AsusModel(modeDevice: AsusACPI.performanceMode, hasChargeLimit: true, hasGPUEco: true, hasKeyboardLight: true, hasLighting: usb.isEmpty, hasLightPower: true,
                                    auraKeyboards: usb.map { AuraKeyboard(path: "", outputLength: 0, kind: AuraKeyboardKind(backlight: $0)) })
            laptopScreen = InternalScreen(device: "", rate: 144, rates: [60, 144])
            splendidFacts = SplendidFacts(exe: "", folder: "", vivo: vivo, duo: false, oled: true, amd: false, eReading: true, gamuts: LaptopGamut.allCases)
            laptopChoices = LaptopChoices(modeOnPower: .turbo, modeOnBattery: .silent, chargeLimit: 80, gpu: .optimized, screen: .auto, keyboardOnPower: .high, keyboardOnBattery: .low,
                                          lighting: LaptopLighting(effect: usb.isEmpty ? .cycle : .breathe, colour: 0xFF0000, speed: .fast), lightPower: LaptopLightPower(boot: true, sleep: false, shutdown: true),
                                          visual: LaptopVisual(mode: vivo ? .manual : .racing, temperature: LaptopVisual.temperatures[0], gamut: .native), dimmingOnPower: 100, dimmingOnBattery: 40)
            (laptopPluggedIn, laptopGauges, laptopRefusals, visualSkipped) = (power, LaptopGauges(cpuRPM: 6_400, gpuRPM: 6_400, celsius: 101), [.gpu], hdr)
            (gHelperRunning, gpuEcoNow, gpuSwitching, gpuWaitingSince, keyboardNow) = (true, power, !power, 1, .high)
        }
    }
    return [laptop(.laptop, "all"), laptop(.laptop, "two colours", usb: [.singleZone], vivo: true, true), laptop(.laptop, "zones", usb: [.perKey], hdr: true), laptop(nil, "all")]  // not words: a state's name
}

// MARK: - The preview and the rail

private func previewStates(now: Date) -> [FitState] {
    let hidden = WinProgram(name: "Everything", path: "C:\\Sample\\Everything\\Everything.exe", pids: [9], bytes: gb / 3, hasWindow: false, isForeground: false)  // not words: a sample's names
    let job = DemoJobs.work(now: now)[0]
    func gamer(_ name: String, ticked: Bool, _ news: @escaping () -> String?) -> FitState {
        FitState(nil, "gamer, " + name) {
            (forceGamerFrame, gamerJobs, jobItems, gamerLists, gamerScroll) = (true, [job], [job], WinGamerPick.Lists(apps: [code], background: [hidden]), 0)
            (gamerTicked, gamerPauseTicked, gamerNews) = (ticked ? Set([code, hidden].map(WinGamerPick.id)) : [], ticked, news())
        }
    }
    let kinds: [(String, AlertKind)] = [("memory", .pressure), ("disk", .disk), ("job", .jobTime)]  // not words: a check's places
    return batteryStates(nil) + kinds.map { name, kind in FitState(nil, "warning, " + name) { forcedWarnings = [kind] } }
        + [gamer("answered", ticked: true) { WinGamerWords.news([(code, .asked), (hidden, .open)]) }, gamer("saved", ticked: false) { t(.gamerSaved) }]
}

/// The rail as the pointer opens it: each page's title stands there too, the shown one's in bold. It was measured only when the mouse happened to lie on it.
private func railStates() -> [FitState] {
    var open = RailMotion()
    open.pointer(inside: true)
    open.step(elapsed: 1, animate: false)
    return RailPage.allCases.map { page in FitState(page, "rail open", isFirstScreen: true) { rail = open } }  // not words: a state's name
}

/// The narrowest message there is: Settings' column of 640 pt beside its widest button, in the language in force.
private func messageRoom(_ context: HDC?, _ k: Double) -> Double {
    let buttons: [StringKey] = [.forceQuitEllipsis, .commonOpenSettings, .updateInstallNow, .updatePage, .updCheckWindows]
    return (640 - 32 - 28 - 16) * k - (buttons.map { textWidth(context, t($0), font(12, FW_SEMIBOLD, scale: k)) }.max() ?? 0)
}

/// Every sentence there is, word by word: where a text wraps it is broken at its spaces alone, so on whichever page it stands only a word longer than the
/// room runs out of it. Names, numbers and dates are left out: a long one is the machine's. Lao puts spaces between phrases alone, so its "words" are up to
/// 426 pt. Left out are what no message of Windows' pages says: the Mac's list of caches and its My jobs, the questions Windows draws, and a note the
/// drive's own state measures where it stands.
func fitWords(_ window: HWND, _ k: Double) {
    let context = GetDC(window), room = messageRoom(context, k)
    defer { ReleaseDC(window, context) }
    let chosen = font(13, FW_SEMIBOLD, scale: k)
    let noMessage: Set<String> = ["ideaCachesWhat", "jobsSubtitle", "updConfirmBody", "updAppConfirmBodyWindows", "updMakerConfirmBodyWindows", "driveProgramDataNote"]
    for key in StringKey.allCases where !noMessage.contains(key.rawValue) {
        let text = t(key).replacingOccurrences(of: "\\{[^}]*\\}", with: "x", options: .regularExpression)
        fitCuts?.check(text, width: wrappedSize(context, text, chosen, width: room).w, room: room, .word)
    }
}
