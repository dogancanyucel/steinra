import Foundation
import Testing

/// T192 W5: Pause suspended the job's tree as last read, up to 5 s old, so a child started since ran on while the row
/// said Paused (reproduced 2026-12-20 on build 1297: a job starting a ping every 0.3 s). This reads the app's sources
/// (the app target has no test module): every pause of a job by the owner's press goes through `pauseJob`, which reads
/// the processes first, and game mode's Pause all reads after its question and before it pauses.
@Suite struct PauseReadsFirstTests {
    static let folder = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
        .deletingLastPathComponent().appendingPathComponent("Sources/PulseWin")

    static func text(_ file: String) throws -> String {
        try String(contentsOf: folder.appendingPathComponent(file), encoding: .utf8)
    }

    /// A top-level function's text: from its name to the next top-level function, which must be there.
    static func function(_ name: String, in text: String) throws -> String {
        let start = try #require(text.range(of: "func \(name)("), "\(name) not found")
        let end = try #require(text.range(of: "\nfunc ", range: start.upperBound..<text.endIndex)).lowerBound
        return String(text[start.upperBound..<end])
    }

    /// Where `needle` first stands in `text`; nil when absent.
    static func at(_ needle: String, in text: String) -> String.Index? { text.range(of: needle)?.lowerBound }

    @Test func pauseReadsTheTreeBeforeItSuspends() throws {
        let control = try Self.text("JobsControl.swift")
        let pause = try Self.function("pauseJob", in: control)
        let read = try #require(Self.at("readJobs()", in: pause), "pauseJob pauses the tree as last read")
        let act = try #require(Self.at("jobControl.pause(", in: pause))
        #expect(read < act, "pauseJob reads after it pauses")
    }

    /// Every file of the app: one `jobControl.pause(` call, the one in `pauseJob`; My jobs' row and the game frame's line
    /// both press through it.
    @Test func everyPauseButtonGoesThroughPauseJob() throws {
        let files = try FileManager.default.contentsOfDirectory(atPath: Self.folder.path).filter { $0.hasSuffix(".swift") }
        var calls = 0
        for file in files { calls += try Self.text(file).components(separatedBy: "jobControl.pause(").count - 1 }
        #expect(calls == 1, "a pause of the tree as last read: \(calls) calls of jobControl.pause")
        #expect(try Self.function("pauseDrawnJob", in: Self.text("JobsControl.swift")).contains("pauseJob(item.key)"))
        #expect(try Self.function("toggleGamerJob", in: Self.text("GamerFrame.swift")).contains("pauseJob(item.key)"))
    }

    @Test func pauseAllReadsAfterItsQuestion() throws {
        let offer = try Self.function("offerGamerChoice", in: Self.text("GamerFrame.swift"))
        let question = try #require(Self.at("askFromPreview(", in: offer))
        let act = try #require(Self.at("jobControl.pauseAll(", in: offer))
        let after = String(offer[question..<act])
        #expect(after.contains("readJobs()"), "Pause all pauses the jobs read before its question")
    }
}
