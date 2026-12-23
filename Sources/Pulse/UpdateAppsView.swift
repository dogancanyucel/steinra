import AppKit
import OSLog
import SwiftUI
import PulseCore
import PulseProbes
import PulseText

/// Update apps (owner, 2026-12-05: "do the app updating here too", as Windows' Update drivers & apps page does with
/// winget). Homebrew is the Mac's one installer a program may drive: its list is read offline when the page opens,
/// fetched from Homebrew's servers only on Check for updates, and each app or tool is updated on its own Update after a
/// confirmation. The App Store and macOS have no such door for another app, so their rows open their own windows.
struct UpdateAppsView: View {
    @Environment(\.pulseTheme) private var theme
    @State private var pending: UpdateChannels.Package?
    private var store: UpdateAppsStore { .shared }
    private var list: UpdatesProbe.BrewList? { store.list }
    private var checking: Bool { store.checking }
    private var appStore: UpdateChannels.AppStore? { store.appStore }
    private var busy: UpdateChannels.Package? { store.busy }
    private var banner: Banner? { store.banner }

    struct Banner: Equatable {
        var text: String
        var good: Bool
        /// The Terminal command to copy, when the update needs the owner's password.
        var command: String?
    }

    var body: some View {
        PageScroll {
            VStack(alignment: .leading, spacing: 14) {
                PageHeader(title: PulseSection.updateApps.title, subtitle: t(.updSubtitle)) {
                    if checking { ProgressView().controlSize(.small) }
                    PillButton(title: t(.updCheck), kind: .prominent) { store.check() }
                        .disabled(checking || busy != nil || list == .notInstalled)
                }
                systemRows
                if let banner { bannerView(banner) }
                brewSection
            }
            .padding(24)
        }
        // `--open updateApps --check` runs Check for updates at launch, so the agent sees a fetched list without a click
        // (it cannot click inside Steinra — LESSONS 2026-11-13). It only fetches Homebrew's list; nothing is installed.
        .task {
            await store.readOffline()
            if CommandLine.arguments.contains("--check"), list != .notInstalled, !checking, busy == nil { store.check() }
        }
        // He installed what waits in System Settings or the App Store and came back: the rows went on naming it (T206).
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in Task { await store.readWaiting() } }
        .confirmationDialog(tf(.updConfirmTitle, ["program": pending?.name ?? "", "version": pending?.current ?? ""]),
                            isPresented: Binding(get: { pending != nil }, set: { if !$0 { pending = nil } }),
                            titleVisibility: .visible) {
            Button(t(.updUpdate)) { if let p = pending { store.update(p) }; pending = nil }
            Button(t(.commonCancel), role: .cancel) { pending = nil }
        } message: { Text(t(.updConfirmBody)) }
    }

    // MARK: macOS and the App Store

    @ViewBuilder private var systemRows: some View {
        RowCard {
            HStack(spacing: 12) {
                Image(systemName: "apple.logo").frame(width: 22).foregroundStyle(theme.dim).accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 3) {
                    Text(t(.healthUpdateTitle)).font(.system(size: 13, weight: .semibold)).foregroundStyle(theme.text)
                    // As Health says it: the row stood bare while Safari and a macOS update waited (T206).
                    if store.looked { Text(HealthWords.updates(store.system)).font(.system(size: 12)).foregroundStyle(theme.dim) }
                }
                .accessibilityElement(children: .combine)
                Spacer(minLength: 12)
                PillButton(title: t(.commonOpenSettings), kind: store.system?.waiting.isEmpty == false ? .prominent : .plain) { SettingsPane.softwareUpdate.open() }
            }
        }
        RowCard {
            HStack(spacing: 12) {
                Image(systemName: "bag").frame(width: 22).foregroundStyle(theme.dim).accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 3) {
                    Text(t(.healthAppStoreTitle)).font(.system(size: 13, weight: .semibold)).foregroundStyle(theme.text)
                    if store.looked { Text(HealthWords.appStore(appStore)).font(.system(size: 12)).foregroundStyle(theme.dim) }
                }
                .accessibilityElement(children: .combine)
                Spacer(minLength: 12)
                PillButton(title: t(.healthOpenAppStore), kind: (appStore?.waiting ?? 0) > 0 ? .prominent : .plain) {
                    AppStoreUpdates.open()
                }
            }
        }
    }

    // MARK: Homebrew

    @ViewBuilder private var brewSection: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(t(.healthBrewTitle)).font(.system(size: 15, weight: .semibold)).foregroundStyle(theme.text)
            Text(t(.updBrewNote)).font(.system(size: 12)).foregroundStyle(theme.dim).fixedSize(horizontal: false, vertical: true)
        }
        .padding(.top, 6)
        if checking {
            note(t(.updChecking))
        }
        switch list {
        case nil: ProgressView().controlSize(.small)
        case .notInstalled: note(t(.updNotInstalled))
        case .listMissing: note(t(.updListMissing))
        case .failed(let code?): note(tf(.updCheckFailed, ["code": String(code)]))
        case .failed(nil): note(t(.updCheckFailedUnknown))
        case .packages(let packages) where packages.isEmpty: note(t(.updNone))
        case .packages(let packages):
            // Apps first: the owner sees and opens them; tools are what other tools use.
            ForEach(packages.filter { $0.kind == .app } + packages.filter { $0.kind != .app }) { packageRow($0) }
        }
    }

    static func symbol(_ kind: UpdateChannels.Package.Kind) -> String {
        switch kind {
        case .app: "app.badge"  // not words: SF Symbol names
        case .tool: "terminal"  // not words: SF Symbol name
        case .unknown: "shippingbox"  // not words: SF Symbol name
        }
    }

    static func kindWord(_ kind: UpdateChannels.Package.Kind) -> StringKey? {
        switch kind {
        case .app: .updKindApp
        case .tool: .updKindTool
        case .unknown: nil
        }
    }

    private func packageRow(_ p: UpdateChannels.Package) -> some View {
        RowCard {
            HStack(alignment: .top, spacing: 12) {
                // Decorative: the tag beside the name says App or Command-line tool; read aloud, "app.badge" said "Notifications".
                Image(systemName: Self.symbol(p.kind)).frame(width: 22).foregroundStyle(theme.dim)
                    .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 3) {
                    HStack(spacing: 6) {
                        Text(p.name).font(.system(size: 13, weight: .semibold)).foregroundStyle(theme.text)
                        // A cask is not always an app (T91); a kind brew did not tell gets no tag, never "App".
                        if let kind = Self.kindWord(p.kind) {
                            Text(t(kind)).font(.system(size: 10, weight: .medium))
                                .padding(.horizontal, 6).padding(.vertical, 1)
                                .background(Capsule().fill(theme.dim.opacity(0.15))).foregroundStyle(theme.dim)
                        }
                    }
                    Text("\(p.installed) → \(p.current)")  // not words: two version numbers
                        .font(.system(size: 12).monospacedDigit()).foregroundStyle(theme.dim)
                    if busy == p { Text(tf(.updUpdating, ["program": p.name])).font(.system(size: 12)).foregroundStyle(Neon.cyan) }
                    if p.pinned { Text(t(.updPinned)).font(.system(size: 12)).foregroundStyle(theme.dim) }
                }
                .accessibilityElement(children: .combine)
                Spacer(minLength: 12)
                if busy == p {
                    ProgressView().controlSize(.small)
                } else if !p.pinned {
                    PillButton(title: t(.updUpdate)) { pending = p }.disabled(busy != nil || checking)
                }
            }
        }
    }

    private func note(_ text: String) -> some View {
        Text(text).font(.system(size: 12)).foregroundStyle(theme.dim).fixedSize(horizontal: false, vertical: true)
    }

    private func bannerView(_ b: Banner) -> some View {
        RowCard {
            HStack(spacing: 12) {
                Image(systemName: b.good ? "checkmark.circle.fill" : "exclamationmark.triangle.fill")
                    .foregroundStyle(b.good ? Neon.green : Neon.amber).frame(width: 22).accessibilityHidden(true)
                Text(b.text).font(.system(size: 12)).foregroundStyle(theme.text).fixedSize(horizontal: false, vertical: true)
                    .textSelection(.enabled)
                Spacer(minLength: 12)
                if let command = b.command {
                    PillButton(title: t(.healthCopyCommand)) {
                        NSPasteboard.general.clearContents()
                        NSPasteboard.general.setString(command, forType: .string)
                    }
                }
            }
        }
    }
}

/// Update apps' list, its running check or update and the last answer. It outlives the page, as every other page's store does:
/// kept in the view, a look at another page while Homebrew updated an app (up to 30 min) lost its answer, and the page came
/// back with every Update button lit beside a brew still running (T196).
@MainActor @Observable
final class UpdateAppsStore {
    static let shared = UpdateAppsStore()
    private(set) var list: UpdatesProbe.BrewList?
    private(set) var checking = false { didSet { turn += 1 } }
    private(set) var appStore: UpdateChannels.AppStore?
    private(set) var system: HealthCheck.Updates?
    /// The two above were read: until then their rows say nothing, not that they are unknown.
    private(set) var looked = false
    /// The package being updated; one at a time, as brew itself allows.
    private(set) var busy: UpdateChannels.Package? { didSet { turn += 1 } }
    /// Moves on when a check or an update begins or ends: a look at the old list that began before is older than its answer.
    @ObservationIgnored private var turn = 0
    /// What the last Update or check said, above the list (a row that updated leaves the list).
    private(set) var banner: UpdateAppsView.Banner?
    private static let log = Logger(subsystem: ThisApp.bundleID, category: "updates")

    /// The page's own look at each visit; left alone while a check or an update runs, whose answer is newer.
    func readOffline() async {
        let began = turn
        async let brew = Task.detached { UpdatesProbe.brewList(fetch: false) }.value
        await readWaiting()
        let read = await brew
        if turn == began, !checking, busy == nil { list = read }
    }

    /// What macOS and the App Store have waiting, by their own two small files.
    func readWaiting() async {
        (appStore, system) = await Task.detached { (UpdatesProbe.appStore(), HealthProbe.updates()) }.value
        looked = true
    }

    func check() {
        guard !checking, busy == nil else { return }
        checking = true
        banner = nil
        Task {
            let fetched = await Task.detached { UpdatesProbe.brewList(fetch: true) }.value
            list = fetched
            checking = false
            Self.log.notice("check: \(Self.summary(fetched), privacy: .public)")
        }
    }

    func update(_ p: UpdateChannels.Package) {
        guard busy == nil, !checking else { return }
        banner = nil
        busy = p
        Task {
            // An app replaced while it runs can break until it is reopened: name it first, as Windows' page does.
            var place: UpdateChannels.CaskPlace?
            if p.cask {
                // Read again now: the list may be minutes old. Unread, whether its app is open is unknown: nothing is replaced.
                place = await Task.detached { UpdatesProbe.place(cask: p.name) }.value
                guard let place else {
                    busy = nil
                    // Nothing was begun: "did not finish updating" would send him to look for half an update.
                    banner = UpdateAppsView.Banner(text: t(.updCheckFailedUnknown), good: false)
                    return
                }
                if place.hasInstaller {
                    // Its package needs his password, and brew ends the running app before it finds that out: his Terminal does it.
                    busy = nil
                    banner = UpdateAppsView.Banner(text: tf(.updNeedsPassword, ["program": p.name]), good: false, command: UpdateChannels.upgradeCommand(p))
                    return
                }
            }
            // What runs from it, his jobs and chats among it. Not known: nothing is replaced.
            await WorkControl.shared.readAndObserve()
            guard let rows = WorkControl.shared.recentRows(within: 10) else {
                busy = nil
                banner = UpdateAppsView.Banner(text: t(.refusalProcessesUnread), good: false)
                return
            }
            if let place {
                // A Blender that renders without a window, or a chat of `claude`, is on no list of open apps; a helper of the app's own that nobody can quit is no reason to wait.
                let use = PackageUse(by: UpdatesProbe.running(p, place: place, rows: rows), place: place, work: WorkControl.shared.work, renders: WorkControl.shared.renders, rows: rows)
                let open = NSWorkspace.shared.runningApplications.contains { $0.bundleURL.map { UpdateChannels.holds(place.apps, $0.path) } ?? false }
                if open || !use.isEmpty {
                    busy = nil
                    banner = UpdateAppsView.Banner(text: UpdateAppsWords.open(p.name, use), good: false)
                    return
                }
            }
            let outcome = await Task.detached { UpdatesProbe.upgrade(p, inUse: UpdatesProbe.formulaeInUse(rows)) }.value
            busy = nil
            Self.log.notice("update \(p.cask ? "cask" : "formula", privacy: .public): \(String(describing: outcome), privacy: .public)")
            switch outcome {
            case .updated:
                banner = UpdateAppsView.Banner(text: tf(.updUpdated, ["program": p.name, "version": p.current]), good: true)
                if case .packages(let all) = list { list = .packages(all.filter { $0 != p }) }
                // brew updates what depends on it too: their rows stood there with an Update that had nothing left to do.
                await readOffline()
            case .needsPassword:
                banner = UpdateAppsView.Banner(text: tf(.updNeedsPassword, ["program": p.name]), good: false,
                                command: UpdateChannels.upgradeCommand(p))
            case .failed(let code):
                banner = UpdateAppsView.Banner(text: tf(.updFailed, ["program": p.name, "code": String(code)]), good: false)
            case .noAnswer:
                banner = UpdateAppsView.Banner(text: tf(.updNoAnswer, ["program": p.name]), good: false)
            }
        }
    }

    /// For the log: counts and codes, never names or paths.
    private static func summary(_ l: UpdatesProbe.BrewList) -> String {
        switch l {
        case .notInstalled: "not installed"  // not words: log only
        case .listMissing: "no list"  // not words: log only
        case .failed(let c): "failed \(c.map(String.init) ?? "-")"  // not words: log only
        case .packages(let p): "\(p.count) outdated"  // not words: log only
        }
    }
}

/// The App Store's Updates page — one place for Health's row and Update apps.
enum AppStoreUpdates {
    @MainActor static func open() {
        // The App Store's own link to its Updates page; by bundle id if a macOS ever drops the link.
        if let url = URL(string: "macappstore://showUpdatesPage"), NSWorkspace.shared.open(url) { return }
        if let app = NSWorkspace.shared.urlForApplication(withBundleIdentifier: "com.apple.AppStore") {
            NSWorkspace.shared.openApplication(at: app, configuration: NSWorkspace.OpenConfiguration())
        }
    }
}
