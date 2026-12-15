import Foundation
import Observation
import os
import PulseCore
import PulseText
import PulseProbes

enum Metric: String, CaseIterable, Identifiable {
    case pressure, memory, swap, cpu, gpu, soc
    var id: String { rawValue }

    /// This metric in one sample, in the unit History keeps (%, GB, °C); nil when it was not read. The one place the
    /// mapping lives: the history rings are filled with it and History's cards ask it whether a metric is being read.
    func value(in s: Sample) -> Double? {
        switch self {
        case .pressure: s.memory?.freePercent.map { Double(100 - $0) }
        case .memory: s.memory.map { Double($0.used) / 1_073_741_824 }
        case .swap: s.memory?.swapUsed.map { Double($0) / 1_073_741_824 }
        case .cpu: s.cpu
        case .gpu: s.gpu
        case .soc: s.temperatures.socMax
        }
    }
}

/// The app's single source of truth for what is on screen. Sampling is slow (5 s) while nothing is visible and fast (2 s)
/// while the popover, the compact panel or a window is open (History excepted: it shows only its 5 s points); history is recorded at most once per 5 s either way, so
/// 24 hours always fit the ring buffers.
@MainActor @Observable
final class Monitor {
    private(set) var sample: Sample?
    /// What the menu bar shows, assigned only when it changes: Observation notifies on every assignment, and the menu
    /// bar label would otherwise be redrawn every 5 s for an identical "11.7 GB".
    private(set) var menuLabel: MenuLabel
    /// T26: which values the menu bar label shows. Monitor is its only writer (the preview's chips and Settings both
    /// call `toggleLabelItem`), so the label, the stored choice and both switch rows never disagree.
    private(set) var labelItems: LabelItems
    private(set) var groups: [GroupSummary] = []
    /// Samples taken since launch; History tells "not read yet" from "not read on this Mac" with it.
    private(set) var samples = 0
    private(set) var history: [Metric: RingBuffer] = Dictionary(uniqueKeysWithValues: Metric.allCases.map {
        ($0, RingBuffer(capacity: Monitor.historyCapacity))
    })

    static let historyStep: TimeInterval = 5
    static let historyCapacity = Int(24 * 3600 / historyStep)

    @ObservationIgnored private let sampler = Sampler()
    @ObservationIgnored private var loop: Task<Void, Never>?
    @ObservationIgnored private var lastHistory: Double?
    @ObservationIgnored private var viewers = 0
    @ObservationIgnored private var groupViewers = 0
    /// Viewers that show the latest sample as it comes (Overview, the menu bar preview, Settings): they get the 2 s pace.
    @ObservationIgnored private var liveViewers = 0

    // M5: the minute log for the weekly report, the alert rules, and where both are kept.
    @ObservationIgnored let store = ActivityStore()
    @ObservationIgnored let notifier = Notifier()
    /// The last 7 days of alerts, newest first, for the Weekly report page.
    private(set) var alerts: [Alert] = []
    @ObservationIgnored private var engine = AlertEngine()
    /// False until the alert log is read: evaluating before that could ring again an alert delivered minutes ago.
    @ObservationIgnored private var alertsReady = false
    /// T43: every leak key in the alert log and every one rung since — one notification per process for good.
    @ObservationIgnored private var rungLeaks: Set<String> = []
    @ObservationIgnored private var rungStuck: Set<String> = []
    /// The stuck crash reporters at the last process read (at least once a minute): kept between reads so "Why is it
    /// slow?" does not drop the cause on a sample that read no processes.
    private(set) var stuck: [StuckFinding] = []
    @ObservationIgnored private var aggregator = MinuteAggregator()
    /// RAM per app group is read once a minute for the log (1.9 ms a read, measured 2026-11-12), not every 5 s.
    @ObservationIgnored private var lastGroupRead: Date = .distantPast
    @ObservationIgnored private var lastPrune: Date = .distantPast
    @ObservationIgnored private var reportInFlight = false
    static let log = Logger(subsystem: ThisApp.bundleID, category: "alerts")

    init() {
        let items = LabelItems(stored: UserDefaults.standard.string(forKey: LabelItems.storageKey))
        labelItems = items
        menuLabel = MenuLabel(memory: nil, items: items)
    }

    /// Turns one value on or off and redraws the label now, not at the next sample (up to 5 s away).
    func toggleLabelItem(_ item: LabelItem) {
        let next = labelItems.toggling(item)
        guard next != labelItems else { return }
        labelItems = next
        UserDefaults.standard.set(next.stored, forKey: LabelItems.storageKey)
        updateLabel(sample)
    }

    func start(askForNotifications: Bool) {
        notifier.start(ask: askForNotifications)
        // T44: a timed job an agent set is told like an alert — a notification, and a line on the Weekly report page.
        GateKeeper.shared.tell = { [weak self] in self?.deliver($0) }
        Task {
            let logged = await store.alerts()
            engine = AlertEngine(recent: logged)
            rungLeaks = Set(logged.filter { $0.kind == .leak }.map(\.key))
            rungStuck = Set(logged.filter { $0.kind == .stuckReporter }.map(\.key))
            alerts = AlertEngine.lastWeek(logged, now: Date())
            alertsReady = true
            // `--alert-selftest`: the real pressure rule fed 31 s of red, delivered through the real notification path,
            // so an alert can be seen without squeezing the Mac. Marked `selftest`; the weekly report leaves it out.
            if CommandLine.arguments.contains("--alert-selftest") { selftest() }
            // `--leak-selftest`: T43's real rule fed seven made-up hours of one process growing 300 MB an hour, its
            // finding delivered through the real notification path (marked `selftest`), so the notice can be seen
            // without a leak.
            if CommandLine.arguments.contains("--leak-selftest") { leakSelftest() }
            // `--print-report`: the week's report as text on stdout, then quit — read-only, for a terminal or the agent.
            if CommandLine.arguments.contains("--print-report") {
                let r = await makeReport()
                print(r.markdown(ticked: await store.ticked(WeeklyReport.weekID(r.to))))
                exit(0)
            }
            // `--print-ssd`: the whole-SSD view (T138) measured and printed as text, then quit - read-only, so the agent
            // can read every row's number before it looks at the page.
            if CommandLine.arguments.contains("--print-ssd") {
                // An unread volume prints nothing and exits 1: the exit status is the agent's answer.
                let text = await Task.detached { () -> String? in
                    guard let v = SSDProbe.volume() else { return nil }
                    let access = SSDProbe.fullDiskAccess()
                    let m = SSDProbe.measure(fullDiskAccess: access == true)
                    return SSDWords.printout(volume: v, sections: SSDRules.sections(volume: v, measure: m, home: NSHomeDirectory()),
                                             measure: m, access: access)
                }.value
                guard let text else { exit(1) }
                print(text)
                exit(0)
            }
            // `--trash-pip-selftest`: one real removal through the same scan and `DiskProbe.remove` the "Move to Trash"
            // button calls, on the pip cache only (Trash, reversible, re-downloaded when needed), then quit. The agent
            // cannot click inside Pulse; the owner asked it to try the cleanup (2026-11-14, "sen dene"). pip alone, so
            // a stray argument can never reach a category that costs downloads or deletes for good.
            if CommandLine.arguments.contains("--trash-pip-selftest") {
                let out = await Task.detached {
                    // Every pip row, ticked or not: since T73 a pip cache used in the last 14 days comes unticked,
                    // and this test is of the removal path, not of the default ticks.
                    let items = DiskProbe.scan(.pip).items
                    return (items.count, DiskProbe.remove(items))
                }.value
                print("pip items: \(out.0), removed: \(out.1.done.count), failed: \(out.1.failed), to the Trash: \(Format.diskBytes(out.1.movedToTrash))")
                exit(out.1.failed.isEmpty ? 0 : 1)
            }
        }
        restart()
    }

    /// A view became visible; `showsGroups` when it lists RAM per app. `live: false` for a view that shows only what
    /// History records (one point per 5 s): it keeps the visible-temperature reads but not the 2 s pace, which redrew
    /// History's page twice between its points for nothing — about a third of the page's cost after its charts were
    /// fixed (T53, 1.33 % → measured in PLAN.md).
    func viewerAppeared(showsGroups: Bool = false, live: Bool = true) {
        viewers += 1
        if showsGroups { groupViewers += 1 }
        if live { liveViewers += 1 }
        restart()  // sample now instead of waiting out the slow interval
    }

    func viewerDisappeared(showsGroups: Bool = false, live: Bool = true) {
        viewers = max(0, viewers - 1)
        if showsGroups { groupViewers = max(0, groupViewers - 1) }
        if live { liveViewers = max(0, liveViewers - 1) }
    }

    private func restart() {
        loop?.cancel()
        loop = Task { [weak self] in
            while !Task.isCancelled {
                guard let self else { return }
                let withGroups = self.groupViewers > 0 || Date().timeIntervalSince(self.lastGroupRead) >= 60
                let s = await self.sampler.sample(withGroups: withGroups, visible: self.viewers > 0)
                if Task.isCancelled { return }
                self.apply(s)
                try? await Task.sleep(for: .seconds(self.liveViewers > 0 ? 2 : Monitor.historyStep))
            }
        }
    }

    private func apply(_ s: Sample) {
        sample = s
        samples += 1
        if let g = s.groups { groups = g; lastGroupRead = s.time }
        if let found = s.stuck { stuck = found }
        // Before the label: it shows the conditions this very sample made true (T24).
        evaluateAlerts(s)
        updateLabel(s)
        record(s)
        GateKeeper.shared.look(s)
        WidgetFeed.shared.look(s, slow: whySlow)
        let t = s.time.timeIntervalSince1970
        let step = HistoryStep.decide(now: t, last: lastHistory, step: Monitor.historyStep)
        guard step != .skip else { return }
        if step == .rewind { for m in Metric.allCases { history[m]?.dropPoints(from: t) } }
        lastHistory = t
        for m in Metric.allCases { if let v = m.value(in: s) { history[m]?.append(.init(t: t, v: v)) } }
    }

    private func updateLabel(_ s: Sample?) {
        let label = s.map {
            MenuLabel(memory: $0.memory, cpuPercent: $0.cpu, hottestSoC: $0.temperatures.socMax, gpuPercent: $0.gpu,
                      diskFree: $0.disk?.free,
                      warnings: WarningReason.current(holding: engine.holding, hot: WarningReason.isHot($0.thermal)),
                      jobLeft: LongJobs.labelText($0.longJobs, now: $0.time), items: labelItems)
        } ?? MenuLabel(memory: nil, items: labelItems)
        if label != menuLabel { menuLabel = label }
    }

    // MARK: M5 — minute log, alerts, weekly report

    private func record(_ s: Sample) {
        let reading = MinuteAggregator.Reading(
            time: s.time,
            memGB: s.memory.map { Double($0.used) / 1_073_741_824 },
            swapGB: s.memory?.swapUsed.map { Double($0) / 1_073_741_824 },
            pressure: s.memory?.pressure ?? .unknown, cpu: s.cpu, gpu: s.gpu,
            diskFreeGB: s.disk.map { Double($0.free) / 1e9 }, diskTotalGB: s.disk.map { Double($0.total) / 1e9 },
            groups: s.groups.map { Dictionary(uniqueKeysWithValues: $0.map { ($0.group.rawValue, Double($0.bytes) / 1_073_741_824) }) },
            batteryHealth: s.battery?.healthPercent, cycles: s.battery?.cycleCount, socC: s.temperatures.socMax)
        guard let minute = aggregator.add(reading) else { return }
        let store = store
        Task { await store.append(minute) }
        if s.time.timeIntervalSince(lastPrune) >= 86_400 {
            lastPrune = s.time
            Task { await store.prune(now: s.time) }
        }
        saveSundayReportIfDue(s.time)
    }

    private func evaluateAlerts(_ s: Sample) {
        guard alertsReady else { return }
        let input = AlertInput(pressure: s.memory?.pressure ?? .unknown, diskFree: s.disk?.free, diskTotal: s.disk?.total,
                               job: s.job, biggestGroup: biggestGroup)
        for a in engine.evaluate(input, now: s.time) { deliver(a) }
        for a in LeakWatch.toRing(s.leaks ?? [], rung: rungLeaks, now: s.time) {
            rungLeaks.insert(a.key)
            deliver(a)
        }
        for a in StuckWatch.toRing(s.stuck ?? [], rung: rungStuck, now: s.time) {
            rungStuck.insert(a.key)
            deliver(a)
        }
    }

    /// The biggest group that is not macOS's own — what the pressure alert and "Why is it slow?" name.
    private var biggestGroup: GroupMemory? {
        groups.filter { $0.group != .system }.max { $0.bytes < $1.bytes }.map { GroupMemory(group: $0.group, bytes: $0.bytes) }
    }

    /// T42: "Why is it slow?" from the latest reading; `.notKnown` before the first one.
    var whySlow: SlowCause {
        guard let s = sample else { return .notKnown }
        return WhySlow.diagnose(SlowInput(
            pressure: s.memory?.pressure ?? .unknown, swapUsed: s.memory?.swapUsed, hot: WarningReason.isHot(s.thermal),
            cpu: s.cpu, gpu: s.gpu, diskFree: s.disk?.free, diskTotal: s.disk?.total, biggestGroup: biggestGroup,
            topCPU: s.cpuUse?.top, spotlightCPU: s.cpuUse?.spotlight, stuck: stuck.first))
    }

    private func deliver(_ a: Alert) {
        // The page shows 7 days; Pulse can run for weeks, so older ones leave memory (they stay in alerts.jsonl).
        alerts = AlertEngine.lastWeek([a] + alerts, now: a.time)
        let section: PulseSection = switch a.kind {
        // A leak opens Free up memory: the app is listed there with its size, and quitting it asks first.
        case .pressure, .jobMemory, .leak: .optimize
        case .disk: .disk
        case .jobTime, .timedJob, .memoryWait: .jobs
        case .selftest: .report
        // "Why is it slow?" names it with its Quit, behind a confirmation.
        case .stuckReporter: .overview
        }
        notifier.deliver(a, section: section)
        let store = store
        Task { await store.append(a) }
        Self.log.notice("alert \(a.kind.rawValue, privacy: .public)")
    }

    private func selftest() {
        var e = AlertEngine()
        let now = Date()
        _ = e.evaluate(AlertInput(pressure: .critical), now: now.addingTimeInterval(-AlertEngine.redSeconds - 1))
        // A made-up biggest group: the test shows the pressure alert's whole text without real pressure.
        let test = GroupMemory(group: .browsers, bytes: 6_657_199_309)
        guard var a = e.evaluate(AlertInput(pressure: .critical, biggestGroup: test), now: now).first else { return }
        a.kind = .selftest
        a.key = "selftest"
        deliver(a)
    }

    private func leakSelftest() {
        var watch = LeakWatch()
        let now = Date()
        let hour = 3600.0, start = now.addingTimeInterval(-7 * hour)  // seven: five whole clock hours fit whatever the minute
        let base: UInt64 = 2 << 30
        var found: [LeakFinding] = []
        for minute in 0...(7 * 60) {
            let k = UInt64(minute / 60)
            let p = WatchedProcess(pid: 1, started: start, path: "/Applications/Leak test.app/Contents/MacOS/Leak test",
                                   name: "Leak test", group: .apps,  // not words: a made-up app's name; the test title replaces it
                                   footprint: base + k * (300 << 20))
            found = watch.observe([p], at: start.addingTimeInterval(Double(minute) * 60))
        }
        guard var a = LeakWatch.toRing(found, rung: [], now: now).first else {
            Self.log.error("leak selftest: the rule did not hold")
            return
        }
        a.kind = .selftest
        a.key = "selftest-leak"
        deliver(a)
    }

    /// The week's report, read from Pulse's own log (off the main thread).
    func makeReport(now: Date = Date()) async -> WeeklyReport {
        let week = await store.week(ending: now)
        return WeeklyReportBuilder.build(now: now, records: week.records, badLines: week.badLines,
                                         scans: week.scans, badScanLines: week.badScanLines, alerts: week.alerts)
    }

    /// Sunday from 18:00, once per ISO week (`WeeklyReport.automaticDue`). A Mac asleep all Sunday evening gets no
    /// automatic report that week — the page makes one on demand.
    private func saveSundayReportIfDue(_ now: Date) {
        guard !reportInFlight, let due = WeeklyReport.automaticDue(now, calendar: .current) else { return }
        let week = WeeklyReport.weekID(now)
        reportInFlight = true
        Task {
            defer { reportInFlight = false }
            // A file saved from the page earlier in the week is replaced by the whole week's (same ticks).
            guard await !store.hasReport(week, savedSince: due) else { return }
            let r = await makeReport(now: now)
            let ticked = await store.ticked(week)
            do {
                _ = try await store.saveReport(r.markdown(ticked: ticked), week: week)
                notifier.deliverReport(week: week)
            } catch {
                Self.log.error("weekly report not saved: \(error.localizedDescription, privacy: .public)")
            }
        }
    }
}
