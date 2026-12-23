import Foundation

/// What the owner's last press on My jobs did, in one sentence above the cards. It leaves by itself (T225): "Asked x to stop. If it is still running in
/// 10 sec, Force Quit is offered." stood there half an hour after x had ended.
public struct PageNews: Sendable, Equatable {
    public let text: String
    /// The job it says was asked to stop: true until that job has ended.
    public let stops: JobKey?
    let said: ContinuousClock.Instant

    /// Time to read it; what it says of a job, that job's row says too.
    public static let lasts: TimeInterval = 60

    public init(_ text: String, stops: JobKey? = nil, said: ContinuousClock.Instant = .now) { self.text = text; self.stops = stops; self.said = said }

    /// - isStopping: whether a job asked to stop still runs.
    public func isOver(now: ContinuousClock.Instant = .now, isStopping: (JobKey) -> Bool) -> Bool {
        if let stops { return !isStopping(stops) }
        return said.duration(to: now) >= .seconds(Self.lasts)
    }
}
