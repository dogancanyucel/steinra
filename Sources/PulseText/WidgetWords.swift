import Foundation
import PulseCore
import PulseWidgetData

extension PressureLevel {
    /// The pressure's name in the app's language — the menu bar, Overview and the widget say it the same way.
    public var label: String {
        switch self {
        case .normal: t(.pressureNormal)
        case .warning: t(.pressureWarning)
        case .critical: t(.pressureCritical)
        case .unknown: t(.pressureUnknown)
        }
    }
}

extension WidgetStatus.Pressure {
    /// The widget's copy of the kernel's level (`WidgetStatus.Pressure` says why it is a copy).
    public init(_ level: PressureLevel) {
        switch level {
        case .unknown: self = .unknown
        case .normal: self = .normal
        case .warning: self = .warning
        case .critical: self = .critical
        }
    }
}

/// T48: the widget's sentences, written from the facts Steinra already has, in its own language (`WidgetStatus` says
/// why the widget does not write them itself).
public enum WidgetWords {
    /// A job My jobs lists, as the widget says it.
    public struct Job: Sendable, Equatable {
        public var name: String
        public var since: Date?
        public var paused: Bool
        public init(name: String, since: Date?, paused: Bool) { self.name = name; self.since = since; self.paused = paused }
    }

    /// - memory: nil before the first reading — the widget then says "—", never "0 GB free".
    /// - diskFree: nil while the startup disk was not read.
    /// - running: the jobs running now, oldest first; waiting: how many the gate holds.
    /// - known: both the gate and the list of processes were read; until then an empty list is "—", never "no jobs".
    public static func status(now: Date, memory: MemorySnapshot?, diskFree: UInt64?, slow: SlowCause, running: [Job],
                              waiting: Int, known: Bool = true) -> WidgetStatus {
        let pressure = memory?.pressure ?? .unknown
        let free = memory.flatMap { $0.total > 0 ? MenuLabel.short($0.total > $0.used ? $0.total - $0.used : 0) : nil } ?? "—"
        let pressureText = tf(.panelPressure, ["value": pressure.label])
        var lines = running.prefix(WidgetStatus.maxJobLines).map { line($0) }
        if waiting > 0 {
            let waitLine = tf(.widgetWaiting, ["count": numberText(waiting)])
            if lines.count == WidgetStatus.maxJobLines { lines[lines.count - 1] = waitLine } else { lines.append(waitLine) }
        }
        if lines.isEmpty { lines = [known ? t(.widgetNoJobs) : "—"] }
        return WidgetStatus(
            written: now, pressure: WidgetStatus.Pressure(pressure), memoryTitle: t(.cardMemory), memoryFree: free, pressureText: pressureText,
            memoryLine: sentencesList([tf(.widgetMemoryFree, ["size": free]), pressureText]),
            diskLine: diskFree.map { tf(.widgetDiskFree, ["size": Format.diskBytes($0)]) },
            slowLine: slow.text, jobsTitle: t(.sectionJobs), jobLines: lines, writtenText: Format.clock(now),
            writtenDayText: Format.moment(now, from: .distantPast))
    }

    /// The jobs of the gate, the renders and heavy jobs outside it, and My jobs' own rows (a command in Terminal or an agent's), each once and
    /// oldest first. The rows were left out, and the widget said "No jobs running" beside a page full of them (T206).
    public static func running(gate: [GateState.Job], long: [LongJob], listed: [WorkItem], isPaused: (Int32) -> Bool) -> [Job] {
        var out = gate.map { Job(name: $0.name, since: $0.grantedAt, paused: $0.paused) }
        var names = Set(gate.map(\.name))
        let pids = Set(gate.compactMap(\.pid))
        for j in long where !names.contains(j.name) { out.append(Job(name: j.name, since: j.started, paused: j.noEstimate == .paused || isPaused(j.pid))); names.insert(j.name) }
        // By name too: a heavy-run job stands in both lists under its reservation's.
        for w in listed where w.kind.joinsOrder && !w.viaGate && !pids.contains(w.pid) && !names.contains(w.name) {
            out.append(Job(name: w.name + (w.tag.isEmpty ? "" : " · " + w.tag), since: w.started, paused: w.isPaused || isPaused(w.pid)))
        }
        return out.sorted { ($0.since ?? .distantFuture) < ($1.since ?? .distantFuture) }
    }

    /// "render-shot-12 · since 16:42", "· paused" when Steinra or its owner paused it.
    static func line(_ j: Job) -> String {
        var parts = [j.name]
        if let since = j.since { parts.append(tf(.jobsSince, ["time": Format.clock(since)])) }
        if j.paused { parts.append(t(.workPaused)) }
        return factLine(parts)
    }

    /// The memory line's two parts: "Free 12.3 GB · Pressure Normal".
    static func sentencesList(_ parts: [String]) -> String { factLine(parts) }

    /// "Get Mac status"'s answer in Shortcuts: the medium widget's lines, one per line, so an automation can show or
    /// speak it as it is.
    public static func summary(_ s: WidgetStatus) -> String {
        ([tf(.widgetSummaryLine, ["title": s.memoryTitle, "value": s.memoryLine])] + (s.diskLine.map { [$0] } ?? [])
            + [s.slowLine] + [tf(.widgetSummaryLine, ["title": s.jobsTitle, "value": s.jobLines.joined(separator: "; ")])])
            .joined(separator: "\n")
    }
}
