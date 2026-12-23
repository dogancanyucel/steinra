import Foundation
import PulseCore
import PulseGateKit
import WinSDK

/// Installs a downloaded Steinra over the one that runs (T204), from outside it: the running Steinra copies its own folder to
/// `run\`, starts that copy with `--finish-update <folder>`, and the copy checks the Setup's signature, asks Steinra to close,
/// runs the Setup without a window and watches the new Steinra for a minute. When it does not stay, `run\` is put back.
///
/// The old program files are renamed aside, never overwritten: an agent's `steinra mcp` started from them runs on, where the
/// Setup's own way (Windows' Restart Manager) would have ended it and cut the agent off from Steinra for its whole session.
public struct WinUpdateSwap: Sendable {
    /// The update's own WM_CLOSE, and Steinra's answer when something began meanwhile.
    public static let closeMark: WPARAM = 3, staysOpen: LRESULT = 2
    public static let flag = "--finish-update", recoverFlag = "--recover"  // not words: flags
    /// `%LOCALAPPDATA%\Steinra\update`, Steinra's own folder.
    public let folder: String
    /// The room left on a folder's disk for this user; a test gives another.
    var free: @Sendable (String) -> UInt64? = WinUpdateSwap.freeSpace
    /// Puts files on the disk itself; a test notes which.
    var flush: @Sendable ([String]) -> Void = WinUpdateSwap.flushed

    public init(folder: String) { self.folder = folder }

    public func setup(_ version: String) -> String { folder + "\\" + (NewVersion.Number(version).map(NewVersion.System.windows.file) ?? "none") }
    public func signature(_ version: String) -> String { setup(version) + NewVersion.signatureSuffix }
    /// The copy that installs, and what is put back.
    var run: String { folder + "\\run" }
    var aside: String { folder + "\\old" }
    var planFile: String { folder + "\\plan.json" }
    var outcomeFile: String { folder + "\\outcome.txt" }

    // MARK: - The running Steinra's part

    public func plan() -> WinUpdate.Plan? {
        FileManager.default.contents(atPath: planFile).flatMap { try? JSONDecoder().decode(WinUpdate.Plan.self, from: $0) }
    }

    public func write(_ plan: WinUpdate.Plan) -> Bool {
        (try? JSONEncoder().encode(plan)).map { (try? $0.write(to: URL(fileURLWithPath: planFile))) != nil } ?? false
    }

    /// The Setup is there, whole and the maker's.
    public func isReady(_ offer: NewVersion.Offer, key: Data = NewVersion.makersKey) -> Bool {
        let version = offer.version.description
        guard let signature = FileManager.default.contents(atPath: signature(version)) else { return false }
        return WinUpdateSignature.holds(offer, file: setup(version), signature: signature, key: key)
    }

    /// Whether Steinra may change the folder it stands in. A no is asked again twice within half a second: a virus scanner that held the new file for a moment
    /// threw a waiting version away for a day (the Mac's T235). On a worker.
    public static func mayReplace(_ app: String, asks: (String) -> Bool = canWrite) -> Bool {
        for wait: DWORD in [0, 150, 300] {
            Sleep(wait)
            if asks(app) { return true }
        }
        return false
    }

    /// By a file made there that goes as it is closed.
    public static func canWrite(_ app: String) -> Bool {
        let probe = app + "\\" + UUID().uuidString + ".tmp"  // not words: a file's name
        let how = DWORD(FILE_ATTRIBUTE_TEMPORARY) | DWORD(FILE_FLAG_DELETE_ON_CLOSE)
        guard let file = withWide(probe, { CreateFileW($0, DWORD(GENERIC_WRITE) | DWORD(DELETE), 0, nil, DWORD(CREATE_NEW), how, nil) }),
              file != INVALID_HANDLE_VALUE else { return false }
        CloseHandle(file)
        return true
    }

    /// How the last install ended; nil while the installing copy still watches.
    public func outcome() -> WinUpdate.Outcome? {
        FileManager.default.contents(atPath: outcomeFile).flatMap { WinUpdate.Outcome(rawValue: String(decoding: $0, as: UTF8.self)) }
    }

    /// Everything of the last update goes; a file still in use (an agent's old `steinra mcp`) stays for the next time. Only this
    /// folder's own names are taken, never the folder it was given as a whole.
    public func clean() {
        guard !Self.isLink(folder) else { _ = withWide(folder) { RemoveDirectoryW($0) }; return }
        for name in [run, aside] { Self.removeTree(name) }
        for child in DiskFolders.children(of: folder) ?? [] where !child.isFolder { _ = withWide(child.path) { DeleteFileW($0) } }
        _ = withWide(folder) { RemoveDirectoryW($0) }
    }

    /// What came of the copy that installs and is put back.
    public enum Kept: Sendable, Equatable { case whole, noRoom, failed }

    /// The installed folder as it is now, in `run\`. Anything but `whole` leaves nothing there. The room is asked once and before the copy, which
    /// takes a share of it, and only a disk that surely lacks it is called full: a folder that could not be read sent him to clear his disk (T223).
    public func keep(_ plan: WinUpdate.Plan) -> Kept {
        Self.removeTree(run)
        _ = withWide(outcomeFile) { DeleteFileW($0) }
        guard let room = hasRoom(for: plan) else { return .failed }
        guard room else { return .noRoom }
        guard Self.copyTree(plan.app, to: run), let copied = Self.files(in: run) else { Self.removeTree(run); return .failed }
        // Before a file of the program moves: this copy and its plan are what a sign-in after a power cut brings the old Steinra back with.
        flush(copied + [planFile])
        return .whole
    }

    /// Files on the disk, not in Windows' memory: seconds after they were written a power cut kept their names and lost what was in them (T224). One that is
    /// open elsewhere stays as it is.
    static func flushed(_ files: [String]) {
        let sharing = DWORD(FILE_SHARE_READ | FILE_SHARE_WRITE | FILE_SHARE_DELETE)
        for file in files {
            guard let handle = withWide(file, { CreateFileW($0, DWORD(GENERIC_WRITE), sharing, nil, DWORD(OPEN_EXISTING), DWORD(FILE_ATTRIBUTE_NORMAL), nil) }),
                  handle != INVALID_HANDLE_VALUE else { continue }
            FlushFileBuffers(handle)
            CloseHandle(handle)
        }
    }

    /// Whether the disk holds the whole way, the way back included (`WinUpdate.room`); nil when the program's folder was not read whole or
    /// Windows does not say.
    func hasRoom(for plan: WinUpdate.Plan) -> Bool? {
        let app = DiskFolders.measure(plan.app, isFolder: true)
        // Both disks when the program lies on another one than the copy.
        guard !app.unread, let here = free(folder), let there = free(plan.app) else { return nil }
        return min(here, there) >= WinUpdate.room(for: app.bytes)
    }

    /// The room left for this user on a folder's disk, asked of the nearest folder that is there; nil when Windows does not say.
    static func freeSpace(_ folder: String) -> UInt64? {
        var place = folder, free = ULARGE_INTEGER()
        while !DiskFolders.exists(place), parent(place) != place { place = parent(place) }
        return withWide(place) { GetDiskFreeSpaceExW($0, &free, nil, nil) } ? free.QuadPart : nil
    }

    /// Starts the copy `keep` made; from here on it is the copy's.
    public func start() -> Bool {
        Self.launch(run + "\\Steinra.exe", [Self.flag, folder])  // not words: a file name
    }

    // MARK: - The copy's part

    /// What the copy does to the PC beside the files; a test gives others.
    public struct Hands {
        /// Checks the Setup and keeps it from being changed until it has run.
        var check: () -> Bool
        /// Asks the running Steinra to close, back in a moment; true once it has ended.
        var close: () -> Bool
        /// Puts the return after a power cut into Windows' hands (`RunOnce`), or takes it out.
        var remember: (Bool) -> Void
        var setup: () -> Int32?
        /// The new Steinra came up and is there a minute later.
        var stays: () -> Bool
        var endNew: () -> Void
        var open: () -> Void
    }

    public func finish(_ plan: WinUpdate.Plan, _ hands: Hands) -> WinUpdate.Outcome {
        guard hands.check() else { return .refused }
        guard hands.close() else { return .busy }
        hands.remember(true)
        defer { hands.remember(false) }
        guard let moved = moveAside(plan.app) else {
            hands.open()
            return .busy
        }
        let code = hands.setup()
        let outcome = WinUpdate.outcome(setup: code, stayed: code == 0 && hands.stays())
        if outcome != .installed {
            if isAnothers(plan) {
                hands.open()
                return .busy
            }
            hands.endNew()
            if !putBack(plan.app) { giveBack(moved) }
            hands.open()
        }
        return outcome
    }

    /// Whether a Steinra of neither version stands there by now, put there by hand: neither ended nor replaced by an older one (T224), on the way and at the
    /// sign-in after a way that was cut short (T223).
    private func isAnothers(_ plan: WinUpdate.Plan) -> Bool { Self.version(of: plan.app).map { $0 != plan.from && $0 != plan.to } ?? false }

    /// The version of the Steinra in a folder, as its installer wrote it; nil for one without.
    static func version(of app: String) -> String? {
        AppVersion(lines: try? String(contentsOfFile: app + "\\version.txt", encoding: .utf8))?.short  // not words: a file's name
    }

    /// After a power cut or a crash on the way nobody knows how far the Setup came: the Steinra before is put back whole and opened, and
    /// the update is tried again later. An install that was finished and written down is left as it is.
    func recover(_ plan: WinUpdate.Plan, _ hands: Hands) -> Bool {
        guard outcome() == nil else { return true }
        if isAnothers(plan) {
            hands.open()
            write(.busy)
            return true
        }
        hands.endNew()
        let whole = putBack(plan.app)
        hands.open()
        write(.busy)
        return whole
    }

    /// Written whole or not at all: the Steinra that runs reads it every two seconds.
    public func write(_ outcome: WinUpdate.Outcome) {
        try? AtomicFile.replace(URL(fileURLWithPath: outcomeFile), with: Data(outcome.rawValue.utf8), wait: Self.scannerWait)
    }

    /// The program's own files out of the way: the exe, the DLLs beside it and the agents' command. All or none: with a folder that cannot
    /// be listed nothing is moved, for "none there" let the Setup end the agents' `steinra mcp` over it (T223).
    func moveAside(_ app: String) -> [(from: String, to: String)]? {
        let place = aside + "\\" + String(UUID().uuidString.prefix(8))
        var unread = false
        guard let children = DiskFolders.children(of: app), let commands = AIModelFolders.listed(app + "\\bin", unread: &unread) else { return nil }
        let top = children.filter { child in
            let name = child.name.lowercased()
            return !child.isFolder && (name == "steinra.exe" || name.hasSuffix(".dll"))
        }.map(\.path)
        let bin = commands.filter { !$0.isFolder }.map(\.path)
        guard Self.makeFolder(place + "\\bin") else { return nil }
        var moved: [(from: String, to: String)] = []
        for file in top + bin {
            let to = place + file.dropFirst(app.count)
            guard Self.move(file, to: to) else {
                for m in moved.reversed() { _ = Self.move(m.to, to: m.from) }
                return nil
            }
            moved.append((file, to))
        }
        return moved
    }

    /// `run\` was not read or copied whole: the program's own files, moved aside a moment ago, go back where they stood. Without them nothing there
    /// starts (T223).
    private func giveBack(_ moved: [(from: String, to: String)]) {
        let place = aside + "\\" + String(UUID().uuidString.prefix(8))
        guard Self.makeFolder(place) else { return }
        for (index, file) in moved.enumerated() where DiskFolders.exists(file.to) {
            _ = Self.move(file.from, to: place + "\\\(index)")
            _ = Self.move(file.to, to: file.from)
        }
    }

    /// `run\` over whatever stands in the app's folder; a file in use there is renamed aside first.
    @discardableResult
    func putBack(_ app: String) -> Bool {
        let place = aside + "\\" + String(UUID().uuidString.prefix(8))
        guard let files = Self.files(in: run) else { return false }
        var whole = true
        for file in files {
            let rest = String(file.dropFirst(run.count)), to = app + rest
            guard Self.makeFolder(Self.parent(to)), Self.makeFolder(Self.parent(place + rest)) else { whole = false; continue }
            _ = Self.move(to, to: place + rest)
            if !Self.put(rest, from: run, to: app) { whole = false }
        }
        // On the disk before the way back is forgotten (`remember`).
        flush(files.map { app + $0.dropFirst(run.count) })
        return whole
    }

    // MARK: - Files

    /// A virus scanner holds a file just written for a moment, and a rename or a write over it fails meanwhile (LESSONS 2026-12-05): the
    /// step is tried again for this long. Without it one held file left the old Steinra half put back (2026-12-22).
    static let scannerWait: TimeInterval = 5

    static func untilLetGo(_ step: () -> Bool) -> Bool {
        let end = GetTickCount64() + UInt64(scannerWait * 1000)
        while !step() {
            let why = GetLastError()
            guard [DWORD(ERROR_SHARING_VIOLATION), DWORD(ERROR_ACCESS_DENIED), DWORD(ERROR_LOCK_VIOLATION)].contains(why), GetTickCount64() < end else { return false }
            Sleep(50)
        }
        return true
    }

    /// False at once for a file that is not there.
    static func move(_ from: String, to: String) -> Bool { untilLetGo { withWide(from) { a in withWide(to) { MoveFileW(a, $0) } } } }

    static func parent(_ path: String) -> String { path.lastIndex(of: "\\").map { String(path[..<$0]) } ?? path }

    static func makeFolder(_ path: String) -> Bool {
        (try? FileManager.default.createDirectory(atPath: path, withIntermediateDirectories: true)) != nil
    }

    static func copyTree(_ from: String, to: String) -> Bool {
        guard let files = files(in: from), !files.isEmpty else { return false }
        return files.allSatisfy { file in
            let rest = String(file.dropFirst(from.count))
            return makeFolder(parent(to + rest)) && put(rest, from: from, to: to)
        }
    }

    /// Every file below a folder, a folder's own files before those of its folders, links never followed; nil when one of them could not be
    /// listed to its end. Read as empty, a copy without `bin\` or the languages was called whole, and what is put back from it does not
    /// start (T223).
    static func files(in folder: String) -> [String]? {
        var out: [String] = [], left = [folder]
        while let next = left.popLast() {
            guard let children = DiskFolders.children(of: next) else { return nil }
            for child in children { if !child.isFolder { out.append(child.path) } else if !child.isLink { left.append(child.path) } }
        }
        return out
    }

    /// One file of the program, `rest` below both folders. The gate's DLLs are links to the ones beside Steinra.exe, as Setup makes them
    /// (Steinra.iss), and stay links: as copies each put-back left the install 57 MB larger (T223). Anything else, and a link that cannot be
    /// made, is a copy.
    static func put(_ rest: String, from: String, to: String) -> Bool {
        if rest.lowercased().hasPrefix("\\bin\\"), let slash = rest.lastIndex(of: "\\") {
            let beside = String(rest[slash...])
            if let one = fileID(from + rest), one == fileID(from + beside), withWide(to + rest, { new in withWide(to + beside) { CreateHardLinkW(new, $0, nil) } }) { return true }
        }
        return untilLetGo { withWide(from + rest) { a in withWide(to + rest) { CopyFileW(a, $0, false) } } }
    }

    static func fileID(_ path: String) -> String? {
        let sharing = DWORD(FILE_SHARE_READ | FILE_SHARE_WRITE | FILE_SHARE_DELETE)
        guard let file = withWide(path, { CreateFileW($0, 0, sharing, nil, DWORD(OPEN_EXISTING), DWORD(FILE_ATTRIBUTE_NORMAL), nil) }), file != INVALID_HANDLE_VALUE else { return nil }
        defer { CloseHandle(file) }
        return ElevatedHandoff.fileID(file)
    }

    static func isLink(_ path: String) -> Bool {
        let found = withWide(path) { GetFileAttributesW($0) }
        return found != INVALID_FILE_ATTRIBUTES && found & DWORD(FILE_ATTRIBUTE_REPARSE_POINT) != 0
    }

    /// A link is taken off, never followed, the folder itself included: one put in `old\`'s place emptied what it led to (2026-12-22,
    /// found by its test before any release).
    static func removeTree(_ path: String) {
        if !isLink(path) {
            for child in DiskFolders.children(of: path) ?? [] {
                if child.isFolder { removeTree(child.path) } else { _ = withWide(child.path) { DeleteFileW($0) } }
            }
        }
        _ = withWide(path) { RemoveDirectoryW($0) }
    }

    /// Outside the caller's job where that is allowed: the copy must outlive the Steinra it closes.
    static func launch(_ program: String, _ arguments: [String]) -> Bool {
        for flags in [DWORD(DETACHED_PROCESS | CREATE_BREAKAWAY_FROM_JOB), DWORD(DETACHED_PROCESS)] {
            if let process = create(program, arguments, flags) { CloseHandle(process); return true }
        }
        return false
    }

    /// The Setup from its start to its end; nil when it did not start, or was ended at its deadline. Setup.exe itself only waits, its child
    /// writes the files: ended alone it left that child writing over what was put back (T223).
    static func runSetup(_ setup: String, _ arguments: [String], within: DWORD) -> Int32? {
        guard let process = create(setup, arguments, 0) else { return nil }
        defer { CloseHandle(process) }
        guard WaitForSingleObject(process, within) == WAIT_OBJECT_0 else {
            InstalledApps.endTree(process, GetProcessId(process))
            return nil
        }
        var code: DWORD = 1
        return GetExitCodeProcess(process, &code) ? Int32(bitPattern: code) : nil
    }

    static func create(_ program: String, _ arguments: [String], _ flags: DWORD) -> HANDLE? {
        var info = STARTUPINFOW(), started = PROCESS_INFORMATION()
        info.cb = DWORD(MemoryLayout<STARTUPINFOW>.size)
        var line = Array(WindowsCommandLine.join([program] + arguments).utf16) + [0]
        guard withWide(program, { path in withWide(parent(program)) { CreateProcessW(path, &line, nil, nil, false, flags, nil, $0, &info, &started) } }) else { return nil }
        CloseHandle(started.hThread)
        return started.hProcess
    }
}

/// The copy's hands on this PC.
extension WinUpdateSwap {
    /// - strip: the window class of the Steinra to close and watch; only the trial (scripts/windows/update-test.ps1) gives another.
    /// - remembers: whether a power cut on the way is undone at the next sign-in.
    public func hands(_ plan: WinUpdate.Plan, key: Data = NewVersion.makersKey, strip: String = "SteinraStrip", appears: UInt64 = 90_000, minute: DWORD = 60_000, answersIn: DWORD = 5000, closes: DWORD = 600_000, remembers: Bool = true) -> Hands {
        let app = plan.app + "\\Steinra.exe", setup = setup(plan.to), signature = signature(plan.to), folder = folder, run = run  // not words: a file name
        let held = Held()
        /// The running Steinra's process, by its strip.
        func running() -> HANDLE? {
            guard let window = withWide(strip, { FindWindowW($0, nil) }) else { return nil }
            var pid: DWORD = 0
            GetWindowThreadProcessId(window, &pid)
            return OpenProcess(DWORD(SYNCHRONIZE | PROCESS_QUERY_LIMITED_INFORMATION | PROCESS_TERMINATE), false, pid)
        }
        func close(_ mark: WPARAM, within: DWORD) -> Bool {
            guard let window = withWide(strip, { FindWindowW($0, nil) }) else { return true }
            guard let process = running() else { return false }
            defer { CloseHandle(process) }
            PostMessageW(window, UINT(WM_CLOSE), mark, 0)
            return WaitForSingleObject(process, within) == WAIT_OBJECT_0
        }
        /// Ended by itself: closed by its owner (0) is no fault, anything else is.
        func closedWell(_ process: HANDLE) -> Bool {
            var code: DWORD = 1
            return GetExitCodeProcess(process, &code) && code == 0
        }
        /// Its window still takes a message. A Steinra that hangs is there, but serves no job and never takes another update, and was called
        /// installed (T223; the Mac's `UpdateTrial` asks for its looks). Four tries of five seconds: under full load an answer is late.
        func answers(_ process: HANDLE) -> Bool {
            for _ in 0..<4 {
                guard let window = withWide(strip, { FindWindowW($0, nil) }) else { return WaitForSingleObject(process, 5000) == WAIT_OBJECT_0 && closedWell(process) }
                var answer: DWORD_PTR = 0
                if SendMessageTimeoutW(window, UINT(WM_NULL), 0, 0, UINT(SMTO_NORMAL), answersIn, &answer) != 0 { return true }
            }
            return false
        }
        return Hands(
            check: {
                guard let offer = plan.offer, let signed = FileManager.default.contents(atPath: signature) else { return false }
                held.file = WinUpdateSignature.opened(offer, file: setup, signature: signed, key: key)
                return held.file != nil
            },
            // Back in a moment (Strip.swift), so a job that comes meanwhile waits instead of opening the copy being replaced. A window thread that
            // is held up still gets the message: given up after 20 s, Steinra closed a little later and nobody opened it again (T205).
            close: {
                guard let window = withWide(strip, { FindWindowW($0, nil) }) else { return true }
                guard let process = running() else { return false }
                defer { CloseHandle(process) }
                var answer: DWORD_PTR = 0
                if SendMessageTimeoutW(window, UINT(WM_CLOSE), Self.closeMark, 0, UINT(SMTO_NORMAL), 20_000, &answer) != 0, answer == DWORD_PTR(Self.staysOpen) { return false }
                return WaitForSingleObject(process, closes) == WAIT_OBJECT_0
            },
            remember: { on in
                guard remembers else { return }
                let key = #"Software\Microsoft\Windows\CurrentVersion\RunOnce"#, name = "SteinraUpdate"  // not words: registry names
                if on {
                    let line = WindowsCommandLine.join([run + "\\Steinra.exe", Self.flag, folder, Self.recoverFlag])  // not words: a file name
                    _ = withWide(line) { text in withWide(key) { k in withWide(name) { RegSetKeyValueW(HKEY_CURRENT_USER, k, $0, DWORD(REG_SZ), text, DWORD((line.utf16.count + 1) * 2)) } } }
                } else {
                    _ = withWide(key) { k in withWide(name) { RegDeleteKeyValueW(HKEY_CURRENT_USER, k, $0) } }
                }
                // Windows writes the registry down when it likes, up to a minute later: a power cut before that left nobody to undo it (T224).
                RegFlushKey(HKEY_CURRENT_USER)
            },
            setup: { Self.runSetup(setup, WinUpdate.setupArguments(log: folder + "\\setup.log"), within: 600_000) },
            stays: {
                let end = GetTickCount64() + appears
                while GetTickCount64() < end {
                    if let process = running() {
                        defer { CloseHandle(process) }
                        guard let path = Self.path(of: process), path.caseInsensitiveCompare(app) == .orderedSame else { return false }
                        return WaitForSingleObject(process, minute) == WAIT_OBJECT_0 ? closedWell(process) : answers(process)
                    }
                    Sleep(250)
                }
                return false
            },
            endNew: {
                // Only the one from this folder: another Steinra on the screen is not this update's to close.
                if let process = running() {
                    let ours = Self.path(of: process)?.caseInsensitiveCompare(app) == .orderedSame
                    CloseHandle(process)
                    if ours { _ = close(1, within: 10_000) }
                }
                // One that hangs, or that never came as far as a strip (a missing DLL's dialog).
                for p in WorkProbe.read() ?? [] where p.path.caseInsensitiveCompare(app) == .orderedSame {
                    guard let process = OpenProcess(DWORD(PROCESS_TERMINATE | SYNCHRONIZE), false, DWORD(bitPattern: p.pid)) else { continue }
                    TerminateProcess(process, 1)
                    WaitForSingleObject(process, 5000)
                    CloseHandle(process)
                }
            },
            open: { _ = Self.launch(app, ["--background"]) })
    }

    private final class Held { var file: HANDLE?; deinit { if let file { CloseHandle(file) } } }

    static func path(of process: HANDLE) -> String? {
        var buffer = [WCHAR](repeating: 0, count: 32_768), length = DWORD(buffer.count)
        guard QueryFullProcessImageNameW(process, 0, &buffer, &length) else { return nil }
        return String(decoding: buffer.prefix(Int(length)), as: UTF16.self)
    }

    /// `Steinra.exe --finish-update <folder> [--recover]`: the copy's whole run. - recover: Windows starts it at the sign-in after a power
    /// cut or a crash on the way (`remember`): the Steinra before is put back and opened, and the update is tried again later.
    public static func finishUpdate(folder: String, recover: Bool) -> Int32 {
        let swap = WinUpdateSwap(folder: folder)
        guard let plan = swap.plan() else { return 2 }
        let hands = swap.hands(plan)
        if recover { return swap.recover(plan, hands) ? 0 : 1 }
        let outcome = swap.finish(plan, hands)
        swap.write(outcome)
        return outcome == .installed ? 0 : 1
    }
}
