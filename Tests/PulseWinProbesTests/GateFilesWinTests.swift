import Foundation
import PulseCore
import Testing
import WinSDK
@testable import PulseGateKit
@testable import PulseWinProbes

/// T101: Steinra's state file read while Windows refuses it for a moment, as when Steinra replaces it.
@Suite struct GateFilesWinTests {
    /// A virus scanner may hold a file just written, and one try then left the folder in Temp: one or two a day of 12,724 (T216).
    static func remove(_ root: URL) {
        // Up to 10 s: 2 were too few beside a build and a render (T222, two tests red over nothing but this).
        for _ in 0..<200 {
            if (try? FileManager.default.removeItem(at: root)) != nil || !FileManager.default.fileExists(atPath: root.path) { return }
            Sleep(50)
        }
        Issue.record("the test's folder stayed: \(root.path)")
    }

    /// A state held with no sharing for 50 ms reads once it is let go, instead of reading as no Steinra.
    @Test func aStateHeldForAMomentIsReadOnceItIsLetGo() throws {
        let root = URL(fileURLWithPath: NSTemporaryDirectory()).appendingPathComponent("steinra-gate-" + UUID().uuidString)
        defer { Self.remove(root) }
        let files = GateFiles(root: root)
        try files.publish(GateState(time: Date(), availableRAM: 1, pressure: .normal, gpuBusy: nil, waiting: [], running: []))
        let path = root.appendingPathComponent("state.json").path.replacingOccurrences(of: "/", with: "\\")
        let held = path.withCString(encodedAs: UTF16.self) {
            CreateFileW($0, GENERIC_READ, 0, nil, DWORD(OPEN_EXISTING), DWORD(FILE_ATTRIBUTE_NORMAL), nil)
        }
        let handle = try #require(held == INVALID_HANDLE_VALUE ? nil : held, "the state file opened with no sharing")
        let seenWhileHeld = FileManager.default.fileExists(atPath: path)
        // The handle crosses to the thread as a number: HANDLE is a raw pointer, which a @Sendable closure cannot take.
        let bits = UInt(bitPattern: handle)
        let letGo = Thread { Sleep(50); CloseHandle(HANDLE(bitPattern: bits)) }
        letGo.start()
        let started = Date()
        // The hold is short, the thread that ends it may run late on a hot laptop.
        let state = files.state(wait: 10)
        #expect(state != nil, "read again after the hold, not taken for a Steinra that never wrote (exists while held: \(seenWhileHeld), \(Int(Date().timeIntervalSince(started) * 1000)) ms)")
    }

    /// Runs `write` while the file is held with no sharing for 50 ms, and gives its answer. With every core taken the 50 ms became more than the
    /// 250 ms a write tries for (2026-12-22, and again 2026-12-23): such a try proves nothing, and the next one is judged.
    static func whileHeld(_ path: String, _ write: () -> Bool) throws -> Bool {
        for _ in 0..<20 {
            let held = path.withCString(encodedAs: UTF16.self) {
                CreateFileW($0, GENERIC_READ, 0, nil, DWORD(OPEN_EXISTING), DWORD(FILE_ATTRIBUTE_NORMAL), nil)
            }
            let handle = try #require(held == INVALID_HANDLE_VALUE ? nil : held, "the file opened with no sharing")
            let bits = UInt(bitPattern: handle), began = Date(), done = DispatchSemaphore(value: 0)
            nonisolated(unsafe) var heldFor = 0.0
            Thread {
                Sleep(50)
                CloseHandle(HANDLE(bitPattern: bits))
                heldFor = Date().timeIntervalSince(began)
                done.signal()
            }.start()
            let wrote = write()
            done.wait()
            if heldFor < 0.15 { return wrote }
        }
        Issue.record("the file was never let go in time")
        return false
    }

    /// A state held with no sharing for 50 ms is replaced once it is let go, not lost: Steinra's look and the owner's
    /// Cancel publish it while a reader or a virus scanner may hold it (one full suite run, 2026-12-05).
    @Test func aStateHeldForAMomentIsWrittenOnceItIsLetGo() throws {
        let root = URL(fileURLWithPath: NSTemporaryDirectory()).appendingPathComponent("steinra-gate-" + UUID().uuidString)
        defer { Self.remove(root) }
        let files = GateFiles(root: root)
        try files.publish(GateState(time: Date(), availableRAM: 1, pressure: .normal, gpuBusy: nil, waiting: [], running: []))
        let path = root.appendingPathComponent("state.json").path.replacingOccurrences(of: "/", with: "\\")
        let wrote = try Self.whileHeld(path) {
            (try? files.publish(GateState(time: Date(), availableRAM: 2, pressure: .normal, gpuBusy: nil, waiting: [], running: []))) != nil
        }
        #expect(wrote && files.state()?.availableRAM == 2)
    }

    /// T113: a client's request held with no sharing for 50 ms (Steinra reading it, a virus scanner on it) is replaced
    /// once it is let go: the client rewrites it with its job's pid, which My jobs pauses and stops by, and that rewrite
    /// was the one gate write with no second try (the state's alone had one).
    @Test func aRequestHeldForAMomentIsRewrittenOnceItIsLetGo() throws {
        let root = URL(fileURLWithPath: NSTemporaryDirectory()).appendingPathComponent("steinra-gate-" + UUID().uuidString)
        defer { Self.remove(root) }
        let files = GateFiles(root: root)
        var request = GateRequest(id: "aa", name: "job", folder: "C:\\work", command: ["a"], needRAM: nil, gpu: false,
                                  client: JobKey(pid: 7, started: Date()), askedAt: Date(), via: "cli")
        try files.ask(request)
        let path = root.appendingPathComponent("requests").appendingPathComponent("aa.json").path
            .replacingOccurrences(of: "/", with: "\\")
        request.child = JobKey(pid: 8, started: Date())
        #expect(try Self.whileHeld(path) { (try? files.ask(request)) != nil } && files.request("aa")?.child?.pid == 8)
    }

    /// T202 (G4-7): a look that cannot read a running job's request (held for longer than its tries) keeps the job's
    /// grant: read once, the request was missing, the grant went, and the next look showed the running job as waiting,
    /// where the owner's Cancel ends its whole tree.
    @Test func aRequestHeldAtALookKeepsItsGrant() throws {
        let root = URL(fileURLWithPath: NSTemporaryDirectory()).appendingPathComponent("steinra-gate-" + UUID().uuidString)
        defer { Self.remove(root) }
        let files = GateFiles(root: root)
        let request = GateRequest(id: "aa", name: "job", folder: "C:\\work", command: ["a"], needRAM: nil, gpu: false,
                                  client: JobKey(pid: 7, started: Date()), askedAt: Date(), via: "cli")
        try files.ask(request)
        try files.write(grant: GateGrant(id: "aa", grantedAt: Date()))
        let path = root.appendingPathComponent("requests").appendingPathComponent("aa.json").path
            .replacingOccurrences(of: "/", with: "\\")
        let held = path.withCString(encodedAs: UTF16.self) {
            CreateFileW($0, GENERIC_READ, 0, nil, DWORD(OPEN_EXISTING), DWORD(FILE_ATTRIBUTE_NORMAL), nil)
        }
        let handle = try #require(held == INVALID_HANDLE_VALUE ? nil : held, "the request file opened with no sharing")
        let reading = GateReading(availableRAM: 24 << 30, pressure: .normal, gpuBusy: 4)
        #expect(files.listedRequests() == ["aa"], "the folder lists the held request")
        #expect(files.requests().isEmpty, "the held request reads as nothing at this look")
        _ = GateDesk.look(files: files, reading: reading, now: Date(), paused: []) { _ in true }
        CloseHandle(handle)
        #expect(files.grants()["aa"] != nil, "the held request's grant was taken away")
    }

    /// T205: its twin: the grant held at a look. The job runs; read as waiting, it could be granted a second time.
    @Test func aGrantHeldAtALookKeepsItsJobRunning() throws {
        let root = URL(fileURLWithPath: NSTemporaryDirectory()).appendingPathComponent("steinra-gate-" + UUID().uuidString)
        defer { Self.remove(root) }
        let files = GateFiles(root: root)
        try files.ask(GateRequest(id: "aa", name: "job", folder: "C:\\work", command: ["a"], needRAM: nil, gpu: true,
                                  client: JobKey(pid: 7, started: Date()), askedAt: Date(), via: "cli"))
        try files.write(grant: GateGrant(id: "aa", grantedAt: Date()))
        let path = root.appendingPathComponent("grants").appendingPathComponent("aa.json").path.replacingOccurrences(of: "/", with: "\\")
        let held = path.withCString(encodedAs: UTF16.self) {
            CreateFileW($0, GENERIC_READ, 0, nil, DWORD(OPEN_EXISTING), DWORD(FILE_ATTRIBUTE_NORMAL), nil)
        }
        let handle = try #require(held == INVALID_HANDLE_VALUE ? nil : held, "the grant opened with no sharing")
        defer { CloseHandle(handle) }
        let look = GateDesk.look(files: files, reading: GateReading(availableRAM: 24 << 30, pressure: .normal, gpuBusy: 4), now: Date(), paused: []) { _ in true }
        #expect(look.granted.isEmpty && look.state.running.map(\.id) == ["aa"] && look.state.waiting.isEmpty)
    }

    /// T258: his Stop goes into the grant of the running job. One that could not be read has no date to write back: written without it, the job had run since the year 1.
    @Test func aGrantNobodyCouldReadIsNotWrittenAgain() throws {
        let root = URL(fileURLWithPath: NSTemporaryDirectory()).appendingPathComponent("steinra-gate-" + UUID().uuidString)
        defer { Self.remove(root) }
        let files = GateFiles(root: root), child = JobKey(pid: 8, started: Date()), granted = Date(timeIntervalSince1970: 1_800_000_000)
        var request = GateRequest(id: "aa", name: "job", folder: "C:\\work", command: ["a"], needRAM: nil, gpu: false,
                                  client: JobKey(pid: 7, started: Date()), askedAt: Date(), via: "cli")
        request.child = child
        try files.ask(request)
        try files.write(grant: GateGrant(id: "aa", grantedAt: granted))
        let path = root.appendingPathComponent("grants").appendingPathComponent("aa.json").path.replacingOccurrences(of: "/", with: "\\")
        // Held so that nobody reads it and anybody may put another in its place.
        let held = path.withCString(encodedAs: UTF16.self) {
            CreateFileW($0, GENERIC_READ, DWORD(FILE_SHARE_WRITE | FILE_SHARE_DELETE), nil, DWORD(OPEN_EXISTING), DWORD(FILE_ATTRIBUTE_NORMAL), nil)
        }
        let handle = try #require(held == INVALID_HANDLE_VALUE ? nil : held, "the grant opened, shared for all but reading")
        #expect(files.grants()["aa"]?.grantedAt == .distantPast, "setup: it cannot be read")
        files.markStopped([child], at: Date())
        CloseHandle(handle)
        #expect(files.grant("aa")?.grantedAt == granted, "\(String(describing: files.grant("aa")))")
        files.markStopped([child], at: Date())
        #expect(files.wasStoppedByOwner("aa", now: Date()) && files.grant("aa")?.grantedAt == granted, "let go, it takes his Stop")
    }

    /// T205: a request any program may write names a pid below zero: it ended Steinra at every look.
    @Test func aPidThatIsNoneIsNotAlive() {
        let now = Date()
        #expect(!WorkProbe.alive(JobKey(pid: -1, started: now)) && !WorkProbe.alive(JobKey(pid: 0, started: now)))
        #expect(WorkProbe.end([WinProcess(pid: -1, ppid: 0, path: "", started: now)]) == 0 && WorkProbe.pause([JobKey(pid: -1, started: now)]).isEmpty)
        // One Windows will not open is asked of the list, by pid and start.
        let list = [WinProcess(pid: 5, ppid: 0, path: "", started: now)]
        #expect(WorkProbe.isListed(JobKey(pid: 5, started: now), in: list) && !WorkProbe.isListed(JobKey(pid: 5, started: now - 60), in: list))
    }

    @Test func aMissingStateIsNoSteinraAtOnce() {
        let files = GateFiles(root: URL(fileURLWithPath: NSTemporaryDirectory()).appendingPathComponent("steinra-none-" + UUID().uuidString))
        // The quickest of ten reads: one that waits takes `stateWait` each time, one that does not is late only when the laptop is busy
        // (84 ms against a limit of 50 stopped a release's suite, 2026-12-28).
        let quickest = (0..<10).map { _ in
            let started = Date()
            #expect(files.state() == nil)
            return Date().timeIntervalSince(started)
        }.min() ?? .infinity
        #expect(quickest < GateFiles.stateWait, "no wait for a file Steinra never wrote")
    }
}
