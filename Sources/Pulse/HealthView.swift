import AppKit
import SwiftUI
import PulseCore
import PulseProbes
import PulseText

/// The panes of System Settings Steinra sends the owner to — one list, so the Overview's battery card and the health
/// check open the same place. Each id is the pane's own bundle identifier (read 2026-11-18 from its .appex).
enum SettingsPane: String {
    case battery = "com.apple.Battery-Settings.extension"
    case timeMachine = "com.apple.Time-Machine-Settings.extension"
    case softwareUpdate = "com.apple.Software-Update-Settings.extension"

    @MainActor func open() {
        if let url = URL(string: "x-apple.systempreferences:" + rawValue) { NSWorkspace.shared.open(url) }
    }
}

/// Mac health check (T33, owner 2026-11-17, "Mac health check"): read-only rows, each with a button to where it is
/// fixed; T79 (owner 2026-11-27) added macOS support, the App Store and Homebrew. Read when the page opens and on Refresh — no timer, so it costs nothing while closed.
struct HealthView: View {
    enum Row: CaseIterable { case space, smart, battery, backup, updates, support, appStore, homebrew, login }

    /// What the page has read. A row not in `read` is still loading; a read row with a nil fact could not be read.
    struct Facts {
        var read: Set<Row> = []
        var disk: SystemProbe.Disk?
        var smart: HealthCheck.Smart?
        var battery: BatterySnapshot?
        var hasNoBattery = false
        var batteryNeedsService: Bool?
        var backup: HealthCheck.Backup?
        var updates: HealthCheck.Updates?
        var appStore: UpdateChannels.AppStore?
        var homebrew: UpdateChannels.Homebrew?
        var loginApps: Int?
        var loginHelpers: Int?
    }

    @State private var facts = Facts()
    @State private var generation = 0
    @Environment(\.pulseTheme) private var theme

    var body: some View {
        let now = Date()
        let rows = visibleRows
        let statuses = rows.filter { facts.read.contains($0) }.map { status($0, now: now) }
        PageScroll {
            VStack(alignment: .leading, spacing: 14) {
                PageHeader(title: PulseSection.health.title, subtitle: t(.healthSubtitle)) {
                    if facts.read.count < rows.count { ProgressView().controlSize(.small) }
                    PillButton(title: t(.commonRefresh)) { refresh() }
                }
                let waiting = rows.filter { !facts.read.contains($0) && $0 != .login }.count
                switch HealthCheck.summary(statuses, waiting: waiting) {
                case .reading: EmptyView()
                case .clear(let allKnown):
                    summaryLine(symbol: allKnown ? "checkmark.seal.fill" : "questionmark.circle",
                                color: allKnown ? Neon.green : theme.dim, text: HealthWords.summary(attention: 0))
                case .attention(let n):
                    summaryLine(symbol: "exclamationmark.triangle.fill", color: Neon.amber, text: HealthWords.summary(attention: n))
                }
                ForEach(rows, id: \.self) { row($0, now: now) }
            }
            .padding(24)
        }
        .onAppear { if facts.read.isEmpty { refresh() } }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in readWaiting() }
    }

    private func summaryLine(symbol: String, color: Color, text: String) -> some View {
        HStack(spacing: 8) {
            Image(systemName: symbol).foregroundStyle(color)
            Text(text).font(.system(size: 13, weight: .semibold)).foregroundStyle(theme.text)
        }
        .accessibilityElement(children: .combine)
    }

    /// The battery row is left out on a Mac without a battery, the Homebrew row on a Mac without Homebrew, once known.
    private var visibleRows: [Row] {
        Row.allCases.filter {
            switch $0 {
            case .battery: !facts.hasNoBattery
            case .homebrew: facts.homebrew != .notInstalled
            default: true
            }
        }
    }

    /// Read with the update row: macOS's own check says which newer majors this Mac is offered.
    private var support: UpdateChannels.Support {
        UpdateChannels.support(running: ProcessInfo.processInfo.operatingSystemVersion.majorVersion,
                               offered: facts.updates?.upgradeMajors ?? [])
    }

    private func status(_ row: Row, now: Date) -> HealthCheck.Status {
        switch row {
        case .space: facts.disk.map { HealthCheck.space(free: $0.free, total: $0.total) } ?? .unknown
        case .smart: HealthCheck.status(facts.smart)
        case .battery: HealthCheck.batteryStatus(needsService: facts.batteryNeedsService)
        case .backup: HealthCheck.status(facts.backup, now: now)
        case .updates: HealthCheck.status(facts.updates)
        case .support: UpdateChannels.status(support)
        case .appStore: UpdateChannels.status(facts.appStore)
        case .homebrew: UpdateChannels.status(facts.homebrew)
        case .login: .info
        }
    }

    private func title(_ row: Row) -> String {
        switch row {
        case .space: t(.healthSpaceTitle)
        case .smart: t(.healthSmartTitle)
        case .battery: t(.cardBattery)
        case .backup: t(.healthBackupTitle)
        case .updates: t(.healthUpdateTitle)
        case .support: t(.healthSupportTitle)
        case .appStore: t(.healthAppStoreTitle)
        case .homebrew: t(.healthBrewTitle)
        case .login: PulseSection.login.title
        }
    }

    private func detail(_ row: Row, now: Date) -> String {
        switch row {
        case .space: facts.disk.map { HealthWords.space(free: $0.free, total: $0.total) } ?? t(.healthNotRead)
        case .smart: HealthWords.smart(facts.smart)
        case .battery: HealthWords.battery(needsService: facts.batteryNeedsService, health: facts.battery?.healthPercent,
                                           cycles: facts.battery?.cycleCount, designCycles: facts.battery?.designCycles)
        case .backup: HealthWords.backup(facts.backup, now: now)
        case .updates: HealthWords.updates(facts.updates)
        case .support: HealthWords.support(support, upgrades: facts.updates?.upgrades ?? [])
        case .appStore: HealthWords.appStore(facts.appStore)
        case .homebrew: HealthWords.homebrew(facts.homebrew)
        case .login: HealthWords.login(apps: facts.loginApps, helpers: facts.loginHelpers)
        }
    }

    private func button(_ row: Row) -> (title: String, run: () -> Void) {
        switch row {
        case .space: (t(.sectionDisk), { Navigation.shared.section = .disk })
        case .smart: (t(.healthOpenDiskUtility), {
            // By its bundle id, so a macOS that moves the app (it left /Applications/Utilities in 10.15) still finds it.
            if let app = NSWorkspace.shared.urlForApplication(withBundleIdentifier: "com.apple.DiskUtility") {
                NSWorkspace.shared.openApplication(at: app, configuration: NSWorkspace.OpenConfiguration())
            }
        })
        case .battery: (t(.commonOpenSettings), { SettingsPane.battery.open() })
        case .backup: (t(.commonOpenSettings), { SettingsPane.timeMachine.open() })
        case .updates, .support: (t(.commonOpenSettings), { SettingsPane.softwareUpdate.open() })
        case .appStore: (t(.healthOpenAppStore), { AppStoreUpdates.open() })
        // Update apps updates each package on the owner's press (owner, 2026-12-05); it used to copy `brew upgrade`.
        case .homebrew: (PulseSection.updateApps.title, { Navigation.shared.section = .updateApps })
        case .login: (t(.healthReview), { Navigation.shared.section = .login })
        }
    }

    @ViewBuilder private func row(_ row: Row, now: Date) -> some View {
        let loaded = facts.read.contains(row)
        let state = status(row, now: now)
        let action = button(row)
        RowCard {
            HStack(alignment: .top, spacing: 12) {
                Group {
                    if loaded { icon(state) } else { ProgressView().controlSize(.small) }
                }
                .frame(width: 22, height: 22)
                // The row says its state in words (accessibilityValue below); read aloud, the icon said "Selected" for good.
                .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 3) {
                    Text(title(row)).font(.system(size: 13, weight: .semibold)).foregroundStyle(theme.text)
                    Text(loaded ? detail(row, now: now) : "—").font(.system(size: 12)).foregroundStyle(theme.dim)
                        .fixedSize(horizontal: false, vertical: true).textSelection(.enabled)
                }
                .accessibilityElement(children: .combine)
                .accessibilityValue(loaded ? HealthWords.status(state) ?? "" : "")
                Spacer(minLength: 12)
                PillButton(title: action.title, kind: state == .attention ? .prominent : .plain, action: action.run)
            }
        }
    }

    @ViewBuilder private func icon(_ s: HealthCheck.Status) -> some View {
        switch s {
        case .good: Image(systemName: "checkmark.circle.fill").foregroundStyle(Neon.green)
        case .attention: Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(Neon.amber)
        case .unknown: Image(systemName: "questionmark.circle").foregroundStyle(theme.dim)
        case .info: Image(systemName: "info.circle").foregroundStyle(Neon.cyan)
        }
    }

    /// He installed what waits in System Settings or the App Store and came back: those rows went on naming it (T206). Two small files; the rest
    /// of the page stands until Refresh.
    private func readWaiting() {
        let mine = generation
        Task {
            let (updates, appStore) = await Task.detached { (HealthProbe.updates(), UpdatesProbe.appStore()) }.value
            guard mine == generation, facts.read.contains(.updates), facts.read.contains(.appStore) else { return }
            (facts.updates, facts.appStore) = (updates, appStore)
        }
    }

    /// Every fact is read off the main thread, each on its own, and lands in its row when it arrives. A Refresh pressed
    /// while an older read runs wins: the older read's answers are dropped by `generation`.
    private func refresh() {
        generation += 1
        let mine = generation
        facts = Facts()
        func land(_ row: Row, _ apply: @escaping (inout Facts) -> Void) {
            guard mine == generation else { return }
            apply(&facts)
            facts.read.insert(row)
        }
        Task {
            let d = await Task.detached { SystemProbe().disk() }.value
            land(.space) { $0.disk = d }
        }
        Task {
            let s = await Task.detached { HealthProbe.smart() }.value
            land(.smart) { $0.smart = s }
        }
        Task {
            let b = await Task.detached { (BatteryProbe.read(), HealthProbe.batteryNeedsService(), BatteryProbe.isAbsent) }.value
            land(.battery) { $0.battery = b.0; $0.batteryNeedsService = b.1; $0.hasNoBattery = b.2 }
        }
        Task {
            let b = await Task.detached { HealthProbe.backup() }.value
            land(.backup) { $0.backup = b }
        }
        Task {
            let u = await Task.detached { HealthProbe.updates() }.value
            land(.updates) { $0.updates = u }
            land(.support) { _ in }
        }
        Task {
            let a = await Task.detached { UpdatesProbe.appStore() }.value
            land(.appStore) { $0.appStore = a }
        }
        Task {
            let h = await Task.detached { UpdatesProbe.homebrew() }.value
            land(.homebrew) { $0.homebrew = h }
        }
        Task {
            // The login list asks System Events, as Open at login does (macOS asks once for permission); refused, the
            // apps count shows "—".
            let apps = await Task.detached { (try? LoginItems.read()).map(LoginItems.startingCount) }.value
            let helpers = await Task.detached { BackgroundProbe.startingCount(BackgroundProbe.startingAtLogin(BackgroundProbe.read())) }.value
            land(.login) { $0.loginApps = apps; $0.loginHelpers = helpers }
        }
    }
}
