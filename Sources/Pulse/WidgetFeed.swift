import Foundation
import os
import WidgetKit
import PulseCore
import PulseWidgetData
import PulseText

/// T48: keeps the desktop widget's file current. Monitor hands it every sample (5 s); `WidgetPacing` decides when the
/// file is written and when macOS is asked to redraw. One small file (~0.6 KB), written off the main thread.
@MainActor
final class WidgetFeed {
    static let shared = WidgetFeed()
    private init() {}

    private var pacing = WidgetPacing()
    /// nil when this build reaches no app group (ad hoc, or signed by another team): nothing is written, and the
    /// widget says to open Steinra once.
    private let folder: URL? = FileManager.default.containerURL(forSecurityApplicationGroupIdentifier: WidgetStatus.appGroup)
    private let saves = DispatchQueue(label: "widget-status", qos: .utility)
    private static let log = Logger(subsystem: ThisApp.bundleID, category: "widget")

    /// The status as it would be shown now — also "Get Mac status"'s answer, so Shortcuts and the widget never differ.
    func status(_ s: Sample?, slow: SlowCause, now: Date = Date()) -> WidgetStatus {
        let gate = GateKeeper.shared.state
        let gateJobs = (gate?.running ?? []).map { WidgetWords.Job(name: $0.name, since: $0.grantedAt, paused: $0.paused) }
        // Renders and heavy jobs the gate did not start (render-run, heavy-run) — the menu bar's job row lists them too.
        let named = Set(gateJobs.map(\.name))
        let others = (s?.longJobs ?? []).filter { !named.contains($0.name) }
            .map { WidgetWords.Job(name: $0.name, since: $0.started, paused: false) }
        let running = (gateJobs + others).sorted { ($0.since ?? .distantFuture) < ($1.since ?? .distantFuture) }
        let cancelled = GateKeeper.shared.cancelled
        let waiting = (gate?.waiting ?? []).filter { !cancelled.contains($0.id) }.count
        return WidgetWords.status(now: now, memory: s?.memory, diskFree: s?.disk?.free, slow: slow, running: running,
                                  waiting: waiting)
    }

    func look(_ s: Sample, slow: SlowCause) {
        guard let folder else { return }
        let status = status(s, slow: slow, now: s.time)
        let step = pacing.step(status, now: s.time)
        guard step != .skip else { return }
        let url = folder.appendingPathComponent(WidgetStatus.fileName)
        let reload = step == .writeAndReload
        let log = Self.log
        saves.async {
            do {
                let encoder = JSONEncoder()
                encoder.dateEncodingStrategy = .secondsSince1970
                try encoder.encode(status).write(to: url, options: .atomic)
                if reload { WidgetCenter.shared.reloadAllTimelines() }
            } catch {
                // Not shown to the owner: the widget keeps its last status and shows when that was written.
                log.error("widget status not saved: \(error.localizedDescription, privacy: .public)")
            }
        }
    }
}
