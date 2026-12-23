import AppKit
import SwiftUI
import PulseCore
import PulseText
import PulseProbes

/// The Uninstall page's "Leftovers of removed apps" (T49): folders and settings in ~/Library named after apps that are
/// gone. Nothing moves until the owner ticks and confirms; only `.likely` groups start ticked (DECISIONS 2026-11-20).
struct LeftoversView: View {
    @Environment(\.pulseTheme) private var theme
    @State private var confirming = false
    private var page: LeftoversStore { .shared }

    var body: some View {
        PageScroll {
            VStack(alignment: .leading, spacing: 14) {
                NeonCard {
                    HStack(spacing: 14) {
                        Image(systemName: "tray.full").font(.system(size: 30)).foregroundStyle(Neon.cyan).frame(width: 56)
                        VStack(alignment: .leading, spacing: 3) {
                            Text(t(.lfRowTitle)).font(.system(size: 20, weight: .bold, design: .rounded)).foregroundStyle(theme.text)
                            if page.scanned {
                                Text(tf(.lfCount, ["chosen": numberText(page.ticked.count), "all": numberText(page.found.count),
                                                   "size": Format.diskBytes(page.tickedBytes)]))
                                    .font(.system(size: 12, weight: .medium)).monospacedDigit().foregroundStyle(theme.text)
                            }
                        }
                        Spacer()
                        if page.scanning { ProgressView().controlSize(.small) }
                        PillButton(title: t(.diskScanAgain), kind: .plain) { page.scan() }
                            .disabled(page.scanning || page.removing)
                        PillButton(title: t(.lfMoveButton), kind: .destructive) { confirming = true }
                            .disabled(page.ticked.isEmpty || page.scanning || page.removing)
                    }
                }
                Text(t(.lfIntro))
                    .font(.system(size: 12)).foregroundStyle(theme.dim).fixedSize(horizontal: false, vertical: true)
                if let m = page.message {
                    Text(m).font(.system(size: 12)).foregroundStyle(theme.text).textSelection(.enabled)
                        .padding(12).frame(maxWidth: .infinity, alignment: .leading).pulseSurface(theme, radius: 12)
                }
                if page.scanned, page.found.isEmpty, !page.scanning {
                    Text(t(.lfNone)).font(.system(size: 13)).foregroundStyle(theme.dim)
                }
                ForEach(Orphan.Section.allCases, id: \.self) { section in
                    let rows = page.found.filter { $0.orphan.section == section }
                    if !rows.isEmpty { sectionView(section, rows) }
                }
            }
        }
        .onAppear { if !page.scanned, !page.scanning { page.scan() } }
        .confirmationDialog(tf(.lfConfirmTitle, ["count": numberText(page.ticked.count), "size": Format.diskBytes(page.tickedBytes)]),
                            isPresented: $confirming, titleVisibility: .visible) {
            Button(t(.diskMoveToTrash), role: .destructive) { page.remove() }
            Button(t(.commonCancel), role: .cancel) {}
        } message: {
            Text(t(.unAllToTrash))
        }
    }

    /// A section: its colour, symbol and heading say the same thing three ways, so colour is never the only sign.
    private func sectionView(_ s: Orphan.Section, _ rows: [OrphanProbe.Found]) -> some View {
        let bytes = rows.reduce(0) { $0 + $1.bytes }
        return VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 8) {
                Image(systemName: s.symbol).font(.system(size: 15, weight: .semibold)).foregroundStyle(s.color)
                Text(s.title).font(.system(size: 15, weight: .semibold, design: .rounded)).foregroundStyle(s.color)
                Text(factLine([numberText(rows.count), Format.diskBytes(bytes)]))
                    .font(.system(size: 12, weight: .medium)).monospacedDigit().foregroundStyle(theme.dim)
            }
            .accessibilityElement(children: .combine)
            .accessibilityAddTraits(.isHeader)
            Text(tf(s.bodyKey, ["days": numberText(OrphanRules.quietDays)]))
                .font(.system(size: 11)).foregroundStyle(theme.dim).fixedSize(horizontal: false, vertical: true)
            ForEach(rows) { row($0) }
        }
        .padding(.top, 6)
    }

    private func row(_ f: OrphanProbe.Found) -> some View {
        let on = page.ticked.contains(f.id)
        let kinds = Leftover.Kind.allCases.filter { k in f.orphan.pieces.contains { $0.kind == k } }.map(\.title)
        let section = f.orphan.section
        return RowCard {
            HStack(spacing: 12) {
                if f.orphan.canTick {
                    Button { page.toggle(f.id) } label: {
                        Image(systemName: on ? "checkmark.circle.fill" : "circle").font(.system(size: 17))
                            .foregroundStyle(on ? section.color : theme.dim)
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel(t(on ? .commonSelected : .commonNotSelected))
                    .disabled(page.removing)
                } else {
                    Image(systemName: "lock.fill").font(.system(size: 14)).foregroundStyle(section.color).frame(width: 17)
                        .accessibilityLabel(section.title)
                }
                VStack(alignment: .leading, spacing: 3) {
                    Text(f.orphan.bundleID).font(.system(size: 12, weight: .medium)).foregroundStyle(theme.text)
                        .lineLimit(1).truncationMode(.middle)
                    Text(factLine(kinds + [tf(.lfLastWritten, ["date": Format.day(f.orphan.lastWritten)])]))
                        .font(.system(size: 10)).foregroundStyle(theme.dim).lineLimit(2)
                    if let why = f.orphan.reason.note {
                        Text(why).font(.system(size: 10, weight: .medium)).foregroundStyle(section.color)
                    }
                }
                Spacer()
                if f.bytes > 0 {
                    Text(Format.diskBytes(f.bytes)).font(.system(size: 11, weight: .medium)).monospacedDigit().foregroundStyle(theme.dim)
                }
                // Every piece, selected: they sit in different folders, so Finder may open a window for each.
                Button { NSWorkspace.shared.activateFileViewerSelecting(f.orphan.pieces.map { URL(fileURLWithPath: $0.path) }) } label: {
                    Image(systemName: "magnifyingglass").font(.system(size: 12))
                }
                .buttonStyle(.borderless)
                .help(t(.commonShowInFinder))
                .accessibilityLabel(t(.commonShowInFinder))
            }
        }
        // Every path, on hover: the row names the id, the paths say exactly what moves.
        .help(f.orphan.pieces.map(\.path).joined(separator: "\n"))
    }

}

extension Orphan.Reason {
    /// What the row says about a guess that is not sure.
    var note: String? {
        switch self {
        case .vendorInstalled(let app): tf(.lfVendor, ["app": app])
        case .unproven: t(.unMatchedByName)
        case .running(let program): tf(.diskFactRunning, ["app": program])
        case .startedBy(let job): tf(.lfStartedByWindows, ["name": job])
        case .likely, .recentlyWritten: nil
        }
    }
}

extension Orphan.Section {
    /// Green: not used. Amber: check first. Red: in use, locked (owner's own suggestion: "red").
    var color: Color {
        switch self {
        case .unused: Neon.green
        case .check: Neon.amber
        case .inUse: Neon.red
        }
    }
    var symbol: String {
        switch self {
        case .unused: "checkmark.seal.fill"
        case .check: "exclamationmark.triangle.fill"
        case .inUse: "lock.fill"
        }
    }
    var title: String {
        switch self {
        case .unused: t(.lfSectionUnused)
        case .check: t(.lfSectionCheck)
        case .inUse: t(.lfSectionInUse)
        }
    }
    var bodyKey: StringKey {
        switch self {
        case .unused: .lfSectionUnusedBody
        case .check: .lfSectionCheckBody
        case .inUse: .lfSectionInUseBody
        }
    }
}

/// The leftovers list, its ticks and the last result. It outlives the page, as `UninstallStore` does: the sidebar
/// rebuilds a page on every visit, and a scan of ~/Library takes seconds.
@MainActor @Observable
final class LeftoversStore {
    static let shared = LeftoversStore()
    private(set) var found: [OrphanProbe.Found] = []
    private(set) var ticked: Set<String> = []
    private(set) var scanning = false
    private(set) var removing = false
    private(set) var scanned = false
    private(set) var message: String?

    var tickedBytes: UInt64 { found.filter { ticked.contains($0.id) }.reduce(0) { $0 + $1.bytes } }

    func toggle(_ id: String) {
        guard !removing, found.first(where: { $0.id == id })?.orphan.canTick == true else { return }
        if ticked.contains(id) { ticked.remove(id) } else { ticked.insert(id) }
    }

    /// `keepTicks`: after a removal, the owner's own ticks stay on the groups still there.
    func scan(keepTicks: Bool = false) {
        guard !scanning else { return }
        scanning = true
        if !keepTicks { message = nil }
        Task {
            let f = await Task.detached(priority: .userInitiated) { OrphanProbe.scan() }.value
            ticked = keepTicks ? OrphanRules.ticks(ticked, before: found.map(\.orphan), now: f.map(\.orphan))
                               : Set(f.filter { $0.orphan.tickedByDefault }.map(\.id))
            found = f
            scanning = false
            scanned = true
        }
    }

    func remove() {
        guard !removing, !scanning else { return }
        let chosen = found.filter { ticked.contains($0.id) }.map(\.orphan)
        removing = true
        Task {
            let r = await Task.detached(priority: .userInitiated) { OrphanProbe.remove(chosen) }.value
            removing = false
            var text = tf(.lfResult, ["moved": numberText(r.moved)])
            if !r.kept.isEmpty { text += " " + tf(.lfKept, ["ids": r.kept.joined(separator: ", ")]) }
            if !r.changed.isEmpty { text += " " + tf(.diskProblemTouchedSinceScan, ["path": r.changed.joined(separator: ", ")]) }
            if !r.failed.isEmpty { text += " " + tf(.unNotMoved, ["paths": r.failed.joined(separator: ", ")]) }
            message = text
            // What is still on the disk, read again: a group the owner left unticked, or a piece that would not move.
            scan(keepTicks: true)
        }
    }
}
