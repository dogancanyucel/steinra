import Darwin
import Foundation
import PulseCore

/// The simulators that stand open, read off the list of programs, and their closing.
public enum SimulatorProbe {
    /// - previous, interval, now: as `Simulators.open` has them.
    public static func open(_ rows: [ProcessRow], previous: [Int32: UInt64] = [:], interval: TimeInterval = 0, now: Date = Date()) -> [OpenSimulator] {
        Simulators.open(rows, myUID: getuid(), previous: previous, interval: interval, now: now, arguments: ProcessProbe.arguments, record: record)
    }

    /// What Xcode writes in a device's folder: a small file, read at each look, since a device can be renamed.
    static func record(_ folder: String) -> (name: String, runtime: String)? {
        // Under a kilobyte. The folder is one that a process named by itself.
        guard let data = SmallFile.read(folder + "/device.plist", largest: 64 << 10),
              let said = try? PropertyListSerialization.propertyList(from: data, format: nil) as? [String: Any], let name = said["name"] as? String else { return nil }
        return (name, said["runtime"] as? String ?? "")
    }

    public enum Answer: Sendable, Equatable { case closed, atWork, refused(Refusal) }

    /// Closes the simulator he confirmed. Its question may have stood open for an hour, so what works in it is asked again, by two reads a second apart: one alone cannot tell whether
    /// an app that somebody has put in it since does anything. A later start of the same device is not the one he was asked about. What was open in it ends, as at the iPhone's own
    /// power button; its apps and their data stay.
    public static func close(_ c: Candidate, read: () -> [ProcessRow]? = { ProcessProbe.shared.read() }, wait: () -> Void = { Thread.sleep(forTimeInterval: 1) },
                             open: ([ProcessRow], [Int32: UInt64], TimeInterval) -> [OpenSimulator] = { SimulatorProbe.open($0, previous: $1, interval: $2) },
                             run: (String, [String]) -> Subprocess.Result = { Subprocess.run($0, $1, timeout: 60) }) -> Answer {
        guard let before = read() else { return .refused(.processesUnread) }
        let at = Date()
        wait()
        guard let rows = read() else { return .refused(.processesUnread) }
        let open = open(rows, Dictionary(before.map { ($0.pid, $0.cpuNanos) }, uniquingKeysWith: { a, _ in a }), Date().timeIntervalSince(at))
        guard let now = open.first(where: { $0.key == c.simulator && $0.id == c.appPath }) else {
            // It runs and does not say which it is: that is not closed.
            return rows.contains { JobKey($0) == c.simulator } ? .refused(.processesUnread) : .closed
        }
        guard now.mayClose else { return .atWork }
        let r = run("/usr/bin/xcrun", ["simctl", "--set", now.devices, "shutdown", now.udid])
        return r.succeeded ? .closed : .refused(r.failure("simctl"))
    }
}
