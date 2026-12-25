import Foundation

/// Who writes while the disk fills up (T308, the Mac's T299), on Windows' list. `DiskWriters` decides, told first what of a program's writes never went to a disk: Windows counts what
/// a program hands to another one through a pipe with its writes. In 28 hours one process of the Claude app had "written" 62.0 GB, of which another one of it had read 61.8
/// (2026-12-25). What a linker writes by way of a mapped file it counts with nobody's: then nobody is named.
public struct WinDiskWriters: Sendable, Equatable {
    /// The list at an earlier read: what each process had written, and had read, by then.
    struct Look: Sendable, Equatable {
        var written: DiskWriters.Before, read: [JobKey: UInt64]
        var at: Date { written.at }
        init(_ list: [WinProcess], at: Date) {
            written = .init(list.map { WinDiskWriters.row($0, written: $0.written) }, at: at)
            read = Dictionary(list.map { (JobKey(pid: $0.pid, started: $0.started), $0.read) }, uniquingKeysWith: { a, _ in a })
        }
    }

    /// Kept half a minute apart, and compared with once this old: over two seconds one burst is everything.
    static let apart: TimeInterval = 30, least: TimeInterval = 10
    /// How near what one wrote and another read must lie to be the same bytes; the app's were 0.3 % apart.
    static let same = 0.01

    private(set) var looks: [Look] = []
    public init() {}

    /// The list as it was read then, by whoever read it: the minute's walk, or a look while the disk fills up.
    public mutating func take(_ list: [WinProcess], at now: Date) {
        guard !(looks.last?.at.isWithin(Self.apart, of: now) ?? false) else { return }
        // One that lies ahead: the clock was set back.
        looks = looks.filter { $0.at < now }.suffix(1) + [Look(list, at: now)]
    }

    /// - owner: the chat each of these works for, by pid.
    public func biggest(_ list: [WinProcess], now: Date, filling: DiskFall.Filling, owner: ([Int32]) -> [Int32: String]) -> DiskWriter? {
        guard let before = looks.last(where: { now.timeIntervalSince($0.at) >= Self.least }) ?? looks.first else { return nil }
        let piped = Self.piped(list, since: before)
        func judged(without: Set<JobKey>) -> DiskWriter? {
            let rows = list.map { Self.row($0, written: without.contains(JobKey(pid: $0.pid, started: $0.started)) ? 0 : $0.written) }
            return DiskWriters.biggest(rows, before: before.written, older: looks.first { $0.at < before.at }?.written, now: now, filling: filling, name: { WinWork.displayName($0.path) }, owner: owner)
        }
        let said = judged(without: piped)
        // Files read again at once look like a pipe. "No program wrote that much" is said only where that holds with every one of them counted; else nobody can say.
        return said == .nobodySeen && !piped.isEmpty && judged(without: []) != .nobodySeen ? nil : said
    }

    private static func row(_ p: WinProcess, written: UInt64) -> ProcessRow {
        var row = ProcessRow(pid: p.pid, path: p.path, uid: 0, footprint: 0, started: p.started)
        row.written = written
        return row
    }

    /// The writers whose bytes another program has read in the same time: they went from the one to the other. Two `tar` with one pipe between them have each read and written as much,
    /// and nothing tells which end is the disk's: the second stays.
    static func piped(_ list: [WinProcess], since before: Look) -> Set<JobKey> {
        let moved = list.map { p -> (key: JobKey, wrote: UInt64, read: UInt64) in
            let key = JobKey(pid: p.pid, started: p.started), isNew = p.started.map { $0 >= before.at } == true
            func since(_ was: UInt64?, _ now: UInt64) -> UInt64 { let was = was ?? (isNew ? 0 : now); return now > was ? now - was : 0 }
            return (key, since(before.written.written[key], p.written), since(before.read[key], p.read))
        }
        let readers = moved.filter { $0.read >= DiskWriters.least }
        /// By a writer, who reads it. Never a ring.
        var reader: [JobKey: JobKey] = [:]
        func leads(_ from: JobKey, to end: JobKey) -> Bool {
            var at = reader[from]
            while let next = at, next != end { at = reader[next] }
            return at == end
        }
        for one in moved.filter({ $0.wrote >= DiskWriters.least }).sorted(by: { ($1.wrote, $0.key.pid) < ($0.wrote, $1.key.pid) }) {
            func gap(_ r: UInt64) -> UInt64 { max(r, one.wrote) - min(r, one.wrote) }
            let taken = Set(reader.values)
            reader[one.key] = readers.filter { r in
                r.key != one.key && !taken.contains(r.key) && Double(gap(r.read)) <= Self.same * Double(one.wrote) && !leads(r.key, to: one.key)
            }.min { gap($0.read) < gap($1.read) }?.key
        }
        return Set(reader.keys)
    }
}
