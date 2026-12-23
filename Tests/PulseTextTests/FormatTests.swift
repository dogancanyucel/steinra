import Foundation
import Testing
@testable import PulseText

@Suite struct FormatTests {
    init() { English.use() }

    /// History's group card (T41): its range picker and its "of 7 days" line.
    @Test func daysAreWholeDaysInTheLanguage() {
        #expect(Format.days(7, short: true) == "7d" && Format.days(35) == "35 days" && Format.days(1) == "1 day")
        #expect(Format.days(-3) == "0 days", "a count of days is never negative")
    }

    /// The two spans the old English had ("1h 05m" in tight places, "1 h 05 min" in sentences), now written by
    /// Foundation in the app's language (T20): Turkish "1sa 5d" and "1 sa. 5 dk." (measured 2026-11-14).
    @Test func spansAreWrittenByTheLanguage() {
        #expect(Format.shortDuration(3900) == "1h 5m" && Format.shortDuration(720) == "12m" && Format.shortDuration(45) == "45s")
        #expect(Format.duration(3900) == "1 hr, 5 min" && Format.duration(720) == "12 min" && Format.duration(40) == "40 sec")
        #expect(Format.shortDuration(3900, language: .tr) == "1sa 5d")
        #expect(Format.shortDuration(-5) == "0s", "a span is never negative")
        // T150: no time at all is a dash; `Int` of it ended the app.
        for none in [Double.infinity, -.infinity, .nan, 1e300] { #expect(Format.shortDuration(none) == "—" && Format.duration(none) == "—") }
        #expect(Format.minutes(0) == "0 min" && Format.minutes(40) == "40 min" && Format.minutes(125) == "2 hr, 5 min",
                "recorded minutes never read as seconds")
    }

    /// History's axis labels (T55), written by the app's language as Swift Charts wrote them by the Mac's.
    @Test func axisLabelsAreWrittenByTheLanguage() {
        #expect(Format.axisNumber(2.5, digits: 1) == "2.5" && Format.axisNumber(2.5, digits: 1, language: .tr) == "2,5")
        #expect(Format.axisNumber(40, digits: 0) == "40")
        let date = Calendar.current.date(from: DateComponents(year: 2026, month: 11, day: 18, hour: 14, minute: 30))!
        #expect(Format.dayMonth(date) == "Nov 18" && Format.dayMonth(date, language: .tr) == "18 Kas")
        #expect(Format.clock(date).contains("30") && !Format.clock(date, minutes: false).contains("30"))
    }

    /// Two sentences in a row: a space after "." and none after Japanese or Chinese "。".
    @Test func sentencesJoinByTheirOwnEndMark() {
        #expect(sentencesText(["Build output.", "Nothing is lost."]) == "Build output. Nothing is lost.")
        #expect(sentencesText(["ビルド生成物。", "失われるものはありません。"]) == "ビルド生成物。失われるものはありません。")
        #expect(sentencesText(["构建产物。", "", "不会丢失任何内容。"]) == "构建产物。不会丢失任何内容。", "an empty part adds nothing")
    }

    @Test func sizesPercentsAndDegreesFollowTheLanguage() {
        #expect(Format.bytes(19_700_000_000) == "18.3 GB" && Format.bytes(19_700_000_000, language: .tr) == "18,3 GB")
        #expect(Format.diskBytes(214_000_000_000) == "214 GB" && Format.diskBytes(40_000_000) == "40 MB")
        #expect(Format.diskBytes(0) == "0 MB" && Format.diskBytes(212_000) == "212 kB" && Format.diskBytes(10) == "1 kB")
        // Below a megabyte the size is Foundation's own kilobytes in every language: a "<" glued in front by hand
        // read "< MB1" in Hebrew, whose "1 MB" carries a right-to-left mark (seen 2026-11-14).
        #expect(!Format.diskBytes(10, language: .he).contains("<") && Format.diskBytes(212_000, language: .fr) == "212\u{202F}ko")
        #expect(Format.diskBytes(18_200_000_000, language: .fr) == "18,2\u{202F}Go", "French writes octets, after a narrow no-break space")
        #expect(Format.percent(72) == "72%" && Format.percent(72, language: .tr) == "%72" && Format.percent(nil) == "—")
        #expect(Format.celsius(71.6) == "72°C" && Format.celsius(nil) == "—")
    }

    /// T196: the unit is picked by the value as it is written, as the disk's sizes do (T45): 1,023.6 MB stood as "1,024 MB"
    /// beside a "1.0 GB", and 99.96 GB as "100.0 GB".
    @Test func aMemorySizeChangesItsUnitWhereItsWrittenValueDoes() {
        #expect(Format.bytes(1_073_322_394) == "1.0 GB" && Format.bytes(1_072_693_248) == "1,023 MB")
        #expect(Format.bytes(107_331_232_522) == "100 GB" && Format.bytes(107_266_808_013) == "99.9 GB")
        #expect(Format.bytes(300 << 20) == "300 MB" && Format.bytes(32 << 30) == "32.0 GB" && Format.bytes(0) == "0 MB")
    }

    /// T23 (owner, 2026-11-14): the GPU's memory is a share of RAM on Apple silicon, so its line must say so — the old
    /// "13.1 GB in use" read like memory of its own, to be added to the RAM figure.
    @Test func gpuMemoryReadsAsAShareOfRAM() {
        #expect(Format.gpuMemory(14_066_018_304) == "uses 13.1 GB of RAM")
        #expect(Format.gpuMemory(579_764_224) == "uses 553 MB of RAM")
    }

    @Test func unreadGPUMemoryIsADashNotZero() {
        #expect(Format.gpuMemory(nil) == "—")
        #expect(Format.gpuMemory(0) == "uses 0 MB of RAM")
    }
}

@Suite struct DiskBytesFormatTests {
    init() { English.use() }

    @Test func smallSizesReadInMegabytesNotAsZeroGigabytes() {
        #expect(Format.diskBytes(154_000_000_000) == "154 GB")
        #expect(Format.diskBytes(12_600_000_000) == "12.6 GB")
        #expect(Format.diskBytes(1_000_000_000) == "1.0 GB")
        #expect(Format.diskBytes(576_000_000) == "576 MB")
        // The unit follows the number as written: never "1,000 MB", "1,000 kB" or "100.0 GB".
        #expect(Format.diskBytes(999_608_320) == "1.0 GB")
        #expect(Format.diskBytes(999_400_000) == "999 MB")
        #expect(Format.diskBytes(999_600) == "1 MB")
        #expect(Format.diskBytes(999_400) == "999 kB")
        #expect(Format.diskBytes(99_960_000_000) == "100 GB")
        #expect(Format.diskBytes(99_940_000_000) == "99.9 GB")
        #expect(Format.diskBytes(40_400_000) == "40 MB")
        #expect(Format.diskBytes(1_000_000) == "1 MB")
        #expect(Format.diskBytes(4_096) == "4 kB")
        #expect(Format.diskBytes(0) == "0 MB")
    }
}
