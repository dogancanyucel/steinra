import Darwin
import Foundation
import PulseCore

/// Lists every launchd job on the Mac with its state. Reads files and runs `launchctl list` / `print-disabled`, which
/// need no admin. Not available in the App Sandbox (the folders and launchctl are outside it).
public enum BackgroundProbe {
    public struct Entry: Sendable, Identifiable {
        public var item: LaunchItem
        public var state: LaunchState
        /// nil when `launchctl print-disabled` could not be read: unknown, never "not disabled".
        public var disabled: Bool?
        public var footprint: UInt64?
        public var id: String { item.id }
    }

    /// Every launchd plist, parsed, without asking launchd about state (cheap; used by the uninstaller).
    public static func items(home: String = NSHomeDirectory()) -> [LaunchItem] {
        LaunchDomain.folders(home: home).flatMap { domain, folder in
            ((try? FileManager.default.contentsOfDirectory(atPath: folder)) ?? []).filter { $0.hasSuffix(".plist") }.map {
                LaunchItem(plist: (NSDictionary(contentsOfFile: folder + "/" + $0) as? [String: Any]) ?? [:],
                           path: folder + "/" + $0, domain: domain)
            }
        }
    }

    /// Third-party jobs set to start by themselves (at load or kept alive) — what Open at login lists as helpers and
    /// the health check counts. Apple's own are in Background items.
    public static func startingAtLogin(_ entries: [Entry]) -> [Entry] {
        entries.filter { !$0.item.domain.isApple && ($0.item.runAtLoad || $0.item.keepAlive) }
    }

    /// How many of those will start, or nil while launchd's disabled list is unreadable: an unknown is not a count.
    public static func startingCount(_ helpers: [Entry]) -> Int? {
        helpers.contains { $0.disabled == nil } ? nil : helpers.filter { $0.disabled == false }.count
    }

    public static func read(home: String = NSHomeDirectory()) -> [Entry] {
        let uid = getuid()
        let list = run("/bin/launchctl", ["list"]).flatMap(LaunchctlOutput.parseList)
        let disabledUser = run("/bin/launchctl", ["print-disabled", "gui/\(uid)"]).flatMap(LaunchctlOutput.parseDisabled)
        let disabledSystem = run("/bin/launchctl", ["print-disabled", "system"]).flatMap(LaunchctlOutput.parseDisabled)
        let all = items(home: home)
        // Daemons run in the system domain, which `launchctl list` does not show without root: read from the processes.
        let daemonStates = LaunchState.daemons(all.filter(\.domain.isDaemon), processes: ProcessProbe().read() ?? [])
        return all.map { item in
            let state = item.domain.isDaemon ? daemonStates[item.plistPath] ?? .unknown : LaunchState.agent(item.label, in: list)
            var fp: UInt64?
            if case .running(let pid) = state { fp = footprint(pid) }
            return Entry(item: item, state: state,
                         disabled: (item.domain.isDaemon ? disabledSystem : disabledUser)?.contains(item.label), footprint: fp)
        }
    }

    static func footprint(_ pid: Int32) -> UInt64? {
        var info = rusage_info_v4()
        let ok = withUnsafeMutablePointer(to: &info) {
            $0.withMemoryRebound(to: rusage_info_t?.self, capacity: 1) { proc_pid_rusage(pid, RUSAGE_INFO_V4, $0) }
        }
        return ok == 0 ? info.ri_phys_footprint : nil
    }

    /// Runs a tool and returns its standard output, or nil when it failed, gave no answer or its output could not be
    /// read — so each caller says "could not read" instead of "none" (change scan T14: "" made every agent "not
    /// loaded", no snapshot, no simulator, no receipt). 60 s: these finish in well under a second, and `launchctl
    /// bootout` waits at most a job's exit timeout (20 s by default); one that hangs must not freeze a page's refresh.
    @discardableResult
    public static func run(_ tool: String, _ args: [String]) -> String? {
        let r = Subprocess.run(tool, args, timeout: 60)
        return r.succeeded ? r.stdout : nil
    }
}

/// Carries out an action the owner confirmed. Never called without a confirmation in the UI.
public enum LaunchControl {
    public static func perform(_ action: LaunchAction, on item: LaunchItem, home: String = NSHomeDirectory()) throws {
        guard let args = LaunchCommand.arguments(action, item: item, uid: getuid()) else {
            throw Refusal.unsafeLabel
        }
        if BackgroundPolicy.needsAdmin(item, action) {
            var cmd = (["/bin/launchctl"] + args).map(LaunchCommand.shellQuote).joined(separator: " ")
            if action == .remove {
                guard let line = LaunchCommand.removeShell(item, uid: getuid(), destination: trashDestination(for: item.plistPath, home: home))
                else { throw Refusal.unsafeLabel }
                cmd = line
            }
            try runAdmin(cmd)
            // `mv -n` exits 0 even when it moved nothing; only the disk says whether the file left.
            if action == .remove, FileManager.default.fileExists(atPath: item.plistPath) {
                throw Refusal.fileStillInPlace(item.plistPath)
            }
        } else {
            let (code, err) = runChecked("/bin/launchctl", args)
            if code != 0 && action != .remove, let err { throw err }
            if action == .remove {
                try FileManager.default.trashItem(at: URL(fileURLWithPath: item.plistPath), resultingItemURL: nil)
            }
        }
    }

    /// T76: removes many items the owner ticked and confirmed, each with its own outcome (nil = removed). The ones in
    /// the owner's folder go one by one, as Remove does; the ones under /Library in one administrator prompt — a
    /// cancelled prompt leaves all of them, and each is checked on the disk after, since `mv -n` exits 0 having moved
    /// nothing.
    public static func removeAll(_ items: [LaunchItem], home: String = NSHomeDirectory()) -> [(item: LaunchItem, refusal: Refusal?)] {
        var out: [(item: LaunchItem, refusal: Refusal?)] = []
        let admin = items.filter { BackgroundPolicy.needsAdmin($0, .remove) }
        for item in items where !BackgroundPolicy.needsAdmin(item, .remove) {
            do { try perform(.remove, on: item, home: home); out.append((item, nil)) } catch { out.append((item, Refusal(error))) }
        }
        guard !admin.isEmpty else { return out }
        let destinations = UninstallRules.trashDestinations(for: admin.map(\.plistPath), home: home,
                                                            stamp: Int(Date().timeIntervalSince1970))
        let (command, refused) = BackgroundBulk.adminCommand(admin, uid: getuid(), destinations: destinations)
        out += refused.map { ($0, Refusal.unsafeLabel) }
        let ran = admin.filter { a in !refused.contains(a) }
        guard let command else { return out }
        do { try runAdmin(command) } catch { return out + ran.map { ($0, Refusal(error)) } }
        return out + ran.map { a in (a, FileManager.default.fileExists(atPath: a.plistPath) ? Refusal.fileStillInPlace(a.plistPath) : nil) }
    }

    /// `~/.Trash/<name> <time>` so a second removal of the same name never overwrites the first.
    public static func trashDestination(for path: String, home: String) -> String {
        UninstallRules.trashDestinations(for: [path], home: home, stamp: Int(Date().timeIntervalSince1970))[0]
    }

    /// macOS shows its own password prompt; the password never passes through Pulse. No timeout: the prompt waits on
    /// the owner.
    public static func runAdmin(_ shellCommand: String) throws {
        let script = "do shell script " + AppleScript.quote(shellCommand) + " with administrator privileges"
        let (code, err) = runChecked("/usr/bin/osascript", ["-e", script])
        if code != 0, let err {
            // -128 is AppleScript's "user cancelled": the owner closed macOS's password prompt.
            if case .toolSaid(let said) = err, said.contains("-128") { throw Refusal.cancelled }
            throw err
        }
    }

    /// Exit code and, when it failed, what to tell the owner (never empty). No timeout: it deletes simulators and
    /// changes launchd jobs, which must not be cut in half.
    static func runChecked(_ tool: String, _ args: [String]) -> (Int32, Refusal?) {
        let r = Subprocess.run(tool, args)
        if r.succeeded { return (0, nil) }
        if case .exited(let code) = r.outcome { return (code, r.failure((tool as NSString).lastPathComponent)) }
        return (-1, r.failure((tool as NSString).lastPathComponent))
    }
}
