import Foundation
import Testing
@testable import PulseCore

/// T55 (2026-11-20): a SwiftUI `Canvas` took about 40 MB of graphics memory on every redraw, so Overview's sparklines
/// held Steinra at 87–93 MB half of the time (budget 60 MB steady, ceiling 100 MB). The app draws with shapes instead;
/// this keeps a Canvas from coming back. The app target has no test target, so its sources are read as text.
@Suite struct LiveDrawingTests {
    @Test func appDrawsNoCanvas() throws {
        let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("Sources")
        let files = try #require(FileManager.default.enumerator(at: root, includingPropertiesForKeys: nil))
            .compactMap { $0 as? URL }.filter { $0.pathExtension == "swift" }
        #expect(files.count >= 10)
        // Swift Charts draws its marks the same costly way (measured: History 50 → 95–123 MB for each redraw).
        let use = try Regex(#"\bCanvas\s*[({]|^\s*import Charts\b"#)
        var hits: [String] = []
        for f in files {
            for line in try String(contentsOf: f, encoding: .utf8).split(separator: "\n")
            where !line.trimmingCharacters(in: .whitespaces).hasPrefix("//") && line.contains(use) {
                hits.append("\(f.lastPathComponent): \(line.trimmingCharacters(in: .whitespaces))")
            }
        }
        #expect(hits.isEmpty, "a Canvas or Swift Charts in Steinra (draw with shapes, T55): \(hits)")
    }

    /// T56 (2026-11-20): Overview at the 2 s pace cost 2.0–3.1 % CPU with the window open (budget 1 %), 0.88 % at History's
    /// 5 s pace. The big pages register as viewers that are not live, so they never set the 2 s pace by themselves.
    @Test func theWindowsBigPagesKeepHistorysPace() throws {
        let pulse = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("Sources/Pulse")
        for page in ["DashboardView.swift", "HistoryView.swift"] {
            let text = try String(contentsOf: pulse.appendingPathComponent(page), encoding: .utf8)
            let calls = text.split(separator: "\n").filter { $0.contains("monitor.viewer") || $0.contains(".showsReadings(") }
            #expect(calls.count == 1, "\(page): asks for its readings once")
            #expect(calls.allSatisfy { $0.contains("live: false") }, "\(page) sets the 2 s pace: \(calls)")
        }
    }

    /// T57 (2026-11-21): in Glass every card was its own glass layer, redrawn and re-animated whenever its text changed;
    /// My jobs cost 2.7–2.9 % CPU in Glass, 1.5 % in Graphite. Pages scroll through `PageScroll`, which puts their
    /// cards in one `GlassEffectContainer` — measured 3.5–4.1 % → 1.8 % the same minutes.
    @Test func pagesScrollInOneGlassGroup() throws {
        let pulse = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("Sources/Pulse")
        let files = try FileManager.default.contentsOfDirectory(at: pulse, includingPropertiesForKeys: nil)
            .filter { $0.pathExtension == "swift" }
        #expect(files.count >= 10)
        let bare = try Regex(#"\bScrollView\s*[({]"#)
        var hits: [String] = []
        for f in files where f.lastPathComponent != "Design.swift" {
            for line in try String(contentsOf: f, encoding: .utf8).split(separator: "\n")
            where !line.trimmingCharacters(in: .whitespaces).hasPrefix("//") && line.contains(bare) {
                hits.append("\(f.lastPathComponent): \(line.trimmingCharacters(in: .whitespaces))")
            }
        }
        #expect(hits.isEmpty, "a page scrolls outside PageScroll, its glass cards ungrouped (T57): \(hits)")
        let design = try String(contentsOf: pulse.appendingPathComponent("Design.swift"), encoding: .utf8)
        let start = try #require(design.range(of: "struct PageScroll"))
        // The window ends at the next type declaration, not a character count.
        let rest = design[start.upperBound...]
        let end = try #require(rest.range(of: "\nstruct ")).lowerBound
        #expect(rest[..<end].contains("GlassEffectContainer(spacing: 0)"), "PageScroll no longer groups the glass")
    }

    /// T57 (2026-11-21): My jobs built Free up memory's suggestions and full running list every 5 s without showing
    /// either; skipping them measured 1.72–1.79 % → 1.29–1.40 % CPU the same minutes (window inactive).
    @Test func myJobsReadsNoFreeUpLists() throws {
        let pulse = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("Sources/Pulse")
        let text = try String(contentsOf: pulse.appendingPathComponent("JobsView.swift"), encoding: .utf8)
        let start = try #require(text.range(of: "struct JobsView: View"))
        let rest = text[start.upperBound...]
        let end = try #require(rest.range(of: "var body: some View")).lowerBound
        #expect(rest[..<end].contains("JobsStore(showsFreeUp: false)"), "My jobs builds Free up memory's lists again")
        let store = try #require(text.range(of: "func refresh() async"))
        let refresh = text[store.upperBound...]
        let stop = try #require(refresh.range(of: "\n    }\n")).lowerBound
        let body = refresh[..<stop]
        let guardAt = try #require(body.range(of: "guard showsFreeUp else { return true }"))
        #expect(body[..<guardAt.lowerBound].contains("candidates =") == false, "the lists are built before the guard")
    }
}

@Suite struct SparkScaleTests {
    typealias P = RingBuffer.Point

    @Test func nothingToDrawBelowTwoPointsOrOneMoment() {
        #expect(SparkScale(runs: [], maxValue: 100) == nil)
        #expect(SparkScale(runs: [[P(t: 10, v: 5)]], maxValue: 100) == nil)
        #expect(SparkScale(runs: [[P(t: 10, v: 5), P(t: 10, v: 6)]], maxValue: 100) == nil)
    }

    @Test func timeSpansEveryRunAndTheScaleIsTheMetrics() throws {
        // Two runs with a sleep between them: the strip spans from the first run's start to the last run's end.
        let runs = [[P(t: 0, v: 25), P(t: 10, v: 50)], [P(t: 30, v: 100), P(t: 40, v: 0)]]
        let s = try #require(SparkScale(runs: runs, maxValue: 100))
        #expect(s.top == 100)
        let first = s.place(runs[0][0], width: 200, height: 21)
        #expect(first.x == 0 && first.y == 21 - 0.25 * 20)
        let full = s.place(runs[1][0], width: 200, height: 21)
        #expect(full.x == 150 && full.y == 1)
        let last = s.place(runs[1][1], width: 200, height: 21)
        #expect(last.x == 200 && last.y == 21)
    }

    @Test func aValueAboveTheScaleRaisesItAndNeverLeavesTheStrip() throws {
        let s = try #require(SparkScale(runs: [[P(t: 0, v: 8), P(t: 1, v: 32)]], maxValue: 16))
        #expect(s.top == 32)
        #expect(s.place(P(t: 1, v: 64), width: 10, height: 21).y == 1)
    }

    @Test func allZeroDrawsAFlatLineAtTheFoot() throws {
        let s = try #require(SparkScale(runs: [[P(t: 0, v: 0), P(t: 5, v: 0)]], maxValue: nil))
        #expect(s.top > 0)
        #expect(s.place(P(t: 5, v: 0), width: 10, height: 21).y == 21)
    }
}
