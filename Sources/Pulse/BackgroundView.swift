import AppKit
import SwiftUI
import PulseCore
import PulseText
import PulseProbes

/// The Background items page's list, last result and Quit offers. It outlives the page: the sidebar rebuilds a page each
/// time it switches to it, so a look elsewhere after stopping a helper (often behind macOS's password prompt) lost the
/// result and the "still running — Quit" card (T39 section 8).
@MainActor @Observable
final class BackgroundStore {
    static let shared = BackgroundStore()
    private(set) var entries: [BackgroundProbe.Entry] = []
    private(set) var loading = false
    var message: String?
    /// Apps still running after their helper was stopped — offered a Quit until they have really quit.
    private(set) var quits = QuitOffers()
    /// The rows ticked for Remove selected (T76), by plist path; kept here so a look at another page keeps them.
    var ticked: Set<String> = []
    private(set) var removing = false

    static func runningApps() -> [RunningApp] {
        NSWorkspace.shared.runningApplications.compactMap { a in
            guard let id = a.bundleIdentifier, let path = a.bundleURL?.path else { return nil }
            return RunningApp(bundleID: id, path: path, name: a.localizedName ?? id)
        }
    }

    func quit(_ app: RunningApp) {
        message = quits.asked(app).text
        Task {
            let hosts = await WorkControl.shared.appsWithJobs()
            if let why = quits.held(app, hosts: hosts) { message = why.text; return }
            let outcome = await ProcessControl.quitAndWait(appPath: app.path)
            message = quits.settled(app, outcome).text
        }
    }

    /// Counts reads, so only the newest one lands: Refresh pressed while an action's own read ran could finish last
    /// with the older list.
    private var reads = 0

    func refresh() {
        reads += 1
        let read = reads
        loading = true
        Task {
            let e = await Task.detached(priority: .userInitiated) { BackgroundProbe.read() }.value
            guard read == reads else { return }
            entries = e.sorted { ($0.item.domain, $0.item.label.lowercased()) < ($1.item.domain, $1.item.label.lowercased()) }
            ticked = BackgroundBulk.ticks(ticked, after: entries.map { ($0.item, $0.disabled) })
            quits.keepOnly(running: Self.runningApps())
            loading = false
        }
    }

    /// Remove selected (T76): every ticked item the owner confirmed twice; the message says what went and what did not.
    func removeAll(_ items: [LaunchItem]) {
        removing = true
        Task {
            let results = await Task.detached(priority: .userInitiated) { LaunchControl.removeAll(items) }.value
            let done = results.filter { $0.refusal == nil }.map(\.item)
            var lines: [String] = []
            if done.count == 1 { lines.append(LaunchAction.remove.done(done[0].label)) }
            if done.count > 1 { lines.append(tf(.bgDoneRemoveMany, ["count": numberText(done.count)])) }
            lines += results.compactMap { r in r.refusal.map { tf(.bgNotDone, ["label": r.item.label, "reason": $0.text]) } }
            message = lines.joined(separator: "\n")
            for item in done { quits.offer(RelatedApps.find(for: item, among: Self.runningApps())) }
            ticked.subtract(done.map(\.id))
            removing = false
            refresh()
        }
    }

    func perform(_ action: LaunchAction, on item: LaunchItem) {
        Task {
            let result: Refusal? = await Task.detached(priority: .userInitiated) {
                do { try LaunchControl.perform(action, on: item); return nil } catch { return Refusal(error) }
            }.value
            message = result.map { tf(.bgNotDone, ["label": item.label, "reason": $0.text]) } ?? action.done(item.label)
            if result == nil && action != .enable { quits.offer(RelatedApps.find(for: item, among: Self.runningApps())) }
            refresh()
        }
    }
}

extension LaunchAction {
    var title: String {
        switch self {
        case .stop: t(.bgActionStop)
        case .disable: t(.bgActionDisable)
        case .enable: t(.bgActionEnable)
        case .remove: t(.bgActionRemove)
        }
    }
    var explanation: String {
        switch self {
        case .stop: t(.bgExplainStop)
        case .disable: t(.bgExplainDisable)
        case .enable: t(.bgExplainEnable)
        case .remove: t(.bgExplainRemove)
        }
    }
    /// What the page says once it is done, with how to undo it.
    func done(_ label: String) -> String {
        switch self {
        case .stop: tf(.bgDoneStop, ["label": label])
        case .disable: tf(.bgDoneDisable, ["label": label])
        case .enable: tf(.bgDoneEnable, ["label": label])
        case .remove: tf(.bgDoneRemove, ["label": label])
        }
    }
    func confirmTitle(_ label: String) -> String {
        switch self {
        case .stop: tf(.bgConfirmStop, ["label": label])
        case .disable: tf(.bgConfirmDisable, ["label": label])
        case .enable: tf(.bgConfirmEnable, ["label": label])
        case .remove: tf(.bgConfirmRemove, ["label": label])
        }
    }
}

struct BackgroundView: View {
    enum Filter: String, CaseIterable, Identifiable {
        case thirdParty, apple, all
        var id: String { rawValue }
        var title: String {
            switch self {
            case .thirdParty: t(.bgFilterThirdParty)
            case .apple: t(.bgFilterApple)
            case .all: t(.bgFilterAll)
            }
        }
    }

    @Environment(\.pulseTheme) private var theme
    private var store: BackgroundStore { .shared }
    @State private var search = ""
    @State private var filter = Filter.thirdParty
    @State private var pending: (action: LaunchAction, item: LaunchItem)?
    @State private var secondStep = false
    /// Remove selected's two confirmations (T76).
    @State private var confirmingMany = false
    @State private var secondStepMany = false

    var body: some View {
        let all = store.entries
        let shown = all.filter { e in
            (filter == .all || (filter == .apple) == e.item.domain.isApple)
                && (search.isEmpty || e.item.label.localizedCaseInsensitiveContains(search)
                    || (e.item.program ?? "").localizedCaseInsensitiveContains(search))
        }
        PageScroll {
            VStack(alignment: .leading, spacing: 18) {
                PageHeader(title: PulseSection.background.title, subtitle: t(.bgSubtitle)) {
                    if store.loading { ProgressView().controlSize(.small) }
                    PillButton(title: t(.commonRefresh)) { store.refresh() }.keyboardShortcut("r")
                }
                TileRow {
                    StatTile(value: all.contains { $0.state == .unknown } ? "—" : numberText(all.filter(\.state.isRunning).count), label: t(.bgTileRunning), color: Neon.cyan)
                    StatTile(value: all.contains { $0.disabled == nil } ? "—" : numberText(all.filter { $0.disabled == true }.count), label: t(.bgTileDisabled), color: theme.dim)
                    StatTile(value: numberText(all.filter { !$0.item.domain.isApple }.count), label: t(.bgFilterThirdParty), color: Neon.amber)
                    StatTile(value: numberText(all.filter { $0.item.domain.isApple }.count), label: t(.bgFilterApple), color: Color(red: 0.55, green: 0.45, blue: 1.0))
                }
                HStack(spacing: 12) {
                    Picker(t(.bgShow), selection: $filter) { ForEach(Filter.allCases) { Text($0.title).tag($0) } }
                        .pickerStyle(.segmented).labelsHidden().frame(width: 260)
                    SearchField(prompt: t(.bgSearch), text: $search)
                }
                if let m = store.message {
                    Text(m).font(.system(size: 12)).foregroundStyle(theme.text).textSelection(.enabled)
                        .padding(12).frame(maxWidth: .infinity, alignment: .leading).pulseSurface(theme, radius: 12)
                }
                ForEach(store.quits.apps, id: \.self) { app in
                    StillRunningCard(app: app, text: tf(.bgStillRunning, ["app": app.name]), place: store.quits.place(of: app),
                                     quitting: store.quits.isQuitting(app)) { store.quit(app) }
                }
                if filter != .thirdParty {
                    Text(t(.bgAppleNote))
                        .font(.system(size: 11)).foregroundStyle(theme.dim)
                }
                bulkBar(shown)
                LazyVStack(spacing: 8) {
                    ForEach(shown) { row($0) }
                }
                if shown.isEmpty && !store.loading {
                    Text(t(.bgNothingMatches)).font(.system(size: 12)).foregroundStyle(theme.dim)
                }
            }
            .padding(24)
        }
        // Read again on every visit, as the page did when it lived in the view: a job loaded or removed meanwhile shows.
        .onAppear { store.refresh() }
        .confirmationDialog(confirmTitle, isPresented: Binding(get: { pending != nil && !secondStep },
                                                               set: { if !$0 && !secondStep { pending = nil } }),
                            titleVisibility: .visible) {
            if let p = pending {
                Button(p.action.title, role: p.action == .remove ? .destructive : nil) {
                    if BackgroundPolicy.needsSecondConfirmation(p.item, p.action) { secondStep = true } else { run() }
                }
                Button(t(.commonCancel), role: .cancel) { pending = nil }
            }
        } message: {
            if let p = pending { Text(p.action.explanation + (BackgroundPolicy.needsAdmin(p.item, p.action) ? "\n" + t(.commonAdminPrompt) : "")) }
        }
        .confirmationDialog(manyTitle, isPresented: $confirmingMany, titleVisibility: .visible) {
            Button(t(.bgActionRemove), role: .destructive) { secondStepMany = true }
            Button(t(.commonCancel), role: .cancel) {}
        } message: {
            Text(t(.bgExplainRemove) + "\n\n" + DiskWords.permanentList(chosen.map(\.label))
                 + (chosen.contains { BackgroundPolicy.needsAdmin($0, .remove) } ? "\n\n" + t(.commonAdminPrompt) : ""))
        }
        .alert(t(.commonAreYouSure), isPresented: $secondStepMany) {
            Button(t(.bgActionRemove), role: .destructive) { store.removeAll(chosen) }
            Button(t(.commonCancel), role: .cancel) {}
        } message: {
            Text(chosen.count == 1 ? tf(.bgFileToTrash, ["label": chosen[0].label]) : t(.bgFilesToTrash))
        }
        .alert(t(.commonAreYouSure), isPresented: $secondStep) {
            Button(pending?.action.title ?? t(.commonOK), role: .destructive) { run() }
            Button(t(.commonCancel), role: .cancel) { pending = nil }
        } message: {
            if let p = pending {
                Text(tf(p.item.domain.isApple ? .bgAppleWarning : .bgFileToTrash, ["label": p.item.label]))
            }
        }
    }

    /// The ticked items still listed, in the page's order.
    private var chosen: [LaunchItem] { store.entries.map(\.item).filter { store.ticked.contains($0.id) } }

    private var manyTitle: String {
        chosen.count == 1 ? LaunchAction.remove.confirmTitle(chosen[0].label)
            : tf(.bgConfirmRemoveMany, ["count": numberText(chosen.count)])
    }

    /// Tick all / Untick all for the rows shown, and Remove selected (T76). Hidden while no shown row can be removed.
    @ViewBuilder private func bulkBar(_ shown: [BackgroundProbe.Entry]) -> some View {
        let ids = BackgroundBulk.tickAll(shown: shown.map { ($0.item, $0.disabled) })
        if !ids.isEmpty {
            let all = ids.isSubset(of: store.ticked)
            HStack(spacing: 10) {
                PillButton(title: all ? t(.diskUntickAll) : t(.diskTickAll)) {
                    if all { store.ticked.subtract(ids) } else { store.ticked.formUnion(ids) }
                }
                Spacer()
                if store.removing { ProgressView().controlSize(.small) }
                PillButton(title: tf(.bgRemoveSelected, ["count": numberText(chosen.count)]), kind: .destructive) { confirmingMany = true }
                    .disabled(chosen.isEmpty || store.removing)
            }
        }
    }

    private var confirmTitle: String {
        guard let p = pending else { return "" }
        return p.action.confirmTitle(p.item.label)
    }

    private func run() {
        guard let p = pending else { return }
        pending = nil
        secondStep = false
        store.perform(p.action, on: p.item)
    }

    /// "com.microsoft.update.agent" → ("Microsoft", "update.agent").
    static func split(_ label: String) -> (vendor: String, name: String) {
        let parts = label.split(separator: ".")
        guard parts.count >= 3 else { return ("", label) }
        return (parts[1].prefix(1).uppercased() + parts[1].dropFirst(), parts.dropFirst(2).joined(separator: "."))
    }

    private func row(_ e: BackgroundProbe.Entry) -> some View {
        let (vendor, name) = Self.split(e.item.label)
        let actions = BackgroundPolicy.actions(for: e.item, disabled: e.disabled, offByMacOS: e.offByMacOS)
            // Nothing to stop when launchd has not loaded it, nothing to switch on when its program is gone.
            .filter { !($0 == .stop && e.state == .notLoaded) && !($0 == .enable && e.programGone) }
        let on = store.ticked.contains(e.item.id)
        return RowCard {
            HStack(spacing: 12) {
                // T76: only a row Remove is offered for can be ticked.
                if BackgroundBulk.isTickable(e.item, disabled: e.disabled) {
                    Button { if on { store.ticked.remove(e.item.id) } else { store.ticked.insert(e.item.id) } } label: {
                        Image(systemName: on ? "checkmark.circle.fill" : "circle").font(.system(size: 17))
                            .foregroundStyle(on ? Neon.cyan : theme.dim)
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel(tf(on ? .diskRowSelected : .diskRowNotSelected, ["item": e.item.label]))
                }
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
                Spacer(minLength: 8)
                if let fp = e.footprint { Text(Format.bytes(fp)).font(.system(size: 11, weight: .medium)).monospacedDigit().foregroundStyle(theme.dim) }
                stateChip(e)
                // Disabled is for the next start: launchd does not stop what runs.
                if e.disabled == true, e.state.isRunning { StateChip(text: t(.commonRunning), color: Neon.cyan) }
                if actions.isEmpty, !e.offByMacOS {
                    Text(t(.bgProtected)).font(.system(size: 11)).foregroundStyle(theme.dim)
                        .help(t(BackgroundPolicy.isSafeLabel(e.item.label) ? .bgProtectedHelp : .refusalUnsafeLabel))
                }
                ForEach(actions, id: \.self) { a in
                    PillButton(title: a.title, kind: a == .remove ? .destructive : .plain) { pending = (a, e.item) }
                }
            }
        }
        .accessibilityElement(children: .contain)
    }

    private func stateChip(_ e: BackgroundProbe.Entry) -> some View {
        if e.disabled == true { return StateChip(text: t(.bgStateDisabled), color: theme.dim) }
        switch e.state {
        case .running: return StateChip(text: t(.commonRunning), color: Neon.cyan)
        case .loaded: return StateChip(text: t(.bgStateLoaded), color: Color(red: 0.55, green: 0.45, blue: 1.0))
        case .notLoaded: return StateChip(text: t(.bgStateNotLoaded), color: theme.dim)
        case .unknown: return StateChip(text: t(.bgStateUnknown), color: Neon.amber)
        }
    }
}

/// Under a row whose program is no longer on the Mac (Background items, Open at login).
struct GoneNote: View {
    var body: some View {
        Text(t(.loginMissing)).font(.system(size: 11, weight: .medium)).foregroundStyle(Neon.amber).fixedSize(horizontal: false, vertical: true)
    }
}

/// "<App> is still running — Quit <App>" after its helper or login entry was switched off (Background items, Open at
/// login). The button waits while the quit request is out.
struct StillRunningCard: View {
    let app: RunningApp
    let text: String
    let place: String?
    let quitting: Bool
    let quit: () -> Void
    @Environment(\.pulseTheme) private var theme

    var body: some View {
        RowCard {
            HStack(spacing: 10) {
                Image(nsImage: FileIcons.icon(app.path)).resizable().frame(width: 24, height: 24)
                    .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 3) {
                    Text(text).font(.system(size: 12)).foregroundStyle(theme.text)
                    if let place { Text((place as NSString).abbreviatingWithTildeInPath).font(.system(size: 11)).foregroundStyle(theme.dim).lineLimit(1).truncationMode(.middle) }
                }
                Spacer()
                if quitting { ProgressView().controlSize(.small) }
                PillButton(title: tf(.commonQuitApp, ["app": app.name]), kind: .prominent, action: quit).disabled(quitting)
            }
        }
    }
}
