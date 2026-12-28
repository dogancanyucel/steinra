import AppKit
import SwiftUI
import PulseCore
import PulseText
import PulseProbes

/// M5: the alerts of the last 7 days and the weekly report — memory, disk, and numbered ideas the owner
/// ticks. Built from what Pulse recorded on this Mac; nothing leaves it, and a tick changes nothing by itself.
struct ReportView: View {
    @Environment(Monitor.self) private var monitor
    @Environment(\.pulseTheme) private var theme
    @State private var report: WeeklyReport?
    @State private var ticked: Set<String> = []
    /// How many ticks he pressed: a read begun before the last one does not know it, and its ticks are not taken.
    @State private var tickEdits = 0
    /// The last tick's save. The next one waits for it: a tick and its undo land in the order pressed.
    @State private var tickSave: Task<Void, Never>?
    @State private var loading = false
    @State private var savedURL: URL?
    /// The last week with a saved report, while this one has none: Sunday's, told of by a notification that opens this page, could be
    /// reached from no page from Monday on (T206).
    @State private var earlier: (week: String, url: URL)?
    @State private var showsAllAlerts = false
    private static let alertsShown = 20
    private var failed: FailedSave { .shared }

    private var week: String { WeeklyReport.weekID(report?.to ?? Date()) }

    var body: some View {
        PageScroll {
            VStack(alignment: .leading, spacing: 18) {
                PageHeader(title: PulseSection.report.title, subtitle: tf(.reportPageSubtitle, ["app": ThisApp.name])) {
                    HStack(spacing: 8) {
                        if loading { ProgressView().controlSize(.small) }
                        PillButton(title: t(.commonRefresh)) { load() }.disabled(loading)
                        PillButton(title: t(.reportSaveAsFile), kind: .prominent) { save() }.disabled(report == nil)
                    }
                }
                if monitor.notifier.permission == .denied || monitor.notifier.permission == .notAsked { permissionCard }
                alertsCard
                if let r = report { reportBody(r) }
            }
            .padding(24)
        }
        .onAppear { load() }
        .task { await monitor.notifier.refresh() }
    }

    // MARK: alerts

    private var permissionCard: some View {
        NeonCard {
            HStack(alignment: .top, spacing: 12) {
                Image(systemName: "bell.slash").font(.system(size: 18)).foregroundStyle(Neon.amber)
                // Undetermined is two states since T61: macOS's prompt is showing (asked this run), or nobody asked
                // yet (the first run's alerts step was skipped) — then the button asks, as System Settings cannot.
                let undetermined = monitor.notifier.permission == .notAsked
                let waiting = undetermined && monitor.notifier.asked
                VStack(alignment: .leading, spacing: 4) {
                    Text(tf(waiting ? .notifyWaitingTitle : .notifyOffTitle, ["app": ThisApp.name]))
                        .font(.system(size: 14, weight: .semibold)).foregroundStyle(theme.text)
                    if !undetermined || waiting {
                        Text(tf(waiting ? .notifyWaitingBody : .notifyOffBody, ["app": ThisApp.name]))
                            .font(.system(size: 12)).foregroundStyle(theme.dim).fixedSize(horizontal: false, vertical: true)
                    }
                }
                Spacer()
                if undetermined && !waiting {
                    PillButton(title: t(.welcomeAlertsAllow), kind: .prominent) { Task { await monitor.notifier.ask() } }
                } else {
                    PillButton(title: t(.commonOpenSettings)) {
                        if let url = Notifier.settingsURL { NSWorkspace.shared.open(url) }
                    }
                }
            }
        }
    }

    private var alertsCard: some View {
        NeonCard {
            VStack(alignment: .leading, spacing: 10) {
                Eyebrow(text: t(.reportAlertsWeek))
                // Filtered here too: the list is trimmed only when an alert arrives, and Pulse runs for weeks.
                let recent = AlertEngine.lastWeek(monitor.alerts, now: Date())
                if recent.isEmpty {
                    Text(tf(.reportNoAlertExplained, [
                        "app": ThisApp.name, "red": Format.duration(AlertEngine.redSeconds),
                        "disk": percentText(Int(AlertEngine.diskFreeFraction * 100)),
                        "factor": AlertEngine.jobTimeFactor.formatted(.number.locale(Language.current.locale)) + "×"]))
                        .font(.system(size: 12)).foregroundStyle(theme.dim).fixedSize(horizontal: false, vertical: true)
                }
                ForEach(showsAllAlerts ? recent[...] : recent.prefix(Self.alertsShown)) { a in
                    HStack(alignment: .top, spacing: 10) {
                        Image(systemName: symbol(a.kind)).font(.system(size: 14)).foregroundStyle(color(a.kind)).frame(width: 20)
                        VStack(alignment: .leading, spacing: 2) {
                            Text(a.titleText).font(.system(size: 13, weight: .semibold)).foregroundStyle(theme.text)
                            Text(a.bodyText).font(.system(size: 12)).foregroundStyle(theme.dim).fixedSize(horizontal: false, vertical: true)
                        }
                        Spacer()
                        Text(a.time, format: .relative(presentation: .named)).font(.system(size: 11)).foregroundStyle(theme.dim)
                    }
                    .accessibilityElement(children: .combine)
                }
                if !showsAllAlerts, recent.count > Self.alertsShown {
                    PillButton(title: "+" + numberText(recent.count - Self.alertsShown)) { showsAllAlerts = true }
                }
            }
        }
    }

    private func symbol(_ k: AlertKind) -> String {
        switch k {
        case .pressure: "memorychip"
        case .disk: "internaldrive"
        case .jobMemory: "hourglass"
        case .jobTime: "timer"
        case .leak: "arrow.up.right"
        case .timedJob: "clock"
        case .stuckReporter: "exclamationmark.arrow.circlepath"
        case .memoryWait: "clock.badge.exclamationmark"
        case .systemCrash: "bolt.trianglebadge.exclamationmark"
        case .selftest: "checkmark.seal"
        }
    }

    private func color(_ k: AlertKind) -> Color { k == .selftest ? Neon.cyan : (k == .disk || k == .leak || k == .stuckReporter || k == .memoryWait ? Neon.amber : Neon.red) }

    // MARK: report

    /// A card holding one sentence under its eyebrow: battery (T32) and chip heat (T94).
    private func lineCard(_ eyebrow: String, _ line: String) -> some View {
        NeonCard {
            VStack(alignment: .leading, spacing: 8) {
                Eyebrow(text: eyebrow)
                Text(line).font(.system(size: 13)).foregroundStyle(theme.text).fixedSize(horizontal: false, vertical: true)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    @ViewBuilder private func reportBody(_ r: WeeklyReport) -> some View {
        Text(tf(.reportWeekLine, ["week": WeeklyReport.weekID(r.to), "recorded": Format.minutes(r.minutes),
                                  "total": Format.duration(Double(WeeklyReport.windowDays) * 86_400)]))
            .font(.system(size: 12)).foregroundStyle(theme.dim)
        if let earlier {
            HStack(spacing: 8) {
                Text(tf(.notifyReportTitle, ["week": earlier.week])).font(.system(size: 12)).foregroundStyle(theme.text)
                PillButton(title: t(.commonShowInFinder)) { NSWorkspace.shared.activateFileViewerSelecting([earlier.url]) }
            }
        }
        TileRow {
            StatTile(value: gb(r.memory.p95UsedGB), label: t(.reportTileMemory), color: Neon.cyan)
            StatTile(value: gb(r.memory.maxSwapGB), label: t(.reportTileSwap), color: Neon.amber)
            // No minute read yet is "—", not "0 min": nothing recorded is not a calm week.
            StatTile(value: r.memory.pressureMinutes == 0 ? "—" : Format.minutes(r.memory.redMinutes),
                     label: t(.reportTilePressure), color: Neon.red)
            StatTile(value: r.disk.freeGB.map { Format.gigabytes($0, digits: 0) } ?? "—", label: t(.reportTileDiskFree), color: Neon.green)
        }
        LazyVGrid(columns: [GridItem(.adaptive(minimum: 320), spacing: 12, alignment: .top)], alignment: .leading, spacing: 12) {
            groupsCard(r)
            diskCard(r)
            if let line = r.batteryText { lineCard(t(.cardBattery), line) }
            if let line = r.heatText { lineCard(t(.cardSoC), line) }
        }
        ideasCard(r)
        ForEach(r.notes.map(\.text), id: \.self) { n in
            Label(n, systemImage: "info.circle").font(.system(size: 12)).foregroundStyle(theme.dim)
        }
        if let last = failed.last, last.week == week {
            Text(tf(.reportNotSaved, ["reason": last.why])).font(.system(size: 11)).foregroundStyle(Neon.amber)
        }
        if let url = savedURL {
            HStack(spacing: 8) {
                Text(tf(.reportSavedTo, ["path": url.path(percentEncoded: false)])).font(.system(size: 11)).foregroundStyle(theme.dim).lineLimit(1).truncationMode(.middle)
                PillButton(title: t(.commonShowInFinder)) { NSWorkspace.shared.activateFileViewerSelecting([url]) }
            }
        }
    }

    private func gb(_ v: Double?) -> String { v.map { Format.gigabytes($0) } ?? "—" }

    private func groupsCard(_ r: WeeklyReport) -> some View {
        NeonCard {
            VStack(alignment: .leading, spacing: 8) {
                Eyebrow(text: t(.reportGroupsCard))
                if r.groups.isEmpty { dim(tf(.reportGroupsNotYet, ["app": ThisApp.name])) }
                ForEach(r.groups.prefix(6), id: \.group) { g in
                    line(g.group.title, Format.gigabytes(g.p95GB), tf(.reportMax, ["size": Format.gigabytes(g.maxGB)]))
                }
            }
        }
    }

    private func diskCard(_ r: WeeklyReport) -> some View {
        NeonCard {
            VStack(alignment: .leading, spacing: 8) {
                Eyebrow(text: t(.reportDisk))
                if let gr = r.disk.usedGrowthGB, let period = r.diskGrowthPeriod {
                    let label: String = switch period {
                    case .thisWeek: t(.reportUsedSpaceWeek)
                    case .overTheLast(let s), .recorded(let s): tf(.reportUsedSpaceSpan, ["time": Format.duration(s)])
                    }
                    line(label, (gr >= 0 ? "+" : "−") + Format.gigabytes(abs(gr)), "")
                }
                if let s = r.disk.lastScan {
                    dim(tf(.reportLastScanAt, ["date": Date(timeIntervalSince1970: s.t)
                        .formatted(Date.FormatStyle(date: .abbreviated, time: .shortened).locale(Language.current.interfaceLocale))]))
                    ForEach(s.bytes.sorted { $0.value > $1.value }.prefix(5), id: \.key) { k, v in
                        let delta = r.disk.scanGrowth[k].map { $0 == 0 ? "" : ($0 > 0 ? "+" : "−") + Format.diskBytes(UInt64(abs($0))) } ?? ""
                        line(DiskCategory(rawValue: k)?.title ?? k, Format.diskBytes(v), delta)
                    }
                } else {
                    dim(r.noScanText)
                }
            }
        }
    }

    private func ideasCard(_ r: WeeklyReport) -> some View {
        NeonCard {
            VStack(alignment: .leading, spacing: 12) {
                Eyebrow(text: t(.reportIdeasCard))
                if r.ideas.isEmpty { dim(r.noIdeaText) }
                ForEach(Array(r.ideas.enumerated()), id: \.element.id) { n, i in
                    Toggle(isOn: Binding(get: { ticked.contains(i.id) }, set: { on in setTick(i.id, on) })) {
                        VStack(alignment: .leading, spacing: 3) {
                            HStack(spacing: 6) {
                                Text(numberText(n + 1) + ". " + i.what).font(.system(size: 13, weight: .semibold)).foregroundStyle(theme.text)
                                if i.recommend { StateChip(text: t(.reportRecommended), color: Neon.green) }
                            }
                            Text(labelledText(capitalisedLabel(.ideaGain), i.gain)).font(.system(size: 12)).foregroundStyle(theme.text)
                            Text(factLine([labelledText(capitalisedLabel(.ideaCost), i.cost), labelledText(capitalisedLabel(.ideaEffort), i.effort)])).font(.system(size: 12)).foregroundStyle(theme.dim)
                            Text(labelledText(t(.reportAgainstIt), i.counter)).font(.system(size: 12)).italic().foregroundStyle(theme.dim)
                        }
                        .fixedSize(horizontal: false, vertical: true)
                    }
                    .toggleStyle(.checkbox)
                }
            }
        }
    }

    /// The least a title keeps beside its figures: the longest word of any language's titles (Georgian's 122 pt). Where the
    /// figures leave less, they stand under it; beside, two languages' titles were broken inside a word (T196).
    private static let titleRoom: CGFloat = 124

    private func line(_ a: String, _ b: String, _ c: String) -> some View {
        let title = Text(a).font(.system(size: 13)).foregroundStyle(theme.text).fixedSize(horizontal: false, vertical: true)
        let figures = HStack {
            Text(c).font(.system(size: 11)).foregroundStyle(theme.dim).fixedSize()
            Text(b).font(.system(size: 13, weight: .semibold, design: .rounded)).monospacedDigit().foregroundStyle(theme.text).fixedSize()
        }
        return ViewThatFits(in: .horizontal) {
            HStack {
                title.frame(idealWidth: Self.titleRoom, maxWidth: .infinity, alignment: .leading)
                figures
            }
            VStack(alignment: .leading, spacing: 2) {
                title
                figures.frame(maxWidth: .infinity, alignment: .trailing)
            }
        }
    }

    /// "gain" as a line's first word, "Gain": the Markdown writes the label mid-line, the page starts a line with it.
    private func capitalisedLabel(_ key: StringKey) -> String {
        let s = t(key)
        return s.prefix(1).uppercased(with: Language.current.locale) + s.dropFirst()
    }

    private func dim(_ s: String) -> some View {
        Text(s).font(.system(size: 12)).foregroundStyle(theme.dim).fixedSize(horizontal: false, vertical: true)
    }

    // MARK: actions

    private func load() {
        loading = true
        let began = tickEdits
        Task {
            let r = await monitor.makeReport()
            let store = monitor.store, w = WeeklyReport.weekID(r.to)
            let kept = await store.ticked(w)
            if tickEdits == began || report.map({ WeeklyReport.weekID($0.to) }) != w { ticked = kept }
            // The week's file, read from disk: the line used to live only in this view, so a look at another page lost
            // it, and Sunday's automatic file never showed here (T39 section 4).
            // After a Save that failed only one written since counts: "not saved" stood beside "Saved to" once Sunday's own was there (the laptop's T223, E11), and gone with an older
            // file it left "Saved to" alone, of a file without what he had just ticked.
            let url = await store.reportURL(w), last = await store.lastReport(before: w)
            let lastURL = if let last { await store.reportURL(last) } else { nil as URL? }
            let before = failed.last
            // And one that failed while this was asked: the answer is of the older file. Nothing is awaited after it: a Save
            // that failed in between had "Saved to" beside its "not saved", one that went the last week's file offered beside its own (T246).
            let isSaved = await store.hasReport(w, savedSince: before.flatMap { $0.week == w ? $0.at : nil }) && (failed.last.map { $0.at == before?.at } ?? true)
            if isSaved { failed.last = nil }
            savedURL = isSaved ? url : nil
            earlier = if !isSaved, let last, let lastURL { (last, lastURL) } else { nil }
            report = r
            loading = false
        }
    }

    private func setTick(_ id: String, _ on: Bool) {
        if on { ticked.insert(id) } else { ticked.remove(id) }
        tickEdits += 1
        let week = week, store = monitor.store, before = tickSave
        tickSave = Task { await before?.value; await store.setTick(id, on, week: week) }
    }

    private func save() {
        guard let r = report else { return }
        let md = r.markdown(ticked: ticked), week = week, store = monitor.store
        Task {
            do { savedURL = try await store.saveReport(md, week: week); (failed.last, earlier) = (nil, nil) }
            catch { savedURL = nil; failed.last = (week, Date(), PlainError.text(error)) }  // a failed save was silent before
        }
    }
}

/// His last Save that failed. It outlives the page, which is built anew at each look: after one at another page "Saved to" stood alone, over an older file without what he had just
/// ticked (T242).
@MainActor @Observable
final class FailedSave {
    static let shared = FailedSave()
    var last: (week: String, at: Date, why: String)?
}
