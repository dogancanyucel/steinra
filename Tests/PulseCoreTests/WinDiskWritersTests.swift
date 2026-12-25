import Foundation
import Testing
@testable import PulseCore

/// T308 (the Mac's T299): who writes while the disk fills up, on Windows, whose count of a program's writes holds what it handed on through pipes too.
@Suite struct WinDiskWritersTests {
    static let t0 = Date(timeIntervalSince1970: 1_798_000_000)
    static func at(_ s: Double) -> Date { t0.addingTimeInterval(s) }
    static func gb(_ n: Double) -> UInt64 { UInt64((n * 1e9).rounded()) }

    static func row(_ pid: Int32, _ name: String, written: Double, read: Double = 0, started: Double = -3600) -> WinProcess {
        var p = WinProcess(pid: pid, ppid: 1, path: "C:\\x\\\(name).exe", started: at(started))
        (p.written, p.read) = (gb(written), gb(read))
        return p
    }
    /// The same programs before any of them had written or read.
    static func fresh(_ rows: [WinProcess]) -> [WinProcess] {
        rows.map { p in var p = p; (p.written, p.read) = (0, 0); return p }
    }
    /// 12 GB in the last minute: under 3 of them nobody is named.
    static let filling = DiskFall.Filling(free: gb(30), lost: gb(12), seconds: 60)

    static func who(_ now: [WinProcess], before: [WinProcess]? = nil, after seconds: Double = 60, chats: [Int32: String] = [:]) -> DiskWriter? {
        var writers = WinDiskWriters()
        writers.take(before ?? fresh(now), at: at(0))
        return writers.biggest(now, now: at(seconds), filling: filling) { pids in chats.filter { pids.contains($0.key) } }
    }

    @Test func aProgramIsCalledByItsFileAndCountsWithItsChat() {
        let now = [Self.row(1, "java", written: 4), Self.row(2, "kotlinc", written: 3), Self.row(3, "godot", written: 5)]
        #expect(Self.who(now, chats: [1: "Shop", 2: "Shop"]) == .program(name: "java", of: "Shop", bytes: Self.gb(7)))
        #expect(Self.who(now) == .program(name: "godot", of: nil, bytes: Self.gb(5)))
        #expect(Self.who([Self.row(1, "java", written: 2.9)]) == .nobodySeen)
        #expect(WinDiskWriters().biggest(now, now: Self.at(60), filling: Self.filling) { _ in [:] } == nil, "without an earlier read nobody can say")
    }

    /// The Claude app on the laptop, 28 hours after its start: "62 GB written", of which nothing lay on the disk.
    @Test func whatWentThroughAPipeWasNotWrittenToTheDisk() {
        let app = [Self.row(12940, "claude", written: 61.98, read: 2.55), Self.row(3040, "claude", written: 1.91, read: 61.82), Self.row(3700, "claude", written: 2.47, read: 6.82),
                   Self.row(3052, "claude", written: 0.89, read: 0.83)]
        #expect(Self.who(app + [Self.row(5, "godot", written: 5.5)]) == .program(name: "godot", of: nil, bytes: Self.gb(5.5)))
        // A film's frames go from the one to the other; the film itself is what lies on the disk.
        let film = [Self.row(1, "node", written: 14, read: 0.1), Self.row(2, "ffmpeg", written: 4, read: 14.03)]
        #expect(Self.who(film, chats: [1: "Film", 2: "Film"]) == .program(name: "ffmpeg", of: "Film", bytes: Self.gb(4)))
        #expect(Self.who([Self.row(1, "node", written: 14, started: 5), Self.row(2, "ffmpeg", written: 4, read: 14, started: 5)], before: []) == .program(name: "ffmpeg", of: nil, bytes: Self.gb(4)),
                "both began since the earlier read")
    }

    /// Each end of a pipe between two `tar` has read and written the same: one of them wrote it to the disk.
    @Test func ofARowOfProgramsThatPassItOnOneStays() {
        let two = [Self.row(1, "tar", written: 8, read: 8), Self.row(2, "tar", written: 8, read: 8)]
        #expect(Self.who(two) == .program(name: "tar", of: nil, bytes: Self.gb(8)))
        let three = two + [Self.row(3, "tar", written: 8, read: 8)]
        #expect(Self.who(three) == .program(name: "tar", of: nil, bytes: Self.gb(8)))
        // Each nearest to the next, and the last to the first: a ring of three, which looking at the next one alone does not show.
        let ring = [Self.row(1, "tar", written: 8, read: 8.04), Self.row(2, "tar", written: 8.02, read: 8), Self.row(3, "tar", written: 8.04, read: 8.02)]
        #expect(Self.who(ring) == .program(name: "tar", of: nil, bytes: Self.gb(8)))
    }

    @Test func aCopyAndAWriterWhoseBytesNobodyReadStay() {
        #expect(Self.who([Self.row(1, "robocopy", written: 9, read: 9)]) == .program(name: "robocopy", of: nil, bytes: Self.gb(9)), "it read them itself, from the disk")
        #expect(Self.who([Self.row(1, "blender", written: 8), Self.row(2, "python", written: 0, read: 8.1)]) == .program(name: "blender", of: nil, bytes: Self.gb(8)), "more than one in a hundred apart")
        #expect(Self.who([Self.row(1, "blender", written: 8), Self.row(2, "python", written: 0, read: 8.07)]) == nil, "it may have read the files back: nobody can say")
        #expect(Self.who((1...5).map { Self.row($0, "robocopy", written: 2.4, read: 2.4) }) == nil, "five copies side by side look like a row of pipes")
        #expect(Self.who([Self.row(1, "claude", written: 2.9), Self.row(2, "claude", written: 0, read: 2.9)]) == .nobodySeen, "too little for it, piped or not")
        #expect(Self.who([Self.row(1, "a", written: 6), Self.row(2, "b", written: 6), Self.row(3, "c", written: 0, read: 6)]) == .program(name: "b", of: nil, bytes: Self.gb(6)), "one reader read from one of them")
    }

    /// The list is held against one that is ten seconds old at least, and never much over a minute while it is read.
    @Test func theEarlierReadIsNeitherASecondNorAnHourOld() {
        func list(_ written: Double) -> [WinProcess] { [Self.row(1, "java", written: written)] }
        var writers = WinDiskWriters()
        for (s, written) in [(0.0, 0.0), (10, 9), (29, 9), (35, 10)] { writers.take(list(written), at: Self.at(s)) }
        #expect(writers.looks.map(\.at) == [Self.at(0), Self.at(35)], "half a minute apart")
        func said(_ s: Double, _ written: Double) -> DiskWriter? { writers.biggest(list(written), now: Self.at(s), filling: Self.filling) { _ in [:] } }
        #expect(said(40, 10.2) == .program(name: "java", of: nil, bytes: Self.gb(10.2)), "the one of five seconds ago is too young, and 10.2 GB are all it has written")
        #expect(said(50, 14) == .program(name: "java", of: nil, bytes: Self.gb(14)), "the one of 15 s ago says who, the one before it how much in the minute")
        writers.take(list(20), at: Self.at(70))
        #expect(writers.looks.map(\.at) == [Self.at(35), Self.at(70)])
        // One that has written for hours: 2 GB in the last ten seconds are 6 in the last fifty, and not twelve in the minute.
        var old = WinDiskWriters()
        for (s, written) in [(0.0, 100.0), (40, 104)] { old.take(list(written), at: Self.at(s)) }
        #expect(old.biggest(list(106), now: Self.at(50), filling: Self.filling) { _ in [:] } == .program(name: "java", of: nil, bytes: Self.gb(6)))
        // Set back by a minute: those that lie ahead go.
        writers.take(list(21), at: Self.at(-60))
        #expect(writers.looks.map(\.at) == [Self.at(-60)])
    }
}
