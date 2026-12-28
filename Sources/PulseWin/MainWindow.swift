// The main window, drawn as the Mac's (owner, 2026-11-22, his photo of the Mac window: "bu sekilde olmaliydi"): the
// icon rail on the left, the glass behind, and each page's cards, rows and pill buttons painted on the glass as the
// strip and the preview are (DECISIONS "T51 main window look"). Every drawn part a screen reader or the keyboard needs
// carries an invisible native button (Reachable.swift); only the Quit and Force Quit confirmations are Windows' task
// dialogs. The pages: OverviewPage.swift and FreeUpMemoryPage.swift.
import Foundation
import PulseCore
import PulseText
import PulseWinProbes
import WinSDK

/// The Mac's pages (PulseCore's RailPage), by the Mac's names for them.
extension RailPage {
    var title: String {
        switch self {
        case .overview: t(.sectionOverview)
        case .health: t(.sectionHealth)
        case .history: t(.sectionHistory)
        case .report: t(.sectionReport)
        case .jobs: t(.sectionJobs)
        case .freeUp: t(.sectionOptimize)
        case .disk: t(.sectionDisk)
        case .background: t(.sectionBackground)
        case .login: t(.sectionLogin)
        case .uninstall: t(.sectionUninstall)
        case .updates: t(.sectionUpdatesWindows)
        case .crashes: t(.sectionCrashes)
        case .laptop: t(.sectionLaptop)
        case .settings: t(.sidebarSettings)
        }
    }
}

extension RailLink {
    var title: String {
        switch self {
        case .sponsor: t(.sidebarSponsor)
        case .updates: t(.sidebarUpdates)
        case .reportBug: t(.sidebarReportBug)
        }
    }

    /// Where the link goes. Report a bug fills the form's system and computer fields with Windows' own facts.
    var address: String? {
        switch self {
        case .sponsor: ThisApp.sponsors
        case .updates: ThisApp.releases
        case .reportBug: bugReportAddress()
        }
    }
}

/// GitHub's bug form with Windows' own facts in the system and computer fields; from the Crashes page also the
/// crash's line (T86, the Mac's T81).
func bugReportAddress(crash: String? = nil) -> String? {
    BugReport.url(version: installedVersion?.full,
                  macOS: MachineFacts.windowsBuild().flatMap { BugReport.windowsLine(build: $0.build, revision: $0.revision) },
                  mac: BugReport.macLine(chip: MachineFacts.processorName(), memoryBytes: MachineFacts.installedMemory() ?? 0),
                  crash: crash)?.absoluteString
}

/// The folder this copy runs from.
let programFolder: String? = {
    var buffer = [WCHAR](repeating: 0, count: 32_768)
    let length = GetModuleFileNameW(nil, &buffer, DWORD(buffer.count))
    guard length > 0 else { return nil }
    return String(decoding: buffer.prefix(Int(length)), as: UTF16.self).split(separator: "\\").dropLast().joined(separator: "\\")
}()
private let versionFile = programFolder.flatMap { try? String(contentsOfFile: $0 + "\\version.txt", encoding: .utf8) }
/// The installed version from `version.txt` beside the exe (install.ps1, make-installer.ps1); nil for a build run in place.
let installedVersion = AppVersion(lines: versionFile)
/// The maker's own Setup installed this copy: only such a one updates itself (T204).
let releasedCopy = WinUpdate.isReleased(versionFile: versionFile)

/// Opens an address (a web page, or a Windows Settings page) in its own app.
func openAddress(_ address: String) {
    withWide("open") { verb in withWide(address) { _ = ShellExecuteW(nil, verb, $0, nil, nil, SW_SHOWNORMAL) } }
}

/// File Explorer with these arguments. Windows' own by its full path: by its bare name, one planted in the current folder could be started instead (T202,
/// G5-8; Leftovers' button kept the bare name until T223).
func openExplorer(_ arguments: String) {
    withWide("open") { verb in
        withWide(windowsFolder + "\\explorer.exe") { exe in
            withWide(arguments) { _ = ShellExecuteW(nil, verb, exe, $0, nil, SW_SHOWNORMAL) }
        }
    }
}

/// A file shown selected in a File Explorer window (the Mac's Show in Finder).
func selectInExplorer(_ path: String) { openExplorer("/select,\"" + path + "\"") }

/// Several folders of one place, selected together in its window: a chat's folder is called by a number. At most 50, as on the Mac.
func selectInExplorer(_ paths: [String]) {
    guard let first = paths.first, let cut = first.lastIndex(of: "\\") else { return }
    guard paths.count > 1 else { return selectInExplorer(first) }
    var items = paths.prefix(50).compactMap { path in withWide(path) { ILCreateFromPathW($0) } }.map { UnsafePointer($0) as LPCITEMIDLIST? }
    defer { items.forEach { ILFree($0.map { UnsafeMutablePointer(mutating: $0) }) } }
    guard let place = withWide(String(first[..<cut]), { ILCreateFromPathW($0) }) else { return selectInExplorer(first) }
    defer { ILFree(place) }
    CoInitializeEx(nil, DWORD(COINIT_APARTMENTTHREADED.rawValue))
    defer { CoUninitialize() }
    if SHOpenFolderAndSelectItems(place, UINT(items.count), &items, 0) != S_OK { selectInExplorer(first) }
}

/// What a drawn part of the main window is, and the id of its reachable button.
enum MainTarget: Equatable {
    /// A screen reader reads it and a press does nothing: `activateMain`'s own last case, word for word (WindowPagesTests).
    var isOnlyRead: Bool {
        switch self {
        case .card, .group, .message, .text, .row, .pagedRow, .searchField, .version, .loginRow, .healthRow, .jobRow, .orderEntry, .gateRow, .updRow, .updAppRow, .updMakerRow, .crashRow: true
        default: false
        }
    }

    /// What a press in a measuring copy does all the same: it looks - at a page, a list read again, a folder in File Explorer - and ticks in its own
    /// memory. Everything else acts on his PC; its Quit, Clean up and Add folder did (T223, F1-3 and B7). Every case is named, so a new one has to be decided.
    var isLook: Bool {
        switch self {
        case .page, .link, .version, .optimize, .batterySettings, .windowsSettings, .card, .group, .message, .toggleSmall, .diskScan, .diskRow, .diskDeepScan, .diskShowInUse, .diskShowFiles,
             .diskUninstallApp, .diskPane, .driveMeasure, .loginRefresh, .loginRow, .healthRefresh, .healthRow, .healthAction, .jobRow, .jobOrder, .orderEntry, .updatePage, .gateRow, .gateOrder,
             .unProgram, .unPiece, .unLookNow, .goneOpen, .goneScan, .goneRow, .goneShow, .searchField, .bgRefresh, .bgFilter, .bgRow, .bgTickAll, .updCheck,
             .updRow, .updAppRow, .updMakerRow, .histRange, .histSpan, .crashesRefresh, .crashRow, .crashShow, .crashReport, .reportRefresh, .reportShowFile,
             .reportNotifySettings, .reportShowEarlier, .reportAllAlerts, .languageMenu, .languageChoice, .labelChip, .text, .row, .pagedRow: true
        case .whySlowAction, .force, .compressionOn, .compressionKeep, .diskClean, .diskAddFolder, .diskRemoveFromList, .loginOff, .loginOn, .loginQuit, .jobPause, .jobStop, .jobForce, .jobAdd, .jobLeave, .jobPlace,
             .orderUp, .orderDown, .orderOut, .orderResumeAll, .conductorSwitch, .jobSound, .jobMessage, .windowLook, .newVersionSwitch, .updateLook, .updateInstall, .gateCancel, .firstChoice, .firstOff,
             .unUninstall, .unMove, .goneMove, .bgAction, .bgQuit, .bgDisableTicked, .updInstall, .updAppInstall, .updAppQuit, .updMakerAct, .reportSave,
             .reportIdea, .laptopMode, .laptopGPU, .laptopScreen, .laptopKeyboard, .chargeDown, .chargeUp, .dimmingDown, .dimmingUp, .lightingEffect, .lightingColour,
             .lightingSpeed, .lightingColour2, .lightState, .visualMode, .visualTemperature, .visualGamut, .quit, .suggestedQuit, .pagedQuit, .gameMode, .gameModeOff, .gameGPUFix: false
        }
    }

    case page(RailPage), link(RailLink), version, optimize, whySlowAction, batterySettings, windowsSettings
    case card(Int), group(Int)
    case message, force, toggleSmall
    /// Free up memory's card while Windows' memory compression is off (T287): Turn on, and Keep it off.
    case compressionOn, compressionKeep
    /// Clean up disk's Scan (and Scan again), Clean up selected… and its rows by their place in the drawn list.
    case diskScan, diskClean, diskRow(Int)
    /// Clean up disk's large files (T97): Deep scan, Show on the folded In use part, and a program file's Uninstall… by
    /// its place among the rows that offer one.
    case diskDeepScan, diskShowInUse, diskUninstallApp(Int)
    /// Your folders (T178): Add folder… in the header, and a row's minus by its place among the folders drawn.
    case diskAddFolder, diskRemoveFromList(Int)
    /// What closed chats left (T256): their folders in File Explorer, by the row's place in the drawn list.
    case diskShowFiles(Int)
    /// Clean up disk's left column (T180): a row by its place in the column, which shows its pane on the right.
    case diskPane(Int)
    /// Clean up disk's Disk pane (T181): Measure whole drive, and Measure again after it.
    case driveMeasure
    /// Open at login's Refresh, and its rows, Don't open at login (or, on Steinra's own row while off, Open at login)
    /// and Quit now by their place in the drawn list.
    case loginRefresh, loginRow(Int), loginOff(Int), loginOn(Int), loginQuit(Int)
    /// Health check's Refresh, and its rows and their buttons by their place among the rows shown.
    case healthRefresh, healthRow(Int), healthAction(Int)
    /// My jobs' rows and their Pause / Resume, Stop…, Force Quit…, Order, and a new job's Add now and Leave running, the
    /// lines of the list an Order button opened (T299), and the run order's entries and their ↑ ↓ ✕, by the place each row
    /// keeps for itself (`RowSlots`); Resume all and clear; the conductor's switch.
    case jobRow(Int), jobPause(Int), jobStop(Int), jobForce(Int), jobAdd(Int), jobLeave(Int), jobOrder(Int), jobPlace(Int)
    case orderEntry(Int), orderUp(Int), orderDown(Int), orderOut(Int), orderResumeAll, conductorSwitch, newVersionSwitch, updateLook, updateInstall, updatePage
    /// The gate's waiting agents' jobs, their Cancel and their Order, by the place each keeps for itself (T51 part 4).
    case gateRow(Int), gateCancel(Int), gateOrder(Int)
    /// My jobs' "Put first" buttons by the place each keeps (`drawnOffers`), and the band's Turn off (T218, T229).
    case firstChoice(Int), firstOff
    case unProgram(Int), unPiece(Int), unUninstall, unLookNow, unMove
    /// Leftovers of removed programs (T96): the row above the programs that shows them, Scan again and Move, and
    /// their group rows and Show in File Explorer by their place among the groups shown.
    case goneOpen, goneScan, goneMove, goneRow(Int), goneShow(Int)
    /// Uninstall apps' search box, Windows' own text box: its control id lives in this table with every other one.
    case searchField
    /// Background items' Refresh, its three filter pills, its rows (a click ticks a tickable one) and their Stop /
    /// Disable / Enable by their place among the rows shown, the still-running card's Quit, Tick all and Disable
    /// selected (T103).
    case bgRefresh, bgFilter(Int), bgRow(Int), bgAction(Int, WinBackgroundAction), bgQuit, bgTickAll, bgDisableTicked
    /// Update drivers & apps' Check for updates, and its rows and their Install by their place among the rows shown.
    case updCheck, updRow(Int), updInstall(Int)
    /// Its app rows and their Install by their place among the apps shown, and an open app's Quit.
    case updAppRow(Int), updAppInstall(Int), updAppQuit, updMakerRow(Int), updMakerAct(Int)
    /// History's hour-range pills and "Memory by kind"'s span pills, by their place.
    case histRange(Int), histSpan(Int)
    /// Crashes' Refresh, and its rows and their Show in File Explorer and Report a bug by their place in the list (T86).
    case crashesRefresh, crashRow(Int), crashShow(Int), crashReport(Int)
    /// Weekly report's Refresh, Save as file, Show in File Explorer, the notifications-off card's Open Settings, and its
    /// ideas' ticks by their place.
    case reportRefresh, reportSave, reportShowFile, reportNotifySettings, reportShowEarlier, reportAllAlerts, reportIdea(Int)
    /// Settings' language button, its choices by their place in `LanguageMenu.choices`, and the label's switches by
    /// their place in `LabelItem.allCases`.
    case languageMenu, languageChoice(Int), labelChip(Int)
    /// Settings' choice of the sound at a job's end, by its place in `JobSound.allCases`.
    case jobSound(Int)
    /// The same of the jobs whose end is told, by its place in `JobMessage.allCases`.
    case jobMessage(Int)
    case windowLook(Int)
    /// Laptop's mode, GPU, refresh rate and keyboard light cards by their place in `LaptopMode.allCases` /
    /// `LaptopGPU.allCases` / `LaptopScreen.allCases` / `LaptopKeyboard.allCases`, the charge limit's lower and raise, and
    /// the OLED dimming's dim and brighten.
    case laptopMode(Int), laptopGPU(Int), laptopScreen(Int), laptopKeyboard(Int), chargeDown, chargeUp, dimmingDown, dimmingUp
    /// The keyboard colour card's effects, swatches, speeds and second-colour swatches by their place in
    /// `offeredEffects` / `LaptopColours.swatches` / `LaptopSpeed.allCases` / `LaptopColours.swatches`.
    case lightingEffect(Int), lightingColour(Int), lightingSpeed(Int), lightingColour2(Int)
    /// The lit-states card's On / Off: row (startup, asleep, shut down) x 2, + 1 for Off.
    case lightState(Int)
    case visualMode(Int), visualTemperature(Int), visualGamut(Int)
    /// A page's `.message` parts as placed, numbered in drawn order by `paintMain` (`numberMessages`).
    case text(Int)
    /// Free up memory's rows, by their place in the drawn list; a suggestion's Quit by its place among the suggestions.
    case row(Int), quit(Int), suggestedQuit(Int)
    /// Its programs whose memory is compressed or in the page file, and their Quit, by the place each keeps (T301).
    case pagedRow(Int), pagedQuit(Int)
    /// Game mode (T114): Overview's on / off button, and its card's way off and GPU fix; its quit lists are the preview's
    /// frame's (T115, `PreviewTarget`).
    case gameMode, gameModeOff, gameGPUFix

    var id: Int32 {
        switch self {
        case .page(let page): 100 + Int32(page.rawValue)
        case .link(let link): 130 + Int32(link.rawValue)
        case .version: 140
        case .windowsSettings: 213
        case .gameMode: 214
        case .gameGPUFix: 215
        case .gameModeOff: 217
        case .optimize: 210
        case .whySlowAction: 211
        case .batterySettings: 212
        case .card(let index): MainIDBand.card.id(index)
        case .group(let index): MainIDBand.group.id(index)
        case .message: 300
        case .force: 301
        case .toggleSmall: 302
        case .compressionOn: 303
        case .compressionKeep: 304
        case .diskScan: 310
        case .diskClean: 311
        case .diskRow(let index): MainIDBand.diskRow.id(index)
        case .diskDeepScan: 312
        case .diskShowInUse: 313
        case .diskUninstallApp(let index): MainIDBand.diskUninstallApp.id(index)
        case .diskAddFolder: 314
        case .diskRemoveFromList(let index): MainIDBand.diskRemoveFromList.id(index)
        case .diskShowFiles(let index): MainIDBand.diskShowFiles.id(index)
        case .diskPane(let index): MainIDBand.diskPane.id(index)
        case .driveMeasure: 315
        case .loginRefresh: 320
        case .loginRow(let index): MainIDBand.loginRow.id(index)
        // A row draws either Don't open at login or Open at login, so the two share its button's id.
        case .loginOff(let index), .loginOn(let index): MainIDBand.loginRow.id(index, 1)
        case .loginQuit(let index): MainIDBand.loginRow.id(index, 2)
        case .healthRefresh: 330
        case .healthRow(let index): MainIDBand.healthRow.id(index)
        case .healthAction(let index): MainIDBand.healthRow.id(index, 1)
        case .jobRow(let index): MainIDBand.jobRow.id(index)
        case .jobPause(let index): MainIDBand.jobRow.id(index, 1)
        case .jobStop(let index): MainIDBand.jobRow.id(index, 2)
        case .jobForce(let index): MainIDBand.jobRow.id(index, 3)
        case .jobAdd(let index): MainIDBand.jobRow.id(index, 4)
        case .jobLeave(let index): MainIDBand.jobRow.id(index, 5)
        case .jobOrder(let index): MainIDBand.jobRow.id(index, 6)
        case .jobPlace(let index): MainIDBand.jobPlace.id(index)
        case .orderEntry(let index): MainIDBand.orderEntry.id(index)
        case .orderUp(let index): MainIDBand.orderEntry.id(index, 1)
        case .orderDown(let index): MainIDBand.orderEntry.id(index, 2)
        case .orderOut(let index): MainIDBand.orderEntry.id(index, 3)
        case .orderResumeAll: 340
        case .conductorSwitch: 341
        case .newVersionSwitch: 342
        case .updateLook: 343
        case .updateInstall: 344
        case .updatePage: 345
        case .gateRow(let index): MainIDBand.gateRow.id(index)
        case .gateCancel(let index): MainIDBand.gateRow.id(index, 1)
        case .gateOrder(let index): MainIDBand.gateRow.id(index, 2)
        case .firstChoice(let index): MainIDBand.firstChoice.id(index)
        case .firstOff: 524
        case .unUninstall: 351
        case .unLookNow: 352
        case .unMove: 353
        case .unProgram(let index): MainIDBand.unProgram.id(index)
        case .unPiece(let index): MainIDBand.unPiece.id(index)
        // Every control id is in this one switch, the search box's too: an id two parts share sends one's clicks to
        // the other (T96: Show leftovers first took 354, the search box's, and its click went to the box).
        case .searchField: 354
        case .goneOpen: 520
        case .goneScan: 522
        case .goneMove: 523
        case .goneRow(let index): MainIDBand.goneRow.id(index)
        case .goneShow(let index): MainIDBand.goneRow.id(index, 1)
        case .bgRefresh: 360
        case .bgQuit: 361
        case .bgFilter(let index): 362 + Int32(index)
        case .bgTickAll: 365
        case .bgDisableTicked: 366
        case .bgRow(let index): MainIDBand.bgRow.id(index)
        case .bgAction(let index, let action):
            MainIDBand.bgRow.id(index, 1 + Int32(WinBackgroundAction.allCases.firstIndex(of: action) ?? 0))
        case .updCheck: 500
        case .updRow(let index): MainIDBand.updRow.id(index)
        case .updInstall(let index): MainIDBand.updRow.id(index, 1)
        case .updAppQuit: 501
        case .updAppRow(let index): MainIDBand.updAppRow.id(index)
        case .updAppInstall(let index): MainIDBand.updAppRow.id(index, 1)
        case .updMakerRow(let index): MainIDBand.updMakerRow.id(index)
        case .updMakerAct(let index): MainIDBand.updMakerRow.id(index, 1)
        case .histRange(let index): 370 + Int32(index)
        case .histSpan(let index): 375 + Int32(index)
        case .crashesRefresh: 530
        case .crashRow(let index): MainIDBand.crashRow.id(index)
        case .crashShow(let index): MainIDBand.crashRow.id(index, 1)
        case .crashReport(let index): MainIDBand.crashRow.id(index, 2)
        case .reportRefresh: 380
        case .reportSave: 381
        case .reportShowFile: 382
        case .reportNotifySettings: 383
        case .reportShowEarlier: 384
        case .reportAllAlerts: 385
        case .reportIdea(let index): MainIDBand.reportIdea.id(index)
        case .jobSound(let index): 346 + Int32(index)
        case .jobMessage(let index): 355 + Int32(index)
        case .languageMenu: 390
        case .windowLook(let index): 391 + Int32(index)
        case .labelChip(let index): 395 + Int32(index)
        case .languageChoice(let index): MainIDBand.languageChoice.id(index)
        case .laptopMode(let index): 400 + Int32(index)
        case .laptopGPU(let index): 410 + Int32(index)
        case .laptopScreen(let index): 415 + Int32(index)
        case .laptopKeyboard(let index): 430 + Int32(index)
        case .lightingEffect(let index): 440 + Int32(index)
        case .lightingColour(let index): 445 + Int32(index)
        case .lightingSpeed(let index): 455 + Int32(index)
        case .lightState(let index): 460 + Int32(index)
        case .lightingColour2(let index): 470 + Int32(index)
        case .visualMode(let index): 480 + Int32(index)
        case .visualTemperature(let index): 490 + Int32(index)
        case .visualGamut(let index): 497 + Int32(index)
        case .chargeDown: 405
        case .chargeUp: 406
        case .dimmingDown: 407
        case .dimmingUp: 408
        case .text(let index): MainIDBand.text.id(index)
        case .row(let index): MainIDBand.row.id(index)
        case .quit(let index): MainIDBand.row.id(index, 1)
        case .suggestedQuit(let index): MainIDBand.suggestedQuit.id(index)
        case .pagedRow(let index): MainIDBand.pagedRow.id(index)
        case .pagedQuit(let index): MainIDBand.pagedRow.id(index, 1)
        }
    }
}

/// A drawn part: where it is (client pixels), what it is, and its words for a screen reader.
struct Drawn {
    var box: Box
    var target: MainTarget
    /// The `ScrollRegion` it scrolls with, or nil for the page's own scroll.
    var region: Int? = nil
    var name: () -> String
}

/// A part of a page that scrolls on its own (T180: Clean up disk's two columns between its header and its pinned
/// selection): where it shows, in client pixels, and how tall its content is, in points. A page lists its regions each
/// paint; the offsets outlive the paint in `regionScroll`, by id.
struct ScrollRegion {
    let id: Int
    let box: Box
    let content: Double
    /// Page Up, Page Down, Home and End scroll it: the page's main content, when the page itself does not scroll.
    var takesKeys = false
}
nonisolated(unsafe) var scrollRegions: [ScrollRegion] = []
nonisolated(unsafe) var regionScroll: [Int: Double] = [:]

/// A region's offset, kept inside what its content allows now (a list that grew shorter scrolls back).
func regionOffset(_ id: Int, content: Double, view: Double) -> Double {
    let fitted = PageScroll.clamped(regionScroll[id] ?? 0, content: content, view: view)
    regionScroll[id] = fitted
    return fitted
}

/// Scrolls the region under `point` (client pixels) by `points`; false when no region lies there, so the page scrolls.
func scrollRegion(at point: (x: Double, y: Double), by points: Double, k: Double) -> Bool {
    guard let region = scrollRegions.first(where: { point.x >= $0.box.x && point.x < $0.box.right && point.y >= $0.box.y && point.y < $0.box.bottom })
    else { return false }
    scrollRegion(region, by: points, k: k)
    return true
}

func scrollRegion(_ region: ScrollRegion, by points: Double, k: Double) {
    let now = regionScroll[region.id] ?? 0
    let next = PageScroll.clamped(now + points, content: region.content, view: region.box.h / k)
    guard next != now else { return }
    regionScroll[region.id] = next
    if let mainWindow { InvalidateRect(mainWindow, nil, false) }
}

nonisolated(unsafe) var currentPage = RailPage.overview
/// How far the page is scrolled, in points; the rail does not scroll.
nonisolated(unsafe) var scrollY = 0.0
nonisolated(unsafe) var contentHeight = 0.0
nonisolated(unsafe) var mainDrawn: [Drawn] = []
nonisolated(unsafe) var placedMainIDs: Set<Int32> = []

/// Where the page starts: the closed rail's edge. The open rail lies over the page and moves nothing (the Mac's).
let railWidth = RailMotion.closedWidth
/// The rail's hover state: opened by the pointer (WM_SETCURSOR), then watched by `railTimer` while it moves or is open.
nonisolated(unsafe) var rail = RailMotion()
let railTimer: UINT_PTR = 5
/// The last watch's clock (GetTickCount64, ms; 0 = not watching), the timer's pace now, and whether Windows'
/// "Animation effects" were on when the rail started to move (read once per hover, not per frame).
nonisolated(unsafe) var railTick: UInt64 = 0
nonisolated(unsafe) var railPace: UINT = 0
nonisolated(unsafe) var railAnimates = true
/// The watch's pace while the rail moves (about one frame) and while it stands open: the pointer can leave the window
/// straight from a rail button, and the window itself hears nothing of a move over its buttons, so it is polled.
let railMovingPace: UINT = 15, railOpenPace: UINT = 100
/// The title band: the ground runs under it, as the Mac's glass does where the window has no separate title bar; the
/// page title sits in its middle and Windows' own minimise, maximise and close buttons at its right (drawn by DWM).
let titleBand = 40.0

/// Graphite has no DWM backdrop (DWMSBT_NONE): every pixel of the window is painted opaque (`drawPageGround`), and a blur would be worked out by DWM and never seen. Glass has
/// Acrylic, which blurs what is behind the window as the Mac's glass window does.
var mainBackdrop: Int32 { windowLook == .glass ? 3 : 1 }

/// Points on a page, offset by the page's place and scroll, turned into client pixels.
struct Painter {
    let context: HDC?
    var canvas: GlassPixels
    let k: Double
    let window: HWND
    var originX = 0.0, originY = 0.0

    func box(_ x: Double, _ y: Double, _ w: Double, _ h: Double) -> Box {
        Box(x: (originX + x) * k, y: (originY + y) * k, w: w * k, h: h * k)
    }
    func f(_ size: Int32, _ weight: Int32, _ face: String = Face.text) -> HFONT? { font(size, weight, face, for: window) }
    /// Whether any of `b` shows between the title band and the window's bottom, and inside a clipped band. A part
    /// scrolled away is still laid out (its reachable button keeps its place for Tab and a screen reader) but not drawn:
    /// Free up memory drew all 40-odd rows on every 5 s repaint, and the text alone was the biggest part of the open
    /// window's cost (2026-11-22).
    func isVisible(_ b: Box) -> Bool {
        let (c0, c1) = canvas.columns
        return b.bottom > max(titleBand * k, Double(canvas.top), Double(canvas.clipTop))
            && b.y < min(Double(canvas.bottom), Double(canvas.clipBottom)) && b.right > Double(c0) && b.x < Double(c1 + 1)
    }

    /// `draw` with this painter moved down by `scrolled` points and every shape and word kept between `top` and
    /// `bottom` (page points, before the move): a part of the page that scrolls on its own (T180). Shapes stop at the
    /// band (`GlassPixels.clipTop`); themed text ignores a DC's clip region (DTT_COMPOSITED: a half-shown row's name
    /// lay over the page's buttons, seen 2026-12-21), so every row outside the band is kept before and put back after.
    func clipped<T>(top: Double, bottom: Double, scrolled: Double, _ draw: (Painter) -> T) -> T {
        var inner = self
        let band = box(0, top, 0, bottom - top)
        inner.canvas.clipTop = max(canvas.clipTop, Int32(band.y.rounded()))
        inner.canvas.clipBottom = min(canvas.clipBottom, Int32(band.bottom.rounded()))
        inner.originY -= scrolled
        // GDI may still hold text it was asked to draw: flushed, so the copy holds it and none lands after the put-back.
        GdiFlush()
        let above = canvas.rows(canvas.top, inner.canvas.clipTop)
        let below = canvas.rows(inner.canvas.clipBottom, canvas.bottom)
        defer { GdiFlush(); canvas.putBack(above); canvas.putBack(below) }
        return draw(inner)
    }
    /// A text's width in points.
    func width(_ text: String, _ size: Int32, _ weight: Int32) -> Double { textWidth(context, text, f(size, weight)) / k }

    /// The Mac's card surface (`pulseSurface`). - corner: in points.
    func card(_ b: Box, corner: Double = Graphite.corner) { canvas.surface(b, corner: corner, k: k) }

    /// A page's title, the Mac's 26 pt bold, in the 34 pt box `b`.
    func pageTitle(_ words: String, _ b: Box) {
        // Smaller, down to 14 pt, before its end is cut: a long language's title beside its buttons.
        fitted(words, b, 26, FW_BOLD, Ink.white, smallest: 14)
    }

    /// The Mac's `Eyebrow`: capitals, 10 pt semibold, tracked 1.6, dim, in `room` points: untracked when the tracking
    /// alone does not fit, wrapped when the words do not (`CaptionFit`). Returns its height in points, 14 a line.
    @discardableResult
    func eyebrow(_ text: String, x: Double, y: Double, room: Double) -> Double {
        let caps = capitals(text), chosen = f(10, FW_SEMIBOLD)
        let at = box(x, y, room, 14)
        switch eyebrowFit(caps, room: room) {
        case .tracked:
            drawTracked(context, caps, chosen, x: at.x, y: at.y, h: at.h, tracking: 1.6 * k, room: at.w, Graphite.dim)
            return 14
        case .plain:
            drawText(context, caps, chosen, at, DT_LEFT | DT_VCENTER, Graphite.dim)
            return 14
        case .wrapped:
            let height = wrappedHeight(context, caps, chosen, width: at.w) / k
            drawWrapped(context, caps, chosen, box(x, y, room, height), Graphite.dim, centred: false)
            return height
        }
    }

    /// The height `eyebrow` takes for `text` in `room` points, for a card laid out before it is drawn.
    func eyebrowHeight(_ text: String, room: Double) -> Double {
        let caps = capitals(text)
        guard eyebrowFit(caps, room: room) == .wrapped else { return 14 }
        return wrappedHeight(context, caps, f(10, FW_SEMIBOLD), width: room * k) / k
    }

    /// Whether `eyebrow` can set `text` in `room` points without a word running past it.
    func eyebrowWordsFit(_ text: String, room: Double) -> Bool {
        let caps = capitals(text)
        guard eyebrowFit(caps, room: room) == .wrapped else { return true }
        return wrappedSize(context, caps, f(10, FW_SEMIBOLD), width: room * k).w <= room * k
    }

    private func eyebrowFit(_ caps: String, room: Double) -> CaptionFit {
        let chosen = f(10, FW_SEMIBOLD)
        let plain = textWidth(context, caps, chosen)
        let tracked = trackedTextWidth(context, caps, chosen, tracking: 1.6 * k)
        return CaptionFit.choose(tracked: tracked, plain: plain, room: room * k)
    }

    /// The Mac's count tiles (`StatTile`) in a row `w` points wide from `x` (`TileRow`): value, caption and colour each, the colour on the dot before the caption; returns the row's height, which
    /// grows when a caption wraps.
    func tiles(_ tiles: [(String, String, UInt32)], x: Double, y: Double, w: Double, parts: inout [Drawn]) -> Double {
        let row = TileRow(count: tiles.count, width: w), edge = TileRow.edge
        let height = row.height(captions: tiles.map { eyebrowHeight($0.1, room: row.captionRoom) })
        for (index, tile) in tiles.enumerated() {
            let left = x + Double(index) * (row.tileWidth + TileRow.gap)
            let b = box(left, y, row.tileWidth, height), dot = box(left + edge, y + edge + (14 - TileRow.dot) / 2, TileRow.dot, TileRow.dot)
            card(b, corner: Graphite.tile)
            canvas.dot(cx: dot.x + dot.w / 2, cy: dot.y + dot.h / 2, radius: dot.w / 2, tile.2)
            eyebrow(tile.1, x: left + edge + TileRow.dot + 6, y: y + edge, room: row.captionRoom)
            // Down to 11 pt: four digits before a long unit ("1,000 megabytes" in Georgian) lost their end at 0.7 of 22 (2026-12-22).
            fitted(tile.0, box(left + edge, y + height - edge - TileRow.value, row.tileWidth - 2 * edge, TileRow.value), 24, FW_BOLD, Ink.white, smallest: 11)
            parts.append(Drawn(box: b, target: .card(index)) { labelledText(tile.1, tile.0) })
        }
        return height
    }

    /// One line at `size`, or smaller down to `smallest` (the Mac's `minimumScaleFactor(0.7)` by default) until it fits
    /// `b`; past that its end is cut (`FontFit`).
    func fitted(_ words: String, _ b: Box, _ size: Int32, _ weight: Int32, _ colour: UInt32,
                _ flags: Int32 = DT_LEFT | DT_VCENTER, smallest: Int32? = nil) {
        let chosen = FontFit.size(size, smallest: smallest ?? FontFit.smallest(of: size)) {
            textWidth(context, words, f($0, weight)) <= b.w
        }
        text(words, b, chosen, weight, colour, flags)
    }

    /// How `fittedOrWrapped` sets words as wide as `sample` in `w` points: on one line while they fit at 0.7 of `size`;
    /// else wrapped at the largest size from there down to 9 pt whose longest word fits, since GDI breaks only at
    /// spaces and "kuzungulira/mphindi" is one word to it. Returns the wrap's size, or nil for one line.
    private func wrapSize(_ sample: String, w: Double, _ size: Int32, _ weight: Int32) -> Int32? {
        let smallest = FontFit.smallest(of: size)
        guard textWidth(context, sample, f(smallest, weight)) > w * k else { return nil }
        return FontFit.size(smallest, smallest: 9) { wrappedSize(context, sample, f($0, weight), width: w * k).w <= w * k }
    }

    /// The height `fittedOrWrapped` takes for words as wide as `sample`: `h` on one line, else the wrap's.
    func fittedHeight(_ sample: String, w: Double, h: Double, _ size: Int32, _ weight: Int32) -> Double {
        guard let wrap = wrapSize(sample, w: w, size, weight) else { return h }
        return max(h, wrappedSize(context, sample, f(wrap, weight), width: w * k).h / k)
    }

    /// `fitted`, except that words too wide even at 0.7 of their size wrap instead of losing their end: a value with a
    /// long unit (Chichewa's "kuzungulira/mphindi" for rpm, T185). `sample` is the widest the value can be
    /// (`FontFit.widestDigits`), so a reading that changes never moves its card. Returns the height taken.
    @discardableResult
    func fittedOrWrapped(_ words: String, x: Double, y: Double, w: Double, h: Double, _ size: Int32, _ weight: Int32,
                         _ colour: UInt32, sample: String? = nil) -> Double {
        let height = fittedHeight(sample ?? words, w: w, h: h, size, weight)
        if let wrap = wrapSize(sample ?? words, w: w, size, weight) ?? wrapSize(words, w: w, size, weight) {
            drawWrapped(context, words, f(wrap, weight), box(x, y, w, height), colour, centred: false)
        } else {
            fitted(words, box(x, y, w, h), size, weight, colour)
        }
        return height
    }

    /// One line, its end cut with an ellipsis when it does not fit; `mayCut` as `drawText`'s.
    func text(_ words: String, _ b: Box, _ size: Int32, _ weight: Int32, _ colour: UInt32,
              _ flags: Int32 = DT_LEFT | DT_VCENTER, mayCut: Bool = false) {
        drawText(context, words, f(size, weight), b, flags | DT_END_ELLIPSIS, colour, mayCut: mayCut)
    }

    /// One line ending in a folder, cut in its middle when it does not fit so the last folder stays whole (`PathCut`;
    /// DT_PATH_ELLIPSIS does nothing in themed text). A machine's path, so `--fit-check` does not count its cut.
    func pathText(_ words: String, _ b: Box, _ size: Int32, _ weight: Int32, _ colour: UInt32) {
        let chosen = f(size, weight)
        let cut = PathCut.middle(words) { textWidth(context, $0, chosen) <= b.w }
        drawText(context, cut, chosen, b, DT_LEFT | DT_VCENTER | DT_END_ELLIPSIS, colour, mayCut: true)
    }

    /// Wrapped text from the top of `b`; returns its height in points. `shrinks`: a word longer than `w` (GDI never
    /// breaks one) takes the largest size down to 0.7 of `size` at which it fits, as Tamil's one-word "connected" did
    /// in Overview's battery card (136 pt in 128, T185).
    @discardableResult
    func wrapped(_ words: String, x: Double, y: Double, w: Double, _ size: Int32, _ weight: Int32, _ colour: UInt32,
                 shrinks: Bool = false) -> Double {
        let chosen = shrinks ? FontFit.size(size, smallest: FontFit.smallest(of: size)) {
            wrappedSize(context, words, f($0, weight), width: w * k).w <= w * k
        } : size
        let height = wrappedHeight(context, words, f(chosen, weight), width: w * k) / k
        drawWrapped(context, words, f(chosen, weight), box(x, y, w, height + 2), colour, centred: false)
        return height
    }

    /// A list's state in one dim sentence ("Reading…", "Nothing to close…"), wrapped and never cut: it shows only in one
    /// state, which the fit check meets only when the machine is in it (Tamil's nothing-to-close ran 42 pt past its room
    /// at 820 pt, T186). Returns its height, at least the one line the rows below it were laid out for.
    func state(_ words: String, x: Double, y: Double, w: Double) -> Double {
        max(20, wrapped(words, x: x, y: y, w: w, 12, FW_NORMAL, Graphite.dim))
    }

    /// `filledDestructive`: solid red with white words, for the one step a page is for (Uninstall…, owner 2026-11-29:
    /// the tinted red pill did not stand out).
    enum PillKind { case prominent, destructive, filledDestructive, plain }

    /// The Mac's `PillButton`: a capsule with its title; returns its box. `x` is its left edge, or its right edge when `fromRight`. With `draw` false only the box is worked out (a pill
    /// scrolled out of view).
    /// - atMost: for a title that is a name, of any length: the box is no wider, and the name's end is cut inside it.
    /// - isOpen: whether the list under it stands open; nil for a pill that opens none (`pillArrow` more room where it does).
    func pill(_ title: String, x: Double, y: Double, fromRight: Bool = false, kind: PillKind, height: Double = 28,
              atMost: Double = .infinity, isOpen: Bool? = nil, draw: Bool = true) -> Box {
        let whole = width(title, 12, FW_SEMIBOLD) + 28 + (isOpen == nil ? 0 : Self.pillArrow), w = min(whole, atMost)
        let b = box(fromRight ? x - w : x, y, w, height)
        guard draw else { return b }
        if kind == .filledDestructive {
            canvas.fillRounded(b, radius: b.h / 2, Graphite.dangerFill, alpha: 1)
            drawText(context, title, f(12, FW_SEMIBOLD), b, DT_CENTER | DT_VCENTER, Ink.white)
            return b
        }
        let (body, words): (UInt32, UInt32) = switch kind {
        case .prominent: (Graphite.accent, Graphite.accent)
        case .destructive, .filledDestructive: (Ink.red, Graphite.dangerWords)
        case .plain: (Ink.white, Ink.white)
        }
        canvas.fillRounded(b, radius: b.h / 2, body, alpha: kind == .plain ? 0.08 : 0.16)
        canvas.strokeRounded(b, radius: b.h / 2, body, alpha: kind == .plain ? 0.18 : 0.40, lineWidth: 1 * k)
        if let isOpen {
            let left = b.x / k - originX
            drawText(context, title, f(12, FW_SEMIBOLD), box(left, y, w - Self.pillArrow + 4, height), DT_CENTER | DT_VCENTER, words)
            drawText(context, isOpen ? "\u{E70E}" : "\u{E70D}", f(9, FW_NORMAL, Face.icons), box(left + w - Self.pillArrow - 8, y, Self.pillArrow, height), DT_CENTER | DT_VCENTER, words)
        } else if w < whole {
            drawText(context, title, f(12, FW_SEMIBOLD), box(b.x / k - originX + 14, y, w - 28, height), DT_LEFT | DT_VCENTER | DT_END_ELLIPSIS, words, mayCut: true)
        } else {
            drawText(context, title, f(12, FW_SEMIBOLD), b, DT_CENTER | DT_VCENTER, words)
        }
        return b
    }

    static let pillArrow = 14.0

    /// A line of a list that a button opened in its card, the Mac's menu: the one in force on the accent's wash.
    /// - mayCut: its words end in a name of any length.
    func choice(_ words: String, _ b: Box, on: Bool, mayCut: Bool = false) {
        if on { canvas.picked(b, corner: Graphite.control, k: k) } else { canvas.plain(b, corner: Graphite.control, k: k) }
        text(words, Box(x: b.x + 12 * k, y: b.y, w: b.w - 24 * k, h: b.h), 12, on ? FW_SEMIBOLD : FW_NORMAL, on ? Graphite.accent : Ink.white, mayCut: mayCut)
    }

    /// The Mac's `RingGauge` with its glow, as the preview draws it.
    func ring(cx: Double, cy: Double, diameter: Double, lineWidth: Double, fraction: Double?, _ colour: UInt32) {
        let x = (originX + cx) * k, y = (originY + cy) * k, radius = (diameter - lineWidth) / 2 * k
        canvas.arc(cx: x, cy: y, radius: radius, lineWidth: lineWidth * k, fraction: 1, Graphite.line, startAlpha: 1, endAlpha: 1)
        guard let fraction else { return }
        canvas.arc(cx: x, cy: y, radius: radius, lineWidth: lineWidth * 2.2 * k, fraction: min(max(fraction, 0), 1), colour,
                   startAlpha: 0.18, endAlpha: 0.18)
        canvas.arc(cx: x, cy: y, radius: radius, lineWidth: lineWidth * k, fraction: min(max(fraction, 0), 1), colour,
                   startAlpha: 0.35, endAlpha: 1)
    }

    /// The Mac's 4 pt capsule bar: the track and `fraction` of it in `colour`.
    func bar(_ b: Box, fraction: Double, _ colour: UInt32) { canvas.capsuleBar(b, fraction: max(fraction, 0.0001), colour) }
}

/// What the battery is doing in words, when it is doing more than running the machine: nil on battery power.
func batteryState(_ r: WinReadings) -> String? {
    r.charging ? t(.batteryCharging) : r.pluggedIn ? t(.batteryPluggedIn) : nil
}

/// Each read-only sentence a page draws (`.message`) gets its own reachable button, numbered in drawn order. They
/// shared one id, so each placed button replaced the one before and a screen reader heard only the page's last
/// sentence: Weekly report's title, alerts and week line were silent behind its ideas' heading (UIA, 2026-11-28), as was
/// any page drawing two at once, such as Clean up disk's intro beside its status.
func numberMessages(_ parts: [Drawn]) -> [Drawn] {
    var next = 0
    return parts.map { part in
        guard part.target == .message else { return part }
        defer { next += 1 }
        return Drawn(box: part.box, target: .text(next), region: part.region, name: part.name)
    }
}

/// The ground under the page, right of the rail and under the title band: one place for the whole paint and the
/// Laptop page's part paints, which must draw the same pixels.
func drawPageGround(_ canvas: GlassPixels, width: Double, k: Double) {
    canvas.ground(Box(x: railWidth * k, y: titleBand * k, w: (width - railWidth) * k, h: Double(canvas.bottom) + 1))
}

func paintMain(_ window: HWND) {
    let k = windowScale(window)
    var area = RECT()
    GetClientRect(window, &area)
    let width = Double(area.right) / k, height = Double(area.bottom) / k
    var drawn: [Drawn] = []
    var scrolledBack = false
    defer { if scrolledBack { InvalidateRect(window, nil, false) } }
    scrollRegions = []
    paintOnGlass(window) { context, canvas in
        drawPageGround(canvas, width: width, k: k)
        var page = Painter(context: context, canvas: canvas, k: k, window: window, originX: railWidth, originY: titleBand - scrollY)
        let pageWidth = width - railWidth
        let (used, parts) = switch currentPage {
        case .overview: drawOverview(page, width: pageWidth)
        case .freeUp: drawFreeUp(page, width: pageWidth)
        case .disk: drawDisk(page, width: pageWidth)
        case .login: drawLogin(page, width: pageWidth)
        case .health: drawHealth(page, width: pageWidth)
        case .jobs: drawJobs(page, width: pageWidth)
        case .uninstall: drawUninstall(page, width: pageWidth)
        case .background: drawBackground(page, width: pageWidth)
        case .updates: drawUpdates(page, width: pageWidth)
        case .crashes: drawCrashes(page, width: pageWidth)
        case .history: drawHistory(page, width: pageWidth)
        case .report: drawReport(page, width: pageWidth)
        case .laptop: drawLaptop(page, width: pageWidth)
        case .settings: drawSettings(page, width: pageWidth)
        }
        contentHeight = used
        // A page that grew shorter while scrolled (or a window made taller) is scrolled back; this frame was laid out
        // at the old place, so the window paints once more.
        let fitted = PageScroll.clamped(scrollY, content: used, view: height - titleBand)
        if fitted != scrollY { scrollY = fitted; scrolledBack = true }
        page.originX = 0; page.originY = 0
        // The rail is drawn over the page but comes first in the list: the Tab order is the order buttons are made.
        drawn = drawRail(page, height: height) + numberMessages(parts)
        // Content scrolled up goes under the title band, which shows the ground, a hairline and the page's title (the
        // Mac's centred window title).
        canvas.ground(page.box(0, 0, width, titleBand), side: true)
        canvas.fillRounded(page.box(0, titleBand - 1, width, 1), radius: 0, Graphite.line, alpha: 1)
        // Windows draws its minimize, maximize and close buttons under the page (the frame reaches over the whole
        // window, makeMainGlass): where they sit the band stays clear, or the opaque ground hides them (T99).
        // On glass a clear place is a patch lighter than the band: the wash goes over it, and the three marks are drawn on it. Windows' own buttons take the clicks as ever.
        if let buttons = captionButtons(window).map({ Box(x: $0.x, y: $0.y, w: $0.w, h: $0.h) }) {
            if windowLook == .graphite { canvas.clear(buttons) } else { drawCaptionMarks(page, buttons, zoomed: IsZoomed(window)) }
        }
        page.text(currentPage.title, page.box(0, 0, width, titleBand), 13, FW_SEMIBOLD, Ink.white, DT_CENTER | DT_VCENTER)
        if keyboardCues, let id = focusedReachable(in: window), let focused = drawn.first(where: { $0.target.id == id }) {
            canvas.strokeRounded(focused.box.inset(-2 * k), radius: min(Graphite.control * k, focused.box.h / 2), Graphite.accent, alpha: 0.95, lineWidth: 2 * k)
        }
    }
    mainDrawn = drawn
    // Nobody presses or listens to a page of the text check (T260).
    guard !drawsNothing else { return }
    // Each drawn part gets its reachable twin while it is in view; parts scrolled away or gone are hidden.
    let view = Box(x: railWidth * k, y: titleBand * k, w: (width - railWidth) * k, h: (height - titleBand) * k)
    let railEdge = Int32((rail.width * k).rounded())
    var placed: Set<Int32> = []
    // A row past its id band has no button (MainIDBand.none): its id would be another part's (T202).
    // The search field has Windows' own text box in its place, not a button.
    for part in drawn where part.target.id < MainIDBand.none && part.target.id != searchFieldID {
        // A part scrolled out of view keeps its button, moved off the window: Tab and a screen reader still reach
        // it, and its focus scrolls it into view (WM_COMMAND below). It never stays under the title band, where an
        // invisible button would catch a click meant for dragging the window; one cut by the bottom edge is cut too.
        // Nor under the open rail: the page's buttons were made after the rail's, so they lie above them and would
        // take a click on a rail title.
        var place = part.box.rect
        let onRail = part.box.x < view.x
        let offWindow = RECT(left: -20_000, top: place.top, right: -20_000 + place.right - place.left, bottom: place.bottom)
        // A part of a region that scrolls on its own shows only inside its band: under the page's header or pinned
        // footer it would take their clicks.
        let band = part.region.flatMap { id in scrollRegions.first { $0.id == id } }.map { (top: $0.box.y, bottom: $0.box.bottom) }
            ?? (top: view.y, bottom: view.bottom)
        if !onRail, part.box.y < band.top - 1 || part.box.y >= band.bottom || place.right <= railEdge {
            place = offWindow
        } else if !onRail {
            place.bottom = min(place.bottom, Int32(band.bottom))
            place.top = max(place.top, Int32(band.top))
            place.left = max(place.left, railEdge)
        }
        placeReachable(on: window, id: part.target.id, place: place, name: part.name)
        placed.insert(part.target.id)
    }
    let buttons = reachable[window] ?? [:]
    clickOrder[window] = drawn.compactMap { part in
        buttons[part.target.id].map { WindowOrder.Part(id: part.target.id, place: $0.place, pressable: !part.target.isOnlyRead) }
    }
    for id in placedMainIDs.subtracting(placed) { placeReachable(on: window, id: id, place: nil) { "" } }
    placedMainIDs = placed
    // Tab and a screen reader follow the buttons' order among the window's children, which is the order they were made:
    // a part that came later (Open at login's rows after its worker read, Overview's battery button) went after
    // everything drawn below it. Put back in drawn order, only when that order changed.
    // The search field is made first, or it had no place in its first order and stood after everything.
    placeSearchField(window, showing: currentPage == .uninstall)
    let order = drawn.map(\.target.id)
    if order != mainTabOrder, let buttons = reachable[window] {
        WindowOrder.arrange(order.compactMap { $0 == searchFieldID ? searchField : buttons[$0]?.button })
        mainTabOrder = order
    }
}

/// The drawn order the main window's buttons were last arranged in.
nonisolated(unsafe) var mainTabOrder: [Int32] = []

/// The open rail's width by language and scale: its longest title in the bold the shown page's has (`RailFit`, the Mac's `railOpenWidth`). Measured once for each.
nonisolated(unsafe) private var railWidths: [String: Double] = [:]

private func railOpens(_ p: Painter) -> Double {
    let key = "\(Language.current.rawValue)|\(p.k)"
    if let known = railWidths[key] { return known }
    let titles = RailPage.allCases.map(\.title) + RailLink.allCases.map(\.title)
    let width = RailFit.open(widest: titles.map { p.width($0, 13, FW_SEMIBOLD) }.max() ?? 0)
    railWidths[key] = width
    return width
}

/// The Mac's rail: the pages' icons in a fixed column, the selected one on the accent's wash, a hairline at its edge. Open (RailMotion), it lies over the page and throws a
/// soft shadow on it (the Mac's `railBackground`), and once fully open each icon has its page's title beside it.
func drawRail(_ p: Painter, height: Double) -> [Drawn] {
    if rail.isActive { rail.opensTo = railOpens(p) }
    let width = rail.width
    let open = (width - RailMotion.closedWidth) / (rail.opensTo - RailMotion.closedWidth)
    let surface = p.box(0, titleBand, width, height - titleBand)
    p.canvas.ground(surface, side: true)
    // Open it lies over the page's own words: darker, as the Mac's.
    if open > 0, windowLook == .glass { p.canvas.fillRounded(surface, radius: 0, 0x000000, alpha: 0.30 * open) }
    if open > 0 {
        for column in 0..<12 {
            let alpha = 0.30 * open * (1 - Double(column) / 12)
            p.canvas.fillRounded(p.box(width + Double(column), titleBand, 1, height - titleBand), radius: 0, 0x000000, alpha: alpha)
        }
    }
    p.canvas.fillRounded(p.box(width - 1, titleBand, 1, height - titleBand), radius: 0, Graphite.line, alpha: 1)
    // The Mac's column: the ten pages from the top; Settings, Sponsor, Updates and Report a bug from the bottom, over
    // the version line. A window too short for the Mac's 40 pt step draws the rows closer (RailMotion.rowStep).
    let links = RailLink.allCases
    let listed = RailPage.listed(laptop: laptopModel != nil)
    let step = RailMotion.rowStep(height: height - titleBand, rows: listed.count + 1 + links.count)
    let rowHeight = min(RailMotion.rowHeight, step - RailMotion.rowGap / 2)
    let versionTop = height - RailMotion.bottomInset - RailMotion.versionHeight
    var parts: [Drawn] = []
    func row(_ index: Double, fromBottom: Bool, icon: LineIcon, title: String, selected: Bool, target: MainTarget,
             name: @escaping () -> String) {
        let y = fromBottom ? versionTop - index * step - rowHeight : titleBand + RailMotion.topInset + index * step
        let b = p.box(8, y, width - 16, rowHeight)
        if selected { p.canvas.fillRounded(b, radius: Graphite.control * p.k, Graphite.accent, alpha: 0.14) }
        // The Mac's row: 12 pt in, a 24 pt icon column (an 18 pt symbol in it), 12 pt, then the title.
        let symbol = p.box(8 + 12 + 3, y + (rowHeight - 18) / 2, 18, 18)
        p.canvas.icon(icon, x: symbol.x, y: symbol.y, size: symbol.w, selected ? Graphite.accent : Graphite.dim)
        // Crashes' dot until the page is opened (the Mac's sidebar badge, T81): at the icon's upper right.
        if target == .page(.crashes), unseenCrashes > 0 {
            let dot = p.box(8 + 12 + 3 + 13, y + (rowHeight - 18) / 2 - 2, 8, 8)
            p.canvas.fillRounded(dot, radius: 4 * p.k, Ink.red, alpha: 1)
        }
        // Updates' dot while a newer Steinra is out (T204): no fault, so the accent and not the red.
        if target == .link(.updates), newerVersion != nil {
            let dot = p.box(8 + 12 + 3 + 13, y + (rowHeight - 18) / 2 - 2, 8, 8)
            p.canvas.fillRounded(dot, radius: 4 * p.k, Graphite.accent, alpha: 1)
        }
        if rail.showsTitles {
            p.text(title, p.box(RailMotion.closedWidth - 8, y, width - RailMotion.closedWidth - 12, rowHeight), 13,
                   selected ? FW_SEMIBOLD : FW_NORMAL, Ink.white)
        }
        parts.append(Drawn(box: b, target: target, name: name))
    }
    for page in listed + [.settings] {
        let index = page == .settings ? Double(links.count) : Double(listed.firstIndex(of: page) ?? 0)
        row(index, fromBottom: page == .settings, icon: page.icon, title: page.title, selected: page == currentPage,
            target: .page(page)) {
            let unseen = page == .crashes && unseenCrashes > 0 ? ", " + CrashWords.unseen(unseenCrashes) : ""
            return page.title + unseen + (page == currentPage ? ", " + t(.commonSelected) : "")
        }
    }
    for (index, link) in links.enumerated() {
        row(Double(links.count - 1 - index), fromBottom: true, icon: link.icon, title: link.title, selected: false,
            target: .link(link)) {
            link.title + (link == .updates ? newerVersion.map { ", " + newVersionTitle($0) } ?? "" : "")
        }
    }
    // The installed version: "0.1.0" under the icons while closed, "Version 0.1.0 (463)" once open (the Mac's).
    if let version = installedVersion {
        let sentence = tf(.sidebarVersion, ["version": version.full])
        let b = rail.showsTitles ? p.box(20, versionTop + 6, width - 28, 14) : p.box(0, versionTop + 6, width, 14)
        drawText(p.context, rail.showsTitles ? sentence : version.short, p.f(10, FW_NORMAL), b,
                 (rail.showsTitles ? DT_LEFT : DT_CENTER) | DT_VCENTER | DT_END_ELLIPSIS, Graphite.dim)
        parts.append(Drawn(box: b, target: .version) { sentence })
    }
    return parts
}

/// Whether he can see the main window: a minimized one is still visible to Windows (T202, G5-11).
var mainSeen: Bool { mainWindow.map { IsWindowVisible($0) && !IsIconic($0) } ?? false }

func showPage(_ page: RailPage) {
    currentPage = page
    scrollY = 0
    placesOpen = nil
    if let mainWindow {
        withWide(page.title) { _ = SetWindowTextW(mainWindow, $0) }
        InvalidateRect(mainWindow, nil, false)
        // A hidden or minimized window reads when it is shown (WM_SHOWWINDOW, WM_SIZE): a toast's or the preview's page, shown next, reads once.
        if mainSeen { readOnArrival(page) }
    }
    refreshMain()
}

/// The page is in front again - picked on the rail, or the window shown again with it - so it reads again, as the
/// Mac's page does when it appears: an entry added or switched elsewhere meanwhile shows. The one list for both ways
/// in: the window's own show had a shorter copy, and Uninstall apps, Weekly report and Crashes came back as they were
/// left, hours old (T113 part 12).
func readOnArrival(_ page: RailPage) {
    if page == .login { startLoginRead() }
    if page == .health { startHealthRead() }
    if page == .freeUp { lookAtCompression(); pagedAskedAt = nil }
    if page == .uninstall { startUninstallRead(); if goneOpen { startGoneScan() } }
    if page == .background { startBackgroundRead() }
    if page == .history { startGroupHistoryRead() }
    if page == .report { reportShowsAllAlerts = false; startReportRead() }
    // Opening the page is seeing it: the rail's dot goes once this read lands (the Mac's CrashesView).
    if page == .crashes { startCrashRead(thenSeen: true) }
    if page == .laptop { lookAtLaptop() }
    if page == .settings { readNotificationSetting() }
}

func activateMain(_ target: MainTarget) {
    guard !measuringCopy || target.isLook else { return }
    switch target {
    case .page(let page): showPage(page)
    case .link(let link): if let address = link.address { openAddress(address) }
    case .windowsSettings: if let address = currentPage.windowsSettings { openAddress(address) }
    case .optimize: showPage(.freeUp)
    case .gameMode: toggleGameMode()
    case .gameModeOff: if gameModeOn { toggleGameMode() }
    case .gameGPUFix: fixGameGPUs()
    case .whySlowAction:
        switch overviewSlowCause {
        case .stuck(let s): quitStuck(s)
        case .warning(let reason): showPage(reason.page)
        case nil: showPage(.freeUp)
        }
    case .batterySettings:
        ShellExecuteW(nil, wideForever("open"), wideForever("ms-settings:batterysaver"), nil, nil, SW_SHOWNORMAL)
    case .force: forceQuitOffered()
    case .toggleSmall:
        showSmall.toggle()
        if let mainWindow { InvalidateRect(mainWindow, nil, false) }
    case .compressionOn: turnOnCompression()
    case .compressionKeep: keepCompressionOff()
    case .quit(let index): quitDrawnRow(index)
    case .suggestedQuit(let index): quitSuggestion(index)
    case .pagedQuit(let index): quitPagedRow(index)
    case .diskScan: startDiskScan()
    case .diskClean: cleanUpSelected()
    case .diskRow(let index): toggleDiskRow(index)
    case .diskDeepScan: startDeepScan()
    case .diskShowInUse:
        diskInUseShown = true
        if let mainWindow { InvalidateRect(mainWindow, nil, false) }
    case .diskUninstallApp(let index): openUninstall(forDrawnApp: index)
    case .diskAddFolder: pickOwnFolders()
    case .diskRemoveFromList(let index): removeOwnFolder(index)
    case .diskShowFiles(let index): showDrawnDiskFiles(index)
    case .diskPane(let index): showDiskPane(index)
    case .driveMeasure: startDriveMeasure()
    case .loginRefresh: startLoginRead()
    case .loginOff(let index): turnOffDrawnLogin(index)
    case .loginOn(let index): turnOnDrawnLogin(index)
    case .loginQuit(let index): quitDrawnLogin(index)
    case .healthRefresh: startHealthRead()
    case .healthAction(let index): runHealthAction(index)
    case .jobPause(let index): pauseDrawnJob(index)
    case .jobStop(let index): stopDrawnJob(index)
    case .jobForce(let index): forceDrawnJob(index)
    case .jobAdd(let index): addDrawnJob(index)
    case .jobLeave(let index): leaveDrawnJob(index)
    case .jobOrder(let index): showPlaces(ofDrawnJob: index)
    case .gateOrder(let index): showPlaces(ofDrawnWaiting: index)
    case .jobPlace(let index): placeDrawnJob(index)
    case .orderUp(let index): moveOrderEntry(index, by: -1)
    case .orderDown(let index): moveOrderEntry(index, by: 1)
    case .orderOut(let index): takeOutOrderEntry(index)
    case .orderResumeAll: resumeAllJobs()
    case .gateCancel(let index): cancelGateJob(index)
    case .firstChoice(let index): putOfferedProjectFirst(index)
    case .firstOff: putProjectFirst(nil)
    case .conductorSwitch: toggleConductor()
    case .newVersionSwitch: toggleSelfUpdate()
    case .updateLook: lookForUpdateNow()
    case .updateInstall: installUpdateNow()
    case .updatePage: openAddress(ThisApp.releases)
    case .unProgram(let index): chooseDrawnProgram(index)
    case .unPiece(let index): togglePiece(index)
    case .unUninstall: uninstallChosenProgram()
    case .unLookNow: lookForLeftoversNow()
    case .unMove: moveTickedPieces()
    case .goneOpen: openGone()
    case .goneScan: startGoneScan()
    case .goneMove: moveTickedGone()
    case .goneRow(let index): toggleGone(index)
    case .goneShow(let index): showGoneFolder(index)
    case .bgRefresh: startBackgroundRead()
    case .bgFilter(let index): chooseBackgroundFilter(index)
    case .bgAction(let index, let action): actOnDrawnBackground(index, action)
    case .bgQuit: quitStillOpen()
    case .bgRow(let index): toggleBackgroundTick(index)
    case .bgTickAll: tickAllBackground()
    case .bgDisableTicked: disableTickedBackground()
    case .updCheck: startUpdateSearch()
    case .updInstall(let index): installDrawnUpdate(index)
    case .updAppInstall(let index): installDrawnApp(index)
    case .updAppQuit: quitAppStillOpen()
    case .updMakerAct(let index): actOnDrawnMaker(index)
    case .histRange(let index): chooseHistoryRange(index)
    case .histSpan(let index): chooseGroupSpan(index)
    case .reportRefresh: startReportRead()
    case .reportSave: saveReportFile()
    case .reportShowFile: showReportFile()
    case .reportShowEarlier: showEarlierReport()
    case .reportAllAlerts: showAllAlerts()
    case .crashesRefresh: startCrashRead(thenSeen: true)
    case .crashShow(let index): showCrashReport(index)
    case .crashReport(let index): reportCrash(index)
    case .reportNotifySettings: openAddress(WinToast.settingsAddress)
    case .reportIdea(let index): toggleDrawnIdea(index)
    case .languageMenu: toggleLanguageList()
    case .languageChoice(let index): pickLanguage(index)
    case .labelChip(let index): toggleLabelItem(LabelItem.allCases[index])
    case .jobSound(let index): pickJobSound(index)
    case .jobMessage(let index): pickJobMessage(index)
    case .windowLook(let index): pickWindowLook(index)
    case .laptopMode(let index): pickLaptopMode(LaptopMode.allCases[index])
    case .laptopGPU(let index): pickLaptopGPU(LaptopGPU.allCases[index])
    case .laptopScreen(let index): pickLaptopScreen(LaptopScreen.allCases[index])
    case .laptopKeyboard(let index): pickLaptopKeyboard(LaptopKeyboard.allCases[index])
    case .lightingEffect(let index): pickLighting { $0.effect = offeredEffects[index] }
    case .lightingColour(let index): pickLighting { $0.colour = LaptopColours.swatches[index] }
    case .lightingSpeed(let index): pickLighting { $0.speed = LaptopSpeed.allCases[index] }
    case .lightingColour2(let index): pickLighting { $0.colour2 = LaptopColours.swatches[index] }
    case .lightState(let index): pickLightPower { $0[keyPath: lightStatePath(index / 2)] = index % 2 == 0 }
    case .visualMode(let index): pickVisualMode(index)
    case .visualTemperature(let index): pickVisualTemperature(index)
    case .visualGamut(let index): pickVisualGamut(index)
    case .chargeDown: stepChargeLimit(up: false)
    case .chargeUp: stepChargeLimit(up: true)
    case .dimmingDown: stepDimming(up: false)
    case .dimmingUp: stepDimming(up: true)
    case .card, .group, .message, .text, .row, .pagedRow, .searchField, .version, .loginRow, .healthRow, .jobRow, .orderEntry, .gateRow, .updRow, .updAppRow, .updMakerRow, .crashRow: break  // read by a screen reader, nothing to press
    }
}

nonisolated(unsafe) var mainMinimized = false

/// Reads what the shown page needs: the programs (Free up memory's rows, Overview's groups) and the settling quit.
func refreshMain() {
    guard mainSeen else { return }
    // Clean up disk, Health check, Uninstall apps, Background items, Weekly report and Update drivers & apps read on
    // opening and after their own buttons only (`PageRead.nothing`); Laptop changes only on its buttons, a power change,
    // its GPU worker, and G-Helper or the GPU switched elsewhere, looked at here. History draws from the rings the strip
    // fills. My jobs reads its own walk and needs nothing of Free up memory's.
    let read = currentPage.ownRead
    switch read {
    case .laptop: lookAtLaptop()
    case .history: refreshHistory()
    // The strip's 2 s tick may have just read them (an order on, memory short): one read serves both.
    case .jobs: if jobReadAt.map({ !$0.isWithin(1.5, of: Date()) }) ?? true { readJobs() }
    case .nothing, .repaint, .programs: break
    }
    guard currentPage.walksPrograms(quitWaiting: asked != nil || forceOffer != nil) else {
        if read.repaints { InvalidateRect(mainWindow, nil, false) }
        return
    }
    // No process list from Windows (T108): the rows, the groups and a quit's answer stay as last read; an empty list
    // would say every program had quit.
    guard let programs = RunningPrograms.read() else { return }
    // What the jobs run in is not suggested (T203): read again when older than half a minute, not at every 5 s step.
    if currentPage == .freeUp, jobReadAt.map({ abs($0.timeIntervalSinceNow) > 30 }) ?? true { readJobs() }
    rows = WinFreeUp.rows(programs, windowsFolder: windowsFolder, ownName: ownName, hosts: jobHostPIDs())
        .sorted { $0.program.bytes != $1.program.bytes ? $0.program.bytes > $1.program.bytes : $0.program.name < $1.program.name }
    settleQuit(programs)
    if currentPage == .freeUp { readPaged() }
    if currentPage == .overview { overviewGroups = WinGroups.summarize(programs, windowsFolder: windowsFolder) }
    // Open at login shows no memory numbers: the walk changes only its running tags and a quit's message, so it
    // repaints only when one of those changed.
    if currentPage == .login {
        let shown = loginShownByWalk()
        if shown == lastLoginShownByWalk { return }
        lastLoginShownByWalk = shown
    }
    InvalidateRect(mainWindow, nil, false)
}

/// How often the open window reads the processes and repaints: the Mac's History step (`Monitor.historyStep`, 5 s), on
/// its own timer that runs only while the window is shown. At the strip's 2 s the open page cost 1.35 % of a core
/// against the 1 % budget (measured 2026-11-22; the walk opens every process), as the Mac's big pages did before T56.
let runningTimer: UINT_PTR = 3
let runningPaceMilliseconds: UINT = 5000
/// While a quit's answer is out, the window reads every second, so "quit" shows as soon as it is true.
let quitTimer: UINT_PTR = 4
let quitPaceMilliseconds: UINT = 1000

/// Reads the pointer against the rail and moves the rail one step: on the rail and over this window (not over another
/// window lying on it), it opens; anywhere else it closes. The watch runs fast while the rail moves, slowly while it
/// stands open, and stops once it is closed, so a closed rail costs nothing.
func watchRail(_ window: HWND) {
    var point = POINT()
    GetCursorPos(&point)
    let overThisWindow = WindowFromPoint(point).map { GetAncestor($0, UINT(GA_ROOT)) == window } ?? false
    ScreenToClient(window, &point)
    let k = windowScale(window)
    let starting = !rail.isActive
    rail.pointer(inside: overThisWindow && rail.contains(x: Double(point.x) / k, y: Double(point.y) / k, titleBand: titleBand))
    let now = GetTickCount64()
    if starting {
        guard rail.wantsOpen else { return }
        var animates: Int32 = 1
        SystemParametersInfoW(UINT(SPI_GETCLIENTAREAANIMATION), 0, &animates, 0)
        railAnimates = animates != 0
        railTick = now
    }
    let elapsed = Double(now - railTick) / 1000
    railTick = now
    if rail.step(elapsed: elapsed, animate: railAnimates) { InvalidateRect(window, nil, false) }
    let pace: UINT = !rail.isActive ? 0 : rail.progress == (rail.wantsOpen ? 1 : 0) ? railOpenPace : railMovingPace
    guard pace != railPace else { return }
    railPace = pace
    if pace == 0 { KillTimer(window, railTimer) } else { SetTimer(window, railTimer, pace, nil) }
}

/// The window was hidden: the rail is closed for its next show, and nothing is watched.
func resetRail(_ window: HWND) {
    KillTimer(window, railTimer)
    rail = RailMotion()
    railPace = 0
}

func scroll(by points: Double) {
    guard let mainWindow else { return }
    var area = RECT()
    GetClientRect(mainWindow, &area)
    let view = Double(area.bottom) / windowScale(mainWindow) - titleBand
    let next = PageScroll.clamped(scrollY + points, content: contentHeight, view: view)
    guard next != scrollY else { return }
    scrollY = next
    InvalidateRect(mainWindow, nil, false)
}

/// The window's frame: dark mode, the frame over the whole client area (so the title band is the page's own) and the
/// look's backdrop (`mainBackdrop`).
func makeMainGlass(_ window: HWND) {
    var margins = MARGINS(cxLeftWidth: -1, cxRightWidth: -1, cyTopHeight: -1, cyBottomHeight: -1)
    DwmExtendFrameIntoClientArea(window, &margins)
    var dark: Int32 = 1
    DwmSetWindowAttribute(window, 20, &dark, 4)       // DWMWA_USE_IMMERSIVE_DARK_MODE
    var backdrop = mainBackdrop
    DwmSetWindowAttribute(window, 38, &backdrop, 4)   // DWMWA_SYSTEMBACKDROP_TYPE
    // DWM paints the caption's place, which shows only behind its buttons (the band is clear there, paintMain), in the
    // accent colour when "accent colour on title bars" is on; the band's own colour keeps it one (T99).
    // DWMWA_CAPTION_COLOR takes a COLORREF (0x00BBGGRR), or DWMWA_COLOR_NONE: the glass goes on behind them.
    var band = windowLook == .glass ? 0xFFFF_FFFE : (Graphite.side & 0xFF) << 16 | (Graphite.side & 0xFF00) | (Graphite.side >> 16) & 0xFF
    DwmSetWindowAttribute(window, 35, &band, 4)
}

/// Minimize, maximize or restore, and close, where Windows draws them under the wash: 45 points from one to the next, the close in the last third of `b` (measured 2026-12-26).
private func drawCaptionMarks(_ p: Painter, _ b: Box, zoomed: Bool) {
    for (index, mark) in ["\u{E921}", zoomed ? "\u{E923}" : "\u{E922}", "\u{E8BB}"].enumerated() {
        drawText(p.context, mark, p.f(10, FW_NORMAL, Face.icons), Box(x: b.right - b.w / 3 - 45 * p.k * Double(2 - index), y: b.y, w: b.w / 3, h: b.h), DT_CENTER | DT_VCENTER, Ink.white)
    }
}

/// Where Windows draws the caption buttons; nil when DWM does not say.
func captionButtons(_ window: HWND) -> CaptionButtons? {
    var bounds = RECT(), frame = RECT(), area = RECT(), origin = POINT()
    guard DwmGetWindowAttribute(window, 5, &bounds, DWORD(MemoryLayout<RECT>.size)) >= 0 else { return nil }  // DWMWA_CAPTION_BUTTON_BOUNDS
    GetWindowRect(window, &frame)
    GetClientRect(window, &area)
    ClientToScreen(window, &origin)
    return CaptionButtons(left: bounds.left, top: bounds.top, right: bounds.right, bottom: bounds.bottom, side: Double(frame.right - frame.left - area.right) / 2,
                          clientTop: Double(origin.y - frame.top), isMaximized: IsZoomed(window), isMirrored: GetWindowLongPtrW(window, GWL_EXSTYLE) & LONG_PTR(WS_EX_LAYOUTRTL) != 0,
                          scale: windowScale(window))
}

extension CaptionButtons.Button {
    /// What a maximized window's button does.
    var command: Int32 {
        switch self {
        case .minimize: SC_MINIMIZE
        case .maximize: SC_RESTORE
        case .close: SC_CLOSE
        }
    }
    var hit: LRESULT {
        switch self {
        case .minimize: LRESULT(HTMINBUTTON)
        case .maximize: LRESULT(HTMAXBUTTON)
        case .close: LRESULT(HTCLOSE)
        }
    }
}

/// The maximized window's button the mouse went down on: only a release on the same one does it.
nonisolated(unsafe) var pressedCaptionButton: CaptionButtons.Button?

/// The resize edge kept at the top of the client area once the title bar is gone, in points.
let topResizeEdge = 6.0

let mainProcedure: WNDPROC = { window, message, wParam, lParam in
    guard let window else { return 0 }
    // DWM draws and answers the caption buttons over the glass (hover, press).
    var answer: LRESULT = 0
    if DwmDefWindowProc(window, message, wParam, lParam, &answer) { return answer }
    switch message {
    case UINT(WM_CREATE):
        makeMainGlass(window)
        withWide(currentPage.title) { _ = SetWindowTextW(window, $0) }
        // Recompute the frame now, so WM_NCCALCSIZE below takes the title bar away from the first show on.
        SetWindowPos(window, nil, 0, 0, 0, 0, UINT(SWP_FRAMECHANGED | SWP_NOMOVE | SWP_NOSIZE | SWP_NOZORDER | SWP_NOACTIVATE))
        return 0
    case UINT(WM_NCCALCSIZE) where wParam != 0:
        // Windows' title bar goes: the client area runs to the window's top edge (the side and bottom edges stay
        // Windows' own). Maximised, the window reaches past the screen by its frame, so the top keeps that much.
        guard let sizes = UnsafeMutablePointer<NCCALCSIZE_PARAMS>(bitPattern: Int(lParam)) else { return 0 }
        let top = sizes.pointee.rgrc.0.top
        _ = DefWindowProcW(window, message, wParam, lParam)
        let dpi = GetDpiForWindow(window)
        let frame = GetSystemMetricsForDpi(SM_CYFRAME, dpi) + GetSystemMetricsForDpi(SM_CXPADDEDBORDER, dpi)
        sizes.pointee.rgrc.0.top = IsZoomed(window) ? top + frame : top
        return 0
    case UINT(WM_NCHITTEST):
        let hit = DefWindowProcW(window, message, wParam, lParam)
        guard hit == LRESULT(HTCLIENT) else { return hit }
        var point = POINT(x: Int32(Int16(truncatingIfNeeded: lParam & 0xFFFF)),
                          y: Int32(Int16(truncatingIfNeeded: (lParam >> 16) & 0xFFFF)))
        ScreenToClient(window, &point)
        // Maximized, DwmDefWindowProc above knows none of the three buttons, and they would be the band (T325).
        if IsZoomed(window), let button = captionButtons(window)?.button(x: Double(point.x), y: Double(point.y)) { return button.hit }
        let k = windowScale(window)
        if !IsZoomed(window), Double(point.y) < topResizeEdge * k { return LRESULT(HTTOP) }
        if Double(point.y) < titleBand * k { return LRESULT(HTCAPTION) }
        return hit
    case UINT(WM_NCLBUTTONDOWN) where IsZoomed(window), UINT(WM_NCLBUTTONDBLCLK) where IsZoomed(window):
        // Not Windows' own way for a button pressed: it draws the three marks of a classic title bar over the page.
        pressedCaptionButton = CaptionButtons.Button.allCases.first { $0.hit == LRESULT(wParam) }
        return pressedCaptionButton != nil ? 0 : DefWindowProcW(window, message, wParam, lParam)
    case UINT(WM_NCLBUTTONUP):
        let pressed = pressedCaptionButton
        pressedCaptionButton = nil
        guard let pressed, pressed.hit == LRESULT(wParam) else { return DefWindowProcW(window, message, wParam, lParam) }
        PostMessageW(window, UINT(WM_SYSCOMMAND), WPARAM(pressed.command), lParam)
        return 0
    case UINT(WM_SHOWWINDOW):
        // Shown: read at once (after the show completes), then every 5 s, and each second while a quit settles; hidden:
        // nothing is read and no timer runs (a settling quit's timer woke the machine each second for nothing).
        if wParam != 0 {
            PostMessageW(window, UINT(WM_TIMER), WPARAM(runningTimer), 0)
            SetTimer(window, runningTimer, runningPaceMilliseconds, nil)
            if asked != nil { SetTimer(window, quitTimer, quitPaceMilliseconds, nil) }
            readOnArrival(currentPage)
        } else {
            KillTimer(window, runningTimer)
            KillTimer(window, quitTimer)
            resetRail(window)
        }
        return 0
    case UINT(WM_SETCURSOR):
        // Sent on every pointer move over the window and over its reachable buttons (a child's own handling hands it
        // to its parent first), so the closed rail hears the pointer arrive; the cursor itself stays Windows' choice.
        if !rail.isActive { watchRail(window) }
        return DefWindowProcW(window, message, wParam, lParam)
    case UINT(WM_ACTIVATE):
        // Back in front, perhaps from Windows Settings where the user just switched Steinra's notifications.
        if wParam & 0xFFFF != WPARAM(WA_INACTIVE), asksForNotifications(currentPage) { readNotificationSetting() }
        return DefWindowProcW(window, message, wParam, lParam)
    case UINT(WM_TIMER):
        if wParam == railTimer { watchRail(window) } else { refreshMain() }
        return 0
    case diskWorkMessage:
        takeDiskNews()
        return 0
    case driveWorkMessage:
        takeDriveNews()
        return 0
    case loginWorkMessage:
        takeLoginNews()
        return 0
    case healthWorkMessage:
        takeHealthNews()
        return 0
    case compressionWorkMessage:
        takeCompressionNews()
        return 0
    case uninstallWorkMessage:
        takeUninstallNews()
        return 0
    case goneWorkMessage:
        takeGoneNews()
        return 0
    case backgroundWorkMessage:
        takeBackgroundNews()
        return 0
    case updatesWorkMessage:
        takeUpdatesNews()
        return 0
    case historyWorkMessage:
        takeGroupHistory()
        return 0
    case crashWorkMessage:
        takeSystemCrash()
        takeCrashNews()
        return 0
    case reportWorkMessage:
        takeReportNews(reread: wParam == 1)
        return 0
    case UINT(WM_ERASEBKGND):
        return 1
    case UINT(WM_PAINT):
        paintMain(window)
        return 0
    case UINT(WM_COMMAND):
        let id = Int32(wParam & 0xFFFF), code = UINT((wParam >> 16) & 0xFFFF)
        if id == searchFieldID {
            if code == editChanged { searchFieldChanged() }
            return 0
        }
        switch code {
        case buttonClicked:
            if let part = mainDrawn.first(where: { $0.target.id == id }) { activateMain(part.target) }
        case buttonGotFocus, buttonLostFocus:
            // The focus ring moves; a part focused by Tab below the fold scrolls into view.
            if code == buttonGotFocus, let part = mainDrawn.first(where: { $0.target.id == id }) {
                var area = RECT()
                GetClientRect(window, &area)
                let k = windowScale(window)
                if let id = part.region, let region = scrollRegions.first(where: { $0.id == id }) {
                    // A part of a region that scrolls on its own comes into view inside its band.
                    if part.box.bottom > region.box.bottom { scrollRegion(region, by: (part.box.bottom - region.box.bottom) / k + 8, k: k) }
                    if part.box.y < region.box.y { scrollRegion(region, by: (part.box.y - region.box.y) / k - 8, k: k) }
                } else {
                    if part.box.bottom > Double(area.bottom) { scroll(by: (part.box.bottom - Double(area.bottom)) / k + 24) }
                    if part.box.y < titleBand * k { scroll(by: part.box.y / k - titleBand - 24) }
                }
            }
            InvalidateRect(window, nil, false)
        default:
            break
        }
        return 0
    case UINT(WM_CTLCOLOREDIT) where lParam == LPARAM(Int(bitPattern: UnsafeRawPointer(searchField))):
        return searchFieldColours(HDC(bitPattern: UInt(wParam)))  // a GDI handle is sign-extended: Int(wParam) traps
    case UINT(WM_DRAWITEM):
        return 1  // the reachable buttons draw nothing: the page's drawing is their look
    case UINT(WM_MOUSEWHEEL):
        let delta = Double(Int16(truncatingIfNeeded: (wParam >> 16) & 0xFFFF))
        // The wheel's point comes in screen pixels; a region under it scrolls instead of the page.
        var point = POINT(x: Int32(Int16(truncatingIfNeeded: lParam & 0xFFFF)), y: Int32(Int16(truncatingIfNeeded: (lParam >> 16) & 0xFFFF)))
        ScreenToClient(window, &point)
        if !scrollRegion(at: (Double(point.x), Double(point.y)), by: -delta / 120 * 60, k: windowScale(window)) {
            scroll(by: -delta / 120 * 60)
        }
        return 0
    case UINT(WM_KEYDOWN):
        // A page whose content scrolls in a region (Clean up disk's rows) scrolls it by the keys; others scroll whole.
        if let region = scrollRegions.first(where: { $0.takesKeys }) {
            let k = windowScale(window)
            switch Int32(wParam) {
            case VK_NEXT: scrollRegion(region, by: 400, k: k)
            case VK_PRIOR: scrollRegion(region, by: -400, k: k)
            case VK_HOME: scrollRegion(region, by: -(regionScroll[region.id] ?? 0), k: k)
            case VK_END: scrollRegion(region, by: region.content, k: k)
            default: break
            }
            return 0
        }
        switch Int32(wParam) {
        case VK_NEXT: scroll(by: 400)
        case VK_PRIOR: scroll(by: -400)
        case VK_HOME: scroll(by: -scrollY)
        case VK_END: scroll(by: contentHeight)
        default: break
        }
        return 0
    case UINT(WM_SIZE):
        // Minimized, the window still counts as visible and gets no WM_SHOWWINDOW: its 5 s walk of every process ran on
        // for hours behind the taskbar (T202, G5-11). It stops as when hidden, and reads at once when it is back.
        if wParam == WPARAM(SIZE_MINIMIZED) {
            mainMinimized = true
            KillTimer(window, runningTimer)
            KillTimer(window, quitTimer)
            resetRail(window)
            return 0
        }
        if mainMinimized {
            mainMinimized = false
            PostMessageW(window, UINT(WM_TIMER), WPARAM(runningTimer), 0)
            SetTimer(window, runningTimer, runningPaceMilliseconds, nil)
            if asked != nil { SetTimer(window, quitTimer, quitPaceMilliseconds, nil) }
            readOnArrival(currentPage)
        }
        scroll(by: 0)
        InvalidateRect(window, nil, false)
        return 0
    case UINT(WM_GETMINMAXINFO):
        // The Mac window's smallest size (820 x 580 points).
        if let info = UnsafeMutablePointer<MINMAXINFO>(bitPattern: Int(lParam)) {
            info.pointee.ptMinTrackSize = POINT(x: scaled(820, for: window), y: scaled(580, for: window))
        }
        return 0
    case UINT(WM_DPICHANGED):
        // Windows proposes the new size at the new DPI; take it, and the next paint draws at that scale.
        if let suggested = UnsafePointer<RECT>(bitPattern: Int(lParam)) {
            let r = suggested.pointee
            SetWindowPos(window, nil, r.left, r.top, r.right - r.left, r.bottom - r.top, UINT(SWP_NOZORDER | SWP_NOACTIVATE))
        }
        setSteinraIcons(window, dpi: UINT((UInt(wParam) >> 16) & 0xFFFF))  // the new DPI is wParam's high word
        InvalidateRect(window, nil, false)
        return 0
    case UINT(WM_CLOSE):
        // Closing the main window keeps the strip, as closing the Mac's window keeps the menu bar item.
        ShowWindow(window, SW_HIDE)
        return 0
    default:
        return DefWindowProcW(window, message, wParam, lParam)
    }
}
