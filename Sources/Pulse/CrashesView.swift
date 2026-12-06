import SwiftUI
import PulseCore
import PulseText
import PulseProbes

/// Steinra's own crashes and the sidebar dot (T81). Lives outside the page: the rail reads `unseen` on every window,
/// and the launch read fills it before the page is ever opened.
@MainActor @Observable
final class CrashWatch {
    static let shared = CrashWatch()
    private(set) var log: Crashes.Log?
    /// false when macOS's folder could not be listed: the list is then only what Steinra saw before.
    private(set) var readable = true
    private(set) var reading = false
    var unseen: Int { log.map(Crashes.unseen) ?? 0 }

    /// Each read's number: the launch read and the page's read may finish in either order; only the newest lands, so
    /// an older launch read can never bring back a dot the opened page has cleared.
    private var generation = 0

    /// At launch and when the page opens or Refresh is pressed.
    func refresh(thenSeen: Bool = false) {
        generation += 1
        let mine = generation
        reading = true
        Task {
            let probe = CrashProbe.shared
            let r = await probe.refresh()
            let final = thenSeen ? await probe.markSeen() : r.log
            guard mine == generation else { return }
            log = final
            readable = r.readable
            reading = false
        }
    }
}

struct CrashesView: View {
    private var watch: CrashWatch { .shared }
    @Environment(\.pulseTheme) private var theme

    var body: some View {
        let now = Date()
        PageScroll {
            VStack(alignment: .leading, spacing: 14) {
                PageHeader(title: PulseSection.crashes.title, subtitle: tf(.crashesSubtitle, ["app": ThisApp.name])) {
                    if watch.reading { ProgressView().controlSize(.small) }
                    PillButton(title: t(.commonRefresh)) { watch.refresh(thenSeen: true) }
                }
                if !watch.readable { note("questionmark.circle", theme.dim, tf(.crashesUnreadable, ["app": ThisApp.name])) }
                if let log = watch.log {
                    if log.records.isEmpty, watch.readable, let since = log.watchingSince {
                        note("checkmark.seal.fill", Neon.green, CrashWords.none(since: since))
                    }
                    ForEach(log.records) { row($0, now: now) }
                }
            }
            .padding(24)
        }
        // Opening the page is seeing it: the sidebar dot goes once this read lands.
        .onAppear { watch.refresh(thenSeen: true) }
    }

    private func note(_ symbol: String, _ color: Color, _ text: String) -> some View {
        HStack(spacing: 8) {
            Image(systemName: symbol).foregroundStyle(color)
            Text(text).font(.system(size: 13, weight: .medium)).foregroundStyle(theme.text)
        }
        .accessibilityElement(children: .combine)
    }

    private func row(_ r: Crashes.Record, now: Date) -> some View {
        let report = CrashProbe.reportURL(r)
        return RowCard {
            HStack(alignment: .top, spacing: 12) {
                Image(systemName: "exclamationmark.octagon.fill").foregroundStyle(Neon.red).frame(width: 22, height: 22)
                VStack(alignment: .leading, spacing: 3) {
                    Text(Format.moment(r.date, from: now) + " · " + CrashWords.part(r.part))
                        .font(.system(size: 13, weight: .semibold)).foregroundStyle(theme.text)
                    Text(CrashWords.facts(r)).font(.system(size: 12)).foregroundStyle(theme.dim).textSelection(.enabled)
                    if report == nil {
                        Text(t(.crashesReportGone)).font(.system(size: 12)).foregroundStyle(theme.dim)
                    }
                }
                .accessibilityElement(children: .combine)
                Spacer(minLength: 12)
                if let report {
                    PillButton(title: t(.commonShowInFinder)) { NSWorkspace.shared.activateFileViewerSelecting([report]) }
                }
                PillButton(title: t(.sidebarReportBug)) {
                    if let url = MainWindow.bugReportURL(crash: Crashes.reportLine(r)) { NSWorkspace.shared.open(url) }
                }
            }
        }
    }
}
