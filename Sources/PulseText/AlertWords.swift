import Foundation
import PulseCore

/// Windows' memory line as a percentage, "4%": the sentences that name the rule say its own number.
/// - percent: nil in an alert from before T286, when it was one number for every PC.
public func windowsFloorText(_ percent: Int?) -> String { percentText(percent ?? WinMemoryRule.percent(WinMemoryRule.availableFloor)) }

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
        case .jobMemory(let job, _, _): return tf(.alertJobMemoryTitle, ["job": job])
        case .jobTime(let job, _, _): return tf(.alertJobTimeTitle, ["job": job])
        case .leak(let app, _, _, _): return tf(.alertLeakTitle, ["app": appName(app)])
        case .timedJob: return t(.alertTimedJobTitle)
        case .stuckReporter(let app, _, _): return tf(.alertStuckTitle, ["app": app])
        case .memoryWait(let job, _, _, let waited, _): return tf(.alertMemoryWaitTitle, ["job": job, "time": Format.duration(Double(waited))])
        }
    }

    /// Windows' pressure line names its own rule and the page file, not macOS's compressing and swapping (T51).
    public func bodyText(_ system: HostSystem) -> String {
        guard let facts else { return body ?? "" }
        let text: String
        switch facts {
        case .pressure(let secs, let biggest, let floor):
            let time = Format.duration(Double(secs))
            var parts = [system == .windows
                ? tf(.alertPressureBodyWindows, ["time": time, "floor": windowsFloorText(floor)])
                : tf(.alertPressureBody, ["time": time])]
            if let b = biggest { parts.append(tf(.alertPressureBiggest, ["group": b.group.title, "size": Format.bytes(b.bytes)])) }
            parts.append(t(.alertPressureHint))
            text = sentencesText(parts)
        case .disk(_, let free, let total):
            text = tf(.alertDiskBody, ["free": Format.diskBytes(free), "total": Format.diskBytes(total)])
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
        case .stuckReporter(_, let percent, let minutes):
            text = StuckWords.body(percent: percent, minutes: minutes)
        case .memoryWait(_, let startsAt, let free, _, let promised):
            text = tf(promised == true ? .alertCommitWaitBodyWindows : .alertMemoryWaitBody, ["need": Format.bytes(startsAt), "free": Format.bytes(free)])
        }
        return kind == .selftest ? tf(.alertTestBody, ["body": text]) : text
    }
}
