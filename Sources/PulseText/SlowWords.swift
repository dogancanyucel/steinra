import Foundation
import PulseCore

/// T42's answer in the app's language: the cause, then — when known — who is behind it.
extension SlowCause {
    public var text: String {
        switch self {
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
        }
    }
}
