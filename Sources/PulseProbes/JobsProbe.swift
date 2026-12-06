import AppKit
import Darwin
import Foundation
import PulseCore
import Synchronization

/// Reads the heavy-run / render-run state from disk (never writes it) and the running apps Pulse may suggest closing;
/// `quit` ends the one the owner confirmed.
public enum JobsProbe {
    public struct Render: Sendable, Identifiable, Equatable {
        public var state: RenderState
        public var framesDone: Int
        public var id: Int32 { state.pid }
    }

    public struct Note: Sendable, Identifiable, Hashable {
        public var project: String
        public var text: String
        public var id: String { project + text }
    }

    /// Equatable so a page sets it only when a read changed something (T92).
    public struct Snapshot: Sendable, Equatable {
        public var lock: HeavyLock?
        public var reservations: [Reservation]
        public var paused: [PausedSession]
        public var renders: [Render]
        public var notes: [Note]
        public var ledger: [LedgerRow]

        /// Nothing from heavy-run: what My jobs reads in T102's demo, which shows no file of the owner's.
        public static let none = Snapshot(lock: nil, reservations: [], paused: [], renders: [], notes: [], ledger: [])
    }

    static var heavyDir: String { NSHomeDirectory() + "/.claude/heavy" }

    public static func read() -> Snapshot {
        let fm = FileManager.default
        func json(_ path: String) -> [String: Any]? {
            (try? Data(contentsOf: URL(fileURLWithPath: path))).flatMap { try? JSONSerialization.jsonObject(with: $0) as? [String: Any] }
        }
        func files(_ dir: String, _ ext: String) -> [String] {
            ((try? fm.contentsOfDirectory(atPath: dir)) ?? []).filter { $0.hasSuffix(ext) }.map { dir + "/" + $0 }
        }
        let lock = json(heavyDir + "/lock.json").flatMap(HeavyLock.init(json:)).flatMap { isAlive($0.pid) ? $0 : nil }
        let reservations = files(heavyDir + "/reserved", ".json").compactMap { json($0).flatMap(Reservation.init(json:)) }
            .filter { isAlive($0.pid) }
        let paused = files(heavyDir + "/paused", ".json").compactMap { json($0).map(PausedSession.init(json:)) }
        let ledger = Ledger.parse((try? String(contentsOfFile: heavyDir + "/ledger.csv", encoding: .utf8)) ?? "")
        return Snapshot(lock: lock, reservations: reservations, paused: paused, renders: renders(), notes: notes(),
                        ledger: ledger)
    }

    /// Only what the alert rules need, without the renders, notes and skill table `read()` also parses: the lock, its
    /// reservation and — only while a job runs — the ledger for its typical duration. nil when no job holds the lock
    /// or it waits for memory (a waiting job takes nothing yet).
    public static func runningJob() -> RunningJob? {
        func json(_ path: String) -> [String: Any]? {
            (try? Data(contentsOf: URL(fileURLWithPath: path))).flatMap { try? JSONSerialization.jsonObject(with: $0) as? [String: Any] }
        }
        guard let lock = json(heavyDir + "/lock.json").flatMap(HeavyLock.init(json:)), lock.running, isAlive(lock.pid) else { return nil }
        let reservation = json(heavyDir + "/reserved/\(lock.pid).json").flatMap(Reservation.init(json:))
        let ledger = Ledger.parse((try? String(contentsOfFile: heavyDir + "/ledger.csv", encoding: .utf8)) ?? "")
        return RunningJob(name: lock.name, needGB: lock.needGB, usedGB: reservation?.usedGB, started: lock.started,
                          typicalSeconds: Ledger.typicalSeconds(lock.name, rows: ledger))
    }

    /// render-run registers running renders in `/tmp/claude-<uid>/claude-renders`, a folder shells inside and outside the
    /// Claude Code sandbox both write (since 2026-11-14, SCAN_PLAN 7). Pulse's own TMPDIR (/var/folders/…/T) is read too:
    /// it is render-run's fallback when /tmp/claude-<uid> is not the user's, and where a copy older than that fix writes.
    static func renderDirs() -> [String] {
        let uid = getuid()
        let tmp = (NSTemporaryDirectory() as NSString).standardizingPath
        return Array(Set([tmp + "/claude-renders", "/tmp/claude-\(uid)/claude-renders", "/private/tmp/claude-\(uid)/claude-renders"]
            .map { ($0 as NSString).resolvingSymlinksInPath }))
    }

    public static func renders() -> [Render] { renders(in: renderDirs()) }

    static func renders(in dirs: [String]) -> [Render] {
        dirs.flatMap { dir in
            ((try? FileManager.default.contentsOfDirectory(atPath: dir)) ?? []).filter { $0.hasSuffix(".state") }.compactMap { f -> Render? in
                guard let text = try? String(contentsOfFile: dir + "/" + f, encoding: .utf8), let s = RenderState(text: text),
                      isRun(s) else { return nil }
                return Render(state: s, framesDone: countFrames(s.out, newerThan: s.stamp))
            }
        }
    }

    /// render-run writes `start` (whole seconds) just after its own process starts. A process that started later holds
    /// the pid of a render-run that was killed and left its `.state` behind: not this render, and its row's Stop and
    /// Pause must not reach it (T39). `slack` covers the whole-second rounding.
    static func isRun(_ s: RenderState, slack: TimeInterval = 5) -> Bool {
        guard let started = ProcessProbe.started(s.pid) else { return false }
        return started <= s.start.addingTimeInterval(slack)
    }

    /// Image files in the output folder (two levels deep) written after the run's stamp file — render-run's own count.
    static func countFrames(_ out: String, newerThan stamp: String) -> Int {
        guard !out.isEmpty else { return 0 }
        let fm = FileManager.default
        let since = (try? fm.attributesOfItem(atPath: stamp)[.modificationDate] as? Date) ?? .distantPast
        let exts: Set<String> = ["png", "exr", "jpg", "jpeg", "tif", "tiff"]
        let root = URL(fileURLWithPath: out)
        guard let e = fm.enumerator(at: root, includingPropertiesForKeys: [.contentModificationDateKey], options: [.skipsHiddenFiles]) else { return 0 }
        var n = 0
        while let u = e.nextObject() as? URL {
            if e.level > 2 { e.skipDescendants(); continue }
            guard exts.contains(u.pathExtension.lowercased()) else { continue }
            if let d = try? u.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate, d > since { n += 1 }
        }
        return n
    }

    /// "## Running now" lines from every project's contextwindows.md under ~/Desktop/Projects.
    static func notes(root: String = NSHomeDirectory() + "/Desktop/Projects") -> [Note] {
        let fm = FileManager.default
        let seen = notesSeen.withLock { $0 }
        var next: [String: NotesEntry] = [:]
        let out = ((try? fm.contentsOfDirectory(atPath: root)) ?? []).sorted().flatMap { p -> [Note] in
            let path = root + "/" + p + "/contextwindows.md"
            guard let attrs = try? fm.attributesOfItem(atPath: path), let date = attrs[.modificationDate] as? Date,
                  let size = (attrs[.size] as? NSNumber)?.intValue else { return [] }
            let lines: [String]
            if let e = seen[path], e.date == date, e.size == size {
                lines = e.lines
            } else {
                guard let md = try? String(contentsOfFile: path, encoding: .utf8) else { return [] }
                lines = RunningNow.lines(md)
            }
            next[path] = NotesEntry(date: date, size: size, lines: lines)
            return lines.map { Note(project: p, text: $0) }
        }
        // A project gone from the folder leaves the memory too.
        notesSeen.withLock { $0 = next }
        return out
    }

    /// Each project's "Running now" lines, kept until its contextwindows.md changes date or size: My jobs asks every
    /// 5 s, and reading and parsing every project's file each time was a fifth of its background reads (T57).
    private struct NotesEntry: Sendable { let date: Date; let size: Int; let lines: [String] }
    private static let notesSeen = Mutex<[String: NotesEntry]>([:])

    /// EPERM means it exists (heavylib.alive learnt this the hard way, 2026-11-07).
    static func isAlive(_ pid: Int32) -> Bool {
        guard pid > 0 else { return false }
        return kill(pid, 0) == 0 || errno == EPERM
    }

    /// Running regular apps with the memory of every process inside their bundle.
    @MainActor public static func candidates(processes: [ProcessRow]) -> [Candidate] {
        var byApp: [String: UInt64] = [:]
        for r in processes { if let app = Grouper.outerApp(of: r.path) { byApp[app, default: 0] += r.footprint } }
        let front = NSWorkspace.shared.frontmostApplication?.bundleURL?.path
        let apps = NSWorkspace.shared.runningApplications.compactMap { a -> Candidate? in
            guard a.activationPolicy == .regular, let path = a.bundleURL?.path else { return nil }
            return Candidate(name: a.localizedName ?? (path as NSString).lastPathComponent, appPath: path,
                             bundleID: a.bundleIdentifier ?? "", bytes: byApp[path] ?? 0, isFrontmost: path == front)
        }
        return apps + SafeServices.candidates(processes, myUID: getuid())
    }

    /// Every app macOS reports as running — Dock apps and background (menu bar, helper) apps — for `RunningList`.
    @MainActor public static func runningApps() -> [RunningApp] {
        let front = NSWorkspace.shared.frontmostApplication?.bundleURL?.path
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

    /// A normal quit for an app; SIGTERM for a service (launchd restarts it when something needs it). Services are
    /// re-checked by path right before the signal, so a recycled pid never gets it.
    @MainActor public static func quit(_ c: Candidate) {
        if let pid = c.servicePID {
            var buf = [CChar](repeating: 0, count: Int(MAXPATHLEN) * 4)
            let len = proc_pidpath(pid, &buf, UInt32(buf.count))
            guard len > 0, String(decoding: buf.prefix(Int(len)).map { UInt8(bitPattern: $0) }, as: UTF8.self) == c.appPath else { return }
            kill(pid, SIGTERM)
            kill(pid, SIGCONT)  // a paused service handles the TERM only once it runs again
        } else {
            ProcessControl.quit(NSWorkspace.shared.runningApplications.filter {
                isCopy(bundleID: $0.bundleIdentifier, path: $0.bundleURL?.path, of: c)
            })
        }
    }

    /// The running copies of a candidate app: by bundle id, or — an app whose Info.plist names none — by its bundle's
    /// path (T39: such an app was suggested, and its Quit matched nothing while the page said it had asked).
    static func isCopy(bundleID: String?, path: String?, of c: Candidate) -> Bool {
        c.bundleID.isEmpty ? path == c.appPath : bundleID == c.bundleID
    }
}
