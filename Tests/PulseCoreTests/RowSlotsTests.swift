import Foundation
import Testing
@testable import PulseCore

/// T229: a press reaches the row it was made on, whatever happened to the list between the press and the release. A button is found by its place; what stands
/// at that place when he lets go is what is stopped, paused or cancelled.
@Suite struct RowSlotsTests {
    static let t0 = Date(timeIntervalSince1970: 1_798_000_000)

    /// The page's own way: places, then what a press at a place reaches.
    static func drawn(_ slots: inout RowSlots<String>, _ rows: [String], at s: Double) -> [Int: String] {
        Dictionary(uniqueKeysWithValues: slots.take(rows, now: t0 + s).map { ($1, $0) })
    }

    @Test func aListThatChangesUnderThePressMovesNoButton() throws {
        var slots = RowSlots<String>(capacity: 125)
        let before = Self.drawn(&slots, ["build", "render", "suite"], at: 0)
        func pressed(_ row: String) throws -> Int { try #require(before.first { $0.value == row }?.key) }
        let build = try pressed("build"), render = try pressed("render"), suite = try pressed("suite")
        // The first one ends and another begins in front of the rest; the order turns round.
        let after = Self.drawn(&slots, ["film", "suite", "render"], at: 1)
        #expect(after[render] == "render" && after[suite] == "suite")
        #expect(after[build] == nil, "a press on a job that ended reached another")
        #expect(after.values.sorted() == ["film", "render", "suite"], "each has a button")
    }

    /// The game frame's and Free up memory's way: the rows by their place, as they are now, and none for a row that has no place.
    @Test func aPressReachesTheRowAsItIsNow() throws {
        var slots = RowSlots<String>(capacity: 2)
        let first = slots.take([(name: "code", bytes: 9), (name: "edge", bytes: 8), (name: "third", bytes: 1)], by: \.name, now: Self.t0)
        let edge = try #require(first.places["edge"])
        #expect(first.rows.count == 2 && first.places["third"] == nil, "no place, so nothing to press")
        // Sorted again between the press and the release: the biggest is another one now.
        let then = slots.take([(name: "edge", bytes: 20), (name: "code", bytes: 9)], by: \.name, now: Self.t0 + 5)
        #expect(then.rows[edge]?.name == "edge" && then.rows[edge]?.bytes == 20)
        #expect(slots.take([(name: "code", bytes: 9)], by: \.name, now: Self.t0 + 6).rows[edge] == nil, "it quit: the press reaches nothing")
    }

    @Test func aRowThatComesBackHasItsOwnPlace() {
        var slots = RowSlots<String>(capacity: 125)
        let first = slots.take(["a", "b"], now: Self.t0)
        #expect(slots.take(["b"], now: Self.t0 + 5) == ["b": first["b"]!])
        #expect(slots.take(["a", "b"], now: Self.t0 + 10) == first)
    }

    /// Else each job of the day had a button of its own for good.
    @Test func aPlaceIsGivenOnOnceNoPressCanLast() {
        var slots = RowSlots<String>(capacity: 125)
        let a = slots.take(["a", "b"], now: Self.t0)["a"]
        _ = slots.take(["b"], now: Self.t0 + 1)
        #expect(slots.take(["b", "c"], now: Self.t0 + 60)["c"] == 2, "59 s after it went")
        #expect(slots.take(["b", "c", "d"], now: Self.t0 + 61)["d"] == a)
        // Shown again and gone again: counted from the last time.
        var other = RowSlots<String>(capacity: 125)
        for (s, rows) in [(0.0, ["a"]), (1, []), (50, ["a"]), (51, [])] { _ = other.take(rows, now: Self.t0 + s) }
        #expect(other.take(["b"], now: Self.t0 + 100)["b"] == 1)
    }

    @Test func aRowPastTheLastPlaceHasNone() {
        var slots = RowSlots<String>(capacity: 2)
        #expect(slots.take(["a", "b", "c"], now: Self.t0) == ["a": 0, "b": 1])
        _ = slots.take(["b"], now: Self.t0 + 1)
        #expect(slots.take(["b", "c"], now: Self.t0 + 2) == ["b": 1], "no button is better than one that was another's a second ago")
        #expect(slots.take(["b", "c"], now: Self.t0 + 61) == ["b": 1, "c": 0])
        // With the clock set back nothing is handed out early.
        _ = slots.take(["b"], now: Self.t0 + 62)
        #expect(slots.take(["b", "d"], now: Self.t0 - 9_000)["d"] == nil)
    }

    /// A day of jobs that begin and end by chance: no place is two rows' at once, nor another row's within a minute.
    @Test func noPlaceIsEverSharedWithinAMinute() {
        var slots = RowSlots<Int>(capacity: 125), chance = SystemRandomNumberGenerator()
        var rows: [Int] = [], next = 0, last: [Int: (row: Int, at: Double)] = [:], shared = 0, highest = 0
        for step in 0..<5_000 {
            let s = Double(step) * 2
            rows.removeAll { _ in Int.random(in: 0..<20, using: &chance) == 0 }
            if rows.count < 25, Bool.random(using: &chance) { rows.insert(next, at: Int.random(in: 0...rows.count, using: &chance)); next += 1 }
            let places = slots.take(rows, now: Self.t0 + s)
            if places.count != rows.count || Set(places.values).count != rows.count { shared += 1 }
            for (row, place) in places {
                if let was = last[place], was.row != row, s - was.at < 60 { shared += 1 }
                last[place] = (row, s)
                highest = max(highest, place)
            }
        }
        #expect(shared == 0)
        #expect(next > 1_000 && highest < 80, "places are given on: \(highest) for \(next) jobs")
    }
}
