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
    /// The apps the job says it belongs to (`AssociatedBundleIdentifiers`, one id or a list).
    public var associated: [String]
    /// The plist's own `Disabled`: launchd leaves such a job off until its own list says otherwise (`LaunchctlOutput.overrides`).
    public var isDisabledInPlist: Bool
    public var id: String { plistPath }

    /// Whether launchd leaves it off: as launchd's own list says, else as the plist does; nil while the list cannot be read.
    public func isDisabled(_ overrides: [String: Bool]?) -> Bool? { overrides.map { $0[label] ?? isDisabledInPlist } }

    /// A job macOS ships switched off that is not switched on now, or may not be: Remote Login, Screen Sharing, File Sharing and some
    /// thirty more. launchd's own list may say "disabled" of one as well (Screen Sharing here), so that is no sign of his own hand.
    public func isOffByMacOS(_ overrides: [String: Bool]?) -> Bool { domain.isApple && isDisabledInPlist && overrides?[label] != false }

    /// Reads a launchd plist. A plist without a Label is named after its file (launchd itself refuses such a plist,
    /// but it still sits in the folder and the owner should see it).
    public init(plist: [String: Any], path: String, domain: LaunchDomain) {
        let file = (path as NSString).lastPathComponent
        label = (plist["Label"] as? String) ?? (file.hasSuffix(".plist") ? String(file.dropLast(6)) : file)
        plistPath = path
        program = (plist["Program"] as? String) ?? (plist["ProgramArguments"] as? [String])?.first
        self.domain = domain
        associated = (plist["AssociatedBundleIdentifiers"] as? [String]) ?? (plist["AssociatedBundleIdentifiers"] as? String).map { [$0] } ?? []
        isDisabledInPlist = (plist["Disabled"] as? Bool) ?? false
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
    case unknown      // launchd's list could not be read

    /// A job's state in launchd's own list of its domain (`LaunchdProbe.jobs`: every label it has loaded, with the pid of each that
    /// runs). A nil list — the read failed or gave no answer — is unknown: an empty one showed every agent as "not loaded" and hid
    /// Stop on each. A daemon's was guessed from the processes, "daemon" where that said nothing, and a bash launchd had started
    /// made `com.apple.xpc.uscwoap` (`/bin/bash`) run (T206).
    public static func of(_ label: String, in jobs: [String: Int32?]?) -> LaunchState {
        guard let jobs else { return .unknown }
        guard let entry = jobs[label] else { return .notLoaded }
        return entry.map { .running(pid: $0) } ?? .loaded
    }
    public var isRunning: Bool { if case .running = self { true } else { false } }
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
        // As macOS 26 names them (T206): seven names above matched no job there, so sound, name lookup, the window manager and
        // the user accounts had their Stop and Disable, and a disabled one stays off over restarts.
        "com.apple.audio.coreaudiod", "com.apple.metadata.mds", "com.apple.mobile.usermanagerd", "com.apple.coreservices.launchservicesd",
        "com.apple.logind", "com.apple.sessionlogoutd", "com.apple.distnoted.xpc.agent", "com.apple.UserEventAgent-Aqua",
        "com.apple.UserEventAgent-LoginWindow", "com.apple.UserEventAgent-CryptexContainer",
        // No program starts, no password is taken, a part of the system is not there, or nothing watches the heat.
        "com.apple.MobileFileIntegrity", "com.apple.security.syspolicy", "com.apple.taskgated", "com.apple.mobile.keybagd",
        "com.apple.security.authhost", "com.apple.security.cryptexd", "com.apple.xpc.smd", "com.apple.thermald", "com.apple.thermalmonitord",
        // What the way back needs: the password dialogs and the helper behind them, through which Enable itself runs, the sandbox no app
        // starts without, and a keyboard, a mouse and a screen to type on.
        "com.apple.security.authtrampoline", "com.apple.security.agent", "com.apple.security.agent.login", "com.apple.CoreAuthentication",
        "com.apple.LocalAuthentication.userauthd", "com.apple.LocalAuthentication.UIAgent", "com.apple.ctkd", "com.apple.coreservices.appleevents",
        "com.apple.secinitd", "com.apple.bluetoothd", "com.apple.displaypolicyd",
    ]
    /// Names of an older macOS, kept for it; every other one is a job of this Mac's (`LaunchdProbeTests` asks).
    static let retired: Set<String> = ["com.apple.kextd", "com.apple.authd", "com.apple.coreaudiod", "com.apple.mds", "com.apple.usermanagerd"]

    /// macOS adds a word to a name from version to version (`com.apple.mDNSResponder.reloaded`, `com.apple.WindowManager.agent`) or has
    /// the same service twice (`com.apple.trustd.agent`).
    public static func isUntouchable(_ label: String) -> Bool {
        untouchable.contains(label) || [".agent", ".daemon", ".system", ".reloaded"].contains { label.hasSuffix($0) && untouchable.contains(String(label.dropLast($0.count))) }
    }

    /// What the owner may do to an item. Apple's own: stop and disable only (the files are on the sealed volume).
    /// `disabled` nil (launchd's disabled list could not be read): both Disable and Enable are offered — each is
    /// harmless when the item is already that way — rather than guessing one.
    /// - offByMacOS: System Settings › Sharing switches such a one on, and says what it opens: one press on Enable here would have made the
    ///   Mac reachable from the network, after a question that spoke of something else (T206).
    public static func actions(for item: LaunchItem, disabled: Bool?, offByMacOS: Bool = false) -> [LaunchAction] {
        guard isSafeLabel(item.label) else { return [] }
        // One switched off here before it stood on the list has its way back, and no other button.
        if isUntouchable(item.label) { return disabled == true && !offByMacOS ? [.enable] : [] }
        var a: [LaunchAction] = [.stop]
        if offByMacOS { return a }
        a += disabled.map { [$0 ? .enable : .disable] } ?? [.disable, .enable]
        if !item.domain.isApple { a.append(.remove) }
        return a
    }

    /// Two confirmations: everything Apple's but Enable, which gives back what macOS ships, and every removal.
    public static func needsSecondConfirmation(_ item: LaunchItem, _ action: LaunchAction) -> Bool {
        item.domain.isApple && action != .enable || action == .remove
    }

    /// Admin password: anything in the system domain, and any file under /Library (owned by root).
    public static func needsAdmin(_ item: LaunchItem, _ action: LaunchAction) -> Bool {
        item.domain.isDaemon || (action == .remove && item.domain != .userAgent)
    }

    /// A label goes into a shell command that may run as root; only the letters real labels are made of are accepted, so a
    /// crafted plist cannot smuggle a command in (`com.evil"; rm -rf /` is refused). Nor one read as an option (`-g`, T196). A
    /// space, `@` and `+` are in real ones: "Epic Games Launcher", `homebrew.mxcl.postgresql@17`; those stood as "protected" with no
    /// button (T206). Every use is one argument, or quoted (`LaunchCommand.shellQuote`).
    public static func isSafeLabel(_ label: String) -> Bool {
        func plain(_ c: Unicode.Scalar) -> Bool { c.isASCII && CharacterSet.alphanumerics.contains(c) || c == "." || c == "_" }
        guard let first = label.unicodeScalars.first, plain(first), label.count <= 200 else { return false }
        return label.unicodeScalars.allSatisfy { plain($0) || "- @+".unicodeScalars.contains($0) }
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
            + " ; " + moveShell(item.plistPath, to: destination)
    }

    /// The shell line that moves one file or folder as root to a free name in the owner's Trash. `-n` never writes over what
    /// has that name; `-h` never goes through a link that has it: any program of the owner's can put one there, and root
    /// then moved the file into the folder it named (T196).
    public static func moveShell(_ path: String, to destination: String) -> String {
        "/bin/mv -n -h " + shellQuote(path) + " " + shellQuote(destination)
    }

    /// Single-quotes a word for /bin/sh: the only character that needs care inside single quotes is the quote itself.
    public static func shellQuote(_ s: String) -> String {
        "'" + s.replacingOccurrences(of: "'", with: "'\\''") + "'"
    }
}

public enum LaunchctlOutput {
    /// `launchctl print-disabled <domain>`: lines like `"com.x" => disabled` and `"com.y" => enabled`; whether each label it names
    /// is disabled. A job it does not name is as its plist says: sshd and thirty more of Apple's are off there, and their row
    /// offered Disable and never Enable (T206).
    /// nil without the `disabled services = {` block: the command failed, and that is not "nothing disabled".
    public static func overrides(_ text: String) -> [String: Bool]? {
        guard text.contains("disabled services = {") else { return nil }  // not words: launchctl's output
        var out: [String: Bool] = [:]
        for line in text.split(separator: "\n") {
            let t = line.trimmingCharacters(in: .whitespaces)
            let off = t.hasSuffix("=> disabled") || t.hasSuffix("=> true")
            guard off || t.hasSuffix("=> enabled") || t.hasSuffix("=> false"),
                  let q1 = t.firstIndex(of: "\""), let q2 = t[t.index(after: q1)...].firstIndex(of: "\"") else { continue }
            out[String(t[t.index(after: q1)..<q2])] = off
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
            // Steinra's own Quit only hides it: a job of its maker's offered it.
            guard app.bundleID != ThisApp.bundleID else { return false }
            if let p = item.program, p.hasPrefix(app.path + "/") { return true }
            guard vendor.split(separator: ".").count == 2, vendor != "com.apple", !app.bundleID.isEmpty else { return false }
            return app.bundleID.hasPrefix(vendor + ".")
        }
    }
}
