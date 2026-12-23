import Foundation
#if canImport(os)
import os
#endif
import PulseCore
import Synchronization

/// The gate's folder (`gate/` under Application Support on the Mac, `%LOCALAPPDATA%\Steinra\gate` on Windows; T27,
/// T51 part 4): how an agent's `steinra` command and Steinra talk without a socket or a network port. One writer per file:
/// - `requests/<id>.json` — the client that asked writes it, updates it (its job's pid) and removes it when done;
/// - `grants/<id>.json` — Steinra alone;
/// - `state.json` — Steinra alone, on every look (its time says Steinra runs);
/// - `done/<id>.json` — the client, once its job ended (exit code, for an agent that asked through MCP);
/// - `stops/<id>.json` — Windows only: MCP's cancel_job for the job, written by `steinra mcp`, read by the job's client,
///   removed at its end. Windows has no SIGTERM to reach the client; the owner's Cancel needs no file, as the client also
///   reads the state that names its job cancelled.
/// Shared by both platforms (PulseGateKit), so the Mac's and the laptop's agents speak one format.
public struct GateFiles: Sendable {
    public let root: URL
    public init(root: URL) { self.root = root }

    #if os(Windows)
    /// `%LOCALAPPDATA%\Steinra\gate`, beside the app's other files (`Settings.folder`). A test moves it by giving the
    /// process another LOCALAPPDATA.
    public init() {
        let base = ProcessInfo.processInfo.environment["LOCALAPPDATA"] ?? NSTemporaryDirectory()
        self.init(root: URL(fileURLWithPath: base).appendingPathComponent(ThisApp.name).appendingPathComponent("gate"))
    }
    #endif

    var requestsDir: URL { root.appendingPathComponent("requests") }
    var grantsDir: URL { root.appendingPathComponent("grants") }
    var doneDir: URL { root.appendingPathComponent("done") }
    var stopsDir: URL { root.appendingPathComponent("stops") }
    public var logsDir: URL { root.appendingPathComponent("logs") }
    var stateURL: URL { root.appendingPathComponent("state.json") }

    /// The Mac's unified log, category `gate`. Windows' Steinra has no log store yet: a failed write there shows as a
    /// stale state (`steinra status` says Steinra is not answering), which is how the agent learns of it.
    static func logError(_ text: String) {
        #if canImport(os)
        // Public: a string put in is written as "<private>" unless told, and every gate error read so (T150). These
        // sentences name a file of the gate's at most.
        Logger(subsystem: ThisApp.bundleID, category: "gate").error("\(text, privacy: .public)")
        #endif
    }

    /// An id names a file: anything but letters, digits and dashes could reach outside the folder.
    public static func isValidID(_ id: String) -> Bool {
        !id.isEmpty && id.count <= 64 && id.allSatisfy { $0.isASCII && ($0.isLetter || $0.isNumber || $0 == "-") }
    }

    public static func newID() -> String { UUID().uuidString.lowercased() }

    // MARK: - Client side

    /// Its command is written cut short: nothing reads it, and a long script inside it made a file no look opens (`largest`), a job that
    /// waited for ever on no list (T205). One still too large is refused here, where its agent hears of it.
    public func ask(_ request: GateRequest) throws {
        var short = request, left = 4096
        short.command = request.command.prefix { part in
            defer { left -= part.utf8.count }
            return left > 0
        }.map { $0.utf8.count > 4096 ? String($0.prefix(1000)) + "…" : $0 }
        guard try Self.encoder.encode(short).count <= Self.largest else { throw CocoaError(.fileWriteUnknown) }
        try write(short, to: requestsDir, id: request.id)
    }

    /// Withdraws a request (its job ended, or the agent gave up while waiting).
    public func withdraw(_ id: String) {
        guard Self.isValidID(id) else { return }
        try? FileManager.default.removeItem(at: requestsDir.appendingPathComponent(id + ".json"))
    }

    public func grant(_ id: String) -> GateGrant? { read(GateGrant.self, grantsDir, id) }

    public func request(_ id: String) -> GateRequest? { read(GateRequest.self, requestsDir, id) }

    public struct Done: Codable, Sendable, Equatable {
        public var id: String
        /// The job's exit code; 128 + n when signal n ended it; nil when nobody is left who saw it (its `steinra run` was killed).
        public var exitCode: Int32?
        public var endedAt: Date
        /// Set when the job ended while it waited, never started; nil when it ran (and in records written before).
        public var waitEnd: GateWaitEnd?
        /// Its `steinra run` was asked to stop and passed that on: how long it ran says nothing of a whole run, even when the job answered with exit 0.
        public var stopped: Bool?
        public init(id: String, exitCode: Int32?, endedAt: Date, waitEnd: GateWaitEnd? = nil, stopped: Bool? = nil) {
            self.id = id; self.exitCode = exitCode; self.endedAt = endedAt; self.waitEnd = waitEnd; self.stopped = stopped
        }
    }

    public func finish(_ done: Done) throws { try write(done, to: doneDir, id: done.id) }
    public func done(_ id: String) -> Done? { read(Done.self, doneDir, id) }

    /// A client's last step, however its run ended: the done record before the request leaves, so `stage` never
    /// finds neither and reads "starting" (T39: the start-failure path withdrew first).
    public func end(_ done: Done) {
        do { try finish(done) } catch {
            Self.logError("gate: done record not written: \(error.localizedDescription)")
        }
        withdraw(done.id)
        clearStop(done.id)
    }

    // MARK: - A stop asked of a client (Windows)

    /// Asks the job's client to stop: a waiting one leaves the line, a running one ends its job (MCP's cancel_job on
    /// Windows); only for a request that exists, or for a run_job whose `steinra run` has not asked yet and reads the stop before it
    /// waits or starts anything (T205: "unknown id" was said and the job ran).
    public func askToStop(_ id: String) throws {
        guard request(id) != nil || listedRequests().contains(id) || stage(id, now: Date()) == .starting else { throw CocoaError(.fileNoSuchFile) }
        try write(GateGrant(id: id, grantedAt: Date()), to: stopsDir, id: id)
    }

    public func stopAsked(_ id: String) -> Bool {
        Self.isValidID(id) && FileManager.default.fileExists(atPath: stopsDir.appendingPathComponent(id + ".json").path)
    }

    public func clearStop(_ id: String) {
        guard Self.isValidID(id) else { return }
        try? FileManager.default.removeItem(at: stopsDir.appendingPathComponent(id + ".json"))
    }

    /// How long an MCP job may show only its log before its `steinra run` has asked: that process opens Steinra
    /// for up to 30 s (`ensureRunning`) and then writes its request at once.
    public static let startGrace: TimeInterval = 120

    /// Where a job stands, read from its files and Steinra's state — what `job_status` answers.
    public enum Stage: Sendable, Equatable {
        case ended(Done)
        case running(GateState.Job)
        case waiting(GateState.Waiting)
        /// Its request is there, but Steinra's fresh state does not list it yet.
        case asked(name: String)
        /// Its request is there, and Steinra's state is stale.
        case steinraNotAnswering
        /// So it is, but the job was started: it runs on without Steinra. Called "waiting", its agent started the render again (T205).
        case runningUnseen(pid: Int32?)
        /// Only its log, younger than `startGrace`: its `steinra run` has not asked yet.
        case starting
        /// Only its log, older than `startGrace`: its `steinra run` ended without a record (killed, or the Mac
        /// restarted) — the log may say why.
        case endedWithoutRecord
        case unknown
    }

    /// - alive: whether a process still runs under that key: asked while Steinra is closed, since nobody looks then, and after a restart of
    ///   the computer a job was told as running on (T207).
    public func stage(_ id: String, now: Date, alive: ((JobKey) -> Bool)? = nil) -> Stage {
        guard Self.isValidID(id) else { return .unknown }
        func ended(_ done: Done) -> Stage { done.exitCode == nil && done.waitEnd == nil ? .endedWithoutRecord : .ended(done) }
        if let done = done(id) { return ended(done) }
        if let r = request(id) {
            guard let state = state(), state.isFresh(now: now) else {
                if let alive, !alive(r.client), !(r.child.map(alive) ?? false) { return .endedWithoutRecord }
                return r.child != nil || grant(id) != nil ? .runningUnseen(pid: r.child?.pid) : .steinraNotAnswering
            }
            if let j = state.running.first(where: { $0.id == id }) { return .running(j) }
            if let w = state.waiting.first(where: { $0.id == id }) { return .waiting(w) }
            return .asked(name: r.name)
        }
        // Its client writes the record, then takes the request away: both between the two reads above, or a file held for a moment (T205).
        if let done = done(id) { return ended(done) }
        if listedRequests().contains(id) { return .asked(name: id) }
        let log = logsDir.appendingPathComponent(id + ".log").path
        guard let made = (try? FileManager.default.attributesOfItem(atPath: log))?[.creationDate] as? Date else { return .unknown }
        return made.isWithin(Self.startGrace, of: now) ? .starting : .endedWithoutRecord
    }

    /// nil when Steinra never wrote one or it does not decode.
    /// A state file that is there but cannot be read is read again a few times, 20 ms apart: on Windows a reader that
    /// opens it while Steinra replaces it is refused for that moment, and the agent's client then ended at once with
    /// "Steinra is not running" while Steinra ran (T101: 2 of 5 full suite runs; GateFilesWinTests holds the file).
    /// A missing file is never waited for: Steinra has not written one.
    public func state() -> GateState? { state(wait: Self.stateWait) }

    /// - wait: how long a file somebody holds is asked for again; a test on a loaded laptop gives more.
    func state(wait: TimeInterval) -> GateState? {
        let started = Date()
        while true {
            if let data = try? Data(contentsOf: stateURL), let state = try? Self.decoder.decode(GateState.self, from: data) {
                return state
            }
            // Is it there? Asked of the folder's listing, which opens no file: Windows' Foundation answers fileExists by
            // opening it, and a held file then reads as missing (measured 2026-12-05, GateFilesWinTests).
            let listed = (try? FileManager.default.contentsOfDirectory(atPath: root.path))?.contains(stateURL.lastPathComponent) ?? false
            guard listed, Date().timeIntervalSince(started) < wait else { return nil }
            Thread.sleep(forTimeInterval: 0.02)
        }
    }

    /// How long a gate file being replaced or held is tried again: the state read or written, every other file written
    /// (`replace`); a rename takes well under a millisecond. A time, not a count: Windows sleeps in 15.6 ms steps, so
    /// five 20 ms sleeps gave up on a 50 ms hold at 97-111 ms in 3 of 25 runs (2026-12-05).
    static let stateWait: TimeInterval = 0.25

    // MARK: - Steinra's side

    /// Every request that decodes and whose file name is its id. A file that does not decode is left where it is and
    /// logged — its client may still be writing it, and it is not Steinra's to delete.
    /// A request held for a moment (a virus scanner, its client rewriting it with its job's pid) is asked again for
    /// `stateWait`, as `state()` is (T202, G4-7: read once, it was missing from the look, which then took its running
    /// job's grant away).
    public func requests() -> [GateRequest] {
        files(in: requestsDir).compactMap { url in
            let id = url.deletingPathExtension().lastPathComponent
            let started = Date(), changed = Self.changed(url)
            // One that did not decode is not waited for again until it changes: 0.25 s at every look, on the window's thread (T205).
            if changed != nil, Self.broken.withLock({ $0[url.path] }) == changed { return nil }
            while true {
                if var r = read(GateRequest.self, requestsDir, id), r.id == id {
                    // Steinra shows and republishes what it read: a request any program wrote is tidied here, not only
                    // by the client that wrote it (T202, G4-8: a name with line breaks printed fake status lines).
                    r.name = JobName.tidy(r.name) ?? id
                    return r
                }
                guard Date().timeIntervalSince(started) < Self.stateWait else { break }
                Thread.sleep(forTimeInterval: 0.02)
            }
            // Held is not broken: only a file whose bytes were read and make no request.
            if (try? Data(contentsOf: url)) != nil { Self.broken.withLock { $0[url.path] = changed } }
            Self.logError("gate: a request file does not decode")
            return nil
        }
    }

    /// Request files that make no request, by the date of their last change.
    private static let broken = Mutex<[String: Date]>([:])
    private static func changed(_ url: URL) -> Date? {
        (try? FileManager.default.attributesOfItem(atPath: url.path))?[.modificationDate] as? Date
    }

    /// The ids of the request files the folder lists, read or not: a grant goes only when its request is gone from it.
    public func listedRequests() -> Set<String> {
        Set(files(in: requestsDir).map { $0.deletingPathExtension().lastPathComponent })
    }

    public func grants() -> [String: GateGrant] {
        var out: [String: GateGrant] = [:]
        for url in files(in: grantsDir) {
            let id = url.deletingPathExtension().lastPathComponent
            // Held for a moment, it is asked again as a request is; still there but unread, the job was granted long ago for all this look
            // needs to know: read as waiting, it could be granted a second time (T205).
            let started = Date()
            while true {
                if let g = read(GateGrant.self, grantsDir, id) {
                    if g.id == id { out[id] = g }
                    break
                }
                guard Self.isValidID(id), Date().timeIntervalSince(started) < Self.stateWait else {
                    if Self.isValidID(id), (try? Data(contentsOf: url)) == nil { out[id] = GateGrant(id: id, grantedAt: .distantPast) }
                    break
                }
                Thread.sleep(forTimeInterval: 0.02)
            }
        }
        return out
    }

    public func write(grant: GateGrant) throws { try write(grant, to: grantsDir, id: grant.id) }

    public func removeGrant(_ id: String) {
        guard Self.isValidID(id) else { return }
        try? FileManager.default.removeItem(at: grantsDir.appendingPathComponent(id + ".json"))
    }

    /// Only for a request whose client process is gone: nobody else is left to remove it, or to say that it ended: `job_status` read
    /// "starting" of it for two minutes (T207).
    public func dropOrphan(_ r: GateRequest, now: Date) {
        if done(r.id) == nil {
            let ran = r.child != nil || grant(r.id) != nil
            do { try finish(Done(id: r.id, exitCode: nil, endedAt: now, waitEnd: ran ? nil : .stoppedWhileWaiting)) } catch {
                Self.logError("gate: done record not written: \(error.localizedDescription)")
            }
        }
        withdraw(r.id); removeGrant(r.id); clearStop(r.id)
    }

    /// `done/` files older than this are removed on Steinra's look, so the folder does not grow forever.
    public static let keepDone: TimeInterval = 7 * 24 * 3600

    public func pruneDone(now: Date) {
        for url in files(in: doneDir) {
            // By the file's date first: opening every record of a week, 1,414 of them, stood in the window thread's way each hour (T205).
            if let written = Self.changed(url), now.timeIntervalSince(written) <= Self.keepDone { continue }
            let id = url.deletingPathExtension().lastPathComponent
            if let d = read(Done.self, doneDir, id), now.timeIntervalSince(d.endedAt) > Self.keepDone {
                try? FileManager.default.removeItem(at: url)
                try? FileManager.default.removeItem(at: logsDir.appendingPathComponent(id + ".log"))
            }
        }
        // A stop left for a run that was killed before it could read it.
        for url in files(in: stopsDir) where Self.changed(url).map({ now.timeIntervalSince($0) > Self.keepDone }) ?? false {
            try? FileManager.default.removeItem(at: url)
        }
        // A log whose run ended without a done record (its client was killed) has nothing else to remove it.
        let logs = (try? FileManager.default.contentsOfDirectory(at: logsDir, includingPropertiesForKeys: [.creationDateKey])) ?? []
        for url in logs where url.pathExtension == "log" {
            let id = url.deletingPathExtension().lastPathComponent
            guard Self.isValidID(id), request(id) == nil, done(id) == nil,
                  let made = (try? url.resourceValues(forKeys: [.creationDateKey]))?.creationDate,
                  now.timeIntervalSince(made) > Self.keepDone else { continue }
            try? FileManager.default.removeItem(at: url)
        }
    }

    /// A running Steinra's write. Only `markClosed` writes a closed state: My jobs' Cancel builds on the state on disk,
    /// which after a quit carries its mark, and a copied mark would end every other wait as the owner's Quit (T90-Mac).
    public func publish(_ state: GateState) throws {
        var running = state
        running.closedBy = nil
        try Self.closedRoots.withLock { closed in
            // A look still running as Steinra quits would write over the closing mark, and every waiting job would
            // then read a crash and open Steinra again after the owner's own Quit (T90-Mac).
            if closed.contains(root.path) { return }
            try write(running)
        }
    }

    /// Steinra's last write as it quits (T90): its last state marked with who closed it, so a waiting client knows
    /// whether to end, hold or open Steinra again. A crash writes nothing, which reads as "open it again".
    public func markClosed(_ by: GateState.ClosedBy, now: Date = Date()) {
        var last = state() ?? GateState(time: now, availableRAM: nil, pressure: .unknown, gpuBusy: nil, waiting: [], running: [])
        last.time = now
        last.closedBy = by
        Self.closedRoots.withLock { closed in
            closed.insert(root.path)
            // A failed write leaves the last running state, which goes stale: the waits then open Steinra again, the
            // crash's path - never worse than before this mark existed.
            do { try write(last) } catch { Self.logError("gate: the closing state was not written") }
        }
    }

    /// Gate folders this process closed (`markClosed`): their state is not written again until the process ends. Kept
    /// per folder so one test's closing mark does not stop another's writes.
    private static let closedRoots = Mutex<Set<String>>([])

    /// Internal, not private: a test sets a closed state on disk without closing its folder for the process.
    /// A file held for a moment by someone else refuses its replacement on Windows (Cocoa 513, a sharing violation): a
    /// virus scanner on a new file, a reader opening it with no sharing. Tried again as `state()` reads again; one full
    /// Windows suite run in two lost a state that way (2026-12-05, BUG_SCAN_REPORT).
    func write(_ state: GateState) throws {
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        try Self.replace(stateURL, with: try Self.encoder.encode(state))
    }

    /// Every gate write: atomic, so a reader never sees half a file, and tried again for `stateWait` while Windows
    /// refuses the replacement. The same hold reaches a request a client rewrites with its job's pid (Steinra reads it on
    /// every look), and a new grant, done record or stop that a virus scanner holds (T113: the request's rewrite failed
    /// at once with a 50 ms hold, GateFilesWinTests).
    static func replace(_ url: URL, with data: Data) throws { try AtomicFile.replace(url, with: data, wait: stateWait) }

    // MARK: - Inside

    static let encoder: JSONEncoder = {
        let e = JSONEncoder()
        e.outputFormatting = [.prettyPrinted, .sortedKeys]
        e.dateEncodingStrategy = .secondsSince1970
        return e
    }()

    static let decoder: JSONDecoder = {
        let d = JSONDecoder()
        d.dateDecodingStrategy = .secondsSince1970
        return d
    }()

    private func write<T: Encodable>(_ value: T, to dir: URL, id: String) throws {
        guard Self.isValidID(id) else { throw CocoaError(.fileWriteInvalidFileName) }
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        try Self.replace(dir.appendingPathComponent(id + ".json"), with: try Self.encoder.encode(value))
    }

    /// Files any program running as the owner can write: at most `largest` bytes is read (T202, G4-8: every look read
    /// every request whole, and a multi-megabyte one was rewritten into state.json every 5 s).
    private func read<T: Decodable>(_ type: T.Type, _ dir: URL, _ id: String) -> T? {
        let url = dir.appendingPathComponent(id + ".json")
        guard Self.isValidID(id), let size = (try? url.resourceValues(forKeys: [.fileSizeKey]))?.fileSize, size <= Self.largest,
              let data = try? Data(contentsOf: url) else { return nil }
        return try? Self.decoder.decode(T.self, from: data)
    }

    /// A gate file's most bytes: a request with a long command is a few kilobytes.
    static let largest = 64 * 1024

    /// The folder's `.json` files by name. Listed by path, never by URL: on Windows the URL listing leaves out a file
    /// another program holds (measured 2026-12-21: a held request was not listed, so its running job's grant went;
    /// T202, G4-7), as `state()` already lists by path.
    private func files(in dir: URL) -> [URL] {
        ((try? FileManager.default.contentsOfDirectory(atPath: dir.path)) ?? [])
            .filter { $0.hasSuffix(".json") }
            .map { dir.appendingPathComponent($0) }
    }
}

/// One look at the gate by Steinra: drop what lost its client, start the first waiting job if the Mac has room, and
/// publish the state. Red pressure is the conductor's (T30), for the gate's jobs as for every other. Pure apart from the files, so a test drives it in a temporary folder.
public enum GateDesk {
    public struct Look: Sendable, Equatable {
        public var granted: [String] = []
        public var dropped: [String] = []
        public var running: [Gate.Running] = []
        /// Every request still asked after this look (granted or waiting).
        public var asked: Set<String> = []
        /// T44: the timed requests among them, for the owner's notice (`TimedNotices`).
        public var timed: [TimedJob] = []
        /// T95: running jobs asked without `--gpu` that were seen on the GPU; the caller hands them to the next look.
        public var gpuSeen: Set<String> = []
        /// T133: the first's approach to its start after this look; the caller hands it to the next look.
        public var nearLine: Gate.NearLine?
        /// T209: the owner's first project has a job here that runs or waits its turn (one he paused, or one timed for later, is no work yet);
        /// and one of them waits for nothing but heat.
        public var firstHasWork = false, firstWaitsForHeat = false
        public var state: GateState
    }

    /// - paused: ids of granted jobs whose process is paused now (the conductor's or the owner's).
    /// - cancelled: waiting jobs the owner cancelled: never granted, left out of the waiting list, and named in the
    ///   state so their client can tell its agent.
    /// - alive: whether a process still runs under that key (its start time matches).
    /// - gpuHolders: reads who holds the GPU (the Mac's `GPUHolderWatch`, Windows' `WinGPUHolderWatch`), called only while
    ///   `GPUHolders.wanted` (T82-Mac).
    /// - heatMakers: who uses the processor most, called only while a job waits for heat (`HeatMakers.wanted`, T208).
    /// - first: the project the owner put first (T209); - ignoresHeat: its wait for heat is over (`Gate.First`).
    /// - gpuSeen: running jobs earlier looks saw on the GPU (T95); they stay GPU jobs while they run.
    /// - gpuUse: which of these jobs (id → the job's own process) have used the GPU (`GPUUse.seen` over each OS's
    ///   per-process GPU time); called only while a `--gpu` job waits beside a running job asked without it, the one moment
    ///   it changes a decision.
    /// - nearLine: the first's approach as the last look left it (T133); nil before the first look.
    /// - stopped: whether a waiting job's `steinra run` stands still (Ctrl-Z in its tab). Let run now, it would begin whenever `fg` wakes it, on the word
    ///   of a look long past, and its memory would count as taken meanwhile (T231).
    public static func look(files: GateFiles, reading: GateReading, now: Date, paused: Set<String>, cancelled: Set<String> = [],
                            gpuHolders: () -> [GPUHolder]? = { nil }, heatMakers: () -> [HeatMaker]? = { nil },
                            gpuSeen: Set<String> = [], nearLine: Gate.NearLine? = nil, first: FirstProject? = nil, ignoresHeat: Bool = false,
                            place: (GateRequest) -> String = { $0.folder }, gpuUse: ([String: Int32]) -> Set<String> = { _ in [] },
                            stopped: (JobKey) -> Bool = { _ in false }, alive: (JobKey) -> Bool) -> Look {
        var requests = files.requests()
        var grants = files.grants()
        var dropped: [String] = []
        // A client that was killed leaves its job running: the job keeps its place until it ends, or the next render started beside it (T205).
        for r in requests where !alive(r.client) && !(r.child.map(alive) ?? false) {
            files.dropOrphan(r, now: now)
            grants[r.id] = nil
            dropped.append(r.id)
        }
        requests.removeAll { dropped.contains($0.id) }
        // Only a grant whose request file is gone from the folder goes: one held at this look is still asked (T202, G4-7).
        let asked = Set(requests.map(\.id)).union(files.listedRequests().subtracting(dropped))
        for id in grants.keys where !asked.contains(id) {
            files.removeGrant(id)
            grants[id] = nil
        }
        var running = requests.compactMap { r in
            grants[r.id].map { Gate.Running(request: r, grantedAt: $0.grantedAt, paused: paused.contains(r.id)) }
        }
        let waiting = requests.filter { grants[$0.id] == nil && !cancelled.contains($0.id) }
        let stands = Set(waiting.filter { stopped($0.client) }.map(\.id)), ready = waiting.filter { !stands.contains($0.id) }
        var seen = gpuSeen.intersection(running.map(\.request.id))
        if ready.contains(where: { $0.gpu && !$0.isEarly(at: now) }) {
            let unseen = running.filter { !$0.request.gpu && !seen.contains($0.request.id) }
            let jobs = Dictionary(unseen.compactMap { r in r.request.child.map { (r.request.id, $0.pid) } }, uniquingKeysWith: { a, _ in a })
            if !jobs.isEmpty { seen.formUnion(gpuUse(jobs).intersection(jobs.keys)) }
        }
        for i in running.indices where seen.contains(running[i].request.id) { running[i].gpuSeen = true }
        var granted: [String] = []
        let first = first.flatMap { $0.isOn(at: now) ? $0 : nil }
        let owners = Gate.First(ids: Set(requests.filter { r in first?.holds(place(r)) ?? false }.map(\.id)), since: first?.since ?? .distantPast, ignoresHeat: ignoresHeat)
        let near = Gate.nearLine(previous: nearLine, waiting: ready, running: running, reading: reading, now: now, owners: owners)
        switch Gate.next(waiting: ready, running: running, reading: reading, now: now, nearLine: near, owners: owners) {
        case .grant(let id):
            do {
                try files.write(grant: GateGrant(id: id, grantedAt: now))
                granted.append(id)
                if let r = waiting.first(where: { $0.id == id }) { running.append(Gate.Running(request: r, grantedAt: now)) }
            } catch {
                GateFiles.logError("gate: grant not written: \(error.localizedDescription)")
            }
        case .wait, .idle: break
        }
        let still = waiting.filter { !granted.contains($0.id) }
        let places = Gate.places(waiting: still, first: owners.ids)
        // Each row's own reason, read with the job just granted counted as loading. One that stands still waits for nothing here, and nobody waits for it.
        var why = Gate.reasons(waiting: still.filter { !stands.contains($0.id) }, running: running, reading: reading, now: now, nearLine: near, owners: owners)
        // A timed one stays that, standing or not: it outlives his Quit.
        for r in still where stands.contains(r.id) && r.isEarly(at: now) { why[r.id] = .timed(at: r.dueAt) }
        var state = GateState(
            time: now, availableRAM: reading.availableRAM, pressure: reading.pressure, gpuBusy: reading.gpuBusy,
            waiting: still.compactMap { r in
                places[r.id].map { GateState.Waiting(id: r.id, name: r.name, place: $0, wait: why[r.id], need: r.need,
                                                     startsAt: Gate.startsAt(need: r.need, reading: reading,
                                                                             running: running, now: now),
                                                     folder: r.folder, client: r.client.pid, isStopped: stands.contains(r.id) ? true : nil) }
            }.sorted { $0.place < $1.place },
            running: running.map {
                GateState.Job(id: $0.request.id, name: $0.request.name, pid: $0.request.child?.pid, gpu: $0.request.gpu,
                              needRAM: $0.request.need, grantedAt: $0.grantedAt, paused: $0.paused,
                              gpuSeen: $0.gpuSeen ? true : nil, folder: $0.request.folder, client: $0.request.client.pid)
            },
            cancelled: requests.map(\.id).filter { cancelled.contains($0) && grants[$0] == nil }.sorted(),
            gpuHolders: GPUHolders.wanted(waiting: still, reasons: why, now: now) ? gpuHolders() : nil,
            hottestSoC: reading.hottestSoC, heatMakers: HeatMakers.wanted(why) ? heatMakers() : nil)
        (state.firstProject, state.firstUntil, state.commitFree) = (first?.folder, first?.until, reading.commitFree)
        do { try files.publish(state) } catch {
            GateFiles.logError("gate: state not written: \(error.localizedDescription)")
        }
        let timed = requests.compactMap { r in r.startAfter.map { TimedJob(id: r.id, name: r.name, at: $0) } }
        return Look(granted: granted, dropped: dropped, running: running, asked: asked, timed: timed,
                    gpuSeen: seen, nearLine: near, firstHasWork: state.running.contains { owners.ids.contains($0.id) && !$0.paused }
                        || state.waiting.contains { if case .timed = $0.wait { false } else { $0.isStopped != true && owners.ids.contains($0.id) } },
                    firstWaitsForHeat: owners.ids.contains { if case .heat = why[$0] { true } else { false } }, state: state)
    }

    /// The running jobs' own processes, which the conductor may ease off: only one its client started. A request is a file any
    /// program can write, and a `child` naming another program had Steinra pause that one under red memory (T196).
    /// - parent: a process's parent pid; nil when it is gone.
    public static func children(_ running: [Gate.Running], parent: (Int32) -> Int32?) -> [JobKey] {
        running.compactMap { r in r.request.child.flatMap { parent($0.pid) == r.request.client.pid ? $0 : nil } }
    }

    public enum CancelOutcome: Sendable, Equatable {
        case cancelled, alreadyStarted
        /// The request had already gone: its client left the line by itself.
        case gone
        /// The client is alive but the signal did not reach it (another user's process): the job still waits.
        case notStopped
    }

    /// The owner's Cancel on a waiting job (`GateCancels` sends it only while no look runs, with `cancelled` already
    /// holding `id`, so no look can grant it any more). A job granted before is left alone (`alreadyStarted` — its row
    /// has Stop). Otherwise the newest state on disk is published again naming it cancelled — first, so its client,
    /// woken by SIGTERM, can tell its agent the owner cancelled it — then the client gets the signal.
    /// - send / alive: the signal and the "is the client still there" check (a test stands in for a client that
    ///   cannot be signalled).
    ///   The Mac sends SIGTERM (PulseProbes' `cancel` without these); Windows writes the client's stop request.
    public static func cancel(_ id: String, files: GateFiles, state: GateState, cancelled: Set<String>,
                              send: ([JobKey]) -> [JobKey], alive: (JobKey) -> Bool) -> CancelOutcome {
        guard files.grant(id) == nil, !state.running.contains(where: { $0.id == id }) else { return .alreadyStarted }
        guard let request = files.request(id) else { return .gone }
        var told = files.state() ?? state
        told.waiting.removeAll { cancelled.contains($0.id) }
        told.cancelled = cancelled.filter { files.grant($0) == nil }.sorted()
        do { try files.publish(told) } catch {
            GateFiles.logError("gate: state not written: \(error.localizedDescription)")
        }
        guard send([request.client]).isEmpty else { return .cancelled }
        return alive(request.client) ? .notStopped : .gone
    }
}
