import Foundation
import PulseCore
import Testing
import WinSDK
@testable import PulseGateKit

/// T101: Steinra's state file read while Windows refuses it for a moment, as when Steinra replaces it.
@Suite struct GateFilesWinTests {
    /// A state held with no sharing for 50 ms reads once it is let go, instead of reading as no Steinra.
    @Test func aStateHeldForAMomentIsReadOnceItIsLetGo() throws {
        let root = URL(fileURLWithPath: NSTemporaryDirectory()).appendingPathComponent("steinra-gate-" + UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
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
        let state = files.state()
        #expect(state != nil, "read again after the hold, not taken for a Steinra that never wrote (exists while held: \(seenWhileHeld), \(Int(Date().timeIntervalSince(started) * 1000)) ms)")
    }

    /// A state held with no sharing for 50 ms is replaced once it is let go, not lost: Steinra's look and the owner's
    /// Cancel publish it while a reader or a virus scanner may hold it (one full suite run, 2026-12-05).
    @Test func aStateHeldForAMomentIsWrittenOnceItIsLetGo() throws {
        let root = URL(fileURLWithPath: NSTemporaryDirectory()).appendingPathComponent("steinra-gate-" + UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let files = GateFiles(root: root)
        try files.publish(GateState(time: Date(), availableRAM: 1, pressure: .normal, gpuBusy: nil, waiting: [], running: []))
        let path = root.appendingPathComponent("state.json").path.replacingOccurrences(of: "/", with: "\\")
        let held = path.withCString(encodedAs: UTF16.self) {
            CreateFileW($0, GENERIC_READ, 0, nil, DWORD(OPEN_EXISTING), DWORD(FILE_ATTRIBUTE_NORMAL), nil)
        }
        let handle = try #require(held == INVALID_HANDLE_VALUE ? nil : held, "the state file opened with no sharing")
        let bits = UInt(bitPattern: handle)
        let letGo = Thread { Sleep(50); CloseHandle(HANDLE(bitPattern: bits)) }
        letGo.start()
        try files.publish(GateState(time: Date(), availableRAM: 2, pressure: .normal, gpuBusy: nil, waiting: [], running: []))
        #expect(files.state()?.availableRAM == 2)
    }

    /// T113: a client's request held with no sharing for 50 ms (Steinra reading it, a virus scanner on it) is replaced
    /// once it is let go: the client rewrites it with its job's pid, which My jobs pauses and stops by, and that rewrite
    /// was the one gate write with no second try (the state's alone had one).
    @Test func aRequestHeldForAMomentIsRewrittenOnceItIsLetGo() throws {
        let root = URL(fileURLWithPath: NSTemporaryDirectory()).appendingPathComponent("steinra-gate-" + UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let files = GateFiles(root: root)
        var request = GateRequest(id: "aa", name: "job", folder: "C:\\work", command: ["a"], needRAM: nil, gpu: false,
                                  client: JobKey(pid: 7, started: Date()), askedAt: Date(), via: "cli")
        try files.ask(request)
        let path = root.appendingPathComponent("requests").appendingPathComponent("aa.json").path
            .replacingOccurrences(of: "/", with: "\\")
        let held = path.withCString(encodedAs: UTF16.self) {
            CreateFileW($0, GENERIC_READ, 0, nil, DWORD(OPEN_EXISTING), DWORD(FILE_ATTRIBUTE_NORMAL), nil)
        }
        let handle = try #require(held == INVALID_HANDLE_VALUE ? nil : held, "the request file opened with no sharing")
        let bits = UInt(bitPattern: handle)
        let letGo = Thread { Sleep(50); CloseHandle(HANDLE(bitPattern: bits)) }
        letGo.start()
        request.child = JobKey(pid: 8, started: Date())
        try files.ask(request)
        #expect(files.request("aa")?.child?.pid == 8)
    }

    @Test func aMissingStateIsNoSteinraAtOnce() {
        let files = GateFiles(root: URL(fileURLWithPath: NSTemporaryDirectory()).appendingPathComponent("steinra-none-" + UUID().uuidString))
        let started = Date()
        #expect(files.state() == nil)
        #expect(Date().timeIntervalSince(started) < 0.05, "no wait for a file Steinra never wrote")
    }
}
