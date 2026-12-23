import Foundation
import Testing
import WinSDK
@testable import PulseWinProbes

/// T192 W8: a Steinra run as administrator holds `Local\Steinra` with a high integrity label, so a normal launch's
/// CreateMutexW got no handle and ERROR_ACCESS_DENIED; main.swift read that as "first copy", drew a second strip and
/// ran `recoverJobs`, waking the running Steinra's paused jobs.
@Suite struct OneSteinraTests {
    static func uniqueName() -> String { "Local\\SteinraTest-\(GetCurrentProcessId())-\(UUID().uuidString)" }
    static let noStrip = "SteinraTestNoSuchClass"  // no window has this class: the fallback finds nothing

    @Test func theDecisionTable() {
        #expect(OneSteinra.claim(created: true, error: 0, stripFound: false) == .first)
        #expect(OneSteinra.claim(created: true, error: DWORD(ERROR_ALREADY_EXISTS), stripFound: false) == .alreadyRunning)
        #expect(OneSteinra.claim(created: false, error: DWORD(ERROR_ACCESS_DENIED), stripFound: false) == .alreadyRunning)
        // Another failure: the strip decides, and with none Steinra starts rather than leave jobs unmanaged.
        #expect(OneSteinra.claim(created: false, error: DWORD(ERROR_INVALID_HANDLE), stripFound: true) == .alreadyRunning)
        #expect(OneSteinra.claim(created: false, error: DWORD(ERROR_INVALID_HANDLE), stripFound: false) == .first)
    }

    @Test func aFreshNameIsFirstAndTheSecondClaimFindsItRunning() throws {
        let name = Self.uniqueName()
        #expect(OneSteinra.claim(name, stripClass: Self.noStrip) == .first)
        #expect(OneSteinra.claim(name, stripClass: Self.noStrip) == .alreadyRunning)
    }

    /// The elevated Steinra's mutex, made without elevation: a DACL that lets everyone only wait on it
    /// (SYNCHRONIZE), so CreateMutexW's all-access open is refused exactly as across integrity levels.
    @Test func aMutexThisLaunchMayNotOpenCountsAsRunning() throws {
        let name = Self.uniqueName()
        var descriptor: PSECURITY_DESCRIPTOR?
        let made = withWide("D:(A;;0x00100000;;;WD)") {  // not words: SDDL, SYNCHRONIZE for Everyone
            ConvertStringSecurityDescriptorToSecurityDescriptorW($0, DWORD(SDDL_REVISION_1), &descriptor, nil)
        }
        try #require(made, "the test's security descriptor was not made: \(GetLastError())")
        defer { LocalFree(descriptor) }
        var attributes = SECURITY_ATTRIBUTES(nLength: DWORD(MemoryLayout<SECURITY_ATTRIBUTES>.size),
                                             lpSecurityDescriptor: descriptor, bInheritHandle: false)
        let held = withWide(name) { CreateMutexW(&attributes, false, $0) }
        try #require(held != nil, "the elevated copy's stand-in mutex was not made: \(GetLastError())")
        defer { CloseHandle(held) }
        // The setup builds the state it claims: a plain open is refused with access denied.
        let plain = withWide(name) { CreateMutexW(nil, false, $0) }
        let error = GetLastError()
        if let plain { CloseHandle(plain) }
        try #require(plain == nil && error == DWORD(ERROR_ACCESS_DENIED), "setup: open was not refused (\(error))")

        #expect(OneSteinra.claim(name, stripClass: Self.noStrip) == .alreadyRunning)
    }

    /// The app target has no test module: its main.swift is read. The claim decides before `recoverJobs` wakes
    /// anything, no raw CreateMutexW is left to read the answer its own way, and the strip lets the show-main message
    /// in from a normal launch.
    @Test func mainClaimsBeforeWakingJobsAndLetsShowMainIn() throws {
        let file = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
            .deletingLastPathComponent().appendingPathComponent("Sources/PulseWin/main.swift")
        let code = try String(contentsOf: file, encoding: .utf8).components(separatedBy: "\n")
            .map { $0.components(separatedBy: "//").first ?? "" }.joined(separator: "\n")
        let claim = try #require(code.range(of: "OneSteinra.claim("), "main.swift does not claim through OneSteinra")
        let wake = try #require(code.range(of: "\nif !measuringCopy { recoverJobs() }"),
                                "main.swift no longer calls recoverJobs, or a measuring copy wakes jobs too")
        #expect(claim.lowerBound < wake.lowerBound, "jobs are woken before the one-Steinra claim")
        // A measuring copy (`--fit-check`) runs beside the owner's Steinra: it never claims, so his keeps serving jobs
        // (2026-12-20: a Cairn job could not open Steinra while fit-check had quit his).
        #expect(code.contains("if !measuringCopy, OneSteinra.claim("), "a measuring copy takes the one-Steinra claim")
        #expect(code.contains("startLaptop(apply: !measuringCopy)"), "a measuring copy writes to the laptop")
        #expect(!code.contains("CreateMutexW"), "main.swift reads CreateMutexW's answer itself")
        #expect(code.contains("ChangeWindowMessageFilterEx(stripWindow, showMainMessage"),
                "the strip drops show-main from a normal launch when Steinra runs as administrator")
    }
}
