import Foundation

/// Which jobs of the gate's he is told of as they end, his choice in Settings (T333; owner, 2026-12-27: told of every end without a word of what had ended).
public enum JobMessage: String, CaseIterable, Sendable {
    case off, failed, fiveMinutes, every

    public static let key = "jobMessage"  // not words: the settings' own key, which the agents' own scripts read too: once he has chosen, they are silent
    /// None unasked: 467 jobs ended on his Mac from 2026-12-24 to the morning of 2026-12-27 under one title, up to 216 a day.
    public static let standard = JobMessage.off

    /// What `fiveMinutes` calls long.
    public static let long: TimeInterval = 300

    /// The jobs he is told of, one message each. An end nobody saw is no failure.
    public func wanted(_ ended: [JobRun]) -> [JobRun] {
        ended.filter { run in
            switch self {
            case .off: false
            case .failed: run.hasFailed
            case .fiveMinutes: run.seconds >= Self.long
            case .every: true
            }
        }
    }
}

extension JobRun {
    public var hasFailed: Bool { exit.map { $0 != 0 } ?? false }
}
