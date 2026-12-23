import Foundation
import Testing
@testable import PulseCore

/// F2 (2026-12-20): fit-check measured the Weekly report only as the machine's own week held it, so a disk category or
/// a note that week lacked was never drawn (Khmer's developer caches title, Malayalam's "Saved to" line). The samples
/// must hold every case the page draws differently, as Windows records them.
@Suite struct ReportSamplesTests {
    let now = Date(timeIntervalSince1970: 1_800_000_000)
    let groups = WinGroups.recorded
    let categories = WinDiskCategory.allCases.map(\.rawValue)
    var reports: [WeeklyReport] { ReportSamples.reports(now: now, groups: groups, categories: categories) }

    @Test func everyCategoryIsAmongAScansFiveDrawn() {
        // The disk card's own order: biggest first, then by key; five drawn.
        let drawn = reports.compactMap(\.disk.lastScan).flatMap { scan in
            scan.bytes.sorted { $0.value != $1.value ? $0.value > $1.value : $0.key < $1.key }.prefix(5).map(\.key)
        }
        #expect(Set(drawn) == Set(categories))
        let growth = reports.flatMap(\.disk.scanGrowth.values)
        #expect(growth.contains { $0 > 0 } && growth.contains { $0 < 0 }, "a category's growth one way only")
    }

    @Test func everyGroupIsDrawnAndEachLeadsAnIdea() {
        #expect(Set(reports.flatMap { $0.groups.prefix(6).map(\.group) }) == Set(groups))
        let closed = Set(reports.flatMap(\.ideas).compactMap { idea -> AppGroup? in
            if case .closeGroup(let g, _, _, _, let alerts) = idea.kind, alerts > 0 { return g } else { return nil }
        })
        #expect(closed == Set(groups.filter { $0 != .system }), "a group's idea, with its alerts line, is never drawn")
    }

    @Test func everyNoteAndEmptyIdeasWordingIsHeld() {
        let notes = reports.flatMap(\.notes)
        for note: WeeklyReport.Note in [.noScan(unreadable: true), .noScan(unreadable: false)] {
            #expect(notes.contains(note), "no sample holds \(note)")
        }
        #expect(notes.contains { if case .unreadableLines = $0 { true } else { false } })
        #expect(notes.contains { if case .fewHoursRecorded = $0 { true } else { false } })
        let empty = reports.filter(\.ideas.isEmpty)
        #expect(empty.contains { !$0.memoryJudged }, "no idea yet: never drawn")
        #expect(empty.contains { $0.memoryJudged && $0.recordedPeriod == .thisWeek }, "no idea this week: never drawn")
        #expect(empty.contains { r in if case .recorded = r.recordedPeriod { r.memoryJudged } else { false } })
    }

    @Test func everyIdeaAndPeriodWordingIsHeld() {
        let kinds = reports.flatMap(\.ideas).map(\.kind)
        #expect(kinds.contains(.scanDisk))
        let cleans = kinds.compactMap { kind -> (growth: WeeklyReport.Period?, free: Double?)? in
            if case .cleanCaches(_, _, let growth, let free) = kind { return (growth, free) } else { return nil }
        }
        #expect(cleans.contains { $0.growth == .thisWeek && $0.free != nil })
        #expect(cleans.contains { if case .overTheLast = $0.growth { true } else { false } })
        #expect(cleans.contains { $0.growth == nil && $0.free == nil }, "the unread disk's counter is never drawn")
        #expect(reports.contains { $0.diskGrowthPeriod == .thisWeek })
        #expect(reports.contains { if case .overTheLast = $0.diskGrowthPeriod { true } else { false } })
        let batteries = reports.compactMap { r in r.battery.map { (counts: $0.firstCycles != nil, period: r.batteryPeriod) } }
        for counts in [true, false] {
            #expect(batteries.contains { $0.counts == counts && $0.period == .thisWeek })
            #expect(batteries.contains { b in if case .overTheLast = b.period { b.counts == counts } else { false } })
        }
        #expect(reports.contains { ($0.heat?.hotMinutes ?? 0) > 0 })
    }

    @Test func oneAlertOfEachKind() {
        #expect(ReportSamples.alerts(now: now, name: "x").map(\.kind) == AlertKind.allCases)
    }
}
