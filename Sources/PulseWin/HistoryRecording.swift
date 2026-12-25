// What History keeps on Windows (T51): the 24 h rings fed by every strip reading, and the minute log on disk, which the
// Mac keeps under Application Support and Windows under %LOCALAPPDATA%\Steinra beside the settings. Recording runs
// whether a window is open or not, as the Mac's Monitor does; the page itself is HistoryPage.swift.
import Foundation
import PulseCore
import PulseStore
import PulseWinProbes
import WinSDK

nonisolated(unsafe) var historyRecorder = WinHistoryRecorder()
/// nil only when Windows gives no LOCALAPPDATA, where the settings cannot be kept either: History's rings still fill,
/// and "Memory by kind" says nothing was recorded.
let activityStore: ActivityStore? = Settings.folder.map { ActivityStore(base: URL(fileURLWithPath: $0, isDirectory: true)) }

/// How often the minute log's groups are read: the Mac's once a minute. The read walks every process (the same walk
/// Free up memory makes), off the UI thread.
let groupReadSeconds = AlertEngine.listAge
nonisolated(unsafe) var groupReadAt: Date?
/// The last walk of any kind: while memory is red the groups alone are read between the minutes (`AlertEngine.wantsList`).
nonisolated(unsafe) var groupListedAt: Date?
nonisolated(unsafe) var prunedAt: Date?

/// What the minute's walk read: the groups, and the battery's health and cycles (nil on a PC without one, or unread).
struct MinuteReads: Sendable {
    /// nil when Windows gave no process list (T108): the minute is stored without groups, never with none running.
    var groups: [String: Double]?
    var battery: (health: Double?, cycles: Int?)?
    /// This session's processes for `StuckWatch` (T145), and when they were read; nil when Windows gave no list, and between the minutes.
    var processes: [WinProcess]?
    /// Those Windows does not open for this user: only what they wrote is asked of them (`rememberWritten`).
    var closed: [WinProcess] = []
    var readAt: Date
}

/// The minute walk's answer, handed from its thread to the next strip tick; `begin` refuses a second walk while one runs.
final class GroupInbox: @unchecked Sendable {
    private let lock = NSLock()
    private var busy = false
    private var reads: MinuteReads?

    func begin() -> Bool {
        lock.lock(); defer { lock.unlock() }
        guard !busy else { return false }
        busy = true
        return true
    }

    func finish(_ r: MinuteReads) { lock.lock(); reads = r; busy = false; lock.unlock() }

    func take() -> MinuteReads? {
        lock.lock(); defer { lock.unlock() }
        let out = reads
        reads = nil
        return out
    }
}

let groupInbox = GroupInbox()

/// The biggest group that is not Windows' own, from the last minute's walk: what the pressure alert names.
nonisolated(unsafe) var biggestGroup: GroupMemory?

/// Every strip tick (strip.swift `refresh`), after the reading.
func recordHistory(now: Date = Date()) {
    // A measuring copy reads the minute as his Steinra does (its cost is measured) and writes none of it: his writes
    // the day file, the Sunday report and the prune, once.
    let store = measuringCopy ? nil : activityStore
    let reads = groupInbox.take()
    if let groups = reads?.groups { biggestGroup = WinHistoryRecorder.biggest(groups, of: readings.total) }
    if let reads, let processes = reads.processes {
        observeStuck(processes, at: reads.readAt)
        rememberWritten(processes + reads.closed, at: reads.readAt)
    }
    if let minute = historyRecorder.add(readings, groups: reads?.groups ?? nil, battery: reads?.battery, at: now), let store {
        Task { await store.append(minute) }
    }
    // A clock set back makes the last read lie in the future: read again rather than wait for the clock to catch up.
    let isMinute = groupReadAt.map { abs(now.timeIntervalSince($0)) >= groupReadSeconds } ?? true
    if isMinute || AlertEngine.wantsList(readAt: groupListedAt, pressure: WinWarnings.pressure(readings), now: now), groupInbox.begin() {
        if isMinute { groupReadAt = now }
        groupListedAt = now
        let folder = windowsFolder
        Thread {
            let groups = RunningPrograms.read().map { WinHistoryRecorder.groupGB(WinGroups.summarize($0, windowsFolder: folder)) }
            // The battery's driver answers in well under a millisecond (an IOCTL); read with the walk, once a minute,
            // as the Mac reads its battery with every sample.
            let battery: (health: Double?, cycles: Int?)? = switch isMinute ? HealthReadings.battery() : nil {
            case .read(let percent, let cycles): (percent, cycles)
            case .absent, nil: nil
            }
            // The Mac's sampler feeds its stuck watch from the minute's process list; Windows' group walk keeps no CPU
            // time, so the same walk My jobs makes is read here too (cost: PLAN.md "T145").
            var closed: [WinProcess] = []
            let processes = isMinute ? WorkProbe.read(closed: { closed.append($0) }) : nil
            groupInbox.finish(MinuteReads(groups: groups, battery: battery, processes: processes, closed: closed, readAt: Date()))
        }.start()
    }
    if store != nil { saveSundayReportIfDue(now) }
    // The Mac's daily prune: day files past 35 days, and the alert and scan logs' old lines.
    if let store, prunedAt.map({ abs(now.timeIntervalSince($0)) >= 86_400 }) ?? true {
        prunedAt = now
        Task { await store.prune(now: now) }
    }
}
