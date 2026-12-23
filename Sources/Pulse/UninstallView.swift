import AppKit
import SwiftUI
import PulseCore
import PulseText
import PulseProbes

/// Pick an app → see every piece it left on the Mac → move the ticked ones to the Trash (owner, 2026-11-12: "like IObit").
struct UninstallView: View {
    @Environment(\.pulseTheme) private var theme
    @State private var search = ""
    @State private var confirming = false
    private var page: UninstallStore { .shared }
    private var apps: [String] { page.apps }
    private var systemApps: [String] { page.systemApps }
    private var selectedApp: String? { page.selectedApp }
    private var identity: AppIdentity? { page.identity }
    private var found: [Uninstaller.Found] { page.found }
    private var receiptsUnread: Bool { page.receiptsUnread }
    private var ticked: Set<String> { get { page.ticked } nonmutating set { page.ticked = newValue } }
    private var scanning: Bool { page.scanning }
    private var removing: Bool { page.removing }
    private var message: String? { page.message }

    var body: some View {
        // Laid out in exactly the space the window offers: without this the page asked for more height than the
        // window had and the split view centred it, pushing the header and the sidebar off screen.
        GeometryReader { geo in
        VStack(alignment: .leading, spacing: 18) {
            PageHeader(title: PulseSection.uninstall.title, subtitle: tf(.unSubtitle, ["app": ThisApp.name]))
            HStack(alignment: .top, spacing: 16) {
                appList.frame(width: 280)
                detail.frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
            }
            .frame(maxHeight: .infinity)
        }
        .padding(24)
        .frame(width: geo.size.width, height: geo.size.height, alignment: .topLeading)
        }
        .onAppear {
            page.loadApps()
            // `--open uninstall --leftovers` shows the leftovers list at launch, so the agent can see it without a
            // click (LESSONS 2026-11-13). Listing only reads; nothing moves without a tick and a confirmation.
            if CommandLine.arguments.contains("--leftovers"), page.selectedApp == nil { page.pickLeftovers() }
        }
        .confirmationDialog(confirmTitle, isPresented: $confirming, titleVisibility: .visible) {
            Button(t(.diskMoveToTrash), role: .destructive) { page.remove() }
            Button(t(.commonCancel), role: .cancel) {}
        } message: {
            Text(t(needsAdmin ? .unAdminNeeded : .unAllToTrash))
        }
    }

    private var appList: some View {
        VStack(alignment: .leading, spacing: 10) {
            leftoversRow
            SearchField(prompt: t(.unSearchApps), text: $search)
            // A List, not a ScrollView + LazyVStack: the stack's ideal height is every app stacked, which grew the
            // split view past the window and pushed the header and sidebar off screen.
            List {
                ForEach(apps.filter { search.isEmpty || $0.localizedCaseInsensitiveContains(search) }, id: \.self) { appRow($0, sealed: false) }
                Section {
                    ForEach(systemApps.filter { search.isEmpty || $0.localizedCaseInsensitiveContains(search) }, id: \.self) { appRow($0, sealed: true) }
                } header: {
                    Text(t(.unPartOfMacOS)).font(.system(size: 10, weight: .semibold)).foregroundStyle(theme.dim)
                }
            }
            .listStyle(.plain)
            .scrollContentBackground(.hidden)
            .disabled(removing)
        }
        .padding(10)
        .pulseSurface(theme, radius: 18)
    }

    /// Above the apps: what deleted apps left behind (T49) — not an app to pick, so it is not inside the searched list.
    private var leftoversRow: some View {
        let selected = page.showingLeftovers
        return Button { page.pickLeftovers() } label: {
            HStack(spacing: 10) {
                Image(systemName: "tray.full").font(.system(size: 16)).foregroundStyle(Neon.cyan).frame(width: 24, height: 24)
                Text(t(.lfRowTitle)).font(.system(size: 13, weight: selected ? .semibold : .regular))
                    .foregroundStyle(theme.text).multilineTextAlignment(.leading).fixedSize(horizontal: false, vertical: true)
                Spacer()
            }
            .padding(.horizontal, 8).padding(.vertical, 5)
            .background(selected ? Neon.cyan.opacity(0.16) : Color.clear, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(removing)
    }

    private func appRow(_ path: String, sealed: Bool) -> some View {
        let selected = path == selectedApp
        return Button { page.pick(path) } label: {
            HStack(spacing: 10) {
                Image(nsImage: FileIcons.icon(path)).resizable().frame(width: 24, height: 24)
                    .opacity(sealed ? 0.6 : 1)
                Text(((path as NSString).lastPathComponent as NSString).deletingPathExtension)
                    .font(.system(size: 13, weight: selected ? .semibold : .regular))
                    .foregroundStyle(sealed ? theme.dim : theme.text).lineLimit(1)
                Spacer()
                if sealed { Image(systemName: "lock.fill").font(.system(size: 10)).foregroundStyle(theme.dim) }
            }
            .padding(.horizontal, 8).padding(.vertical, 5)
            .background(selected ? Neon.cyan.opacity(0.16) : Color.clear, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .listRowSeparator(.hidden)
        .listRowBackground(Color.clear)
        .listRowInsets(EdgeInsets(top: 1, leading: 0, bottom: 1, trailing: 0))
    }

    @ViewBuilder private var detail: some View {
        if page.showingLeftovers {
            LeftoversView()
        } else if let id = identity {
            PageScroll {
                VStack(alignment: .leading, spacing: 14) {
                    NeonCard {
                        HStack(spacing: 14) {
                            Image(nsImage: FileIcons.icon(id.path)).resizable().frame(width: 56, height: 56)
                            VStack(alignment: .leading, spacing: 3) {
                                Text(id.name).font(.system(size: 20, weight: .bold, design: .rounded)).foregroundStyle(theme.text)
                                Text(factLine([id.bundleID, id.teamID.map { tf(.unTeam, ["id": $0]) }])).font(.system(size: 11)).foregroundStyle(theme.dim)
                                // Nothing read yet is not "Parts: 0 of 0": macOS may first ask him whether Steinra may read another app's folder, and the
                                // scan waits for his answer (T206).
                                if UninstallRules.canUninstall(id), !scanning || !found.isEmpty {
                                    Text(tf(.unParts, ["chosen": numberText(ticked.count), "all": numberText(found.count),
                                          "size": Format.diskBytes(selectedBytes)]))
                                        .font(.system(size: 12, weight: .medium)).monospacedDigit().foregroundStyle(theme.text)
                                }
                            }
                            Spacer()
                            if scanning { ProgressView().controlSize(.small) }
                            if UninstallRules.canUninstall(id) {
                                PillButton(title: t(.unUninstall), kind: .destructive) { confirming = true }
                                    .disabled(ticked.isEmpty || scanning || removing)
                            }
                        }
                    }
                    if let m = message {
                        Text(m).font(.system(size: 12)).foregroundStyle(theme.text).textSelection(.enabled)
                            .padding(12).frame(maxWidth: .infinity, alignment: .leading).pulseSurface(theme, radius: 12)
                    }
                    if !UninstallRules.canUninstall(id) {
                        Text(t(.unSealed))
                            .font(.system(size: 12)).foregroundStyle(theme.dim)
                    }
                    if receiptsUnread {
                        Text(t(.unReceiptsUnread))
                            .font(.system(size: 12)).foregroundStyle(theme.dim)
                    }
                    ForEach(Leftover.Kind.allCases, id: \.self) { kind in
                        let rows = found.filter { $0.leftover.kind == kind }
                        if !rows.isEmpty {
                            VStack(alignment: .leading, spacing: 8) {
                                Eyebrow(text: kind.title)
                                ForEach(rows) { f in leftoverRow(f) }
                            }
                        }
                    }
                }
            }
        } else {
            VStack(spacing: 12) {
                Image(systemName: "trash.square").font(.system(size: 44)).foregroundStyle(Neon.cyan)
                Text(t(.unPickApp)).font(.system(size: 17, weight: .semibold)).foregroundStyle(theme.text)
                Text(t(.unPickAppBody)).font(.system(size: 12)).foregroundStyle(theme.dim)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .pulseSurface(theme, radius: 18)
        }
    }

    private func leftoverRow(_ f: Uninstaller.Found) -> some View {
        let on = ticked.contains(f.id)
        return RowCard {
            HStack(spacing: 12) {
                Button { if on { ticked.remove(f.id) } else { ticked.insert(f.id) } } label: {
                    Image(systemName: on ? "checkmark.circle.fill" : "circle").font(.system(size: 17))
                        .foregroundStyle(on ? Neon.cyan : theme.dim)
                }
                .buttonStyle(.plain)
                .accessibilityLabel(t(on ? .commonSelected : .commonNotSelected))
                VStack(alignment: .leading, spacing: 3) {
                    Text(f.leftover.path).font(.system(size: 12)).foregroundStyle(theme.text).lineLimit(1).truncationMode(.middle)
                    if f.leftover.match == .name {
                        Text(t(.unMatchedByName))
                            .font(.system(size: 10, weight: .medium)).foregroundStyle(Neon.amber)
                    }
                    if let who = f.user?.note { Text(who).font(.system(size: 10, weight: .medium)).foregroundStyle(Neon.amber) }
                }
                Spacer()
                if f.bytes > 0 { Text(Format.diskBytes(f.bytes)).font(.system(size: 11, weight: .medium)).monospacedDigit().foregroundStyle(theme.dim) }
                if f.leftover.needsAdmin { StateChip(text: t(.unAdminTag), color: Neon.amber) }
            }
        }
    }

    private var needsAdmin: Bool { found.contains { ticked.contains($0.id) && $0.leftover.needsAdmin } }
    private var selectedBytes: UInt64 { Uninstaller.bytes(of: found, ticked: ticked) }
    private var confirmTitle: String {
        tf(.unConfirmTitle, ["app": identity?.name ?? "", "count": numberText(ticked.count), "size": Format.diskBytes(selectedBytes)])
    }
}

/// The Uninstall page's pick, scan, ticks and last result. It outlives the page: the sidebar rebuilds a page each time
/// it switches to it, so a look at another page while macOS asked for the password threw away the removal's result —
/// its "not moved" paths included — and the app's scan (T39 section 10).
@MainActor @Observable
final class UninstallStore {
    static let shared = UninstallStore()
    private(set) var apps: [String] = []
    private(set) var systemApps: [String] = []
    private(set) var selectedApp: String?
    private(set) var identity: AppIdentity?
    private(set) var found: [Uninstaller.Found] = []
    /// Whether the app stood at its place when `found` was read.
    private var wasThere = false
    private(set) var receiptsUnread = false
    var ticked: Set<String> = []
    private(set) var scanning = false
    /// True while a removal runs: picking another app then would let the removal's result wipe that app's scan.
    private(set) var removing = false
    private(set) var message: String?
    @ObservationIgnored private var newestScan = 0
    /// The leftovers of deleted apps are shown instead of an app (T49).
    private(set) var showingLeftovers = false

    /// Read again on every visit, as the page did when it lived in the view: an app installed or removed meanwhile shows.
    func loadApps() {
        let listed = Uninstaller.listed()
        // Not Steinra itself: it cannot remove itself, and its row said it was part of macOS.
        apps = listed.removable.filter { ($0 as NSString).lastPathComponent != ThisApp.name + ".app" }
        systemApps = listed.sealed
    }

    func pick(_ path: String) {
        // The app that is shown stays as it is: a second click on its row ticked again what he had unticked (T206).
        guard !removing, path != selectedApp || showingLeftovers else { return }
        showingLeftovers = false
        selectedApp = path
        message = nil
        found = []
        receiptsUnread = false
        ticked = []
        // A scan still running for the app picked before ends unseen (its result is dropped below), so the spinner is
        // this pick's to clear: picking Mail during Slack's scan left it turning on Mail's card for good.
        scanning = false
        identity = Uninstaller.identity(of: path)
        guard let id = identity, UninstallRules.canUninstall(id) else { return }
        scan(id)
    }

    func pickLeftovers() {
        guard !removing else { return }
        showingLeftovers = true
        selectedApp = nil
        identity = nil
        scanning = false
        message = nil
    }

    /// Reads the app's pieces off the main thread. `keepTicks` keeps the owner's own ticks for the pieces still there
    /// (a rescan after a removal); otherwise the exact matches start ticked.
    private func scan(_ id: AppIdentity, keepTicks: Bool = false) {
        scanning = true
        newestScan += 1
        let mine = newestScan
        Task {
            let (f, isThere) = await Task.detached(priority: .userInitiated) {
                // Asked before and after: put back while the scan ran, for seconds, the app counted as listed, and his old ticks took the new copy's folders (T235).
                let before = FileManager.default.fileExists(atPath: id.path), found = Uninstaller.scan(id)
                return (found, before && FileManager.default.fileExists(atPath: id.path))
            }.value
            // Only the last one asked for counts: an app picked, left and picked again has two scans running.
            guard identity == id, mine == newestScan else { return }
            ticked = keepTicks ? UninstallRules.ticks(ticked, before: found.map(\.leftover), now: f.found.map(\.leftover), said: Uninstaller.used(found), says: Uninstaller.used(f.found))
                               : Set(f.found.filter { $0.leftover.match == .exact }.map(\.id))
            found = f.found
            wasThere = isThere
            receiptsUnread = f.receiptsUnread
            scanning = false
        }
    }

    func remove() {
        guard let id = identity, !removing, !scanning else { return }
        let picked = found.filter { ticked.contains($0.id) }, chosen = picked.map(\.leftover), wasThere = wasThere
        // His tick answers what the row had said.
        let saidUsed = Uninstaller.used(picked)
        scanning = true
        removing = true
        Task {
            let r: Result<Uninstaller.Result, Error> = await Task.detached(priority: .userInitiated) {
                Result { try Uninstaller.remove(id, chosen, wasThere: wasThere, saidUsed: saidUsed) }
            }.value
            scanning = false
            removing = false
            switch r {
            case .success(let res):
                message = tf(.unResult, ["app": id.name, "moved": numberText(res.moved), "forgotten": numberText(res.forgotten)])
                    + (res.changed.isEmpty ? "" : " " + tf(.diskProblemTouchedSinceScan, ["path": res.changed.joined(separator: ", ")]))
                    + (res.failed.isEmpty ? "" : " " + tf(.unNotMoved, ["paths": res.failed.joined(separator: ", ")]))
                loadApps()
            case .failure(let e):
                message = PlainError.text(e)
                // The ticks were for what an app that was gone had left; now they lie on the new copy's folders, and a second press took those (T233).
                if case Refusal.stillInstalled = e { ticked = [] }
            }
            // What is still on the disk, read again: emptying the list hid the pieces that stayed, and after a
            // cancelled password prompt the old list still showed — and ticked — pieces already in the Trash.
            guard identity == id else { return }
            scan(id, keepTicks: true)
        }
    }
}

extension Leftover.Kind {
    var title: String {
        switch self {
        case .app: t(.unKindApp)
        case .support: t(.unKindSupport)
        case .cache: t(.unKindCaches)
        case .preferences: t(.unKindPreferences)
        case .container: t(.unKindContainer)
        case .groupContainer: t(.unKindGroupContainers)
        case .state: t(.unKindState)
        case .webData: t(.unKindWebData)
        case .logs: t(.unKindLogs)
        case .launchItem: t(.unKindLaunchItems)
        case .receipt: t(.unKindReceipts)
        case .other: t(.unKindOther)
        }
    }
}
