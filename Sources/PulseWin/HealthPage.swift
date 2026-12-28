// Health check, the Mac's page (T33) on Windows (T51), drawn in the Mac's look: seven read-only rows, each with its state,
// what Windows reports, and a button to the place it is fixed - a Steinra page or Windows Settings. Nothing on it
// changes anything, asks for admin rights or goes to the network. Each row is read on its own worker thread when the
// page opens and on Refresh, and lands when it arrives (Windows Update's local search takes about 2 s); a Refresh
// while an older read runs wins, the older answers are dropped by their generation. No timer: closed, it costs nothing.
import Foundation
import PulseCore
import PulseText
import PulseWinProbes
import WinSDK

enum HealthRow: Int, CaseIterable, Sendable { case space, compression, smart, battery, backup, updates, login }

/// What the page has read. A row not in `read` is still loading; a read row with a nil fact could not be read.
struct HealthFacts {
    var read: Set<HealthRow> = []
    var space: (free: UInt64, total: UInt64)?
    var compression: WinCompression?
    var disk: WinHealth.Disk?
    var battery: HealthReadings.Battery?
    var backup: WinHealth.Backup?
    var updates: WinHealth.Updates?
    var login: (on: Int, off: Int)?
}

/// One row's answer, carried from its worker to the window's thread.
enum HealthAnswer: @unchecked Sendable {
    case space((free: UInt64, total: UInt64)?), compression(WinCompression?), disk(WinHealth.Disk?), battery(HealthReadings.Battery?)
    case backup(WinHealth.Backup?), updates(WinHealth.Updates?), login((on: Int, off: Int)?)

    var row: HealthRow {
        switch self {
        case .space: .space
        case .compression: .compression
        case .disk: .smart
        case .battery: .battery
        case .backup: .backup
        case .updates: .updates
        case .login: .login
        }
    }
}

/// Touched only on the window's thread.
nonisolated(unsafe) var healthFacts = HealthFacts()
nonisolated(unsafe) var healthGeneration = 0
/// The rows as drawn, so a press acts on the row it was drawn on: the battery row goes once a PC is known to have none,
/// and a press before the next paint opened its neighbour's page (T202, G5-3).
nonisolated(unsafe) var drawnHealthRows: [HealthRow] = []

let healthWorkMessage = UINT(WM_APP) + 12

final class HealthInbox: @unchecked Sendable {
    private let lock = NSLock()
    private var answers: [(generation: Int, answer: HealthAnswer)] = []
    func put(_ generation: Int, _ answer: HealthAnswer) { lock.lock(); answers.append((generation, answer)); lock.unlock() }
    func take() -> [(generation: Int, answer: HealthAnswer)] {
        lock.lock(); defer { lock.unlock() }
        let out = answers
        answers = []
        return out
    }
}
let healthInbox = HealthInbox()

func startHealthRead() {
    guard let mainWindow else { return }
    healthGeneration += 1
    healthFacts = HealthFacts()
    InvalidateRect(mainWindow, nil, false)
    let generation = healthGeneration, window = UInt(bitPattern: mainWindow)
    let reads: [@Sendable () -> HealthAnswer] = [
        { .space(HealthReadings.space()) }, { .compression(readCompression()) }, { .disk(HealthReadings.disk()) }, { .battery(HealthReadings.battery()) },
        { .backup(HealthReadings.backup()) }, { .updates(HealthReadings.updates()) }, { .login(HealthReadings.login()) },
    ]
    for read in reads {
        Thread {
            healthInbox.put(generation, read())
            PostMessageW(HWND(bitPattern: window), healthWorkMessage, 0, 0)
        }.start()
    }
}

func takeHealthNews() {
    for (generation, answer) in healthInbox.take() where generation == healthGeneration {
        switch answer {
        case .space(let v): healthFacts.space = v
        case .compression(let v): healthFacts.compression = v
        case .disk(let v): healthFacts.disk = v
        case .battery(let v): healthFacts.battery = v
        case .backup(let v): healthFacts.backup = v
        case .updates(let v): healthFacts.updates = v
        case .login(let v): healthFacts.login = v
        }
        healthFacts.read.insert(answer.row)
    }
    if let mainWindow, currentPage == .health { InvalidateRect(mainWindow, nil, false) }
}

/// The battery row is left out on a PC without a battery, once that is known (the Mac's).
var visibleHealthRows: [HealthRow] {
    HealthRow.allCases.filter { $0 != .battery || healthFacts.battery != .absent }
}

func healthStatus(_ row: HealthRow) -> HealthCheck.Status {
    let f = healthFacts
    switch row {
    case .space: return f.space.map { HealthCheck.space(free: $0.free, total: $0.total) } ?? .unknown
    case .compression: return WinCompression.status(f.compression, word: compressionWord)
    case .smart: return HealthCheck.status(f.disk?.smart)
    case .battery:
        if case .read(let percent, _) = f.battery { return WinHealth.batteryStatus(percent: percent) }
        return .unknown
    case .backup: return WinHealth.status(f.backup)
    case .updates: return WinHealth.status(f.updates)
    case .login: return .info
    }
}

func healthTitle(_ row: HealthRow) -> String {
    switch row {
    case .space: t(.healthSpaceTitle)
    case .compression: t(.compressionTitle)
    case .smart: t(.healthSmartTitle)
    case .battery: t(.cardBattery)
    case .backup: t(.healthBackupTitle)
    case .updates: t(.healthUpdateTitleWindows)
    case .login: t(.sectionLogin)
    }
}

func healthDetail(_ row: HealthRow) -> String {
    let f = healthFacts
    switch row {
    case .space: return f.space.map { HealthWords.space(free: $0.free, total: $0.total) } ?? t(.healthNotRead)
    case .compression: return WinHealthWords.compression(f.compression)
    case .smart: return WinHealthWords.disk(f.disk)
    case .battery:
        if case .read(let percent, let cycles) = f.battery { return WinHealthWords.battery(percent: percent, cycles: cycles) }
        return t(.healthNotRead)
    case .backup: return WinHealthWords.backup(f.backup)
    case .updates: return WinHealthWords.updates(f.updates)
    case .login: return WinHealthWords.login(on: f.login?.on, off: f.login?.off)
    }
}

/// Each row's button: a Steinra page, or the Windows Settings page that fixes it.
func healthButton(_ row: HealthRow) -> String {
    switch row {
    case .space: t(.sectionDisk)
    case .compression: t(.sectionOptimize)
    case .login: t(.healthReview)
    case .smart, .battery, .backup, .updates: t(.commonOpenSettings)
    }
}

func runHealthAction(_ index: Int) {
    guard index < drawnHealthRows.count else { return }
    switch drawnHealthRows[index] {
    case .space: showPage(.disk)
    case .compression:
        showPage(.freeUp)
        compressionAsked = true
    case .login: showPage(.login)
    case .smart: openAddress("ms-settings:disksandvolumes")
    case .battery: openAddress("ms-settings:batterysaver")
    case .backup: openAddress("ms-settings:backup")
    case .updates: openAddress("ms-settings:windowsupdate")
    }
}

// MARK: - The page

/// The Mac's state symbols in Segoe Fluent Icons: a filled check, a warning, a question mark, an i.
func healthGlyph(_ s: HealthCheck.Status) -> (String, UInt32) {
    switch s {
    case .good: ("\u{EC61}", Ink.green)
    case .attention: ("\u{E7BA}", Ink.amber)
    case .unknown: ("\u{E9CE}", Graphite.dim)
    case .info: ("\u{E946}", Graphite.accent)
    }
}

func drawHealth(_ p: Painter, width: Double) -> (Double, [Drawn]) {
    var parts: [Drawn] = []
    let pad = 24.0, inner = width - 2 * pad
    var y = pad
    let rows = visibleHealthRows
    drawnHealthRows = rows
    let refreshTitle = t(.commonRefresh)
    let refresh = p.pill(refreshTitle, x: pad + inner, y: y + 3, fromRight: true, kind: .plain)
    parts.append(Drawn(box: refresh, target: .healthRefresh) { refreshTitle })
    p.pageTitle(RailPage.health.title, p.box(pad, y, refresh.x / p.k - p.originX - pad - 12, 34))
    y += 38
    y += p.wrapped(t(.healthSubtitleWindows), x: pad, y: y, w: inner, 12, FW_NORMAL, Graphite.dim) + 18

    // The summary waits for every row that could need attention; Open at login is information only.
    let statuses = rows.filter { healthFacts.read.contains($0) }.map(healthStatus)
    let waiting = rows.filter { !healthFacts.read.contains($0) && $0 != .login }.count
    let summary: (String, UInt32, String)? = switch HealthCheck.summary(statuses, waiting: waiting) {
    case .reading: nil
    case .clear(let allKnown): (allKnown ? "\u{EC61}" : "\u{E9CE}", allKnown ? Ink.green : Graphite.dim, HealthWords.summary(attention: 0))
    case .attention(let n): ("\u{E7BA}", Ink.amber, HealthWords.summary(attention: n))
    }
    if let (glyph, colour, text) = summary {
        drawText(p.context, glyph, p.f(14, FW_NORMAL, Face.icons), p.box(pad, y, 20, 22), DT_CENTER | DT_VCENTER, colour)
        p.text(text, p.box(pad + 28, y, inner - 28, 22), 13, FW_SEMIBOLD, Ink.white)
        parts.append(Drawn(box: p.box(pad, y, inner, 22), target: .message) { text })
        y += 22 + 14
    }

    for (index, row) in rows.enumerated() {
        let loaded = healthFacts.read.contains(row)
        let state = healthStatus(row)
        let title = healthTitle(row), button = healthButton(row)
        let detail = loaded ? healthDetail(row) : "\u{2014}"
        let buttonW = p.width(button, 12, FW_SEMIBOLD) + 28
        let textX = pad + 14 + 22 + 12, textW = inner - (textX - pad) - 14 - buttonW - 16
        let detailH = wrappedHeight(p.context, detail, p.f(12, FW_NORMAL), width: textW * p.k) / p.k
        let h = max(60, 12 + 20 + 3 + detailH + 14)
        let shows = p.isVisible(p.box(pad, y, inner, h))
        // The card first: it is opaque and would hide a button drawn before it.
        if shows { p.card(p.box(pad, y, inner, h), corner: Graphite.row) }
        let action = p.pill(button, x: pad + inner - 14, y: y + 12, fromRight: true,
                            kind: state == .attention && loaded ? .prominent : .plain, draw: shows)
        if shows {
            let icon = p.box(pad + 14, y + 12, 22, 22)
            if loaded {
                let (glyph, colour) = healthGlyph(state)
                drawText(p.context, glyph, p.f(16, FW_NORMAL, Face.icons), icon, DT_CENTER | DT_VCENTER, colour)
            } else {
                // Still reading: the Mac's small spinner, as a still ring.
                p.canvas.strokeRounded(icon.inset(4 * p.k), radius: 7 * p.k, Graphite.dim, alpha: 0.6, lineWidth: 2 * p.k)
            }
            p.text(title, p.box(textX, y + 12, textW, 20), 13, FW_SEMIBOLD, Ink.white)
            drawWrapped(p.context, detail, p.f(12, FW_NORMAL), p.box(textX, y + 35, textW, detailH + 2), Graphite.dim, centred: false)
        }
        let said = [title, loaded ? HealthWords.status(state) : nil, detail.replacingOccurrences(of: "\n", with: " ")]
            .compactMap { $0 }.joined(separator: ", ")
        parts.append(Drawn(box: p.box(pad, y, textX + textW - pad, h), target: .healthRow(index)) { said })
        parts.append(Drawn(box: action, target: .healthAction(index)) { button + ", " + title })
        y += h + 8
    }
    return (y - 8 + pad, parts)
}
