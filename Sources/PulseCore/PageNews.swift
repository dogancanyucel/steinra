import Foundation

/// What the owner's last press on My jobs did, in one sentence above the cards. It leaves by itself (T225): "Asked x to stop. If it is still running in
/// 10 sec, Force Quit is offered." stood there half an hour after x had ended.
public struct PageNews: Sendable, Equatable {
    public let text: String
    /// The job it says was asked to stop: true until that job has ended.
    public let stops: JobKey?
    /// The job it says waits its turn in his order, or runs on in it: true until that changes. "x waits as #2" stood for a minute over a card that showed x at work (T290).
    public struct Turn: Sendable, Equatable {
        let job: JobKey, waits: Bool
        public init(_ job: JobKey, waits: Bool) { self.job = job; self.waits = waits }
    }
    public let turn: Turn?
    let said: ContinuousClock.Instant

    /// Time to read it; what it says of a job, that job's row says too.
    public static let lasts: TimeInterval = 60

    public init(_ text: String, stops: JobKey? = nil, turn: Turn? = nil, said: ContinuousClock.Instant = .now) { self.text = text; self.stops = stops; self.turn = turn; self.said = said }

    /// - isStopping: whether a job asked to stop still runs. - isWaiting: whether a job waits its turn in his order.
    public func isOver(now: ContinuousClock.Instant = .now, isStopping: (JobKey) -> Bool, isWaiting: (JobKey) -> Bool = { _ in false }) -> Bool {
        if let stops { return !isStopping(stops) }
        if let turn, isWaiting(turn.job) != turn.waits { return true }
        return said.duration(to: now) >= .seconds(Self.lasts)
    }
}
