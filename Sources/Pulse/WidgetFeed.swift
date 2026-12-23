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
        let gate = GateKeeper.shared.state, control = WorkControl.shared, isOld = control.readOlder(than: Self.listAge * 2)
        // An old list names what ended hours ago as running.
        let running = WidgetWords.running(gate: gate?.running ?? [], long: s?.longJobs ?? [], listed: isOld ? [] : control.listed) { control.isPaused(pid: $0) }
        let cancelled = GateKeeper.shared.cancelled
        let waiting = (gate?.waiting ?? []).filter { !cancelled.contains($0.id) }.count
        return WidgetWords.status(now: now, memory: s?.memory, diskFree: s?.disk?.free, slow: slow, running: running,
                                  waiting: waiting, known: gate != nil && !isOld)
    }

    /// My jobs' list is read by its page, the run order and a waiting job; with none of them open the widget has it read at its own
    /// quiet pace, and only while a widget of Steinra's is placed.
    static let listAge = WidgetPacing.quietGap
    private var asking = false
    private func keepListFresh() {
        guard !asking, WorkControl.shared.readOlder(than: Self.listAge) else { return }
        asking = true
        Task {
            if await !((try? WidgetCenter.shared.currentConfigurations()) ?? []).isEmpty { await WorkControl.shared.readAndObserve() }
            // Not asked again at every look where none is placed.
            try? await Task.sleep(for: .seconds(60))
            asking = false
        }
    }

    func look(_ s: Sample, slow: SlowCause) {
        guard let folder else { return }
        keepListFresh()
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
