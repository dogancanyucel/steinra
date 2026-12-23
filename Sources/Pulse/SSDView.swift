import AppKit
import SwiftUI
import PulseCore
import PulseProbes
import PulseText

/// T138: the top of Clean up disk - the whole startup SSD. The volume's own sizes show at once; Measure whole SSD walks
/// every folder (about a minute) and splits macOS, the apps, the owner's folders and System Data into rows that each say
/// what frees them. It removes nothing; the sections below are where things go.
struct SSDView: View {
    @Environment(\.pulseTheme) private var theme
    private var page: SSDStore { .shared }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            summary
            ForEach(page.sections) { s in
                header(s)
                ForEach(s.lines) { row($0) }
            }
        }
        .onAppear {
            page.refresh()
            // `--ssd` starts the measurement at launch, so the agent can see the filled view without a click.
            if CommandLine.arguments.contains("--ssd"), page.measure == nil { page.start() }
        }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
            // The owner turns Full Disk Access on in System Settings and comes back: read it again.
            page.refresh()
        }
    }

    private var summary: some View {
        NeonCard {
            VStack(alignment: .leading, spacing: 10) {
                HStack(spacing: 8) {
                    Eyebrow(text: t(.ssdTitle))
                    Spacer()
                    if page.access == true { StateChip(text: t(.ssdAccessOn), color: Neon.green) }
                }
                if let v = page.volume {
                    Text(SSDWords.usage(v)).font(.system(size: 20, weight: .bold, design: .rounded)).monospacedDigit()
                        .foregroundStyle(theme.text)
                    if let p = v.purgeable, p > 0 {
                        Text(tf(.ssdPurgeable, ["size": Format.diskBytes(p)])).font(.system(size: 11)).foregroundStyle(theme.dim)
                    }
                    // After a measurement both speak of the disk as it was then, as the rows do; the line above is now.
                    bar(page.measuredVolume ?? v)
                    legend(page.measuredVolume ?? v)
                }
                if page.access == false { accessOff }
                HStack(spacing: 10) {
                    if page.measuring {
                        ProgressView().controlSize(.small)
                        Text(t(.ssdMeasuring) + " " + labelledText(t(.ssdFiles), numberText(page.files)))
                            .font(.system(size: 11)).monospacedDigit().foregroundStyle(theme.dim)
                    } else {
                        PillButton(title: page.measure == nil ? t(.ssdMeasure) : t(.ssdMeasureAgain), kind: .prominent) { page.start() }
                        if let m = page.measure {
                            Text(factLine([labelledText(t(.ssdFiles), numberText(m.files)), tf(.ssdMeasuredIn, ["time": Format.duration(m.seconds)]), page.measuredAt.map { Format.moment($0) }]))
                                .font(.system(size: 11)).monospacedDigit().foregroundStyle(theme.dim)
                        }
                    }
                }
                if page.measure == nil && !page.measuring {
                    Text(t(.ssdIntro)).font(.system(size: 11)).foregroundStyle(theme.dim).fixedSize(horizontal: false, vertical: true)
                }
            }
        }
    }

    private var accessOff: some View {
        VStack(alignment: .leading, spacing: 6) {
            Label(t(.ssdAccessOffTitle), systemImage: "lock").font(.system(size: 12, weight: .semibold)).foregroundStyle(Neon.amber)
            Text(SSDWords.accessOff(granted: page.granted, home: NSHomeDirectory())).font(.system(size: 11)).foregroundStyle(theme.dim)
                .fixedSize(horizontal: false, vertical: true)
            PillButton(title: t(.ssdAccessOpen)) { NSWorkspace.shared.open(SSDProbe.fullDiskAccessSettings) }
        }
        .padding(12).frame(maxWidth: .infinity, alignment: .leading)
        .background(Neon.amber.opacity(0.08), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
    }

    // MARK: the bar - still, no animation (owner 2026-11-29: Steinra draws every page still)

    private struct Segment: Identifiable { let id: String; let title: String; let bytes: UInt64; let color: Color }

    private func segments(_ v: SSDVolume) -> [Segment] {
        var out: [Segment] = []
        if page.sections.isEmpty {
            // Before a measurement only macOS is known apart; the rest of the used space is one unnamed part.
            out.append(Segment(id: "macOS", title: SSDGroup.macOS.title, bytes: v.macOS, color: Self.color(.macOS)))
            out.append(Segment(id: "used", title: "", bytes: v.dataUsed + v.swapUsed, color: theme.dim.opacity(0.6)))
        } else {
            for s in page.sections { out.append(Segment(id: s.id, title: s.group.title, bytes: s.lines.compactMap(\.bytes).reduce(0, +), color: Self.color(s.group))) }
            // Folders closed without Full Disk Access: their size is known only together with what no folder shows.
            if let m = page.measure, !m.needsAccess.isEmpty {
                out.append(Segment(id: "closed", title: t(.ssdNeedsAccess), bytes: SSDRules.remainder(volume: v, measure: m), color: Neon.amber))
            }
        }
        out.append(Segment(id: "free", title: t(.ssdFreeLegend), bytes: v.free, color: Neon.track))
        return out.filter { $0.bytes > 0 }
    }

    private func bar(_ v: SSDVolume) -> some View {
        let parts = segments(v)
        let total = max(1, parts.reduce(UInt64(0)) { $0 + $1.bytes })
        return GeometryReader { geo in
            HStack(spacing: 2) {
                ForEach(parts) { p in
                    Rectangle().fill(p.color).frame(width: max(2, (geo.size.width - CGFloat(parts.count * 2)) * CGFloat(Double(p.bytes) / Double(total))))
                }
            }
        }
        .frame(height: 10)
        .clipShape(Capsule())
        .accessibilityElement()
        .accessibilityLabel(parts.filter { !$0.title.isEmpty }.map { $0.title + " " + Format.diskBytes($0.bytes) }.joined(separator: ", "))
    }

    private func legend(_ v: SSDVolume) -> some View {
        FlowRow {
            ForEach(segments(v).filter { !$0.title.isEmpty }) { p in
                HStack(spacing: 5) {
                    Circle().fill(p.color).frame(width: 7, height: 7)
                    Text(p.title + " " + Format.diskBytes(p.bytes)).font(.system(size: 10)).monospacedDigit().foregroundStyle(theme.dim)
                }
            }
        }
    }

    static func color(_ g: SSDGroup) -> Color {
        switch g {
        case .macOS: Color.gray
        case .applications: Neon.cyan
        case .home: Color.blue
        case .library: Color.purple
        case .shared: Neon.green
        case .systemData: Color.pink
        }
    }

    // MARK: sections and rows

    private func header(_ s: SSDSection) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Circle().fill(Self.color(s.group)).frame(width: 8, height: 8)
                Text(s.group.title).font(.system(size: 15, weight: .semibold, design: .rounded)).foregroundStyle(theme.text)
                Spacer()
                Text(s.bytes.map { Format.diskBytes($0) } ?? t(.ssdNeedsAccess)).font(.system(size: 12, weight: .medium))
                    .monospacedDigit().foregroundStyle(theme.dim)
            }
            Text(s.group.note).font(.system(size: 11)).foregroundStyle(theme.dim).fixedSize(horizontal: false, vertical: true)
        }
        .padding(.top, 14)
    }

    private func row(_ l: SSDLine) -> some View {
        RowCard {
            HStack(spacing: 12) {
                VStack(alignment: .leading, spacing: 3) {
                    Text(l.row.title).font(.system(size: 12)).foregroundStyle(theme.text).lineLimit(1).truncationMode(.middle)
                    if let n = l.row.note {
                        Text(n).font(.system(size: 10)).foregroundStyle(theme.dim).fixedSize(horizontal: false, vertical: true)
                    }
                    if l.state == .partly {
                        Text(t(.ssdPartly)).font(.system(size: 10, weight: .medium)).foregroundStyle(Neon.amber)
                    }
                }
                Spacer()
                if let p = l.path {
                    Button { NSWorkspace.shared.activateFileViewerSelecting([URL(fileURLWithPath: p)]) } label: {
                        Image(systemName: "magnifyingglass").font(.system(size: 12))
                    }
                    .buttonStyle(.plain).foregroundStyle(theme.dim)
                    .help(t(.commonShowInFinder)).accessibilityLabel(t(.commonShowInFinder))
                }
                if l.state == .needsAccess {
                    StateChip(text: t(.ssdNeedsAccess), color: Neon.amber)
                } else {
                    Text(SSDWords.size(l)).font(.system(size: 11, weight: .medium)).monospacedDigit().foregroundStyle(theme.dim)
                }
            }
        }
    }
}

/// The whole-SSD view's state; it outlives the page like `DiskStore`, so a minute's measurement survives a look at
/// another page and is never run twice at once.
@MainActor @Observable
final class SSDStore {
    static let shared = SSDStore()
    private(set) var volume: SSDVolume?
    private(set) var access: Bool?
    /// `SSDProbe.grantedFolders`.
    private(set) var granted: Set<String> = []
    private(set) var measure: SSDMeasure?
    /// The volume as it was measured, and when: rows of then beside today's free space added up to more than the disk (T206).
    private(set) var measuredVolume: SSDVolume?
    private(set) var measuredAt: Date?
    private(set) var sections: [SSDSection] = []
    private(set) var measuring = false
    private(set) var files = 0

    /// The volume's sizes and Full Disk Access, read again (one statfs and one open each; no walk).
    func refresh() {
        volume = SSDProbe.volume()
        access = SSDProbe.fullDiskAccess()
        // Asks macOS's privacy service, about 10 ms a folder: not on the main thread.
        Task { granted = await Task.detached { SSDProbe.grantedFolders() }.value }
    }

    func start() {
        guard !measuring else { return }
        refresh()
        measuring = true
        files = 0
        let access = self.access == true
        Task {
            let m = await Task.detached(priority: .userInitiated) {
                SSDProbe.measure(fullDiskAccess: access, granted: SSDProbe.grantedFolders()) { n in Task { @MainActor in SSDStore.shared.files = n } }
            }.value
            measuring = false
            refresh()
            guard let v = volume else { return }
            measure = m
            (measuredVolume, measuredAt) = (v, Date())
            sections = SSDRules.sections(volume: v, measure: m, home: NSHomeDirectory())
        }
    }
}
