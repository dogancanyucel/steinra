import AudioToolbox
import Foundation
import os
import PulseCore
import PulseProbes

/// The sound when a job of My jobs has ended (T292). macOS says when a process has ended that it was asked about, so nothing is read again and again to find out.
@MainActor final class JobBell {
    static let shared = JobBell()
    private init() {}

    /// His choice in Settings.
    static var chosen: JobSound { UserDefaults.standard.string(forKey: JobSound.key).flatMap(JobSound.init) ?? .standard }

    private var ends = JobEnds()
    private var watched: [JobKey: any DispatchSourceProcess] = [:]
    /// What macOS has said has ended and the list of processes may still hold.
    private var gone: Set<JobKey> = []
    private static let log = Logger(subsystem: ThisApp.bundleID, category: "jobs")

    /// macOS's own "Glass", played by its sound server: 1.3 ms of the processor and 0.8 MB of Steinra's own, against 23 ms and 3 MB through `NSSound` (2026-12-24).
    private static let sound: SystemSoundID = {
        var id = SystemSoundID(0), no = UInt32(0)
        guard AudioServicesCreateSystemSoundID(URL(fileURLWithPath: "/System/Library/Sounds/Glass.aiff") as CFURL, &id) == noErr else { return kSystemSoundID_UserPreferredAlert }
        // He chose it in Steinra: it does not hang on macOS's "Play user interface sound effects" too.
        AudioServicesSetProperty(kAudioServicesPropertyIsUISound, UInt32(MemoryLayout<SystemSoundID>.size), &id, UInt32(MemoryLayout<UInt32>.size), &no)
        return id
    }()

    static func ring() { AudioServicesPlaySystemSound(sound) }

    /// He stops a job himself: neither its end nor that of the script around it is heard.
    func hush() { ends.hush(at: Date()) }

    /// One look, with the list of processes just read.
    /// - isStopped: whether he asked it to stop. - again: has the list read once more in a moment.
    func look(_ jobs: [JobEnds.Job], living: Set<JobKey>, now: Date, isStopped: (JobKey) -> Bool, again: @escaping @MainActor () -> Void) {
        guard let shortest = Self.chosen.shortest else {
            for source in watched.values { source.cancel() }
            (ends, watched, gone) = (JobEnds(), [:], [])
            return
        }
        let ended = ends.look(jobs, living: living, gone: gone, shortest: shortest, now: now, isStopped: isStopped)
        gone.formIntersection(living)
        let here = Set(jobs.map(\.key)).subtracting(gone)
        for key in watched.keys where !here.contains(key) { watched.removeValue(forKey: key)?.cancel() }
        for key in here where watched[key] == nil {
            let source = DispatchSource.makeProcessSource(identifier: key.pid, eventMask: .exit, queue: .main)
            source.setEventHandler { [weak self] in
                MainActor.assumeIsolated {
                    // A process macOS does not let be watched (another user's) is told as ended at once, though it runs: its end is seen in the list. One that waits for its parent to
                    // take note of its end is no longer alive to `alive`.
                    guard let self, self.watched[key] != nil, !ProcessProbe.alive(key) else { return }
                    self.gone.insert(key)
                    again()
                }
            }
            source.activate()
            watched[key] = source
        }
        if !ended.isEmpty { Task { await tell(ended, at: now) } }
    }

    /// An agent's cancel_job or Ctrl-C ended it: the gate's record says so, and it is no job that is done.
    private func tell(_ ended: [JobEnds.Job], at now: Date) async {
        let requests = ended.compactMap(\.request)
        let wasStopped = requests.isEmpty ? false : await Task.detached(priority: .utility) {
            let files = GateFiles()
            return requests.contains { files.done($0).map { $0.stopped == true || $0.byOwner == true || $0.waitEnd != nil } ?? false }
        }.value
        guard !wasStopped else { ends.hush(at: now); return }
        Self.log.notice("sound: \(ended.count, privacy: .public) of the jobs ended")
        Self.ring()
    }
}
