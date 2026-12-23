import Foundation
import Testing

/// T192 W7: while Free up memory's quit waited or its Force Quit… stood (an offer stands until the program ends or is
/// forced), `refreshMain` skipped every page's own read and only walked the processes, so My jobs, History and Laptop
/// stood still and a job started meanwhile got no row. The decision lives in `RailPage.ownRead` / `walksPrograms`
/// (RailPageTests); this reads the app's source (the app target has no test module): the page's own read runs before
/// the walk's guard, and the waiting quit reaches nothing but the walk's guard.
@Suite struct PageReadWiringTests {
    static let folder = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
        .deletingLastPathComponent().appendingPathComponent("Sources/PulseWin")

    /// `refreshMain`'s text: from its name to the next top-level function.
    static func refreshMain() throws -> String {
        let text = try String(contentsOf: folder.appendingPathComponent("MainWindow.swift"), encoding: .utf8)
        let start = try #require(text.range(of: "func refreshMain("), "refreshMain not found")
        let end = try #require(text.range(of: "\nfunc ", range: start.upperBound..<text.endIndex)).lowerBound
        return String(text[start.upperBound..<end])
    }

    /// The code of a function's text with its `//` comments taken out.
    static func code(_ text: String) -> String {
        text.components(separatedBy: "\n").map { $0.components(separatedBy: "//").first ?? "" }.joined(separator: "\n")
    }

    @Test func thePagesOwnReadRunsBeforeTheWalksGuard() throws {
        let body = Self.code(try Self.refreshMain())
        let own = try #require(body.range(of: "switch read {"), "refreshMain does not read the page's own way")
        let guardAt = try #require(body.range(of: "walksPrograms(quitWaiting: asked != nil || forceOffer != nil)"),
                                   "refreshMain does not ask walksPrograms with the waiting quit")
        #expect(own.lowerBound < guardAt.lowerBound, "the waiting quit's walk guard comes before the page's own read")
        for call in ["readJobs()", "refreshHistory()", "lookAtLaptop()"] {
            let at = try #require(body.range(of: call), "\(call) not in refreshMain")
            #expect(at.lowerBound < guardAt.lowerBound, "\(call) sits behind the walk's guard")
        }
        // The waiting quit is read once, for the walk only.
        #expect(body.components(separatedBy: "asked").count == 2, "refreshMain reads `asked` outside the walk's guard")
        #expect(body.components(separatedBy: "forceOffer").count == 2, "refreshMain reads `forceOffer` outside the walk's guard")
    }
}
