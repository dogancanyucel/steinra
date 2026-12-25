import Foundation

/// One process as the probe read it. `footprint` is `ri_phys_footprint` (what Activity Monitor calls "Memory").
public struct ProcessRow: Sendable, Equatable {
    public var pid: Int32
    public var path: String
    public var uid: UInt32
    public var footprint: UInt64
    /// Parent pid; 0 when unread. Lets `ActiveWork` find what a Terminal tab is running.
    public var ppid: Int32
    /// CPU time used since the process started (user + system), in nanoseconds. CPU % needs two reads of it.
    public var cpuNanos: UInt64
    /// The same of all the programs it started and has waited for, and of theirs; 0 when unread (`EndedUse`).
    public var reapedNanos: UInt64 = 0
    /// What it has written to disks since it started; 0 when unread, as every process of root's is (`DiskWriters`).
    public var written: UInt64 = 0
    /// nil when unread.
    public var started: Date?
    /// Paused by a SIGSTOP — Pulse's Pause or run order, or anyone's (Ctrl-Z in a shell). A paused render uses no CPU,
    /// so My jobs keeps it listed by this, not by its CPU.
    public var isStopped: Bool
    /// Process group; 0 when unread. A pipeline's commands share one (T144); a shell with job control (a Terminal tab)
    /// gives each job its own, one without it (`zsh -c`) puts everything it starts in its own.
    public var pgid: Int32
    /// A build tool's daemon, and one whose parent here is the build it works for now, not launchd (`BuildDaemons`).
    public var isBuildDaemon = false, isLent = false
    public init(pid: Int32, path: String, uid: UInt32, footprint: UInt64, ppid: Int32 = 0, cpuNanos: UInt64 = 0, started: Date? = nil,
                isStopped: Bool = false, pgid: Int32 = 0) {
        self.pid = pid; self.path = path; self.uid = uid; self.footprint = footprint
        self.ppid = ppid; self.cpuNanos = cpuNanos; self.started = started; self.isStopped = isStopped; self.pgid = pgid
    }
}

/// The owner's kinds (first message, 2026-11-12). Order is the display order.
public enum AppGroup: String, Codable, Sendable, CaseIterable, Comparable {
    case browsers, electron, claude, pythonAI, blenderUnreal, xcode, apps, system

    public static func < (a: Self, b: Self) -> Bool {
        allCases.firstIndex(of: a)! < allCases.firstIndex(of: b)!
    }

    // The group's name is words: PulseText writes it (`AppGroup.title` there).
}

public struct GroupItem: Sendable, Equatable, Identifiable {
    public var name: String
    public var bytes: UInt64
    public var processCount: Int
    public var id: String { name }
}

public struct GroupSummary: Sendable, Equatable, Identifiable {
    public var group: AppGroup
    public var bytes: UInt64
    public var items: [GroupItem]
    public var id: AppGroup { group }
}

public enum Grouper {
    /// The outermost `.app` bundle in a path ("…/Google Chrome.app/…/Helpers/…Helper.app/…" → that Chrome.app path),
    /// so a browser's renderer helpers count under the browser, not as separate apps.
    /// Except an app inside another app's `Contents/Developer/`: Xcode ships whole programs there (Python.app,
    /// Simulator.app, Instruments.app) that run on their own — `/usr/bin/python3` is Xcode's Python.app — and naming
    /// them "Xcode" sent "Xcode uses 78 % of the processor" with Xcode closed (T42, seen 2026-11-20).
    /// Searched as UTF-8 bytes: My jobs' read asks this several times for each of ~1,000 processes every 5 s, and
    /// Foundation's `range(of:)` took 5.8 µs a path (T57, measured 2026-11-21).
    public static func outerApp(of path: String) -> String? {
        var path = path
        return path.withUTF8 { b -> String? in
            let n = b.count
            var end: Int?  // just past the outer bundle's ".app"
            var i = 0
            while i + 4 < n {
                if b[i] == 0x2E, b[i + 1] == 0x61, b[i + 2] == 0x70, b[i + 3] == 0x70, b[i + 4] == 0x2F { end = i + 4; break }  // ".app/"
                i += 1
            }
            if end == nil, n >= 4, b[n - 4] == 0x2E, b[n - 3] == 0x61, b[n - 2] == 0x70, b[n - 1] == 0x70 { end = n }  // ends in ".app"
            guard let end else { return nil }
            let outer = String(decoding: UnsafeBufferPointer(rebasing: b[..<end]), as: UTF8.self)
            let rest = end + 1 < n ? String(decoding: UnsafeBufferPointer(rebasing: b[(end + 1)...]), as: UTF8.self) : ""
            if rest.hasPrefix("Contents/Developer/"), let inner = outerApp(of: rest) {
                return outer + "/" + inner
            }
            return outer
        }
    }

    /// WebKit's helpers together (a page's content, its network, its drawing), of Safari and of every app with a web view: a key, which
    /// PulseText words. "com.apple.WebKit.WebContent keeps taking memory" stood in an alert (T206).
    public static let webContent = "com.apple.WebKit"  // not words: a key; PulseText words it
    static func isWebContent(_ path: String) -> Bool { path.contains("/com.apple.WebKit.") }
    /// The name a leak alert keeps: a WebKit helper's own, since closing the page frees that page's memory and none of the helpers all
    /// pages share.
    public static func leakName(_ path: String, shown name: String) -> String { isWebContent(path) ? String(path.lastPathPart) : name }

    /// Display name: the outer app's name without ".app", else the executable's file name.
    public static func displayName(of path: String) -> String {
        if let app = outerApp(of: path) {
            return String(app.lastPathPart).replacingSuffix(".app", with: "")
        }
        return isWebContent(path) ? webContent : String(path.lastPathPart)
    }

    static let browserApps: Set<String> = ["Safari", "Google Chrome", "Google Chrome Canary", "Firefox", "Arc", "Brave Browser",  // not words: apps' names
                                            "Microsoft Edge", "Opera", "Vivaldi", "Chromium", "Orion", "Zen", "Dia"]  // not words: apps' names
    static let pythonAINames: Set<String> = ["ollama", "llama-server", "llama-cli", "mlx_lm", "lms", "whisper", "whisper-cli",
                                             "comfyui", "jupyter", "ipykernel"]

    /// Which kind a process is. `isElectron` answers for an outer app bundle (the probe checks for Electron Framework once
    /// per app and caches it); `myUID` separates the owner's processes from the system's.
    public static func group(for row: ProcessRow, myUID: UInt32, isElectron: (String) -> Bool) -> AppGroup {
        let path = row.path
        let exe = path.lastPathPart.lowercased()
        let app = outerApp(of: path)
        let appName = app.map { displayName(of: $0) }

        // Claude first: Claude.app is itself an Electron app, and the CLI is a plain binary under ~/.local or ~/.claude.
        if appName == "Claude" || exe == "claude" || path.contains("/.claude/") || path.contains("/claude-code/") {
            return .claude
        }
        if let appName, browserApps.contains(appName) { return .browsers }
        // WebKit's content processes serve Safari and every app with a web view; they live in /System, so they are
        // checked before the system rule — the owner reads them as "browser memory".
        if isWebContent(path) { return .browsers }
        if exe.hasPrefix("python") || pythonAINames.contains(exe) || path.contains("/site-packages/") { return .pythonAI }
        if appName == "Blender" || exe.hasPrefix("unrealeditor") || exe.hasPrefix("shadercompileworker")
            || exe == "unrealtrace" || exe == "crashreportclient" && path.contains("Epic") {
            return .blenderUnreal
        }
        if appName == "Xcode" || appName == "Simulator" || ["swift-frontend", "clang", "xcodebuild", "swift-build", "ld",
            "sourcekit-lsp", "swift-driver"].contains(exe) || path.contains("/CoreSimulator/") {
            return .xcode
        }
        if row.uid != myUID || isSystemPath(path) { return .system }
        if let app, isElectron(app) { return .electron }
        return .apps
    }

    public static func isSystemPath(_ path: String) -> Bool {
        ["/System/", "/usr/libexec/", "/usr/sbin/", "/sbin/", "/usr/bin/", "/Library/Apple/", "/bin/"]
            .contains { path.hasPrefix($0) }
    }

    /// Sums by group, then by display name inside each group, biggest first. `unreadable` (bytes the probe could not
    /// attribute — root processes, the kernel) is added to System so the groups add up to what the Mac really uses.
    /// - memo: remembers each path's kind and name between reads (`GroupMemo`); nil works everything out again.
    /// - simulators: the programs of the simulators that stand open, by pid → the simulator's name (`Simulators.names`): one item each, web pages included.
    public static func summarize(_ rows: [ProcessRow], myUID: UInt32, unreadable: UInt64,
                                 isElectron: (String) -> Bool, itemsPerGroup: Int = 6, memo: GroupMemo? = nil, simulators: [Int32: String] = [:]) -> [GroupSummary] {
        var byGroup: [AppGroup: [String: (UInt64, Int)]] = [:]
        for r in rows {
            let (g, name) = simulators[r.pid].map { (.xcode, $0) } ?? memo?.kind(of: r, myUID: myUID, isElectron: isElectron)
                ?? (group(for: r, myUID: myUID, isElectron: isElectron), displayName(of: r.path))
            let old = byGroup[g, default: [:]][name] ?? (0, 0)
            byGroup[g, default: [:]][name] = (old.0 + r.footprint, old.1 + 1)
        }
        if unreadable > 0 {
            let old = byGroup[.system, default: [:]][RunningList.remainderName] ?? (0, 0)
            byGroup[.system, default: [:]][RunningList.remainderName] = (old.0 + unreadable, old.1)
        }
        return byGroup.map { g, names in
            let items = names.map { GroupItem(name: $0.key, bytes: $0.value.0, processCount: $0.value.1) }
                .sorted { $0.bytes != $1.bytes ? $0.bytes > $1.bytes : $0.name < $1.name }
            return GroupSummary(group: g, bytes: items.reduce(0) { $0 + $1.bytes }, items: Array(items.prefix(itemsPerGroup)))
        }
        .sorted { $0.bytes != $1.bytes ? $0.bytes > $1.bytes : $0.group < $1.group }
    }
}

/// Each path's kind and display name, remembered between reads (T56, 2026-11-20). Overview reads every process every
/// 2 s; working the kind out again from each path's text (`outerApp` twice, splits, a lowercase copy, a dozen searches)
/// for ~700 processes was two thirds of the window's CPU (`sample`: 185 of 290 busy ms in 15 s). A path's kind depends
/// only on the path, whether the process is the owner's, and whether its app is Electron (itself cached for good by the
/// probe), so a remembered answer is the same answer.
///
/// Bounded: past `limit` paths (a few hundred on a working Mac; build tools with throwaway paths add more) it forgets
/// everything and starts again, so it never grows without end.
public final class GroupMemo {
    private struct Key: Hashable { let path: String; let isMine: Bool }
    private var known: [Key: (group: AppGroup, name: String)] = [:]
    public let limit: Int
    public var count: Int { known.count }

    public init(limit: Int = 4000) { self.limit = max(limit, 1) }

    public func kind(of row: ProcessRow, myUID: UInt32, isElectron: (String) -> Bool) -> (AppGroup, String) {
        let key = Key(path: row.path, isMine: row.uid == myUID)
        if let k = known[key] { return (k.group, k.name) }
        if known.count >= limit { known.removeAll(keepingCapacity: true) }
        let k = (group: Grouper.group(for: row, myUID: myUID, isElectron: isElectron), name: Grouper.displayName(of: row.path))
        known[key] = k
        return (k.group, k.name)
    }
}

extension String {
    /// The last non-empty part between "/" — what `split(separator: "/").last` gave, without building every part:
    /// the process readers ask it for each of ~1,000 paths every few seconds (T57).
    var lastPathPart: Substring {
        var end = utf8.endIndex
        while end > utf8.startIndex, utf8[utf8.index(before: end)] == UInt8(ascii: "/") { end = utf8.index(before: end) }
        let head = self[..<end]
        guard let slash = head.utf8.lastIndex(of: UInt8(ascii: "/")) else { return head }
        return head[head.utf8.index(after: slash)...]
    }
    func trimmingSuffix(_ s: String) -> String { hasSuffix(s) ? String(dropLast(s.count)) : self }
    func replacingSuffix(_ s: String, with r: String) -> String { hasSuffix(s) ? String(dropLast(s.count)) + r : self }
}
