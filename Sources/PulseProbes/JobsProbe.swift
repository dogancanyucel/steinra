import AppKit
import Darwin
import Foundation
import os
import PulseCore
import Synchronization

/// Reads the heavy-run / render-run state from disk (never writes it) and the running apps Pulse may suggest closing;
/// `quit` ends the one the owner confirmed.
public enum JobsProbe {
    /// Equatable so a page sets it only when a read changed something (T92).
    public struct Snapshot: Sendable, Equatable {
        public var lock: HeavyLock?
        public var reservations: [Reservation]
        public var paused: [PausedSession]
        public var renders: [RenderRun]
        /// heavy-run's ledger (`Ledger.runs`): how long the earlier runs of each name took.
        public var heavyRuns: [String: [Double]]

        /// Every process it names: a list of processes that lacks one was read before that one began.
        public var pids: Set<Int32> { Set(renders.map(\.id) + reservations.map(\.pid) + (lock.map { [$0.pid] } ?? [])) }

        /// Nothing from heavy-run: what My jobs reads in T102's demo, which shows no file of the owner's.
        public static let none = Snapshot(lock: nil, reservations: [], paused: [], renders: [], heavyRuns: [:])
    }

    static var heavyDir: String { NSHomeDirectory() + "/.claude/heavy" }

    public static func read() -> Snapshot {
        let lock = heavyLock(heavyDir + "/lock.json")
        let paused = pausedSessions(in: heavyDir + "/paused", lock: lock)
        return Snapshot(lock: lock, reservations: reservations(), paused: paused, renders: renders(), heavyRuns: ledgerFile.runs(heavyDir + "/ledger.csv"))
    }

    /// heavy-run's lock alone, for a reader of the process list.
    public static func lock() -> HeavyLock? { heavyLock(heavyDir + "/lock.json") }

    /// A JSON file and its date; nil when there is none or it is half written.
    private static func json(_ path: String) -> (json: [String: Any], modified: Date)? {
        guard let data = try? Data(contentsOf: URL(fileURLWithPath: path)),
              let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let date = try? FileManager.default.attributesOfItem(atPath: path)[.modificationDate] as? Date else { return nil }
        return (json, date)
    }

    /// heavy-run's lock, while the heavy-run that wrote it lives.
    static func heavyLock(_ path: String) -> HeavyLock? {
        guard let f = json(path), let lock = HeavyLock(json: f.json, modified: f.modified), wrote(lock.pid, by: f.modified) else { return nil }
        return lock
    }

    /// Sessions pause only for a running job: killed outright, heavy-run leaves their files behind, and the page said
    /// "Paused sessions" over sessions that worked (T148).
    static func pausedSessions(in dir: String, lock: HeavyLock?) -> [PausedSession] {
        guard lock?.running == true else { return [] }
        return ((try? FileManager.default.contentsOfDirectory(atPath: dir)) ?? []).filter { $0.hasSuffix(".json") }
            .compactMap { json(dir + "/" + $0).map { PausedSession(json: $0.json) } }
    }

    /// Whether the process with this pid can have written a file last changed then. One started after it took the pid of a
    /// heavy-run that was killed: kill(pid, 0) alone drew a heavy job nobody ran and gave its name to another's row (T148).
    static func wrote(_ pid: Int32, by modified: Date, slack: TimeInterval = 2) -> Bool {
        guard isAlive(pid) else { return false }
        // A start macOS will not tell is another user's process, root's as a rule: heavy-run is the owner's, so its pid was
        // taken. Read as "may be", a killed heavy-run's lock stood on the page until that process ended (T196).
        return ProcessProbe.started(pid).map { $0 <= modified.addingTimeInterval(slack) } ?? false
    }

    /// heavy-run's live reservations: also read by the run order's own tick, which names rows by them (T143).
    public static func reservations() -> [Reservation] { reservations(in: heavyDir + "/reserved") }

    static func reservations(in dir: String) -> [Reservation] {
        ((try? FileManager.default.contentsOfDirectory(atPath: dir)) ?? []).filter { $0.hasSuffix(".json") }
            .compactMap { name in
                json(dir + "/" + name).flatMap { f in
                    Reservation(json: f.json).flatMap { wrote($0.pid, by: f.modified) || isHeavyRun(ProcessProbe.arguments($0.pid)) ? $0 : nil }
                }
            }
    }

    /// heavy-run itself holds the pid. After the clock was set back its file, written anew every 2 s, is older than its process, and
    /// the job lost its name and its row's key until the clock had caught up (T205).
    static func isHeavyRun(_ arguments: [String]?) -> Bool { arguments?.contains { ($0 as NSString).lastPathComponent == "heavy_run.py" } ?? false }

    /// Only what the alert rules need, without the renders `read()` also parses: the lock, its
    /// reservation and — only while a job runs — how long its earlier runs took. nil when no job holds the lock
    /// or it waits for memory (a waiting job takes nothing yet).
    public static func runningJob() -> RunningJob? {
        guard let lock = heavyLock(heavyDir + "/lock.json"), lock.running else { return nil }
        let reservation = json(heavyDir + "/reserved/\(lock.pid).json").flatMap { Reservation(json: $0.json) }
        return RunningJob(name: lock.name, needGB: lock.needGB, usedGB: reservation?.usedGB, started: lock.started,
                          runs: PastRuns.heavy(lock.name, in: ledgerFile.runs(heavyDir + "/ledger.csv")), pid: lock.pid)
    }

    static let ledgerFile = LedgerFile()

    /// render-run registers running renders in `/tmp/claude-<uid>/claude-renders`, a folder shells inside and outside the
    /// Claude Code sandbox both write (since 2026-11-14, SCAN_PLAN 7). Pulse's own TMPDIR (/var/folders/…/T) is read too:
    /// it is render-run's fallback when /tmp/claude-<uid> is not the user's, and where a copy older than that fix writes.
    static func renderDirs() -> [String] {
        let uid = getuid()
        let tmp = (NSTemporaryDirectory() as NSString).standardizingPath
        return Array(Set([tmp + "/claude-renders", "/tmp/claude-\(uid)/claude-renders", "/private/tmp/claude-\(uid)/claude-renders"]
            .map { ($0 as NSString).resolvingSymlinksInPath }))
    }

    public static func renders() -> [RenderRun] { renders(in: renderDirs()) }

    static func renders(in dirs: [String]) -> [RenderRun] {
        dirs.flatMap { dir in
            ((try? FileManager.default.contentsOfDirectory(atPath: dir)) ?? []).filter { $0.hasSuffix(".state") }.compactMap { f -> RenderRun? in
                guard let text = SmallFile.text(dir + "/" + f, largest: 64 << 10), let s = RenderState(text: text),
                      isRun(s) else { return nil }
                return RenderRun(state: s, framesDone: s.out.isEmpty ? nil : countFrames(outFolder(s), newerThan: s.stamp, started: s.start))
            }
        }
    }

    /// render-run writes `start` (whole seconds) just after its own process starts. A process that started later holds
    /// the pid of a render-run that was killed and left its `.state` behind: not this render, and its row's Stop and
    /// Pause must not reach it (T39). `slack` covers the whole-second rounding.
    /// The process must be render-run itself: a shell inside Claude Code's sandbox writes this folder too, and a `.state`
    /// naming any other program of the owner's had Steinra pause it on a hot chip, outside the sandbox (T150).
    static func isRun(_ s: RenderState, slack: TimeInterval = 5) -> Bool {
        guard let started = ProcessProbe.started(s.pid) else { return false }
        return started <= s.start.addingTimeInterval(slack) && isRenderRun(ProcessProbe.arguments(s.pid))
    }

    /// `bash [-x] …/render-run.sh run …`: the script stands right after its shell.
    static func isRenderRun(_ arguments: [String]?) -> Bool {
        arguments?.dropFirst().first { !$0.hasPrefix("-") }.map { ($0 as NSString).lastPathComponent == "render-run.sh" } ?? false
    }

    /// `--out` as render-run was given it: a relative one counts from render-run's own folder, not from Steinra's ("/"),
    /// where no frame was ever found and the render had no time left (T148).
    static func outFolder(_ s: RenderState) -> String {
        guard !s.out.isEmpty, !s.out.hasPrefix("/"), let cwd = ProcessProbe.cwd(s.pid) else { return s.out }
        return (cwd as NSString).appendingPathComponent(s.out)
    }

    /// Image files in the output folder (two levels deep) written after the run's stamp file — render-run's own count,
    /// which is 1 for an output that is one file written since.
    /// - started: what counts as new when the stamp is gone (render-run removes it as it ends); never "every file".
    static func countFrames(_ out: String, newerThan stamp: String, started: Date = .distantPast) -> Int {
        guard !out.isEmpty else { return 0 }
        let fm = FileManager.default
        let since = (try? fm.attributesOfItem(atPath: stamp)[.modificationDate] as? Date) ?? started
        let exts: Set<String> = ["png", "exr", "jpg", "jpeg", "tif", "tiff"]
        let root = URL(fileURLWithPath: out)
        guard let attributes = try? fm.attributesOfItem(atPath: root.resolvingSymlinksInPath().path) else { return 0 }
        if attributes[.type] as? FileAttributeType == .typeRegular {
            return (attributes[.modificationDate] as? Date).map { $0 > since } == true ? 1 : 0
        }
        guard let e = fm.enumerator(at: root, includingPropertiesForKeys: [.contentModificationDateKey], options: [.skipsHiddenFiles]) else { return 0 }
        var n = 0
        while let u = e.nextObject() as? URL {
            if e.level > 2 { e.skipDescendants(); continue }
            guard exts.contains(u.pathExtension.lowercased()) else { continue }
            if let d = try? u.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate, d > since { n += 1 }
        }
        return n
    }

    /// Where the owner keeps his projects.
    public static let projectsRoot = NSHomeDirectory() + "/Desktop/Projects"

    /// EPERM means it exists (heavylib.alive learnt this the hard way, 2026-11-07).
    static func isAlive(_ pid: Int32) -> Bool {
        guard pid > 0 else { return false }
        return kill(pid, 0) == 0 || errno == EPERM
    }

    /// Running regular apps with the memory of every process inside their bundle, macOS's services that start again by themselves, and the simulators left open.
    @MainActor public static func candidates(processes: [ProcessRow], simulators: [OpenSimulator] = [], now: Date = Date()) -> [Candidate] {
        var byApp: [String: UInt64] = [:]
        for r in processes { if let app = Grouper.outerApp(of: r.path) { byApp[app, default: 0] += r.footprint } }
        let front = FrontApp.path
        let apps = NSWorkspace.shared.runningApplications.compactMap { a -> Candidate? in
            guard a.activationPolicy == .regular, let path = a.bundleURL?.path else { return nil }
            return Candidate(name: a.localizedName ?? (path as NSString).lastPathComponent, appPath: path,
                             bundleID: a.bundleIdentifier ?? "", bytes: byApp[path] ?? 0, isFrontmost: path == front)
        }
        return apps + SafeServices.candidates(processes, myUID: getuid()) + simulators.filter { $0.isLeftOpen(now: now) }.map(\.candidate)
    }

    /// Every app macOS reports as running — Dock apps and background (menu bar, helper) apps — for `RunningList`.
    @MainActor public static func runningApps() -> [RunningApp] {
        let front = FrontApp.path
        return NSWorkspace.shared.runningApplications.compactMap { a in
            guard let path = a.bundleURL?.path else { return nil }
            let policy: RunningApp.Policy = switch a.activationPolicy {
            case .regular: .regular
            case .accessory: .accessory
            default: .prohibited
            }
            return RunningApp(bundleID: a.bundleIdentifier ?? "", path: path,
                              name: a.localizedName ?? (path as NSString).lastPathComponent, policy: policy, isFrontmost: path == front)
        }
    }

    /// Free memory as the gate counts it (`MemorySnapshot.forJobs`), in GB; nil when the kernel did not answer (never 0 —
    /// that reads as "full"). One figure for the tile and the gate: two had shown 14.7 and 10.5 GB at once (T36).
    public static func availableGB() -> Double? {
        SystemProbe().memory().map { Double($0.forJobs) / 1_073_741_824 }
    }

    /// Build tools' daemons by pid → the tool's name: only `java` processes' arguments are read (T40).
    public static func buildHelpers(_ rows: [ProcessRow]) -> [Int32: String] {
        var out: [Int32: String] = [:]
        for r in rows where BuildHelpers.mayBe(r) {
            if let args = ProcessProbe.arguments(r.pid), let tool = BuildHelpers.tool(arguments: args) { out[r.pid] = tool }
        }
        return out
    }

    /// Whether a build tool's daemon works now: it had its Quit for being idle, and a build may have begun while the question stood. A second of its processor time, for the page's
    /// own reads may lie a moment apart.
    public static func isWorking(_ helper: Candidate, used: (Int32) -> UInt64? = ProcessProbe.cpuNanos, wait: () -> Void = { Thread.sleep(forTimeInterval: 1) }) -> Bool {
        guard let pid = helper.servicePID, let before = used(pid) else { return false }
        let began = ContinuousClock.now
        wait()
        guard let after = used(pid), after >= before else { return false }
        return Double(after - before) / ((ContinuousClock.now - began) / .nanoseconds(1)) * 100 >= BuildHelpers.idlePercent
    }

    /// A normal quit for an app; SIGTERM for a service (launchd restarts it when something needs it); a simulator is shut down, which takes five seconds. Services are
    /// re-checked by path right before the signal, so a recycled pid never gets it.
    /// - told: how a simulator answered.
    @MainActor public static func quit(_ c: Candidate, told: @escaping @MainActor (SimulatorProbe.Answer) -> Void = { _ in }) {
        if c.simulator != nil {
            Task {
                let answer = await Task.detached(priority: .userInitiated) { SimulatorProbe.close(c) }.value
                Logger(subsystem: ThisApp.bundleID, category: "jobs").notice("a simulator closed: \(answer == .closed, privacy: .public)")
                told(answer)
            }
        } else if let pid = c.servicePID {
            var buf = [CChar](repeating: 0, count: Int(MAXPATHLEN) * 4)
            let len = proc_pidpath(pid, &buf, UInt32(buf.count))
            guard len > 0, String(decoding: buf.prefix(Int(len)).map { UInt8(bitPattern: $0) }, as: UTF8.self) == c.appPath else { return }
            kill(pid, SIGTERM)
            kill(pid, SIGCONT)  // a paused service handles the TERM only once it runs again
        } else {
            let running = NSWorkspace.shared.runningApplications
            ProcessControl.quit(copies(of: c, among: running.map { ($0.bundleIdentifier, $0.bundleURL?.path) }).map { running[$0] })
        }
    }

    /// Which of the running apps a candidate's Quit is for, by their places: the one at its path, which is the row he pressed. Every
    /// Unreal version has one bundle id: Quit on the idle 5.8 closed the 5.9 a job ran in too, which the list had left out for that
    /// job (T206). Moved since the list was read, it is found by its id; an app whose Info.plist names none only by its path (T39).
    /// Still in its place and not running, it has ended by itself, and what runs under its id is another row's.
    static func copies(of c: Candidate, among running: [(bundleID: String?, path: String?)],
                       onDisk: (String) -> Bool = { FileManager.default.fileExists(atPath: $0) }) -> [Int] {
        let there = running.indices.filter { running[$0].path == c.appPath }
        guard there.isEmpty, !c.bundleID.isEmpty, !onDisk(c.appPath) else { return there }
        return running.indices.filter { running[$0].bundleID == c.bundleID }
    }
}

/// The app he uses: the one in front or, while that is Steinra itself, the one before it. Free up memory said "never suggested: the app
/// in front" and suggested the one he had come from (T206).
@MainActor public enum FrontApp {
    private static var before: String?
    private static var watch: NSObjectProtocol?

    /// Once, at launch: from then on the app in front before Steinra is known.
    public static func startWatching() {
        guard watch == nil else { return }
        before = NSWorkspace.shared.frontmostApplication?.bundleURL?.path
        watch = NSWorkspace.shared.notificationCenter.addObserver(forName: NSWorkspace.didActivateApplicationNotification, object: nil, queue: .main) { note in
            let path = (note.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication)?.bundleURL?.path
            MainActor.assumeIsolated { if let path, path != Bundle.main.bundleURL.path { before = path } }
        }
    }

    static var path: String? {
        inFront(NSWorkspace.shared.frontmostApplication?.bundleURL?.path, before: before, own: Bundle.main.bundleURL.path)
    }
    nonisolated static func inFront(_ front: String?, before: String?, own: String) -> String? { front == own ? before : front }
}

/// heavy-run's ledger, parsed again only when the file's date or size changes (T145, 2026-12-18: 1,940 rows, 138 KB,
/// parsed on every My jobs read took 130 of the page's 1,236 busy ms a minute).
final class LedgerFile: @unchecked Sendable {
    private let lock = NSLock()
    private var key: (path: String, date: Date, size: UInt64)?
    private var parsed: [String: [Double]] = [:]

    /// `Ledger.runs` of the file; empty when there is none.
    func runs(_ path: String) -> [String: [Double]] {
        guard let attrs = try? FileManager.default.attributesOfItem(atPath: path),
              let date = attrs[.modificationDate] as? Date, let size = (attrs[.size] as? NSNumber)?.uint64Value else { return [:] }
        if let known = lock.withLock({ key.map { $0.path == path && $0.date == date && $0.size == size } == true ? parsed : nil }) {
            return known
        }
        let runs = Ledger.runs(Ledger.parse((try? String(contentsOfFile: path, encoding: .utf8)) ?? ""))
        lock.withLock { key = (path, date, size); parsed = runs }
        return runs
    }
}
