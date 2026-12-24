import Foundation
import Testing

/// T192 W2: Stop... read the job's tree before its questions and ended that list after them; a child started while they
/// were open ran on and the page said the job ended. This reads JobsControl.swift (the app target has no test module):
/// in both of Stop's branches, and in Force Quit..., the tree is read (`stopTree`) after the last question and before
/// anything is asked to close or ended. `WinJobs.stopMembers` itself is tested in WinJobsTests.
@Suite struct StopAfterQuestionsTests {
    static let file = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
        .deletingLastPathComponent().appendingPathComponent("Sources/PulseWin/JobsControl.swift")

    /// The text from `start` up to the first `end` after it.
    static func window(_ text: String, from start: String, to end: String) throws -> String {
        let begin = try #require(text.range(of: start))
        let stop = try #require(text.range(of: end, range: begin.upperBound..<text.endIndex)).lowerBound
        return String(text[begin.upperBound..<stop])
    }

    /// Where `needle` last / first stands in `text`, as an offset; nil when absent.
    static func last(_ needle: String, in text: String) -> Int? {
        text.range(of: needle, options: .backwards).map { text.distance(from: text.startIndex, to: $0.lowerBound) }
    }
    static func first(_ needle: String, in text: String) -> Int? {
        text.range(of: needle).map { text.distance(from: text.startIndex, to: $0.lowerBound) }
    }

    /// In `code`: the last question, then the read, then `act`.
    static func readsBetweenQuestionsAndAct(_ code: String, read: String, act: String) -> Bool {
        guard let question = last("confirm(", in: code), let r = first(read, in: code), let a = first(act, in: code)
        else { return false }
        return question < r && r < a
    }

    /// T229, T258: a gate job he ends himself is no whole run for the ledger, and its agent is told that it was he. Its client looks the moment the job is gone, so both are said before
    /// it is asked to close and before it is ended, and taken back where nothing of it could be asked: it runs on, and counts.
    @Test func whatHeStopsIsSaidBeforeItEnds() throws {
        let text = try String(contentsOf: Self.file, encoding: .utf8)
        let stop = try Self.window(text, from: "func stopJob(", to: "\nfunc "), end = try Self.window(text, from: "func endJob(", to: "\n}")
        let told = try #require(Self.first("tellGateHeStops(tree)\n", in: stop)), close = try #require(Self.first("askToClose(tree)", in: stop))
        let back = try #require(Self.first("tellGateHeStops(tree, takeBack: true)", in: stop)), other = try #require(Self.first("} else {", in: stop))
        #expect(told < close && close < back && back < other)
        let marked = try #require(Self.first("tellGateHeStops(live)", in: end)), ends = try #require(Self.first("endAll(", in: end))
        #expect(marked < ends)
        let folder = Self.file.deletingLastPathComponent()
        let keeper = try String(contentsOf: folder.appendingPathComponent("GateKeeper.swift"), encoding: .utf8)
        let both = try Self.window(keeper, from: "func tellGateHeStops(_ processes: [JobKey], takeBack: Bool = false) {", to: "\n}")
        #expect(both.contains(#"gateBook.endedByHim(processes.map(\.pid), takeBack: takeBack)"#) && both.contains("gateFiles.markStopped(processes, at: takeBack ? nil : Date())"))
        // A program closed on Free up memory may be a gate job itself.
        let free = try String(contentsOf: folder.appendingPathComponent("FreeUpMemoryPage.swift"), encoding: .utf8)
        let quit = try Self.window(free, from: "func quit(_ row", to: "\n}"), force = try Self.window(free, from: "func forceQuitOffered(", to: "\n}")
        let said = try #require(Self.first("tellGateHeStops(row.program)\n", in: quit)), asks = try #require(Self.first("askToClose(row.program) == 0 { tellGateHeStops(row.program, takeBack: true) }", in: quit))
        let question = try #require(Self.last("confirm(", in: quit))
        #expect(question < said && said < asks)
        let offer = try #require(Self.first("tellGateHeStops(offer)", in: force)), forced = try #require(Self.first("forceEnd(offer)", in: force)), sure = try #require(Self.last("confirm(", in: force))
        #expect(sure < offer && offer < forced)
    }

    /// T229: every sentence on My jobs is said through `sayJobs`, so it has its moment and leaves (`PageNews`, tested in PageNewsTests); the stop's goes with its job;
    /// the page asks as it draws, and is drawn again when one leaves, on the timer's every tick and after every read.
    @Test func everySentenceOnMyJobsLeaves() throws {
        let folder = Self.file.deletingLastPathComponent()
        for name in try FileManager.default.contentsOfDirectory(atPath: folder.path) where name.hasSuffix(".swift") {
            let set = try String(contentsOf: folder.appendingPathComponent(name), encoding: .utf8).components(separatedBy: "jobNews = ").count - 1
            #expect(set == (name == "JobsControl.swift" ? 2 : 0), "\(name): only sayJobs sets one and only dropOldNews takes it away")
        }
        let text = try String(contentsOf: Self.file, encoding: .utf8)
        #expect(try Self.window(text, from: "func stopJob(", to: "\nfunc ").contains("(jobForceAfter)]), stops: item.key)"))
        #expect(try Self.window(text, from: "private func isOldNews(", to: "\n").contains("isStopping: { jobsAsked[$0] != nil }"))
        #expect(try Self.window(text, from: "func dropOldNews(", to: "\n}").contains("InvalidateRect(mainWindow"))
        let tick = try Self.window(text, from: "func tickJobs(", to: "\n}"), read = try Self.window(text, from: "func readJobs(", to: "\n}")
        let drop = try #require(Self.first("dropOldNews()", in: tick)), gate = try #require(Self.first("guard ", in: tick))
        #expect(drop < gate, "with nothing to read too")
        let ends = try #require(Self.first("jobsAsked = jobsAsked.filter", in: read)), after = try #require(Self.first("dropOldNews()", in: read))
        #expect(ends < after, "as its job ends")
        let page = try String(contentsOf: folder.appendingPathComponent("JobsPage.swift"), encoding: .utf8)
        #expect(page.contains("let news = shownJobNews {") && !page.contains("jobNews "))
    }

    /// T229: every chat's row is called "Claude Code", and so were all the questions and answers of its buttons; its jobs were said to end with it; and the Stop of a second job took
    /// Force Quit... from the first.
    @Test func eachStopNamesItsChatAndIsItsOwn() throws {
        let text = try String(contentsOf: Self.file, encoding: .utf8)
        func body(_ function: String) throws -> String { try Self.window(text, from: "func \(function)(", to: "\n}") }
        for function in ["pauseDrawnJob", "stopJob", "forceDrawnJob", "endJob"] {
            let code = try body(function)
            #expect(code.contains("item.called") && !code.contains("item.name"), "\(function) does not name the chat")
        }
        #expect(try body("stopJob").contains("body: StopWords.withoutWindow(item)") && body("stopJob").contains("jobsAsked[item.key] = AskedStop("))
        #expect(try body("endJob").contains("jobsAsked[item.key] = nil") && !text.contains("jobsAsked = [:]"))
        #expect(try body("stopTree").contains("ofChat: item.kind == .claudeSession"))
    }

    @Test func stopReadsTheTreeAfterItsQuestions() throws {
        let text = try String(contentsOf: Self.file, encoding: .utf8)
        // stopJob, up to the next top-level function; its windowed branch ends at `} else {`.
        let stop = try Self.window(text, from: "func stopJob(", to: "\nfunc ")
        let parts = stop.components(separatedBy: "} else {")
        #expect(parts.count == 2, "stopJob's two branches not found")
        #expect(Self.readsBetweenQuestionsAndAct(parts[0], read: "stopTree(item, before: before)", act: "askToClose(tree)"),
                "a windowed job is asked to close with the tree read before its question")
        #expect(Self.readsBetweenQuestionsAndAct(parts[1], read: "stopTree(item, before: before)",
                                                 act: "endJob(item, tree: tree)"),
                "a job with no window is ended with the tree read before its two questions")
        let force = try Self.window(text, from: "func forceDrawnJob(", to: "\nfunc ")
        #expect(Self.readsBetweenQuestionsAndAct(force, read: "stopTree(asked.item, before: asked.tree)",
                                                 act: "endJob(asked.item, tree: tree)"),
                "Force Quit... ends a tree read before its question")
    }
}
