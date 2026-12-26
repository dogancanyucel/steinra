import Foundation
import Testing
@testable import PulseCore
@testable import PulseText

/// T299: what the owner is told while the disk fills up, in the notice, on My jobs and in the menu bar's panel.
@Suite struct FillingWordsTests {
    init() { English.use() }

    static func notice(left: Int, _ writer: DiskWriter?) -> Alert {
        Alert(kind: .disk, key: "filling", facts: .diskFilling(free: 30_400_000_000, total: 994_600_000_000, leftSeconds: left, writer: writer), time: Date(timeIntervalSince1970: 0))
    }

    @Test func theNoticeSaysHowSoonAndWhoWrites() {
        let a = Self.notice(left: 145, .program(name: "java", of: "Turquoise Android", bytes: 6_200_000_000))
        #expect(a.titleText(.mac) == "Disk full in about 2 min")
        #expect(a.bodyText(.mac) == "30.4 GB left of 995 GB. Clean up disk shows what can go. java (Turquoise Android) writes the most: 6.2 GB in the last minute.")
        #expect(Self.notice(left: 145, .program(name: "cp", of: nil, bytes: 900_000_000)).bodyText(.mac).hasSuffix(" cp writes the most: 900 MB in the last minute."))
    }

    /// That night it was macOS's own service, and he paused his jobs one after the other.
    @Test func whereNoJobWritesItSaysThatAPauseDoesNotHelp() {
        let a = Self.notice(left: 145, .nobodySeen)
        #expect(a.bodyText(.mac).hasSuffix("No program running now wrote that much, so pausing jobs may not stop it. macOS does not show what its own services write."))
        #expect(a.bodyText(.windows).hasSuffix("Windows does not show what its own services write."))
        #expect(Self.notice(left: 145, .memory(bytes: 9_000_000_000)).bodyText(.mac).hasSuffix("Memory is short: macOS moved 9.0 GB of it to this disk in the last minute. Ending a job gives the room back; pausing one does not."))
        #expect(Self.notice(left: 145, .memory(bytes: 3_800_000_000)).bodyText(.windows)
            .hasSuffix("Memory is short: Windows made its page file on this disk 3.8 GB larger in the last minute. Ending a job keeps it from growing further; pausing one does not."))
        #expect(Self.notice(left: 145, nil).bodyText(.mac) == "30.4 GB left of 995 GB. Clean up disk shows what can go.", "nobody could say: nothing is said")
    }

    @Test func thePageSaysWhatTheNoticeDoes() {
        let writer = DiskWriter.nobodySeen, f = DiskFall.Filling(free: 30_400_000_000, lost: 12_600_000_000, seconds: 60)
        let words = FillingWords(f, total: 994_600_000_000, writer: writer, .mac), a = Self.notice(left: Int(f.left), writer)
        #expect(words.title == a.titleText(.mac) && words.body == a.bodyText(.mac))
        // Never "0 min", and no hours of a pace that is letting go.
        #expect(FillingWords(.init(free: 0, lost: 5, seconds: 60), total: 10, writer: nil).title == "Disk full in about 1 min")
        #expect(FillingWords(.init(free: 9_000, lost: 1, seconds: 60), total: 9_999, writer: nil).title == "Disk full in about 20 min")
    }

    /// The disk is asked at every look, and who writes only while it fills up: the list of processes costs some 30 ms.
    @Test func theDiskIsReadAtEachLookAndTheListOnlyWhileItFillsUp() throws {
        let sampler = try JobsRedrawTests.source("Sources/Pulse/Sampler.swift")
        #expect(sampler.contains("        let d = system.disk()\n        fall.take(d?.free, at: now)\n        swap.take(memory?.swapUsed, at: now)\n"))
        #expect(sampler.contains("let whoWrites = fall.filling.flatMap { f in DiskWriter.swap(swap.grown, filling: f) ?? writer(f, now: now) }\n"))
        #expect(sampler.contains("disk: d, filling: fall.filling, writer: whoWrites, isClearing: system.isClearing(now: now),") && sampler.contains("            stuck = stuckWatch.observe(rows, myUID: myUID, at: now)\n            keepWritten(rows, at: now)\n"))
        #expect(sampler.contains("DiskWriters.biggest(rows, before: kept?.before, older: kept?.older, now: now,"))
        let monitor = try JobsRedrawTests.source("Sources/Pulse/Monitor.swift")
        #expect(monitor.contains("biggestGroup: biggestGroup, filling: s.filling, writer: s.writer)") && monitor.contains("case .disk: if case .diskFilling = a.facts { .jobs } else { .disk }"))
    }

    /// T311: the card says for those minutes that the number still rises, and the low disk's notice waits for them.
    @Test func theDiskCardSaysThatMacOSIsStillClearing() throws {
        #expect(try JobsRedrawTests.source("Sources/Pulse/DashboardView.swift").contains("diskCard(s?.disk, isClearing: s?.isClearing == true)"))
        #expect(try JobsRedrawTests.source("Sources/Pulse/DashboardView.swift").contains("(isClearing ? \"\\n\" + t(.cardDiskClearing) : \"\")"))
        #expect(try JobsRedrawTests.source("Sources/Pulse/Monitor.swift").contains("        input.isClearing = s.isClearing\n        for a in engine.evaluate(input, now: s.time)"))
    }
}
