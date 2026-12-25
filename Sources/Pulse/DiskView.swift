import AppKit
import SwiftUI
import PulseCore
import PulseProbes
import PulseText

/// M4 disk cleanup: scan on demand, see what each category is and what deleting it costs, tick, confirm. Everything
/// that can go to the Trash goes there; what cannot (simulators, macOS's crash symbols, snapshots, emptying the Trash) asks a second time.
struct DiskView: View {
    @Environment(\.pulseTheme) private var theme
    @Environment(Monitor.self) private var monitor
    @State private var confirming = false
    @State private var confirmingPermanent = false
    @State private var confirmingInUse = false
    private var page: DiskStore { .shared }
    private var groups: [DiskCategory: DiskGroup] { page.groups }
    private var ticked: Set<String> { get { page.ticked } nonmutating set { page.ticked = newValue } }
    private var scanning: DiskCategory? { page.scanning }
    private var removing: Bool { page.removing }
    private var message: String? { page.message }

    var body: some View {
        GeometryReader { geo in
            VStack(alignment: .leading, spacing: 16) {
                PageHeader(title: PulseSection.disk.title, subtitle: tf(.diskPageSubtitleOwnFiles, ["app": ThisApp.name])) {
                    if let s = scanning {
                        HStack(spacing: 8) {
                            ProgressView().controlSize(.small)
                            Text(tf(.diskScanning, ["category": s.title])).font(.system(size: 11)).foregroundStyle(theme.dim)
                        }
                    } else {
                        HStack(spacing: 8) {
                            ForEach(DiskHeader.buttons(scanned: !groups.isEmpty),
                                    id: \.self) { b in
                                switch b {
                                case .scan, .scanAgain:
                                    PillButton(title: b == .scan ? t(.diskScan) : t(.diskScanAgain), kind: .prominent) {
                                        page.scanAll(record: monitor.store)
                                    }
                                case .deepScan:
                                    PillButton(title: t(.diskDeepScan)) { page.scanOldFiles(.deep, record: monitor.store) }
                                case .addFolder:
                                    PillButton(title: t(.diskAddFolder)) { pickFolders() }
                                }
                            }
                        }
                        .disabled(removing)
                    }
                }
                // T139 (owner's Gemini mock B, 2026-12-15): categories on the left, the chosen one's rows on the right,
                // what Clean up would remove pinned below, so a hundred rows are never one long scroll.
                HStack(alignment: .top, spacing: 16) {
                    side.frame(width: 250)
                    PageScroll { detail.padding(.bottom, 4) }
                }
                .frame(maxHeight: .infinity)
                if !groups.isEmpty { selectionBar }
            }
            .padding(24)
            .frame(width: geo.size.width, height: geo.size.height, alignment: .topLeading)
        }
        // `--open disk --scan` starts the read-only scan at launch, so the filled page can be seen without a click (the
        // agent cannot click inside Pulse — LESSONS 2026-11-13). It never removes anything.
        // `--deep` adds T45's deep old-files scan after it.
        .onAppear {
            // `--own-folder <path>` adds a folder to Your folders as the picker would (T137), so the agent can see a
            // section it cannot fill through the picker.
            let args = CommandLine.arguments
            if let i = args.firstIndex(of: "--own-folder"), i + 1 < args.count, groups.isEmpty, scanning == nil {
                let whole: @MainActor () -> Void = { page.scanAll(record: monitor.store, thenDeep: args.contains("--deep")) }
                page.addFolders([args[i + 1]], record: monitor.store, then: args.contains("--scan") ? whole : nil)
                return
            }
            guard groups.isEmpty, scanning == nil, CommandLine.arguments.contains("--scan") else { return }
            page.scanAll(record: monitor.store, thenDeep: CommandLine.arguments.contains("--deep"))
        }
        .confirmationDialog(confirmTitle, isPresented: $confirming, titleVisibility: .visible) {
            Button(asks.isEmpty ? t(.diskMoveToTrash) : t(.commonContinue), role: .destructive) { ask(asks.first) }
            Button(t(.commonCancel), role: .cancel) {}
        } message: { Text(confirmMessage) }
        // T136: rows still in use may go too, after this second question naming why each is in use.
        .confirmationDialog(t(.diskInUseTitle), isPresented: $confirmingInUse, titleVisibility: .visible) {
            let next = DiskUseRules.ask(after: .inUse, asks)
            Button(next == nil ? t(.diskRemoveAnyway) : t(.commonContinue), role: .destructive) { ask(next) }
            Button(t(.commonCancel), role: .cancel) {}
        } message: { Text(DiskWords.inUseList(chosen) + "\n\n" + t(.diskInUseBody)) }
        .confirmationDialog(permanentTitle, isPresented: $confirmingPermanent, titleVisibility: .visible) {
            Button(t(.diskDeleteForGood), role: .destructive) { page.remove(chosen, record: monitor.store) }
            Button(t(.commonCancel), role: .cancel) {}
        } message: {
            Text(DiskWords.permanentList(permanentChosen.map(\.label.text))
                 + (permanentChosen.contains { $0.category == .snapshots } ? "\n\n" + t(.diskPermanentAdmin) : "")
                 + "\n\n" + t(.diskCannotBeUndone))
        }
    }

    private var intro: some View {
        VStack(spacing: 12) {
            Image(systemName: "internaldrive").font(.system(size: 44)).foregroundStyle(Neon.cyan)
            Text(t(.diskIntroTitle)).font(.system(size: 17, weight: .semibold)).foregroundStyle(theme.text)
            Text(t(.diskIntroBody))
                .font(.system(size: 12)).foregroundStyle(theme.dim).multilineTextAlignment(.center).frame(maxWidth: 420)
        }
        .padding(.vertical, 40)
        .frame(maxWidth: .infinity)
        .pulseSurface(theme, radius: 18)
    }

    // MARK: left column

    /// Categories in `DiskSideRules.order`; the whole SSD first, then what is ticked across every category.
    private var listed: [DiskCategory] { DiskSideRules.order(groups, scanning: scanning != nil) }
    private var shownPane: DiskPane { DiskSideRules.pane(page.pane, listed: listed, tickedAny: !chosen.isEmpty) }

    private var side: some View {
        PageScroll {
            VStack(alignment: .leading, spacing: 2) {
                let v = SSDStore.shared.volume
                // The SSD's own bar: used against its size.
                sideRow(.wholeSSD, symbol: "internaldrive", title: t(.ssdTitle), bytes: v.map { Format.diskBytes($0.used) },
                        fraction: v.map { $0.capacity == 0 ? 0 : Double($0.used) / Double($0.capacity) }, ticks: 0)
                if !chosen.isEmpty {
                    sideRow(.selected, symbol: "checkmark.circle", title: t(.diskSelected),
                            bytes: DiskWords.total(chosen.map(\.bytes)), fraction: nil, ticks: chosen.count)
                }
                Rectangle().fill(Neon.hairline).frame(height: 1).padding(.vertical, 6).padding(.horizontal, 10)
                ForEach(listed) { c in
                    let g = groups[c]
                    sideRow(.category(c), symbol: c.symbol, title: c.title(page.oldFilesDepth),
                            bytes: g.map { $0.bytes.map { Format.diskBytes($0) } ?? t(.diskSizeUnknown) },
                            fraction: DiskSideRules.fraction(c, groups), ticks: g?.items.filter { ticked.contains($0.id) }.count ?? 0,
                            busy: scanning == c)
                }
            }
            .padding(6)
        }
        .frame(maxHeight: .infinity, alignment: .top)
        .pulseSurface(theme, radius: 20)
    }

    /// One row of the left column: symbol, name, size, a bar against the largest category, and how many of its rows are
    /// ticked. A category not scanned yet is dimmed with no size.
    private func sideRow(_ pane: DiskPane, symbol: String, title: String, bytes: String?, fraction: Double?, ticks: Int,
                         busy: Bool = false) -> some View {
        let on = shownPane == pane
        let unscanned = bytes == nil && !busy
        return Button { page.pane = pane } label: {
            HStack(alignment: .top, spacing: 10) {
                Image(systemName: symbol).font(.system(size: 13)).frame(width: 18)
                    .foregroundStyle(on ? Neon.cyan : theme.dim)
                // The name gets the whole first line (names such as Unreal Engine versions were cut at 250 pt) and wraps:
                // on one line "Files not opened in 120 days" was cut in 89 of 106 languages (2026-12-19). A measured
                // row puts its bar and size under it.
                VStack(alignment: .leading, spacing: 5) {
                    HStack(spacing: 6) {
                        Text(title).font(.system(size: 12, weight: on ? .semibold : .regular))
                            .multilineTextAlignment(.leading).fixedSize(horizontal: false, vertical: true)
                            .foregroundStyle(unscanned ? theme.dim : theme.text)
                        Spacer(minLength: 4)
                        if ticks > 0 && pane != .selected {
                            Text(numberText(ticks)).font(.system(size: 10, weight: .semibold, design: .rounded)).monospacedDigit()
                                .foregroundStyle(Neon.cyan)
                                .padding(.horizontal, 6).padding(.vertical, 1).background(Neon.cyan.opacity(0.14), in: Capsule())
                        }
                        if fraction == nil { size(bytes, busy: busy) }
                    }
                    if let f = fraction {
                        HStack(spacing: 8) {
                            GeometryReader { g in
                                ZStack(alignment: .leading) {
                                    Capsule().fill(Neon.track)
                                    Capsule().fill(on ? Neon.cyan : theme.dim.opacity(0.8)).frame(width: max(2, g.size.width * f))
                                }
                            }
                            .frame(height: 3)
                            size(bytes, busy: busy)
                        }
                    }
                }
                .help(title)
            }
            .padding(.horizontal, 10).padding(.vertical, 8)
            .frame(maxWidth: .infinity, alignment: .leading)
            // Concentric with the column's 20 pt corners, 6 pt in.
            .background(on ? Neon.cyan.opacity(0.12) : .clear, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
            .contentShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
        }
        .buttonStyle(.plain)
        .accessibilityLabel([title, bytes, ticks > 0 ? labelledText(t(.diskSelected), numberText(ticks)) : nil]
            .compactMap { $0 }.joined(separator: ", "))
        .accessibilityAddTraits(on ? .isSelected : [])
    }

    @ViewBuilder private func size(_ bytes: String?, busy: Bool) -> some View {
        if busy { ProgressView().controlSize(.mini) } else {
            Text(bytes ?? "—").font(.system(size: 11, weight: .medium)).monospacedDigit().foregroundStyle(theme.dim)
                .fixedSize()
        }
    }

    // MARK: right column

    @ViewBuilder private var detail: some View {
        // Lazy: a category such as old files can list dozens of rows, and only the visible ones need views.
        LazyVStack(alignment: .leading, spacing: 12) {
            if let m = message {
                Text(m).font(.system(size: 12)).foregroundStyle(theme.text).textSelection(.enabled)
                    .padding(12).frame(maxWidth: .infinity, alignment: .leading).pulseSurface(theme, radius: 12)
            }
            switch shownPane {
            case .wholeSSD:
                SSDView()
                if groups.isEmpty && scanning == nil { intro }
            case .selected:
                // Every ticked row, under its category's name, in the left column's order: what Clean up would remove.
                ForEach(listed) { c in
                    let rows = (groups[c]?.items ?? []).filter { ticked.contains($0.id) }
                    if !rows.isEmpty {
                        HStack(alignment: .firstTextBaseline) {
                            Text(c.title(page.oldFilesDepth)).font(.system(size: 13, weight: .semibold, design: .rounded))
                                .foregroundStyle(theme.text)
                            if c.permanent { StateChip(text: t(.diskDeletedForGood), color: Neon.amber) }
                            Spacer()
                            Text(DiskWords.total(rows.map(\.bytes))).font(.system(size: 11, weight: .medium)).monospacedDigit()
                                .foregroundStyle(theme.dim)
                        }
                        .padding(.top, 4).padding(.horizontal, 4)
                        group(rows)
                    }
                }
            case .category(let c):
                if let g = groups[c] {
                    sectionHeader(g)
                    if !g.items.isEmpty { group(g.items) }
                } else if let s = scanning {
                    HStack(spacing: 8) {
                        ProgressView().controlSize(.small)
                        Text(tf(.diskScanning, ["category": s.title])).font(.system(size: 11)).foregroundStyle(theme.dim)
                    }
                    .padding(.top, 8)
                } else {
                    intro
                }
            }
        }
    }

    /// Rows as one grouped list (apple-style inset grouped list): one surface, hairlines inset past the tick, instead of
    /// a card per row.
    private func group(_ items: [DiskItem]) -> some View {
        // Lazy: Deep scan's old files can fill one category with hundreds of rows.
        LazyVStack(spacing: 0) {
            ForEach(Array(items.enumerated()), id: \.element.id) { n, i in
                row(i)
                if n < items.count - 1 {
                    Rectangle().fill(Neon.hairline).frame(height: 1).padding(.leading, 45)
                }
            }
        }
        .padding(.vertical, 4)
        .frame(maxWidth: .infinity, alignment: .leading)
        .pulseSurface(theme, radius: 20)
    }

    /// What Clean up would remove, pinned under both columns: it never scrolls away from the rows being ticked.
    private var selectionBar: some View {
        NeonCard(padding: 14) {
            HStack(spacing: 14) {
                VStack(alignment: .leading, spacing: 3) {
                    Text(factLine([labelledText(t(.diskItems), numberText(chosen.count)), DiskWords.total(chosen.map(\.bytes))]))
                        .font(.system(size: 17, weight: .bold, design: .rounded)).monospacedDigit().foregroundStyle(theme.text)
                    // T73: what of the found total is still used, so the headline is not one number.
                    Text(tf(.diskSelectedNote, ["found": DiskWords.total(allItems.map(\.bytes))])
                         + (allItems.isEmpty ? "" : " " + DiskWords.split(allItems)))
                        .font(.system(size: 11)).monospacedDigit().foregroundStyle(theme.dim).lineLimit(2)
                }
                Spacer()
                if removing { ProgressView().controlSize(.small) }
                PillButton(title: t(.diskCleanUpSelected), kind: .destructive) { confirming = true }
                    .disabled(chosen.isEmpty || removing || scanning != nil)
            }
        }
    }

    private func sectionHeader(_ g: DiskGroup) -> some View {
        let c = g.category
        let ids = Set(g.items.map(\.id))
        let all = !ids.isEmpty && ids.isSubset(of: ticked)
        return VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .firstTextBaseline, spacing: 10) {
                Text(c.title(page.oldFilesDepth)).font(.system(size: 15, weight: .semibold, design: .rounded)).foregroundStyle(theme.text)
                if c.permanent { StateChip(text: t(.diskDeletedForGood), color: Neon.amber) }
                Spacer()
                Text(g.bytes.map { Format.diskBytes($0) } ?? t(.diskSizeUnknown)).font(.system(size: 12, weight: .medium)).monospacedDigit()
                    .foregroundStyle(theme.dim)
                if g.items.count > 1 {
                    PillButton(title: all ? t(.diskUntickAll) : t(.diskTickAll)) {
                        if all { ticked.subtract(ids) } else { ticked.formUnion(ids) }
                    }
                }
            }
            Text(sentencesText([c.what(page.oldFilesDepth), c.consequence])).font(.system(size: 11)).foregroundStyle(theme.dim)
                .fixedSize(horizontal: false, vertical: true)
            if let note = g.note {
                Label(note.text, systemImage: "info.circle").font(.system(size: 11, weight: .medium)).foregroundStyle(Neon.amber)
            }
            if c == .trash, g.items.isEmpty, g.note == .trashPrivate {
                PillButton(title: t(.diskOpenTrash)) {
                    NSWorkspace.shared.open(URL(fileURLWithPath: NSHomeDirectory() + "/.Trash"))
                }
            }
        }
        .padding(.horizontal, 4)
    }

    private func row(_ i: DiskItem) -> some View {
        let on = ticked.contains(i.id)
        return DiskRow {
            HStack(spacing: 12) {
                Button { if on { ticked.remove(i.id) } else { ticked.insert(i.id) } } label: {
                    Image(systemName: on ? "checkmark.circle.fill" : "circle").font(.system(size: 17))
                        .foregroundStyle(on ? Neon.cyan : theme.dim)
                }
                .buttonStyle(.plain)
                .accessibilityLabel(tf(on ? .diskRowSelected : .diskRowNotSelected, ["item": i.label.text]))
                VStack(alignment: .leading, spacing: 3) {
                    Text(i.label.text).font(.system(size: 12)).foregroundStyle(theme.text).lineLimit(1).truncationMode(.middle)
                    // T73: whether it is still used, and the fact that says so.
                    HStack(spacing: 6) {
                        StateChip(text: i.use.state.text, color: useColor(i.use.state))
                        Text(i.use.text).font(.system(size: 10)).foregroundStyle(theme.dim).lineLimit(1).truncationMode(.middle)
                    }
                    if let w = i.warning {
                        Text(w.text).font(.system(size: 10, weight: .medium)).foregroundStyle(Neon.amber)
                    }
                }
                Spacer()
                // T137: a folder of the owner's comes off the list here; nothing on the disk changes.
                if i.category == .ownFolders {
                    let help = tf(.diskRemoveFromList, ["item": i.label.text])
                    Button { page.removeFromList(i, record: monitor.store) } label: {
                        Image(systemName: "minus.circle").font(.system(size: 12))
                    }
                    .buttonStyle(.plain).foregroundStyle(theme.dim).disabled(removing || scanning != nil)
                    .help(help).accessibilityLabel(help)
                }
                // The owner's own file or folder, or what a chat of his left: one look in Finder before ticking it (T45, T137, T256).
                if i.category == .oldFiles || i.category == .ownFolders || i.category == .claudeChats {
                    let shown = i.category == .claudeChats ? Array(i.paths.prefix(50)) : [i.target]
                    Button { NSWorkspace.shared.activateFileViewerSelecting(shown.map { URL(fileURLWithPath: $0) }) } label: {
                        Image(systemName: "magnifyingglass").font(.system(size: 12))
                    }
                    .buttonStyle(.plain).foregroundStyle(theme.dim)
                    .help(t(.commonShowInFinder)).accessibilityLabel(t(.commonShowInFinder))
                }
                Text(i.bytes.map { Format.diskBytes($0) } ?? "—").font(.system(size: 11, weight: .medium)).monospacedDigit()
                    .foregroundStyle(theme.dim)
            }
        }
    }

    private func useColor(_ s: DiskUseState) -> Color {
        switch DiskUseRules.side(s) {
        case .inUse: Neon.green
        case .notInUse: Neon.amber
        case .unknown: theme.dim
        }
    }

    // MARK: selection

    private var allItems: [DiskItem] { DiskCategory.allCases.flatMap { groups[$0]?.items ?? [] } }
    private var chosen: [DiskItem] { allItems.filter { ticked.contains($0.id) } }
    private var permanentChosen: [DiskItem] { chosen.filter { $0.category.permanent } }
    private var asks: [DiskAsk] { DiskUseRules.asksAfterFirst(chosen) }

    /// Shows the next question, or removes when none is left.
    private func ask(_ next: DiskAsk?) {
        switch next {
        case .inUse: confirmingInUse = true
        case .permanent: confirmingPermanent = true
        case nil: page.remove(chosen, record: monitor.store)
        }
    }

    private var confirmTitle: String { tf(.diskConfirmTitle, ["size": DiskWords.total(chosen.map(\.bytes))]) }
    private var confirmMessage: String {
        let toTrash = chosen.filter { !$0.category.permanent }.reduce(0) { $0 + ($1.bytes ?? 0) }
        var lines: [String] = []
        if toTrash > 0 { lines.append(tf(.diskConfirmToTrash, ["size": Format.diskBytes(toTrash)])) }
        if chosen.contains(where: { $0.category == .archives }) { lines.append(t(.diskConfirmArchiveDay)) }
        if chosen.contains(where: { $0.category == .oldFiles || $0.category == .ownFolders }) { lines.append(t(.diskConfirmOwnFiles)) }
        if asks.contains(.inUse) { lines.append(t(.diskConfirmSomeInUse)) }
        if !permanentChosen.isEmpty { lines.append(t(.diskConfirmSomePermanent)) }
        return lines.joined(separator: "\n")
    }
    private var permanentTitle: String { t(.diskPermanentTitle) }

    /// T137: the folder picker; each picked folder passes `OwnFolders.refusal` or is named with why it was not added.
    private func pickFolders() {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.allowsMultipleSelection = true
        panel.prompt = t(.diskAdd)
        panel.preventsApplicationTerminationWhenModal = false  // a script's quit (Homebrew's) is not refused for it
        guard panel.runModal() == .OK else { return }
        page.addFolders(panel.urls.map(\.path), record: monitor.store)
    }
}

/// A row inside a grouped list (T139): no surface of its own, the list's card is the surface; a little lighter under
/// the pointer (apple-style: hover darkens or lightens a row by 4-6 %).
private struct DiskRow<Content: View>: View {
    @State private var hover = false
    @ViewBuilder var content: Content
    var body: some View {
        content
            .padding(.horizontal, 14).padding(.vertical, 9)
            .frame(maxWidth: .infinity, alignment: .leading)
            // Concentric with the list's 20 pt corners, 4 pt in.
            .background(Color.white.opacity(hover ? 0.05 : 0), in: RoundedRectangle(cornerRadius: 16, style: .continuous))
            .padding(.horizontal, 4)
            .onHover { hover = $0 }
    }
}

extension DiskCategory {
    /// The SF Symbol beside the category in the left column (T139). Apple platforms only: Windows draws its own icons.
    var symbol: String {
        switch self {
        case .ownFolders: "folder"
        case .derivedData: "hammer"
        case .archives: "archivebox"
        case .simulators: "iphone"
        case .deviceSupport: "cable.connector"
        case .huggingFace: "face.smiling"
        case .aiModels: "brain"
        case .androidEmulators: "apps.iphone"
        case .androidImages: "smartphone"
        case .unrealEngines: "gamecontroller"
        case .pip: "chevron.left.forwardslash.chevron.right"
        case .npm: "shippingbox"
        case .homebrew: "mug"
        case .appCaches: "square.stack.3d.up"
        case .devCaches: "wrench.and.screwdriver"
        case .libraryCaches: "tray.full"
        case .crashReports: "exclamationmark.triangle"
        case .crashSymbols: "text.magnifyingglass"
        case .claudeChats: "bubble.left.and.bubble.right"
        case .renders: "photo.on.rectangle"
        case .snapshots: "clock.arrow.circlepath"
        case .trash: "trash"
        case .oldFiles: "doc.badge.clock"
        }
    }
}

/// The Clean up disk page's scan, ticks and last result. It outlives the page: a page is rebuilt each time the sidebar
/// switches to it, so a 35-s scan kept in the view was thrown away by a look at another page, a removal's "Not removed"
/// lines went with it, and a Scan pressed on return ran beside the old scan still running (T39 section 7).
@MainActor @Observable
final class DiskStore {
    static let shared = DiskStore()
    private(set) var groups: [DiskCategory: DiskGroup] = [:]
    /// Each category as it was last read: one that could not be read since says nothing about his ticks.
    @ObservationIgnored private var lastRead: [DiskCategory: DiskGroup] = [:]
    @ObservationIgnored private var readAt: [DiskCategory: Date] = [:]
    var ticked: Set<String> = []
    private(set) var scanning: DiskCategory?
    private(set) var removing = false
    private(set) var message: String?
    /// What the right column shows (T139); kept here so a look at another page comes back to the same pane.
    var pane: DiskPane = .wholeSSD
    /// Which old-files scan the page holds (T45): Scan runs the quick one; Deep scan replaces it with the deep one, and a
    /// rescan after a removal keeps whichever was shown.
    private(set) var oldFilesDepth: OldFiles.Depth = .quick

    /// Scan / Scan again: every category, old files by the quick scan; `thenDeep` runs the deep one after (`--deep`).
    func scanAll(record: ActivityStore, thenDeep: Bool = false) {
        guard scanning == nil else { return }
        oldFilesDepth = .quick
        var after: (@MainActor () -> Void)?
        if thenDeep { after = { self.scanOldFiles(.deep, record: record) } }
        scan(DiskCategory.allCases, record: record, then: after)
    }

    /// The old-files section alone, by the given scan (the header's Deep scan button, T75).
    func scanOldFiles(_ d: OldFiles.Depth, record: ActivityStore) {
        guard scanning == nil else { return }
        oldFilesDepth = d
        scan([.oldFiles], record: record)
    }

    /// Each category in turn; a scan already running is not started twice. `record` keeps a full scan for the weekly report.
    func scan(_ categories: [DiskCategory], record: ActivityStore, keepMessage: Bool = false, then: (@MainActor () -> Void)? = nil) {
        guard scanning == nil else { return }
        if !keepMessage { message = nil }
        scanning = categories.first
        let depth = oldFilesDepth
        Task {
            for c in categories {
                scanning = c
                let g = await Task.detached(priority: .userInitiated) {
                    c == .oldFiles ? DiskProbe.oldFiles(depth) : DiskProbe.scan(c)
                }.value
                ticked = DiskRules.ticks(ticked, rescanned: g, before: lastRead[c])
                if !g.saysNothing { lastRead[c] = g }
                (groups[c], readAt[c]) = (g, Date())
            }
            scanning = nil
            // A full scan is kept for the weekly report (sizes per category, and what is ticked by default). A partial
            // rescan after a removal is not: its missing categories would read as "shrank to nothing".
            if Set(categories) == Set(DiskCategory.allCases) {
                recordScan(record)
                let tickedAny = groups.values.contains { $0.items.contains { ticked.contains($0.id) } }
                pane = DiskSideRules.paneAfterScan(pane, tickedAny: tickedAny, listed: DiskSideRules.order(groups, scanning: false))
            }
            then?()
        }
    }

    private func recordScan(_ store: ActivityStore) {
        var bytes: [String: UInt64] = [:]
        for (c, g) in groups { if let b = g.bytes { bytes[c.rawValue] = b } }
        // The rebuilt caches the scan ticked by itself (each row's default, T73: the ones not in use), not what the owner
        // has ticked since — the weekly idea names those caches and calls the size regenerable.
        let tickedBytes = groups.values.flatMap(\.items).filter { $0.category.isRebuiltCache && $0.ticked }
            .reduce(UInt64(0)) { $0 + ($1.bytes ?? 0) }
        let rec = DiskScanRecord(t: Date().timeIntervalSince1970, bytes: bytes, tickedBytes: tickedBytes)
        Task { await store.append(rec) }
    }

    /// T137: adds each folder the rules allow, says which were not added and why, then reads Your folders again.
    /// - then: what runs in place of that look.
    func addFolders(_ paths: [String], record: ActivityStore, then: (@MainActor () -> Void)? = nil) {
        guard !removing, scanning == nil else { return }
        scanning = .ownFolders
        Task {
            // Off the window's thread, once for all of them: what the other sections hold is read for it, Ollama's logs too.
            let (refused, own) = await Task.detached(priority: .userInitiated) {
                let offered = OwnFolderList.offeredElsewhere()
                return (paths.compactMap { OwnFolderList.add($0, offered: offered) }, OwnFolderList.ownPlaces())
            }.value
            scanning = nil
            message = refused.isEmpty ? nil : refused.map(\.text).joined(separator: "\n")
            // A large old file inside one of them belongs to that folder's row now: counted twice until the next scan (T206).
            if let listed = groups[.oldFiles]?.items {
                let kept = OldFiles.outside(own, listed)
                groups[.oldFiles]?.items = kept
                ticked.subtract(Set(listed.map(\.id)).subtracting(kept.map(\.id)))
            }
            if let then { then() } else { scan([.ownFolders], record: record, keepMessage: true) }
        }
    }

    /// T137: takes a folder off Your folders; nothing on the disk changes.
    func removeFromList(_ item: DiskItem, record: ActivityStore) {
        guard !removing, scanning == nil, item.category == .ownFolders else { return }
        OwnFolderList.remove(item.target)
        ticked.remove(item.id)
        scan([.ownFolders], record: record)
    }

    func remove(_ items: [DiskItem], record: ActivityStore) {
        guard !removing, scanning == nil else { return }
        removing = true
        let readAt = readAt
        Task {
            let out = await Task.detached(priority: .userInitiated) { DiskProbe.remove(items, readAt: readAt) }.value
            removing = false
            var parts: [String] = []
            if out.movedToTrash > 0 { parts.append(tf(.diskResultMoved, ["size": Format.diskBytes(out.movedToTrash)])) }
            if out.erased > 0 { parts.append(tf(.diskResultFreed, ["size": Format.diskBytes(out.erased)])) }
            if !out.done.isEmpty && out.movedToTrash == 0 && out.erased == 0 { parts.append(labelledText(t(.diskResultRemoved), numberText(out.done.count))) }
            for (heading, stayed) in [(StringKey.diskResultPartly, out.partly), (.diskResultNotRemoved, out.failed)] where !stayed.isEmpty {
                parts.append(t(heading) + "\n" + stayed.map(\.text).joined(separator: "\n"))
            }
            message = parts.joined(separator: "\n")
            ticked.subtract(out.done)
            // The Trash grew with what was just moved; rescan it with the touched categories.
            var again = Set(items.map(\.category))
            again.insert(.trash)
            scan(DiskCategory.allCases.filter(again.contains), record: record, keepMessage: true)
        }
    }
}
