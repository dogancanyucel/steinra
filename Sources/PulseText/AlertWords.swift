import Foundation
import PulseCore

/// Windows' memory line as a percentage, "7%": the sentences that name the rule say its own number.
public var windowsFloorText: String { percentText(Int((WinMemoryRule.availableFloor * 100).rounded())) }

/// An alert's title and body, written from its facts in the app's language when it is delivered or shown (T20). A
/// line from before T20 has no facts and keeps the English words it was saved with.
extension Alert {
    public var titleText: String { titleText(.current) }
    public var bodyText: String { bodyText(.current) }

    /// Windows says "system disk" where the Mac says "startup disk" (T51).
    public func titleText(_ system: HostSystem) -> String {
        guard let facts else { return title ?? "" }
        if kind == .selftest { return tf(.alertTestTitle, ["app": ThisApp.name]) }
        switch facts {
        case .pressure: return t(.alertPressureTitle)
        case .disk(let pct, _, _):
            return tf(system == .windows ? .alertDiskTitleWindows : .alertDiskTitle, ["percent": percentText(pct)])
        case .diskFilling(_, _, let left, _): return Self.fillingTitle(left: Double(left))
        case .jobMemory(let job, _, _): return tf(.alertJobMemoryTitle, ["job": job])
        case .jobTime(let job, _, _): return tf(.alertJobTimeTitle, ["job": job])
        case .leak(let app, _, _, _): return tf(.alertLeakTitle, ["app": appName(app)])
        case .timedJob: return t(.alertTimedJobTitle)
        case .stuckReporter(let app, _, _, _): return tf(.alertStuckTitle, ["app": app])
        case .memoryWait(let job, _, _, let waited, _): return tf(.alertMemoryWaitTitle, ["job": job, "time": Format.duration(Double(waited))])
        case .systemCrash(let c): return tf(.alertCrashTitle, ["system": system == .windows ? "Windows" : "macOS", "time": Format.moment(c.at, from: time)])  // not words: the systems' names
        }
    }

    /// Windows' pressure line names its own rule and the page file, not macOS's compressing and swapping (T51).
    public func bodyText(_ system: HostSystem) -> String {
        guard let facts else { return body ?? "" }
        let text: String
        switch facts {
        case .pressure(let secs, let biggest):
            let time = Format.duration(Double(secs))
            var parts = [system == .windows
                ? tf(.alertPressureBodyWindows, ["time": time, "floor": windowsFloorText])
                : tf(.alertPressureBody, ["time": time])]
            if let b = biggest { parts.append(tf(.alertPressureBiggest, ["group": b.group.title, "size": Format.bytes(b.bytes)])) }
            parts.append(t(.alertPressureHint))
            text = sentencesText(parts)
        case .disk(_, let free, let total):
            text = tf(.alertDiskBody, ["free": Format.diskBytes(free), "total": Format.diskBytes(total)])
        case .diskFilling(let free, let total, _, let writer):
            text = Self.fillingBody(free: free, total: total, writer: writer, system)
        case .jobMemory(_, let used, let need):
            text = tf(.alertJobMemoryBody, ["used": Format.gigabytes(used), "need": Format.gigabytes(need)])
        case .jobTime(_, let elapsed, let typical):
            text = tf(.alertJobTimeBody, ["elapsed": Format.duration(elapsed), "typical": Format.duration(typical)])
        case .leak(let app, let from, let to, let hours):
            // Nobody can quit a web page's process: closing the page ends it.
            text = tf(app.hasPrefix(Grouper.webContent + ".WebContent") ? .alertLeakBodyPage : .alertLeakBody, ["from": Format.bytes(from), "to": Format.bytes(to),
                                       "time": Format.duration(Double(hours) * 3600)])
        case .timedJob(let job, let at):
            // The day is named when it is not the day the job was set: "03:00" read on the page next week would mislead.
            text = tf(.alertTimedJobBody, ["job": job, "time": Format.moment(at, from: time)])
        case .stuckReporter(_, let percent, let minutes, let hasEnded):
            text = StuckWords.body(percent: percent, minutes: minutes, hasEnded: hasEnded == true)
        case .memoryWait(_, let startsAt, let free, _, let promised):
            text = tf(promised == true ? .alertCommitWaitBodyWindows : .alertMemoryWaitBody, ["need": Format.bytes(startsAt), "free": Format.bytes(Gate.toldFree(free, under: startsAt))])
        case .systemCrash(let c):
            // Four names fill a notice; the rest stand in `steinra status`.
            text = sentencesText([c.driver.map { tf(.alertCrashDriver, ["driver": $0]) }, c.jobs.isEmpty ? nil : tf(.alertCrashJobs, ["jobs": Format.list(Array(c.jobs.prefix(4)))])].compactMap { $0 })
        }
        return kind == .selftest ? tf(.alertTestBody, ["body": text]) : text
    }

    /// - left: until nothing is left, in seconds; whole minutes are said, and never none.
    fileprivate static func fillingTitle(left: Double) -> String { tf(.alertDiskFillingTitle, ["time": Format.minutes(Int(max(60, min(left, DiskFall.calm)) / 60))]) }

    fileprivate static func fillingBody(free: UInt64, total: UInt64, writer: DiskWriter?, _ system: HostSystem) -> String {
        let who: String? = switch writer {
        case .program(let name, let chat, let bytes): tf(.alertDiskFillingWriter, ["program": chat.map { "\(name) (\($0))" } ?? name, "size": Format.diskBytes(bytes)])
        case .nobodySeen: tf(.alertDiskFillingNobody, ["system": system == .windows ? "Windows" : "macOS"])  // not words: the systems' names
        // macOS writes swap files and gives them back; Windows makes its page file bigger, and it stays so (T318).
        case .memory(let bytes) where system == .windows: tf(.alertDiskFillingPageFile, ["size": Format.diskBytes(bytes)])
        case .memory(let bytes): tf(.alertDiskFillingMemory, ["system": "macOS", "size": Format.diskBytes(bytes)])  // not words: the system's name
        case nil: nil
        }
        return sentencesText([tf(.alertDiskBody, ["free": Format.diskBytes(free), "total": Format.diskBytes(total)]), who ?? ""])
    }
}

/// The disk fills up (T299): the notice's own words on My jobs and in the menu bar's panel, for as long as it does. Steinra tells him, and holds no job back for it
/// (owner, 2026-12-25).
public struct FillingWords: Equatable, Sendable {
    public let title: String, body: String
    public init(_ f: DiskFall.Filling, total: UInt64, writer: DiskWriter?, _ system: HostSystem = .current) {
        (title, body) = (Alert.fillingTitle(left: f.left), Alert.fillingBody(free: f.free, total: total, writer: writer, system))
    }
}
