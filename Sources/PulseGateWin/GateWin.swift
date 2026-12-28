// Windows' half of `steinra` (T51 part 4; owner 2026-11-28: all four parts of the Mac's My jobs, the gate last): the
// Mac's posix_spawn, signals and `open -g` done with Windows' own calls. The protocol, the wait and the texts are
// PulseGateKit's, shared with the Mac. Output is for agents and terminals, in English (NoStrayWordsTests).
import Foundation
import PulseCore
import PulseGateKit
import PulseWinProbes
import WinSDK

/// Ctrl+C (2), Ctrl+Break (3, read as SIGQUIT's 3) or the console closing (1, as SIGHUP), set on the console's handler
/// thread; 0 while none came. Read by the wait loop, which polls every 0.5 s.
nonisolated(unsafe) var consoleStop: Int32 = 0

enum WinSteinra {
    static func say(_ line: String) { GateOutput.error("steinra: " + line) }

    static func fresh(_ files: GateFiles) -> Bool { files.state()?.isFresh(now: Date()) == true }

    /// The copy install.ps1 put in place, never a build folder's: a test runs with its own LOCALAPPDATA, where none is
    /// installed, so a test can never open the owner's Steinra (LESSONS 2026-11-18: process tests in a throwaway home).
    static var installedApp: String? {
        guard let base = environmentValue("LOCALAPPDATA") else { return nil }
        let path = base + "\\Programs\\" + ThisApp.name + "\\" + ThisApp.name + ".exe"
        return FileManager.default.fileExists(atPath: path) ? path : nil
    }

    /// Opens Steinra (the strip only, as at sign-in) when its state is stale, and waits up to 30 s for its first look.
    /// - stopped: asked between two looks: a stop ends the wait. Ctrl+C and cancel_job were heard only after the 30 s (the Mac's T302).
    static func ensureRunning(_ files: GateFiles, stopped: () -> Bool = { false }) -> Bool {
        if fresh(files) { return true }
        guard let app = installedApp, WinSpawn.open(app) else { return false }
        for _ in 0..<60 {
            if fresh(files) { return true }
            if stopped() { return false }
            Sleep(500)
        }
        return false
    }

    /// The wait between two tries to open Steinra (6 and 10 s) ends with a stop, as a signal ends the Mac's. Up to 5 s is the client's own pace: it asks by itself then.
    static func sleep(_ seconds: TimeInterval, stopped: () -> Bool) {
        guard seconds > 5 else { return Sleep(DWORD(seconds * 1000)) }
        for _ in 0..<Int(seconds * 2) {
            if stopped() { return }
            Sleep(500)
        }
    }

    /// This executable's own full path, which run_job and `--at` start again.
    static var me: String? {
        var buffer = [WCHAR](repeating: 0, count: 32_768)
        let n = GetModuleFileNameW(nil, &buffer, DWORD(buffer.count))
        return n > 0 ? String(decoding: buffer.prefix(Int(n)), as: UTF16.self) : nil
    }

    /// Git Bash's bash, the shell Claude Code runs on Windows (its CLAUDE_CODE_GIT_BASH_PATH, else Git's own place):
    /// agents write their command lines for it. nil when Git is not installed.
    static var bash: String? {
        let candidates = [environmentValue("CLAUDE_CODE_GIT_BASH_PATH"),
                          environmentValue("ProgramFiles").map { $0 + "\\Git\\bin\\bash.exe" }]
        return candidates.compactMap { $0 }.first { FileManager.default.fileExists(atPath: $0) }
    }

    static func isFolder(_ path: String) -> Bool {
        guard let native = WindowsCommandLine.nativeFolder(path) else { return false }
        var isDir: ObjCBool = false
        return FileManager.default.fileExists(atPath: native, isDirectory: &isDir) && isDir.boolValue
    }

    static func errorText(_ code: DWORD) -> String {
        var buffer = [WCHAR](repeating: 0, count: 512)
        let n = FormatMessageW(DWORD(FORMAT_MESSAGE_FROM_SYSTEM | FORMAT_MESSAGE_IGNORE_INSERTS), nil, code, 0, &buffer,
                               DWORD(buffer.count), nil)
        let text = String(decoding: buffer.prefix(Int(n)), as: UTF16.self).trimmingCharacters(in: .whitespacesAndNewlines)
        return text.isEmpty ? "Windows error \(code)" : text
    }
}

/// Starting processes the three ways `steinra` needs.
enum WinSpawn {
    /// The job's own process, made suspended so it is in its job object before its first instruction: a stop then ends
    /// everything it started (Windows has no process group to signal). It shares this console and these std handles, as
    /// the Mac's posix_spawnp child does. The job object is never kill-on-close: a client that dies leaves its job
    /// running, as on the Mac.
    struct Child {
        var process: HANDLE
        var job: HANDLE?
        var pid: Int32
    }

    /// `argv` as Windows must start it (`WindowsCommandLine.launchLine`): the program the agent's shell would run for
    /// this name (PATH first, not Windows' System32-first pick), a `#!` script through Git Bash. A relative script is
    /// read in `folder` (a detached job's own folder; nil = this process's).
    static func launchable(_ argv: [String], folder: String? = nil) -> [String] {
        guard let first = argv.first else { return argv }
        let path = environmentValue("PATH") ?? ""
        let pathext = environmentValue("PATHEXT") ?? ".COM;.EXE;.BAT;.CMD"
        let exists = { (file: String) in FileManager.default.fileExists(atPath: file) }
        let isScript = { (file: String) -> Bool in
            guard let handle = FileHandle(forReadingAtPath: file) else { return false }
            defer { try? handle.close() }
            return handle.readData(ofLength: 2) == Data([0x23, 0x21])
        }
        let program = WindowsCommandLine.resolve(first, path: path, pathext: pathext, isScript: isScript, exists: exists) ?? first
        let bash = WindowsCommandLine.resolve("bash", path: path, pathext: pathext, exists: exists)
        return WindowsCommandLine.launchLine(argv, program: program, bash: bash) { file in
            let full = WindowsCommandLine.nativeFolder(file) != nil ? file : folder.map { $0 + "\\" + file } ?? file
            guard let handle = FileHandle(forReadingAtPath: full) else { return nil }
            defer { try? handle.close() }
            return [UInt8](handle.readData(ofLength: 2))
        }
    }

    /// Why `argv` can never start, known before it is asked: a batch file's argument cmd would run, or a program that is nowhere. Found
    /// only at the grant, a job had waited two hours for it, or a timed one ended at 03:00 (T205).
    static func refusal(_ argv: [String]) -> GateExit? {
        let argv = launchable(argv)
        if let refused = batchRefusal(argv) { return refused }
        guard let program = argv.first, withWide(program, { p in withWide(".exe") { SearchPathW(nil, p, $0, 0, nil, nil) } }) == 0 else { return nil }
        WinSteinra.say("could not start \(program): \(WinSteinra.errorText(DWORD(ERROR_FILE_NOT_FOUND)))")
        return GateExit(127)
    }

    private static func batchRefusal(_ argv: [String]) -> GateExit? {
        guard let bad = WindowsCommandLine.batchRefusal(argv) else { return nil }
        WinSteinra.say("refused: \(argv[0]) is a batch file, and cmd.exe would run part of the argument \(bad) as a command")
        return GateExit(2)
    }

    /// The one string Windows hands the program, by the rules that program reads it with.
    static func line(for argv: [String]) -> String {
        let msys = argv.first.map { WindowsCommandLine.isMSYS($0) { FileManager.default.fileExists(atPath: $0) } } ?? false
        return msys ? WindowsCommandLine.joinMSYS(argv) : WindowsCommandLine.join(argv)
    }

    static func child(_ argv: [String]) -> Result<Child, GateExit> {
        var info = STARTUPINFOW()
        info.cb = DWORD(MemoryLayout<STARTUPINFOW>.size)
        var started = PROCESS_INFORMATION()
        let argv = launchable(argv)
        if let refused = batchRefusal(argv) { return .failure(refused) }
        var line = Array(Self.line(for: argv).utf16) + [0]
        guard CreateProcessW(nil, &line, nil, nil, true, DWORD(CREATE_SUSPENDED), nil, nil, &info, &started) else {
            let code = GetLastError()
            WinSteinra.say("could not start \(argv[0]): \(WinSteinra.errorText(code))")
            return .failure(GateExit(127))
        }
        // Named after the job's process, so Steinra can list every process in the job, a Blender whose Git Bash parent
        // ended included (`GateJobObject`, T123). A name already taken is an older job still open whose first process
        // ended and left its pid to this one: joining it would mix two jobs, so this one runs in an unnamed object.
        var job = withWide(GateJobObject.name(pid: Int32(bitPattern: started.dwProcessId))) { CreateJobObjectW(nil, $0) }
        if job != nil, GetLastError() == DWORD(ERROR_ALREADY_EXISTS) {
            CloseHandle(job)
            job = CreateJobObjectW(nil, nil)
        }
        // A job that cannot join one (refused by an outer job) still runs; a stop then ends its first process only.
        if let job, !AssignProcessToJobObject(job, started.hProcess) { CloseHandle(job); return .success(resume(started, job: nil)) }
        return .success(resume(started, job: job))
    }

    private static func resume(_ started: PROCESS_INFORMATION, job: HANDLE?) -> Child {
        ResumeThread(started.hThread)
        CloseHandle(started.hThread)
        return Child(process: started.hProcess!, job: job, pid: Int32(bitPattern: started.dwProcessId))
    }

    /// Starts `argv` with no window, its output in `log`, outside the caller's job when Windows allows, and returns at
    /// once - MCP's run_job and a timed `steinra run --at`, which must outlive the tool call that started them. Only
    /// the log and NUL are handed down: an inherited pipe of the caller's (the MCP server's stdout) would keep its reader
    /// waiting for an end that never comes.
    /// - checksLoad: Steinra is being replaced, and its command may stand there without its DLLs: one that ends at once for that is no start.
    static func detached(_ argv: [String], folder: String, log: URL, checksLoad: Bool = false) -> Result<Void, GateDetachError> {
        var inherit = SECURITY_ATTRIBUTES(nLength: DWORD(MemoryLayout<SECURITY_ATTRIBUTES>.size), lpSecurityDescriptor: nil,
                                          bInheritHandle: true)
        let out = withWide(log.path) {
            CreateFileW($0, DWORD(GENERIC_WRITE), DWORD(FILE_SHARE_READ | FILE_SHARE_DELETE), &inherit, DWORD(CREATE_ALWAYS),
                        DWORD(FILE_ATTRIBUTE_NORMAL), nil)
        }
        guard let out, out != INVALID_HANDLE_VALUE else {
            return .failure(GateDetachError(text: "could not write the log: \(WinSteinra.errorText(GetLastError()))"))
        }
        defer { CloseHandle(out) }
        let input = withWide("NUL") {
            CreateFileW($0, DWORD(GENERIC_READ), DWORD(FILE_SHARE_READ | FILE_SHARE_WRITE), &inherit, DWORD(OPEN_EXISTING), 0, nil)
        }
        guard let input, input != INVALID_HANDLE_VALUE else {
            return .failure(GateDetachError(text: "could not open NUL: \(WinSteinra.errorText(GetLastError()))"))
        }
        defer { CloseHandle(input) }
        var info = STARTUPINFOEXW()
        info.StartupInfo.cb = DWORD(MemoryLayout<STARTUPINFOEXW>.size)
        info.StartupInfo.dwFlags = DWORD(STARTF_USESTDHANDLES)
        info.StartupInfo.hStdInput = input
        info.StartupInfo.hStdOutput = out
        info.StartupInfo.hStdError = out
        // A hidden console of its own, so the jobs it starts share it instead of each opening a console window.
        let base = DWORD(EXTENDED_STARTUPINFO_PRESENT | CREATE_NO_WINDOW | CREATE_NEW_PROCESS_GROUP)
        let argv = launchable(argv, folder: folder)
        if let bad = WindowsCommandLine.batchRefusal(argv) {
            return .failure(GateDetachError(text: "refused: \(argv[0]) is a batch file, and cmd.exe would run part of the argument \(bad) as a command"))
        }
        // Only the log and NUL go along (`InheritOnly`, the one handle list Steinra's starts share).
        let code = InheritOnly.withList([input, out]) { attributes -> DWORD in
            info.lpAttributeList = attributes
            var code = DWORD(ERROR_ACCESS_DENIED)
            for flags in [base | DWORD(CREATE_BREAKAWAY_FROM_JOB), base] {
                if flags == base { note(startedInside + "\n", to: out) }
                var line = Array(Self.line(for: argv).utf16) + [0]
                var started = PROCESS_INFORMATION()
                let ok = withWide(folder) { dir in
                    withUnsafeMutablePointer(to: &info.StartupInfo) { si in
                        CreateProcessW(nil, &line, nil, nil, true, flags, nil, dir, si, &started)
                    }
                }
                if ok {
                    defer {
                        CloseHandle(started.hThread)
                        CloseHandle(started.hProcess)
                    }
                    var ended: DWORD = 0
                    if checksLoad, WaitForSingleObject(started.hProcess, 2000) == WAIT_OBJECT_0, GetExitCodeProcess(started.hProcess, &ended), ended == 0xC000_0135 {
                        return DWORD(ERROR_MOD_NOT_FOUND)
                    }
                    return 0
                }
                code = GetLastError()
                // The caller's job does not allow breaking away: start inside it (it then ends with that job).
                if code != DWORD(ERROR_ACCESS_DENIED) { break }
            }
            return code
        } ?? GetLastError()
        return code == 0 ? .success(()) : .failure(GateDetachError(text: "could not start: \(WinSteinra.errorText(code))"))
    }

    /// Why a detached run may end with its agent's command: in its log, and in the answer of `steinra run --at`, which said "set" and no more
    /// (T205). Printed whole, never cut out of the log: `print` made of a cut line a list of single characters (T231).
    static let startedInside = "steinra: started inside the calling command's job, which does not let it out: if that command is killed, this job is too"

    private static func note(_ line: String, to log: HANDLE) {
        var written: DWORD = 0
        let bytes = Array(line.utf8)
        WriteFile(log, bytes, DWORD(bytes.count), &written, nil)
    }

    /// Opens Steinra itself out of the caller's job (an agent's job would end it with the agent's command), with no
    /// handles of ours: breaking away when the job allows it, else through Task Scheduler (`OutsideJob`; a Claude Code
    /// command's job does not allow it, laptop 2026-12-05), and only when both fail inside the job, as before.
    /// `--background`: when several waiting jobs open it at once (T90), the copies that find one already starting exit
    /// without bringing its main window up.
    static func open(_ app: String) -> Bool {
        for flags in [DWORD(DETACHED_PROCESS | CREATE_BREAKAWAY_FROM_JOB), DWORD(DETACHED_PROCESS)] {
            if flags & DWORD(CREATE_BREAKAWAY_FROM_JOB) == 0, OutsideJob.start(program: app, arguments: "--background") == nil {
                return true
            }
            var info = STARTUPINFOW()
            info.cb = DWORD(MemoryLayout<STARTUPINFOW>.size)
            var started = PROCESS_INFORMATION()
            var line = Array(WindowsCommandLine.join([app, "--background"]).utf16) + [0]
            let ok = withWide(app) { CreateProcessW($0, &line, nil, nil, false, flags, nil, nil, &info, &started) }
            if ok {
                CloseHandle(started.hThread)
                CloseHandle(started.hProcess)
                return true
            }
            if GetLastError() != DWORD(ERROR_ACCESS_DENIED) { return false }
        }
        return false
    }
}

/// `steinra run` on Windows: ask, wait for the grant, run the command here, report how it ended.
struct WinGateRun {
    let files: GateFiles
    let options: RunOptions

    /// The exit code a stop request gives, as SIGTERM's on the Mac (128 + 15).
    static let stopCode: Int32 = 143
    /// The half seconds a program that has given its exit code gets to go: giving back 8 GB takes seconds.
    static let patience = 60

    func run() -> Int32 {
        // Before `end`, which would write a done record over the other job's.
        if GateClient.idTaken(options, files: files) {
            WinSteinra.say("refused: the id \(options.id ?? "") is another job's")
            return 2
        }
        let id = options.id ?? GateFiles.newID()
        /// Every way out once the id is known writes the done record first (T39), as on the Mac.
        func end(_ code: Int32, _ waitEnd: GateWaitEnd? = nil, stopped: Bool? = nil, byOwner: Bool? = nil, most: UInt64? = nil) -> Int32 {
            files.end(.init(id: id, exitCode: code, endedAt: Date(), waitEnd: waitEnd, stopped: stopped, byOwner: byOwner, mostMemory: most))
            return code
        }
        let startAfter: Date?
        switch GateClient.check(options, physical: ProcessInfo.processInfo.physicalMemory, now: Date(), say: WinSteinra.say) {
        case .success(let d): startAfter = d
        case .failure(let refused): return end(refused.code)
        }
        if let refused = WinSpawn.refusal(options.command) { return end(refused.code) }
        guard GateClient.reachable(files, now: Date(), isAlive: WorkProbe.alive, ensureRunning: { WinSteinra.ensureRunning($0) }) else {
            WinSteinra.say("Steinra is not running and could not be opened — open it, then run this again")
            return end(75, .steinraGone)
        }
        let folder = FileManager.default.currentDirectoryPath
        // A timed run from a shell goes on by itself and this one returns (DECISIONS 2026-11-20 T44).
        if let startAfter, options.id == nil { return detach(id: id, at: startAfter, folder: folder) }
        var request = GateRequest(
            id: id, name: options.jobName, folder: folder, command: options.command,
            needRAM: options.ramGB.map { UInt64($0 * Double(1 << 30)) }, gpu: options.gpu,
            client: WorkProbe.key(Int32(bitPattern: GetCurrentProcessId())), askedAt: Date(), via: options.via,
            startAfter: startAfter, inside: GateClient.askedIn())
        do { try files.ask(request) } catch {
            WinSteinra.say("could not write the request: \(error.localizedDescription)")
            return end(75)
        }
        // Ctrl+C reaches the job too (one console), as SIGINT does on the Mac; this process only notes it.
        SetConsoleCtrlHandler({ type in
            consoleStop = type == DWORD(CTRL_C_EVENT) ? 2 : type == DWORD(CTRL_BREAK_EVENT) ? 3 : 1
            // The console is closing: Windows ends this process as soon as this returns, or after 5 s. The main thread ends the job and
            // writes its record meanwhile; returned at once, a job with a window of its own ran on, on no list (T205).
            if consoleStop == 1 { Sleep(4500) }
            return true
        }, true)
        // A stop is Ctrl+C, MCP's cancel_job (its stop request) or the owner's Cancel in My jobs (the state names the
        // job cancelled); the last two read as SIGTERM's 15, as on the Mac.
        let stopped: () -> Int32? = {
            if consoleStop != 0 { return consoleStop }
            return files.stopAsked(id) || files.state()?.wasCancelled(id) == true ? 15 : nil
        }
        let host = GateClientHost(ensureRunning: { WinSteinra.ensureRunning($0, stopped: { stopped() != nil }) }, stopped: stopped,
                                  sleep: { WinSteinra.sleep($0, stopped: { stopped() != nil }) }, say: WinSteinra.say, isAlive: WorkProbe.alive)
        if let waitEnd = GateClient.waitForGrant(id, startAfter: startAfter, files: files, host: host) {
            return end(stopped().map { 128 + $0 } ?? 75, waitEnd)
        }
        // A stop that came with the grant starts nothing (T39).
        if let s = stopped() {
            let waitEnd = GateWaitEnd.afterSignal(id: id, state: files.state())
            WinSteinra.say(waitEnd.note)
            return end(128 + s, waitEnd)
        }
        // The job's own steps that ask for themselves say whose they are (T269): none waits for its own suite.
        _ = withWide(Gate.insideVariable) { name in withWide(id) { SetEnvironmentVariableW(name, $0) } }
        let child: WinSpawn.Child
        switch WinSpawn.child(options.command) {
        case .success(let c): child = c
        case .failure(let refused): return end(refused.code)
        }
        request.child = WorkProbe.key(child.pid)
        // Unsaid, Steinra never learnt the job's process: no pause, no memory of its own in My jobs (T202, G4-11). The job
        // itself runs on.
        do { try files.ask(request) } catch { WinSteinra.say("could not tell Steinra the job's process: \(error.localizedDescription)") }
        let ended = wait(child, id: id, asked: request.needRAM)
        // Asked before `end`: with the request gone the next look takes the grant away. A stop its agent asked for itself is no news to it.
        let byOwner = !ended.wasStopped && files.wasStoppedByOwner(id, now: Date())
        let code = end(ended.code, stopped: ended.wasStopped || byOwner ? true : nil, byOwner: byOwner ? true : nil, most: ended.most)
        if byOwner { WinSteinra.say(GateText.stoppedByOwner) }
        // One that was stopped had not come to its most yet.
        if !ended.wasStopped, !byOwner, let most = ended.most,
           let note = GateText.askNote(most: most, asked: request.needRAM, exit: code, physical: ProcessInfo.processInfo.physicalMemory) { WinSteinra.say(note) }
        return code
    }

    /// The job's exit code. A stop request (MCP's cancel_job) ends its whole tree; Ctrl+C was the job's own to answer.
    /// - wasStopped: either came while it ran: how long it did is no whole run's time, whatever it answered with (`GateFiles.Done.stopped`).
    /// - most: the most memory its whole tree was seen to hold (`WorkProbe.inMemory`), in the unit of `--ram`, which is held against free memory. The job object's own peak is what
    ///   Windows had promised: by it an agent whose job took 3 of its 4 GB was told to ask for 8, and this PC has 10 free in no minute of a week (T276). nil for one that ended before
    ///   the first look, and for one in no job object, of which only the first process is known.
    private func wait(_ child: WinSpawn.Child, id: String, asked: UInt64?) -> (code: Int32, wasStopped: Bool, most: UInt64?) {
        defer {
            CloseHandle(child.process)
            if let job = child.job { CloseHandle(job) }
        }
        var stopping = false, woken = false, stood = false, turns = 0, hangs = 0, code: DWORD = 0, most: UInt64?
        func count() { if let now = child.job.flatMap(WorkProbe.inMemory(job:)) { most = max(most ?? 0, now) } }
        while WaitForSingleObject(child.process, 500) == DWORD(WAIT_TIMEOUT) {
            turns += 1
            // Its program has given its exit code and does not go: the job is over. An Unreal span on in its own exit for four hours, and one whose `steinra run` lives keeps the
            // gate's place for as long (T341).
            if GetExitCodeProcess(child.process, &code), code != DWORD(STILL_ACTIVE) { hangs += 1 }
            if hangs >= Self.patience {
                WinSteinra.say(GateText.hangs(pid: child.pid, exit: Int32(bitPattern: code)))
                break
            }
            // Each turn of its first four seconds, for a short job; then every other second: a look costs 2 ms.
            if turns <= 8 || turns % 4 == 0 { count() }
            // Steinra looks every 3.5 s: every fourth turn is soon enough.
            if turns % 4 == 0, !stopping, let state = files.state(), state.isFresh(now: Date()), let job = state.running.first(where: { $0.id == id }), job.paused != stood {
                stood = job.paused
                WinSteinra.say(GateText.stands(stood, in: state, most: most, asked: asked))
            }
            // The console's stop reached the job too; one the conductor or the owner paused answers it only once
            // running again (the Mac's T93: steinra run sends SIGCONT with the signal).
            if !woken, consoleStop != 0 {
                woken = true
                WorkProbe.wake(job: child.job, pid: child.pid)
                OneSteinra.askToWake(child.pid)
            }
            if !stopping, consoleStop == 1 || files.stopAsked(id) {
                stopping = true
                count()
                if consoleStop != 1 { WinSteinra.say("asked to stop — ending the job") }
                if let job = child.job { TerminateJobObject(job, UINT(Self.stopCode)) } else { TerminateProcess(child.process, UINT(Self.stopCode)) }
            }
        }
        // Asked again here: a job that ends at Ctrl+C is gone before the next turn of the loop.
        let wasStopped = stopping || consoleStop != 0
        guard GetExitCodeProcess(child.process, &code) else { return (1, wasStopped, most) }
        return (Int32(bitPattern: code), wasStopped, most)
    }

    /// Starts this same run detached, timed, with the id and the absolute time; prints where to follow it.
    private func detach(id: String, at: Date, folder: String) -> Int32 {
        guard let me = WinSteinra.me else {
            WinSteinra.say("cannot find the steinra command itself")
            return 75
        }
        switch WinGateDetach.start([me] + options.detachedArguments(id: id, at: at), id: id, folder: folder, files: files) {
        case .failure(let e):
            WinSteinra.say(e.text)
            return 75
        case .success(let log):
            print("set — starts at \(GateClock.local(at)) or later, when the GPU and RAM allow")
            print("id: \(id)")
            print("log: \(log.path)")
            if let said = try? String(contentsOf: log, encoding: .utf8), said.hasPrefix(WinSpawn.startedInside) { print(WinSpawn.startedInside) }
            print("follow it with `steinra status`; the owner can cancel it in Steinra's My jobs")
            return 0
        }
    }
}

enum WinGateDetach {
    static func start(_ argv: [String], id: String, folder: String, files: GateFiles) -> Result<URL, GateDetachError> {
        let log = files.logsDir.appendingPathComponent(id + ".log")
        do { try FileManager.default.createDirectory(at: files.logsDir, withIntermediateDirectories: true) } catch {
            return .failure(GateDetachError(text: "could not make the log folder: \(error.localizedDescription)"))
        }
        return WinSpawn.detached(argv, folder: WindowsCommandLine.nativeFolder(folder) ?? folder, log: log,
                                 checksLoad: files.state()?.closedBy == .backSoon).map { log }
    }
}

/// Windows' half of the MCP server.
func windowsMCPHost(_ files: GateFiles) -> GateMCPHost {
    GateMCPHost(
        ensureRunning: { WinSteinra.ensureRunning($0) }, me: WinSteinra.me,
        // Without Git Bash the command line goes to the first bash on PATH (WSL's System32 launcher when WSL is
        // installed), else run_job's start fails in its log with Windows' own "cannot find" - Claude Code itself needs
        // Git Bash on Windows, so this does not happen there; the tool's description says Git is needed.
        shell: { [WinSteinra.bash ?? "bash.exe", "-lc", $0] },
        isFolder: WinSteinra.isFolder,
        detach: { argv, id, folder, files in WinGateDetach.start(argv, id: id, folder: folder, files: files) },
        stop: { request in WorkProbe.alive(request.client) && (try? files.askToStop(request.id)) != nil },
        alive: WorkProbe.alive,
        stopEarly: { (try? files.askToStop($0)) != nil },
        end: { key in
            guard let left = WorkProbe.endTree(key) else { return !WorkProbe.alive(key) }  // it may have ended by itself just now
            // The request goes on naming one that runs: by a dead one Steinra's next look took the job for over, and gave its place away.
            if let first = left.first, first.pid != key.pid, var request = files.requests().first(where: { $0.child == key }) {
                request.child = JobKey(pid: first.pid, started: first.started)
                do { try files.ask(request) } catch { WinSteinra.say("could not tell Steinra the job's process: \(error.localizedDescription)") }
            }
            return left.isEmpty
        },
        physical: ProcessInfo.processInfo.physicalMemory)
}

