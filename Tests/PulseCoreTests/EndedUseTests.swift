import Foundation
import Testing
@testable import PulseCore

/// T281: `make -j8` read as idle in My jobs, to the gate and to the conductor while its compilers, a second or two each, filled the Mac.
@Suite struct EndedUseTests {
    static let then = Date(timeIntervalSince1970: 1_798_100_000), now = then + 5, me: UInt32 = 501
    /// Processor seconds of its own, and of what it has waited for.
    static func row(_ pid: Int32, _ ppid: Int32, _ path: String, own: Double, reaped: Double = 0, started: Double = -600) -> ProcessRow {
        var r = ProcessRow(pid: pid, path: path, uid: me, footprint: 1 << 20, ppid: ppid, cpuNanos: UInt64(own * 1e9), started: then + started)
        r.reapedNanos = UInt64(reaped * 1e9)
        return r
    }
    static let shell = [row(1, 0, "/sbin/launchd", own: 0), row(20, 1, "/Applications/Utilities/Terminal.app/Contents/MacOS/Terminal", own: 1), row(21, 20, "/bin/zsh", own: 1, reaped: 900)]
    /// A compiler that had used 1.2 s; it came to 1.5, four others lived and ended for 4 s in all, and a new one has used 0.7.
    static let before = shell + [row(30, 21, "/usr/bin/make", own: 1, reaped: 100), row(31, 30, "/usr/bin/cc", own: 1.2, started: -2)]
    static let after = shell + [row(30, 21, "/usr/bin/make", own: 1, reaped: 105.5), row(35, 30, "/usr/bin/cc", own: 0.7, started: 4)]

    static func seconds(_ before: [ProcessRow], _ after: [ProcessRow]) -> [Int32: Double] { EndedUse.since(before, at: then, now: after).mapValues { (Double($0) / 1e7).rounded() / 100 } }

    @Test func whatCameAndWentIsTheJobsOwn() throws {
        #expect(Self.seconds(Self.before, Self.after) == [30: 4.3, 35: 0.7], "without the 1.2 s that were counted while it ran")
        let previous = Dictionary(uniqueKeysWithValues: Self.before.map { ($0.pid, $0.cpuNanos) })
        func cpu(_ ended: [Int32: UInt64]) -> Double? {
            ActiveWork.find(Self.after, previous: previous, interval: 5, myUID: Self.me, now: Self.now, ended: ended, cwd: { _ in nil }).first { $0.pid == 30 }?.cpuPercent
        }
        #expect(cpu([:]) == 0, "as it stood there")
        #expect(abs(try #require(cpu(EndedUse.since(Self.before, at: Self.then, now: Self.after))) - 100) < 0.01)
        let wrapper = ActiveWork.use(under: [30], rows: Self.after, previous: previous, interval: 5, now: Self.now, ended: EndedUse.since(Self.before, at: Self.then, now: Self.after))[30]
        #expect(abs((wrapper?.cpuPercent ?? 0) - 100) < 0.01)
        // Reads that lie too far apart tell no use of now.
        #expect(ActiveWork.percent([30: 4_000_000_000], of: Self.after, interval: 60) == 0)
    }

    /// The compiler's own shell ended with it: the time went on to `make`.
    @Test func itIsTakenOffWhereItHasGone() {
        let deep = Self.shell + [Self.row(30, 21, "/usr/bin/make", own: 1, reaped: 100), Self.row(32, 30, "/bin/sh", own: 0.1, reaped: 3), Self.row(33, 32, "/usr/bin/cc", own: 2)]
        #expect(Self.seconds(deep, Self.shell + [Self.row(30, 21, "/usr/bin/make", own: 1, reaped: 105.6)]) == [30: 0.5])
        // One that nobody has waited for yet, or that was let go, is nobody's debt.
        #expect(Self.seconds(Self.before, Self.shell + [Self.row(30, 21, "/usr/bin/make", own: 1, reaped: 100)]).isEmpty)
    }

    @Test func whatNobodyReadBeforeIsNotOfNow() {
        // Hours of builds of a shell the last list did not hold, and a pid that is another program's now.
        #expect(Self.seconds(Self.shell, Self.shell + [Self.row(40, 1, "/bin/zsh", own: 9, reaped: 5000, started: -3600)]).isEmpty)
        #expect(Self.seconds([], Self.after).isEmpty)
        let reused = Self.shell + [Self.row(30, 21, "/usr/bin/make", own: 1, reaped: 101.3), Self.row(31, 21, "/usr/bin/vim", own: 0.2, started: 3)]
        #expect(Self.seconds(Self.before, reused) == [30: 0.1, 31: 0.2])
    }
}
