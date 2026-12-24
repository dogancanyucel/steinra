import Darwin
import Foundation
import PulseCore
import PulseStore

/// What a killed or crashed Steinra held is given back the moment it is gone, by the watcher that stands beside it (`steinra keep-up`, T275). Only the next start did that: after
/// Activity Monitor's Force Quit a job he had paused stood still for good, its Terminal tab with it, and one the conductor had slowed ran on slowed.
public enum LeftPaused {
    /// By the lists Steinra keeps for its own next start (`WorkControl.recoverAfterCrash`), which finds them empty then and wakes nothing he has stopped himself since.
    /// - support: Steinra's own folder.
    /// - returns: how many processes run again, and how many are back at full speed.
    @discardableResult public static func giveBack(in support: URL = StoredJSON<[JobKey]>.supportURL("")) -> (woken: Int, sped: Int) {
        let held = StoredJSON<[JobKey]>(url: support.appendingPathComponent("held.json"), fresh: []), slow = StoredJSON<[JobKey]>(url: support.appendingPathComponent("slowed.json"), fresh: [])
        var woken = 0, sped = 0
        // A list that cannot be read is left for the start, which sets a broken one aside.
        if case .ok(let keys) = held.load(), !keys.isEmpty {
            woken = ProcessControl.send(.resume, to: keys).count
            try? held.save([])
        }
        if case .ok(let keys) = slow.load(), !keys.isEmpty {
            sped = ProcessControl.background(false, keys + startedSince(by: keys)).count
            try? slow.save([])
        }
        return (woken, sped)
    }

    /// What slowed processes have started since the list was written is born slowed, and is on no list.
    private static func startedSince(by keys: [JobKey]) -> [JobKey] {
        guard let rows = ProcessProbe.shared.read(includeUnreadable: true) else { return [] }
        let known = Set(keys), under = keys.filter(ProcessProbe.alive).flatMap { ProcessTree.everything(under: $0.pid, rows: rows, myUID: getuid()) }.map(JobKey.init)
        let apart = ProcessTree.leftBehind(rows, groups: ProcessTree.groups(of: known, rows: rows), since: nil, myUID: getuid(), launchdSays: LaunchdProbe.shared.says)
        return Array(Set(under + apart).subtracting(known))
    }
}
