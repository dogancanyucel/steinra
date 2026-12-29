import Foundation
import Testing
@testable import PulseCore

/// T352, the Mac's half of T361 (owner, 2026-12-28: tell me). No panic lies on this Mac: the reports are made after the form macOS writes, a line about the report and one with the panic.
@Suite struct MacPanicTests {
    static let apple = "   com.apple.iokit.IOGPUFamily(104.4)[8C4A]@0xfffffe002a1b0000->0xfffffe002a1f3fff\\n      dependency: com.apple.iokit.IOSurface(372.5)[11AA]@0xfffffe002b\\n"
    static let other = "   com.maker.driver.Audio(1.2.3)[77F0]@0xfffffe002c1b0000->0xfffffe002c1f3fff\\n"
    static func report(_ trace: String?, kind: String = "210", time: String = "2026-12-28 05:14:26.00 +0100") -> String {
        "{\"bug_type\":\"\(kind)\",\"timestamp\":\"\(time)\",\"os_version\":\"macOS 26.6 (25G70)\",\"roots_installed\":0,\"incident_id\":\"0C7B\"}\n"
            + "{\n  \"build\" : \"macOS 26.6 (25G70)\",\n  \"product\" : \"Mac17,2\",\n  \"date\" : \"\(time)\",\n  \"panicString\" : \"panic(cpu 4 caller 0xfffffe0031): \\\"GPU hang\\\" @file.cpp:7\\n"
            + "Panicked task 0xfffffe1: 12 pages, 3 threads: pid 412: WindowServer\\n" + (trace.map { "      Kernel Extensions in backtrace:\\n" + $0 + "\\nlast started kext at 531: com.maker.late (1.0)" } ?? "") + "\",\n  \"processByPid\" : {}\n}"
    }
    static let back = Date(timeIntervalSince1970: 1_798_431_266)

    @Test func theReportSaysWhenAndWhoseDriver() {
        #expect(MacPanic(report: Self.report(Self.apple + Self.other)) == MacPanic(time: Self.back, driver: "com.maker.driver.Audio"), "the first of another maker's, not what it depends on")
        #expect(MacPanic(report: Self.report(Self.apple)) == MacPanic(time: Self.back), "Apple's own stand in nearly every trace and accuse nobody")
        #expect(MacPanic(report: Self.report(nil)) == MacPanic(time: Self.back) && MacPanic(report: String(Self.report(Self.other).prefix(420)))?.time == Self.back, "no trace, or a report cut off")
        #expect(MacPanic(report: Self.report("   com.maker.a <b>(1.0)\\n")) == MacPanic(time: Self.back), "only a plain name is shown")
        for wrong in ["", "{}", "panic", Self.report(Self.other, kind: "309"), Self.report(Self.other, time: "yesterday"), "\n" + Self.report(Self.other)] { #expect(MacPanic(report: wrong) == nil, "\(wrong.prefix(40))") }
    }

    @Test func onlyMacOSsOwnReportsOfAPanicAreRead() {
        for name in ["panic-full-2026-12-28-051426.0002.panic", "panic-base-2026-12-28-051421.000.ips", "Kernel_2026-12-28-051426_Mac.panic"] { #expect(MacPanic.isReport(name), "\(name)") }
        for name in ["Cairn_2026-12-22-145617_Mac.diag", "panic-full-2026.txt", "WindowServer_2026-12-28.ips", "Kernelish.panic", "ResetCounter-2026-12-28.ips"] { #expect(!MacPanic.isReport(name), "\(name)") }
    }

    /// The rule about the jobs is Windows' own.
    @Test func whatRanUpToThePanicIsGone() throws {
        func state(ago: TimeInterval, closed: GateState.ClosedBy? = nil) -> GateState {
            GateState(time: Self.back - ago, availableRAM: nil, pressure: .normal, gpuBusy: 90, waiting: [],
                      running: [.init(id: "aa", name: "island-takes", pid: 7, gpu: true, needRAM: 1, grantedAt: .distantPast, paused: false)], closedBy: closed)
        }
        let panics = [MacPanic(time: Self.back - 9_000, driver: "com.maker.old"), MacPanic(time: Self.back, driver: "com.maker.new")]
        let crash = try #require(SystemCrash.latest(panics: panics, before: state(ago: 78), now: Self.back + 6))
        #expect(crash == SystemCrash(back: Self.back, last: Self.back - 78, driver: "com.maker.new", jobs: ["island-takes"]), "the latest")
        #expect(SystemCrash.latest(panics: panics, before: state(ago: 1_900), now: Self.back + 6)?.jobs == [] && SystemCrash.latest(panics: panics, before: state(ago: 78, closed: .owner), now: Self.back + 6)?.jobs == [])
        #expect(SystemCrash.latest(panics: panics, before: nil, now: Self.back + 86_500) == nil && SystemCrash.latest(panics: [], before: state(ago: 78), now: Self.back) == nil)
        // The short report first, the whole one 40 s later: one crash, told once by one key.
        let short = MacPanic(time: Self.back), whole = MacPanic(time: Self.back + 40, driver: "com.maker.new")
        let one = SystemCrash.latest(panics: [short], before: nil, now: Self.back + 60), both = SystemCrash.latest(panics: [whole, short], before: nil, now: Self.back + 90)
        #expect(one?.key == both?.key && both?.driver == "com.maker.new" && both?.back == Self.back)
        #expect(SystemCrash.latest(panics: [short, MacPanic(time: Self.back + 400)], before: nil, now: Self.back + 500)?.back == Self.back + 400, "another crash")
        // An install ten minutes later goes on telling what the one before it knew.
        var after = state(ago: -600)
        after.crash = crash
        #expect(SystemCrash.latest(panics: panics, before: after, now: Self.back + 700) == crash)
    }
}
