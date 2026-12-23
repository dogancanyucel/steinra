import Foundation

// M2 "my jobs" (owner, first message): what heavy-run.sh, render-run.sh and the sessions it pauses leave on disk,
// read — never written — so Pulse shows the same truth the hooks act on. Formats as of 2026-11-12 (claude-kit confirmed
// no change is planned): ~/.claude/heavy/{lock.json, reserved/<pid>.json, paused/<session>.json, ledger.csv},
// render-run's /tmp/claude-<uid>/claude-renders/<id>.state (key=value; the folder since 2026-11-14 — JobsProbe.renderDirs),
// RENDERS.csv per project.

public struct HeavyLock: Sendable, Equatable {
    public var pid: Int32
    public var name: String
    public var needGB: Double
    public var since: String
    /// When the job began to run; while it waits, when it asked. heavy-run writes only the asking as a number (`t`) and
    /// rewrites the lock once, when the job starts: the file's date is the start. From `t`, a job that had waited an hour
    /// read as an hour into its run, "past its typical 20m" at once (T148).
    public var started: Date?
    public var running: Bool       // phase "running"; "waiting" means it waits for memory and pauses nobody

    /// - modified: the lock file's own date.
    public init?(json: [String: Any], modified: Date? = nil) {
        guard let pid = (json["pid"] as? NSNumber)?.int32Value, let raw = json["name"] as? String else { return nil }
        self.pid = pid
        // A file any script can write: one line, at most `JobName.limit` (T202, G7-6).
        self.name = JobName.tidy(raw) ?? "?"
        needGB = (json["need_gb"] as? NSNumber)?.doubleValue ?? 0
        running = (json["phase"] as? String ?? "running") != "waiting"
        since = (running ? json["started"] as? String : nil) ?? json["since"] as? String ?? "?"
        let asked = (json["t"] as? NSNumber).map { Date(timeIntervalSince1970: $0.doubleValue) }
        started = running ? modified ?? asked : asked
    }
}

public struct Reservation: Sendable, Equatable {
    public var pid: Int32
    public var name: String
    public var needGB: Double
    public var usedGB: Double
    /// What the job is still expected to take — heavylib.reserved_gb: need − used, never below 0.
    public var pendingGB: Double { max(0, needGB - usedGB) }

    public init?(json: [String: Any]) {
        guard let pid = (json["pid"] as? NSNumber)?.int32Value else { return nil }
        self.pid = pid
        name = (json["name"] as? String).flatMap(JobName.tidy) ?? "?"  // a file any script can write (T202, G7-6)
        needGB = (json["need_gb"] as? NSNumber)?.doubleValue ?? 0
        usedGB = (json["used_gb"] as? NSNumber)?.doubleValue ?? 0
    }
}

public struct PausedSession: Sendable, Equatable {
    public var session: String
    public var cwd: String
    public var since: String
    public init(json: [String: Any]) {
        session = json["session"] as? String ?? "?"
        cwd = json["cwd"] as? String ?? ""
        since = json["since"] as? String ?? "?"
    }
    /// "Macos Optimization" from the session's folder.
    public var project: String { cwd.isEmpty ? session : (cwd as NSString).lastPathComponent }
}

public struct LedgerRow: Sendable, Equatable {
    public var name: String
    public var peakGB: Double
    public var seconds: Double
    public var exit: Int
}

public enum Ledger {
    /// ledger.csv: date,name,need_gb,peak_gb,seconds,exit,host — read by column name, so a new column does not break it.
    public static func parse(_ text: String) -> [LedgerRow] {
        var lines = text.split(whereSeparator: \.isNewline).map(String.init)
        guard !lines.isEmpty else { return [] }
        let header = fields(lines.removeFirst())
        func col(_ n: String) -> Int? { header.firstIndex(of: n) }
        guard let n = col("name"), let p = col("peak_gb"), let s = col("seconds"), let e = col("exit") else { return [] }
        return lines.compactMap { line in
            let f = fields(line)
            guard f.count > max(n, p, s, e) else { return nil }
            return LedgerRow(name: f[n], peakGB: Double(f[p]) ?? 0, seconds: Double(f[s]) ?? 0, exit: Int(f[e]) ?? -1)
        }
    }

    /// One line's fields as Python's csv writes them: a name with a comma or a quote stands in quotes, its quotes doubled.
    static func fields(_ line: String) -> [String] {
        guard line.contains("\"") else { return line.split(separator: ",", omittingEmptySubsequences: false).map(String.init) }
        var out: [String] = [], field = "", quoted = false, chars = line.makeIterator(), next = chars.next()
        while let c = next {
            next = chars.next()
            if quoted, c == "\"", next == "\"" { field.append(c); next = chars.next() } else if c == "\"" { quoted.toggle() }
            else if c == ",", !quoted { out.append(field); field = "" } else { field.append(c) }
        }
        return out + [field]
    }

    /// Each name's latest runs that ended well, oldest first, and those of the names that differ in a number only (`PastRuns.numbered`).
    public static func runs(_ rows: [LedgerRow]) -> [String: [Double]] {
        var out: [String: [Double]] = [:]
        for r in rows where r.exit == 0 && r.seconds > 0 {
            for key in [r.name, PastRuns.numbered(r.name)].compactMap({ $0 }) { out[key, default: []].append(r.seconds) }
        }
        return out.mapValues { Array($0.suffix(PastRuns.latest)) }
    }
}

/// One of render-run's renders and how far it is.
public struct RenderRun: Sendable, Identifiable, Equatable {
    public var state: RenderState
    /// nil when render-run was given no output folder (HyperFrames): not counted, never 0.
    public var framesDone: Int?
    public var id: Int32 { state.pid }
    public init(state: RenderState, framesDone: Int?) { self.state = state; self.framesDone = framesDone }
}

public struct RenderState: Sendable, Equatable {
    public var name: String
    public var engine: String
    public var preset: String
    public var frames: Int?
    public var out: String
    public var stamp: String
    /// When render-run started.
    public var start: Date
    public var pid: Int32
    /// Its command is a `steinra run` still waiting for its grant: nothing renders yet.
    public var atGate: Bool
    /// When it began to render: the grant for a gated one. Hours at the gate are no frame's time (render-run status's rule).
    public var renders: Date

    /// render-run.sh's `<id>.state`: key=value lines. nil without a numeric pid and start (render-run skips those too).
    public init?(text: String) {
        var d: [String: String] = [:]
        for line in text.split(whereSeparator: \.isNewline) {
            guard let eq = line.firstIndex(of: "=") else { continue }
            d[String(line[..<eq])] = String(line[line.index(after: eq)...])
        }
        guard let pid = d["pid"].flatMap(Int32.init), let start = d["start"].flatMap(Self.seconds) else { return nil }
        self.pid = pid
        self.start = Date(timeIntervalSince1970: start)
        name = d["name"].flatMap(JobName.tidy) ?? "?"
        engine = d["engine"].flatMap(JobName.tidy) ?? "other"
        preset = d["preset"].flatMap(JobName.tidy) ?? ""
        frames = d["frames"].flatMap(Int.init).flatMap { $0 >= 0 ? $0 : nil }
        out = d["out"] ?? ""
        stamp = d["stamp"] ?? ""
        let gate = d["gate"].flatMap(Self.seconds).map(Date.init(timeIntervalSince1970:))
        atGate = d["gated"] == "1" && gate == nil
        renders = gate ?? self.start
    }

    /// A time render-run writes: digits. "nan", "-inf" or 1e300 are numbers to Swift and no time.
    private static func seconds(_ text: String) -> Double? { Double(text).flatMap { (0..<1e11).contains($0) ? $0 : nil } }
}

public enum Progress {
    /// Seconds left from frames done so far — render-run status's own estimate. nil until a frame exists or without a
    /// frame count.
    public static func eta(elapsed: TimeInterval, done: Int, total: Int?) -> TimeInterval? {
        guard let total, done > 0, total >= done else { return nil }
        return Double(total - done) * elapsed / Double(done)
    }

}

public enum RunningNow {
    /// The bullet lines under "## Running now" in a contextwindows.md, without the lines that say nothing runs.
    public static func lines(_ markdown: String) -> [String] {
        var inSection = false, out: [String] = []
        for raw in markdown.split(separator: "\n", omittingEmptySubsequences: false) {
            let line = raw.trimmingCharacters(in: .whitespaces)
            if line.hasPrefix("## ") { inSection = line.lowercased().hasPrefix("## running now"); continue }
            guard inSection, line.hasPrefix("- ") else { continue }
            let text = String(line.dropFirst(2))
            if saysNothingRuns(text) { continue }
            out.append(text)
        }
        return out
    }

    /// A note as My jobs draws it: the inline Markdown agents write (`**bold**`, `` `code` ``, `_italic_`) rendered, so
    /// the page no longer shows the asterisks and backticks (seen 2026-11-27). Links are dropped: a note comes from
    /// another project's file, so it is not trusted, and a click in Steinra must never open a page. Off Darwin
    /// (the Windows build) the text stays plain: Markdown parsing is in Apple's Foundation only.
    public static func display(_ text: String) -> AttributedString {
        #if canImport(Darwin)
        if var styled = try? AttributedString(markdown: text,
                                              options: .init(interpretedSyntax: .inlineOnlyPreservingWhitespace)) {
            for range in styled.runs.filter({ $0.link != nil }).map(\.range) { styled[range].link = nil }
            return styled
        }
        #endif
        return AttributedString(text)
    }

    /// Agents mark an empty section in more than one way — "Nothing of this chat runs.", "(none)", "None." — and the
    /// page showed "(none)" as a running job (2026-11-17). The first word decides, so a job named "nothingburger" is
    /// still a job. "No heavy job is running." takes two: "no" first and "run" after it.
    static func saysNothingRuns(_ text: String) -> Bool {
        let low = text.lowercased(), first = low.split(whereSeparator: { !$0.isLetter }).first.map(String.init) ?? ""
        // "No frames yet - render s12 running" is a job: only the first clause says that none is.
        let clause = low.split(whereSeparator: { ",.;:·-–—(".contains($0) }).first ?? ""
        return first == "nothing" || first == "none" || first.isEmpty
            || (low.hasPrefix("no ") && clause.split(separator: " ").contains { $0.hasPrefix("run") })
    }
}

/// An app — or a macOS background service — Pulse may suggest closing to free memory.
public struct Candidate: Sendable, Equatable, Identifiable, Hashable {
    /// The app's name; for a background service its executable's ("mediaanalysisd") — PulseText's `title` names both.
    public var name: String
    public var appPath: String
    public var bundleID: String
    public var bytes: UInt64
    public var isFrontmost: Bool
    /// Set for a background service: it is ended with SIGTERM by pid, and launchd starts it again when needed.
    public var servicePID: Int32?
    public var id: String { servicePID.map { "pid:\($0)" } ?? (bundleID.isEmpty ? appPath : bundleID) }
    public init(name: String, appPath: String, bundleID: String, bytes: UInt64, isFrontmost: Bool, servicePID: Int32? = nil) {
        self.name = name; self.appPath = appPath; self.bundleID = bundleID; self.bytes = bytes; self.isFrontmost = isFrontmost
        self.servicePID = servicePID
    }
}

public enum SafeServices {
    /// macOS background services that hold no user data of their own and that launchd restarts on demand — ending one
    /// frees its memory for a while (owner, 2026-11-12: "system apps do not show up, why"). Spotlight indexing, media
    /// and photo analysis, Siri and suggestions. Left out on purpose: cloudd, bird (iCloud sync), photolibraryd
    /// (the Photos library), WindowServer and everything that keeps the session alive.
    /// By executable name; PulseText names each in words ("Spotlight index").
    public static let names: Set<String> = [
        "Spotlight", "corespotlightd", "mdworker_shared", "mediaanalysisd", "photoanalysisd", "siriactionsd",
        "siriknowledged", "knowledge-agent", "suggestd",
    ]

    /// Background services of the owner's own user worth suggesting (≥ 100 MB), from the process list.
    public static func candidates(_ rows: [ProcessRow], myUID: UInt32, minBytes: UInt64 = 100 << 20) -> [Candidate] {
        rows.compactMap { r in
            let exe = String(r.path.lastPathPart)
            guard r.uid == myUID, names.contains(exe), r.footprint >= minBytes else { return nil }
            return Candidate(name: exe, appPath: r.path, bundleID: "", bytes: r.footprint, isFrontmost: false, servicePID: r.pid)
        }
    }
}

public enum FreeUpPlanner {
    /// Never suggested: what the owner is working with (Claude sessions), what keeps jobs alive (Blender, Unreal, Python
    /// jobs are judged by the Jobs list, not closed for memory), the Finder, Pulse itself and anything Apple's own.
    public static func isProtected(_ c: Candidate) -> Bool {
        if c.servicePID != nil { return false }  // only services from SafeServices ever become candidates
        let id = c.bundleID.lowercased(), name = c.name.lowercased()
        return id.hasPrefix("com.apple.") || id == ThisApp.bundleID || id.contains("anthropic") || name == "claude"
            || RunningList.mayHoldJobs(c.name)
    }

    public struct Plan: Sendable, Equatable {
        public var suggestions: [Candidate]
        public var freedBytes: UInt64
    }

    /// Biggest idle apps first (the frontmost one is in use): every idle app holding at least `minBytes`, every
    /// restart-by-itself service holding at least 100 MB.
    public static func plan(_ candidates: [Candidate], minBytes: UInt64 = 300 << 20) -> Plan {
        let chosen = candidates.filter { !$0.isFrontmost && !isProtected($0) }.sorted { $0.bytes > $1.bytes }
            .filter { $0.bytes >= ($0.servicePID == nil ? minBytes : 100 << 20) }
        return Plan(suggestions: chosen, freedBytes: chosen.reduce(0) { $0 + $1.bytes })
    }
}
