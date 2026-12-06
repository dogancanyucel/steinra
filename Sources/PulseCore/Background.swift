import Foundation

/// Where a launchd job is defined. The folder decides who runs it, whether the admin password is needed, and whether it
/// can be removed at all (Apple's live on the sealed system volume — SIP — and can only be stopped or disabled).
public enum LaunchDomain: String, Sendable, CaseIterable, Comparable {
    case userAgent      // ~/Library/LaunchAgents — runs as the owner
    case globalAgent    // /Library/LaunchAgents — runs as the owner, file owned by root
    case globalDaemon   // /Library/LaunchDaemons — runs as root
    case appleAgent     // /System/Library/LaunchAgents
    case appleDaemon    // /System/Library/LaunchDaemons

    public static func < (a: Self, b: Self) -> Bool { allCases.firstIndex(of: a)! < allCases.firstIndex(of: b)! }

    public var isApple: Bool { self == .appleAgent || self == .appleDaemon }
    /// Agents run in the owner's GUI session; daemons in the system domain.
    public var isDaemon: Bool { self == .globalDaemon || self == .appleDaemon }

    public static func folders(home: String) -> [(LaunchDomain, String)] {
        [(.userAgent, home + "/Library/LaunchAgents"), (.globalAgent, "/Library/LaunchAgents"),
         (.globalDaemon, "/Library/LaunchDaemons"), (.appleAgent, "/System/Library/LaunchAgents"),
         (.appleDaemon, "/System/Library/LaunchDaemons")]
    }
}

public struct LaunchItem: Sendable, Equatable, Identifiable {
    public var label: String
    public var plistPath: String
    public var program: String?
    public var domain: LaunchDomain
    public var runAtLoad: Bool
    public var keepAlive: Bool
    public var id: String { plistPath }

    /// Reads a launchd plist. A plist without a Label is named after its file (launchd itself refuses such a plist,
    /// but it still sits in the folder and the owner should see it).
    public init(plist: [String: Any], path: String, domain: LaunchDomain) {
        let file = (path as NSString).lastPathComponent
        label = (plist["Label"] as? String) ?? (file.hasSuffix(".plist") ? String(file.dropLast(6)) : file)
        plistPath = path
        program = (plist["Program"] as? String) ?? (plist["ProgramArguments"] as? [String])?.first
        self.domain = domain
        runAtLoad = (plist["RunAtLoad"] as? Bool) ?? false
        keepAlive = (plist["KeepAlive"] as? Bool) ?? ((plist["KeepAlive"] as? [String: Any]) != nil)
    }
}

public enum LaunchAction: String, Sendable, CaseIterable {
    case stop, disable, enable, remove
}

public enum LaunchState: Sendable, Equatable {
    case running(pid: Int32)
    case loaded       // known to launchd, not running now
    case notLoaded
    case unknown      // daemons: the system domain cannot be listed without root; agents: `launchctl list` failed

    /// An agent's state from `launchctl list`. A nil list — the read failed or gave no answer — is unknown: an empty
    /// one showed every agent as "not loaded" and hid Stop on each.
    public static func agent(_ label: String, in list: [String: Int32?]?) -> LaunchState {
        guard let list else { return .unknown }
        guard let entry = list[label] else { return .notLoaded }
        return entry.map { .running(pid: $0) } ?? .loaded
    }

    /// Daemons' states, by plist path. The system domain cannot be listed without root, so a daemon is read from the
    /// processes: running only when launchd itself started a process of its program (parent pid 1) and no other daemon
    /// runs that program; anything else is unknown. Matching by program alone marked
    /// `com.apple.xpc.uscwoap` (`/bin/bash`) running whenever any shell ran, and one `diskimagesiod` all three of its
    /// entries — each with that process's memory (measured on this Mac, 2026-11-19: 8 programs shared by 2–6 entries).
    public static func daemons(_ items: [LaunchItem], processes: [ProcessRow]) -> [String: LaunchState] {
        var claims: [String: Int] = [:]
        for i in items { if let p = i.program { claims[p, default: 0] += 1 } }
        var started: [String: Int32] = [:]
        for r in processes where r.ppid == 1 { started[r.path] = min(started[r.path] ?? r.pid, r.pid) }
        var out: [String: LaunchState] = [:]
        for i in items {
            guard let p = i.program, claims[p] == 1, let pid = started[p] else { out[i.plistPath] = .unknown; continue }
            out[i.plistPath] = .running(pid: pid)
        }
        return out
    }
}

public enum BackgroundPolicy {
    /// Stopping any of these freezes, logs out or reboots the Mac, or breaks sign-in. They are listed but never offered
    /// an action — even though the owner asked for "everything" (2026-11-12), this list is the line between "closes a
    /// feature" and "breaks the computer".
    public static let untouchable: Set<String> = [
        "com.apple.WindowServer", "com.apple.loginwindow", "com.apple.opendirectoryd", "com.apple.securityd",
        "com.apple.trustd", "com.apple.configd", "com.apple.coreservicesd", "com.apple.lsd", "com.apple.notifyd",
        "com.apple.logd", "com.apple.syslogd", "com.apple.diskarbitrationd", "com.apple.kextd", "com.apple.kernelmanagerd",
        "com.apple.powerd", "com.apple.mDNSResponder", "com.apple.cfprefsd.xpc.daemon", "com.apple.cfprefsd.xpc.agent",
        "com.apple.Dock.agent", "com.apple.Finder", "com.apple.SystemUIServer.agent", "com.apple.coreaudiod",
        "com.apple.hidd", "com.apple.backupd", "com.apple.authd", "com.apple.tccd", "com.apple.tccd.system",
        "com.apple.runningboardd", "com.apple.distnoted.xpc.daemon", "com.apple.UserEventAgent-System",
        "com.apple.coreduetd", "com.apple.mds", "com.apple.apfsd", "com.apple.fseventsd", "com.apple.watchdogd",
        "com.apple.usermanagerd", "com.apple.containermanagerd", "com.apple.secd", "com.apple.akd", "com.apple.WindowManager",
    ]

    /// What the owner may do to an item. Apple's own: stop and disable only (the files are on the sealed volume).
    /// `disabled` nil (launchd's disabled list could not be read): both Disable and Enable are offered — each is
    /// harmless when the item is already that way — rather than guessing one.
    public static func actions(for item: LaunchItem, disabled: Bool?) -> [LaunchAction] {
        if untouchable.contains(item.label) || !isSafeLabel(item.label) { return [] }
        var a: [LaunchAction] = [.stop]
        a += disabled.map { [$0 ? .enable : .disable] } ?? [.disable, .enable]
        if !item.domain.isApple { a.append(.remove) }
        return a
    }

    /// Two confirmations: everything Apple's, and every removal.
    public static func needsSecondConfirmation(_ item: LaunchItem, _ action: LaunchAction) -> Bool {
        item.domain.isApple || action == .remove
    }

    /// Admin password: anything in the system domain, and any file under /Library (owned by root).
    public static func needsAdmin(_ item: LaunchItem, _ action: LaunchAction) -> Bool {
        item.domain.isDaemon || (action == .remove && item.domain != .userAgent)
    }

    /// A label goes into a shell command that may run as root; only launchd's own label alphabet is accepted, so a
    /// crafted plist cannot smuggle a command in (`com.evil"; rm -rf /` is refused).
    public static func isSafeLabel(_ label: String) -> Bool {
        !label.isEmpty && label.count <= 200 && label.unicodeScalars.allSatisfy {
            CharacterSet.alphanumerics.contains($0) && $0.isASCII || "._-".unicodeScalars.contains($0)
        }
    }
}

public enum LaunchCommand {
    /// The `launchctl` arguments for an action, or nil when the label is unsafe. `remove` is bootout here; moving the
    /// plist to the Trash is a separate file step.
    public static func arguments(_ action: LaunchAction, item: LaunchItem, uid: UInt32) -> [String]? {
        guard BackgroundPolicy.isSafeLabel(item.label) else { return nil }
        let target = item.domain.isDaemon ? "system/\(item.label)" : "gui/\(uid)/\(item.label)"
        switch action {
        case .stop, .remove: return ["bootout", target]
        case .disable: return ["disable", target]
        case .enable: return ["enable", target]
        }
    }

    /// The shell line that removes one item as root: bootout, then its plist to `destination` in the Trash. `;` and not
    /// `&&`: bootout fails for a job that is not loaded, and that must not keep the file. nil when the label is unsafe.
    /// One removal and many (`BackgroundBulk.adminCommand`) use this one line.
    public static func removeShell(_ item: LaunchItem, uid: UInt32, destination: String) -> String? {
        guard let args = arguments(.remove, item: item, uid: uid) else { return nil }
        return (["/bin/launchctl"] + args).map(shellQuote).joined(separator: " ")
            + " ; /bin/mv -n " + shellQuote(item.plistPath) + " " + shellQuote(destination)
    }

    /// Single-quotes a word for /bin/sh: the only character that needs care inside single quotes is the quote itself.
    public static func shellQuote(_ s: String) -> String {
        "'" + s.replacingOccurrences(of: "'", with: "'\\''") + "'"
    }
}

public enum LaunchctlOutput {
    /// `launchctl list`: "PID\tStatus\tLabel" rows; PID "-" when not running. nil without that header line: the
    /// command failed, and no row is not the same as "nothing loaded".
    public static func parseList(_ text: String) -> [String: Int32?]? {
        guard text.hasPrefix("PID\tStatus\tLabel") else { return nil }
        var out: [String: Int32?] = [:]
        for line in text.split(separator: "\n").dropFirst() {
            let f = line.split(separator: "\t", omittingEmptySubsequences: false)
            guard f.count >= 3 else { continue }
            out[String(f[2])] = Int32(f[0])
        }
        return out
    }

    /// `launchctl print-disabled <domain>`: lines like `"com.x" => disabled`; returns the disabled labels.
    /// nil without the `disabled services = {` block: the command failed, and that is not "nothing disabled".
    public static func parseDisabled(_ text: String) -> Set<String>? {
        guard text.contains("disabled services = {") else { return nil }  // not words: launchctl's output
        var out: Set<String> = []
        for line in text.split(separator: "\n") {
            let t = line.trimmingCharacters(in: .whitespaces)
            guard t.hasSuffix("=> disabled") || t.hasSuffix("=> true"),
                  let q1 = t.firstIndex(of: "\""), let q2 = t[t.index(after: q1)...].firstIndex(of: "\"") else { continue }
            out.insert(String(t[t.index(after: q1)..<q2]))
        }
        return out
    }
}

public enum AppleScript {
    /// An AppleScript string literal: backslash and double quote are the only characters that need escaping.
    public static func quote(_ s: String) -> String {
        "\"" + s.replacingOccurrences(of: "\\", with: "\\\\").replacingOccurrences(of: "\"", with: "\\\"") + "\""
    }
}

/// A running app as AppKit reports it, kept free of AppKit so the matching is testable.
/// A running app as macOS reports it (NSRunningApplication), reduced to what Background items and `RunningList` need.
public struct RunningApp: Sendable, Equatable, Hashable {
    /// Dock app, background (menu bar / helper) app, or neither.
    public enum Policy: Sendable, Equatable, Hashable { case regular, accessory, prohibited }
    public var bundleID: String
    public var path: String
    public var name: String
    public var policy: Policy
    public var isFrontmost: Bool
    public init(bundleID: String, path: String, name: String, policy: Policy = .regular, isFrontmost: Bool = false) {
        self.bundleID = bundleID; self.path = path; self.name = name; self.policy = policy; self.isFrontmost = isFrontmost
    }
}

public enum RelatedApps {
    /// Running apps that a launchd item belongs to. Stopping a helper does not quit its app — the owner stopped
    /// `com.docker.vmnetd` (2026-11-12), typed the password, and the app's menu bar icon stayed — so Pulse offers to quit
    /// these too. Exact: the item's program lives inside the app. Vendor: the label and the app's bundle id share their
    /// first two parts (`com.docker.vmnetd` ↔ `com.docker.docker`). Apple's own are never matched by vendor.
    public static func find(for item: LaunchItem, among apps: [RunningApp]) -> [RunningApp] {
        let vendor = item.label.split(separator: ".").prefix(2).joined(separator: ".")
        return apps.filter { app in
            if let p = item.program, p.hasPrefix(app.path + "/") { return true }
            guard vendor.split(separator: ".").count == 2, vendor != "com.apple", !app.bundleID.isEmpty else { return false }
            return app.bundleID.hasPrefix(vendor + ".")
        }
    }
}
