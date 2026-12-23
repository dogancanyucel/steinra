import Foundation
import Testing
@testable import PulseCore

/// T45: which of the owner's own files the old-files scans may offer, and the guard right before one is moved.
@Suite struct OldFilesTests {
    let now = Date(timeIntervalSince1970: 1_795_000_000)
    let cal: Calendar = { var c = Calendar(identifier: .gregorian); c.timeZone = TimeZone(identifier: "UTC")!; return c }()
    func ago(months: Int, days: Int = 0) -> Date {
        cal.date(byAdding: DateComponents(month: -months, day: -days), to: now)!
    }

    @Test func theNewestDateDecidesWhenAFileWasLastTouched() {
        let old = ago(months: 24), recent = ago(months: 0, days: 2)
        #expect(OldFiles.lastTouched([nil, old, recent, nil]) == recent, "one recent date is enough to keep it")
        #expect(OldFiles.lastTouched([nil, nil]) == nil)
    }

    /// T206: a file listed before its folder was added to Your folders was counted in both until the next scan.
    @Test func aFileInOneOfHisFoldersIsThatRowsAlone() {
        let files = ["/Users/o/Movies/a.mov", "/Users/o/Movies old/b.mov"].map { DiskItem(category: .oldFiles, target: $0, label: .plain($0), paths: [$0], bytes: 1, ticked: false) }
        #expect(OldFiles.outside(["/Users/o/Movies"], files).map(\.target) == ["/Users/o/Movies old/b.mov"] && OldFiles.outside([], files) == files)
    }

    @Test func theQuickScanWantsThreeMonthsAndTheDeepOneTwelve() {
        #expect(OldFiles.isOld(ago(months: 3, days: 1), depth: .quick, now: now, calendar: cal))
        #expect(!OldFiles.isOld(ago(months: 2, days: 27), depth: .quick, now: now, calendar: cal))
        #expect(!OldFiles.isOld(ago(months: 6), depth: .deep, now: now, calendar: cal), "a Windows deep row is Not used only after a year")
        #expect(OldFiles.isOld(ago(months: 12, days: 1), depth: .deep, now: now, calendar: cal))
    }

    /// T130: right before a listed file goes, nothing may have touched it since the scan, whichever scan listed it.
    @Test func aListedFileGoesOnlyIfNothingTouchedItSinceTheScan() {
        let scanned = ago(months: 1)
        #expect(OldFiles.untouchedSince(scanned, now: scanned))
        #expect(OldFiles.untouchedSince(scanned, now: ago(months: 2)), "an older date than the scan saw is no new use")
        #expect(!OldFiles.untouchedSince(scanned, now: ago(months: 0, days: 1)), "opened after the scan")
        #expect(!OldFiles.untouchedSince(scanned, now: nil), "its dates cannot be read any more")
        #expect(!OldFiles.untouchedSince(nil, now: scanned), "a date appeared: something touched it")
        #expect(OldFiles.untouchedSince(nil, now: nil))
    }

    @Test func aFileWhoseDatesCannotBeReadIsNeverOld() {
        #expect(!OldFiles.isOld(nil, depth: .quick, now: now))
        #expect(!OldFiles.isOld(nil, depth: .deep, now: now))
    }

    @Test func theScansWalkTheirOwnFolders() {
        #expect(OldFiles.roots(.quick, home: "/Users/o") == ["/Users/o/Downloads", "/Users/o/Desktop", "/Users/o/Documents", "/Users/o/Movies"])
        // The deep scan starts at the home folder's own entries, never at the home folder: handed the whole home, the
        // walker reached ~/Library before skipping it, and macOS asked the owner for Contacts, Calendar, Reminders and
        // the media library (2026-11-22, "deep scan gives an error").
        #expect(OldFiles.roots(.deep, home: "/Users/o", entries: ["Library", ".ssh", "Desktop", "Music", "big.iso"])
                == ["/Users/o/Desktop", "/Users/o/Music", "/Users/o/big.iso"])
        #expect(OldFiles.skipped(home: "/Users/o").contains("/Users/o/Music/Music"), "the Music app's own library")
        #expect(OldFiles.minimumBytes == 500_000_000)
    }

    @Test func onlyAPlainPathInTheHomeFolderOutsideLibraryProjectsAndHiddenFoldersMayGo() {
        let h = "/Users/o"
        for ok in ["/Users/o/Downloads/old.iso", "/Users/o/big.dmg", "/Users/o/Movies/2024/trip.mov"] {
            #expect(OldFiles.isRemovable(ok, home: h, resolve: { $0 }), "\(ok)")
        }
        for bad in ["/Users/o", "/Users/o/", "/Users/o/Library/Caches/x", "/Users/o/Library", "/Users/o/Desktop/Projects/Film/out.mov",
                    "/Users/o/Desktop/Projects", "/Users/o/.cache/x.bin", "/Users/o/Movies/.secret/x", "/Users/o/Downloads/../Library/x",
                    "/Users/o/Downloads//x", "/Users/x/Downloads/x", "Downloads/x", h + "-x/x"] {
            #expect(!OldFiles.isRemovable(bad, home: h, resolve: { $0 }), "\(bad)")
        }
        #expect(OldFiles.isRemovable("/Users/o/Desktop/ProjectsOld/x", home: h, resolve: { $0 }), "a sibling named like Projects is not Projects")
    }

    @Test func aLinkThatLeadsIntoLibraryIsRefused() {
        let resolve: (String) -> String = { $0 == "/Users/o/Downloads/link.bin" ? "/Users/o/Library/Mail/x" : $0 }
        #expect(!OldFiles.isRemovable("/Users/o/Downloads/link.bin", home: "/Users/o", resolve: resolve))
    }

    @Test func sharedHubFilesNoModelLinksToAreGroupedAndADownloadInProgressStays() {
        let s = "/h/blobs"
        let files = [s + "/bb/w1", s + "/bb/w1.refs", s + "/bb/w1.lock",   // used by a model
                     s + "/cc/gone", s + "/cc/gone.refs", s + "/cc/gone.lock", // no model links to it
                     s + "/dd/only.refs", s + "/dd/only.lock",                // its file already gone (TRELLIS's leftovers)
                     s + "/ee/new", s + "/ee/new.refs",                        // changed an hour ago: a download
                     s + "/ff/part.incomplete", s + "/ff/part.lock",           // a download still running
                     s + "/.huggingface-shared-blobs"]
        let day: TimeInterval = 86_400
        let changed: (String) -> Date? = { $0.contains("/ee/") ? now.addingTimeInterval(-3600) : now.addingTimeInterval(-3 * day) }
        let unused = DiskRules.huggingFaceUnused(files, linked: [s + "/bb/w1"], changed: changed, now: now)
        #expect(unused == [[s + "/cc/gone", s + "/cc/gone.lock", s + "/cc/gone.refs"], [s + "/dd/only.lock", s + "/dd/only.refs"]])
    }
}
