import AppKit
import SwiftUI
import PulseCore
import PulseText
import PulseProbes

extension DemoJobs {
    /// T102: this launch draws My jobs from `DemoJobs`' made-up rows (`--demo-jobs`, for the README pictures).
    static let shown = isOn(CommandLine.arguments)
}

/// Reads jobs and the apps that could be closed, every 5 s while a Jobs or Optimize page is open.
@MainActor @Observable
final class JobsStore {
    private(set) var snapshot: JobsProbe.Snapshot?
    private(set) var candidates: [Candidate] = []
    /// nil until the first read (and when a read fails): the page shows "—", never "0.0 GB free".
    private(set) var availableGB: Double?
    /// Renders, commands and Claude sessions, and what My jobs can do to them; this refresh feeds it what it read.
    let control = WorkControl.shared
    /// When the last refresh finished reading; the menu bar's Optimize list waits for one newer than its opening.
    private(set) var lastRead: Date?
    /// When the last refresh read, set on every one: the heavy card's and the renders' times move with it. Only they
    /// read it; with no heavy job or render, nothing is drawn again for it (T145b).
    private(set) var clock = Date()
    var message: String?
    /// Free up memory's suggestions and full running list are read only where they are shown (Optimize, the menu bar
    /// preview); My jobs shows neither, and building them every 5 s was part of its CPU (T57).
    let showsFreeUp: Bool

    init(showsFreeUp: Bool = true) { self.showsFreeUp = showsFreeUp }

    func refresh() async {
        let read = ReadTime(), readAt = read.date
        // A list the conductor or the gate read under 4 s ago is this read's (T145: while the chip was hot both read it
        // every 5 s, 1,160 processes, 279 of the page's 1,236 busy ms a minute). Free up memory's lists need their own.
        let recent = showsFreeUp ? nil : control.recentRows(within: 4)
        let (snap, fresh, avail) = await Task.detached(priority: .utility) {
            (JobsProbe.read(), recent == nil ? ProcessProbe.shared.read(includeUnreadable: true) : nil, JobsProbe.availableGB())
        }.value
        // No list is no news: My jobs and Free up memory keep their last reading (T123).
        guard let rows = fresh ?? recent else { return }
        if fresh != nil {
            await control.observe(rows: rows, renders: snap.renders, reservations: snap.reservations, readAt: read)
        }
        lastRead = Date()
        clock = readAt
        // Set only when changed: an @Observable property draws its page again on every set, equal or not, and My jobs
        // was drawn whole every 5 s (T92).
        if snapshot != snap { snapshot = snap }
        if availableGB != avail { availableGB = avail }
        guard showsFreeUp else { return }
        candidates = JobsProbe.candidates(processes: rows)
        let apps = JobsProbe.runningApps()
        let before = helperCPU, interval = lastHelperRead.map { readAt.timeIntervalSince($0) } ?? 0
        let (list, cpu) = await Task.detached(priority: .utility) {
            // As the Sampler counts it: what the Mac uses beyond the readable processes is the kernel's and root's.
            let used = SystemProbe().memory()?.used ?? 0
            let readable = rows.reduce(UInt64(0)) { $0 + $1.footprint }
            let helpers = JobsProbe.buildHelpers(rows)
            let cpu = Dictionary(rows.filter { helpers[$0.pid] != nil }.map { ($0.pid, $0.cpuNanos) }, uniquingKeysWith: { a, _ in a })
            let idle = Set(cpu.compactMap { pid, now -> Int32? in
                guard interval > 0, let was = before[pid], now >= was,
                      Double(now - was) / (interval * 1e9) * 100 < BuildHelpers.idlePercent else { return nil }
                return pid
            })
            return (RunningList.build(rows, apps: apps, myUID: getuid(), unreadable: used > readable ? used - readable : 0,
                                      helpers: helpers, idle: idle), cpu)
        }.value
        running = list
        helperCPU = cpu
        lastHelperRead = readAt
    }

    /// Build helpers' CPU time at the last read: Quit is offered only once two reads show one idle.
    private var helperCPU: [Int32: UInt64] = [:]
    private var lastHelperRead: Date?

    /// Everything running, biggest first (Free up memory's full list).
    private(set) var running: [RunningEntry] = []

    func loop() async {
        while !Task.isCancelled {
            await refresh()
            try? await Task.sleep(for: .seconds(5))
        }
    }

    func quit(_ c: Candidate) {
        JobsProbe.quit(c)
        message = tf(.jobsAskedQuit, ["app": c.title])
        Task { try? await Task.sleep(for: .seconds(2)); await refresh() }
    }
}

/// A list of apps Pulse suggests closing, each with its own Quit (owner, 2026-11-12: "only show suggestions first" —
/// Pulse never closes anything by itself; every Quit is the owner's click, confirmed).
struct SuggestionList: View {
    @Environment(\.pulseTheme) private var theme
    let plan: FreeUpPlanner.Plan
    let store: JobsStore
    @State private var pending: Candidate?

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            if plan.suggestions.isEmpty {
                Text(tf(.jobsNothingToClose, ["size": Format.bytes(300 << 20)])).font(.system(size: 12)).foregroundStyle(theme.dim)
            }
            ForEach(plan.suggestions) { c in
                RowCard {
                    HStack(spacing: 12) {
                        if c.servicePID != nil {
                            Image(systemName: "gearshape.2").foregroundStyle(Neon.cyan).frame(width: 28, height: 28)
                        } else {
                            Image(nsImage: FileIcons.icon(c.appPath)).resizable().frame(width: 28, height: 28)
                        }
                        Text(c.title).font(.system(size: 13, weight: .semibold)).foregroundStyle(theme.text)
                        Spacer()
                        Text(Format.bytes(c.bytes)).font(.system(size: 12, weight: .semibold)).monospacedDigit().foregroundStyle(Neon.cyan)
                        PillButton(title: t(.commonQuit), kind: .destructive) { pending = c }
                    }
                }
            }
        }
        .confirmationDialog(tf(.jobsQuitTitle, ["app": pending?.title ?? ""]),
                            isPresented: Binding(get: { pending != nil }, set: { if !$0 { pending = nil } }),
                            titleVisibility: .visible) {
            Button(t(.commonQuit)) { if let c = pending { store.quit(c) } }
            Button(t(.commonCancel), role: .cancel) {}
        } message: { Text(t(.jobsQuitBody)) }
    }
}

/// Everything running — apps, background helpers, macOS's own — biggest first (owner, 2026-11-14, DECISIONS). Quit
/// only where `RunningList` allows it, always confirmed; the rest say why not. Rows under 50 MB fold away.
struct RunningListView: View {
    @Environment(\.pulseTheme) private var theme
    let entries: [RunningEntry]
    let store: JobsStore
    @State private var pending: Candidate?
    /// The pending Quit's line note: a build helper's confirmation says what its next build does.
    @State private var pendingNote: RunningEntry.Note?
    @State private var showSmall = false
    static let foldBelow: UInt64 = 50 << 20

    var body: some View {
        let big = entries.filter { $0.bytes >= Self.foldBelow }
        let small = entries.filter { $0.bytes < Self.foldBelow }
        VStack(alignment: .leading, spacing: 8) {
            Eyebrow(text: entries.isEmpty ? t(.runningReading) : tf(.runningHeading, ["count": numberText(entries.count)]))
            ForEach(big) { row($0) }
            if !small.isEmpty {
                PillButton(title: showSmall ? t(.runningHideSmall)
                           : tf(.runningShowSmall, ["count": numberText(small.count),
                                                    "size": Format.bytes(small.reduce(0) { $0 + $1.bytes })])) {
                    showSmall.toggle()
                }
                if showSmall { ForEach(small) { row($0) } }
            }
        }
        .confirmationDialog(tf(.jobsQuitTitle, ["app": pending?.title ?? ""]),
                            isPresented: Binding(get: { pending != nil }, set: { if !$0 { pending = nil } }),
                            titleVisibility: .visible) {
            Button(t(.commonQuit)) { if let c = pending { store.quit(c) } }
            Button(t(.commonCancel), role: .cancel) {}
        } message: {
            Text(t(pendingNote == .buildHelper ? .noteBuildHelper : pending?.servicePID != nil ? .jobsServiceRestarts : .jobsQuitBody))
        }
    }

    private func row(_ e: RunningEntry) -> some View {
        RowCard {
            HStack(spacing: 12) {
                if e.kind == .app || e.kind == .backgroundApp, e.id.hasSuffix(".app") {
                    Image(nsImage: FileIcons.icon(e.id)).resizable().frame(width: 24, height: 24)
                } else {
                    Image(systemName: e.kind == .macOS ? "applelogo" : e.kind == .service ? "gearshape.2" : "terminal")
                        .foregroundStyle(theme.dim).frame(width: 24, height: 24)
                }
                VStack(alignment: .leading, spacing: 2) {
                    Text(e.title).font(.system(size: 13, weight: .semibold)).foregroundStyle(theme.text)
                    if let note = e.note { Text(note.text).font(.system(size: 11)).foregroundStyle(theme.dim) }
                }
                Spacer()
                if e.processCount > 1 {
                    Text(tf(.runningProcesses, ["count": numberText(e.processCount)])).font(.system(size: 11)).monospacedDigit().foregroundStyle(theme.dim)
                }
                Text(Format.bytes(e.bytes)).font(.system(size: 12, weight: .semibold)).monospacedDigit().foregroundStyle(Neon.cyan)
                if let c = e.quit { PillButton(title: t(.commonQuit), kind: .destructive) { pendingNote = e.note; pending = c } }
            }
        }
    }
}

struct OptimizeView: View {
    @Environment(\.pulseTheme) private var theme
    @Environment(Monitor.self) private var monitor
    @State private var store = JobsStore()

    var body: some View {
        let plan = FreeUpPlanner.plan(store.candidates)
        let m = monitor.sample?.memory
        PageScroll {
            VStack(alignment: .leading, spacing: 18) {
                PageHeader(title: PulseSection.optimize.title, subtitle: tf(.optSubtitle, ["app": ThisApp.name]))
                TileRow {
                    StatTile(value: m.map { Format.bytes($0.used) } ?? "—", label: t(.optTileUsed), color: Neon.red)
                    StatTile(value: store.availableGB.map { Format.gigabytes($0) } ?? "—", label: t(.optTileFree), color: Neon.green)
                    StatTile(value: m?.swapUsed.map { Format.bytes($0) } ?? "—", label: t(.optTileSwap), color: Neon.amber)
                    StatTile(value: Format.bytes(plan.freedBytes), label: t(.optTileCouldFree), color: Neon.cyan)
                }
                if let msg = store.message {
                    Text(msg).font(.system(size: 12)).foregroundStyle(theme.text).padding(12)
                        .frame(maxWidth: .infinity, alignment: .leading).pulseSurface(theme, radius: 12)
                }
                Eyebrow(text: t(.optSuggested))
                SuggestionList(plan: plan, store: store)
                Text(tf(.optNeverSuggested, ["app": ThisApp.name]))
                    .font(.system(size: 11)).foregroundStyle(theme.dim)
                RunningListView(entries: store.running, store: store)
            }
            .padding(24)
        }
        .task { await store.loop() }
    }
}

struct JobsView: View {
    @State private var store = JobsStore(showsFreeUp: false)

    var body: some View {
        // Reads nothing that changes: each section reads its own part (T145b), so a read draws only what it changed.
        let demo = DemoJobs.shown
        PageScroll {
            VStack(alignment: .leading, spacing: 18) {
                PageHeader(title: PulseSection.jobs.title,
                           subtitle: tf(.jobsSubtitle, ["app": ThisApp.name, "time": Format.duration(RunOrder.joinDelay)]))
                JobTiles(store: store)
                if !demo { HeavyCard(store: store) }
                if !demo { ReservationRows(store: store) }
                GateWaitingRows()
                if !demo { RenderRows(store: store) }
                if !demo { SessionNoteRows(store: store) }
                WorkSection(control: store.control)
                NothingRunning(store: store)
            }
            .padding(24)
        }
        .task { await store.loop() }
    }
}

/// Sessions heavy-run paused and other projects' "Running now" notes, in their own view: the snapshot they come from also
/// carries the reservations' memory, which changes on every read while a heavy job runs (T145b).
private struct SessionNoteRows: View {
    @Environment(\.pulseTheme) private var theme
    let store: JobsStore

    var body: some View {
        let s = store.snapshot
        if let paused = s?.paused, !paused.isEmpty {
            Eyebrow(text: t(.jobsPausedSessions))
            ForEach(paused, id: \.session) { p in
                RowCard {
                    HStack {
                        Image(systemName: "pause.circle").foregroundStyle(Neon.amber).frame(width: 28)
                        Text(p.project).font(.system(size: 13, weight: .semibold)).foregroundStyle(theme.text)
                        Spacer()
                        Text(tf(.jobsSince, ["time": p.since])).font(.system(size: 12)).foregroundStyle(theme.dim)
                    }
                }
            }
        }
        if let notes = s?.notes, !notes.isEmpty {
            Eyebrow(text: t(.jobsNotes))
            ForEach(notes) { n in
                RowCard {
                    HStack(alignment: .top) {
                        Text(n.project).font(.system(size: 12, weight: .semibold)).foregroundStyle(theme.text).frame(width: 150, alignment: .leading)
                        Text(RunningNow.display(n.text)).font(.system(size: 12)).foregroundStyle(theme.dim)
                        Spacer()
                    }
                }
            }
        }
    }
}

/// Agents' jobs waiting at the gate, in their own view: a waiting row's reason carries the GPU's percent, which changes on
/// every gate look, and read in the page's body it drew the whole page again each time (T145b: 19 page draws in 30 s
/// while one job waited).
private struct GateWaitingRows: View {
    @Environment(\.pulseTheme) private var theme

    var body: some View {
        let demo = DemoJobs.shown
        // T27: agents' jobs that asked the gate and wait for the GPU or memory (they hold nothing yet).
        let gate = GateKeeper.shared
        let waiting = demo ? DemoJobs.waiting() : gate.shown.waiting.filter { !gate.cancelled.contains($0.id) }
        if !waiting.isEmpty {
            Eyebrow(text: tf(.gateWaiting, ["count": numberText(waiting.count)]))
            // Places counted on the rows shown: after a Cancel the next row is #1 at once, not at the next look.
            ForEach(Array(waiting.enumerated()), id: \.element.id) { place, w in
                RowCard {
                    HStack {
                        Image(systemName: "hourglass").foregroundStyle(Neon.amber).frame(width: 28)
                        Text(w.name).font(.system(size: 13, weight: .semibold)).foregroundStyle(theme.text)
                        Spacer()
                        if let why = GateWords.reason(w.wait) {
                            Text(why).font(.system(size: 12)).monospacedDigit().foregroundStyle(theme.dim)
                        }
                        StateChip(text: tf(.orderPlace, ["place": numberText(place + 1)]), color: theme.dim)
                        // No confirmation: a waiting job has run nothing and holds no memory, so nothing is
                        // lost; the agent is told and can ask again (DECISIONS 2026-11-17).
                        PillButton(title: t(.commonCancel), kind: .destructive) { if !demo { gate.cancel(id: w.id, name: w.name) } }
                    }
                }
            }
        }
    }
}

/// The heavy job's card, in its own view: its elapsed time and time left move with each read (`JobsStore.clock`); drawn
/// in the page's body they stood still while the snapshot stayed equal, minutes on end (T145b).
private struct HeavyCard: View {
    @Environment(\.pulseTheme) private var theme
    let store: JobsStore

    var body: some View {
        if let s = store.snapshot, let lock = s.lock { card(lock, ledger: s.ledger, now: store.clock) }
    }

    private func card(_ lock: HeavyLock, ledger: [LedgerRow], now: Date) -> some View {
        let elapsed = lock.started.map { now.timeIntervalSince($0) }
        let typical = Ledger.typicalSeconds(lock.name, rows: ledger)
        // The menu bar's rule (T25): past its typical run the time left is unknown, never "about 0s left".
        // One that waits for memory has no run to time.
        let job = lock.running ? LongJob.heavy(name: lock.name, started: lock.started, typicalSeconds: typical, now: now) : nil
        return NeonCard {
            HStack(spacing: 14) {
                RingGauge(fraction: zip2(lock.running ? elapsed : nil, typical).map { min($0 / max($1, 1), 1) }, color: Neon.amber, lineWidth: 6)
                    .frame(width: 58, height: 58)
                VStack(alignment: .leading, spacing: 4) {
                    Eyebrow(text: t(lock.running ? .jobsHeavyRunning : .jobsHeavyWaiting))
                    Text(lock.name).font(.system(size: 20, weight: .bold, design: .rounded)).foregroundStyle(theme.text)
                    let line: String = tf(.jobsHeavyLine, ["since": lock.since,
                                                           "elapsed": elapsed.map { Format.shortDuration($0) } ?? "—",
                                                           "need": Format.gigabytes(lock.needGB, digits: 0)])
                    Text(factLine([line, job?.status(at: now)]))
                        .font(.system(size: 12)).foregroundStyle(theme.dim)
                }
            }
        }
    }

}

private func zip2(_ a: Double?, _ b: Double?) -> (Double, Double)? {
    guard let a, let b else { return nil }
    return (a, b)
}

/// render-run's renders, in their own view for the same reason as `HeavyCard`: elapsed and ETA move with each read.
private struct RenderRows: View {
    @Environment(\.pulseTheme) private var theme
    let store: JobsStore

    var body: some View {
        if let renders = store.snapshot?.renders, !renders.isEmpty {
            let now = store.clock
            Eyebrow(text: t(.jobsRenders))
            ForEach(renders) { row($0, now: now) }
        }
    }

    private func row(_ r: JobsProbe.Render, now: Date) -> some View {
        let elapsed = now.timeIntervalSince(r.state.renders)
        // One rule with the menu bar (T25): no "ETA 0s" once every frame is written, nothing before the first frame.
        let eta = LongJob.render(r.state, framesDone: r.framesDone, now: now).left(at: now)
        let fraction = zip2(r.framesDone.map(Double.init), r.state.frames.map(Double.init)).map { $0 / max($1, 1) }
        return RowCard {
            VStack(alignment: .leading, spacing: 8) {
                RowWithControls {
                    HStack {
                        Image(systemName: "film").foregroundStyle(Neon.cyan).frame(width: 28)
                        Text(r.state.name).font(.system(size: 13, weight: .semibold)).foregroundStyle(theme.text)
                        StateChip(text: "\(r.state.engine) · \(r.state.preset)", color: theme.dim)
                        Spacer()
                        let progress = factLine([r.framesDone.map { LongJob.framesText((done: $0, total: r.state.frames)) },
                                                 tf(.jobsElapsed, ["time": Format.shortDuration(elapsed)]),
                                                 eta.map { tf(.jobsETA, ["time": Format.shortDuration($0)]) }])
                        // Still at the gate: its elapsed time and frames would read as a render that writes nothing.
                        if r.state.atGate {
                            StateChip(text: t(.orderWaiting), color: Neon.amber)
                        } else {
                            Text(progress).font(.system(size: 12)).monospacedDigit().foregroundStyle(theme.dim)
                        }
                    }
                    if let t = store.control.target(render: r) { JobControls(target: t, control: store.control) }
                }
                GeometryReader { geo in
                    ZStack(alignment: .leading) {
                        Capsule().fill(theme.track)
                        Capsule().fill(Neon.cyan).frame(width: geo.size.width * min(max(fraction ?? 0, 0), 1))
                    }
                }
                .frame(height: 4)
            }
        }
    }
}

/// My jobs' four tiles, in their own view: they count the work rows, which change on every read (CPU, memory), and
/// in the page's body they drew the whole page again every 5 s (T92).
private struct JobTiles: View {
    @Environment(\.pulseTheme) private var theme
    let store: JobsStore

    var body: some View {
        let demo = DemoJobs.shown, now = Date()
        let s: JobsProbe.Snapshot? = demo ? nil : store.snapshot
        // Counted from the rows listed below them (T28), not from heavy-run's files alone.
        let gateRunning = demo ? DemoJobs.gateRunning(now: now) : GateKeeper.shared.shown.running
        let counts = JobTileCounts(reservations: (s?.reservations ?? []).map(\.pid), gateRunning: gateRunning,
                                   // One still at the gate renders nothing yet; the gate's waiting rows show it.
                                   wrapperRenders: (s?.renders ?? []).filter { !$0.state.atGate }.map(\.state.pid),
                                   pausedWrapperRenders: (s?.renders ?? []).filter { r in
                                       store.control.target(render: r).map { store.control.isPaused($0.key) } ?? false }.map(\.state.pid),
                                   guardPaused: s?.paused.count ?? 0, work: demo ? DemoJobs.work(now: now) : store.control.work)
        TileRow {
            // The heavy job is heavy-run's lock, or a job the gate started for an agent (T28: an agent's job
            // through `steinra run` left this tile at "none").
            // heavy-run's name before the gate's: a gate client older than T143 named it "heavy-run.sh".
            let heavy = s?.lock?.name ?? s?.reservations.first?.name ?? gateRunning.first?.name
            StatTile(value: heavy ?? t(.jobsNone), label: t(.jobsTileHeavy), color: heavy == nil ? theme.dim : Neon.amber)
            StatTile(value: numberText(counts.running), label: t(.jobsTileRunning), color: counts.running == 0 ? theme.dim : Neon.cyan)
            StatTile(value: numberText(counts.renders), label: t(.jobsTileRenders),
                     color: counts.renders == 0 ? theme.dim : Color(red: 0.55, green: 0.45, blue: 1.0))
            StatTile(value: numberText(counts.paused), label: t(.workPaused), color: counts.paused == 0 ? theme.dim : Neon.red)
        }
    }
}

/// "Running under heavy-run", in its own view for the same reason as `JobTiles`: it reads the work rows.
private struct ReservationRows: View {
    @Environment(\.pulseTheme) private var theme
    let store: JobsStore

    var body: some View {
        // A reservation a work row holds is shown on that row (T143), not twice.
        if let s = store.snapshot, case let r = ActiveWork.unlisted(s.reservations, work: store.control.work), !r.isEmpty {
            Eyebrow(text: t(.jobsUnderHeavyRun))
            ForEach(r, id: \.pid) { res in
                RowCard {
                    HStack {
                        Image(systemName: "cpu").foregroundStyle(Neon.cyan).frame(width: 28)
                        Text(res.name).font(.system(size: 13, weight: .semibold)).foregroundStyle(theme.text)
                        Spacer()
                        Text(tf(.jobsTakes, ["used": Format.gigabytes(res.usedGB), "need": Format.gigabytes(res.needGB)])).font(.system(size: 12)).monospacedDigit().foregroundStyle(theme.dim)
                        StateChip(text: tf(.jobsPid, ["pid": String(res.pid)]), color: theme.dim)
                    }
                }
            }
        }
    }
}

/// "Nothing is running", in its own view for the same reason as `JobTiles`: it reads the work rows.
private struct NothingRunning: View {
    @Environment(\.pulseTheme) private var theme
    let store: JobsStore

    var body: some View {
        let s = store.snapshot
        if !DemoJobs.shown && s != nil && s?.lock == nil && (s?.reservations.isEmpty ?? true) && (s?.renders.isEmpty ?? true)
            && (s?.notes.isEmpty ?? true) && !store.control.listed.contains(where: { $0.kind != .claudeApp }) {
            Text(t(.jobsNothingRunning)).font(.system(size: 12)).foregroundStyle(theme.dim)
        }
    }
}
