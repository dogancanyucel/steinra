import Foundation

/// What stands beside a job or a chat on Windows' My jobs, the rightmost first: its buttons, then its chips (T229). Which ones is decided here, where a test
/// reads it; the page only draws them.
public enum WinJobPiece: Hashable, Sendable {
    case stop, forceQuit, leaveRunning, addNow, startOrder, addToOrder, pause, resume
    /// Seconds until it joins the order by itself.
    case joins(TimeInterval)
    case firstInOrder, runningInOrder, place(Int)
    case slowed, paused

    /// - offersForce: it was asked to stop and has not, for long enough.
    public static func beside(_ item: WorkItem, order: RunOrder, isPaused: Bool, isSlowed: Bool, offersForce: Bool, now: Date) -> [WinJobPiece] {
        var out: [WinJobPiece] = [offersForce ? .forceQuit : .stop]
        let position = order.position(of: item.key)
        if let joins = order.joinsAt(item.key) {
            // Arrived while the order is on: it joins the end by itself unless he adds it or leaves it running.
            out += [.leaveRunning, .addNow, .joins(max(0, joins.timeIntervalSince(now).rounded(.up)))]
        } else {
            if item.joinsOrder, position == nil { out.append(order.isOn ? .addToOrder : .startOrder) }
            out.append(isPaused ? .resume : .pause)
        }
        if let position { out.append(position == 0 ? .firstInOrder : order.isRunning(item.key) ? .runningInOrder : .place(position + 1)) }
        if isSlowed { out.append(.slowed) }
        if isPaused { out.append(.paused) }
        return out
    }
}
