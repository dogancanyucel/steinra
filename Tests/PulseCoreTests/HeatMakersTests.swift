import Foundation
import Testing
@testable import PulseCore

/// T208: who uses the processor while a job waits for the machine to cool.
@Suite struct HeatMakersTests {
    static let now = Date(timeIntervalSince1970: 1_800_000_000)
    static func row(_ pid: Int32, _ path: String, seconds: Double, age: TimeInterval? = nil) -> ProcessRow {
        ProcessRow(pid: pid, path: path, uid: 501, footprint: 0, cpuNanos: UInt64(seconds * 1e9), started: age.map { now.addingTimeInterval(-$0) })
    }

    /// The case Gatherfall reported: test runners that live two seconds each are in no two lists, and were the heat.
    @Test func theBusiestProgramsAreNamedTheShortLivedOnesToo() {
        let runners = (0..<8).map { Self.row(100 + $0, "/Applications/Xcode.app/Contents/Developer/usr/bin/xctest", seconds: $0 == 3 ? 1.9 : 1.86, age: 2) }
        let rows = runners + [Self.row(1, "/opt/homebrew/bin/ffmpeg", seconds: 124.65), Self.row(2, "/opt/homebrew/bin/python3", seconds: 10.02),
                              Self.row(3, "/Applications/A.app/Contents/MacOS/A", seconds: 6), Self.row(4, "/usr/libexec/b", seconds: 101.2)]
        let before: [Int32: UInt64] = [1: 100_000_000_000, 2: 10_000_000_000, 3: 1_000_000_000, 4: 100_000_000_000]
        var asked: [Int32] = []
        let top = HeatMakers.top(rows, previous: before, interval: 5, now: Self.now) { asked.append($0); return $0 == 103 ? "/Users/o/Projects/Cairn" : "/" }
        #expect(top.map(\.name) == ["xctest", "ffmpeg", "A"] && top.map(\.count) == [8, 1, 1])
        #expect(abs(top[0].percent - 746) < 0.01 && abs(top[1].percent - 493) < 0.01, "each over its own two seconds: \(top)")
        #expect(top[0].folder == "/Users/o/Projects/Cairn" && top[1].folder == nil, "the busiest one's folder, and none for the root")
        #expect(asked == [103, 1, 3], "asked of the named ones alone")
        #expect(HeatMakers.line(top, home: "/Users/o") == "xctest ×8 746 % (from ~/Projects/Cairn), ffmpeg 493 %, A 100 %")
        #expect(HeatMakers.line([HeatMaker(name: "a\nb", count: 1, percent: 30, folder: "/x\ny")], home: "/Users/o") == "a b 30 % (from /x y)")
    }

    @Test func aFirstReadNamesNobodyAndASmallShareIsNoHeat() {
        let rows = [Self.row(1, "/opt/homebrew/bin/ffmpeg", seconds: 100, age: 60)]
        #expect(HeatMakers.top(rows, previous: [:], interval: 5, now: Self.now) { _ in nil }.isEmpty)
        #expect(HeatMakers.top(rows, previous: [1: 0], interval: 60, now: Self.now) { _ in nil }.isEmpty, "a gap says nothing of now")
        #expect(HeatMakers.top(rows, previous: [1: 99_000_000_000], interval: 5, now: Self.now) { _ in nil }.isEmpty, "20 % of one core")
        let share = HeatMakers.top(rows, previous: [1: 96_000_000_000], interval: 5, now: Self.now) { _ in nil }.first?.percent
        #expect(share.map { abs($0 - 80) < 0.01 } ?? false, "\(String(describing: share))")
    }
}
