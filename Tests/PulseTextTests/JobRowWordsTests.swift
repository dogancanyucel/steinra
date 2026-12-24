import Foundation
import Testing
@testable import PulseCore
@testable import PulseText

/// T226: what a row and a card's head of My jobs say, as the owner was shown it on 2026-12-23.
@Suite struct JobRowWordsTests {
    init() { English.use() }
    static let now = Date(timeIntervalSince1970: 1_798_000_000)
    static func ago(_ s: Double) -> Date { now.addingTimeInterval(-s) }
    static let past = PastRuns([480, 480, 480].map { JobRun(name: "suite", folder: "/p", seconds: $0, exit: 0, ended: now) })

    static func times(_ granted: [GateState.Job] = [], now: Date = now) -> JobTimes { JobTimes(past: past, granted: granted, now: now) }
    static func gate(_ pid: Int32, ran: Double = 120) -> GateState.Job { .init(id: "g", name: "suite", pid: pid, gpu: false, needRAM: 1, grantedAt: ago(ran), paused: false, folder: "/p") }
    static func work(_ kind: WorkItem.Kind = .command, cpu: Double? = 108, ran: Double = 120) -> WorkItem {
        WorkItem(kind: kind, name: "suite", detail: "", cpuPercent: cpu, bytes: 5 << 30, started: ago(ran), pid: 20)
    }
    static func words(_ job: JobCards.Row.Job, _ standing: JobCards.Row.Standing = .running, from: String? = nil, by times: JobTimes = times()) -> JobRowWords {
        JobRowWords(.init(job: job, standing: standing, from: from), times: times)
    }
    static func render(done: Int?, frames: String = "frames=325\n", ago s: Double = 1_200) -> RenderRun {
        RenderRun(state: RenderState(text: "name=ep10\nengine=blender\npreset=final\n\(frames)pid=60\nstart=\(now.timeIntervalSince1970 - s)\n")!, framesDone: done)
    }

    @Test func aRunningJobSaysWhatItUsesAndWhenItEnds() {
        let known = Self.words(.work(Self.work()), by: Self.times([Self.gate(20)]))
        #expect(known.facts == "CPU 108% · 5.0 GB · 2m so far" && known.end == "about 6m left" && known.isKnown)
        let unknown = Self.words(.work(Self.work()), from: "Terminal")
        #expect(unknown.facts == "Terminal · CPU 108% · 5.0 GB · 2m so far" && unknown.end == "end not known yet" && !unknown.isKnown)
        var late = Self.work(ran: 600)
        late.isLeftBehind = true
        #expect(Self.words(.work(late), by: Self.times([Self.gate(20, ran: 600)])).end == "past its typical 8m")
        #expect(Self.words(.work(late)).facts == "in the background · CPU 108% · 5.0 GB · 10m so far")
        #expect(Self.words(.work(Self.work(cpu: nil))).facts.hasPrefix("CPU … · 5.0 GB"))
        // T272: the simulator a test runs in, whose memory and CPU are in the numbers.
        var test = Self.work()
        test.simulators = ["iPhone 18 Pro · iOS 27.2"]
        #expect(Self.words(.work(test)).facts == "iPhone 18 Pro · iOS 27.2 · CPU 108% · 5.0 GB · 2m so far")
    }

    @Test func aPausedJobStandsAndTheClaudeAppHasNoEnd() {
        let paused = Self.words(.work(Self.work()), .paused, by: Self.times([Self.gate(20)]))
        #expect(paused.facts == "paused · 5.0 GB · 2m so far" && paused.end == nil)
        let app = Self.words(.work(Self.work(.claudeApp, cpu: 9)))
        #expect(app.facts == "app and its helpers · CPU 9% · 5.0 GB · 2m so far" && app.end == nil)
        // In his run order it waits its turn and takes as long as ever.
        #expect(Self.words(.work(Self.work()), .waiting, by: Self.times([Self.gate(20)])).end == "then about 8m")
    }

    /// Ctrl-Z on its `steinra run` (T231): it said that it starts at the next look, for as long as it stood.
    @Test func aWaitingJobThatStandsStillSaysSo() {
        let row = Self.words(.waiting(.init(id: "w", name: "suite", place: 1, wait: nil, folder: "/p", isStopped: true), place: 1), .waiting, from: "Terminal")
        #expect(row.facts == "Terminal · paused" && row.end == "#1 waiting · then about 8m")
        // One that has a time says that too: it does not start before it (T235).
        let night = Self.now + 9_000, timed = GateWords.reason(.timed(at: night)) ?? ""
        #expect(Self.words(.waiting(.init(id: "w", name: "suite", place: 1, wait: .timed(at: night), folder: "/p", isStopped: true), place: 1), .waiting).facts == "paused · " + timed && !timed.isEmpty)
    }

    @Test func aWaitingJobSaysWhyWhereAndHowLong() {
        func waits(_ name: String) -> JobRowWords {
            Self.words(.waiting(.init(id: "w", name: name, place: 9, wait: .memory(need: 5 << 30, available: 6 << 30, startsAt: 9 << 30), folder: "/p"), place: 1), .waiting)
        }
        #expect(waits("suite").facts == "needs 9.0 GB, 6.0 GB free" && waits("suite").end == "#1 waiting · then about 8m" && !waits("suite").isKnown)
        #expect(waits("new").end == "#1 waiting")
    }

    @Test func aRenderSaysItsFrames() {
        let words = Self.words(.render(Self.render(done: 66), step: nil))
        #expect(words.facts == "blender · final · Frames: 66/325 · 20m so far" && words.end == "about 1h 18m left" && words.isKnown)
        #expect(abs((words.done ?? 0) - 66.0 / 325) < 0.0001)
        #expect(Self.words(.render(Self.render(done: 0), step: nil)).end == "waiting for the first frame")
        #expect(Self.words(.render(Self.render(done: 325), step: nil)).end == "all frames written — finishing")
        let uncounted = Self.words(.render(Self.render(done: nil, frames: ""), step: nil))
        #expect(uncounted.end == "end not known yet" && uncounted.done == nil && uncounted.facts == "blender · final · 20m so far")
        #expect(Self.words(.render(Self.render(done: 0), step: nil), .waiting).facts == "blender · final", "still at the gate: no frames, no time")
    }

    @Test func aHeavyJobThatWaitsForMemorySaysSo() throws {
        let lock = try #require(HeavyLock(json: ["pid": 5, "name": "trellis", "need_gb": 24, "phase": "waiting", "since": "03:10", "t": Self.now.timeIntervalSince1970 - 60]))
        let words = Self.words(.heavy(lock), .waiting)
        #expect(words.facts == "Heavy job waiting for memory · since 03:10 · 1m so far · needs ~24 GB" && words.end == nil)
        let reserved = try #require(Reservation(json: ["pid": 5, "name": "x", "need_gb": 8, "used_gb": 2]))
        #expect(Self.words(.reserved(reserved)).facts == "takes 2.0 GB of 8.0 GB")
        #expect(Self.words(.starting(Self.gate(20))).facts == "running · 2m so far" && Self.words(.starting(Self.gate(20))).end == "about 6m left")
    }

    @Test func aCardSaysWhetherItsChatWorks() {
        func card(_ state: SessionActivity.State?, cpu: Double? = 214, other: Bool = false) -> JobCards.Card {
            .init(id: other ? .other : .chat(JobKey(pid: 1, started: nil)), name: "x", chat: nil, state: state, rows: [], project: nil, isFirst: false, cpuPercent: cpu, bytes: other ? 0 : 5 << 30)
        }
        #expect(JobCardWords(card(.working), isPaused: false).facts == "working · CPU 214% · 5.0 GB")
        let since = Self.ago(9_000)
        #expect(JobCardWords(card(.idle(since: since)), isPaused: false).facts == "idle since \(Format.moment(since)) · CPU 214% · 5.0 GB")
        #expect(JobCardWords(card(.working), isPaused: true).facts.hasPrefix("paused · ") && JobCardWords(card(nil, cpu: nil), isPaused: false).facts == "5.0 GB")
        #expect(JobCardWords(card(nil, other: true), isPaused: false).facts == "no chat started these")
    }

    /// T144, T145b: read again, an equal row is not drawn; past a minute its texts change once a minute.
    @Test func aReadThatSaysTheSameDrawsNothing() {
        func at(_ s: Double) -> JobRowWords { Self.words(.work(Self.work()), by: Self.times([Self.gate(20)], now: Self.now + s)) }
        #expect(at(0) == at(4) && at(0) != at(64))
    }
}
