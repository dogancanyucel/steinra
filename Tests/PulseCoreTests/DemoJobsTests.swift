import Foundation
import Testing
@testable import PulseCore
#if os(Windows)
import WinSDK
#endif

/// T102: My jobs' demo rows, for the launch pictures.
@Suite struct DemoJobsTests {
    @Test func onlyItsOwnArgumentTurnsItOn() {
        let app = "/Applications/Steinra.app/Contents/MacOS/Steinra"
        #expect(!DemoJobs.isOn([app]), "a normal start")
        #expect(!DemoJobs.isOn([app, "--open", "jobs"]), "the agent's page opener")
        #expect(!DemoJobs.isOn(["--demo-jobs"]), "the path is never read as a flag")
        #expect(DemoJobs.isOn([app, "--open", "jobs", DemoJobs.argument]))
    }

    @Test func noDemoRowReachesARealProcess() {
        let now = Date()
        let pids = DemoJobs.work(now: now).map(\.pid) + DemoJobs.gateRunning(now: now).compactMap(\.pid) + (0...12).map(DemoJobs.pid)
        #expect(pids.allSatisfy { $0 > 99_998 }, "macOS hands out at most 99,998")
        #expect(pids.allSatisfy { $0 % 4 != 0 }, "Windows hands out only multiples of 4")
        for pid in pids {
            #if os(Windows)
            let handle = OpenProcess(DWORD(PROCESS_QUERY_LIMITED_INFORMATION), false, DWORD(pid))
            if let handle { CloseHandle(handle) }
            #expect(handle == nil, "pid \(pid) is no process, so Pause or Stop reaches nothing")
            #else
            errno = 0
            #expect(kill(pid, 0) == -1 && errno == ESRCH, "pid \(pid) is no process, so Pause or Stop reaches nothing")
            #endif
        }
    }

    @Test func thePictureShowsOneJobRunningAndOneWaitingForMemory() {
        let (page, times) = DemoJobs.page(now: Date())
        #expect(page.cards.map(\.name) == ["editor", "my-app", "renders", "short-film", ""] && page.idle == ["notes", "website"])
        // The gate's job and its command row are one process, counted once.
        #expect((page.running, page.waiting, page.paused) == (4, 1, 0) && page.cards.map(\.rows.count) == [1, 1, 1, 1, 2])
        #expect(times.left(page.cards[1].rows[0]).seconds.map { abs($0 - 840) < 1 } == true && times.typical(page.cards[2].rows[0]) == 540)
        #expect(times.allDone(page) == nil, "a command nobody has timed is among them")
        #expect(DemoJobs.page(now: Date(), first: true).cards.cards.map(\.isFirst) == [true, false, false, false, false])
        let w = DemoJobs.waiting()
        #expect(w.map(\.name) == ["blender-shot-12"])
        guard case .memory(let need, let available, let startsAt, _) = w.first?.wait else {
            Issue.record("waits for memory"); return
        }
        // Its need plus the system's margin: 16 GB on the Mac, 14 on Windows (Gate.margin).
        #expect(need == 12 << 30 && startsAt == need + Gate.margin && available < startsAt!)
    }

    /// T148 D1: the second session was idle, and an idle session has no row: the picture lacked it.
    @Test func everyDemoRowIsDrawn() {
        let now = Date(), work = DemoJobs.work(now: now)
        #expect(SessionActivity.listed(work, states: DemoJobs.sessions(now: now)) == work)
    }

    @Test func noNameOfTheOwnersMac() {
        let now = Date()
        let words = DemoJobs.work(now: now).flatMap { [$0.name, $0.detail, $0.folder ?? ""] }
            + DemoJobs.waiting().map(\.name) + DemoJobs.gateRunning(now: now).map(\.name) + DemoJobs.page(now: now).cards.cards.map(\.name) + DemoJobs.page(now: now).cards.idle
        let home = NSHomeDirectory()
        #expect(words.allSatisfy { !$0.contains(home) && !$0.lowercased().contains("dogancan") })
        #expect(DemoJobs.work(now: now).allSatisfy { $0.folder == nil }, "no folder: a path would name a Mac")
    }
}
