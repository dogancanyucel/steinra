import Foundation

/// The gate's jobs as his run order on Windows goes by them (T299, the Mac's T290). One that waits in the gate's line has a place of its own there. What a job asked for inside itself goes
/// by that job's place: its suite stands still, and a step let run would work on without it; and a step sent behind its own suite would wait for the end of what waits for it.
struct WinGateOrder {
    let order: RunOrder
    let gate: GateState
    /// The processes under a job: other rows', every `steinra run` among them and what its job object holds too (`WinJobs.inside`).
    let inside: (JobKey) -> Set<Int32>

    /// The jobs of an entry in the gate's line: the one that waits itself, or what a running one has asked for and waits for.
    func waiting(_ e: RunOrder.Entry) -> [GateState.Waiting] {
        if let request = e.request { return gate.waiting.filter { $0.id == request } }
        let inside = inside(e.key)
        return gate.waiting.filter { $0.client.map(inside.contains) ?? false }
    }

    /// For the gate's look (`Gate.First`): its jobs with a place, in the order's order, and whom each waits for. A job of the gate's that stands still is named too, for the steps it asks
    /// for from now on.
    var places: (placed: [String], behind: [String: String]) {
        var placed: [String] = [], behind: [String: String] = [:]
        for e in order.entries {
            // One he cancelled, or that ended since the last look, is in no line; its own request is what the next look knows it by.
            let ids = e.request.map { [$0] } ?? waiting(e).map(\.id) + gate.running.filter { $0.pid == e.key.pid }.map(\.id)
            placed += ids
            if let ahead = order.waitsFor[e.key] { for id in ids { behind[id] = ahead } }
        }
        return (placed, behind)
    }

    /// The places, from 1, of the line's jobs that have one, for the page's "#2 waiting".
    var linePlaces: [String: Int] {
        var out: [String: Int] = [:]
        for (i, e) in order.entries.enumerated() { for w in waiting(e) where out[w.id] == nil { out[w.id] = i + 1 } }
        return out
    }

    /// The entries that cannot use the laptop now (`RunOrder.step`): short of memory or before their time in the gate's line, and one with nothing at work but such a step.
    /// - cannot: the line's jobs that cannot (`GateDesk.Look.stuck`).
    func stuck(_ cannot: Set<String>) -> Set<JobKey> {
        guard !cannot.isEmpty else { return [] }
        return Set(order.entries.filter { e in
            let line = waiting(e)
            guard !line.isEmpty, line.allSatisfy({ cannot.contains($0.id) }) else { return false }
            guard e.request == nil else { return true }
            let inside = inside(e.key)
            return !gate.running.contains { $0.pid.map { $0 != e.key.pid && inside.contains($0) } ?? false }
        }.map(\.key))
    }
}
