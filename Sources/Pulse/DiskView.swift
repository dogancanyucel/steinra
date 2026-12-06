import AppKit
import SwiftUI
import PulseCore
import PulseProbes
import PulseText

/// M4 disk cleanup: scan on demand, see what each category is and what deleting it costs, tick, confirm. Everything
/// that can go to the Trash goes there; what cannot (simulators, snapshots, emptying the Trash) asks a second time.
struct DiskView: View {
    @Environment(\.pulseTheme) private var theme
    @Environment(Monitor.self) private var monitor
    @State private var confirming = false
    @State private var confirmingPermanent = false
    private var page: DiskStore { .shared }
    private var groups: [DiskCategory: DiskGroup] { page.groups }
    private var ticked: Set<String> { get { page.ticked } nonmutating set { page.ticked = newValue } }
    private var scanning: DiskCategory? { page.scanning }
    private var removing: Bool { page.removing }
    private var message: String? { page.message }

    var body: some View {
        GeometryReader { geo in
            VStack(alignment: .leading, spacing: 18) {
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
                                }
                            }
                        }
                        .disabled(removing)
                    }
                }
                if groups.isEmpty && scanning == nil { intro } else { results }
            }
            .padding(24)
            .frame(width: geo.size.width, height: geo.size.height, alignment: .topLeading)
        }
        // `--open disk --scan` starts the read-only scan at launch, so the filled page can be seen without a click (the
        // agent cannot click inside Pulse — LESSONS 2026-11-13). It never removes anything.
        // `--deep` adds T45's deep old-files scan after it.
        .onAppear {
            guard groups.isEmpty, scanning == nil, CommandLine.arguments.contains("--scan") else { return }
            page.scanAll(record: monitor.store, thenDeep: CommandLine.arguments.contains("--deep"))
        }
        .confirmationDialog(confirmTitle, isPresented: $confirming, titleVisibility: .visible) {
            Button(permanentChosen.isEmpty ? t(.diskMoveToTrash) : t(.commonContinue), role: .destructive) {
                if permanentChosen.isEmpty { page.remove(chosen, record: monitor.store) } else { confirmingPermanent = true }
            }
            Button(t(.commonCancel), role: .cancel) {}
        } message: { Text(confirmMessage) }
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
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .pulseSurface(theme, radius: 18)
    }

    private var results: some View {
        PageScroll {
            // Lazy: a full scan lists over a hundred rows, and only the visible ones need views.
            LazyVStack(alignment: .leading, spacing: 8) {
                NeonCard {
                    HStack(spacing: 14) {
                        VStack(alignment: .leading, spacing: 3) {
                            Eyebrow(text: t(.diskSelected))
                            Text(labelledText(t(.diskItems), numberText(chosen.count)) + " · " + DiskWords.total(chosen.map(\.bytes)))
                                .font(.system(size: 20, weight: .bold, design: .rounded)).monospacedDigit().foregroundStyle(theme.text)
                            Text(tf(.diskSelectedNote, ["found": DiskWords.total(allItems.map(\.bytes))]))
                                .font(.system(size: 11)).foregroundStyle(theme.dim)
                            // T73: what of the found total is still used, so the headline is not one number.
                            if !allItems.isEmpty {
                                Text(DiskWords.split(allItems)).font(.system(size: 11, weight: .medium)).monospacedDigit()
                                    .foregroundStyle(theme.text)
                            }
                        }
                        Spacer()
                        if removing { ProgressView().controlSize(.small) }
                        PillButton(title: t(.diskCleanUpSelected), kind: .destructive) { confirming = true }
                            .disabled(chosen.isEmpty || removing || scanning != nil)
                    }
                }
                if let m = message {
                    Text(m).font(.system(size: 12)).foregroundStyle(theme.text).textSelection(.enabled)
                        .padding(12).frame(maxWidth: .infinity, alignment: .leading).pulseSurface(theme, radius: 12)
                }
                ForEach(DiskCategory.allCases) { c in
                    if let g = groups[c] {
                        sectionHeader(g)
                        ForEach(g.items) { row($0) }
                    }
                }
            }
        }
    }

    private func sectionHeader(_ g: DiskGroup) -> some View {
        let c = g.category
        let ids = Set(g.items.map(\.id))
        let all = !ids.isEmpty && ids.isSubset(of: ticked)
        return VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .firstTextBaseline, spacing: 10) {
                Text(c.title).font(.system(size: 15, weight: .semibold, design: .rounded)).foregroundStyle(theme.text)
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
            Text(sentencesText([c.what, c.consequence])).font(.system(size: 11)).foregroundStyle(theme.dim)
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
        .padding(.top, 14)
    }

    private func row(_ i: DiskItem) -> some View {
        let on = ticked.contains(i.id)
        return RowCard {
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
                // The owner's own file: one look in Finder before ticking it (T45).
                if i.category == .oldFiles {
                    Button { NSWorkspace.shared.activateFileViewerSelecting([URL(fileURLWithPath: i.target)]) } label: {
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

    private var confirmTitle: String { tf(.diskConfirmTitle, ["size": DiskWords.total(chosen.map(\.bytes))]) }
    private var confirmMessage: String {
        let toTrash = chosen.filter { !$0.category.permanent }.reduce(0) { $0 + ($1.bytes ?? 0) }
        var lines: [String] = []
        if toTrash > 0 { lines.append(tf(.diskConfirmToTrash, ["size": Format.diskBytes(toTrash)])) }
        if chosen.contains(where: { $0.category == .archives }) { lines.append(t(.diskConfirmArchiveDay)) }
        if chosen.contains(where: { $0.category == .oldFiles }) { lines.append(t(.diskConfirmOwnFiles)) }
        if !permanentChosen.isEmpty { lines.append(t(.diskConfirmSomePermanent)) }
        return lines.joined(separator: "\n")
    }
    private var permanentTitle: String { t(.diskPermanentTitle) }
}

/// The Clean up disk page's scan, ticks and last result. It outlives the page: a page is rebuilt each time the sidebar
/// switches to it, so a 35-s scan kept in the view was thrown away by a look at another page, a removal's "Not removed"
/// lines went with it, and a Scan pressed on return ran beside the old scan still running (T39 section 7).
@MainActor @Observable
final class DiskStore {
    static let shared = DiskStore()
    private(set) var groups: [DiskCategory: DiskGroup] = [:]
    var ticked: Set<String> = []
    private(set) var scanning: DiskCategory?
    private(set) var removing = false
    private(set) var message: String?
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
                ticked = DiskRules.ticks(ticked, rescanned: g, seenBefore: Set(groups[c]?.items.map(\.id) ?? []))
                groups[c] = g
            }
            scanning = nil
            // A full scan is kept for the weekly report (sizes per category, and what is ticked by default). A partial
            // rescan after a removal is not: its missing categories would read as "shrank to nothing".
            if Set(categories) == Set(DiskCategory.allCases) { recordScan(record) }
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

    func remove(_ items: [DiskItem], record: ActivityStore) {
        guard !removing, scanning == nil else { return }
        removing = true
        Task {
            let out = await Task.detached(priority: .userInitiated) { DiskProbe.remove(items) }.value
            removing = false
            var parts: [String] = []
            if out.movedToTrash > 0 { parts.append(tf(.diskResultMoved, ["size": Format.diskBytes(out.movedToTrash)])) }
            if out.erased > 0 { parts.append(tf(.diskResultFreed, ["size": Format.diskBytes(out.erased)])) }
            if !out.done.isEmpty && out.movedToTrash == 0 && out.erased == 0 { parts.append(labelledText(t(.diskResultRemoved), numberText(out.done.count))) }
            if !out.failed.isEmpty { parts.append(t(.diskResultNotRemoved) + "\n" + out.failed.map(\.text).joined(separator: "\n")) }
            message = parts.joined(separator: "\n")
            ticked.subtract(out.done)
            // The Trash grew with what was just moved; rescan it with the touched categories.
            var again = Set(items.map(\.category))
            again.insert(.trash)
            scan(DiskCategory.allCases.filter(again.contains), record: record, keepMessage: true)
        }
    }
}
