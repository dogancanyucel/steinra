import Foundation
import Testing
@testable import PulseCore

/// T361 (owner, 2026-12-28: tell me): Windows' own two records of that morning's blue screen, as its log gave them.
@Suite struct SystemCrashTests {
    static func record(_ id: Int, _ data: String, at time: String = "2026-12-28T04:14:26.4727691Z") throws -> WinCrashes.Event {
        try #require(WinCrashes.parse("<Event xmlns='http://schemas.microsoft.com/win/2004/08/events/event'><System><Provider Name='Microsoft-Windows-WER-SystemErrorReporting' Guid='{abce23e7-de45-4366-8631-84fa6c525952}'/>"
            + "<EventID>\(id)</EventID><Level>2</Level><TimeCreated SystemTime='\(time)'/><Channel>System</Channel></System><EventData>\(data)</EventData></Event>"))
    }
    static let stop = "<Data Name='param1'>0x00000116 (0xffffa609f1102050, 0xfffff80046c9b450, 0xffffffffc000009a, 0x0000000000000004)</Data><Data Name='param2'>C:\\WINDOWS\\Minidump\\122826-19953-01.dmp</Data>"
    static let driver = "<Data Name='SuspectedDriver'>nvlddmkm.sys</Data>"
    static func morning() throws -> [WinCrashes.Event] { [try record(1019, driver), try record(1001, stop)] }
    static var back: Date { get throws { try record(1001, stop).time } }
    /// The state the last look left. - ago: before Windows was up again.
    static func state(ago: TimeInterval, _ jobs: [String] = ["gnomando-first", "cvar-ab"], closed: GateState.ClosedBy? = nil) throws -> GateState {
        GateState(time: try back - ago, availableRAM: nil, pressure: .critical, gpuBusy: 90, waiting: [],
                  running: jobs.map { .init(id: $0, name: $0, pid: 7, gpu: true, needRAM: 1, grantedAt: .distantPast, paused: false) }, closedBy: closed)
    }

    @Test func theMorningIsReadFromWindowsOwnRecords() throws {
        let back = try Self.back, crash = try #require(SystemCrash.latest(try Self.morning(), before: try Self.state(ago: 78), now: back + 6))
        #expect(crash == SystemCrash(back: back, last: back - 78, stop: "0x116", driver: "nvlddmkm.sys", jobs: ["gnomando-first", "cvar-ab"]) && crash.at == back - 78)
        #expect(crash.isForAgents(at: back + 3_590) && !crash.isForAgents(at: back + 3_610))
        let records = try Self.morning()
        #expect(SystemCrash.latest(records, before: nil, now: back + 86_000)?.at == back && SystemCrash.latest(records, before: nil, now: back + 86_500) == nil, "news for a day")
        #expect(SystemCrash.latest([], before: try Self.state(ago: 78), now: back) == nil, "a plug that was pulled leaves no such record: nothing is said")
        #expect(SystemCrash.latest([try Self.record(1019, Self.driver)], before: nil, now: back) == nil)
        let twice = try Self.morning() + [try Self.record(1001, "<Data Name='param1'>0x0000000a (0x1)</Data>", at: "2026-12-28T06:00:00.0000000Z")]
        let later = try #require(SystemCrash.latest(twice, before: nil, now: back + 7_000))
        #expect(later.stop == "0xA" && later.driver == nil && later.key != crash.key, "the latest, without the driver of the one before it")
    }

    /// Jobs that had ended, or a Steinra that had not run up to the crash, are nobody's loss.
    @Test func onlyWhatRanUpToTheCrashIsGone() throws {
        let back = try Self.back
        func jobs(_ state: GateState?) throws -> [String]? { SystemCrash.latest(try Self.morning(), before: state, now: back + 6)?.jobs }
        #expect(try jobs(Self.state(ago: 1_790)) == ["gnomando-first", "cvar-ab"] && jobs(Self.state(ago: 1_810)) == [] && jobs(Self.state(ago: -20)) == [])
        #expect(try jobs(Self.state(ago: 78, closed: .owner)) == [] && jobs(Self.state(ago: 78, [])) == [])
    }

    /// An install ten minutes later: the state it finds is that of a Steinra that came after the crash, and what that one knew stays.
    @Test func aSteinraOpenedAnewGoesOnTelling() throws {
        let back = try Self.back
        var after = try Self.state(ago: -600, ["another"])
        after.crash = SystemCrash.latest(try Self.morning(), before: try Self.state(ago: 78), now: back + 6)
        #expect(SystemCrash.latest(try Self.morning(), before: after, now: back + 620) == after.crash && after.crash?.jobs == ["gnomando-first", "cvar-ab"])
        #expect(try JSONDecoder().decode(GateState.self, from: JSONEncoder().encode(after)) == after)
    }

    @Test func theLogsWordsAreTakenAsPlainNamesAlone() throws {
        #expect(SystemCrash.code("0x0000009f (0x3)") == "0x9F" && SystemCrash.code("0xC000021A") == "0xC000021A" && SystemCrash.code("none") == nil && SystemCrash.code("0x") == nil)
        #expect(SystemCrash.fileName("nvlddmkm.sys") == "nvlddmkm.sys")
        for bad in ["", "a.b", "C:\\x\\y.sys", "nv sys", "x.sys\nrunning: 0", String(repeating: "a", count: 65)] { #expect(SystemCrash.fileName(bad) == nil, "\(bad)") }
        let odd = [try Self.record(1001, Self.stop), try Self.record(1019, "<Data Name='SuspectedDriver'>nv disp: stop</Data>")]
        let crash = try #require(SystemCrash.latest(odd, before: nil, now: try Self.back))
        #expect(crash.driver == nil && crash.stop == "0x116")
    }

    /// Windows' Steinra reads the old state before its first look writes over it, and tells him a minute later.
    @Test func theLaptopsSteinraReadsItInTime() throws {
        let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        func source(_ name: String) throws -> String { try String(contentsOf: root.appendingPathComponent("Sources/PulseWin/" + name), encoding: .utf8) }
        let main = try source("main.swift"), notice = try source("SystemCrashNotice.swift")
        #expect(main.contains("let stateBefore = measuringCopy ? nil : gateFiles.state()\nif !measuringCopy { lookAtGateAtStart() }\n") && main.contains("startSystemCrashRead(before: stateBefore)"))
        #expect(notice.contains("[0, 60].enumerated()") && notice.contains("isToTell: wait > 0 && !isTold") && notice.contains("$0.key == crash.key"))
        #expect(try source("../PulseWinProbes/CrashEvents.swift").contains("read(\"System\", WinCrashes.systemQuery)"))
        #expect(try source("GateKeeper.swift").contains("crash: systemCrash, onCard:") && source("MainWindow.swift").contains("    case crashWorkMessage:\n        takeSystemCrash()\n"))
    }
}
