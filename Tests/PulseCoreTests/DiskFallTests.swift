import Foundation
import Testing
@testable import PulseCore

/// T299: on 2026-12-25 from 03:02:30 the owner's SSD went from 43 GB free to 0.13 in six minutes and was back at 44 two minutes later.
@Suite struct DiskFallTests {
    static let t0 = Date(timeIntervalSince1970: 1_798_164_150)
    static func at(_ s: Double) -> Date { t0.addingTimeInterval(s) }
    static func gb(_ v: Double) -> UInt64 { UInt64(max(0, v) * 1e9) }

    /// Looks every 5 s; `free` in GB by the second.
    static func looks(_ seconds: Int, every: Double = 5, into fall: DiskFall = DiskFall(), from: Double = 0, _ free: (Double) -> Double) -> (DiskFall, first: Double?) {
        var fall = fall, first: Double?
        for s in stride(from: from, through: from + Double(seconds), by: every) {
            fall.take(gb(free(s)), at: at(s))
            if fall.filling != nil, first == nil { first = s }
        }
        return (fall, first)
    }

    @Test func thatNightIsToldOfWithMostOfTheRoomLeft() throws {
        // 12.6 GB a minute, as measured between 03:03 and 03:06.
        let (fall, first) = Self.looks(60) { 43 - 0.21 * $0 }
        #expect(first == 30)
        let f = try #require(fall.filling)
        #expect(abs(f.pace - 0.21e9) < 1e6 && f.seconds == 60 && abs(Double(f.lost) - 12.6e9) < 1e8)
        #expect((140...150).contains(f.left), "30.4 GB at 0.21 GB a second: \(f.left)")
        // The preview open: a look every 2 s.
        #expect((30...34).contains(Self.looks(60, every: 2) { 43 - 0.21 * $0 }.first ?? 0))
    }

    /// T308: the calm before it counted in the first minute, and the notice, which is sent once, promised up to twice the time there was.
    @Test func theCalmBeforeAFallIsNotInItsPace() throws {
        func left(_ second: Int, every: Double, _ free: (Double) -> Double) -> TimeInterval? { Self.looks(60 + second, every: every, from: -60, free).0.filling?.left }
        let steady = { (s: Double) in 43 - 0.21 * max(0, s) }
        for every in [2.0, 5.0] {
            let first = try #require(Self.looks(120, every: every, from: -60, steady).first)
            #expect((15...30).contains(first))
            for second in [Int(first), 30, 40, 50, 60, 90] {
                let there = steady(Double(second)) / 0.21, said = try #require(left(second, every: every, steady), "\(second) s")
                #expect(abs(said - there) <= 0.06 * there, "\(second) s into it, a look every \(every) s: \(said) said, \(there) there")
            }
        }
        // What goes in bursts is told by the whole of it since it began, not by the last burst.
        let bursts = { (s: Double) in 43 - 2.1 * max(0, (s / 10).rounded(.down)) }
        let there = bursts(40) / 0.21, said = try #require(left(40, every: 2, bursts))
        #expect(abs(said - there) <= 0.25 * there, "\(said) said, \(there) there")
    }

    @Test func oneBigCopyIsNoFall() {
        #expect(Self.looks(300) { 45 - min($0, 10) * 0.6 }.first == nil, "6 GB in ten seconds, and it had ended")
        #expect(Self.looks(300) { 45 - min($0, 10) * 0.6 - max(0, $0 - 10) * 0.01 }.first == nil, "and a log goes on being written after it")
        #expect(Self.looks(300) { 200 - 0.2 * $0 }.first == nil, "12 GB a minute with room for a quarter of an hour")
        #expect(Self.looks(300) { 45 - 0.02 * $0 }.first == nil, "a build's 1.2 GB a minute")
        #expect(Self.looks(120) { 5 - 0.04 * $0 }.first == nil, "2.4 GB a minute is a build's too: the last line tells of a disk that small")
        #expect(Self.looks(300) { 45 + 0.2 * $0 }.first == nil, "room comes back")
    }

    @Test func itIsOverWhenNothingMoreGoesOrTheRoomIsBack() {
        let (falling, _) = Self.looks(60) { 43 - 0.21 * $0 }
        // It stops: said until the last minute has little in it, then no more.
        let (stopped, _) = Self.looks(60, into: falling, from: 65) { _ in 30 }
        #expect(stopped.filling == nil)
        var back = falling
        back.take(Self.gb(44), at: Self.at(65))
        #expect(back.filling == nil, "44 GB, more than a minute ago")
        // A breath between two archives it writes is no end.
        var breath = falling
        breath.take(Self.gb(30.4), at: Self.at(65))
        #expect(breath.filling != nil)
        // Full: nothing is left, and that is no fault of the arithmetic.
        let (full, _) = Self.looks(240) { 43 - 0.21 * $0 }
        #expect(full.filling?.free == 0 && full.filling?.left == 0)
    }

    @Test func aSleepAClockSetBackAndAFailedReadTellNothing() {
        let (falling, _) = Self.looks(60) { 43 - 0.21 * $0 }
        var slept = falling
        slept.take(Self.gb(10), at: Self.at(3600))
        #expect(slept.filling == nil, "what went while it slept went at no pace anyone knows")
        var back = falling
        back.take(Self.gb(29), at: Self.at(-600))
        #expect(back.filling == nil)
        #expect(Self.looks(60, into: back, from: -595) { 29 - 0.21 * ($0 + 600) }.first != nil, "and it counts from there")
        var unread = falling
        unread.take(nil, at: Self.at(65))
        #expect(unread == falling)
    }

    // MARK: who writes

    static func row(_ pid: Int32, _ path: String, written gb: Double, started: Double = -3600) -> ProcessRow {
        var r = ProcessRow(pid: pid, path: path, uid: 501, footprint: 1 << 20, started: at(started))
        r.written = Self.gb(gb)
        return r
    }
    static let filling = DiskFall.Filling(free: gb(30), lost: gb(12), seconds: 60)
    static func who(_ rows: [ProcessRow], before: [ProcessRow]?, after seconds: Double = 60, chats: [Int32: String] = [:]) -> DiskWriter? {
        DiskWriters.biggest(rows, before: before.map { .init($0, at: at(0)) }, now: at(seconds), filling: filling, name: { String($0.path.lastPathPart) },
                            owner: { pids in chats.filter { pids.contains($0.key) } })
    }

    @Test func aChatsProgramsCountTogether() {
        let before = [Self.row(1, "/bin/java", written: 100), Self.row(2, "/bin/kotlinc", written: 1), Self.row(3, "/bin/godot", written: 7)]
        let now = [Self.row(1, "/bin/java", written: 104), Self.row(2, "/bin/kotlinc", written: 4), Self.row(3, "/bin/godot", written: 12)]
        #expect(Self.who(now, before: before, chats: [1: "Shop", 2: "Shop"]) == .program(name: "java", of: "Shop", bytes: Self.gb(7)), "seven together against five")
        #expect(Self.who(now, before: before) == .program(name: "godot", of: nil, bytes: Self.gb(5)))
        // Measured over half the time: twice the pace, said for the minute the fall is told in.
        #expect(Self.who(now, before: before, after: 30) == .program(name: "godot", of: nil, bytes: Self.gb(10)))
    }

    @Test func whatNobodySeenWroteIsNotPutOnAJob() {
        let before = [Self.row(1, "/bin/java", written: 100)]
        #expect(Self.who([Self.row(1, "/bin/java", written: 102.9)], before: before) == .nobodySeen, "under a quarter of 12 GB")
        #expect(Self.who([Self.row(1, "/bin/java", written: 103.1)], before: before) == .program(name: "java", of: nil, bytes: Self.gb(3.1)))
        #expect(Self.who([], before: before) == .nobodySeen)
        #expect(Self.who([Self.row(1, "/bin/java", written: 150)], before: nil) == nil, "without an earlier read nobody can say")
        #expect(Self.who([Self.row(1, "/bin/java", written: 150)], before: before, after: 0) == nil)
    }

    @Test func onlyWhatWasWrittenSinceCounts() {
        let before = [Self.row(1, "/bin/java", written: 100)]
        #expect(Self.who([Self.row(4, "/bin/cp", written: 9, started: 20)], before: before) == .program(name: "cp", of: nil, bytes: Self.gb(9)), "it began since")
        #expect(Self.who([Self.row(4, "/bin/cp", written: 900, started: -50)], before: before) == .nobodySeen, "it wrote before, nobody knows how much of it since")
        #expect(Self.who([Self.row(1, "/bin/cp", written: 8, started: 30)], before: before) == .program(name: "cp", of: nil, bytes: Self.gb(8)), "another program with a used number")
    }

    /// T308: 26 s of a program that had begun 43 s before were stretched over the minute: "17.5 GB in the last minute", and it had written 12.5.
    @Test func noMoreIsSaidThanWasWrittenInTheLastMinute() {
        /// - before, older: when they were read and what the program had written by then; nil when it was not there. - began: seconds before now.
        func minute(_ written: Double, began: Double = 3600, before: (at: Double, gb: Double?), older: (at: Double, gb: Double?)? = nil) -> Double {
            func look(_ l: (at: Double, gb: Double?)) -> DiskWriters.Before { .init(l.gb.map { [Self.row(1, "/bin/cp", written: $0, started: -began)] } ?? [], at: Self.at(-l.at)) }
            return DiskWriters.lastMinute(Self.row(1, "/bin/cp", written: written, started: -began), now: Self.at(0), before: look(before), older: older.map(look)) / 1e9
        }
        func near(_ a: Double, _ b: Double) -> Bool { abs(a - b) < 0.001 }
        #expect(near(minute(12.5, began: 43, before: (26.7, 4.7), older: (86.7, nil)), 12.5), "as that morning")
        #expect(near(minute(6, began: 20, before: (26.7, nil)), 6), "it began since")
        #expect(near(minute(20, before: (30, 14), older: (90, 8)), 6 + 3), "six in the last half minute, and half of the six before it")
        #expect(near(minute(20, before: (15, 16), older: (50, 9)), 11), "what it wrote ten seconds earlier nobody saw")
        #expect(near(minute(20, before: (90, 11)), 6) && near(minute(20, before: (90, 11), older: (120, 11)), 6), "a read older than the minute")
        #expect(near(minute(100, before: (15, 96)), 16), "one young read: the pace since")
        #expect(near(minute(5, before: (15, 1)), 5), "and never more than it has written in its life")
        #expect(near(minute(100, before: (15, 96), older: (50, nil)), 16), "not in the older list, although it ran: nobody knows")
    }

    /// The minute's read may be older than the fall. Three that write alike are each held against what went since it began, and not against a pace the time before it had halved for them alone.
    @Test func whoWritesIsHeldAgainstWhatWentSinceTheFallBegan() {
        let now = (1...3).map { Self.row(Int32($0), "/bin/w\($0)", written: 2) }, before = now.map { r in var r = r; r.written = 0; return r }
        let fall = DiskFall.Filling(free: Self.gb(30), lost: Self.gb(6), seconds: 30)
        let said = DiskWriters.biggest(now, before: .init(before, at: Self.at(0)), now: Self.at(60), filling: fall, name: { String($0.path.lastPathPart) }, owner: { _ in [:] })
        #expect(said == .program(name: "w1", of: nil, bytes: Self.gb(2)))
    }
}

/// T319: the Mac held who writes against one read, made anew every half minute: the look right after it compared over two seconds and could name another program.
@Suite struct EarlierLooksTests {
    private static let t0 = Date(timeIntervalSince1970: 1_798_000_000)
    private static func kept(_ times: [Double]) -> [Double] {
        times.reduce(into: []) { kept, t in kept = EarlierLooks.with(kept, at: t0 + t, time: { t0 + $0 }) { t } }
    }
    @Test func twoReadsHalfAMinuteApartAreKept() {
        #expect(Self.kept([0, 2, 29]) == [0] && Self.kept([0, 2, 29, 31, 40]) == [0, 31] && Self.kept([0, 31, 62]) == [31, 62])
        #expect(Self.kept([100, 0]) == [0], "the clock was set back")
    }
    @Test func theNewestOfTenSecondsIsComparedWith() throws {
        func pair(_ looks: [Double], at now: Double) -> [Double?]? { EarlierLooks.pair(looks, now: Self.t0 + now) { Self.t0 + $0 }.map { [$0.before, $0.older] } }
        #expect(pair([0, 31], at: 33) == [0, nil] && pair([0, 31], at: 41) == [31, 0] && pair([31], at: 33) == [31, nil] && pair([], at: 33) == nil)
    }
}
