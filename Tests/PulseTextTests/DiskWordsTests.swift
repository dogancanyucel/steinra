import Foundation
import Testing
@testable import PulseCore
@testable import PulseText

/// The Clean up disk page's words where a number or a list can hide what is about to happen.
@Suite(.serialized) struct DiskWordsTests {
    init() { English.use() }

    @Test func aShortPermanentListNamesEveryItem() {
        #expect(DiskWords.permanentList(["a", "b"]) == "• a\n• b")
        #expect(DiskWords.permanentList((1...8).map(String.init)).components(separatedBy: "\n").count == 8)
    }

    /// T136: the second question names each row in use with why, and leaves the rest out.
    @Test func theInUseListNamesWhyEachRowIsInUse() {
        let now = Date()
        func row(_ t: String, _ f: DiskUseFact?) -> DiskItem {
            DiskItem(category: .libraryCaches, target: t, label: .plain(t), paths: [t], bytes: 1, ticked: true, use: DiskUse(f, now: now))
        }
        let list = DiskWords.inUseList([row("Google", .running("Google Chrome")), row("Old", .used(now.addingTimeInterval(-90 * 86_400))),
                                         row("Odd", nil), row("Gradle", .used(now.addingTimeInterval(-86_400)))])
        #expect(list == "• Google: Google Chrome is running now\n• Gradle: " + DiskUse(.used(now.addingTimeInterval(-86_400)), now: now).text)
    }

    /// "Tick all" on 36 simulators: the dialog must say 36, not show 8 and erase 36.
    @Test func aLongPermanentListSaysHowManyInAll() {
        let lines = DiskWords.permanentList((1...36).map { "Sim \($0)" }).components(separatedBy: "\n")
        #expect(lines.first == "Items: 36")
        #expect(lines.dropFirst().prefix(8) == ArraySlice((1...8).map { "• Sim \($0)" }))
        #expect(lines.last == "• …")
        #expect(lines.count == 10)
    }

    @Test func theOldFileWordsCarryTheirNumbersAndMacOSsFolderNames() {
        #expect(Format.months(3) == "3 months")
        #expect(Format.months(12, language: .tr).split(whereSeparator: \.isWhitespace) == ["12", "ay"], "Foundation puts a no-break space between")
        #expect(DiskLabel.oldFile(path: "~/Downloads/a.iso").text == "~/Downloads/a.iso")
        #expect(DiskUse(.opened(Date(timeIntervalSince1970: 1_741_000_000)), now: Date()).text
                == "Untouched since " + Format.day(Date(timeIntervalSince1970: 1_741_000_000)))
        #expect(DiskLabel.huggingFaceUnused(9).text == "Shared model files no model uses any more: 9")
        let quick = DiskNote.oldFiles(.quick).text
        #expect(quick.hasPrefix("Quick scan: ") && quick.hasSuffix("files not opened for 3 months."))
        for f in ["Downloads", "Desktop", "Documents", "Movies"] {
            #expect(quick.contains(FileManager.default.displayName(atPath: NSHomeDirectory() + "/" + f)), "\(f)")
        }
        // T130 (owner 2026-12-13): the deep scan has no age limit, and its section says so.
        let deep = DiskNote.oldFiles(.deep).text
        #expect(deep.hasSuffix("every file of 500 MB or more, old or not.") && !deep.contains("month"))
        #expect(DiskCategory.oldFiles.title(.deep) == "Large files" && DiskCategory.oldFiles.title(.quick) == DiskCategory.oldFiles.title)
        #expect(!DiskCategory.oldFiles.what(.deep).contains("month") && DiskCategory.oldFiles.what(.deep).contains("500 MB"))
        #expect(DiskCategory.pip.title(.deep) == DiskCategory.pip.title, "only the old-files section follows the scan")
        #expect(DiskCategory.oldFiles.what.contains(Format.diskBytes(500_000_000)))
        #expect(!DiskUseRules.ticked(.oldFiles, DiskUse(.opened(.distantPast), now: Date())) && !DiskCategory.oldFiles.permanent)
    }

    /// T73: the chip names the owner's band, not the day count; the split leaves out a side with no row.
    @Test func theUseChipNamesItsBandAndTheSplitItsSides() {
        let now = Date()
        #expect(DiskUseState.notUsed(days: 37).text == "Not used for 30 days or more")
        #expect(DiskUseState.notUsed(days: 400).text == "Not used for 120 days or more")
        #expect(DiskUseState.leftover.text == "Leftover")
        #expect(DiskUse(nil, now: now).text == "\(ThisApp.name) could not read when this was last used")
        #expect(DiskUse(.deviceRunsIt("DY iPhone"), now: now).text == "DY iPhone runs this version")
        func row(_ f: DiskUseFact?, _ b: UInt64) -> DiskItem {
            DiskItem(category: .npm, target: "\(b)", label: "x", paths: [], bytes: b, ticked: false, use: DiskUse(f, now: now))
        }
        #expect(DiskWords.split([row(.projectGone, 2_000_000_000), row(.used(now), 1_000_000_000)])
                == "Not in use: " + Format.diskBytes(2_000_000_000) + " · In use: " + Format.diskBytes(1_000_000_000))
    }

    /// A ticked snapshot has no size: the total says so instead of reading "Zero KB".
    @Test func aTotalWithAnUnknownSizeSaysSo() {
        #expect(DiskWords.total([2_000_000_000, 500_000_000]) == Format.diskBytes(2_500_000_000))
        #expect(DiskWords.total([nil]) == "size unknown")
        #expect(DiskWords.total([2_000_000_000, nil]) == Format.diskBytes(2_000_000_000) + " + size unknown")
        #expect(DiskWords.total([]) == Format.diskBytes(0))
    }

    /// T306: the service's name and its entries in the language's own digits; no word in it.
    @Test func theSymbolStoresRowNamesItsEntries() {
        English.use()
        #expect(DiskLabel.symbolStore(used: 4964, max: 16384).text == "coresymbolicationd · 4,964 / 16,384 · 30%")
        #expect(DiskCategory.crashSymbols.title == "macOS crash symbols" && DiskCategory.crashSymbols.what.contains("copies all of it"))
        #expect(DiskCategory.crashSymbols.consequence.hasPrefix("Deleted for good"))
    }
}
