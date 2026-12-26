import Foundation
import PulseCore
import PulseText
import PulseProbes

/// One reading of everything the dashboard shows. Optional fields stay nil when a read failed — the UI prints "—".
struct Sample: Sendable {
    var time: Date
    var memory: MemorySnapshot?
    var cpu: Double?
    var gpu: Double?
    var gpuMemory: UInt64?
    var disk: SystemProbe.Disk?
    /// The disk while it fills up (T299), and who writes; both nil at any other time, and the second while nobody can say.
    var filling: DiskFall.Filling?
    var writer: DiskWriter?
    /// macOS clears old files after a restart, so the free space still rises (T311).
    var isClearing = false
    /// How much memory macOS moves to the SSD (T316).
    var swap = SwapWatch()
    var thermal: ProcessInfo.ThermalState
    var temperatures: TemperatureSummary
    var battery: BatterySnapshot?
    /// macOS lists no battery; `battery` is nil too when one that is there could not be read.
    var hasNoBattery = false
    var groups: [GroupSummary]?
    /// The heavy job holding the lock, re-read every 30 s; nil when none runs.
    var job: RunningJob?
    /// T25: renders and the heavy job with their time left, for the menu bar's bottom row and the preview's job row.
    var longJobs: [LongJob] = []
    /// T42: the app using the most processor and Spotlight's share since the last process read; nil until the list was
    /// read twice in a row (only while a view that lists groups is open).
    var cpuUse: CPUUse.Reading?
    /// T43: the processes that hold the leak rule after this read; nil when the processes were not read.
    var leaks: [LeakFinding]?
    /// Crash reporters left spinning (`StuckWatch`); nil when the processes were not read.
    var stuck: [StuckFinding]?
}

/// Owns the probes and runs off the main actor, so no system call ever stalls drawing.
actor Sampler {
    private let system = SystemProbe()
    private let processes = ProcessProbe.shared
    private let groupMemo = GroupMemo()
    private let sensors = SensorProbe()
    private let myUID = getuid()
    /// Each pid's CPU time at the last process read, for T42's per-app share. Cleared when the reads stop for longer
    /// than `cpuGap`: a share averaged over the minutes no view was open would describe the past, not now.
    private var lastCPU: [Int32: UInt64] = [:]
    private var lastCPURead: Date?
    private var lastCPUUse: CPUUse.Reading?
    private static let cpuGap: TimeInterval = 15
    /// T43: each process's lowest footprint per clock hour, fed by every process read (at least one a minute).
    private var leakWatch = LeakWatch()
    private var stuckWatch = StuckWatch()

    /// Slow-changing or costly reads are cached and refreshed on their own clock (measured 2026-11-12, release build):
    /// sensors 21.6 ms wall / 1.6 ms CPU for 31 sensors, most of it in the system's HID service; battery
    /// 0.8 ms; memory, CPU and GPU together < 0.03 ms, and the disk's free space — those are read every time.
    private var fall = DiskFall()
    private var swap = SwapWatch()
    /// What each process had written at two earlier reads of the list (`EarlierLooks`): against them `DiskWriters` tells who writes. Held against one alone, made anew every half
    /// minute, the look right after it compared over two seconds and could name another program.
    private var written: [DiskWriters.Before] = []
    private var battery = Cached<(read: BatterySnapshot?, none: Bool)>(every: 30)
    private var temps = Cached<TemperatureSummary>(every: 15)
    /// lock.json + one reservation (+ ledger.csv while a job runs): a few small files, for the job alerts.
    private var job = Cached<RunningJob?>(every: 30)
    /// render-run's state files, and the frames each render's output folder holds: 30 s unseen, 10 s while the preview
    /// is open (the frame count walks the output folder two levels deep).
    private var renders = Cached<[LongJob]>(every: 30)

    private func keepWritten(_ rows: [ProcessRow], at now: Date) {
        written = EarlierLooks.with(written, at: now, time: \.at) { .init(rows, at: now) }
    }

    /// Who writes while the disk fills up: the process list is read for it then, at each look.
    private func writer(_ filling: DiskFall.Filling, now: Date) -> DiskWriter? {
        guard let rows = processes.read(includeUnreadable: true) else { return nil }
        defer { keepWritten(rows, at: now) }
        let kept = EarlierLooks.pair(written, now: now, time: \.at)
        return DiskWriters.biggest(rows, before: kept?.before, older: kept?.older, now: now, filling: filling,
                                   name: { self.groupMemo.kind(of: $0, myUID: self.myUID, isElectron: { self.processes.isElectron(appPath: $0) }).1 }) { pids in
            let whose = owners(of: pids, rows)
            return Dictionary(uniqueKeysWithValues: pids.compactMap { pid in whose.found(pid).flatMap { f in f.owner.map { _ in (pid, f.name) } } })
        }
    }

    private func owners(of pids: [Int32], _ rows: [ProcessRow]) -> JobOwners {
        OwnerMemory.shared.take(ActiveWork.owners(of: Set(pids), in: rows, myUID: myUID, projectsRoot: JobsProbe.projectsRoot, underLaunchd: LaunchdProbe.shared.says,
                                                  chatName: ChatNames.shared.name, chatIDs: ChatNames.shared.ids, startedBy: ProcessProbe.startedBy,
                                                  cwd: ProcessProbe.cwd, arguments: ProcessProbe.arguments))
    }

    /// `withGroups`: read every process (1.9 ms) — only while a view that lists them is open.
    /// `visible`: something on screen shows temperatures, so they refresh every 4 s instead of 15 s.
    /// `renderFacts`: what Steinra has paused of render-run's renders, by pid (`WorkControl.renderFacts`). Whether one waits, or was
    /// stopped by somebody else, is read here with the renders: My jobs' list can be hours old.
    func sample(withGroups: Bool, visible: Bool, renderFacts: [Int32: WorkControl.RenderFacts] = [:]) -> Sample {
        let now = Date()
        let memory = system.memory()
        let gpu = system.gpu()
        let d = system.disk()
        fall.take(d?.free, at: now)
        swap.take(memory?.swapUsed, at: now)
        // What macOS moves out of the memory shows with no program (T304).
        let whoWrites = fall.filling.flatMap { f in DiskWriter.swap(swap.grown, filling: f) ?? writer(f, now: now) }
        let b = battery.value(now) { (BatteryProbe.read(), BatteryProbe.isAbsent) }
        let t = temps.value(now, every: visible ? 4 : 15) { TemperatureSummary(sensors: sensors.read()) }
        let j = job.value(now) { () -> RunningJob? in
            guard var found = JobsProbe.runningJob() else { return nil }
            found.agent = owners(of: [found.pid], processes.read(includeUnreadable: true) ?? [])[found.pid]
            return found
        }
        let r = renders.value(now, every: visible ? 10 : 30) {
            let live = JobsProbe.renders().filter { !$0.state.atGate }
            guard !live.isEmpty else { return [] }
            let list = processes.read(includeUnreadable: true) ?? []
            let seen = RenderRuns.glance(live.map(\.state.pid), rows: list, arguments: ProcessProbe.arguments)
            let whose = owners(of: live.map(\.state.pid), list)
            return live.filter { !seen.waiting.contains($0.state.pid) }.map { r in
                let facts = renderFacts[r.state.pid]
                var job = LongJob.render(r.state, framesDone: r.framesDone, now: now, paused: facts?.held == true || seen.stopped.contains(r.state.pid),
                                         pausedFor: facts?.pausedFor ?? 0)
                job.agent = whose[r.state.pid]
                return job
            }
        }
        var groups: [GroupSummary]?
        var cpuUse: CPUUse.Reading?
        var leaks: [LeakFinding]?
        var stuck: [StuckFinding]?
        // No process list: groups, CPU use and the leak watch stay unread for this sample, not "nothing runs" (T123).
        if withGroups, let memory, let rows = processes.read() {
            let since = lastCPURead.map { now.timeIntervalSince($0) } ?? 0
            let isElectron = { self.processes.isElectron(appPath: $0) }, simulators = Simulators.names(SimulatorProbe.open(rows))
            // A page that opens has it read again at once: over a few milliseconds a share says nothing, so the last one stands.
            if lastCPURead == nil || since < 0 || since >= SystemProbe.leastWindow {
                lastCPUUse = since <= Self.cpuGap
                    ? CPUUse.read(rows, previous: lastCPU, interval: since, cores: ProcessInfo.processInfo.activeProcessorCount, now: now, simulators: simulators,
                                  kind: { self.groupMemo.kind(of: $0, myUID: self.myUID, isElectron: isElectron) })
                    : nil
                lastCPU = Dictionary(rows.map { ($0.pid, $0.cpuNanos) }, uniquingKeysWith: { a, _ in a })
                lastCPURead = now
            }
            cpuUse = lastCPUUse
            let readable = rows.reduce(UInt64(0)) { $0 + $1.footprint }
            // Root processes and the kernel cannot be read without root; what the Mac uses beyond the readable sum is theirs.
            let unreadable = memory.used > readable ? memory.used - readable : 0
            groups = Grouper.summarize(rows, myUID: myUID, unreadable: unreadable, isElectron: isElectron, memo: groupMemo, simulators: simulators)
            leaks = leakWatch.observe(rows.map { r in
                let (g, name) = groupMemo.kind(of: r, myUID: myUID, isElectron: isElectron)
                let shown = simulators[r.pid].map { Simulators.leakName(r.path, in: $0) } ?? Grouper.leakName(r.path, shown: name)
                return WatchedProcess(pid: r.pid, started: r.started, path: r.path, name: shown, group: g, footprint: r.footprint)
            }, at: now)
            stuck = stuckWatch.observe(rows, myUID: myUID, at: now)
            keepWritten(rows, at: now)
        }
        return Sample(time: now, memory: memory, cpu: system.cpuPercent(), gpu: gpu.utilization, gpuMemory: gpu.memoryInUse,
                      disk: d, filling: fall.filling, writer: whoWrites, isClearing: system.isClearing(now: now), swap: swap, thermal: system.thermalState(), temperatures: t, battery: b.read, hasNoBattery: b.none, groups: groups, job: j,
                      longJobs: LongJobs.current(heavy: j, renders: r, now: now), cpuUse: cpuUse, leaks: leaks, stuck: stuck)
    }
}

