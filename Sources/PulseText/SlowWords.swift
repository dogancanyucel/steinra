import Foundation
import PulseCore

/// T42's answer in the app's language: the cause, then — when known — who is behind it.
extension SlowCause {
    public var text: String {
        switch self {
        case .stuckReporter(let s):
            // The title is a heading without a full stop: joined as "<title>: <body>" in the language's typography.
            return labelledText(tf(.alertStuckTitle, ["app": s.name]), StuckWords.body(percent: s.percent, since: s.since, hasEnded: s.hasEnded))
        case .memoryFull(let biggest):
            var parts = [t(.whyMemoryFull)]
            if let b = biggest { parts.append(tf(.alertPressureBiggest, ["group": b.group.title, "size": Format.bytes(b.bytes)])) }
            return sentencesText(parts)
        case .hot(let top):
            return sentencesText([t(.whyHot)] + Self.topLine(top))
        case .diskFull(let pct):
            return tf(.whyDiskFull, ["percent": percentText(pct)])
        case .memoryTight(let swap):
            return tf(.whyMemoryTight, ["size": Format.bytes(swap)])
        case .spotlight(let pct):
            return tf(.whySpotlight, ["percent": Format.percent(pct)])
        case .cpuBusy(let total, let top):
            return sentencesText([tf(.whyCPUBusy, ["percent": Format.percent(total)])] + Self.topLine(top))
        case .gpuBusy(let pct):
            return tf(.whyGPUBusy, ["percent": Format.percent(pct)])
        case .nothingFound:
            return tf(.whyNothing, ["app": ThisApp.name])
        case .notKnown:
            return tf(.whyNotKnown, ["app": ThisApp.name])
        }
    }

    private static func topLine(_ top: AppCPU?) -> [String] {
        top.map { [tf(.whyTopApp, ["app": appName($0.name), "percent": Format.percent($0.percent)])] } ?? []
    }
}

extension SlowAction {
    /// The button's title: the page it opens, by that page's own name, or Quit with the app's name.
    public var title: String {
        switch self {
        case .freeMemory: t(.sectionOptimize)
        case .cleanDisk: t(.sectionDisk)
        case .myJobs: t(.sectionJobs)
        case .quit(let name, _): tf(.commonQuitApp, ["app": appName(name)])
        case .quitStuck(let s): tf(.commonQuitApp, ["app": s.name])
        }
    }
}

/// A stuck crash reporter's sentence (`StuckWatch`): its share of one core and how long it has held it, said the same
/// in the notification, the alert list, "Why is it slow?" and the confirmation before quitting it.
/// - hasEnded: it is no reporter: the program itself has ended and not gone (T343).
public enum StuckWords {
    public static func body(percent: Int, minutes: Int, hasEnded: Bool = false) -> String {
        tf(hasEnded ? .alertStuckEndedBody : .alertStuckBody, ["percent": percentText(percent), "time": Format.duration(Double(minutes) * 60)])
    }

    public static func body(percent: Int, since: Date, hasEnded: Bool = false, now: Date = Date()) -> String {
        body(percent: percent, minutes: Int(now.timeIntervalSince(since) / 60), hasEnded: hasEnded)
    }
}

/// What Windows' "Why is it slow?" card on Overview names (T145): the Mac's `WhySlow.diagnose` order on Windows' facts -
/// red memory first, then a stuck crash reporter (it is often what keeps the processor busy, and quitting it is the cure),
/// then the strip's other reasons. nil: the card is not drawn.
public enum WinSlowCause: Sendable, Equatable {
    case warning(WarningReason)
    case stuck(StuckFinding)

    public static func pick(warnings: [WarningReason], stuck: StuckFinding?) -> WinSlowCause? {
        if warnings.contains(.pressure) { return .warning(.pressure) }
        if let stuck { return .stuck(stuck) }
        return warnings.first.map { .warning($0) }
    }
}
