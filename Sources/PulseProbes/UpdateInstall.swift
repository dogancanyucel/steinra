import Darwin
import Foundation
import PulseCore
import Security

/// Puts a new Steinra in this one's place (T204). Steinra takes the new copy out of its disk image, beside itself, and checks it there;
/// once Steinra has closed, `steinra update-swap` (this file's `swap`) exchanges the two in one step, so there is never a moment
/// without a Steinra, and keeps the old one until the new one has run for a minute.
public enum UpdateInstall {
    public enum Place: Sendable, Equatable {
        case replaceable
        /// Not signed for release: agents install such copies on the owner's Mac. A released copy has another signature, and macOS would
        /// ask for Full Disk Access again.
        case developmentBuild
        /// Steinra may not change the folder it stands in: a disk image, a managed Mac, another account's copy, or a folder macOS guards.
        case notReplaceable
    }

    public static func place(of app: URL, isReleased: (URL) -> Bool = AppSignature.isReleased, isOpen: (URL) -> Bool = { UpdateInstall.isOpen($0) }) -> Place {
        guard app.pathExtension == "app", isReleased(app) else { return .developmentBuild }
        // macOS runs an app opened straight from its download out of a read-only copy elsewhere.
        guard !app.path.contains("/AppTranslocation/"), [app, app.deletingLastPathComponent()].allSatisfy({ access($0.path, W_OK) == 0 }) else { return .notReplaceable }
        // Steinra itself may read where it stands; its helper is asked about, and at an idle moment nobody is there to answer.
        return isOpen(app) ? .replaceable : .notReplaceable
    }

    /// Whether the helper may read here without macOS asking him first: anywhere but in his Desktop, Documents and Downloads, while Steinra has
    /// not been let into them.
    public static func isOpen(_ app: URL, home: String = NSHomeDirectory(), fullDiskAccess: () -> Bool? = SSDProbe.fullDiskAccess,
                       granted: () -> Set<String> = { SSDProbe.grantedFolders() }) -> Bool {
        let path = app.resolvingSymlinksInPath().path
        guard let folder = SSDProbe.guardedFolders.first(where: { path.hasPrefix(home + "/" + $0 + "/") }) else { return true }
        return fullDiskAccess() == true || granted().contains(folder)
    }

    /// Beside the app, so the exchange stays on one volume. No `.app` in its names: macOS must not take the copy for a second Steinra.
    static func folder(beside app: URL) -> URL { app.deletingLastPathComponent().appendingPathComponent("." + ThisApp.bundleID + ".update") }
    static func other(beside app: URL) -> URL { folder(beside: app).appendingPathComponent("copy") }

    /// Removes what an update left beside the app: the old copy, or one that was never swapped in.
    public static func clear(beside app: URL) { try? FileManager.default.removeItem(at: folder(beside: app)) }

    public enum Trouble: Error, Sendable, Equatable {
        /// The image or the disk did not play along: worth another try.
        case notNow
        /// The disk does not hold the new copy: said, for his next press alone changes nothing.
        case diskFull
        /// Not a Steinra this one may become: another signature, another version than was offered, or made for a newer macOS.
        case wrongApp
    }

    /// - image: the downloaded file, whose own signature held. - work: a folder of Steinra's for the mount.
    /// - running: this Steinra's own version: the app may have been moved or replaced by hand since it started.
    /// - genuine: whether a copy carries on this app's signature. - notarized: whether Apple has seen it, as it had seen this app.
    /// - take: copies the app out of its image. - flush: puts the copy on the disk itself.
    public static func prepare(_ image: URL, version: NewVersion.Number, beside app: URL, running: NewVersion.Number, work: URL,
                               genuine: (URL) -> (URL) -> Bool = AppSignature.strictlyLater,
                               notarized: (_ copy: URL, _ app: URL) -> Bool = AppSignature.isNotarized,
                               take: (URL, URL) throws -> Void = { try FileManager.default.copyItem(at: $0, to: $1) },
                               flush: (URL) -> Void = UpdateInstall.flush) -> Trouble? {
        guard self.version(of: app) == running else { return .notNow }
        let files = FileManager.default, mount = work.appendingPathComponent("mount"), copy = other(beside: app)
        clear(beside: app)
        // Nothing half taken out stays beside the app (4 entries did on a full volume, measured 2026-12-23).
        var taken = false
        defer { if !taken { clear(beside: app) } }
        // Steinra was ended while an earlier one was mounted.
        if isMounted(mount) { detach(mount) }
        do {
            try files.createDirectory(at: mount, withIntermediateDirectories: true)
            try files.createDirectory(at: folder(beside: app), withIntermediateDirectories: false, attributes: [.posixPermissions: 0o700])
        } catch { return trouble(error) }
        guard Subprocess.run("/usr/bin/hdiutil", ["attach", "-quiet", "-readonly", "-nobrowse", "-noautoopen", "-mountpoint", mount.path, image.path], timeout: 60).succeeded else { return .notNow }
        defer { detach(mount); try? files.removeItem(at: mount) }
        do { try take(mount.appendingPathComponent(ThisApp.name + ".app"), copy) } catch { return trouble(error) }
        guard fits(copy, version: version), genuine(app)(copy) else { return .wrongApp }
        // Not a reason to give the version up: macOS may not know Apple's ticket yet.
        guard notarized(copy, app) else { return .notNow }
        flush(copy)
        taken = true
        return nil
    }

    /// Every file of the copy on the disk, not in the Mac's memory: a power cut seconds after the exchange could keep the copy's new place and lose what
    /// was in it, and nobody was left to put the old one back (T224). A volume that cannot do it stays as it was.
    public static func flush(_ copy: URL) {
        func sync(_ path: String, _ wholeDrive: Bool) {
            let file = open(path, O_RDONLY | O_NOFOLLOW)
            guard file >= 0 else { return }
            defer { close(file) }
            if !wholeDrive || fcntl(file, F_FULLFSYNC) != 0 { fsync(file) }
        }
        for case let file as URL in FileManager.default.enumerator(at: copy, includingPropertiesForKeys: nil) ?? .init() { sync(file.path, false) }
        // The drive's own memory once, after all of them.
        sync(copy.path, false)
        sync(copy.deletingLastPathComponent().path, true)
    }

    private static func trouble(_ error: Error) -> Trouble { Refusal(error) == .diskFull ? .diskFull : .notNow }

    private static func detach(_ mount: URL) {
        if !Subprocess.run("/usr/bin/hdiutil", ["detach", "-quiet", mount.path], timeout: 30).succeeded {
            _ = Subprocess.run("/usr/bin/hdiutil", ["detach", "-quiet", "-force", mount.path], timeout: 30)
        }
    }
    /// Whether another volume stands at this folder.
    static func isMounted(_ folder: URL) -> Bool {
        var here = stat(), above = stat()
        return lstat(folder.path, &here) == 0 && lstat(folder.deletingLastPathComponent().path, &above) == 0 && here.st_dev != above.st_dev
    }

    /// The version that was offered, for this macOS: another one would start, find itself offered the same update and close again.
    static func fits(_ copy: URL, version: NewVersion.Number, system: OperatingSystemVersion = ProcessInfo.processInfo.operatingSystemVersion) -> Bool {
        guard let info = NSDictionary(contentsOf: copy.appendingPathComponent("Contents/Info.plist")) as? [String: Any],
              info["CFBundleIdentifier"] as? String == ThisApp.bundleID, self.version(of: copy) == version,
              let least = (info["LSMinimumSystemVersion"] as? String).flatMap(NewVersion.Number.init),
              let mine = NewVersion.Number("\(system.majorVersion).\(system.minorVersion).\(system.patchVersion)") else { return false }
        return least <= mine
    }

    static func version(of app: URL) -> NewVersion.Number? {
        (NSDictionary(contentsOf: app.appendingPathComponent("Contents/Info.plist"))?[AppVersion.shortKey] as? String).flatMap(NewVersion.Number.init)
    }

    // MARK: The exchange, in the helper

    /// Whether the helper can read both copies. Where macOS asks him first, this waits for his answer.
    public static func readsBoth(_ app: URL) -> Bool { version(of: app) != nil && version(of: other(beside: app)) != nil }

    /// What the exchange needs from the Mac.
    public struct Steps {
        /// Waits for Steinra to close; false when it goes on running.
        public var closed: () -> Bool
        /// Waits on for one that was slow to close; true when it did, for this update, and nobody has opened it since.
        public var closedLate: () -> Bool
        /// What an app asks of a later copy of itself.
        public var genuine: (_ app: URL) -> (_ copy: URL) -> Bool
        public var open: (URL, _ arguments: [String]) -> Void
        /// Waits for the new copy's first minute (`UpdateTrial`).
        public var runs: () -> Bool
        /// Ends a copy that hangs.
        public var end: (URL) -> Void
        public init(closed: @escaping () -> Bool, closedLate: @escaping () -> Bool = { false }, genuine: @escaping (URL) -> (URL) -> Bool = AppSignature.later, open: @escaping (URL, [String]) -> Void,
                    runs: @escaping () -> Bool, end: @escaping (URL) -> Void) {
            (self.closed, self.closedLate, self.genuine, self.open, self.runs, self.end) = (closed, closedLate, genuine, open, runs, end)
        }
    }
    public enum Outcome: String, Sendable { case updated, wentBack, notSwapped, stillOpen }

    /// Said to the old copy when it is opened again, with the version that could not be installed.
    public static let wentBack = "--update-went-back"
    /// The version after it; "" when the helper could not read one, nil when it said nothing.
    public static func wentBack(in arguments: [String]) -> String? {
        arguments.firstIndex(of: wentBack).map { $0 + 1 < arguments.count ? arguments[$0 + 1] : "" }
    }
    /// Said to either copy: he had sent the Dock icon away (T35), so it stays away.
    public static let noDock = "--no-dock"

    /// Puts the new copy in the app's place, or the old one back. Any program of the user's can write where the copy lies, but macOS lets
    /// only its maker change an app in its place: so what was put there is asked about once more where it stands, and an older version,
    /// however genuine, is never put there (it would bring its old faults back).
    /// - arguments: how it opens (`--open settings` after his press).
    public static func swap(_ app: URL, opening arguments: [String] = [], _ steps: Steps) -> Outcome {
        guard steps.closed() else {
            clear(beside: app)
            // It had closed for this helper, which had given up: he had no Steinra until he opened one (T224).
            if steps.closedLate() { steps.open(app, arguments) }
            return .stillOpen
        }
        // Read from the app in its place, before anything moves.
        let copy = other(beside: app), genuine = steps.genuine(app), old = version(of: app), new = version(of: copy)
        let back = arguments + [wentBack] + (new.map { [$0.description] } ?? [])
        var exchanged = false
        func stands(_ here: URL, _ wanted: NewVersion.Number?) -> Bool { wanted != nil && version(of: here) == wanted && genuine(here) }
        func put(_ wanted: NewVersion.Number?) -> Bool {
            guard stands(copy, wanted), exchange(copy, app) else { return false }
            exchanged.toggle()
            return stands(app, wanted)
        }

        guard let old, let new, new > old, put(new) else {
            if exchanged, stands(copy, old), exchange(copy, app) { exchanged = false }
            // The app nobody moved is opened whatever is asked about it: he had a running Steinra a moment ago. What was put there and
            // refused is not.
            if !exchanged { clear(beside: app); steps.open(app, back) }
            return .notSwapped
        }
        steps.open(app, arguments)
        if steps.runs() { clear(beside: app); return .updated }
        steps.end(app)
        // Another one stands there by now, put there by hand: neither replaced nor thrown away (T224).
        // One whose version cannot be read is the damaged new copy, no choice of his: the good old one had been thrown away for it (T233).
        let there = version(of: app)
        guard there == new || there == nil && FileManager.default.fileExists(atPath: app.path) else { clear(beside: app); steps.open(app, arguments); return .notSwapped }
        // The old copy is thrown away only once it is back in its place or not needed any more.
        if put(old) { clear(beside: app); steps.open(app, back); return .wentBack }
        // Without it the new one is all there is.
        if stands(app, new) { steps.open(app, back) }
        return .notSwapped
    }

    /// The two change places at one instant; false when the volume cannot do that or one of them is not there.
    static func exchange(_ a: URL, _ b: URL) -> Bool { renamex_np(a.path, b.path, UInt32(RENAME_SWAP)) == 0 }
}

/// Whose signature an app carries, asked of macOS itself.
public enum AppSignature {
    /// Signed with a Developer ID, as a released copy is. Only the signature is read: a damaged or an added file does not make a released
    /// copy a development build.
    public static func isReleased(_ app: URL) -> Bool {
        let developerID = "anchor apple generic and certificate 1[field.1.2.840.113635.100.6.2.6] exists and certificate leaf[field.1.2.840.113635.100.6.1.13] exists"  // not words: macOS's own language for signatures
        return holds(app, requirement(developerID), SecCSFlags(rawValue: kSecCSBasicValidateOnly))
    }

    /// Whether another copy may take `app`'s place: it meets what macOS asks of a later copy (`app`'s designated requirement: the same maker
    /// and the same app, which Full Disk Access goes by too), is whole and unchanged, and was notarized by Apple when `app` is a released
    /// copy. The question is fixed here: what happens to `app` afterwards does not change it.
    public static func later(than app: URL) -> (URL) -> Bool {
        let asked = asked(by: app), released = isReleased(app)
        return { holds($0, asked, whole) && (!released || isNotarized($0)) }
    }
    /// The same for a copy just taken out of its image, to which nothing at all may have been added; Apple's part is asked apart. Not for
    /// the owner's own copy, where a file may have been put beside its contents.
    public static func strictlyLater(than app: URL) -> (URL) -> Bool {
        let asked = asked(by: app)
        return { holds($0, asked, whole.union(SecCSFlags(rawValue: kSecCSStrictValidate))) }
    }
    /// Whether Apple has notarized the copy, when it had notarized `app`.
    public static func isNotarized(_ copy: URL, like app: URL) -> Bool { !isReleased(app) || isNotarized(copy) }

    private static let whole = SecCSFlags(rawValue: kSecCSCheckNestedCode | kSecCSCheckAllArchitectures)
    private static func isNotarized(_ app: URL) -> Bool { holds(app, requirement("notarized"), whole) }
    private static func holds(_ app: URL, _ requirement: SecRequirement?, _ flags: SecCSFlags) -> Bool {
        guard let code = code(app), let requirement else { return false }
        return SecStaticCodeCheckValidity(code, flags, requirement) == errSecSuccess
    }
    private static func asked(by app: URL) -> SecRequirement? {
        var asked: SecRequirement?
        return code(app).map { SecCodeCopyDesignatedRequirement($0, [], &asked) } == errSecSuccess ? asked : nil
    }
    private static func code(_ app: URL) -> SecStaticCode? {
        var code: SecStaticCode?
        return SecStaticCodeCreateWithPath(app as CFURL, [], &code) == errSecSuccess ? code : nil
    }
    private static func requirement(_ text: String) -> SecRequirement? {
        var requirement: SecRequirement?
        return SecRequirementCreateWithString(text as CFString, [], &requirement) == errSecSuccess ? requirement : nil
    }
}
