import Foundation

/// What stands beside a job or a chat on Windows' My jobs, the rightmost first: its buttons, then its chips (T229). Which ones is decided here, where a test
/// reads it; the page only draws them.
public enum WinJobPiece: Hashable, Sendable {
    case stop, forceQuit, leaveRunning, addNow, pause, resume
    /// The Order button, which says the place it has, from 1 (T299).
    case order(Int?)
    /// Seconds until it joins the order by itself.
    case joins(TimeInterval)
    case waits, slowed, paused

    /// - places: what its Order button offers; nil for a row that gets no place. - waits: it stands still in the order until its turn.
    /// - offersForce: it was asked to stop and has not, for long enough.
    public static func beside(_ item: WorkItem, order: RunOrder, places: OrderPlaces?, waits: Bool, isPaused: Bool, isSlowed: Bool, offersForce: Bool, now: Date) -> [WinJobPiece] {
        var out: [WinJobPiece] = [offersForce ? .forceQuit : .stop]
        if let joins = order.joinsAt(item.key) {
            // Arrived while the order is on: it joins the end by itself unless he adds it or leaves it running.
            out += [.leaveRunning, .addNow, .joins(max(0, joins.timeIntervalSince(now).rounded(.up)))]
        } else {
            if let places { out.append(.order(places.place)) }
            // One that waits its turn stands still already; stopped by somebody else when it is its turn, it has its Resume.
            if !waits { out.append(isPaused ? .resume : .pause) }
        }
        if isSlowed { out.append(.slowed) }
        if waits { out.append(.waits) } else if isPaused { out.append(.paused) }
        return out
    }
}
