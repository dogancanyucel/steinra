import Foundation
import Testing
import TestSupport
@testable import PulseCore
@testable import PulseProbes

@Suite struct SimulatorProbeTests {
    @Test func aDevicesOwnRecordNamesIt() throws {
        let folder = TestFolder("simulator")
        try FileManager.default.createDirectory(at: folder.url, withIntermediateDirectories: true)
        #expect(SimulatorProbe.record(folder.path) == nil)
        let said: [String: Any] = ["name": "iPhone 18 Pro", "runtime": "com.apple.CoreSimulator.SimRuntime.iOS-27-2", "state": 3]
        try PropertyListSerialization.data(fromPropertyList: said, format: .binary, options: 0).write(to: folder.url.appendingPathComponent("device.plist"))
        #expect(try #require(SimulatorProbe.record(folder.path)) == ("iPhone 18 Pro", "com.apple.CoreSimulator.SimRuntime.iOS-27-2"))
    }

    /// Free up memory suggests what `isLeftOpen` says and nothing an agent may be about to use.
    @MainActor @Test func oneLeftOpenIsSuggested() {
        let now = Date(timeIntervalSince1970: 1_798_100_000)
        func one(_ minutes: Double) -> OpenSimulator {
            OpenSimulator(key: JobKey(pid: 100, started: now - minutes * 60), udid: "U\(minutes)", devices: "/of his", device: "iPhone 18 Pro", bytes: 2 << 30)
        }
        let found = JobsProbe.candidates(processes: [], simulators: [one(2), one(60)], now: now).filter { $0.simulator != nil }
        #expect(found == [one(60).candidate])
    }

    /// The question may stand open for an hour: a test has begun in it, an app has been put in it and works, or it was closed and opened again for somebody else.
    @Test func whatHeConfirmedIsAskedAgain() {
        let key = JobKey(pid: 100, started: Date(timeIntervalSince1970: 1_798_000_000)), later = JobKey(pid: 100, started: Date(timeIntervalSince1970: 1_798_050_000))
        func one(_ key: JobKey, _ use: OpenSimulator.Use = .empty) -> OpenSimulator { OpenSimulator(key: key, udid: "UDID", devices: "/set of his", device: "iPhone 18 Pro", use: use) }
        func root(cpu: UInt64) -> ProcessRow { ProcessRow(pid: 100, path: "/x/launchd_sim", uid: 501, footprint: 1, cpuNanos: cpu, started: Date(timeIntervalSince1970: 1_798_000_000)) }
        var ran: [[String]] = [], waits = 0, seen: [[Int32: UInt64]] = []
        /// - lists: what the two reads give.
        func close(_ now: [OpenSimulator], lists: [[ProcessRow]?] = [[], []], code: Int32 = 0, said: String = "") -> SimulatorProbe.Answer {
            var left = lists
            return SimulatorProbe.close(one(key).candidate, read: { left.removeFirst() }, wait: { waits += 1 }, open: { _, before, _ in seen.append(before); return now }) { tool, words in
                ran.append([tool] + words)
                return Subprocess.Result(outcome: .exited(code), stdout: "", stderr: said)
            }
        }
        #expect(close([one(key)], lists: [nil]) == .refused(.processesUnread) && close([one(key)], lists: [[], nil]) == .refused(.processesUnread))
        #expect(close([one(key, .atWork)]) == .atWork)
        #expect(close([one(key, .open("Cairn", isIdle: false))]) == .atWork, "an app put in it since, which works or was started within that second")
        #expect(close([one(later)]) == .closed && close([]) == .closed)
        #expect(close([], lists: [[], [root(cpu: 1)]]) == .refused(.processesUnread), "it runs and did not say which it is")
        #expect(ran.isEmpty, "nothing was closed in any of them")
        #expect(close([one(later), one(key, .open("Cairn", isIdle: true))], lists: [[root(cpu: 7)], [root(cpu: 9)]]) == .closed && ran == [["/usr/bin/xcrun", "simctl", "--set", "/set of his", "shutdown", "UDID"]])
        #expect(seen.last == [100: 7] && waits == 7, "each by two reads, but the one whose first read failed")
        #expect(close([one(key)], code: 149, said: "Unable to shutdown device") == .refused(.toolSaid("Unable to shutdown device")))
    }

    /// An app that uses the processor between the two reads is at work, one that stands there is not.
    @Test func twoReadsTellWhetherAnAppWorksInIt() {
        let folder = "/Users/o/Library/Developer/CoreSimulator/Devices/C57563FE-66A0-4315-80B2-282FB6E8A093"
        let start = Date(timeIntervalSince1970: 1_798_000_000), app = folder + "/data/Containers/Bundle/Application/X/Cairn.app/Cairn"
        func rows(_ nanos: UInt64) -> [ProcessRow] {
            [ProcessRow(pid: 100, path: "/r/launchd_sim", uid: getuid(), footprint: 1, started: start), ProcessRow(pid: 101, path: app, uid: getuid(), footprint: 1, ppid: 100, cpuNanos: nanos, started: start)]
        }
        func close(_ second: UInt64) -> SimulatorProbe.Answer {
            var left = [rows(5_000_000_000), rows(second)]
            let c = Candidate(name: "x", appPath: folder, bundleID: "", bytes: 1, isFrontmost: false, simulator: JobKey(pid: 100, started: start))
            return SimulatorProbe.close(c, read: { left.removeFirst() }, wait: {}, open: { now, before, _ in
                Simulators.open(now, myUID: getuid(), previous: before, interval: 1, now: start + 60, arguments: { _ in ["launchd_sim", folder + "/data/var/run/x.plist"] }) { _ in nil }
            }) { _, _ in Subprocess.Result(outcome: .exited(0), stdout: "", stderr: "") }
        }
        #expect(close(5_900_000_000) == .atWork && close(5_010_000_000) == .closed)
    }
}
