import AppKit
import SwiftUI
import PulseCore
import PulseText
import PulseProbes

extension DemoJobs {
    /// T102: this launch draws My jobs from `DemoJobs`' made-up rows (`--demo-jobs`, for the README pictures).
    static let shown = isOn(CommandLine.arguments)
    /// A made-up job at the gate has no process: this stands for it, so that a picture shows its Order button too. nil outside of one.
    static func key(_ id: String) -> JobKey? {
        guard shown || CommandLine.arguments.contains("--label-selftest") else { return nil }
        return JobKey(pid: id.utf8.reduce(1_000_000) { ($0 &* 31 &+ Int32($1)) & 0xFF_FFFF }, started: Date(timeIntervalSince1970: 1))
    }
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
    /// When the last refresh that got a list finished; nil before the first one.
    private(set) var lastRead: Date?
    /// The last refresh got no process list from macOS. Until a first one comes, a page says so: "nothing to close" or a
    /// spinner that never ends would stand for a list nobody read (T196).
    private(set) var unread = false
    /// When the last refresh read, set on every one: the cards' times move with it, and only their board reads it (T145b).
    private(set) var clock = Date()
    var message: String?
    /// Free up memory's suggestions and full running list are read only where they are shown (Optimize, the menu bar
    /// preview); My jobs shows neither, and building them every 5 s was part of its CPU (T57).
    let showsFreeUp: Bool

    init(showsFreeUp: Bool = true) { self.showsFreeUp = showsFreeUp }

    /// Whether this read got a list.
    @discardableResult func refresh() async -> Bool {
        let snap = await Task.detached(priority: .utility) { JobsProbe.read() }.value
        let read = ReadTime(), readAt = read.date
        // A list the conductor or the gate read under 4 s ago is this read's (T145: while the chip was hot both read it
        // every 5 s, 1,160 processes, 279 of the page's 1,236 busy ms a minute). Free up memory's lists need their own.
        let recent = showsFreeUp ? nil : control.recentRows(within: 4, holding: snap.pids)
        let (fresh, avail) = await Task.detached(priority: .utility) {
            (recent == nil ? ProcessProbe.shared.read(includeUnreadable: true) : nil, JobsProbe.availableGB())
        }.value
        // No list is no news: My jobs and Free up memory keep their last reading (T123).
        guard let rows = fresh ?? recent else {
            unread = true
            return false
        }
        if unread { unread = false }
        if fresh != nil {
            await control.observe(rows: rows, renders: snap.renders, reservations: snap.reservations, lock: snap.lock, readAt: read)
        }
        lastRead = Date()
        clock = readAt
        // Set only when changed: an @Observable property draws its page again on every set, equal or not, and My jobs
        // was drawn whole every 5 s (T92).
        if snapshot != snap { snapshot = snap }
        if availableGB != avail { availableGB = avail }
        guard showsFreeUp else { return true }
        let hosts = RunningList.hosts(control.work, rows: rows, renderRuns: snap.renders.map(\.state.pid))
        if self.hosts != hosts { self.hosts = hosts }
        let before = lastCPU, interval = lastCPURead.map { readAt.timeIntervalSince($0) } ?? 0
        let simulators = await Task.detached(priority: .utility) { SimulatorProbe.open(rows, previous: before, interval: interval, now: readAt) }.value
        candidates = JobsProbe.candidates(processes: rows, simulators: simulators, now: readAt).filter { !hosts.contains($0.appPath) }
        let apps = JobsProbe.runningApps()
        let list = await Task.detached(priority: .utility) {
            // As the Sampler counts it: what the Mac uses beyond the readable processes is the kernel's and root's.
            let used = SystemProbe().memory()?.used ?? 0
            let readable = rows.reduce(UInt64(0)) { $0 + $1.footprint }
            let helpers = JobsProbe.buildHelpers(rows)
            let idle = Set(rows.filter { helpers[$0.pid] != nil }.compactMap { r -> Int32? in
                guard interval > 0, let was = before[r.pid], r.cpuNanos >= was,
                      Double(r.cpuNanos - was) / (interval * 1e9) * 100 < BuildHelpers.idlePercent else { return nil }
                return r.pid
            })
            return RunningList.build(rows, apps: apps, myUID: getuid(), unreadable: used > readable ? used - readable : 0,
                                     helpers: helpers, idle: idle, hosts: hosts, simulators: simulators, squeezed: SwapProbe.squeezed(rows.filter { $0.uid == getuid() }.map(\.pid)))
        }.value
        running = list
        lastCPU = Dictionary(rows.map { ($0.pid, $0.cpuNanos) }, uniquingKeysWith: { a, _ in a })
        lastCPURead = readAt
        return true
    }

    /// Each process's CPU time at the last read: a build helper, and a simulator with an app open in it, get their Quit only once two reads show them idle.
    @ObservationIgnored private var lastCPU: [Int32: UInt64] = [:]
    @ObservationIgnored private var lastCPURead: Date?

    /// The apps My jobs' jobs run in (`RunningList.hosts`), as of the last read.
    private(set) var hosts: Set<String> = []

    /// Everything running, biggest first (Free up memory's full list).
    private(set) var running: [RunningEntry] = []

    func loop() async {
        while !Task.isCancelled {
            await refresh()
            try? await Task.sleep(for: .seconds(5))
        }
    }

    /// - note: what his question said of it.
    func quit(_ c: Candidate, note: RunningEntry.Note? = nil) {
        guard c.simulator != nil else {
            Task {
                guard await isStillFree(c, told: note) else { message = c.jobBegan; return }
                JobsProbe.quit(c)
                message = tf(.jobsAskedQuit, ["app": c.title])
                try? await Task.sleep(for: .seconds(2))
                await refresh()
            }
            return
        }
        let said = tf(.simulatorClosing, ["name": c.title])
        message = said
        JobsProbe.quit(c) { answer in
            if let why = answer.refusal(of: c) { self.message = why } else if self.message == said { self.message = nil }
            Task { await self.refresh() }
        }
    }

    /// Whether what he said yes to is as his question had it. A job begins while one stands: in an app, or a build in the daemon of its tool, which had its Quit for being idle.
    private func isStillFree(_ c: Candidate, told note: RunningEntry.Note?) async -> Bool {
        switch note {
        case .mayRunAJob: return true
        case .buildHelper: return await Task.detached(priority: .userInitiated) { !JobsProbe.isWorking(c) }.value
        default: return await !control.appsWithJobs().contains(c.appPath)
        }
    }

    /// His yes to several at once, on a list that names no app a job runs in: Optimize's in the preview, gamer mode's. One that a job has begun in since stays open.
    /// - news: what he is told, a simulator's refusal added to it seconds later.
    /// - Returns: what was asked to quit.
    @discardableResult func quit(_ all: [Candidate], news: Binding<String?>) async -> [Candidate] {
        let held = await control.appsWithJobs()
        let asked = all.filter { !held.contains($0.appPath) }
        news.wrappedValue = Candidate.quitNews(asked, stay: all.filter { held.contains($0.appPath) })
        for c in asked {
            JobsProbe.quit(c) { answer in
                if let why = answer.refusal(of: c) { news.wrappedValue = [news.wrappedValue, why].compactMap { $0 }.joined(separator: "\n") }
            }
        }
        return asked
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
                        if c.simulator != nil {
                            Image(systemName: "iphone").foregroundStyle(Neon.cyan).frame(width: 28, height: 28)
                        } else if c.servicePID != nil {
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
        } message: { Text(pending?.quitBody() ?? "") }
    }
}

/// Everything running — apps, background helpers, macOS's own — biggest first (owner, 2026-11-14, DECISIONS), and before it whose memory lies in swap (T293). Quit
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
        let swapped = RunningList.swapped(entries)
        VStack(alignment: .leading, spacing: 8) {
            if !swapped.isEmpty {
                Eyebrow(text: t(.swapTitle))
                Text(t(.swapNote)).font(.system(size: 11)).foregroundStyle(theme.dim).fixedSize(horizontal: false, vertical: true)
                ForEach(swapped) { row($0, swapped: true) }
                Spacer().frame(height: 10)
            }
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
            Button(t(.commonQuit)) { if let c = pending { store.quit(c, note: pendingNote) } }
            Button(t(.commonCancel), role: .cancel) {}
        } message: { Text(pending?.quitBody(note: pendingNote) ?? "") }
    }

    /// - swapped: a row of the swap's own list, which counts that part of its memory alone.
    private func row(_ e: RunningEntry, swapped: Bool = false) -> some View {
        RowCard {
            HStack(spacing: 12) {
                if e.kind == .app || e.kind == .backgroundApp, e.id.hasSuffix(".app") {
                    Image(nsImage: FileIcons.icon(e.id)).resizable().frame(width: 24, height: 24)
                } else {
                    Image(systemName: e.kind == .macOS ? "applelogo" : e.kind == .service ? "gearshape.2" : e.kind == .simulator ? "iphone" : "terminal")
                        .foregroundStyle(theme.dim).frame(width: 24, height: 24)
                }
                VStack(alignment: .leading, spacing: 2) {
                    Text(e.title).font(.system(size: 13, weight: .semibold)).foregroundStyle(theme.text)
                    if swapped {
                        Text(tf(.swapRow, ["part": Format.bytes(min(e.squeezed, e.bytes)), "whole": Format.bytes(e.bytes)])).font(.system(size: 11)).monospacedDigit().foregroundStyle(theme.dim)
                    }
                    if let note = e.note { Text(note.text).font(.system(size: 11)).foregroundStyle(theme.dim) }
                }
                Spacer()
                if e.processCount > 1, !swapped {
                    Text(tf(.runningProcesses, ["count": numberText(e.processCount)])).font(.system(size: 11)).monospacedDigit().foregroundStyle(theme.dim)
                }
                Text(Format.bytes(swapped ? min(e.squeezed, e.bytes) : e.bytes)).font(.system(size: 12, weight: .semibold)).monospacedDigit().foregroundStyle(swapped ? Neon.amber : Neon.cyan)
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
                if store.lastRead == nil {
                    if store.unread {
                        Text(t(.refusalProcessesUnread)).font(.system(size: 12)).foregroundStyle(theme.dim)
                    } else {
                        ProgressView().controlSize(.small)
                    }
                } else {
                    SuggestionList(plan: plan, store: store)
                }
                Text(tf(.optNeverSuggested, ["app": ThisApp.name]))
                    .font(.system(size: 11)).foregroundStyle(theme.dim)
                RunningListView(entries: store.running, store: store)
            }
            .padding(24)
        }
        .whileSeen { await store.loop() }
    }
}

struct JobsView: View {
    @State private var store = JobsStore(showsFreeUp: false)
    @State private var asking = JobAsking()

    var body: some View {
        // Reads nothing that changes: each section reads its own part (T145b), so a read draws only what it changed.
        let demo = DemoJobs.shown
        PageScroll {
            VStack(alignment: .leading, spacing: 18) {
                PageHeader(title: PulseSection.jobs.title,
                           subtitle: tf(.jobsSubtitle, ["app": ThisApp.name, "time": Format.duration(RunOrder.joinDelay)]))
                JobsBoard(store: store, asking: asking)
                if !demo { PausedSessionRows(store: store) }
            }
            .padding(24)
        }
        .modifier(AsksBeforeEnding(asking: asking, control: store.control))
        .whileSeen { await store.loop() }
    }
}

/// The sessions heavy-run paused, in a view of their own: the snapshot they come from also carries the reservations' memory, which changes on every read while a heavy job
/// runs (T145b).
private struct PausedSessionRows: View {
    @Environment(\.pulseTheme) private var theme
    let store: JobsStore

    var body: some View {
        if let paused = store.snapshot?.paused, !paused.isEmpty {
            Eyebrow(text: t(.jobsPausedSessions))
            ForEach(paused, id: \.session) { p in
                RowCard {
                    HStack {
                        Image(systemName: "pause.circle").foregroundStyle(Neon.amber).frame(width: 28)
                        Text(store.control.agents.name(of: p.cwd) ?? p.project).font(.system(size: 13, weight: .semibold)).foregroundStyle(theme.text)
                        Spacer()
                        Text(tf(.jobsSince, ["time": p.since])).font(.system(size: 12)).foregroundStyle(theme.dim)
                    }
                }
            }
        }
    }
}
