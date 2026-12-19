import Foundation
import Testing
@testable import PulseCore
@testable import PulseText

/// T25: the time left the menu bar's bottom row and the preview's job row show.
@Suite struct LongJobTests {
    init() { English.use() }

    let t0 = Date(timeIntervalSince1970: 1_794_400_000)

    func render(frames: Int? = 300, started secondsAgo: Double = 600) -> RenderState {
        let f = frames.map { "frames=\($0)\n" } ?? ""
        return RenderState(text: "name=s12_shore\nengine=unreal\npreset=final\n\(f)pid=991\nstart=\(t0.timeIntervalSince1970 - secondsAgo)\n")!
    }

    @Test func aRenderFinishesAtItsFramePace() throws {
        // 140 of 300 frames in 600 s → 160 more at 600/140 s each (render-run status's own rule).
        let j = LongJob.render(render(), framesDone: 140, now: t0)
        let left = try #require(j.left(at: t0))
        #expect(abs(left - 160 * 600 / 140.0) < 0.001)
        #expect(j.status(at: t0) == "Frames: 140/300 · 11m left")
        #expect(LongJobs.labelText([j], now: t0) == "11m")
    }

    /// Seen live 2026-12-19: HyperFrames gives render-run no output folder, and "0/?" stood over frame 883.
    @Test func framesNobodyCountsAreNotZero() {
        let j = LongJob.render(render(frames: nil), framesDone: nil, now: t0)
        #expect(j.frames == nil && j.status(at: t0) == "frame count not given")
        #expect(LongJob.render(render(), framesDone: nil, now: t0).finishes == nil)
    }

    @Test func aRenderWithoutPaceHasNoEstimateNotZero() {
        #expect(LongJob.render(render(), framesDone: 0, now: t0).status(at: t0) == "Frames: 0/300 · waiting for the first frame")
        #expect(LongJob.render(render(frames: nil), framesDone: 12, now: t0).status(at: t0) == "Frames: 12/? · frame count not given")
        let full = LongJob.render(render(), framesDone: 300, now: t0)
        #expect(full.finishes == nil && full.status(at: t0) == "Frames: 300/300 · all frames written — finishing")
        #expect(LongJobs.labelText([full], now: t0) == "—")
    }

    /// T148: an hour at the gate is no frame's time, and two renders of one name are two rows.
    @Test func aRenderIsTimedFromItsGrantAndKnownByItsProcess() throws {
        func state(_ pid: Int, _ more: String) -> RenderState {
            RenderState(text: "name=s12\nframes=100\npid=\(pid)\nstart=\(t0.timeIntervalSince1970 - 4200)\n" + more)!
        }
        let a = LongJob.render(state(1, "gated=1\ngate=\(t0.timeIntervalSince1970 - 600)\n"), framesDone: 50, now: t0)
        #expect(try #require(a.left(at: t0)) == 600 && a.started == t0.addingTimeInterval(-600))
        #expect(LongJob.render(state(2, ""), framesDone: 50, now: t0).id != a.id)
    }

    @Test func aHeavyJobEndsAtItsTypicalRun() {
        let j = LongJob.heavy(name: "trellis", started: t0.addingTimeInterval(-300), typicalSeconds: 1200, now: t0)
        #expect(j.left(at: t0) == 900)
        #expect(j.status(at: t0) == "about 15m left (typical run)")
    }

    /// The bug the twin in My jobs had: past its typical run it said "about 0s left". Unknown is not zero.
    @Test func aHeavyJobPastItsTypicalRunIsUnknownNotZero() {
        let late = LongJob.heavy(name: "trellis", started: t0.addingTimeInterval(-1500), typicalSeconds: 1200, now: t0)
        #expect(late.finishes == nil && late.left(at: t0) == nil)
        #expect(late.status(at: t0) == "past its typical 20m")
        #expect(LongJobs.labelText([late], now: t0) == "—")
        let never = LongJob.heavy(name: "new-model", started: t0, typicalSeconds: nil, now: t0)
        #expect(never.status(at: t0) == "no past run to estimate from")
        #expect(LongJob.heavy(name: "x", started: nil, typicalSeconds: 600, now: t0).finishes == nil)
    }

    /// Built when the frames were counted, the time left counts down between reads (the sampler re-reads every 10–30 s).
    @Test func timeLeftCountsDownBetweenReadsAndPassesToUnknown() throws {
        let j = LongJob.render(render(), framesDone: 150, now: t0)   // 150 more at 4 s → 600 s
        #expect(try #require(j.left(at: t0.addingTimeInterval(60))) == 540)
        #expect(j.left(at: t0.addingTimeInterval(600)) == nil)
        #expect(j.status(at: t0.addingTimeInterval(601)) == "Frames: 150/300 · estimate passed — reading again")
    }

    @Test func labelShowsNothingWithoutAJobAndTheLongestKnownOtherwise() {
        #expect(LongJobs.labelText([], now: t0) == nil)
        let soon = LongJob.heavy(name: "a", started: t0, typicalSeconds: 120, now: t0)
        let later = LongJob.heavy(name: "b", started: t0, typicalSeconds: 3900, now: t0)
        let unknown = LongJob.heavy(name: "c", started: t0, typicalSeconds: nil, now: t0)
        #expect(LongJobs.labelText([soon, unknown, later], now: t0) == "1h 5m")
        #expect(LongJobs.labelText([unknown], now: t0) == "—")
        #expect(LongJobs.sorted([unknown, soon, later]).map(\.name) == ["b", "a", "c"])
    }

    /// A render started under heavy-run is one job: its frames give the estimate, the lock is not listed again.
    @Test func aRenderUnderHeavyRunIsListedOnce() {
        let r = LongJob.render(render(), framesDone: 140, now: t0)
        let sameName = RunningJob(name: "s12_shore", needGB: 12, usedGB: 8, started: t0.addingTimeInterval(-700), typicalSeconds: nil)
        #expect(LongJobs.current(heavy: sameName, renders: [r], now: t0) == [r])
        let other = RunningJob(name: "trellis", needGB: 18, usedGB: 9, started: t0, typicalSeconds: nil)
        #expect(LongJobs.current(heavy: other, renders: [r], now: t0).map(\.name) == ["s12_shore", "trellis"])
        #expect(LongJobs.current(heavy: nil, renders: [], now: t0).isEmpty)
    }

    @Test func menuLabelCarriesTheJobTextAndRedrawsOnlyWhenItChanges() {
        let a = MenuLabel(memory: nil, cpuPercent: 40, hottestSoC: 90, jobLeft: "12m")
        #expect(a.jobLeft == "12m" && MenuLabel(memory: nil).jobLeft == nil)
        #expect(a == MenuLabel(memory: nil, cpuPercent: 40, hottestSoC: 90, jobLeft: "12m"))
        #expect(a != MenuLabel(memory: nil, cpuPercent: 40, hottestSoC: 90, jobLeft: "11m"))
    }
}
