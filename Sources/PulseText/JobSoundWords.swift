import Foundation
import PulseCore

extension JobSound {
    /// Its line in Settings.
    public var title: String {
        switch self {
        case .off: t(.jobSoundNone)
        case .every: t(.jobSoundEvery)
        case .minute, .fiveMinutes: tf(.jobSoundOver, ["time": Format.duration(shortest ?? 0)])
        }
    }
}

extension JobMessage {
    /// Its line in Settings.
    public var title: String {
        switch self {
        case .off: t(.jobMessageNone)
        case .failed: t(.jobMessageFailed)
        case .fiveMinutes: tf(.jobSoundOver, ["time": Format.duration(Self.long)])
        case .every: t(.jobSoundEvery)
        }
    }

    /// What the notification of one job's end says: which job, of which project, how long it ran, and that it failed.
    public static func words(_ run: JobRun) -> (title: String, body: String) {
        let project = (run.folder as NSString).lastPathComponent.trimmingCharacters(in: .whitespaces)
        return (run.hasFailed ? tf(.notifyJobFailedTitle, ["job": run.name]) : run.name, factLine([project, Format.duration(run.seconds)]))
    }
}
