import SwiftUI
import PulseCore
import PulseText
import PulseProbes

/// The Open at login page's lists, last result and Quit offers. It outlives the page: the sidebar rebuilds a page each
/// time it switches to it, so a look elsewhere after "Don't open at login" lost the result and the "still open — Quit"
/// card, and an action's answer landed in a page already gone (T39 section 9, as Background items in section 8).
@MainActor @Observable
final class LoginItemsStore {
    static let shared = LoginItemsStore()
    var page = LoginItems.Page()

    func refresh() {
        let ticket = page.startRead()
        Task {
            let r: Result<[LoginItems.Item], Refusal> = await Task.detached {
                do throws(Refusal) { return .success(try LoginItems.read()) } catch { return .failure(error) }
            }.value
            let a = await Task.detached { BackgroundProbe.read() }.value
            page.finishRead(ticket, items: r, helpers: a, running: BackgroundStore.runningApps())
        }
    }

    /// Every Quit on this page: the page says what happened, and the running chip goes only once the app has ended.
    func quit(_ app: RunningApp) {
        page.news = .quit(page.quits.asked(app))
        Task {
            let hosts = await WorkControl.shared.appsWithJobs()
            if let why = page.quits.held(app, hosts: hosts) { page.news = .quit(why); return }
            let outcome = await ProcessControl.quitAndWait(appPath: app.path)
            page.news = .quit(page.quits.settled(app, outcome))
        }
    }

    func remove(_ item: LoginItems.Item) {
        let list = page.items ?? []
        Task {
            let r: Result<Void, Refusal> = await Task.detached {
                do throws(Refusal) { try LoginItems.remove(item, among: list); return .success(()) } catch { return .failure(error) }
            }.value
            if case .failure(let f) = r { page.removed(item, error: f, running: []) }
            else { page.removed(item, error: nil, running: BackgroundStore.runningApps()) }
            refresh()
        }
    }

    func disable(_ item: LaunchItem) {
        Task {
            let r: Result<Void, Error> = await Task.detached { Result { try LaunchControl.perform(.disable, on: item) } }.value
            if case .failure(let e) = r {
                page.disabled(item, error: Refusal(e), running: [])
            }
            else { page.disabled(item, error: nil, running: BackgroundStore.runningApps()) }
            refresh()
        }
    }
}

/// What starts by itself when the owner logs in: apps on the login list, and background items set to run at load.
struct LoginItemsView: View {
    private var store: LoginItemsStore { .shared }
    private var page: LoginItems.Page { store.page }
    private var agents: [BackgroundProbe.Entry] { page.helpers }
    private var loading: Bool { page.loading }
    @State private var pendingRemove: LoginItems.Item?
    @State private var pendingDisable: LaunchItem?

    @Environment(\.pulseTheme) private var theme

    var body: some View {
        let running = BackgroundStore.runningApps()
        PageScroll {
            VStack(alignment: .leading, spacing: 18) {
                PageHeader(title: PulseSection.login.title, subtitle: t(.loginSubtitle)) {
                    if loading { ProgressView().controlSize(.small) }
                    PillButton(title: t(.commonRefresh)) { store.refresh() }
                }
                TileRow {
                    StatTile(value: page.items.map { numberText(LoginItems.startingCount($0)) } ?? "—", label: t(.loginTileApps), color: Neon.cyan)
                    // "—" while launchd's disabled list is unreadable: an unknown is not a count.
                    StatTile(value: page.helpersStarting.map { numberText($0) } ?? "—", label: t(.loginTileHelpers), color: Neon.amber)
                    StatTile(value: page.helpersKeptOff.map { numberText($0) } ?? "—", label: t(.loginTileKeptOff), color: theme.dim)
                }
                if let m = page.news?.text {
                    Text(m).font(.system(size: 12)).foregroundStyle(theme.text).textSelection(.enabled)
                        .padding(12).frame(maxWidth: .infinity, alignment: .leading).pulseSurface(theme, radius: 12)
                }
                ForEach(page.quits.apps, id: \.self) { app in
                    StillRunningCard(app: app, text: tf(.loginStillOpen, ["app": app.name]), place: page.quits.place(of: app),
                                     quitting: page.quits.isQuitting(app)) { store.quit(app) }
                }

                Eyebrow(text: t(.loginAppsHeading))
                if !loading, let items = page.items, items.isEmpty {
                    Text(t(.loginNoApps)).font(.system(size: 12)).foregroundStyle(theme.dim)
                } else if !loading, let e = page.readError {
                    Text(tf(.loginReadFailed, ["app": ThisApp.name, "reason": e.text]))
                        .font(.system(size: 12)).foregroundStyle(theme.dim).textSelection(.enabled)
                }
                ForEach(page.items ?? []) { item in
                    RowCard {
                        HStack(spacing: 12) {
                            Image(nsImage: FileIcons.icon(item.path)).resizable().frame(width: 28, height: 28)
                            VStack(alignment: .leading, spacing: 3) {
                                Text(item.name).font(.system(size: 13, weight: .semibold)).foregroundStyle(theme.text)
                                if !item.path.isEmpty {
                                    Text(item.path).font(.system(size: 11)).foregroundStyle(theme.dim).lineLimit(1).truncationMode(.middle)
                                }
                                if item.isGone { GoneNote() }
                            }
                            Spacer()
                            if let app = LoginItems.apps(for: item, among: running).first {
                                StateChip(text: t(.commonRunning), color: Neon.cyan)
                                if page.quits.isQuitting(app) { ProgressView().controlSize(.small) }
                                PillButton(title: t(.loginQuitNow)) { store.quit(app) }.disabled(page.quits.isQuitting(app))
                            }
                            PillButton(title: t(.loginDontOpen), kind: .destructive) { pendingRemove = item }
                        }
                    }
                }
                HStack(spacing: 10) {
                    Image(systemName: "info.circle").foregroundStyle(Neon.cyan)
                    Text(t(.loginNewerList))
                        .font(.system(size: 12)).foregroundStyle(theme.dim)
                    Spacer()
                    PillButton(title: t(.loginOpenLoginItems), kind: .prominent) { LoginItems.openSystemSettings() }
                }
                .padding(12).pulseSurface(theme, radius: 12)

                Eyebrow(text: tf(.loginHelpersHeading, ["count": page.helpersStarting.map { numberText($0) } ?? "—"]))
                ForEach(agents) { e in
                    let (vendor, name) = BackgroundView.split(e.item.label)
                    RowCard {
                        HStack(spacing: 12) {
                            ItemIcon(path: e.item.program, symbol: e.item.domain.isDaemon ? "server.rack" : "gearshape.2")
                            VStack(alignment: .leading, spacing: 3) {
                                HStack(spacing: 6) {
                                    if !vendor.isEmpty { Text(vendor).font(.system(size: 13, weight: .semibold)).foregroundStyle(theme.text) }
                                    Text(name).font(.system(size: 13)).foregroundStyle(vendor.isEmpty ? theme.text : theme.dim).lineLimit(1)
                                }
                                Text(e.item.program ?? e.item.plistPath).font(.system(size: 11)).foregroundStyle(theme.dim)
                                    .lineLimit(1).truncationMode(.middle)
                                if e.programGone { GoneNote() }
                            }
                            Spacer()
                            if e.disabled == true {
                                if e.state.isRunning { StateChip(text: t(.commonRunning), color: Neon.cyan) }
                                StateChip(text: t(.loginWontStart), color: theme.dim)
                            } else if BackgroundPolicy.actions(for: e.item, disabled: e.disabled).contains(.disable) {
                                PillButton(title: t(.loginDontStart), kind: .destructive) { pendingDisable = e.item }
                            }
                        }
                    }
                }
            }
            .padding(24)
        }
        // Read again on every visit, as the page did when it lived in the view: an item added or removed meanwhile shows.
        .onAppear { store.refresh() }
        .confirmationDialog(tf(.loginRemoveTitle, ["app": pendingRemove?.name ?? ""]),
                            isPresented: Binding(get: { pendingRemove != nil }, set: { if !$0 { pendingRemove = nil } }),
                            titleVisibility: .visible) {
            Button(t(.loginDontOpen)) { if let i = pendingRemove { store.remove(i) } }
            Button(t(.commonCancel), role: .cancel) {}
        } message: { Text(t(.loginRemoveBody)) }
        .confirmationDialog(tf(.loginDisableTitle, ["label": pendingDisable?.label ?? ""]),
                            isPresented: Binding(get: { pendingDisable != nil }, set: { if !$0 { pendingDisable = nil } }),
                            titleVisibility: .visible) {
            Button(t(.loginDontStart)) { if let i = pendingDisable { store.disable(i) } }
            Button(t(.commonCancel), role: .cancel) {}
        } message: {
            Text(LaunchAction.disable.explanation + (pendingDisable.map { BackgroundPolicy.needsAdmin($0, .disable) } == true ? "\n\n" + t(.commonAdminPrompt) : ""))
        }
    }
}
