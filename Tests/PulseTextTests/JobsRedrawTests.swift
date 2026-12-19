import Foundation
import Testing

/// T145b (2026-12-19): My jobs drew every row's buttons again on each 5 s read with nothing changed (12 `JobControls` a
/// read, counted on build 1156), because `WorkControl.observe` set every property, the 1,160-process list and the run
/// order's step included; and the page's body read the snapshot and the gate, so a waiting job's GPU percent drew the
/// whole page on every gate look. The heavy card's and the renders' times, drawn from that body, stood still while the
/// snapshot stayed equal. These read the app's source: the app target has no test target of its own.
@Suite struct JobsRedrawTests {
    static let repo = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
        .deletingLastPathComponent()

    static func source(_ path: String) throws -> String {
        try String(contentsOf: repo.appendingPathComponent(path), encoding: .utf8)
    }

    /// The text from `start` to `end` (a structural marker), so a window never ends by a character count.
    static func window(_ source: String, from start: String, to end: String) throws -> Substring {
        let from = try #require(source.range(of: start))
        let to = try #require(source.range(of: end, range: from.upperBound..<source.endIndex))
        return source[from.upperBound..<to.lowerBound]
    }

    @Test func thePageBodyReadsNothingThatChanges() throws {
        let body = try Self.window(Self.source("Sources/Pulse/JobsView.swift"), from: "struct JobsView: View {",
                                   to: ".task { await store.loop() }")
        for read in ["store.snapshot", "GateKeeper", "store.clock", "store.control.", "Date()"] {
            #expect(!body.contains(read), "the page's body reads \(read): every change of it draws the whole page")
        }
    }

    @Test func theHeavyCardAndRendersTellTimeByTheReadClock() throws {
        let file = try Self.source("Sources/Pulse/JobsView.swift")
        for (start, end) in [("private struct HeavyCard: View {", "private func zip2"),
                             ("private struct RenderRows: View {", "/// My jobs' four tiles")] {
            let view = try Self.window(file, from: start, to: end)
            #expect(view.contains("store.clock"), "\(start) moves with each read")
            #expect(!view.contains("Date()"), "\(start) reads no clock of its own: an equal snapshot is not drawn again")
        }
        let refresh = try Self.window(file, from: "func refresh() async {", to: "guard showsFreeUp else { return }")
        #expect(refresh.contains("clock = readAt"), "every read moves the clock")
    }

    @Test func workControlTellsViewsOnlyWhatChanged() throws {
        let file = try Self.source("Sources/Pulse/WorkControl.swift")
        // Properties views read; every other stored property is the class's own and not observed.
        let viewRead: Set<String> = ["work", "sessions", "order", "orderWait", "slowed", "held", "stopping", "message", "stopped", "renderTargets"]
        // After `Target`, whose fields are a value type's, not the class's.
        let members = try Self.window(file, from: "static let forceAfter", to: "// MARK: - Reading")
        var stored: [String] = []
        for line in members.split(separator: "\n") {
            let words = line.split(separator: " ")
            guard let v = words.firstIndex(of: "var"), !words.contains("static"), !line.contains("{"),
                  !line.trimmingCharacters(in: .whitespaces).hasPrefix("//") else { continue }
            let name = String(words[v + 1].prefix { $0.isLetter || $0.isNumber })
            stored.append(name)
            #expect(viewRead.contains(name) || line.contains("@ObservationIgnored"),
                    "\(name) is set on every read: observed, it draws every view of the class again")
        }
        #expect(viewRead.isSubset(of: Set(stored)), "the list above names real properties")
        let observe = try Self.window(file, from: "func observe(rows:", to: "private var living")
        for name in ["work", "sessions", "stopped", "renderTargets"] {
            for line in observe.split(separator: "\n") where line.contains(" \(name) = ") {
                #expect(line.contains("if \(name) != "), "\(name) is set only when it changed: \(line)")
            }
        }
        #expect(!file.contains("order.step("), "the order steps a copy, assigned back only when it changed")
        // A waiting job's reason carries live numbers: in the order, they drew every row's buttons on each gate look.
        let step = try Self.window(file, from: "private func stepOrder(now: Date)", to: "return step")
        #expect(step.contains("next.withoutReason") && step.contains("if orderWait != next.waitReason"))
        let release = try Self.window(file, from: "private func release(_ key: JobKey) {", to: "ProcessControl.send(.resume")
        #expect(release.contains("held[key] != nil"), "removing a missing key still tells the views")
    }
}
