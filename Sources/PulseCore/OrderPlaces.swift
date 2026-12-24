/// What the Order button of a job's row in My jobs offers (T290; owner, 2026-12-24: there was no button to take a job to the second or third place): each place it can have and behind whom
/// it stands there. Made at each read with the row, so a press does what its button said although a job has ended or begun since.
public struct OrderPlaces: Equatable, Sendable {
    public struct Choice: Equatable, Sendable, Identifiable {
        /// From 1.
        public var place: Int
        /// The job right before it there; nil at the top.
        public var after: String?
        /// What stands before it there and is not in the order yet: his press takes these in too (`RunOrder.place`).
        public var before: [RunOrder.Entry]
        public var id: Int { place }
    }

    public let job: RunOrder.Entry
    /// Its place now, from 1; nil while it has none.
    public let place: Int?
    public let choices: [Choice]
    /// Without an order there are always these to choose from, as many jobs as there are.
    public static let least = 3

    /// - others: the page's other jobs as they stand now, the first to go first (`JobCards.ranked`).
    public init(_ job: RunOrder.Entry, order: RunOrder, others: [RunOrder.Entry]) {
        self.job = job
        place = order.position(of: job.key).map { $0 + 1 }
        let held = order.entries.filter { $0.key != job.key }
        var line = held
        for other in others where other.key != job.key && !line.contains(where: { $0.key == other.key }) { line.append(other) }
        let count = min(line.count + 1, max(Self.least, held.count + 1))
        choices = (1...count).map { n in
            Choice(place: n, after: n > 1 ? line[n - 2].name : nil, before: n - 1 > held.count ? Array(line[held.count..<(n - 1)]) : [])
        }
    }
}
