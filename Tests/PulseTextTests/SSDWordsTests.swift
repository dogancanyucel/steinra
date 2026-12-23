import Foundation
import Testing
@testable import PulseCore
@testable import PulseText

/// T138: the whole-SSD view's words - every section and System Data row has its own name and says what frees it, and
/// the printout's rows and free space add up to the SSD.
@Suite(.serialized) struct SSDWordsTests {
    init() { English.use() }

    @Test func everySectionAndPartHasItsOwnNameAndWhatFreesIt() {
        let groups = SSDGroup.allCases
        #expect(Set(groups.map(\.title)).count == groups.count)
        for g in groups { #expect(!g.note.isEmpty, "\(g)") }
        let parts = SSDPart.allCases
        #expect(Set(parts.map(\.title)).count == parts.count, "\(parts.map(\.title))")
        for p in parts {
            #expect(!p.note.isEmpty, "\(p)")
            #expect(SSDRow.system(p).note == p.note)
        }
        #expect(SSDGroup.systemData.title == "System Data")
        #expect(SSDPart.swap.title == "Swap")
        #expect(SSDRow.home(".gradle").title == ".gradle")
        #expect(SSDRow.home(".gradle").note == nil)
        #expect(SSDRow.otherHome.title == "Others under 1.0 GB")
    }

    /// T206: Overview's kinds of memory came to 37.6 GB on a 32 GB Mac beside "27.6 GB" in use, and nothing said why.
    @Test func memoryByKindExplainsASumPastWhatIsInUse() {
        #expect(MemoryWords.byKind(sum: 38, used: 28)?.hasPrefix("Compressed and swapped memory counts at its full size here") == true)
        #expect(MemoryWords.byKind(sum: 28, used: 28) == nil && MemoryWords.byKind(sum: 38, used: nil) == nil)
    }

    @Test func aClosedFolderSaysWhyItHasNoSize() {
        let closed = SSDLine(row: .home("Desktop"), bytes: nil, state: .needsAccess, path: "/Users/me/Desktop")
        #expect(SSDWords.size(closed) == "Needs Full Disk Access")
    }

    /// T206: the card said that macOS keeps Desktop, Documents and Downloads closed, though he had allowed all three.
    @Test func theCardNamesOnlyTheFoldersThatStayClosed() {
        let all = SSDWords.accessOff(granted: [], home: "/nowhere"), some = SSDWords.accessOff(granted: ["Desktop", "Documents", "Downloads"], home: "/nowhere")
        #expect(all.hasPrefix("Without it, macOS keeps your Library, Desktop, Documents, Downloads, Pictures, Movies, and Music folders and the temporary files closed to Steinra"))
        #expect(some.hasPrefix("Without it, macOS keeps your Library, Pictures, Movies, and Music folders and the temporary files closed to Steinra"))
    }

    @Test func thePrintoutAddsUpToTheSSD() {
        let gb: UInt64 = 1_000_000_000
        let v = SSDVolume(capacity: 100 * gb, free: 20 * gb, dataUsed: 70 * gb, swapUsed: 2 * gb, purgeable: 3 * gb)
        let m = SSDMeasure(bytes: [.applications: 10 * gb, .home("Desktop"): 30 * gb], files: 1234, seconds: 52)
        let text = SSDWords.printout(volume: v, sections: SSDRules.sections(volume: v, measure: m, home: "/Users/me"),
                                     measure: m, access: false)
        #expect(text.hasPrefix("Whole SSD: 80.0 GB used of 100 GB · 20.0 GB free"))
        #expect(text.contains("Full Disk Access is off"))
        #expect(text.contains("Not attributed: 30.0 GB"))
        #expect(text.hasSuffix("80.0 GB + 20.0 GB = 100 GB / 100 GB"))
        // Folders closed: the remainder prints as one unknown part and the sum still holds.
        let closed = SSDMeasure(bytes: [.applications: 10 * gb], needsAccess: [.home("Desktop")], files: 9, seconds: 40)
        let shut = SSDWords.printout(volume: v, sections: SSDRules.sections(volume: v, measure: closed, home: "/Users/me"),
                                     measure: closed, access: false)
        #expect(shut.contains("Needs Full Disk Access: 60.0 GB"))
        #expect(shut.hasSuffix("80.0 GB + 20.0 GB = 100 GB / 100 GB"))
    }
}
